#!/usr/bin/perl
# Foodidu static site builder.
#   perl tools/build.pl        -> regenerates public/ from data/, content/ and static/
# Every page is pre-rendered HTML (EN at /, AR at /ar/) with canonical, hreflang,
# Open Graph, JSON-LD and a sitemap, so search engines read everything without JS.
use strict; use warnings; use utf8;
use JSON::PP ();
use File::Path qw(make_path remove_tree);
use File::Find ();
use File::Basename qw(dirname basename);
use Cwd qw(abs_path);
use Digest::MD5 qw(md5_hex);
use POSIX qw(strftime);
use Time::Local qw(timegm);
binmode STDOUT, ':encoding(UTF-8)';

my $ROOT  = abs_path(dirname(abs_path(__FILE__)) . '/..');
my $OUT   = "$ROOT/public";
my $SITE  = 'https://foodidu.com';
my @LANGS = ('en', 'ar');
my $NOW   = time;
my $TODAY = strftime('%Y-%m-%d', localtime $NOW);
my $YEAR  = strftime('%Y', gmtime $NOW);
my $FORM_URL = $ENV{FORM_URL} || 'https://script.google.com/macros/s/AKfycbyxKza22srkcMWv5bFGp4ZzQ0ulZaVc29RV_8brZ6l_Zih_rxz0tdMCHrM_CDvQ84-d/exec';
# foodidu.com's own server: partner requests, and the shared order of the demo menu (docs/WEBSITE.md of the dashboard)
my $SITE_API = $ENV{SITE_API} || 'https://app.foodidu.com/api/site/v1';
my @SOCIAL = (
  ['whatsapp',  'WhatsApp',  'https://whatsapp.com/channel/0029VbDn2NXK0IBiEFwKWp25'],
  ['facebook',  'Facebook',  'https://www.facebook.com/foodidu.official'],
  ['instagram', 'Instagram', 'https://www.instagram.com/foodidu_official'],
  ['tiktok',    'TikTok',    'https://www.tiktok.com/@foodidu_'],
  ['linkedin',  'LinkedIn',  'https://www.linkedin.com/company/foodidu/'],
);
my ($WA) = map { $_->[2] } grep { $_->[0] eq 'whatsapp' } @SOCIAL;   # the WhatsApp channel: follow cards on the pages

my $PLAY_URL = 'https://play.google.com/store/apps/details?id=com.fooddidu.app';
my $APP_ID = '6818665166';
# App Store campaign links: the provider token (pt) of the Apple developer account, from App Store Connect > Analytics >
# Acquisition > Campaigns > +. It is the same for every campaign of the account; only ct (the campaign name) changes.
# Left empty, iPhone links go to the store without a campaign name.
my $APP_PT = '129498078';
my $APPSTORE_URL = 'https://apps.apple.com/app/id6818665166';   # Apple sends each visitor to their own country's store
my $YOUTUBE_URL = 'https://www.youtube.com/@Foodidu';
my $LOGO = '/img/foodidu-logo.svg';   # the "welcome to Foodidu" brand logo, 767x304
# Real screens of the app (static/img/app/<lang>/, 540x1174 WebP from the App Store screenshots). Shown on /about/ and listed
# as the app's screenshots in its JSON-LD, so search engines and AI assistants show these instead of guessing.
my @APP_SHOTS = (['01_home', 'shot_home'], ['02_near_you', 'shot_near'], ['03_deals', 'shot_deals'], ['04_codes', 'shot_codes'], ['05_weekly', 'shot_weekly'], ['06_place', 'shot_place']);

sub slurp { my ($f, $raw) = @_; open my $fh, ($raw ? '<:raw' : '<:encoding(UTF-8)'), $f or die "read $f: $!"; local $/; my $s = <$fh>; close $fh; $s }
sub spit  { my ($f, $s, $raw) = @_; make_path(dirname($f)); open my $fh, ($raw ? '>:raw' : '>:encoding(UTF-8)'), $f or die "write $f: $!"; print $fh $s; close $fh }
sub mdate {                             # last commit date of a file (stable across checkouts); if it has uncommitted edits, its mtime
  my $f = shift;
  my $dirty = `git -C "$ROOT" status --porcelain -- "$f" 2>/dev/null`;
  my $d = $dirty ? '' : `git -C "$ROOT" log -1 --format=%cs -- "$f" 2>/dev/null`; chomp $d;
  return $d =~ /^\d{4}-\d\d-\d\d$/ ? $d : strftime('%Y-%m-%d', localtime((stat $f)[9]));   # local date, like git %cs
}
# What a page in one language shows of some data: every {en, ar} pair keeps only that language.
sub lang_only {
  my ($v, $l) = @_;
  return [ map { lang_only($_, $l) } @$v ] if ref $v eq 'ARRAY';
  return $v unless ref $v eq 'HASH';
  return lang_only($v->{$l}, $l) if exists $v->{en} && exists $v->{ar};
  return { map { ($_ => lang_only($v->{$_}, $l)) } keys %$v };
}
# When each part of a data file last changed, from its git history: { "id/en" => 'YYYY-MM-DD', "id/ar" => ... }. $parts
# turns the decoded file into { id => data }. A brand page's sitemap date then moves only when that brand's own data in that
# language does, not every time another brand is added or edited (Google ignores sitemap dates that change on every page at once).
sub part_dates {
  my ($f, $parts) = @_;
  my $J = JSON::PP->new->utf8->canonical;
  my $split = sub {   # { "id/lang" => that part as text }, only for the parts in %$want when it is given
    my ($raw, $want) = @_;
    my $d = eval { $J->decode($raw) }; my $p = ref $d eq 'HASH' ? (eval { $parts->($d) } // {}) : {};
    +{ map { my $id = $_; map { ("$id/$_" => $J->encode([lang_only($p->{$id}, $_)])) } grep { !$want || $want->{"$id/$_"} } @LANGS } keys %$p };
  };
  my %now = %{ $split->(slurp($f, 1)) };
  my $newest = mdate($f);   # the file as it is now: its last commit (or the day of uncommitted edits)
  my %date = map { ($_ => $newest) } keys %now;
  (my $rel = $f) =~ s{^\Q$ROOT\E/}{};
  my @log = map { [split / /] } grep { /^[0-9a-f]{40} \d{4}-\d\d-\d\d$/ } split /\n/, `git -C "$ROOT" log --format="%H %cs" -- "$rel" 2>/dev/null`;
  shift @log unless `git -C "$ROOT" status --porcelain -- "$rel" 2>/dev/null`;   # no uncommitted edits: the newest commit is the file as it is now
  return \%date unless @log;
  require File::Temp;
  my ($th, $tn) = File::Temp::tempfile();
  print $th map { "$_->[0]:$rel\n" } @log; close $th;
  open my $ph, '-|', qq{git -C "$ROOT" cat-file --batch < "$tn"} or return \%date;   # every older version in one call
  binmode $ph; my $out = do { local $/; <$ph> } // ''; close $ph; unlink $tn;
  my ($pos, %open) = (0, map { ($_ => 1) } keys %now);
  for my $c (@log) {   # newest first: a part takes the date of the oldest version in a row that has it exactly as it is now
    last unless %open;
    my $nl = index($out, "\n", $pos); last if $nl < 0;
    my $head = substr($out, $pos, $nl - $pos); $pos = $nl + 1;
    my $blob = '';
    if ($head =~ / blob (\d+)$/) { $blob = substr($out, $pos, $1); $pos += $1 + 1 }
    my $old = $split->($blob, \%open);
    for my $id (keys %open) { if (($old->{$id} // '') eq $now{$id}) { $date{$id} = $c->[1] } else { delete $open{$id} } }
  }
  return \%date;
}
sub add_days { my ($ymd, $n) = @_; my ($y, $m, $d) = split /-/, $ymd; strftime('%Y-%m-%d', gmtime(timegm(0, 0, 12, $d, $m - 1, $y) + $n * 86400)) }

my $DATA   = JSON::PP->new->utf8->decode(slurp("$ROOT/data/brands.json", 1));
my @BRANDS = @{ $DATA->{brands} };
# Brand order everywhere (codes page, home cards, related codes, footer, search): "priority": "top" first (the codes that
# earn money), then the rest, then "low" (codes that are not from partners); inside each group, the order of brands.json.
@BRANDS = map { my $p = $_; grep { ($_->{priority} // '') eq $p } @BRANDS } ('top', '', 'low');
my %CATN   = %{ $DATA->{categories} };
my @CATS   = qw(restaurants groceries shopping);
my %CATICON = (restaurants => 'fork', groceries => 'basket', shopping => 'bag');
my $DATA_DATE = mdate("$ROOT/data/brands.json");
my %BRAND_DATES = %{ part_dates("$ROOT/data/brands.json", sub { +{ map { (($_->{key} // '') => $_) } @{ $_[0]{brands} } } }) };
my $DD_FILE = "$ROOT/data/day-deals.json";
my @DDEALS = -f $DD_FILE ? @{ JSON::PP->new->utf8->decode(slurp($DD_FILE, 1))->{deals} // [] } : ();
my $DD_DATE = -f $DD_FILE ? mdate($DD_FILE) : $DATA_DATE;
my %DD_DATES = -f $DD_FILE ? %{ part_dates($DD_FILE, sub { my %g; push @{ $g{$_->{brand} // ''} }, $_ for @{ $_[0]{deals} }; \%g }) } : ();   # per brand: its day deals
# Amazon picks (data/amazon-picks.json): products the owner chose himself, listed on that brand's page with his affiliate tag.
# Only the product ID (ASIN) is stored; no prices, because Amazon's rules allow only prices that update from Amazon itself.
my $PK_FILE = "$ROOT/data/amazon-picks.json";
my $PICKS = -f $PK_FILE ? JSON::PP->new->utf8->decode(slurp($PK_FILE, 1)) : { items => [] };
for my $p (@{ $PICKS->{items} }) {
  die "data/amazon-picks.json: \"" . ($p->{asin} // '') . "\" is not an Amazon product ID (10 capital letters or digits)\n" unless ($p->{asin} // '') =~ /^[A-Z0-9]{10}$/;
  for my $k (qw(name note)) { die "data/amazon-picks.json: $p->{asin} needs \"$k\" in English and Arabic\n" unless $p->{$k}{en} && $p->{$k}{ar} }
  die "data/amazon-picks.json: $p->{asin} has an unknown icon \"$p->{icon}\"\n" if $p->{icon} && $p->{icon} !~ /^(?:coffee|milk|rice|oil|flour|drop|roll|bottle|kettle|fryer)$/;
}
# Live Amazon data for the picks (tools/amazon-live.js, run by the deploy just before this build): each product's image URL and price
# from the Creators API. amazon.eg's IP License allows them for 24 hours at most, with the time they were fetched next to every price,
# so older data is ignored here, and static/js/site.js hides them in the browser once that day is over, in case no later build ran.
my $AL_FILE = "$ROOT/data/amazon-live.json";
my $ALIVE = -f $AL_FILE ? JSON::PP->new->utf8->decode(slurp($AL_FILE, 1)) : {};
my $AL_T = ($ALIVE->{fetched} // '') =~ /^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)/ ? timegm($6, $5, $4, $3, $2 - 1, $1) : 0;
$ALIVE = { items => {} } unless $AL_T && $NOW - $AL_T < 86400;
my $AL_EXP = ($AL_T + 86400) * 1000;   # data-exp for site.js, in milliseconds
my $AL_N = 0;                          # each list of picks gets its own disclaimer note id
# Amazon deals (data/amazon-deals.json): a flash-sale card and one "See the deals" button per category, with the picks' affiliate
# tag. A button opens Amazon's search with its discount filter (p_8). That filter is loose (many products it lists show a smaller
# discount or none), so it only tilts the results toward deals: the page never names a percentage or promises a discount.
my $AD_FILTER = 20;   # never shown to visitors; static/js/admin.js has the same number for its test links
my $AD_FILE = "$ROOT/data/amazon-deals.json";
my $ADEALS = -f $AD_FILE ? JSON::PP->new->utf8->decode(slurp($AD_FILE, 1)) : { categories => [] };
{
  my %seen;
  for my $c (@{ $ADEALS->{categories} }) {
    my $k = $c->{key} // '';
    die "data/amazon-deals.json: \"$k\" needs a key of small letters\n" unless $k =~ /^[a-z][a-z0-9-]*$/;
    die "data/amazon-deals.json: the key \"flash\" is taken by the flash-sale card in the click reports\n" if $k eq 'flash';
    die "data/amazon-deals.json: the key \"$k\" is used twice\n" if $seen{$k}++;
    die "data/amazon-deals.json: $k: \"node\" must be the category number from an amazon.eg link\n" unless ($c->{node} // '') =~ /^\d{6,15}$/;
    die "data/amazon-deals.json: $k has an unknown icon \"" . ($c->{icon} // '') . "\"\n" unless ($c->{icon} // '') =~ /^(?:phone|basket|ad_(?:headphones|washer|sofa|shirt|perfume|blocks|gamepad))$/;
    for my $f (qw(name note)) { die "data/amazon-deals.json: $k needs \"$f\" in English and Arabic\n" unless $c->{$f}{en} && $c->{$f}{ar} }
  }
  die "data/amazon-deals.json: \"flash\" must be a path on amazon.eg, like /deals\n" if defined $ADEALS->{flash} && $ADEALS->{flash} !~ m{^/[\w/-]*$};
}
my @DAYS = qw(sat sun mon tue wed thu fri);   # Egyptian week starts on Saturday
my %DAYI = map { ($DAYS[$_] => $_) } 0 .. $#DAYS;
my %DSHORT = (
  en => { sat => 'Sat', sun => 'Sun', mon => 'Mon', tue => 'Tue', wed => 'Wed', thu => 'Thu', fri => 'Fri' },
  ar => { sat => 'سبت', sun => 'أحد', mon => 'اثنين', tue => 'ثلاثاء', wed => 'أربعاء', thu => 'خميس', fri => 'جمعة' },
);
my %DAYN = (
  en => { sat => 'Saturday', sun => 'Sunday', mon => 'Monday', tue => 'Tuesday', wed => 'Wednesday', thu => 'Thursday', fri => 'Friday' },
  ar => { sat => 'السبت', sun => 'الأحد', mon => 'الاثنين', tue => 'الثلاثاء', wed => 'الأربعاء', thu => 'الخميس', fri => 'الجمعة' },
);
my $RO_FILE = "$ROOT/data/restaurant-offers.json";
my @RESTS = -f $RO_FILE ? @{ JSON::PP->new->utf8->decode(slurp($RO_FILE, 1))->{restaurants} // [] } : ();
my $RO_DATE = -f $RO_FILE ? mdate($RO_FILE) : $DATA_DATE;
my %RO_DATES = -f $RO_FILE ? %{ part_dates($RO_FILE, sub { +{ map { (($_->{key} // '') => $_) } @{ $_[0]{restaurants} } } }) } : ();
# Offers collected from the internet (data/offers.json): coupons bought from Waffarha, bank card offers, New Year events. An
# offer past its end date is dropped here at every build (the deploy runs every night) and by data-until in site.js in between.
my $OF_FILE = "$ROOT/data/offers.json";
my $OF = -f $OF_FILE ? JSON::PP->new->utf8->decode(slurp($OF_FILE, 1)) : undef;
my $OF_DATE = $OF ? mdate($OF_FILE) : $DATA_DATE;
my @OFCATS = qw(burgers pizza grills sushi breakfast sweets coffee);
my %OFCAT = (
  burgers   => { slug => 'burgers-chicken', icon => 'fork', en => 'Burgers, chicken & sandwiches', ar => 'برجر وفراخ وساندوتشات' },
  pizza     => { slug => 'pizza-pasta', icon => 'pizza', en => 'Pizza, pasta & crepes', ar => 'بيتزا وباستا وكريب' },
  grills    => { slug => 'grills-oriental', icon => 'store', en => 'Grills, seafood & Egyptian food', ar => 'مشاوي وأسماك وأكل شرقي' },
  sushi     => { slug => 'sushi-asian', icon => 'pk_rice', en => 'Sushi & Asian food', ar => 'سوشي وأكل آسيوي' },
  breakfast => { slug => 'breakfast', icon => 'clock', en => 'Breakfast', ar => 'فطار مطاعم وكافيهات', find => 'افطار فطور brunch برانش' },
  sweets    => { slug => 'desserts', icon => 'gift', en => 'Desserts & bakery', ar => 'حلويات ومخبوزات', find => 'حلو sweets' },
  coffee    => { slug => 'coffee-drinks', icon => 'pk_coffee', en => 'Coffee & drinks', ar => 'قهوة ومشروبات', find => 'كافيه كافيهات cafe' },
);
# "find": other words people type for that kind in the site search
my @OFAREAS = (   # key, English, Arabic
  ['new-cairo', 'New Cairo', 'التجمع والقاهرة الجديدة'], ['nasr-city', 'Nasr City', 'مدينة نصر'], ['heliopolis', 'Heliopolis', 'مصر الجديدة وشيراتون'], ['maadi', 'Maadi', 'المعادي'],
  ['zayed-october', 'Zayed & October', 'زايد وأكتوبر'], ['dokki', 'Dokki, Mohandiseen & Zamalek', 'الدقي والمهندسين والزمالك'], ['giza', 'Haram, Faisal & Giza', 'الهرم وفيصل والجيزة'], ['alex', 'Alexandria', 'الإسكندرية'], ['online', 'Online', 'أونلاين'],
);
my %OFAREA = map { ($_->[0] => { en => $_->[1], ar => $_->[2] }) } @OFAREAS;
if ($OF) {
  for my $c (@{ $OF->{coupons} }) {
    my $id = $c->{id} // '';
    die "data/offers.json: coupon $id has an unknown cat\n" unless $OFCAT{ $c->{cat} // '' };
    die "data/offers.json: coupon $id has an unknown area\n" if grep { !$OFAREA{$_} } @{ $c->{areas} };
    die "data/offers.json: coupon $id needs \"until\" as YYYY-MM-DD\n" unless ($c->{until} // '') =~ /^\d{4}-\d\d-\d\d$/;
    die "data/offers.json: coupon $id: \"price\" must be lower than \"was\"\n" unless $c->{price} > 0 && $c->{price} < $c->{was};
  }
  my $live = sub { my $k = shift; [ grep { ($_->{$k} // '9999') ge $TODAY } @{ $_[0] } ] };
  $OF->{coupons} = $live->('until', $OF->{coupons});
  $_->{items} = $live->('until', $_->{items}) for @{ $OF->{banks} };
  $OF->{banks} = [ grep { @{ $_->{items} } } @{ $OF->{banks} } ];
  $OF->{direct} = $live->('until', $OF->{direct} // []);
  $OF->{events} = $live->('date', $OF->{events} // []);
  for my $g (@{ $OF->{instagram} //= [] }) {
    die "data/offers.json: instagram offer $g->{url} needs \"until\" or \"drop\" as YYYY-MM-DD\n" unless ($g->{until} // $g->{drop} // '') =~ /^\d{4}-\d\d-\d\d$/;
  }
  $OF->{instagram} = [ grep { ($_->{until} // $_->{drop}) ge $TODAY } @{ $OF->{instagram} } ];
}
# The restaurants' logos on the offer cards (data/vendor-logos.json, see its _help)
my $VL_FILE = "$ROOT/data/vendor-logos.json";
my %VLOGO = -f $VL_FILE ? %{ JSON::PP->new->utf8->decode(slurp($VL_FILE, 1))->{logos} // {} } : ();
for (sort keys %VLOGO) { die "data/vendor-logos.json: $_: there is no static/img/$VLOGO{$_}{img}\n" unless -f "$ROOT/static/img/$VLOGO{$_}{img}" }
# Food photos for the offer cards (static/img/of/, free Unsplash photos): the words of the offer choose first, then the kind of food
my @OFPH = (
  [ qr/shawarma|doner/i, qw(shawarma-spit wrap-grilled) ], [ qr/sea ?food|\bfish|shrimp|sea bream|tilapia|herring/i, qw(seafood) ],
  [ qr/\bwraps?\b|hawawshi|cr[eê]pe|parata|\bpocket/i, qw(wrap-grilled wrap-hand) ], [ qr/chikzza/i, qw(pizza-slice) ],
  [ qr/\bwings/i, qw(wings-sauce) ], [ qr/fried chicken|broast|(?:chicken|zinger) (?:pcs|pieces?)|\bstrips\b|crispy chicken|tenders|nuggets/i, qw(chicken-box chicken-dip chicken-crispy chicken-pile) ],
  [ qr/burger|whopper/i, qw(burger-tower burger-melt burger-cheese burger-stack burger-wood burger-double burger-suit) ],
  [ qr/pizza|calzone/i, qw(pizza-pull pizza-steam pizza-board pizza-slice pizza-family pizza-olive) ], [ qr/pasta|spaghetti|lasagn|noodles/i, qw(pasta-fork) ], [ qr/sushi/i, qw(sushi-boat sushi-row) ],
  [ qr/ice ?cream|gelato|dandurma/i, qw(ice-cream fudge-icecream) ], [ qr/croissant|baked item(?!s)|\bpate\b/i, qw(croissant-latte) ], [ qr/baked items/i, qw(bread-milk) ], [ qr/cheese ?cake/i, qw(cheesecake) ],
  [ qr/cake|gateau|torte|dessert|brownie|waffle/i, qw(cheesecake brownie) ], [ qr/coffee packs|capsules/i, qw(coffee-roast) ], [ qr/coffee|\blatte\b|espresso|cappuccino/i, qw(latte-hold turkish-coffee latte-pour) ],
  [ qr/milkshake|juice|smoothie|boba|sobia|fizzy/i, qw(mango-juice lemon-mint) ], [ qr/dried vegetable/i, qw(veg-fresh) ], [ qr/maamoul|basbousa|mishabbek|oriental dessert|donuts|bagel/i, qw(brownie) ],
  [ qr/breakfast/i, qw(table-spread mezze) ], [ qr/scramble|koshar|feteer|molokhia|cruise|buffet/i, qw(table-spread) ],
  [ qr/chicken main|rotisserie|fatt(?:ah|ett)|mandy|madghout/i, qw(chicken-rice) ], [ qr/main (?:dish|course)|lunch/i, qw(steak-fire chicken-rice) ],
);
my %OFPH = (
  burgers => [qw(burger-cheese burger-chicken burger-melt burger-stack wrap-grilled burger-tower)], pizza => [qw(pizza-pull pizza-steam pizza-board pasta-fork)], grills => [qw(chicken-rice steak-fire table-spread shawarma-spit)],
  sushi => [qw(sushi-boat sushi-row)], breakfast => [qw(table-spread turkish-coffee wrap-hand)], sweets => [qw(brownie cheesecake ice-cream fudge-icecream)], coffee => [qw(latte-hold latte-pour turkish-coffee mango-juice)],
);
# The photos on a brand's code cards (brand key => one photo per code); a brand that is not here gets the photo of its category
my %BRPH = (
  kfc => 'chicken-box', 'pizza-hut' => 'pizza-pull', 'butchers-burger' => 'burger-tower burger-suit', 'just-smash' => 'burger-double burger-cheese burger-wood', 'mini-beirut' => 'mezze table-spread', 'my-buffalo' => 'wings-sauce', 'lil-kitchen' => 'wrap-grilled',
  farooja => 'chicken-crispy', garnell => 'sushi-boat', 'pizza-king' => 'pizza-steam', 'vinnys-pizza' => 'pizza-slice', 'clams-and-claws' => 'seafood', hurryapp => 'delivery-rider', 'klay-deli' => 'salad-bowl', 'bf-burger' => 'burger-cheese',
  '8orders' => 'chicken-rice', lavania => 'pasta-fork', tbs => 'croissant-latte', urkitchen => 'table-spread', 'buffalo-burger' => 'burger-suit burger-tower burger-cheese',
  rabbit => 'groceries-bags fruit-market', 'talabat-mart' => 'groceries-box', breadfast => 'bread-milk croissant-latte groceries-basket', instashop => 'groceries-basket', 'abu-auf' => 'nuts-mix', senem => 'cheese-board', 'zad-market' => 'veg-fresh', tazah => 'fruit-market', spinneys => 'market-aisle groceries-box', zumra => 'spices', 'coffee-and-cream' => 'coffee-roast',
  'noon-egypt' => 'phone-shop', noon => 'shop-bags', 'amazon-egypt' => 'parcel', iherb => 'capsules', waffarha => 'steak-fire', 'dr-nutrition' => 'protein',
  puma => 'parcel', 'level-shoes' => 'shop-bags', crocs => 'parcel', 'bath-body-works' => 'shop-bags',
);
my %CATPH = (restaurants => 'table-spread', groceries => 'groceries-bags', shopping => 'shop-bags');
for (map({ @$_[1 .. $#$_] } @OFPH), map({ @$_ } values %OFPH), (map { split ' ' } values %BRPH), values %CATPH) { die "tools/build.pl: there is no static/img/of/$_.webp\n" unless -f "$ROOT/static/img/of/$_.webp" }
my $LP_FILE = "$ROOT/data/landings.json";   # landing pages for paid ads: noindex, one language each (see its _help)
my @LANDINGS = -f $LP_FILE ? @{ JSON::PP->new->utf8->decode(slurp($LP_FILE, 1))->{landings} // [] } : ();
my $FT_FILE = "$ROOT/data/featured.json";
my @FO;   # first-order codes, filled once the brands are loaded (used by the footer and /first-order-promo-codes/)
my $FEAT = -f $FT_FILE ? JSON::PP->new->utf8->decode(slurp($FT_FILE, 1)) : {};
my $HOME_FILE = "$ROOT/data/home.json";
my $HOME = -f $HOME_FILE ? JSON::PP->new->utf8->decode(slurp($HOME_FILE, 1)) : {};
my $CONTACT = JSON::PP->new->utf8->decode(slurp("$ROOT/data/contact.json", 1));   # email and address: /contact/, /refund-policy/, the pay page
my $BIZ_FILE = "$ROOT/data/business.json";
my $BIZ = -f $BIZ_FILE ? JSON::PP->new->utf8->decode(slurp($BIZ_FILE, 1)) : undef;   # Foodidu Business: /business/ and its service pages
# A business page's date: its own entry (service, audience, guide or the QR tool), the menu demo it links to, and the
# WhatsApp number and quick form every business page has. (The hub shows a bit of everything: it keeps the file's date.)
my %BIZ_DATES = $BIZ ? %{ part_dates($BIZ_FILE, sub { my $d = shift; +{ (map { my $t = $_; map { ("$t:" . ($_->{key} // '') => $_) } @{ $d->{$t} // [] } } qw(services audiences guides)),
  tool => $d->{tool}, demo => $d->{demo}, common => { map { ($_ => $d->{$_}) } qw(whatsapp org quick) } } }) } : ();
sub biz_date { my $l = shift; (sort grep { $_ } map { $BIZ_DATES{"$_/$l"} } 'common', @_)[-1] // mdate($BIZ_FILE) }
my $BLOG_FILE = "$ROOT/data/blog.json";
my @POSTS = -f $BLOG_FILE ? @{ JSON::PP->new->utf8->decode(slurp($BLOG_FILE, 1))->{posts} // [] } : ();
my @PUB = sort { $b->{published} cmp $a->{published} } grep { ($_->{status} // '') eq 'published' } @POSTS;   # published articles, newest first
# A brand can carry its next code in "next" (with "from": YYYY-MM-DD): from that day its fields replace the current ones.
# The nightly build makes the switch, so a partner's new code goes live on its first valid day. With "after" (a code) the switch
# is only for the brand while it still has that code, so it never overwrites a newer one. "og" names the share images drawn for
# the new code: every build looks for them, so that a missing one shows now and not on the night of the switch.
for my $b (@BRANDS) {
  my $n = $b->{next} or next;
  if (my $og = $n->{og}) {
    for my $f (map { "static/img/og/$og-$_.png" } @LANGS) { -f "$ROOT/$f" or die qq{data/brands.json: "$b->{key}" has no $f for its next code (tools/assets.html draws it)\n} }
  }
  next if ($n->{from} // "9999") gt $TODAY || ($n->{after} // $b->{code} // '') ne ($b->{code} // '');
  $b->{$_} = $n->{$_} for grep { !/^(_help|from|after)$/ } keys %$n;
  $b->{switched} = $n->{from}; delete $b->{next};
}
# "ended": the code is over and there is no new one yet. The brand is on no list, count, search or feed any more, but its page
# stays (Google and old links lead there) and says so.
my %ENDED = map { ($_->{key} => $_) } grep { $_->{ended} } @BRANDS;
@BRANDS = grep { !$_->{ended} } @BRANDS;
# The Saudi Arabia page (data/ksa.json): the brands whose code works there, with their Saudi wording over brands.json.
my $KSA_FILE = "$ROOT/data/ksa.json";
my $KSA = JSON::PP->new->utf8->decode(slurp($KSA_FILE, 1));
my %KSA_BRAND = map { ($_->{brand} => 1) } @{ $KSA->{stores} };   # their pages link to it, also once a code has ended
my @KSA = map {
  my $s = $_;
  my ($b) = grep { $_->{key} eq $s->{brand} } @BRANDS;
  die "ksa.json: there is no brand \"$s->{brand}\"\n" unless $b || $ENDED{ $s->{brand} };
  die "ksa.json: $s->{brand} has the code $b->{code} now; write its Saudi offer again and set forCode\n" if $b && $s->{forCode} ne $b->{code};
  $b ? { %$b, (map { ($_ => $s->{$_}) } grep { $s->{$_} } qw(offer badge url lastVerified color)), regionLabel => { en => 'Saudi Arabia', ar => 'السعودية' },
    ($b->{ksaPage} ? (slug => $b->{ksaPage}{slug}, region => 'gcc') : ()) } : ();
} @{ $KSA->{stores} };
# "ksaPage" (brands.json): a second page of the brand for Saudi Arabia only, with the Saudi header, for a brand whose main page is shared
# with Egypt: {slug, and what is worded for Saudi Arabia: offer, terms, saudi, tips, faq, seo ...}. Every Saudi page links to it in place
# of the main one. When the code is "ended" the page stays, like the main one, and says so.
my @KSA_PAGES = map {
  my $b = $_; my $p = $b->{ksaPage};
  my ($k) = grep { $_->{key} eq $b->{key} } @KSA;
  die "brands.json: $b->{key} has a ksaPage but is not in ksa.json\n" unless $k || $b->{ended} && $KSA_BRAND{ $b->{key} };
  $k ? { %$k, %$p, og => 'ksa' } : { %$b, slug => $p->{slug}, region => 'gcc', regionLabel => { en => 'Saudi Arabia', ar => 'السعودية' }, faq => [],
    seo => { en => { %{ $b->{seo}{en} }, title => "$b->{seo}{en}{title} (KSA)", description => "Saudi Arabia: $b->{seo}{en}{description}" }, ar => { %{ $b->{seo}{ar} }, title => "$b->{seo}{ar}{title} - السعودية", description => "في السعودية: $b->{seo}{ar}{description}" } } };
} grep { $_->{ksaPage} } @BRANDS, values %ENDED;
my %KSA_VER = map { ($_->{key} => $_) } @KSA_PAGES;
my @KSA_SHOWN = grep { !$_->{until} || $_->{until} ge $TODAY } grep { my ($y, $m, $d) = split /-/, $_->{checked}; ($NOW - timegm(0, 0, 12, $d, $m - 1, $y)) / 86400 <= 30 } @{ $KSA->{shown} // [] };   # codes stores show on their own sites
my @KSA_APPS = grep { $_->{until} ge $TODAY } @{ $KSA->{apps} // [] };   # codes for one bank's card holders, each until its last day
# One page for each of those stores (data/ksa-pages.json): @KSA_SP, with what ksa.json says about it, "live" while its code is on /ksa/
my $KSP_FILE = "$ROOT/data/ksa-pages.json";
my $KSP = JSON::PP->new->utf8->decode(slurp($KSP_FILE, 1));
my @KSA_SP = map {
  my $e = $_; my $p = $KSP->{pages}{ $e->{key} } or die "ksa-pages.json: no page for $e->{key}\n";
  +{ %$p, e => $e, key => $e->{key}, bank => ($e->{source} ? 1 : 0), live => (scalar grep { $_ == $e } @KSA_SHOWN, @KSA_APPS) };
} @{ $KSA->{shown} // [] }, @{ $KSA->{apps} // [] };
my %KSA_SP = map { ($_->{key} => $_) } @KSA_SP;
my %KSA_SPKEY = map { ("/$_->{slug}/" => 1) } @KSA_SP;
# The noon Food page (data/noon-food.json): old codes and discounts leave it by themselves.
my $NF_FILE = "$ROOT/data/noon-food.json";
my $NF = JSON::PP->new->utf8->decode(slurp($NF_FILE, 1));
my $NF_AGE = do { my ($y, $m, $d) = split /-/, $NF->{checked}; ($NOW - timegm(0, 0, 12, $d, $m - 1, $y)) / 86400 };
my @NF_CODES = grep { $_->{until} ? $_->{until} ge $TODAY : $NF_AGE <= 30 } @{ $NF->{codes} };
my @NF_DEALS = $NF_AGE <= 14 ? @{ $NF->{deals} } : ();
# Holiday look of the home page (data/season.json), only between its two dates.
my $SEASON = -f "$ROOT/data/season.json" ? JSON::PP->new->utf8->decode(slurp("$ROOT/data/season.json", 1)) : {};
$SEASON = undef unless $SEASON->{active} && ($SEASON->{from} // '') le $TODAY && ($SEASON->{until} // '') ge $TODAY;
my %DAYC = (   # calendar block: "Every Tuesday" / "كل ثلاثاء" (Arabic without the article)
  en => $DAYN{en},
  ar => { sat => 'سبت', sun => 'أحد', mon => 'اثنين', tue => 'ثلاثاء', wed => 'أربعاء', thu => 'خميس', fri => 'جمعة' },
);

# ------------------------------------------------------------------ strings
my %S = (
 en => {
  skip => 'Skip to content', home => 'Home', menu => 'Menu', mainnav => 'Main',
  nav_codes => 'Promo codes', nav_offers => 'Offers', nav_groc => 'Groceries', nav_shop => 'Shopping', nav_partner => 'For restaurants',
  copy => 'Copy', copy_code => 'Copy code', copied => 'Copied', copy_aria => 'Copy code {code}',
  copiedToast => 'Code {code} copied. Paste it at checkout.', copyFail => "Couldn't copy. Select the code and copy it manually.",
  details => 'Details', exclusive => 'Exclusive', eg => 'Egypt', gcc => 'GCC', all => 'All', all_regions => 'All countries',
  noResults => 'No code or offer with that name yet.', search_label => 'Search for a code or an offer', search_ph => 'KFC, noon, sushi…', search_btn => 'Search',
  srCodes => 'Promo codes', srOffers => 'Offers', srGuide => 'Best places', srAll => 'All results ({n})', goSite => 'Open the site',
  sending => 'Sending…', formOk => 'Thank you! Your application was sent. Our team will contact you soon.',
  formErr => "Sorry, we couldn't send your application. Please try again in a moment.",
  logo_alt => '{name} logo',
  foot_blurb => 'Promo codes and discounts for restaurants, groceries and online shopping in Egypt and the GCC.',
  foot_codes => 'Promo codes', foot_code_link => '{name} promo code', foot_all => 'All promo codes', privacy => 'Privacy policy', terms => 'Terms & conditions',
  foot_sister => 'From the same team: {link} — verified promo codes for Noon, iHerb, DeFacto, Puma and more in Egypt and the Gulf', foot_sister_name => 'Dealora',
  made => 'Made with love for food lovers.', disclaimer => 'Brand names and logos belong to their owners. As an Amazon Associate, Foodidu earns from qualifying purchases.',
  # home
  h_title => 'Foodidu – Promo Codes & Discounts in Egypt and the GCC',
  h_desc => 'Promo codes for KFC, Pizza Hut, noon, Rabbit, Breadfast and more, all in one place and in Arabic and English. Copy a code, check the conditions and save.',
  h_display => 'Every bite,<br> <em>a better price</em>',
  h_kw => 'Promo codes and food deals in Egypt and the GCC',
  h_lede => 'Copy promo codes for KFC, Pizza Hut, Rabbit, noon and more, with the conditions spelled out before you order. Free, no sign-up.',
  h_lede_of => 'Promo codes for KFC, Pizza Hut, Rabbit, noon and more, plus {n} at restaurants, with the conditions spelled out before you order. Free, no sign-up.',
  h_fact_free => 'Free, no sign-up', h_top => 'Picked for you', h_orbit => 'Popular brands on Foodidu',
  h_cats => 'Browse codes and offers', h_c_offers => 'Restaurant offers', h_c_restaurants => 'Restaurant codes', h_c_groceries => 'Grocery codes', h_c_shopping => 'Shopping codes', h_c_first => 'First order codes', h_c_ksa => 'Saudi codes', h_c_link => 'Got a product link?',
  h_feat_eyebrow => 'Featured codes', h_feat_title => 'Our top codes', h_feat_sub => 'Tap a code to copy it, then paste it at checkout.', h_see_all => 'See all {n} codes',
  h_brands_eyebrow => 'Brands', h_brands_title => 'Every brand on Foodidu', h_brands_sub => 'Tap a brand to see its codes and how to use them.',
  home_logo => 'Foodidu home', menu_more => 'Get the app, free',
  app_desc => 'Browse restaurants and cafés around you, check opening hours and menus, and catch limited-time offers, all in one app.',
  app_eyebrow => 'Only in the app', app_title => 'Discover restaurants near you',
  app_sub => 'Restaurants and cafés in Cairo by distance, and which are open now.',
  app_d1 => 'Nearest first', app_d2 => 'Picks for your taste', app_d3 => 'Menu, hours and directions', app_d4 => 'Alerts for new deals',
  app_get => 'Free, no sign-up', app_qr => 'QR code to download the Foodidu app',
  gm_food => 'More good places like it', gm_out => 'Going out to eat?', gm_kind => 'The best rated: {cat}', gm_area => 'Where to eat, area by area', gm_sub => 'Lists ranked by Google rating and number of reviews. Checked on {date}.',
  gd_eyebrow => 'Restaurant guide', gd_title => 'The best places in your area', gd_sub => 'Ranked by Google rating and by how many people rated them. Checked on {date}.', gd_all => 'All areas', gd_kinds => 'Best places by kind of food', gd_first => 'No. 1:',
  gp_small => 'Get it on', gp_big => 'Google Play', as_small => 'Download on the', as_big => 'App Store', foot_app => 'Get the app',
  org_desc => 'Free website and app for promo codes, restaurant deals and places to eat in Egypt and the GCC.',
  foot_about => 'About Foodidu',
  foot_contact => 'Contact us',
  ct_seo => 'Contact Foodidu: WhatsApp, Facebook and Instagram',
  ct_desc => 'How to reach Foodidu: chat on WhatsApp, message us on Facebook or Instagram, report a code that did not work, or ask about Foodidu Business.',
  ct_h1 => 'Contact Foodidu',
  ct_lead => 'Questions, a code that did not work, or an idea? Message us and our team will reply.',
  ct_wa_h => 'WhatsApp', ct_wa_p => 'Chat with our team on WhatsApp:', ct_wa_btn => 'Chat on WhatsApp',
  ct_wa_msg => 'Hi Foodidu, ',
  ct_social_h => 'Facebook, Instagram and more', ct_social_p => 'Send us a message on our official accounts:',
  ct_code_h => 'A code did not work?', ct_code_p => 'Tell us the brand and the code, and when you used it. We check it by hand and fix or remove it from the site.',
  ct_biz_h => 'Restaurants and brands', ct_biz_p => 'To list an exclusive code on Foodidu or ask about a QR menu, a loyalty program or an ordering website, see {link} or message us on WhatsApp.',
  ct_news_h => 'News and new codes', ct_news_p => 'Follow our WhatsApp channel for new codes. It sends updates only; to talk to us, use the chat above.',
  ab_seo => 'About Foodidu: promo codes and food deals in Egypt',
  ab_desc => 'Foodidu (فوديدو) is a free website and app for promo codes, restaurant deals and places to eat in Egypt and the GCC. What it offers and how codes are checked.',
  ab_h1 => 'About Foodidu',
  ab_lead => 'Foodidu (فوديدو) is a free website and app that helps people in Egypt and the GCC save on food and shopping: promo codes for restaurants, grocery delivery and online stores, plus restaurants, cafés and deals near you in Cairo.',
  ab_web_h => 'The website: foodidu.com',
  ab_web_p => "foodidu.com lists promo codes and discounts for {brands} in three groups: restaurants, groceries and online shopping. Every code shows its conditions up front (first order, minimum amount, app only). The site also has first-order codes, offers that come back on a fixed weekday, a code finder and a blog. It works in Arabic and English, and you don't need an account.",
  ab_app_h => 'The app: iPhone and Android',
  ab_app_p => 'The Foodidu app shows restaurants and cafés near you in Cairo with their opening hours and menus, their offers and limited-time deals, weekly deals, promo codes and Foodidu Picks. It is free and comes in Arabic, English, Spanish, French, German, Russian and Chinese.',
  ab_shots_h => 'Screens from the app',
  shot_home => 'Foodidu app home screen with search and food categories', shot_near => 'Foodidu app: restaurants and cafés near you',
  shot_deals => 'Foodidu app: restaurant deals and offers', shot_codes => 'Foodidu app: promo codes', shot_weekly => 'Foodidu app: weekly deals', shot_place => 'Foodidu app: a restaurant page with its hours, menu, directions and phone number',
  ab_check_h => 'How we check codes',
  ab_check_p => 'Codes come from the brands themselves and their official channels, and our team checks them by hand. When a code was checked recently, its page shows "Checked by Foodidu" with the date of the check. Brands can change or end an offer at any time, so every code shows its conditions next to it.',
  ab_biz_h => 'Foodidu Business',
  ab_biz_p => 'For restaurants and cafés in Egypt, {link} offers a QR menu, a loyalty program, an ordering website, help on Google Maps and visibility on Foodidu.',
  ab_links_h => 'Official links', ab_links_p => "Foodidu's official website, apps and accounts:", ab_logo_p => 'The official Foodidu logo:', ab_logo_alt => 'Official Foodidu logo',
  ab_l_site => 'Website', ab_l_ios => 'iPhone app (App Store)', ab_l_android => 'Android app (Google Play)', ab_l_wa => 'WhatsApp channel',
  ab_faq_h => 'Questions about Foodidu',
  ab_q2 => 'Is Foodidu free?', ab_a2 => "Yes. The website and the app are free, and you can copy any code on the website without an account.",
  ab_q3 => 'Does Foodidu have an app?', ab_a3 => 'Yes: for iPhone on the App Store and for Android on Google Play. Search for "Foodidu" or "فوديدو".',
  ab_q4 => 'Where does Foodidu work?', ab_a4 => "The promo codes cover Egypt and the GCC. The app's restaurants, cafés and deals are in Cairo.",
  ab_q5 => 'How does Foodidu check its codes?', ab_a5 => 'Our team checks codes by hand. Every code shows its conditions, and a recently checked code shows the date of the check on its page.',
  ab_q6 => 'How can a restaurant work with Foodidu?', ab_a6 => 'Through {link}: send an exclusive promo code for Foodidu users, or ask for a QR menu, a loyalty program or an ordering website. It starts free.',
  nav_best => 'Best restaurants',
  of_nav => 'Restaurant offers today', of_h1 => 'Restaurant offers in Egypt', of_title => 'Restaurant Offers in Egypt: Coupons & Bank Deals',
  of_desc => '{n} from restaurants and cafés in Egypt in one place, up to {max}% off: discount coupons, bank card deals and weekly offers, each with its source and end date.',
  of_lede => '{n}, up to {max}% off, each with a link to its source.',
  of_checked => 'Prices checked on {date}', of_eyebrow => 'Offers', of_kinds => 'What are you in the mood for?',
  of_res => 'Search results', of_res_go => 'See the offer', of_res_none => 'No offers for that yet. Try a kind of food or an area, like sushi or Maadi.',
  of_top => 'The biggest savings', of_top_sub => 'The highest discounts right now, from different places.', of_all => 'All offers',
  of_buy_note => '<b>How it works:</b> buy the coupon from Waffarha first, then show it at the place. Waffarha sells the coupon, not Foodidu.',
  of_buy => 'Buy from Waffarha', of_until => 'Until {date}', of_save => '<bdi>{p}%</bdi> off', of_deal => '{price} EGP instead of {was}', of_more => '+{n} more on the coupon page', of_branches => 'Cairo and other cities',
  of_one => 'One per customer', of_etisalat => 'Etisalat money wallet only', of_all_areas => 'All areas', of_areas => 'Filter by area', of_empty => 'No offers here right now. New ones are on the way.', of_none_area => 'No offers in this area right now. Try another one.',
  of_cat_title => '{cat}: offers in Egypt', of_cat_desc => '{n} on {cat} in Egypt, up to {max}% off. See the price before and after, the areas, the end date and where to buy each coupon.',
  of_cat_lede => '{n}, up to {max}% off. Pick your area to see what is near you.',
  of_bank_h1 => 'Bank card restaurant offers', of_bank_title => 'Bank Card Restaurant Offers in Egypt', of_bank_desc => 'Restaurant discounts in Egypt with NBK, ABK, Banque Misr, NBE and QNB cards, up to {max}% off, with each offer\'s conditions, end date and source.',
  of_bank_lede => 'Discounts of up to {max}% when you pay with your bank card. Check the card type before you order.', of_bank_sub => 'Have an NBK, ABK or Banque Misr card? Look here first.', of_bank_all => 'All bank offers', of_source => "Bank's page", of_nodate => 'No end date given', of_check => 'Confirm with the bank',
  of_ig => 'Fresh offers picked by Foodidu', of_ig_chip => 'Fresh offers', of_ig_sub => 'Announced by the restaurants themselves. We have not tried the codes, so confirm with the restaurant before you order.', of_code => 'Code:', of_pick => 'Picked by', of_on => 'On', of_only => 'Only on', of_add => 'Your offer here', of_add_p => 'Own a restaurant or café? Put your offer or code in front of people about to order.', of_add_btn => 'Add my restaurant', of_add_first => '{n} for new accounts, one per app.', of_add_finder => 'Find the code', of_ph_note => 'Food photos are for illustration.', ph_note => 'Photos are for illustration.', of_posted => 'Posted {date}', of_ig_post => 'See the offer',
  of_ny => "New Year's Eve", of_ny_sub => 'Dinners and brunch, price per person.', of_person => 'per person', of_details => 'Details', of_direct => 'Straight from the restaurant', of_direct_sub => 'Offers on the restaurant\'s own menu, with no coupon to buy.',
  of_q1 => 'How do Waffarha coupons work?', of_a1 => 'You buy the coupon on Waffarha at the price shown, then use it at the restaurant before its end date. Read the conditions on the coupon page before you pay: some coupons are for dine-in only or for certain branches.',
  of_q2 => 'Are the prices up to date?', of_a2 => 'We checked them on {date}. Prices can change, so the price on the source page is the one that counts.',
  of_q3 => 'What happens when an offer ends?', of_a3 => 'It leaves this page by itself the day after its end date.',
  dd_nav => 'Day deals', dd_eyebrow => 'Weekly day deals', dd_title => 'Deals that come back every week',
  dd_all => 'All day deals', dd_every => 'Every', dd_today => 'Today!', dd_source => 'Source', dd_open => 'See the offer', dd_call => 'Call', dd_free => 'free', dd_for => '{a} for {b}',
  dd_note => "Prices can change, so check the brand's app before you order.",
  dd_page_title => 'Weekly Day Deals: {brand} {day} Offer & More', dd_page_title0 => 'Weekly Day Deals in Egypt',
  dd_page_desc => 'Restaurant offers that come back on the same day every week, like the {brand} {day} offer. See each day\'s deals and where each offer comes from.',
  dd_h1 => 'Weekly day deals', dd_lede => "Offers that come back on the same day every week. We add each one from the brand's official page and link to it.",
  dd_day_h2 => '{day} deals', dd_q => 'What is the {brand} {day} offer?', dd_brand_h2 => '{brand} {day} offer', dd_brand_h2s => '{brand} weekly offers',
  dd_know => 'Know a weekly deal we missed?', dd_know_p => "Send it to us on Facebook or Instagram and we'll add it after checking the brand's official page.",
  dd_empty => 'No day deals yet. Check back soon.',
  ro_card_save => 'Save up to', ro_more => 'More restaurant offers and codes', b_all_cat => 'All {cat} codes',
  fo_title => 'First Order Promo Codes: Restaurants, Groceries & More', fo_h1 => 'First order promo codes',
  fo_desc => '{n} first-order promo codes from {list} and more. Copy a code and use it on the first order of your new account in Egypt or the GCC.',
  fo_lede => 'Every code that works on your first order, in one place: {n} from {b}. They are for new accounts on each app or website.',
  fo_how => 'How to use a first-order code', fo_s1 => 'Create a new account', fo_s1p => 'Sign up on the app or website. These codes are usually for numbers and emails that have not ordered before.',
  fo_s2 => 'Add your order', fo_s2p => 'Check the conditions under the code: some need a minimum order amount.', fo_s3 => 'Paste the code before you pay', fo_s3p => 'Copy the code here and paste it in the promo code field at checkout.',
  fo_q1 => 'What is a first-order promo code?', fo_a1 => 'A code that gives you a discount on the first order from your account on an app or website. It usually stops working after that first order.',
  fo_q2 => 'Can I use more than one first-order code?', fo_a2 => 'Yes, one per app: each app has its own first-order code. You usually cannot combine two codes in the same order.',
  fo_q3 => 'Why is my first-order code not working?', fo_a3 => 'Usually because the account or phone number already placed an order, or the order is below the minimum amount. Check the conditions under each code.',
  fo_all => 'All first-order codes',
  c_rest_title => 'Restaurant menu offers (no code needed)', c_rest_sub => 'Deals from official restaurant menus, with the menu price for comparison.',
  ro_all => 'All {name} offers', ro_save => 'Save {p}%', ro_was => 'instead of {was}', egp => 'EGP', ro_from => 'from {min} EGP',
  ro_h1 => '{name} offers', ro_lede => '{count} from {min} EGP, saving up to {max}% on the menu price.',
  ro_checked => 'Prices checked by Foodidu on {date}', ro_order => 'Order from {name}', ro_call => 'Call {phone}',
  ro_how => 'How to order {name} offers', ro_s1 => "Open {name}'s menu", ro_s1p => 'On the website, go to the Offers section.',
  ro_s2 => 'Pick your offer', ro_s2p => 'Add the offer you want to your cart.', ro_s3 => 'Order or call', ro_s3p => 'Check out online or call {phone} to order.',
  ro_q1 => 'What are the {name} offers?', ro_a1 => '{name} currently lists {count} on its menu: {list}.',
  ro_q2 => 'What is the cheapest {name} offer?', ro_a2 => '{offer} for {price} EGP: {items}.',
  ro_q3 => 'How do I order {name} offers?', ro_a3 => 'From the Offers section of the {name} menu online, or by calling {phone}.',
  ro_q4 => 'Do the prices change?', ro_a4 => 'These prices are from the official {name} menu on {date} and can change, so check the menu before you order.',
  ro_src => 'Prices from the official {name} menu. They can change.', ro_valid => 'Offers valid until {date}',
  ro_checked_fb => 'Prices from the official {name} Facebook page, checked by Foodidu on {date}',
  ro_a1_fb => '{name} currently has {count} on its official Facebook page: {list}.',
  ro_a4_fb => 'These prices are from the official {name} Facebook page on {date} and can change, so check with the branch before you order.',
  ro_src_fb => 'Prices from <a href="{url}" rel="nofollow noopener" target="_blank">the official {name} post on Facebook</a>. They can change.',
  ro_call_branch => 'Call {branch}: {phone}', ro_branch => '{branch} ({place}) on {phone}', ro_a3_br => 'By calling the nearest {name} branch: {branches}.',
  ro_bs1 => 'Pick the nearest branch', ro_bs1p => '{branches}.', ro_bs2 => 'Call the branch', ro_bs2p => 'Ask for the offer by its name.',
  ro_bs3 => 'Confirm the price', ro_bs3p => 'Prices can change, so ask for the final price before you confirm your order.',
  ft_label => 'Featured offer', ft_sponsored => 'Sponsored', ft_until => 'until {date}',
  ft_rest_title => '{name} offers: save up to {p}%', ft_rest_text => '{n} on the menu from {min} EGP', ft_rest_cta => 'See the offers',
  ft_code_title => '{name} promo code', ft_code_cta => 'Get the code',
  band_title => 'Own a restaurant or food brand?', band_text => 'Foodidu Business is for restaurants and cafés: a QR menu, a loyalty program, your own ordering website, your restaurant on Google Maps, and your promo code in front of people who are about to order. The Starter plan is free: a page with your code on Foodidu and a basic QR menu, in exchange for an exclusive promo code for Foodidu users.', band_btn => 'Discover Foodidu Business',
  faq_eyebrow => 'FAQ', faq_title => 'Questions, answered',
  # codes page
  c_title => 'All Promo Codes: Restaurants, Groceries & Shopping',
  c_desc => 'Browse every Foodidu promo code in one list: restaurants like KFC and Pizza Hut, grocery apps like Rabbit and Breadfast, and noon for online shopping.',
  c_h1 => 'All promo codes', c_lede => 'Every Foodidu code in one place: {n} across restaurants, grocery apps and online shopping in Egypt and the GCC.',
  c_group_restaurants => 'Restaurant promo codes', c_group_groceries => 'Grocery promo codes', c_group_shopping => 'Online shopping promo codes',
  c_empty => 'No codes match this filter.', c_filters => 'Filter codes',
  # brand page
  nocode => 'No code needed', nocode_go => 'Order', nocode_aria => '{name}: no code needed, order from {where}',
  nocode_shop => 'Shop', nocode_shop_aria => '{name}: no code needed, shop on {where}',
  pk_star => 'Foodidu recommends',
  cf_title => 'Promo Code Finder: Paste a Product Link, Get the Code', cf_nav => 'Promo code finder', cf_hint => 'Got a product link? Paste it and get the code',
  cf_desc => 'Found a product on Amazon, noon, iHerb or another store? Paste its link and see the promo codes for that store, with their terms. Free and private.',
  cf_h1 => 'Paste a product link, get the promo code', cf_lede => "Choose your product in any store we cover, paste its link here, and we'll show you that store's codes and take you back to the product.",
  cf_label => 'Product link', cf_go => 'Find the code', cf_private => "The link stays in your browser: we don't save it or send it anywhere.",
  cf_how => 'How it works', cf_s1 => 'Choose your product', cf_s1p => 'Open it on the store, in the browser or the app, and copy its link.', cf_s2 => 'Paste the link here', cf_s2p => 'We read the store from the link and show its codes and their terms.',
  cf_s3 => 'Copy the code and buy', cf_s3p => 'Copy the code, open the product, and add the code at checkout.', cf_stores => 'Stores this tool covers',
  cf_q1 => 'How does the tool work?', cf_a1 => 'It reads the store from the link and shows the codes we have for that store, with their terms. Everything happens in your browser.',
  cf_q2 => 'Does the code work on every product?', cf_a2 => 'Not always. Every code has its own terms, so read them under the code and check the discount at checkout before you pay.',
  cf_q3 => 'Why does it say a short Amazon link is not supported?', cf_a3 => 'Links like amzn.eu from the Amazon app hide the product. Open the link in your browser, then copy the long link from the address bar.',
  cf_q4 => 'Does Foodidu earn from this?', cf_a4 => 'Some buttons are affiliate links, and we say so next to them: Foodidu may earn a commission on qualifying purchases, at no extra cost to you. The price is the same.',
  cf_js_bad => "This doesn't look like a link. Copy the product link from the address bar or the share button.", cf_js_none => "We don't have a code for this store yet.", cf_js_all => 'Browse all promo codes',
  cf_js_short => "This is a short Amazon link, so we can't read the product from it. Open it in your browser, then copy the long link from the address bar and paste it here.",
  cf_js_other => 'We only cover amazon.eg, and this link is from another Amazon store.', cf_js_noasin => 'This is an Amazon page, not a product. Open the product itself and copy its link.',
  cf_js_open => 'Open the product', cf_js_copy => 'Copy the link', cf_js_copied => 'Copied', cf_js_found => 'Codes for {store}',
  cf_js_aff => 'Affiliate link: Foodidu may earn a commission on qualifying purchases, at no extra cost to you.', cf_js_ref => 'This link carries our iHerb Rewards code, so you can save it or share it. Foodidu may earn iHerb credit from it.',
  cf_js_post => 'A ready post for Facebook, Instagram and TikTok', cf_js_pname => 'Product name (optional)', cf_js_pname_ph => 'e.g. Samsung earbuds',
  cf_js_fb => 'Facebook', cf_js_ig => 'Instagram / TikTok', cf_js_copy_post => 'Copy the post',
  cf_js_post_note => "Instagram and TikTok don't open links in a post, so that post names the code and Foodidu instead of a link.",
  cf_js_amz_disc => '#ad As an Amazon Associate, Foodidu earns from qualifying purchases.',
  cf_js_h_name => '🛍️ {name} from {store}', cf_js_h_code => '🛍️ {store} promo code', cf_js_h_plain => '🛍️ Check out this product on {store}',
  cf_js_code => '🎟️ Promo code: {code}', cf_js_offer => '✅ {offer}', cf_js_link => '🛒 Product link: {link}',
  cf_js_amz => '🛒 The product, with Amazon coupons and deals: {link}', cf_js_how => '📌 Add the code at checkout, before you pay.',
  cf_js_more => '🔎 More {store} codes: {page}', cf_js_more_ig => '🔎 More promo codes on foodidu.com', cf_js_amz_ig => '🔎 Amazon coupons and deals on foodidu.com',
  cf_js_tag_code => '#PromoCode #{tag}PromoCode #Coupon #Foodidu', cf_js_tag_deal => '#Deals #{tag}Deals #Foodidu',
  nocode_picks => 'Our picks', nocode_picks_aria => '{name}: no code needed, see the products Foodidu picked',
  b_seasons => '{name} sale seasons', b_season_next => 'Next up', b_season_read => 'Read the guide',
  b_tips => 'Ways to save more on {name}',
  pk_h2 => 'Foodidu picks on Amazon', pk_go => 'See it on Amazon', pk_eyebrow => 'Amazon Egypt', pk_all => 'All Amazon picks',
  pk_note => 'Products we picked on Amazon Egypt. These are affiliate links: Foodidu may earn a commission on qualifying purchases, at no extra cost to you. Prices change on Amazon, so check the price on the product page.',
  pk_asof => 'as of {when}, Cairo time', pk_details => 'Details',
  pk_live => 'Product prices and availability are accurate as of the date and time shown and are subject to change. Any price and availability information displayed on Amazon.eg at the time of purchase will apply to the purchase of the product. Some content on this site comes from Amazon: it is provided "as is" and may change or be removed at any time.',
  ad_eyebrow => 'Amazon Egypt deals', ad_h2 => "Today's Amazon deals: flash sales and discounts", ad_all => 'All Amazon deals',
  ad_sub => 'Open the deals on Amazon Egypt by category. Offers change all the time, and not every product you see there is discounted.',
  ad_kicker => 'Flash sale', ad_flash_h => "Lightning deals and today's offers", ad_flash_btn => 'Open the flash deals',
  ad_flash_p => 'Limited-time deals that Amazon adds all day. Each one ends when its time or its stock runs out, so check back often.',
  ad_cats_h => 'Deals by category', ad_see => 'See the deals', ad_see_aria => 'See the deals: {name}, on Amazon',
  ad_note => 'These are affiliate links: Foodidu may earn a commission on qualifying purchases, at no extra cost to you. Amazon sets the discounts and they change all the time, so check the price on the product page.',
  blog_nav => 'Blog', blog_h1 => 'Foodidu blog', blog_eyebrow => 'From the blog', blog_all => 'All articles', blog_read => 'Read the article', blog_title => 'Foodidu Blog: Saving Guides, Sale Dates and Promo Codes',
  blog_desc => 'Guides to save on food delivery, groceries and online shopping in Egypt and the GCC: sale season dates, how promo codes work, and which codes to use.',
  blog_lede => 'Practical guides to pay less: sale season dates, how promo codes work, and the codes we test ourselves.',
  blog_by => 'By the Foodidu team', blog_author => 'Foodidu team', blog_pub => 'Published {date}', blog_upd => 'Updated {date}', blog_toc => 'In this article', blog_codes => 'Codes in this article',
  blog_draft => 'Draft: this article is hidden from Google and not linked from any page until it is published.',
  blog_ended => 'This season ended on {date}. The codes in this article come straight from their pages on Foodidu, and we will update the rest for the next season.',
  wa_title => 'New codes on WhatsApp', wa_text => 'Follow the Foodidu channel on WhatsApp to get new promo codes and deals as soon as we add them.', wa_btn => 'Follow on WhatsApp',
  nocode_item => 'an offer with no code needed ({offer})', b_a1_mixed => '{name} offers on Foodidu: {list}.', b_nst1p_self => 'Open it on your phone or in your browser.',
  b_h1_nocode => '{name} discount', b_how_nocode => 'How to get the {name} discount', b_faq_nocode => '{name} discount: FAQ', b_side_nocode => 'Your {name} discount',
  b_nst1 => 'Open {where}', b_nst1p => 'Use the button on this page or open it yourself.', b_nst2 => 'Order as usual', b_nst2p => 'Add what you want to your cart.',
  b_nst3 => 'The discount applies by itself', b_nst3p => 'No code needed: the discount shows at checkout when your order meets the conditions.',
  b_nq1 => 'Do I need a {name} promo code?', b_na1 => 'No. {offer}: the discount applies by itself on {where}.', b_na1s => 'No. {offer}. {terms}',
  b_nq3 => 'Are there any conditions?', b_nq4 => "Why don't I see the {name} discount?", b_na4 => 'Check that your order meets the conditions and that you are ordering on {where}. Offers are set by {name} and can change or end at any time.',
  b_h1 => '{name} promo code', b_f_region => 'Works in', b_f_where => 'Use it on', b_f_checked => 'Checked by Foodidu', b_f_cost => 'On Foodidu', b_go => 'Go to {name}',
  b_how => 'How to use your {name} code', b_st1 => 'Copy the code', b_st1p => 'Tap “Copy code” to copy {code}.',
  b_st2 => 'Open {where}', b_st2p => 'Add what you want to your cart as usual.',
  b_st3 => 'Paste it at checkout', b_st3p => 'Paste the code in the promo code or voucher field. The discount applies when your order meets the conditions.',
  b_about => 'About {name}', b_faq => '{name} code: FAQ',
  b_q1 => 'What is the {name} promo code?', b_a1 => 'The {name} code on Foodidu is {code}: {offer}.',
  b_q2 => 'How do I use the {name} code?', b_a2 => 'Copy {code}, open {where}, add your order to the cart and paste the code in the promo code field at checkout.',
  b_q3 => 'Are there any conditions?', b_q4 => "Why isn't the {name} code working?",
  b_a4 => 'Check that your order meets the conditions (for example first order only or a minimum amount) and that you typed the code exactly as shown. Offers are set by {name} and can change or end at any time. If it still fails, try another code on Foodidu.',
  b_note => 'Offers are set by {name} and can change or end without notice. Brand names and logos belong to their owners.',
  b_side_code => 'Your {name} code', b_side_cats => 'Browse by category', b_related => 'More {cat} codes', b_related_over => 'Codes you can use now', b_terms => 'Conditions',
  b_h1_multi => '{name} promo codes', b_side_codes => 'Your {name} codes', b_st1p_multi => 'Tap “Copy code” next to the code you want to use.',
  b_a1_multi => '{name} codes on Foodidu: {list}.', checked_short => 'Checked {date}', h_fact_checked => 'Checked {date}', h_fact_checked_n => '{n} codes checked {date}',
  cat_def_restaurants => 'restaurant', cat_def_groceries => 'grocery', cat_def_shopping => 'shopping',
  # Foodidu Business (/business/)
  biz_start => 'Start free', biz_quote => 'Get a quote', biz_plans_btn => 'See the plans', biz_join => 'Apply now',
  biz_svc_eyebrow => 'Our services', biz_svc_title => 'We get your food seen',
  biz_svc_sub => 'Three things a restaurant needs to be noticed, done by one team.', biz_ag_cta => 'Ask about it on WhatsApp', biz_fr_reel => 'Reel', biz_fr_post => 'Post', biz_fr_ad => 'Sponsored',
  biz_gal_eyebrow => 'Gallery', biz_gal_all => 'All', biz_gal_more => 'Show all the photos', biz_nav_gallery => 'Gallery', biz_nav_work => 'Our work',
  biz_soft => 'Software', biz_tools_eyebrow => 'Software & tools', biz_tools_title => 'Then we turn the attention into orders', biz_tools_sub => 'Tools we build and run for your restaurant. Each one has its own page.', biz_plan_more => 'What is included',
  biz_plans_eyebrow => 'Plans', biz_plans_title => 'Start free, grow when you are ready',
  biz_plans_sub => 'Choose a plan below, send the form, and our team will get back to you with the details and the right price for your restaurant.', biz_plan_tag => 'Includes loyalty', biz_plan_cta => 'Choose this plan',
  biz_form_title => 'Tell us about your restaurant', biz_feats_title => 'What you get', biz_new => 'New', biz_how_title => 'How we start', biz_other_title => 'More for your restaurant',
  biz_cta_title => 'Ready to grow your restaurant?', biz_cta_text => 'Start free with an exclusive promo code for Foodidu users, and add the tools you need when you need them.',
  biz_tick1 => 'Start free', biz_tick2 => 'Arabic and English', biz_tick3 => 'Nothing for customers to download',
  biz_more => 'Learn more', biz_nav_plans => 'Plans', biz_nav_services => 'Services', biz_form_text => 'Tell us what your restaurant needs. Our team reviews every request and gets back to you with the next steps.',
  biz_form_t1 => 'No commitment', biz_form_t2 => 'Start with one service', biz_form_t3 => 'Add more whenever you like',
  biz_foot_blurb => 'Marketing and tools for restaurants and cafés: social media, ads and video, a QR menu, a loyalty program, an ordering website and visibility on Foodidu.', biz_foot_svc => 'Services', biz_foot_main => 'Promo codes on Foodidu',
  biz_mock_menu => 'Example: a QR menu on a phone', biz_mock_card => 'Example: a digital loyalty card', biz_mock_stand => 'Example: a QR code on a table', biz_mock_web => 'Example: an ordering website', biz_mock_tk => 'Example: a promo code on Foodidu', biz_mock_maps => 'Example: a restaurant on Google Maps',
  qr_nav => 'Free QR code', qr_pill => 'Free tool', qr_link => 'Your menu link or any link', qr_link_hint => 'A website, a PDF on Google Drive, a Facebook or Instagram page, or a WhatsApp number like 01012345678.', biz_search_o => 'QR menu, loyalty, ordering website and Google Maps for restaurants',
  qr_name => 'Restaurant name', qr_name_ph => 'Your restaurant', qr_table => 'Table number', qr_text => 'Text under the code',
  qr_text_def => 'Scan for the menu', qr_style => 'Card style', qr_style_sun => 'Foodidu yellow', qr_style_white => 'Simple white',
  qr_color => 'Code colour', qr_c_brown => 'Brown', qr_c_black => 'Black', qr_c_green => 'Green',
  qr_c_red => 'Red', qr_c_blue => 'Blue', qr_didu => 'Put Didu on the card', qr_credit => 'Write “Foodidu Business” under the card',
  qr_preview => 'Preview', qr_sample_alt => 'Example QR code', qr_sample => 'This is an example. Paste your menu link to make your code.', qr_dl_card => 'Download the card (PNG)',
  qr_dl_code => 'Code only (PNG)', qr_print => 'Print 4 cards', qr_private => 'Your link stays on your device: the code is made in your browser and nothing is sent to us.', qr_how_title => 'How it works',
  qr_tips_title => 'Tips before you print', qr_up_title => 'Want a menu you can change without a new code?', qr_up_text => 'This code always opens the same link. With a Foodidu QR menu you update dishes and prices any time, and the code on your tables stays the same.', qr_up_btn => 'See the QR menu',
  qr_band_title => 'Free: make a QR code for your menu', qr_band_text => 'Paste your menu link and print a table card in seconds, with no sign-up.', qr_band_btn => 'Make my code', qr_js_word => 'MENU',
  qr_js_table => 'Table {n}', qr_js_bad => 'Enter a full link, like https://instagram.com/yourpage', qr_js_long => 'This link is too long for a QR code. Use a shorter link.', qr_js_sample => 'This is an example. Paste your menu link to make your code.',
  qr_js_ready => 'Your code is ready. Scan it with your phone to test it before printing.', qr_js_credit => 'Foodidu Business',
  anim_alt => 'Animation: how Foodidu Business helps a restaurant, from a promo code on Foodidu to a QR menu, online orders, loyalty stamps and real reviews on Google Maps', anim_play => 'Play the animation', anim_pause => 'Pause the animation',
  biz_work_eyebrow => 'Our work', f_opt => 'optional', biz_form_time => 'Takes under a minute', f_phone_wa => 'Mobile number (WhatsApp)', f_notes => 'Anything to add?', f_plan_clear => 'Remove the plan',
  biz_work_other => 'النسخة العربية', biz_work_title => 'Websites we designed and built', biz_examples => 'Examples',
  biz_work_sub => 'Open any of them and try it the way a customer would, on your phone or your laptop.',
  biz_guide_toc => 'In this guide', biz_guide_more => 'More free guides',
  biz_aud_tools => 'What Foodidu Business gives you', biz_aud_more => 'More from Foodidu Business', biz_all_svc => 'All the services',
  foot_biz_wa => 'Restaurants, WhatsApp us:', biz_wa_msg_maps => 'Hi Foodidu Business, I would like to put my restaurant on Google Maps.',
  biz_wa_btn => 'Chat with us on WhatsApp', biz_wa_float => 'Chat with Foodidu Business on WhatsApp',
  biz_wa_msg_info => 'Hi Foodidu Business, I would like to know more about your services for my restaurant.', biz_wa_msg_menu => 'Hi Foodidu Business, I would like an online menu for my restaurant.',
  qr_nomenu => 'No menu link yet? <a href="{wa}" target="_blank" rel="noopener" data-track="business_whatsapp_click">Chat with us on WhatsApp</a> and we will make your online menu.',
  p_form_sub => 'Fields marked * are required.', f_services => 'Services you are interested in', f_plan => 'Plan', f_plan_ph => 'Not sure yet',
  f_business => 'Business name', f_contact => 'Contact person', f_contact_hint => 'Arabic or English letters only.', f_phone => 'Phone number', f_email => 'Email address',
  f_location => 'Business location', f_location_ph => 'e.g. Nasr City, Cairo', f_type => 'Business type', f_type_ph => 'Select business type',
  f_restaurant => 'Restaurant', f_cafe => 'Café', f_cloud => 'Cloud kitchen', f_truck => 'Food truck', f_bakery => 'Bakery', f_other => 'Other',
  f_desc => 'Tell us about your business', f_desc_ph => 'Your cuisine, branches and the offer you have in mind', f_web => 'Website or social page (optional)',
  f_submit => 'Send application', f_privacy => 'We only use these details to review your application.',
  # legal
  pr_seo => 'Foodidu Privacy Policy: How We Use Your Data',
  pr_title => 'Privacy Policy', pr_desc => 'How Foodidu collects, uses and protects your information, which services we use, and the choices you have about your data. The site itself sets no cookies.',
  te_seo => 'Foodidu Terms & Conditions for Using the Site',
  te_title => 'Terms & Conditions', te_desc => 'The terms that apply when you use Foodidu and its promo codes, including code availability, accuracy and your responsibilities.',
  rf_seo => 'Foodidu Refund and Exchange Policy', rf_nav => 'Refund policy',
  rf_title => 'Refund & Exchange Policy', rf_desc => 'When a business that paid for a Foodidu Business service gets its money back or can change the service, how to ask, and how long it takes.',
  ct_mail_h => 'Email', ct_mail_p => 'Write to us at', ct_addr_h => 'Address',
  updated => 'Last updated: {date}',
  # home faq
  q1 => 'What is Foodidu?', a1 => 'Foodidu (فوديدو) is a free website and app. The website collects promo codes and discounts for restaurants, grocery apps and online shopping in Egypt and the GCC, in Arabic and English. The app, for iPhone and Android, shows restaurants, cafés and deals near you in Cairo.',
  q2 => 'Is Foodidu free?', a2 => "Yes. You don't need an account. Copy any code and use it directly in the brand's app or website.",
  q3 => 'How do I use a promo code?', a3 => "Tap Copy on the code, open the brand's app or website, add your order to the cart and paste the code in the promo code field at checkout.",
  q4 => "Why didn't a code work?", a4 => 'Most codes have conditions, such as first order only or a minimum order amount, and brands can change or end offers at any time. Check the conditions on the code page and make sure you typed it exactly.',
  q5 => 'How can my restaurant appear on Foodidu?', a5 => 'Start free on <a href="{partners}">Foodidu Business</a>: send us an exclusive promo code for Foodidu users and our team will contact you.',
  q6 => 'How does Foodidu check its codes?', a6 => 'Codes come from the brands themselves and their official channels, and our team checks them by hand. Every code shows its conditions next to it, and a recently checked code shows "Checked by Foodidu" with the date of the check.',
 },
 ar => {
  skip => 'تخطَّ إلى المحتوى', home => 'الرئيسية', menu => 'القائمة', mainnav => 'القائمة الرئيسية',
  nav_codes => 'أكواد الخصم', nav_offers => 'العروض', nav_groc => 'بقالة', nav_shop => 'تسوق', nav_partner => 'لأصحاب المطاعم',
  copy => 'انسخ', copy_code => 'انسخ الكود', copied => 'تم النسخ', copy_aria => 'انسخ الكود {code}',
  copiedToast => 'تم نسخ الكود {code}، الصقه عند الدفع.', copyFail => 'تعذّر النسخ، حدّد الكود وانسخه يدوياً.',
  details => 'التفاصيل', exclusive => 'حصري', eg => 'مصر', gcc => 'الخليج', all => 'الكل', all_regions => 'كل الدول',
  noResults => 'لا يوجد كود أو عرض بهذا الاسم حالياً.', search_label => 'ابحث عن كود أو عرض', search_ph => 'كنتاكي، نون، سوشي…', search_btn => 'بحث',
  srCodes => 'أكواد خصم', srOffers => 'عروض', srGuide => 'أفضل الأماكن', srAll => 'كل النتائج ({n})', goSite => 'افتح الموقع',
  sending => 'جارٍ الإرسال…', formOk => 'شكراً لك! تم إرسال طلبك، وسيتواصل معك فريقنا قريباً.',
  formErr => 'عذراً، تعذّر إرسال طلبك. حاول مرة أخرى بعد قليل.',
  logo_alt => 'شعار {name}',
  foot_blurb => 'Foodidu (فوديدو): أكواد وكوبونات خصم للمطاعم والبقالة والتسوق أونلاين في مصر والخليج.',
  foot_codes => 'أكواد الخصم', foot_code_link => 'كود خصم {name}', foot_all => 'كل أكواد الخصم', privacy => 'سياسة الخصوصية', terms => 'الشروط والأحكام',
  foot_sister => 'من نفس الفريق: {link} — أكواد خصم متراجعة لنون واي هيرب وديفاكتو وبوما وغيرهم في مصر والخليج', foot_sister_name => 'ديلورا',
  made => 'صُنع بحب لعشّاق الأكل.', disclaimer => 'أسماء وشعارات العلامات التجارية مملوكة لأصحابها. بصفتنا شريكاً في برنامج أمازون للشركاء، يحصل Foodidu على عمولة من عمليات الشراء المؤهلة.',
  h_title => 'Foodidu – أكواد وكوبونات خصم في مصر والخليج',
  h_desc => 'أكواد خصم كنتاكي وبيتزا هت ونون ورابيت وبريدفاست وغيرها في مكان واحد وباللغتين. انسخ الكود واعرف الشروط ووفّر على طلبك القادم.',
  h_display => 'كل أكلة<br> <em>بسعر أحلى</em>',
  h_kw => 'أكواد خصم وعروض أكل في مصر والخليج',
  h_lede => 'انسخ أكواد خصم كنتاكي وبيتزا هت ورابيت ونون وغيرها، مع توضيح الشروط قبل أن تطلب. مجاناً وبدون تسجيل.',
  h_lede_of => 'أكواد خصم كنتاكي وبيتزا هت ورابيت ونون وغيرها، ومعها {n} على المطاعم، والشروط واضحة قبل أن تطلب. مجاناً وبدون تسجيل.',
  h_fact_free => 'مجاني وبدون تسجيل', h_top => 'اخترناها لك', h_orbit => 'براندات مشهورة على Foodidu',
  h_cats => 'تصفّح الأكواد والعروض', h_c_offers => 'عروض المطاعم', h_c_restaurants => 'أكواد مطاعم', h_c_groceries => 'أكواد بقالة', h_c_shopping => 'أكواد تسوق', h_c_first => 'أكواد أول طلب', h_c_ksa => 'أكواد السعودية', h_c_link => 'عندك لينك منتج؟',
  h_feat_eyebrow => 'أكواد مختارة', h_feat_title => 'أقوى الأكواد عندنا', h_feat_sub => 'اضغط على الكود لنسخه، ثم الصقه عند الدفع.', h_see_all => 'عرض كل الأكواد ({n})',
  h_brands_eyebrow => 'العلامات التجارية', h_brands_title => 'كل العلامات على Foodidu', h_brands_sub => 'اضغط على أي علامة لترى أكوادها وطريقة استخدامها.',
  home_logo => 'الصفحة الرئيسية لـ Foodidu', menu_more => 'حمّل التطبيق مجانًا',
  app_desc => 'تصفّح المطاعم والكافيهات القريبة منك، واطّلع على مواعيد العمل والمنيو، واغتنم العروض المحدودة، كل ذلك في تطبيق واحد.',
  app_eyebrow => 'في التطبيق فقط', app_title => 'اكتشف المطاعم القريبة منك',
  app_sub => 'مطاعم وكافيهات القاهرة حسب المسافة، والمفتوح منها الآن.',
  app_d1 => 'الأقرب إليك أولاً', app_d2 => 'ترشيحات على ذوقك', app_d3 => 'المنيو والمواعيد والاتجاهات', app_d4 => 'تنبيه بالعروض الجديدة',
  app_get => 'مجاناً وبدون تسجيل', app_qr => 'كود QR لتحميل تطبيق فوديدو',
  gm_food => 'أماكن تستحق التجربة', gm_out => 'ناوي تاكل برّه؟', gm_kind => 'الأعلى تقييمًا: {cat}', gm_area => 'أفضل المطاعم حسب منطقتك', gm_sub => 'قوائم مرتبة حسب تقييم جوجل وعدد التقييمات. آخر مراجعة {date}.',
  gd_eyebrow => 'دليل المطاعم', gd_title => 'أفضل المطاعم في منطقتك', gd_sub => 'مرتبة حسب تقييم جوجل وعدد من قيّموا. آخر مراجعة {date}.', gd_all => 'كل المناطق', gd_kinds => 'أفضل الأماكن حسب نوع الأكل', gd_first => 'الأول:',
  gp_small => 'احصل عليه من', gp_big => 'Google Play', as_small => 'حمّله من', as_big => 'App Store', foot_app => 'حمّل التطبيق',
  org_desc => 'موقع وتطبيق مجانيان لأكواد الخصم وعروض المطاعم وأماكن الأكل في مصر والخليج.',
  foot_about => 'عن Foodidu',
  foot_contact => 'تواصل معنا',
  ct_seo => 'تواصل مع Foodidu (فوديدو): واتساب وفيسبوك وإنستجرام',
  ct_desc => 'طرق التواصل مع Foodidu: كلّمنا على واتساب، أو ابعت رسالة على فيسبوك أو إنستجرام، أو بلّغنا عن كود ما اشتغلش، أو اسأل عن Foodidu Business لمطعمك.',
  ct_h1 => 'تواصل مع Foodidu',
  ct_lead => 'عندك سؤال، أو كود ما اشتغلش، أو فكرة؟ ابعتلنا وفريقنا هيرد عليك.',
  ct_wa_h => 'واتساب', ct_wa_p => 'كلّم فريقنا على واتساب:', ct_wa_btn => 'كلّمنا على واتساب',
  ct_wa_msg => 'أهلاً Foodidu، ',
  ct_social_h => 'فيسبوك وإنستجرام وغيرهم', ct_social_p => 'ابعتلنا رسالة على حساباتنا الرسمية:',
  ct_code_h => 'كود ما اشتغلش؟', ct_code_p => 'قولّنا اسم البراند والكود وإمتى استخدمته. بنراجعه بإيدينا ونصلّحه أو نشيله من الموقع.',
  ct_biz_h => 'للمطاعم والبراندات', ct_biz_p => 'لإضافة كود حصري على Foodidu، أو للسؤال عن منيو QR أو برنامج ولاء أو موقع طلبات، زُر {link} أو راسلنا على واتساب.',
  ct_news_h => 'الأخبار والأكواد الجديدة', ct_news_p => 'تابع قناتنا على واتساب لتصلك الأكواد الجديدة. القناة للتحديثات فقط، وللتواصل معنا استخدم المحادثة بالأعلى.',
  ab_seo => 'عن Foodidu (فوديدو): أكواد خصم وعروض أكل في مصر',
  ab_desc => 'Foodidu (فوديدو) موقع وتطبيق مجانيان لأكواد الخصم وعروض المطاعم وأماكن الأكل في مصر والخليج. تعرّف على ما يقدّمه وكيف نراجع الأكواد.',
  ab_h1 => 'عن Foodidu',
  ab_lead => 'Foodidu (فوديدو) موقع وتطبيق مجانيان يساعدانك على التوفير في الأكل والتسوق في مصر والخليج: أكواد خصم للمطاعم وتوصيل البقالة والمتاجر أونلاين، إلى جانب المطاعم والكافيهات والعروض القريبة منك في القاهرة.',
  ab_web_h => 'الموقع: foodidu.com',
  ab_web_p => 'يعرض foodidu.com أكواد وعروض خصم لـ {brands} في ثلاث فئات: المطاعم والبقالة والتسوق أونلاين. كل كود يوضّح شروطه من البداية (أول طلب، أو حد أدنى للطلب، أو على التطبيق فقط). وفي الموقع أيضاً أكواد أول طلب، وعروض تتكرر في يوم ثابت من الأسبوع، وأداة للبحث عن الأكواد، ومدوّنة. الموقع بالعربية والإنجليزية ولا يحتاج إلى حساب.',
  ab_app_h => 'التطبيق: آيفون وأندرويد',
  ab_app_p => 'يعرض تطبيق Foodidu المطاعم والكافيهات القريبة منك في القاهرة بمواعيد العمل والمنيو، وعروضها والعروض المحدودة، والعروض الأسبوعية، وأكواد الخصم، واختيارات Foodidu. التطبيق مجاني ومتاح بالعربية والإنجليزية والإسبانية والفرنسية والألمانية والروسية والصينية.',
  ab_shots_h => 'من شاشات التطبيق',
  shot_home => 'تطبيق Foodidu: الشاشة الرئيسية مع البحث وفئات الأكل', shot_near => 'تطبيق Foodidu: مطاعم وكافيهات قريبة منك',
  shot_deals => 'تطبيق Foodidu: عروض المطاعم', shot_codes => 'تطبيق Foodidu: أكواد الخصم', shot_weekly => 'تطبيق Foodidu: العروض الأسبوعية', shot_place => 'تطبيق Foodidu: صفحة مطعم بالمواعيد والمنيو والاتجاهات ورقم الهاتف',
  ab_check_h => 'كيف نراجع الأكواد',
  ab_check_p => 'تأتي الأكواد من العلامات التجارية نفسها ومن قنواتها الرسمية، ويراجعها فريقنا يدوياً. وعندما يكون الكود قد روجع مؤخراً، تعرض صفحته عبارة «تحقّق منه Foodidu» مع تاريخ المراجعة. ويمكن للعلامات التجارية تغيير العرض أو إنهاؤه في أي وقت، لذلك يظهر بجانب كل كود شروطه.',
  ab_biz_h => 'Foodidu Business',
  ab_biz_p => 'للمطاعم والكافيهات في مصر، يقدّم {link} منيو QR، وبرنامج ولاء، وموقع طلبات، ومساعدة على خرائط Google، وظهوراً على Foodidu.',
  ab_links_h => 'الروابط الرسمية', ab_links_p => 'موقع Foodidu وتطبيقاته وحساباته الرسمية:', ab_logo_p => 'الشعار الرسمي لـ Foodidu:', ab_logo_alt => 'الشعار الرسمي لـ Foodidu',
  ab_l_site => 'الموقع', ab_l_ios => 'تطبيق آيفون (App Store)', ab_l_android => 'تطبيق أندرويد (Google Play)', ab_l_wa => 'قناة واتساب',
  ab_faq_h => 'أسئلة عن Foodidu',
  ab_q2 => 'هل Foodidu مجاني؟', ab_a2 => 'نعم. الموقع والتطبيق مجانيان، ويمكنك نسخ أي كود من الموقع دون حساب.',
  ab_q3 => 'هل يوجد تطبيق لـ Foodidu؟', ab_a3 => 'نعم، لآيفون على App Store ولأندرويد على Google Play. ابحث عن «Foodidu» أو «فوديدو».',
  ab_q4 => 'أين يعمل Foodidu؟', ab_a4 => 'أكواد الخصم تغطي مصر والخليج، أما المطاعم والكافيهات والعروض في التطبيق ففي القاهرة.',
  ab_q5 => 'كيف يراجع Foodidu الأكواد؟', ab_a5 => 'يراجع فريقنا الأكواد يدوياً. كل كود يظهر بشروطه، والكود الذي روجع مؤخراً يظهر في صفحته تاريخ المراجعة.',
  ab_q6 => 'كيف يتعاون مطعم مع Foodidu؟', ab_a6 => 'من خلال {link}: أرسل كود خصم حصرياً لعملاء Foodidu، أو اطلب منيو QR أو برنامج ولاء أو موقع طلبات. البداية مجانية.',
  nav_best => 'أفضل المطاعم',
  of_nav => 'عروض المطاعم', of_h1 => 'عروض المطاعم في مصر', of_title => 'عروض المطاعم في مصر: كوبونات وعروض البنوك',
  of_desc => '{n} من مطاعم وكافيهات مصر في مكان واحد بخصم يصل إلى {max}%: كوبونات خصم وعروض كروت البنوك وعروض أسبوعية، مع مصدر كل عرض وتاريخ انتهائه.',
  of_lede => '{n} بخصم يصل إلى <bdi>{max}%</bdi>، ومع كل عرض رابط مصدره.',
  of_checked => 'راجعنا الأسعار يوم {date}', of_eyebrow => 'العروض', of_kinds => 'ماذا تريد أن تأكل؟',
  of_res => 'نتائج البحث', of_res_go => 'افتح العرض', of_res_none => 'لا توجد عروض بهذا الاسم حالياً. جرّب نوع أكل أو منطقة، مثل سوشي أو المعادي.',
  of_top => 'أكبر توفير', of_top_sub => 'أعلى الخصومات الموجودة الآن من أماكن مختلفة.', of_all => 'كل العروض',
  of_buy_note => '<b>طريقة الاستخدام:</b> اشترِ الكوبون من وفرها أولاً، ثم استخدمه في المكان. الكوبون تبيعه وفرها وليس فوديدو.',
  of_buy => 'اشترِ من وفرها', of_until => 'حتى {date}', of_save => 'خصم <bdi>{p}%</bdi>', of_deal => '{price} جنيه بدل {was}', of_more => '+{n} في صفحة الكوبون', of_branches => 'القاهرة ومدن أخرى',
  of_one => 'كوبون واحد لكل عميل', of_etisalat => 'الدفع بمحفظة Etisalat money فقط', of_all_areas => 'كل المناطق', of_areas => 'اختر المنطقة', of_empty => 'لا توجد عروض هنا حالياً، وسنضيف الجديد قريباً.', of_none_area => 'لا توجد عروض في هذه المنطقة حالياً. جرّب منطقة أخرى.',
  of_cat_title => 'عروض {cat} في مصر', of_cat_desc => '{n} على {cat} في مصر بخصم يصل إلى {max}%. اعرف السعر قبل وبعد الخصم والمناطق وتاريخ الانتهاء ومكان شراء كل كوبون.',
  of_cat_lede => '{n} بخصم يصل إلى <bdi>{max}%</bdi>. اختر منطقتك لترى القريب منك.',
  of_bank_h1 => 'عروض البنوك على المطاعم', of_bank_title => 'عروض البنوك على المطاعم في مصر', of_bank_desc => 'خصومات المطاعم في مصر بكروت بنك NBK وABK وبنك مصر والبنك الأهلي وQNB حتى {max}%، مع شروط كل عرض وتاريخ انتهائه ومصدره.',
  of_bank_lede => 'خصم يصل إلى <bdi>{max}%</bdi> عند الدفع بكارت البنك. تأكد من نوع الكارت قبل الطلب.', of_bank_sub => 'معك كارت NBK أو ABK أو بنك مصر؟ ابدأ من هنا.', of_bank_all => 'كل عروض البنوك', of_source => 'صفحة البنك', of_nodate => 'بدون تاريخ انتهاء معلن', of_check => 'تأكد من البنك',
  of_ig => 'عروض جديدة اخترناها لك', of_ig_chip => 'عروض جديدة', of_ig_sub => 'عروض أعلنتها المطاعم نفسها. لم نجرّب الأكواد، فتأكد من المطعم قبل الطلب.', of_code => 'الكود:', of_pick => 'اختيار', of_on => 'على', of_only => 'حصري على', of_add => 'عرض مطعمك هنا', of_add_p => 'لديك مطعم أو كافيه؟ ضع عرضك أو كودك أمام أشخاص على وشك الطلب.', of_add_btn => 'أضف مطعمك', of_add_first => '{n} للحسابات الجديدة، كود لكل تطبيق.', of_add_finder => 'اعرف الكود', ph_note => 'الصور للتوضيح.', of_ph_note => 'صور الأكل للتوضيح.', of_posted => 'أُعلن {date}', of_ig_post => 'افتح العرض',
  of_ny => 'ليلة رأس السنة', of_ny_sub => 'عشاء وبرانش، والسعر للفرد.', of_person => 'للفرد', of_details => 'التفاصيل', of_direct => 'من المطعم مباشرة', of_direct_sub => 'عروض من منيو المطعم نفسه، بدون شراء كوبون.',
  of_q1 => 'كيف تعمل كوبونات وفرها؟', of_a1 => 'تشتري الكوبون من موقع وفرها بالسعر المكتوب، ثم تستخدمه في المطعم قبل تاريخ انتهائه. اقرأ الشروط في صفحة الكوبون قبل الدفع، فبعض الكوبونات للأكل داخل المطعم فقط أو لفروع محددة.',
  of_q2 => 'هل الأسعار محدّثة؟', of_a2 => 'راجعناها يوم {date}. قد تتغير الأسعار، والسعر الموجود في صفحة المصدر هو المعتمد.',
  of_q3 => 'ماذا يحدث عندما ينتهي العرض؟', of_a3 => 'يُحذف من الصفحة تلقائياً في اليوم التالي لتاريخ انتهائه.',
  dd_nav => 'عروض الأيام', dd_eyebrow => 'عروض الأيام', dd_title => 'عروض تتكرر كل أسبوع',
  dd_all => 'كل عروض الأيام', dd_every => 'كل', dd_today => 'اليوم!', dd_source => 'المصدر', dd_open => 'افتح العرض', dd_call => 'اتصل', dd_free => 'مجاناً', dd_for => '{a} بسعر {b}',
  dd_note => 'قد تتغير الأسعار، فتأكد من تطبيق العلامة التجارية قبل الطلب.',
  dd_page_title => 'عروض الأيام: عرض {brand} {day} وأكثر', dd_page_title0 => 'عروض الأيام في مصر',
  dd_page_desc => 'عروض مطاعم تتكرر في نفس اليوم كل أسبوع، مثل عرض {brand} {day}. اعرف عروض كل يوم ومصدر كل عرض.',
  dd_h1 => 'عروض الأيام', dd_lede => 'عروض تتكرر في نفس اليوم كل أسبوع. نضيف كل عرض من الصفحة الرسمية للعلامة التجارية ونضع رابط المصدر.',
  dd_day_h2 => 'عروض يوم {day}', dd_q => 'ما هو عرض {brand} {day}؟', dd_brand_h2 => 'عرض {brand} {day}', dd_brand_h2s => 'عروض {brand} الأسبوعية',
  dd_know => 'تعرف عرضاً أسبوعياً غير موجود هنا؟', dd_know_p => 'ابعته لنا على فيسبوك أو إنستجرام وسنضيفه بعد التأكد من الصفحة الرسمية للعلامة التجارية.',
  dd_empty => 'لا توجد عروض أيام حالياً، تابعنا قريباً.',
  ro_card_save => 'وفّر حتى', ro_more => 'عروض وأكواد مطاعم أخرى', b_all_cat => 'كل أكواد {cat}',
  fo_title => 'أكواد خصم وبرومو كود أول طلب: مطاعم وبقالة وتسوق', fo_h1 => 'أكواد خصم أول طلب',
  fo_desc => '{n} كود خصم لأول طلب من {list} وغيرها. انسخ الكود واستخدمه على أول طلب من حسابك الجديد في مصر أو الخليج.',
  fo_lede => 'كل الأكواد التي تعمل على أول طلب في مكان واحد: {n} من {b}. هي للحسابات الجديدة في كل تطبيق أو موقع.',
  fo_how => 'كيف تستخدم كود أول طلب', fo_s1 => 'أنشئ حساباً جديداً', fo_s1p => 'سجّل في التطبيق أو الموقع. هذه الأكواد عادةً للأرقام والبريد الذي لم يطلب من قبل.',
  fo_s2 => 'أضف طلبك', fo_s2p => 'راجع الشروط تحت الكود: بعض الأكواد تحتاج حداً أدنى لقيمة الطلب.', fo_s3 => 'الصق الكود قبل الدفع', fo_s3p => 'انسخ الكود من هنا والصقه في خانة كود الخصم عند الدفع.',
  fo_q1 => 'ما هو كود خصم أول طلب؟', fo_a1 => 'كود يمنحك خصماً على أول طلب من حسابك في تطبيق أو موقع، ويتوقف عادةً بعد هذا الطلب.',
  fo_q2 => 'هل يمكنني استخدام أكثر من كود أول طلب؟', fo_a2 => 'نعم، كود لكل تطبيق: لكل تطبيق كود أول طلب خاص به. لكن عادةً لا يمكن استخدام كودين في نفس الطلب.',
  fo_q3 => 'لماذا لا يعمل كود أول طلب معي؟', fo_a3 => 'غالباً لأن الحساب أو رقم الهاتف طلب من قبل، أو لأن قيمة الطلب أقل من الحد الأدنى. راجع الشروط تحت كل كود.',
  fo_all => 'كل أكواد خصم أول طلب',
  c_rest_title => 'عروض منيو المطاعم (بدون كود)', c_rest_sub => 'عروض من المنيو الرسمي للمطاعم، مع سعرها في المنيو للمقارنة.',
  ro_all => 'كل عروض {name}', ro_save => 'وفّر <bdi>{p}%</bdi>', ro_was => 'بدل {was}', egp => 'جنيه', ro_from => 'تبدأ من {min} جنيه',
  ro_h1 => 'عروض {name}', ro_lede => '{count} تبدأ من {min} جنيه، ووفّر حتى {max}% من سعر المنيو.',
  ro_checked => 'الأسعار من المنيو الرسمي، تحقّق منها فريق Foodidu في {date}', ro_order => 'اطلب من {name}', ro_call => 'اتصل {phone}',
  ro_how => 'طريقة طلب عروض {name}', ro_s1 => 'افتح منيو {name}', ro_s1p => 'من الموقع، ادخل على قسم العروض.',
  ro_s2 => 'اختر العرض', ro_s2p => 'أضف العرض الذي تريده إلى السلة.', ro_s3 => 'اطلب أو اتصل', ro_s3p => 'أكمل الطلب أونلاين أو اتصل على {phone}.',
  ro_q1 => 'ما هي عروض {name}؟', ro_a1 => 'يعرض {name} حالياً {count} في المنيو: {list}.',
  ro_q2 => 'ما هو أرخص عرض في {name}؟', ro_a2 => '{offer} بـ {price} جنيه: {items}.',
  ro_q3 => 'كيف أطلب عروض {name}؟', ro_a3 => 'من قسم العروض في منيو {name} أونلاين، أو بالاتصال على {phone}.',
  ro_q4 => 'هل تتغير الأسعار؟', ro_a4 => 'هذه الأسعار من منيو {name} الرسمي بتاريخ {date} وقد تتغير، فراجع المنيو قبل الطلب.',
  ro_src => 'الأسعار من منيو {name} الرسمي وقد تتغير.', ro_valid => 'العروض سارية حتى {date}',
  ro_checked_fb => 'الأسعار من صفحة {name} الرسمية على فيسبوك، تحقّق منها فريق Foodidu في {date}',
  ro_a1_fb => 'يعرض {name} حالياً {count} على صفحته الرسمية على فيسبوك: {list}.',
  ro_a4_fb => 'هذه الأسعار من صفحة {name} الرسمية على فيسبوك بتاريخ {date} وقد تتغير، فتأكد منها مع الفرع قبل الطلب.',
  ro_src_fb => 'الأسعار من <a href="{url}" rel="nofollow noopener" target="_blank">بوست {name} الرسمي على فيسبوك</a> وقد تتغير.',
  ro_call_branch => 'اتصل بفرع {branch}: {phone}', ro_branch => 'فرع {branch} ({place}) على {phone}', ro_a3_br => 'بالاتصال بأقرب فرع من فروع {name}: {branches}.',
  ro_bs1 => 'اختر أقرب فرع', ro_bs1p => '{branches}.', ro_bs2 => 'اتصل بالفرع', ro_bs2p => 'اطلب العرض باسمه.',
  ro_bs3 => 'تأكد من السعر', ro_bs3p => 'الأسعار قد تتغير، فاسأل عن السعر النهائي قبل تأكيد الطلب.',
  ft_label => 'عرض مميز', ft_sponsored => 'إعلان', ft_until => 'حتى {date}',
  ft_rest_title => 'عروض {name}: وفّر حتى <bdi>{p}%</bdi>', ft_rest_text => '{n} من المنيو تبدأ من {min} جنيه', ft_rest_cta => 'افتح العروض',
  ft_code_title => 'كود خصم {name}', ft_code_cta => 'انسخ الكود',
  band_title => 'عندك مطعم أو براند أكل؟', band_text => 'Foodidu Business للمطاعم والكافيهات: منيو QR، وبرنامج ولاء، وموقع طلبات باسمك، ومطعمك على جوجل ماب، وكود خصمك أمام أشخاص على وشك الطلب. الباقة الأساسية مجانية: صفحة بكودك على Foodidu ومنيو QR أساسي، مقابل كود خصم حصري لعملاء Foodidu.', band_btn => 'اكتشف Foodidu Business',
  faq_eyebrow => 'أسئلة شائعة', faq_title => 'عندك سؤال؟',
  c_title => 'كل أكواد الخصم والكوبونات: مطاعم وبقالة وتسوق أونلاين',
  c_desc => 'تصفّح كل أكواد خصم Foodidu في قائمة واحدة: مطاعم مثل كنتاكي وبيتزا هت، وتطبيقات بقالة مثل رابيت وبريدفاست، ونون للتسوق أونلاين.',
  c_h1 => 'كل أكواد الخصم', c_lede => 'كل أكواد Foodidu في مكان واحد: {n} بين المطاعم وتطبيقات البقالة والتسوق أونلاين في مصر والخليج.',
  c_group_restaurants => 'أكواد خصم المطاعم', c_group_groceries => 'أكواد خصم البقالة والسوبر ماركت', c_group_shopping => 'أكواد خصم التسوق أونلاين',
  c_empty => 'لا توجد أكواد تطابق هذا الاختيار.', c_filters => 'تصفية الأكواد',
  nocode => 'بدون كود', nocode_go => 'اطلب', nocode_aria => '{name}: بدون كود، اطلب من {where}',
  nocode_shop => 'تسوّق', nocode_shop_aria => '{name}: بدون كود، تسوّق من {where}',
  pk_star => 'ترشيح Foodidu',
  cf_title => 'أداة كود الخصم: الصق لينك المنتج واعرف الكود', cf_nav => 'أداة كود الخصم', cf_hint => 'عندك لينك منتج؟ الصقه واعرف الكود',
  cf_desc => 'وجدت منتجاً على أمازون أو نون أو آي هيرب أو متجر آخر؟ الصق لينكه واعرف أكواد الخصم لهذا المتجر بشروطها. مجاناً، واللينك يبقى في متصفحك.',
  cf_h1 => 'الصق لينك المنتج واعرف كود الخصم', cf_lede => 'اختر منتجك من أي متجر نغطيه، والصق لينكه هنا، وسنعرض لك أكواد هذا المتجر ونعيدك إلى المنتج.',
  cf_label => 'لينك المنتج', cf_go => 'اعرف الكود', cf_private => 'اللينك يبقى في متصفحك: لا نحفظه ولا نرسله إلى أي مكان.',
  cf_how => 'طريقة استخدام الأداة', cf_s1 => 'اختر منتجك', cf_s1p => 'افتحه على المتجر، في المتصفح أو التطبيق، وانسخ لينكه.', cf_s2 => 'الصق اللينك هنا', cf_s2p => 'نقرأ المتجر من اللينك ونعرض أكواده وشروطها.',
  cf_s3 => 'انسخ الكود واشترِ', cf_s3p => 'انسخ الكود، وافتح المنتج، وأضف الكود في صفحة الدفع.', cf_stores => 'المتاجر التي تغطيها الأداة',
  cf_q1 => 'كيف تعمل الأداة؟', cf_a1 => 'تقرأ المتجر من اللينك وتعرض الأكواد المتاحة عندنا لهذا المتجر بشروطها. وكل شيء يحدث في متصفحك.',
  cf_q2 => 'هل يعمل الكود على كل المنتجات؟', cf_a2 => 'ليس دائماً. لكل كود شروطه، فاقرأها تحت الكود وتأكد من الخصم في صفحة الدفع قبل أن تدفع.',
  cf_q3 => 'لماذا لا تقبل الأداة لينك أمازون المختصر؟', cf_a3 => 'اللينكات مثل amzn.eu من تطبيق أمازون تخفي المنتج. افتح اللينك في المتصفح، ثم انسخ اللينك الطويل من شريط العنوان.',
  cf_q4 => 'هل يربح Foodidu من هذه الأداة؟', cf_a4 => 'بعض الأزرار روابط أفلييت، ونوضّح ذلك بجانبها: قد يحصل Foodidu على عمولة من عمليات الشراء المؤهلة، بدون أي تكلفة إضافية عليك. والسعر لا يتغير.',
  cf_js_bad => 'هذا لا يبدو لينكاً. انسخ لينك المنتج من شريط العنوان أو زر المشاركة.', cf_js_none => 'لا يوجد عندنا كود لهذا المتجر حتى الآن.', cf_js_all => 'تصفّح كل أكواد الخصم',
  cf_js_short => 'هذا لينك أمازون مختصر، ولا نستطيع قراءة المنتج منه. افتحه في المتصفح، ثم انسخ اللينك الطويل من شريط العنوان والصقه هنا.',
  cf_js_other => 'نغطي amazon.eg فقط، وهذا اللينك من متجر أمازون آخر.', cf_js_noasin => 'هذه صفحة في أمازون وليست منتجاً. افتح المنتج نفسه وانسخ لينكه.',
  cf_js_open => 'افتح المنتج', cf_js_copy => 'انسخ اللينك', cf_js_copied => 'تم النسخ', cf_js_found => 'أكواد {store}',
  cf_js_aff => 'رابط أفلييت: قد يحصل Foodidu على عمولة من عمليات الشراء المؤهلة، بدون أي تكلفة إضافية عليك.', cf_js_ref => 'هذا اللينك يحمل كودنا في برنامج iHerb Rewards، ويمكنك حفظه أو مشاركته. وقد يحصل Foodidu منه على رصيد من آي هيرب.',
  cf_js_post => 'بوست جاهز لفيسبوك وإنستجرام وتيك توك', cf_js_pname => 'اسم المنتج (اختياري)', cf_js_pname_ph => 'مثلاً: سماعة سامسونج',
  cf_js_fb => 'فيسبوك', cf_js_ig => 'إنستجرام / تيك توك', cf_js_copy_post => 'انسخ البوست',
  cf_js_post_note => 'إنستجرام وتيك توك لا يفتحان اللينكات داخل البوست، لذلك يذكر هذا البوست الكود وموقع Foodidu بدلاً من اللينك.',
  cf_js_amz_disc => '#إعلان بصفتنا شريكاً في برنامج أمازون للشركاء، يحصل Foodidu على عمولة من عمليات الشراء المؤهلة.',
  cf_js_h_name => '🛍️ {name} من {store}', cf_js_h_code => '🛍️ كود خصم {store}', cf_js_h_plain => '🛍️ شاهد هذا المنتج على {store}',
  cf_js_code => '🎟️ كود الخصم: {code}', cf_js_offer => '✅ {offer}', cf_js_link => '🛒 لينك المنتج: {link}',
  cf_js_amz => '🛒 المنتج وكوبونات وعروض أمازون من هنا: {link}', cf_js_how => '📌 اكتب الكود في صفحة الدفع قبل ما تدفع.',
  cf_js_more => '🔎 كل أكواد {store}: {page}', cf_js_more_ig => '🔎 أكواد خصم أكتر على foodidu.com', cf_js_amz_ig => '🔎 كوبونات وعروض أمازون على foodidu.com',
  cf_js_tag_code => '#كود_خصم #كود_خصم_{tag} #كوبون_خصم #Foodidu', cf_js_tag_deal => '#عروض #عروض_{tag} #Foodidu',
  nocode_picks => 'اختياراتنا', nocode_picks_aria => '{name}: بدون كود، شاهد المنتجات التي اختارها Foodidu',
  b_seasons => 'مواسم تخفيضات {name}', b_season_next => 'الموسم القادم', b_season_read => 'اقرأ الدليل',
  b_tips => 'طرق توفّر بها أكثر على {name}',
  pk_h2 => 'اختيارات Foodidu من أمازون', pk_go => 'شاهده على أمازون', pk_eyebrow => 'أمازون مصر', pk_all => 'كل اختيارات أمازون',
  pk_note => 'منتجات اخترناها لك من أمازون مصر. هذه روابط أفلييت: قد يحصل Foodidu على عمولة من عمليات الشراء المؤهلة، بدون أي تكلفة إضافية عليك. الأسعار تتغير على أمازون، فراجع السعر في صفحة المنتج.',
  pk_asof => 'بتاريخ {when} بتوقيت القاهرة', pk_details => 'التفاصيل',
  pk_live => 'أسعار المنتجات وتوافرها صحيحة في التاريخ والوقت المذكورين وقابلة للتغيير، والسعر والتوافر الظاهران على Amazon.eg وقت الشراء هما ما يُطبَّق على شراء المنتج. وبعض المحتوى في هذا الموقع مصدره أمازون، ويُعرض كما هو وقد يتغير أو يُحذف في أي وقت.',
  ad_eyebrow => 'عروض أمازون مصر', ad_h2 => 'عروض أمازون النهارده: فلاش سيل وخصومات', ad_all => 'كل عروض أمازون',
  ad_sub => 'افتح العروض حسب القسم على أمازون مصر. العروض بتتغير طول الوقت، ومش كل المنتجات اللي هتظهر هناك عليها خصم.',
  ad_kicker => 'فلاش سيل', ad_flash_h => 'عروض البرق وعروض النهارده', ad_flash_btn => 'افتح عروض الفلاش',
  ad_flash_p => 'عروض لوقت محدود أمازون بتنزّلها طول اليوم، وكل عرض بيخلص لما وقته أو الكمية تخلص، فارجع كل شوية.',
  ad_cats_h => 'العروض حسب القسم', ad_see => 'افتح العروض', ad_see_aria => 'افتح العروض: {name}، على أمازون',
  ad_note => 'دي روابط أفلييت: قد يحصل Foodidu على عمولة من عمليات الشراء المؤهلة، بدون أي تكلفة إضافية عليك. أمازون هي اللي بتحدد الخصومات وبتتغير طول الوقت، فراجع السعر في صفحة المنتج.',
  blog_nav => 'المدونة', blog_h1 => 'مدونة Foodidu', blog_eyebrow => 'من المدونة', blog_all => 'كل المقالات', blog_read => 'اقرأ المقال', blog_title => 'مدونة Foodidu: أدلة التوفير ومواعيد العروض وأكواد الخصم',
  blog_desc => 'أدلة للتوفير في طلبات الأكل والبقالة والتسوق أونلاين في مصر والخليج: مواعيد مواسم التخفيضات، وطريقة عمل أكواد الخصم، والأكواد التي تستخدمها.',
  blog_lede => 'أدلة عملية لتدفع أقل: مواعيد مواسم التخفيضات، وطريقة عمل أكواد الخصم، والأكواد التي نجرّبها بأنفسنا.',
  blog_by => 'بقلم فريق Foodidu', blog_author => 'فريق Foodidu', blog_pub => 'نُشر في {date}', blog_upd => 'آخر تحديث {date}', blog_toc => 'في هذا المقال', blog_codes => 'الأكواد في هذا المقال',
  blog_draft => 'مسودة: هذا المقال مخفي عن جوجل وغير مرتبط بأي صفحة حتى يُنشر.',
  blog_ended => 'انتهى هذا الموسم في {date}. الأكواد في المقال تأتي مباشرة من صفحاتها على Foodidu، وسنحدّث باقي المقال للموسم القادم.',
  wa_title => 'أكواد جديدة على واتساب', wa_text => 'تابع قناة Foodidu على واتساب لتصلك أكواد الخصم والعروض الجديدة أول بأول.', wa_btn => 'تابع القناة على واتساب',
  nocode_item => 'عرض بدون كود ({offer})', b_a1_mixed => 'عروض {name} على Foodidu: {list}.', b_nst1p_self => 'افتحه بنفسك من هاتفك أو من المتصفح.',
  b_h1_nocode => 'عرض خصم {name}', b_how_nocode => 'طريقة الحصول على خصم {name}', b_faq_nocode => 'أسئلة عن خصم {name}', b_side_nocode => 'خصم {name}',
  b_nst1 => 'افتح {where}', b_nst1p => 'من الزر في هذه الصفحة أو بنفسك.', b_nst2 => 'اطلب كالمعتاد', b_nst2p => 'أضف ما تريده إلى السلة.',
  b_nst3 => 'الخصم يُطبَّق تلقائياً', b_nst3p => 'لا تحتاج إلى كود: يظهر الخصم عند الدفع إذا كان طلبك مطابقاً للشروط.',
  b_nq1 => 'هل أحتاج كود خصم {name}؟', b_na1 => 'لا. {offer}، والخصم يُطبَّق تلقائياً على {where}.', b_na1s => 'لا. {offer}. {terms}',
  b_nq3 => 'هل للعرض شروط؟', b_nq4 => 'لماذا لا يظهر خصم {name}؟', b_na4 => 'تأكد أن طلبك يطابق الشروط وأنك تطلب من {where}. العروض تحددها {name} وقد تتغير أو تنتهي في أي وقت.',
  b_h1 => 'كود خصم {name}', b_f_region => 'متاح في', b_f_where => 'استخدمه على', b_f_checked => 'تحقّق منه Foodidu', b_f_cost => 'على Foodidu', b_go => 'اذهب إلى {name}',
  b_how => 'طريقة استخدام كود {name}', b_st1 => 'انسخ الكود', b_st1p => 'اضغط على «انسخ الكود» لنسخ {code}.',
  b_st2 => 'افتح {where}', b_st2p => 'وأضف ما تريده إلى السلة كالمعتاد.',
  b_st3 => 'الصقه عند الدفع', b_st3p => 'الصق الكود في خانة كود الخصم (البرومو كود أو الكوبون)، وسيُطبَّق الخصم إذا كان طلبك مطابقاً للشروط.',
  b_about => 'عن {name}', b_faq => 'أسئلة عن كود {name}',
  b_q1 => 'ما هو كود خصم {name}؟', b_a1 => 'كود {name} على Foodidu هو {code}، ويمنحك: {offer}.',
  b_q2 => 'كيف أستخدم كود خصم {name}؟', b_a2 => 'انسخ الكود {code}، وافتح {where}، وأضف طلبك إلى السلة، ثم الصق الكود في خانة كود الخصم أو البرومو كود عند الدفع.',
  b_q3 => 'هل للكود شروط؟', b_q4 => 'لماذا لا يعمل كود {name}؟',
  b_a4 => 'تأكد أن طلبك يطابق الشروط (مثل أن يكون أول طلب أو بحد أدنى للقيمة) وأنك كتبت الكود تماماً كما هو. العروض تحددها {name} وقد تتغير أو تنتهي في أي وقت، وإذا لم ينجح الكود جرّب كوداً آخر على Foodidu.',
  b_note => 'العروض تحددها {name} وقد تتغير أو تنتهي دون إشعار. أسماء وشعارات العلامات التجارية مملوكة لأصحابها.',
  b_side_code => 'كود {name}', b_side_cats => 'تصفّح حسب الفئة', b_related => 'المزيد من أكواد {cat}', b_related_over => 'أكواد يمكنك استخدامها الآن', b_terms => 'الشروط',
  b_h1_multi => 'أكواد خصم {name}', b_side_codes => 'أكواد {name}', b_st1p_multi => 'اضغط «انسخ الكود» بجانب الكود الذي تريد استخدامه.',
  b_a1_multi => 'أكواد {name} على Foodidu: {list}.', checked_short => 'تم التحقق في {date}', h_fact_checked => 'تم التحقق {date}', h_fact_checked_n => '{n} كود اتحقق منه في {date}',
  cat_def_restaurants => 'المطاعم', cat_def_groceries => 'البقالة', cat_def_shopping => 'التسوق أونلاين',
  biz_start => 'ابدأ مجاناً', biz_quote => 'اطلب عرض سعر', biz_plans_btn => 'شوف الباقات', biz_join => 'قدّم دلوقتي',
  biz_svc_eyebrow => 'خدماتنا', biz_svc_title => 'بنخلّي أكلك يتشاف',
  biz_svc_sub => 'تلات حاجات أي مطعم محتاجها عشان الناس تشوفه، وفريق واحد بيعملها.', biz_ag_cta => 'اسأل عنها على واتساب', biz_fr_reel => 'ريل', biz_fr_post => 'بوست', biz_fr_ad => 'إعلان ممول',
  biz_gal_eyebrow => 'المعرض', biz_gal_all => 'الكل', biz_gal_more => 'شوف كل الصور', biz_nav_gallery => 'المعرض', biz_nav_work => 'شغلنا',
  biz_soft => 'سوفت وير', biz_tools_eyebrow => 'سوفت وير وأدوات', biz_tools_title => 'وبعدها نحوّل المشاهدة لطلبات', biz_tools_sub => 'أدوات بنبنيها ونشغّلها لمطعمك، وكل أداة ليها صفحتها.', biz_plan_more => 'الباقة فيها إيه',
  biz_plans_eyebrow => 'الباقات', biz_plans_title => 'ابدأ مجاناً، وكبّر لما تكون جاهز',
  biz_plans_sub => 'اختار الباقة اللي تناسبك وابعت الفورم، وفريقنا يتواصل معاك بالتفاصيل والسعر المناسب لمطعمك.', biz_plan_tag => 'فيها برنامج الولاء', biz_plan_cta => 'اختار الباقة دي',
  biz_form_title => 'احكيلنا عن مطعمك', biz_feats_title => 'هتاخد إيه', biz_new => 'جديد', biz_how_title => 'إزاي بنبدأ', biz_other_title => 'خدمات تانية لمطعمك',
  biz_cta_title => 'جاهز تكبّر مطعمك؟', biz_cta_text => 'ابدأ مجاناً بكود خصم حصري لعملاء Foodidu، وزوّد الأدوات اللي محتاجها وقت ما تحتاجها.',
  biz_tick1 => 'ابدأ مجاناً', biz_tick2 => 'بالعربي والإنجليزي', biz_tick3 => 'من غير تطبيق للعميل',
  biz_more => 'اعرف أكتر', biz_nav_plans => 'الباقات', biz_nav_services => 'الخدمات', biz_form_text => 'قولّنا مطعمك محتاج إيه. فريقنا بيراجع كل طلب ويرجعلك بالخطوات الجاية.',
  biz_form_t1 => 'من غير أي التزام', biz_form_t2 => 'ابدأ بخدمة واحدة', biz_form_t3 => 'وزوّد الباقي وقت ما تحب',
  biz_foot_blurb => 'تسويق وأدوات للمطاعم والكافيهات: سوشيال ميديا وإعلانات وفيديو، ومنيو QR، وبرنامج ولاء، وموقع طلبات، وظهور على Foodidu (فوديدو).', biz_foot_svc => 'الخدمات', biz_foot_main => 'أكواد الخصم على Foodidu',
  biz_mock_menu => 'مثال: منيو QR على الموبايل', biz_mock_card => 'مثال: كارت ولاء إلكتروني', biz_mock_stand => 'مثال: كود QR على الترابيزة', biz_mock_web => 'مثال: موقع طلبات', biz_mock_tk => 'مثال: كود خصم على Foodidu', biz_mock_maps => 'مثال: مطعم على جوجل ماب',
  qr_nav => 'كود QR مجاني', qr_pill => 'أداة مجانية', qr_link => 'لينك المنيو أو أي لينك', qr_link_hint => 'موقع، أو ملف PDF على Google Drive، أو صفحة فيسبوك أو إنستجرام، أو رقم واتساب زي 01012345678.', biz_search_o => 'منيو QR وولاء وموقع طلبات وجوجل ماب للمطاعم',
  qr_name => 'اسم المطعم', qr_name_ph => 'مطعمك', qr_table => 'رقم الترابيزة', qr_text => 'الجملة اللي تحت الكود',
  qr_text_def => 'امسح الكود وشوف المنيو', qr_style => 'شكل الكارت', qr_style_sun => 'أصفر Foodidu', qr_style_white => 'أبيض بسيط',
  qr_color => 'لون الكود', qr_c_brown => 'بني', qr_c_black => 'أسود', qr_c_green => 'أخضر',
  qr_c_red => 'أحمر', qr_c_blue => 'أزرق', qr_didu => 'حط Didu على الكارت', qr_credit => 'اكتب «Foodidu Business» تحت الكارت',
  qr_preview => 'المعاينة', qr_sample_alt => 'مثال لكود QR', qr_sample => 'ده مثال. حط لينك المنيو بتاعك عشان يتعمل كودك.', qr_dl_card => 'نزّل الكارت (PNG)',
  qr_dl_code => 'الكود بس (PNG)', qr_print => 'اطبع 4 كروت', qr_private => 'اللينك بتاعك بيفضل على جهازك: الكود بيتعمل في المتصفح ومبيتبعتلناش أي حاجة.', qr_how_title => 'إزاي تستخدمها',
  qr_tips_title => 'نصايح قبل الطباعة', qr_up_title => 'عايز منيو تعدّله من غير ما تغيّر الكود؟', qr_up_text => 'الكود ده بيفتح نفس اللينك على طول. مع منيو QR من Foodidu تعدّل الأصناف والأسعار في أي وقت، والكود اللي على الترابيزات يفضل زي ما هو.', qr_up_btn => 'شوف منيو QR',
  qr_band_title => 'مجاناً: اعمل كود QR لمنيو مطعمك', qr_band_text => 'حط لينك المنيو واطبع كارت الترابيزة في ثواني، من غير تسجيل.', qr_band_btn => 'اعمل الكود بتاعي', qr_js_word => 'منيو',
  qr_js_table => 'ترابيزة {n}', qr_js_bad => 'اكتب لينك كامل، زي https://instagram.com/yourpage', qr_js_long => 'اللينك ده طويل على الكود. استخدم لينك أقصر.', qr_js_sample => 'ده مثال. حط لينك المنيو بتاعك عشان يتعمل كودك.',
  qr_js_ready => 'كودك جاهز. امسحه بموبايلك وجرّبه قبل الطباعة.', qr_js_credit => 'Foodidu Business',
  anim_alt => 'أنيميشن: إزاي Foodidu Business بيساعد المطعم، من كود خصم على Foodidu لمنيو QR وطلبات أونلاين وأختام ولاء وتقييمات حقيقية على جوجل ماب', anim_play => 'شغّل الأنيميشن', anim_pause => 'وقّف الأنيميشن',
  biz_work_eyebrow => 'شغلنا', f_opt => 'اختياري', biz_form_time => 'بياخد أقل من دقيقة', f_phone_wa => 'رقم الموبايل (واتساب)', f_notes => 'حاجة تحب تضيفها؟', f_plan_clear => 'شيل الباقة',
  biz_work_other => 'English version', biz_work_title => 'مواقع صمّمناها ونفّذناها', biz_examples => 'أمثلة',
  biz_work_sub => 'افتح أي واحد وجرّبه كأنك زبون، من الموبايل أو اللابتوب.',
  biz_guide_toc => 'في الدليل ده', biz_guide_more => 'أدلة مجانية تانية',
  biz_aud_tools => 'Foodidu Business هيقدّملك إيه', biz_aud_more => 'كمان من Foodidu Business', biz_all_svc => 'كل الخدمات',
  foot_biz_wa => 'للمطاعم، كلمنا واتساب:', biz_wa_msg_maps => 'أهلاً Foodidu Business، عايز أضيف مطعمي على جوجل ماب.',
  biz_wa_btn => 'كلمنا على واتساب', biz_wa_float => 'كلّم Foodidu Business على واتساب',
  biz_wa_msg_info => 'أهلاً Foodidu Business، عايز أعرف أكتر عن خدماتكم لمطعمي.', biz_wa_msg_menu => 'أهلاً Foodidu Business، عايز منيو إلكتروني لمطعمي.',
  qr_nomenu => 'معندكش لينك للمنيو؟ <a href="{wa}" target="_blank" rel="noopener" data-track="business_whatsapp_click">كلمنا واتساب</a> ونعملّك منيو إلكتروني.',
  p_form_sub => 'الحقول المميزة بـ * مطلوبة.', f_services => 'الخدمات اللي تهمك', f_plan => 'الباقة', f_plan_ph => 'لسه مش متأكد',
  f_business => 'اسم النشاط', f_contact => 'اسم المسؤول', f_contact_hint => 'حروف عربية أو إنجليزية فقط.', f_phone => 'رقم الهاتف', f_email => 'البريد الإلكتروني',
  f_location => 'موقع النشاط', f_location_ph => 'مثال: مدينة نصر، القاهرة', f_type => 'نوع النشاط', f_type_ph => 'اختر نوع النشاط',
  f_restaurant => 'مطعم', f_cafe => 'كافيه', f_cloud => 'مطبخ سحابي', f_truck => 'عربة طعام', f_bakery => 'مخبز', f_other => 'أخرى',
  f_desc => 'أخبرنا عن نشاطك', f_desc_ph => 'نوع الأكل والفروع والعرض الذي تفكر فيه', f_web => 'الموقع الإلكتروني أو صفحة السوشيال (اختياري)',
  f_submit => 'أرسل الطلب', f_privacy => 'نستخدم هذه البيانات لمراجعة طلبك فقط.',
  pr_seo => 'سياسة الخصوصية في Foodidu: كيف نستخدم بياناتك',
  pr_title => 'سياسة الخصوصية', pr_desc => 'تعرّف على كيفية جمع Foodidu لمعلوماتك واستخدامها وحمايتها، والخدمات التي نستخدمها، وخياراتك بشأن بياناتك. والموقع نفسه لا يضع أي ملفات تعريف ارتباط.',
  te_seo => 'الشروط والأحكام لاستخدام موقع Foodidu',
  te_title => 'الشروط والأحكام', te_desc => 'الشروط التي تنطبق عند استخدامك Foodidu وأكواد الخصم، بما في ذلك توفّر الأكواد ودقتها ومسؤولياتك كمستخدم.',
  rf_seo => 'سياسة الاسترجاع والاستبدال في Foodidu', rf_nav => 'سياسة الاسترجاع',
  rf_title => 'سياسة الاسترجاع والاستبدال', rf_desc => 'متى يسترجع النشاط التجاري ما دفعه مقابل خدمات Foodidu Business، ومتى يمكنه استبدال الخدمة، وكيف يطلب ذلك وكم يستغرق.',
  ct_mail_h => 'البريد الإلكتروني', ct_mail_p => 'راسلنا على', ct_addr_h => 'العنوان',
  updated => 'آخر تحديث: {date}',
  q1 => 'ما هو Foodidu؟', a1 => 'Foodidu (فوديدو) موقع وتطبيق مجانيان. الموقع يجمع أكواد وكوبونات الخصم للمطاعم وتطبيقات البقالة والتسوق أونلاين في مصر والخليج، باللغتين العربية والإنجليزية. والتطبيق، لآيفون وأندرويد، يعرض المطاعم والكافيهات والعروض القريبة منك في القاهرة.',
  q2 => 'هل Foodidu مجاني؟', a2 => 'نعم، لا تحتاج إلى حساب. انسخ أي كود واستخدمه مباشرة في تطبيق أو موقع العلامة التجارية.',
  q3 => 'كيف أستخدم كود الخصم؟', a3 => 'اضغط «انسخ» على الكود، وافتح تطبيق أو موقع العلامة التجارية، وأضف طلبك إلى السلة، ثم الصق الكود في خانة كود الخصم أو البرومو كود عند الدفع.',
  q4 => 'لماذا لم يعمل الكود؟', a4 => 'معظم الأكواد لها شروط مثل أول طلب فقط أو حد أدنى لقيمة الطلب، ويمكن للعلامات التجارية تغيير العروض أو إنهاؤها في أي وقت. راجع الشروط في صفحة الكود وتأكد أنك كتبته كما هو تماماً.',
  q5 => 'كيف يظهر مطعمي على Foodidu؟', a5 => 'ابدأ مجاناً عبر <a href="{partners}">Foodidu Business</a>: أرسل لنا كود خصم حصرياً لعملاء Foodidu وسيتواصل معك فريقنا.',
  q6 => 'كيف يراجع Foodidu الأكواد؟', a6 => 'تأتي الأكواد من العلامات التجارية نفسها ومن قنواتها الرسمية، ويراجعها فريقنا يدوياً. يظهر بجانب كل كود شروطه، والكود الذي روجع مؤخراً تظهر عليه عبارة «تحقّق منه Foodidu» مع تاريخ المراجعة.',
 },
);
my @MONTHS_EN = qw(January February March April May June July August September October November December);
my @MONTHS_AR = qw(يناير فبراير مارس أبريل مايو يونيو يوليو أغسطس سبتمبر أكتوبر نوفمبر ديسمبر);

sub esc { my $s = shift // ''; $s =~ s/&/&amp;/g; $s =~ s/</&lt;/g; $s =~ s/>/&gt;/g; $s =~ s/"/&quot;/g; $s }
sub T {                                 # T(lang, key, var => value ...) ; values are inserted raw
  my ($l, $k, %v) = @_;
  my $s = $S{$l}{$k} // die "missing string $l.$k";
  $s =~ s/\{(\w+)\}/exists $v{$1} ? $v{$1} : "{$1}"/ge;
  $s;
}
sub url_enc { my $s = shift; utf8::encode($s); $s =~ s/([^A-Za-z0-9\-_.~])/sprintf('%%%02X', ord $1)/ge; $s }
sub Te { my ($l, $k, %v) = @_; T($l, $k, map { ($_ => esc($v{$_})) } keys %v) }   # escaped values
sub strip_tags { my $s = shift; $s =~ s/<[^>]+>//g; $s =~ s/&amp;/&/g; $s }
# /meet/ (the app's landing page) is Arabic by default; its English is /en/meet/.
sub path_for { my ($l, $p) = @_; return $l eq 'ar' ? '/meet/' : '/en/meet/' if $p eq '/meet/'; $l eq 'ar' ? ($p eq '/' ? '/ar/' : "/ar$p") : $p }
sub absu { $SITE . $_[0] }
sub nbrands { my ($l, $n) = @_; return $l eq 'en' ? "$n brands" : ($n <= 10 ? "$n علامات تجارية" : "$n علامة تجارية") }
sub ncodes  { my ($l, $n) = @_; return $n == 1 ? '1 code' : "$n codes" if $l eq 'en'; return $n == 1 ? 'كود واحد' : $n == 2 ? 'كودان' : $n <= 10 ? "$n أكواد" : "$n كوداً" }
sub fmt_date { my ($l, $ymd, $short) = @_; my ($y, $m, $d) = split /-/, $ymd; return $l eq 'en' ? ($d + 0) . ' ' . ($short ? substr($MONTHS_EN[$m-1], 0, 3) : $MONTHS_EN[$m-1]) . " $y" : ($d + 0) . " $MONTHS_AR[$m-1] $y" }
sub month_year { my ($l, $ymd) = @_; my ($y, $m) = split /-/, $ymd; return $l eq 'en' ? substr($MONTHS_EN[$m-1], 0, 3) . " $y" : "$MONTHS_AR[$m-1] $y" }
sub this_month { my $ymd = shift // ''; $ymd ne '' && substr($ymd, 0, 7) eq substr($TODAY, 0, 7) }   # a title says "(Oct 2026)" only in October: an old month looks stale in Google
sub fresh { my $ymd = shift or return 0; my ($y, $m, $d) = split /-/, $ymd; my $t = eval { timegm(0, 0, 12, $d, $m - 1, $y) } or return 0; return ($NOW - $t) / 86400 <= 45 && $t <= $NOW + 86400 }

# ------------------------------------------------------------------ icons
my %ICON = (
  pause    => '<path d="M8 5v14M16 5v14"/>',
  download => '<path d="M12 4v11M7 10l5 5 5-5M5 20h14"/>',
  print    => '<path d="M7 9V3h10v6"/><rect x="3" y="9" width="18" height="8" rx="2"/><path d="M7 14h10v7H7z"/>',
  qr       => '<rect x="3" y="3" width="7" height="7" rx="1.5"/><rect x="14" y="3" width="7" height="7" rx="1.5"/><rect x="3" y="14" width="7" height="7" rx="1.5"/><path d="M14 14h3v3h-3zM21 14v.01M14 21h.01M17.5 21H21v-3.5"/>',
  pk_kettle => '<path d="M6 10h11l1 9a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2l1-9Z"/><path d="M17.2 12.5 20 10"/><path d="M8 10V8a3.5 3.5 0 0 1 7 0v2"/><path d="M10 4h3"/>',
  pk_fryer  => '<rect x="4" y="3" width="16" height="18" rx="3"/><path d="M4 12h16M9 16h6"/><circle cx="12" cy="7.5" r="1.5"/>',
  pk_coffee => '<path d="M4 9h12v5a5 5 0 0 1-5 5H9a5 5 0 0 1-5-5V9Z"/><path d="M16 11h1.5a2.5 2.5 0 0 1 0 5H16"/><path d="M8 3c-.7 1.1.7 1.9 0 3M12 3c-.7 1.1.7 1.9 0 3"/><path d="M3 22h14"/>',
  pk_milk   => '<path d="M8 2h8v3l2 3.5V21a1 1 0 0 1-1 1H7a1 1 0 0 1-1-1V8.5L8 5V2Z"/><path d="M6 8.5h12M8 5h8"/><path d="M9.5 15c1.6-1.3 3.4-1.3 5 0"/>',
  pk_rice   => '<path d="M3 12h18a9 9 0 0 1-18 0Z"/><path d="M6.5 12c0-3 2.4-5 5.5-5s5.5 2 5.5 5"/><path d="M10 9.5v.01M13 8.8v.01M15 10.3v.01M8.8 11v.01"/>',
  pk_oil    => '<path d="M10 2h4v3l2 3v12a2 2 0 0 1-2 2h-4a2 2 0 0 1-2-2V8l2-3V2Z"/><path d="M8 10.5h8"/><path d="M12 13c-1.1 1.4-1.7 2.2-1.7 3a1.7 1.7 0 0 0 3.4 0c0-.8-.6-1.6-1.7-3Z"/>',
  pk_flour  => '<path d="M7 4h10l-1.5 3.2C17.7 9 19 12 19 15.5A5.5 5.5 0 0 1 13.5 21h-3A5.5 5.5 0 0 1 5 15.5C5 12 6.3 9 8.5 7.2L7 4Z"/><path d="M8.5 7.2h7"/><path d="M12 18v-6"/><path d="M12 14.5c-1.6 0-2.6-1-2.6-2.6 1.6 0 2.6 1 2.6 2.6Zm0 0c1.6 0 2.6-1 2.6-2.6-1.6 0-2.6 1-2.6 2.6Z"/>',
  pk_drop   => '<path d="M12 3c-3.6 4.3-6 7.6-6 10.6a6 6 0 0 0 12 0C18 10.6 15.6 7.3 12 3Z"/><path d="M9.3 14.2A2.7 2.7 0 0 0 12 16.9"/>',
  pk_roll   => '<ellipse cx="6.5" cy="12" rx="3" ry="6.5"/><path d="M6.5 5.5H18a3 6.5 0 0 1 0 13H6.5"/><circle cx="6.5" cy="12" r="1"/>',
  pk_bottle => '<path d="M10 2h4v2.5a3 3 0 0 1 2 2.8V20a2 2 0 0 1-2 2h-4a2 2 0 0 1-2-2V7.3a3 3 0 0 1 2-2.8V2Z"/><path d="M8 11h8M8 16h8"/>',
  copy     => '<rect x="9" y="9" width="12" height="12" rx="2"/><path d="M5 15V5a2 2 0 0 1 2-2h10"/>',
  check    => '<path d="M20 6 9 17l-5-5"/>',
  arrow    => '<path d="M5 12h14M13 5l7 7-7 7"/>',
  external => '<path d="M14 4h6v6M20 4l-9 9M19 14v5a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1h5"/>',
  search   => '<circle cx="11" cy="11" r="7"/><path d="m20 20-3.5-3.5"/>',
  menu     => '<path d="M4 7h16M4 12h16M4 17h16"/>',
  close    => '<path d="M6 6l12 12M18 6 6 18"/>',
  globe    => '<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3a14 14 0 0 1 0 18M12 3a14 14 0 0 0 0 18"/>',
  fork     => '<path d="M7 3v8M4.5 3v5a2.5 2.5 0 0 0 5 0V3M7 11v10M17 21V3c-2.2 1.2-3.5 3.8-3.5 7v3H17"/>',
  basket   => '<path d="M4 10h16l-1.6 8.2A2 2 0 0 1 16.4 20H7.6a2 2 0 0 1-2-1.8L4 10Z"/><path d="m8 10 3-6M16 10l-3-6M9.5 14v2.5M14.5 14v2.5"/>',
  bag      => '<path d="M5 8h14l-1 12H6L5 8Z"/><path d="M9 8V6a3 3 0 0 1 6 0v2"/>',
  layers   => '<path d="m12 3 9 5-9 5-9-5 9-5Z"/><path d="m3 13 9 5 9-5"/>',
  list     => '<path d="M10 6h10M10 12h10M10 18h10"/><path d="m3.5 6 1.5 1.5L7.5 5M3.5 12l1.5 1.5 2.5-2.5M3.5 18l1.5 1.5 2.5-2.5"/>',
  lang     => '<path d="M4 5h9M8.5 3v2M11 5c-.8 4-3.5 7-7 8.5M6 9c1.2 2 3 3.6 5 4.5"/><path d="m13 21 4-9 4 9M14.5 18h5"/>',
  gift     => '<rect x="3" y="8" width="18" height="4" rx="1"/><path d="M12 8v13M5 12v8a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-8M12 8H8.5a2.5 2.5 0 1 1 0-5C11 3 12 8 12 8Zm0 0h3.5a2.5 2.5 0 1 0 0-5C13 3 12 8 12 8Z"/>',
  target   => '<circle cx="12" cy="12" r="9"/><circle cx="12" cy="12" r="5"/><circle cx="12" cy="12" r="1"/>',
  page     => '<path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8l-5-5Z"/><path d="M14 3v5h5M9 13h6M9 17h6"/>',
  sliders  => '<path d="M4 6h10M18 6h2M4 12h4M12 12h8M4 18h12"/><circle cx="16" cy="6" r="2"/><circle cx="10" cy="12" r="2"/><circle cx="18" cy="18" r="2"/>',
  shield   => '<path d="M12 3 5 6v6c0 4.4 3 8 7 9 4-1 7-4.6 7-9V6l-7-3Z"/><path d="m9 12 2 2 4-4"/>',
  info     => '<circle cx="12" cy="12" r="9"/><path d="M12 11v5M12 8h.01"/>',
  plus     => '<path d="M12 5v14M5 12h14"/>',
  pin      => '<path d="M12 21s7-6.2 7-12a7 7 0 0 0-14 0c0 5.8 7 12 7 12Z"/><circle cx="12" cy="9" r="2.5"/>',
  tag      => '<path d="M3 12V4h8l10 10-8 8L3 12Z"/><circle cx="7.5" cy="7.5" r="1.5"/>',
  store    => '<path d="M4 9h16l-1-5H5L4 9Z"/><path d="M5 9v11h14V9M9 20v-6h6v6"/>',
  phone    => '<rect x="6" y="2.5" width="12" height="19" rx="3"/><path d="M11 18.5h2"/>',
  play     => '<path fill="currentColor" stroke="none" d="M5 3.8v16.4a1 1 0 0 0 1.5.9l14-8.2a1 1 0 0 0 0-1.8l-14-8.2A1 1 0 0 0 5 3.8Z"/>',
  apple    => '<path fill="currentColor" stroke="none" d="M12.15 6.9c-.95 0-2.42-1.08-3.96-1.04-2.04.03-3.91 1.18-4.96 3.01-2.12 3.68-.55 9.1 1.52 12.09 1.01 1.45 2.2 3.09 3.79 3.04 1.52-.07 2.09-.99 3.93-.99 1.83 0 2.35.99 3.96.95 1.64-.03 2.68-1.48 3.68-2.95 1.16-1.69 1.63-3.33 1.66-3.42-.04-.01-3.18-1.22-3.22-4.86-.03-3.04 2.48-4.49 2.6-4.56-1.43-2.09-3.62-2.32-4.39-2.38-2-.16-3.68 1.09-4.61 1.09Zm3.38-3.07c.84-1.01 1.4-2.43 1.25-3.83-1.21.05-2.66.8-3.53 1.82-.78.9-1.45 2.34-1.27 3.71 1.34.1 2.71-.69 3.55-1.7Z"/>',
  clock    => '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
  menubook => '<path d="M4 5a2 2 0 0 1 2-2h13v16H6a2 2 0 0 0-2 2V5Z"/><path d="M4 19a2 2 0 0 1 2-2h13v4H6a2 2 0 0 1-2-2ZM9 7h6M9 11h6"/>',
  bolt     => '<path d="M13 2 4 14h7l-1 8 9-12h-7l1-8Z"/>',
  megaphone => '<path d="m3 11 15-6v14L3 13v-2Z"/><path d="M7 13.6V18a2 2 0 0 0 4 0v-2.8"/><path d="M21 9.5v5"/>',
  video    => '<rect x="3" y="6" width="13" height="12" rx="2.5"/><path d="m16 10.5 5-3v9l-5-3"/>',
  heart    => '<path fill="currentColor" stroke="none" d="M12 20.6s-7.8-4.7-7.8-10.5a4.4 4.4 0 0 1 7.8-2.8 4.4 4.4 0 0 1 7.8 2.8c0 5.8-7.8 10.5-7.8 10.5Z"/>',
  # Amazon deals categories (data/amazon-deals.json)
  ad_headphones => '<path d="M4 15v-3a8 8 0 0 1 16 0v3"/><rect x="3" y="14" width="5" height="7" rx="2"/><rect x="16" y="14" width="5" height="7" rx="2"/>',
  ad_washer => '<rect x="4" y="2.5" width="16" height="19" rx="2.5"/><path d="M4 7h16M7.5 4.8h.01M10.5 4.8h.01"/><circle cx="12" cy="14" r="4.5"/><path d="M9.5 15c1.2-1 2.8 1 5 0"/>',
  ad_sofa => '<path d="M5 11V8a3 3 0 0 1 3-3h8a3 3 0 0 1 3 3v3"/><path d="M3 13a2 2 0 0 1 4 0v2h10v-2a2 2 0 0 1 4 0v5H3v-5Z"/><path d="M5 18v2M19 18v2"/>',
  ad_shirt => '<path d="M9 3 4 5.5 2.5 10l3.5 1.2V21h12v-9.8l3.5-1.2L20 5.5 15 3a3 3 0 0 1-6 0Z"/>',
  ad_perfume => '<path d="M10 3h4v3h-4zM9 6h6"/><rect x="5" y="9" width="14" height="12" rx="3"/><path d="M12 6v3"/><circle cx="12" cy="15" r="2.5"/>',
  ad_blocks => '<rect x="3" y="13" width="8" height="8" rx="1.5"/><rect x="13" y="13" width="8" height="8" rx="1.5"/><rect x="8" y="3" width="8" height="8" rx="1.5"/><path d="M7 17h.01M17 17h.01M12 7h.01"/>',
  ad_gamepad => '<path d="M7 7h10a5 5 0 0 1 4.6 7l-1.2 3a2.5 2.5 0 0 1-4.2.6L14.5 16h-5l-1.7 1.6a2.5 2.5 0 0 1-4.2-.6l-1.2-3A5 5 0 0 1 7 7Z"/><path d="M7.5 10v3M6 11.5h3M15.5 11h.01M17.5 13h.01"/>',
  calendar => '<rect x="3" y="5" width="18" height="16" rx="2"/><path d="M3 10h18M8 3v4M16 3v4"/><path d="m9.5 15 2 2 3.5-3.5"/>',
  pizza    => '<path d="M12 3 4.5 19.5c4.8 2 10.2 2 15 0Z"/><path d="M6.8 14.5c3.4 1.3 7 1.3 10.4 0"/><circle cx="12" cy="10.5" r="1.2"/><circle cx="10" cy="15.6" r=".9"/><circle cx="14.2" cy="15.6" r=".9"/>',
  facebook => '<path fill="currentColor" stroke="none" d="M14 8h3V4h-3c-2.8 0-4.5 1.8-4.5 4.6V11H7v4h2.5v7h4v-7h3l.5-4h-3.5V9c0-.6.4-1 1-1Z"/>',
  instagram=> '<rect x="3" y="3" width="18" height="18" rx="5"/><circle cx="12" cy="12" r="4"/><circle cx="17.5" cy="6.5" r="1" fill="currentColor" stroke="none"/>',
  tiktok   => '<path fill="currentColor" stroke="none" d="M16.5 3c.3 2.3 1.8 3.9 4 4.1v3.3c-1.5 0-2.9-.4-4-1.2v6.3A5.5 5.5 0 1 1 11 10v3.4a2.2 2.2 0 1 0 2 2.2V3h3.5Z"/>',
  whatsapp => '<path d="M3.5 20.5 4.8 16.3A8.5 8.5 0 1 1 8 19.6Z"/><path fill="currentColor" stroke="none" d="M9.1 7.6c.3 0 .5.1.6.4l.8 1.8c.1.3 0 .6-.2.8l-.6.6c.6 1.3 1.6 2.3 2.9 2.9l.6-.6c.2-.2.5-.3.8-.2l1.8.8c.3.1.4.3.4.6v.4c0 1-1 1.9-2 1.8-3.6-.4-6.5-3.3-6.9-6.9-.1-1 .8-2 1.8-2Z"/>',
  linkedin => '<path fill="currentColor" stroke="none" d="M4 9h4v12H4zM6 3a2 2 0 1 1 0 4 2 2 0 0 1 0-4Zm4 6h3.8v1.7c.6-1 1.9-2 3.9-2 4 0 4.3 2.6 4.3 6V21h-4v-5.5c0-1.5 0-3.3-2-3.3s-2.3 1.5-2.3 3.2V21H10z"/>',
);
# An icon points at its <symbol>; layout() puts each page's symbols in once (a page was carrying the same paths dozens of times)
sub icon { my ($n, $cls) = @_; die "unknown icon \"$n\"
" unless $ICON{$n}; $cls = $cls ? " $cls" : ''; qq{<svg class="icon$cls" viewBox="0 0 24 24" aria-hidden="true"><use href="#ic-$n"/></svg>} }   # stroke and fill come from .icon in site.css

# ------------------------------------------------------------------ static assets (fingerprinted css/js)
remove_tree($OUT) if -d $OUT;
make_path($OUT);
my %ASSET;
File::Find::find({ no_chdir => 1, wanted => sub {
  return unless -f $_;
  my $rel = substr($_, length("$ROOT/static/"));
  $rel =~ s{\\}{/}g;
  my $bytes = slurp($_, 1);
  my $dest = $rel;
  if ($rel =~ m{^((?:css|js)/[a-z-]+)\.(css|js)$}) { $dest = "$1." . substr(md5_hex($bytes), 0, 10) . ".$2"; }
  $ASSET{"/$rel"} = "/$dest";
  spit("$OUT/$dest", $bytes, 1);
}}, "$ROOT/static");
sub asset { $ASSET{$_[0]} // $_[0] }
my %SHOT;
sub app_shot {   # a screen of the app. Browsers keep /img/ for 30 days, so its address changes with the picture
  my ($l, $n) = @_;
  my $u = "/img/app/$l/$n.webp";
  $SHOT{$u} //= do { open my $fh, '<:raw', "$ROOT/static$u" or die "$u: $!"; local $/; $u . '?v=' . substr(md5_hex(scalar <$fh>), 0, 8) };
}
# Logo tiles are 384 px; a 192 px copy (name-192.webp, made by tools/assets.html and the dashboard) covers the small tiles.
sub small_logo { my $f = shift; (my $s = $f) =~ s/\.(\w+)$/-192.$1/; -f "$ROOT/static/img/brands/$s" ? $s : undef }
sub logo_src { my $f = $_[0]{logo}; '/img/brands/' . (small_logo($f) // $f) }   # small copy: search results, 44-64 px tiles
sub logo_attrs {   # src + srcset for a logo shown at $size CSS px
  my ($f, $size) = @_;
  my $s = small_logo($f) or return qq{src="/img/brands/$f"};
  qq{src="/img/brands/$s" srcset="/img/brands/$s 192w, /img/brands/$f 384w" sizes="${size}px"};
}

# ------------------------------------------------------------------ components
sub code_btn {
  my ($b, $l, $lg) = @_;
  if ($b->{noCode} && !$b->{url}) {   # no outbound link: the button opens the products we picked, when the brand has some
    return qq{<a class="code-btn nocode} . ($lg ? ' lg' : '') . '" href="' . brand_url($b, $l) . qq{#picks-title" data-track="picks_jump" data-brand="$b->{key}" aria-label="} . Te($l, 'nocode_picks_aria', name => $b->{name}{$l})
      . '"><span class="code">' . T($l, 'nocode') . '</span><span class="act">' . icon('bag') . '<span class="act-label">' . T($l, 'nocode_picks') . '</span></span></a>'
      if ($PICKS->{brand} // '') eq $b->{key} && @{ $PICKS->{items} // [] };
    return qq{<span class="code-btn nocode static} . ($lg ? ' lg' : '') . '"><span class="code">' . T($l, 'nocode') . '</span></span>';
  }
  my ($go, $aria) = $b->{category} eq 'shopping' ? ('nocode_shop', 'nocode_shop_aria') : ('nocode_go', 'nocode_aria');   # "Shop" for stores like Amazon, "Order" for food
  return qq{<a class="code-btn nocode} . ($lg ? ' lg' : '') . qq{" href="} . esc($b->{url}) . qq{" rel="nofollow sponsored noopener" target="_blank" data-track="brand_link_click" data-brand="$b->{key}" aria-label="}
    . Te($l, $aria, name => $b->{name}{$l}, where => $b->{where}{$l}) . '"><span class="code">' . T($l, 'nocode') . '</span><span class="act">' . icon('external') . '<span class="act-label">' . T($l, $go) . '</span></span></a>' if $b->{noCode};
  my $code = esc($b->{code});
  my $site = $b->{url} ? ' data-go="' . esc($b->{url}) . '"' : '';   # once the code is copied, the message offers the brand's site
  qq{<button type="button" class="code-btn} . ($lg ? ' lg' : '') . ($code =~ /\p{Arabic}/ ? ' arabic' : '') . qq{" data-code="$code" data-brand="$b->{key}"$site aria-label="} . Te($l, 'copy_aria', code => $b->{code}) . qq{">}
  . qq{<span class="code" dir="ltr">$code</span>}
  . qq{<span class="act">} . icon('copy', 'i-copy') . icon('check', 'i-check') . qq{<span class="act-label">} . T($l, 'copy') . qq{</span></span></button>};
}
sub deal_html {
  my ($b, $l) = @_;
  my ($big, $small) = map { esc($_) } @{ $b->{badge}{$l} };
  my $cls = length($b->{badge}{$l}[0]) > 6 ? "deal long" : "deal";   # "100 جنيه" needs a smaller size on narrow cards
  return $l eq 'ar' ? qq{<p class="$cls"><span>$small</span><b dir="auto">$big</b></p>} : qq{<p class="$cls"><b dir="auto">$big</b><span>$small</span></p>};
}
sub brand_url { my ($b, $l) = @_; path_for($l, "/$b->{slug}/") }
sub brand_og { my ($b, $l) = @_; '/img/og/' . ($b->{ended} ? 'codes' : $b->{og} // $b->{key}) . "-$l.png" }   # share image; a code that came from "next" has its own
# Home "Every brand on Foodidu": a small tile per brand or restaurant (logo, name, discount) linking to its page.
sub brand_tile {
  my ($url, $logo, $name, $deal, $flag) = @_;
  qq{<li><a class="btile" href="$url"><span class="logo-tile">$logo</span><b>$name</b><span class="btile-deal">$deal</span>} . ($flag ? qq{<span class="btile-flag">$flag</span>} : '') . '</a></li>';
}
# A small coupon-style card per brand (a restaurant's page: other codes to try).
sub brand_card {
  my ($b, $l) = @_;
  my $n = scalar(my @o = offers_of($b));
  my ($big, $small) = map { esc($_) } @{ $b->{badge}{$l} };
  my $long = length($b->{badge}{$l}[0]) > 6 ? ' long' : '';
  my $deal = $l eq 'ar' ? qq{<span>$small</span><b dir="auto">$big</b>} : qq{<b dir="auto">$big</b><span>$small</span>};
  my $meta = join ' · ', esc($CATN{ $b->{category} }{$l}), region_label($b, $l), ($n > 1 ? ncodes($l, $n) : ());
  my $flag = $b->{exclusive} ? '<span class="bcard-flag">' . icon('gift') . T($l, 'exclusive') . '</span>' : '';
  return '<li><a class="bcard" href="' . brand_url($b, $l) . '"><span class="bcard-top"><span class="logo-tile">' . logo_img($b, $l, 56) . "</span>$flag</span>"
    . '<span class="bcard-name">' . esc($b->{name}{$l}) . qq{</span><span class="bcard-meta">$meta</span>}
    . '<span class="bcard-offer">' . esc(offers_text($b, $l)) . '</span>'
    . qq{<span class="bcard-foot"><span class="bcard-deal$long">$deal</span>} . icon('arrow', 'flip go') . '</span></a></li>';
}
sub regions { my $r = shift; ref $r eq 'ARRAY' ? @$r : ($r // ()) }   # "eg", "gcc", "all" or a list
sub region_label {
  my ($x, $l) = @_;
  return esc($x->{regionLabel}{$l}) if $x->{regionLabel};
  join($l eq 'ar' ? ' و' : ' & ', map { $_ eq 'all' ? T($l, 'all_regions') : T($l, $_) } regions($x->{region}));
}
sub meta_line { my ($b, $l) = @_; esc($CATN{$b->{category}}{$l}) . ' · ' . region_label($b, $l) }
sub logo_img  { my ($b, $l, $size, $eager) = @_; qq{<img } . logo_attrs($b->{logo}, $size) . qq{ alt="} . Te($l, 'logo_alt', name => $b->{name}{$l}) . qq{" width="$size" height="$size"} . ($eager ? ' fetchpriority="high"' : ' loading="lazy"') . qq{ decoding="async">} }

sub ticket {
  my ($b, $l, %o) = @_;
  my $url = brand_url($b, $l);
  my $name = esc($b->{name}{$l});
  my $tag = $o{mini} ? 'p' : ($o{h} // 'h3');
  my $flag = $b->{exclusive} ? '<span class="flag">' . T($l, 'exclusive') . '</span>' : '';
  my $more = $o{mini} ? '' : qq{<a class="ticket-more" href="$url" aria-label="} . T($l, 'details') . qq{: $name">} . '<span class="more-label">' . T($l, 'details') . '</span> ' . icon('arrow', 'flip') . '</a>';
  qq{<article class="ticket"><div class="ticket-main"><div class="ticket-top"><span class="logo-tile">} . logo_img($b, $l, 52, $o{eager}) . qq{</span>}
  . qq{<div><$tag class="ticket-brand"><a href="$url">$name</a></$tag><span class="ticket-meta">} . meta_line($b, $l) . qq{</span></div>$flag</div>}
  . deal_html($b, $l) . qq{<p class="ticket-offer">} . esc($b->{offer}{$l}) . '</p>'
  . ($o{mini} || !fresh($b->{lastVerified}) ? '' : '<p class="ticket-check">' . icon('shield') . T($l, 'checked_short', date => month_year($l, $b->{lastVerified})) . '</p>')
  . '</div>'
  . qq{<div class="ticket-stub">} . code_btn($b, $l) . qq{$more</div></article>};
}
sub ticket_li {
  my ($b, $l, %o) = @_;
  my $search = lc join ' ', $b->{name}{en}, $b->{name}{ar}, $b->{code}, $b->{key};
  my $cls = $o{cls} ? qq{ class="$o{cls}"} : '';
  qq{<li$cls data-cat="$b->{category}" data-region="@{[ join ' ', regions($b->{region}) ]}" data-search="} . esc($search) . qq{">} . ticket($b, $l, %o) . '</li>';
}
sub duo {   # a logo next to Foodidu's, with "Picked by", "On" or "Only on" over it
  my ($mark, $l, $cap) = @_;
  $mark =~ s/ alt="[^"]*"/ alt=""/;
  qq{<p class="duo" aria-hidden="true"><span class="duo-v">$mark</span><span class="duo-f">} . T($l, $cap) . qq{<img src="$LOGO" alt="" width="70" height="28" loading="lazy" decoding="async"></span></p>};
}
# The same code as a card with a photo (the pages that list the codes): the brand's logo next to Foodidu's, the discount on the
# photo, the offer, then the code with its copy button. The whole card opens the brand's page.
sub code_card {
  my ($b, $l, $h, $i) = @_;   # $i: which of the brand's codes in this list
  my $url = brand_url($b, $l);
  my $name = esc($b->{name}{$l});
  my ($big, $small) = map { esc($_) } @{ $b->{badge}{$l} };
  my $long = length($b->{badge}{$l}[0]) > 4 ? ' long' : '';
  my @ph = split ' ', $BRPH{ $b->{key} } // $CATPH{ $b->{category} } // $CATPH{shopping};
  my $ph = $ph[($i // 0) % @ph];
  my $search = lc join ' ', $b->{name}{en}, $b->{name}{ar}, $b->{code}, $b->{key};
  # no code to copy: the button opens the shop, or the brand's page when we have no link
  my ($go, $aria) = $b->{category} eq 'shopping' ? ('nocode_shop', 'nocode_shop_aria') : ('nocode_go', 'nocode_aria');
  my $order = $b->{url} ? '<a class="btn btn-ink" href="' . esc($b->{url}) . qq{" rel="nofollow sponsored noopener" target="_blank" data-track="brand_link_click" data-brand="$b->{key}" aria-label="} . Te($l, $aria, name => $b->{name}{$l}, where => $b->{where}{$l}) . '">' . T($l, $go) . ' ' . icon('external') . '</a>'
    : qq{<a class="btn btn-ink" href="$url" aria-label="} . T($l, 'of_details') . qq{: $name">} . T($l, 'of_details') . '</a>';
  qq{<li class="ofc cc" data-cat="$b->{category}" data-region="@{[ join ' ', regions($b->{region}) ]}" data-search="} . esc($search) . qq{"><div class="ofc-top ph"><img src="/img/of/$ph.webp" alt="" width="576" height="300" loading="lazy" decoding="async">}
  . qq{<p class="ofr-pct$long">} . ($l eq 'ar' ? qq{$small <bdi>$big</bdi>} : qq{<bdi>$big</bdi> $small}) . '</p></div>'
  . duo(logo_img($b, $l, 52), $l, $b->{exclusive} ? 'of_only' : 'of_on')
  . qq{<$h><a href="$url">$name</a></$h><p class="ofr-what">} . esc($b->{offer}{$l}) . '</p>'
  . '<p class="ofr-meta"><span>' . icon('pin') . region_label($b, $l) . '</span>' . (fresh($b->{lastVerified}) ? '<span class="ok">' . icon('shield') . T($l, 'checked_short', date => month_year($l, $b->{lastVerified})) . '</span>' : '') . '</p>'
  . '<div class="ofc-buy">' . ($b->{noCode} ? '<p class="ofr-price cc-no">' . T($l, 'nocode') . '</p>' . $order : code_btn($b, $l) . '<span class="cc-more" aria-hidden="true">' . icon('arrow', 'flip') . '</span>') . '</div></li>';
}
sub code_cards { my ($l, $h, @b) = @_; my %n; '<ul class="ofc-list">' . join('', map { code_card($_, $l, $h, $n{ $_->{key} }++) } @b) . of_add($l, scalar @b, $b[0]{category}) . '</ul>' }
sub faq_html {
  my (@qa) = @_;
  '<div class="faq">' . join('', map { qq{<details><summary>$_->[0]<span class="pm">} . icon('plus') . qq{</span></summary><div class="ans"><p>$_->[1]</p></div></details>} } @qa) . '</div>';
}
sub faq_ld { my (@qa) = @_; { '@type' => 'FAQPage', mainEntity => [ map { { '@type' => 'Question', name => strip_tags($_->[0]), acceptedAnswer => { '@type' => 'Answer', text => strip_tags($_->[1]) } } } @qa ] } }
my %OF_SEARCH;   # language => the offers' search file (written below, before the pages)
sub search_form {   # $bare: without the code-finder line under it
  my ($l, $bare) = @_;
  my $of = $OF_SEARCH{$l} ? qq{ data-offers="$OF_SEARCH{$l}" data-offers-page="} . path_for($l, '/offers/') . '"' : '';
  qq{<form class="search" role="search" action="} . path_for($l, '/promo-codes/') . qq{" autocomplete="off"$of>}
  . qq{<label class="sr-only" for="q">} . T($l, 'search_label') . '</label>'
  . qq{<div class="search-box">} . icon('search') . qq{<input id="q" name="q" type="search" placeholder="} . T($l, 'search_ph') . qq{" role="combobox" aria-autocomplete="list" aria-expanded="false" aria-controls="search-results" enterkeyhint="search">}
  . qq{<button class="btn btn-ink" type="submit">} . T($l, 'search_btn') . '</button></div>'
  . qq{<ul class="search-results" id="search-results" role="listbox" aria-label="} . T($l, 'search_label') . qq{" data-icon="#ic-fork" hidden></ul></form>}
  . ($bare ? '' : '<p class="search-hint"><a href="' . path_for($l, '/code-finder/') . '">' . T($l, 'cf_hint') . ' ' . icon('arrow', 'flip') . '</a></p>');
}
# Hosts of a brand's site for the code finder: "hosts" in brands.json (an entry may add a path, "noon.com/egypt-"), else the host of its url.
sub store_hosts {
  my $b = shift;
  return @{ $b->{hosts} } if $b->{hosts};
  my ($h) = ($b->{url} // '') =~ m{^https?://(?:www\.)?([^/]+)}i;
  return !$h || $h =~ /(?:^|\.)(?:facebook|instagram|google|apple)\.com$/ ? () : ($h);
}
sub band {   # the restaurants band; $wa: + a WhatsApp button (home page only)
  my ($l, $wa) = @_;
  qq{<section class="wrap section-tight"><div class="band"><div><h2>} . T($l, 'band_title') . '</h2><p>' . T($l, 'band_text') . qq{</p><a class="btn btn-sun" href="} . path_for($l, '/business/') . '">' . T($l, 'band_btn') . ' ' . icon('arrow', 'flip') . '</a>' . ($wa ? biz_wa_link($l, 'info', 'btn btn-leaf band-wa', T($l, 'biz_wa_btn')) : '') . qq{</div><img class="face" src="$LOGO" alt="" width="200" height="79" loading="lazy"></div></section>};
}
# Follow the WhatsApp channel: a card in the brand page sidebar ($side), or a strip above the partner band
sub wa_cta {
  my ($l, $side) = @_;
  return '' unless $WA;
  my $a = qq{<a class="btn btn-leaf" href="$WA" rel="noopener" target="_blank" data-track="whatsapp_channel_click">} . icon('whatsapp') . ' ' . T($l, 'wa_btn') . '</a>';
  my $didu = '<img class="didu" src="/img/mascot/didu.svg" alt="" width="88" height="88" loading="lazy">';
  return '<div class="side-card wa-cta side-wa">' . $didu . '<h2>' . T($l, 'wa_title') . '</h2><p>' . T($l, 'wa_text') . "</p>$a</div>" if $side;
  '<section class="wrap section-tight"><div class="wa-cta">' . $didu . '<div class="wa-text"><h2>' . T($l, 'wa_title') . '</h2><p>' . T($l, 'wa_text') . "</p></div>$a</div></section>";
}
sub store_buttons {
  my ($l, $cls) = @_;
  $cls = $cls ? " $cls" : '';
  qq{<div class="stores$cls"><a class="store" href="$PLAY_URL" rel="noopener" target="_blank" data-track="app_download_click" data-store="google_play">} . icon('play')
  . '<span><small>' . T($l, 'gp_small') . '</small><b>' . T($l, 'gp_big') . '</b></span></a>'
  . qq{<a class="store" href="$APPSTORE_URL" rel="noopener" target="_blank" data-track="app_download_click" data-store="app_store">} . icon('apple')
  . '<span><small>' . T($l, 'as_small') . '</small><b>' . T($l, 'as_big') . '</b></span></a></div>';
}
# The app in JSON-LD (home page and /about/): both stores, the official logo and real screenshots.
sub app_ld {
  my ($l) = @_;
  { '@type' => 'MobileApplication', '@id' => "$SITE/#app", name => 'Foodidu', alternateName => ['فوديدو', 'Foodidu: Restaurant Offers'],
    operatingSystem => 'iOS, Android', applicationCategory => 'LifestyleApplication', description => T($l, 'app_desc'),
    url => absu(path_for($l, '/about/')), installUrl => [$APPSTORE_URL, $PLAY_URL], sameAs => [$APPSTORE_URL, $PLAY_URL],
    image => "$SITE/img/foodidu-logo-512.png", screenshot => [ map { "$SITE/img/app/$l/$_->[0].webp" } @APP_SHOTS ],
    inLanguage => [qw(ar en es fr de ru zh)], publisher => { '@id' => "$SITE/#org" }, offers => { '@type' => 'Offer', price => '0', priceCurrency => 'EGP' } }
}
sub app_shots {   # a scrolling row of the real app screens
  my ($l) = @_;
  '<ul class="app-shots">' . join('', map { qq{<li><img src="} . app_shot($l, $_->[0]) . qq{" alt="} . T($l, $_->[1]) . qq{" width="540" height="1174" loading="lazy" decoding="async"></li>} } @APP_SHOTS) . '</ul>';
}
sub app_section {   # what only the app can do, finding places near you, in a few words. A computer gets the QR code too, a phone only the line, one screen and the stores
  my ($l) = @_;
  my %shot = map { ($_->[0] => $_) } @APP_SHOTS;
  my $feats = join '', map { '<li><span class="ic">' . icon($_->[0]) . '</span>' . T($l, "app_d$_->[1]") . '</li>' } (['pin', 1], ['heart', 2], ['menubook', 3], ['megaphone', 4]);
  my $shots = join '', map { qq{<img src="} . app_shot($l, $_->[0]) . qq{" alt="} . T($l, $_->[1]) . qq{" width="540" height="1173" loading="lazy" decoding="async">} } @shot{qw(01_home 02_near_you 06_place)};
  qq{<section class="wrap section-tight" id="app" aria-labelledby="app-title"><div class="app-band"><div class="app-copy">}
  . '<p class="eyebrow">' . T($l, 'app_eyebrow') . qq{</p><h2 class="h2" id="app-title">} . T($l, 'app_title') . '</h2><p class="app-sub">' . T($l, 'app_sub') . qq{</p><ul class="app-feats">$feats</ul></div>}
  . '<div class="app-get"><img class="app-qr" src="/img/app-qr.svg" alt="' . T($l, 'app_qr') . '" width="104" height="104" loading="lazy"><div><p class="app-get-t">' . T($l, 'app_get') . '</p>' . store_buttons($l) . '</div></div>'
  . qq{<div class="app-art">$shots</div></div></section>};
}
# ------------------------------------------------------------------ Foodidu Business look (skin 'biz', static/css/biz.css)
# Example pictures of each service, drawn in HTML/CSS (no stock photos): a QR menu on a phone, a loyalty card,
# a QR code on a table (a real code that opens /business/, made by tools/qr.js), an ordering website and a code on Foodidu.
my %BZM = (
  en => { rest => 'Your restaurant', open => 'Open now', offer => 'Today: a free drink with any meal', cats => ['All', 'Burgers', 'Pizza', 'Drinks'],
    items => [['burger', 'Classic burger', 'Beef, cheddar, house sauce', 145], ['pizza', 'Margherita pizza', 'Tomato, mozzarella, basil', 180], ['drink', 'Mint lemonade', 'Fresh, lightly sweet', 55], ['cake', 'Cheesecake', 'Strawberry or Lotus', 90]],
    word => 'MENU', cur => 'EGP {n}', card => 'Loyalty card', left => '3 more stamps to a free drink', pts => '320 points', stamp => '+1 stamp', table => 'Table 7', scan => 'Scan for the menu',
    url => 'yourrestaurant.com', web_h => 'Hot and fresh, straight to your door', del => 'Delivery', pick => 'Pickup', order => 'Order online',
    place => 'Restaurant · Open now', dir => 'Directions', call => 'Call', menu2 => 'Menu', real => 'Real reviews', review => 'Great food and fast service!',
    tk_on => 'Now on Foodidu', tk_offer => '20% off your first order', tk_code => 'YOUR CODE', tk_copy => 'Copy code', search => 'your restaurant promo code', group => 'Group order (3)', up_q => 'Add fries + a drink?', up_p => '+ EGP 15', up_btn => 'Add' },
  ar => { rest => 'مطعمك', open => 'مفتوح دلوقتي', offer => 'النهارده: مشروب ببلاش مع أي وجبة', cats => ['الكل', 'برجر', 'بيتزا', 'مشروبات'],
    items => [['burger', 'برجر كلاسيك', 'لحم، شيدر، صوص البيت', 145], ['pizza', 'بيتزا مارجريتا', 'طماطم، موتزاريلا، ريحان', 180], ['drink', 'ليمون نعناع', 'فريش وسكره خفيف', 55], ['cake', 'تشيز كيك', 'فراولة أو لوتس', 90]],
    word => 'منيو', cur => '{n} ج.م', card => 'كارت الولاء', left => 'باقي 3 أختام على مشروب ببلاش', pts => '320 نقطة', stamp => '+1 ختم', table => 'ترابيزة 7', scan => 'امسح الكود وشوف المنيو',
    url => 'yourrestaurant.com', web_h => 'سخن وطازة لحد باب بيتك', del => 'توصيل', pick => 'استلام', order => 'اطلب أونلاين',
    place => 'مطعم · مفتوح دلوقتي', dir => 'الاتجاهات', call => 'اتصال', menu2 => 'المنيو', real => 'تقييمات حقيقية', review => 'الأكل جميل والخدمة سريعة!',
    tk_on => 'دلوقتي على Foodidu', tk_offer => 'خصم 20% على أول طلب', tk_code => 'كودك هنا', tk_copy => 'انسخ الكود', search => 'كود خصم مطعمك', group => 'طلب جماعي (٣)', up_q => 'تضيف بطاطس ومشروب؟', up_p => '+15 ج.م', up_btn => 'أضف' },
);
my %FOOD = (
  burger => '<path d="M4 11c0-3.3 3.6-6 8-6s8 2.7 8 6Z"/><path d="M3 14h18"/><path d="M4 17h16v1a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2v-1Z"/>',
  pizza  => '<path d="M3 6c5.5-3 12.5-3 18 0L12 21Z"/><path d="M4.6 9.2c4.6-2 10.2-2 14.8 0"/><circle cx="10" cy="12" r="1"/><circle cx="14" cy="14.5" r="1"/>',
  drink  => '<path d="M6 7h12l-1.5 13a1 1 0 0 1-1 .9h-7a1 1 0 0 1-1-.9Z"/><path d="m12 7 2-5h3"/><path d="M6.5 11h11"/>',
  cake   => '<path d="M4 20h16v-7a2 2 0 0 0-2-2H6a2 2 0 0 0-2 2Z"/><path d="M4 15c2 1.3 4 1.3 6 0s4-1.3 6 0 3 1.3 4 0"/><path d="M12 11V7.5"/><path d="M12 3.8c-.7.9-.7 1.8 0 2.7.7-.9.7-1.8 0-2.7Z"/>',
);
sub food_ic { qq{<svg class="icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" focusable="false">$FOOD{$_[0]}</svg>} }
sub biz_mock {
  my ($l, $k) = @_;
  my $m = $BZM{$l};
  my $price = sub { (my $s = $m->{cur}) =~ s/\{n\}/$_[0]/; $s };
  my $th = sub { qq{<span class="m-th m-$_[0]">} . food_ic($_[0]) . '</span>' };
  my %html = (
    phone => sub {
      '<div class="m-phone"><div class="m-screen"><div class="m-top"><span class="m-logo">' . icon('fork') . "</span><div><b>$m->{rest}</b><small><i></i>$m->{open}</small></div><span class=\"m-group\">" . icon('basket') . "$m->{group}</span></div>"
      . '<p class="m-offer">' . icon('gift') . "<span>$m->{offer}</span></p>"
      . '<div class="m-chips">' . join('', map { '<span' . ($_ == 0 ? ' class="on"' : '') . ">$m->{cats}[$_]</span>" } 0 .. 3) . '</div>'
      . '<ul class="m-items">' . join('', map { '<li>' . $th->($_->[0]) . "<div><b>$_->[1]</b><small>$_->[2]</small></div><em>" . $price->($_->[3]) . '</em></li>'
          . ($_ == $m->{items}[0] ? '<li class="m-up">' . icon('plus') . "<div><b>$m->{up_q}</b><small>$m->{up_p}</small></div><span>$m->{up_btn}</span></li>" : '') } @{ $m->{items} }[0 .. 2]) . '</ul></div></div>';
    },
    card => sub {
      "<div class=\"m-card\"><div class=\"m-card-top\"><span>$m->{card}</span><b>$m->{rest}</b></div><ol class=\"m-stamps\">"
      . join('', map { $_ <= 7 ? '<li class="on">' . icon('check') . '</li>' : $_ == 10 ? '<li class="gift">' . icon('gift') . '</li>' : '<li></li>' } 1 .. 10)
      . "</ol><div class=\"m-card-foot\"><span>$m->{left}</span><b>$m->{pts}</b></div><span class=\"m-chip\">$m->{stamp}</span></div>";
    },
    stand => sub {
      "<div class=\"m-stand\"><div class=\"m-tent\"><span class=\"m-tent-side\">$m->{word}</span><div><small>$m->{table}</small><div class=\"m-qr\"><img src=\"/img/biz/qr-$l.svg\" alt=\"\" width=\"132\" height=\"132\" loading=\"lazy\"><i></i><i></i><i></i><i></i></div>"
      . "<b>$m->{scan}</b><span class=\"m-tent-name\">$m->{rest}</span></div><img class=\"m-tent-didu\" src=\"/img/mascot/didu.svg\" alt=\"\" width=\"58\" height=\"58\" loading=\"lazy\"></div></div>";
    },
    web => sub {
      "<div class=\"m-browser\"><div class=\"m-bar\"><i></i><i></i><i></i><span>$m->{url}</span></div><div class=\"m-page\"><div class=\"m-hero\"><span class=\"m-logo\">" . icon('fork') . "</span><b>$m->{web_h}</b>"
      . "<div class=\"m-toggle\"><span class=\"on\">$m->{del}</span><span>$m->{pick}</span></div><span class=\"m-btn\">$m->{order}</span></div>"
      . '<ul class="m-tiles">' . join('', map { '<li>' . $th->($_->[0]) . "<b>$_->[1]</b><em>" . $price->($_->[3]) . '</em><i>+</i></li>' } @{ $m->{items} }[0 .. 2]) . '</ul></div></div>';
    },
    maps => sub {   # the restaurant on a map, its rating and a review from a customer
      '<div class="m-maps"><div class="m-map"><i class="r1"></i><i class="r2"></i><i class="r3"></i><span class="m-pin">' . icon('pin') . '</span></div>'
      . "<div class=\"m-place\"><b>$m->{rest}</b><div class=\"m-stars\"><span>★★★★★</span><small>$m->{real}</small></div><small>$m->{place}</small>"
      . "<div class=\"m-actions\"><span>$m->{dir}</span><span>$m->{call}</span><span>$m->{menu2}</span></div></div>"
      . '<div class="m-review"><span class="m-avatar">' . icon('fork') . "</span><div><span>★★★★★</span><p>$m->{review}</p></div></div></div>";
    },
    ticket => sub {   # the restaurant's code on Foodidu, found from a Google search
      '<div class="m-serp"><div class="m-search">' . icon('search') . "<span>$m->{search}</span></div><div class=\"m-ticket\"><div class=\"m-tk-l\"><span class=\"m-logo\">" . icon('fork') . "</span><div><small>$m->{tk_on}</small><b>$m->{tk_offer}</b></div></div>"
      . "<div class=\"m-tk-r\"><code>$m->{tk_code}</code><span class=\"m-btn\">$m->{tk_copy}</span></div></div></div>";
    },
  );
  my %label = (maps => 'biz_mock_maps', phone => 'biz_mock_menu', card => 'biz_mock_card', stand => 'biz_mock_stand', web => 'biz_mock_web', ticket => 'biz_mock_tk');
  qq{<figure class="mock mock-$k" role="img" aria-label="} . T($l, $label{$k}) . qq{"><div aria-hidden="true">} . $html{$k}->() . '</div></figure>';
}
# A WhatsApp chat with Foodidu Business, with a ready message ('info' or 'menu'); '' when no number is set
sub biz_wa { my ($l, $what) = @_; my $n = $BIZ && $BIZ->{whatsapp} ? $BIZ->{whatsapp}{number} : ''; $n ? "https://wa.me/$n?text=" . url_enc(T($l, "biz_wa_msg_$what")) : '' }
sub biz_wa_link { my ($l, $what, $cls, $label) = @_; my $u = biz_wa($l, $what) or return ''; qq{<a class="$cls" href="$u" target="_blank" rel="noopener" data-track="business_whatsapp_click">} . icon('whatsapp') . "<span>$label</span></a>" }
# Foodidu Business as an organisation in the JSON-LD of every business page; "gbp" in data/business.json is its Google
# Business Profile link, added to sameAs once the profile is verified.
sub biz_org {
  my $gbp = ($BIZ->{org} // {})->{gbp};
  { '@type' => 'Organization', '@id' => "$SITE/business/#org", name => 'Foodidu Business', url => "$SITE/business/", parentOrganization => { '@id' => "$SITE/#org" },
    logo => { '@type' => 'ImageObject', url => "$SITE/img/biz/logo.png", width => 720, height => 720 },
    ($BIZ->{whatsapp} ? (contactPoint => { '@type' => 'ContactPoint', telephone => "+$BIZ->{whatsapp}{number}", contactType => 'sales', availableLanguage => ['Arabic', 'English'] }) : ()),
    ($gbp ? (sameAs => [$gbp]) : ()) }
}
# Header and footer of the Foodidu Business pages (they replace the Foodidu ones in layout())
sub biz_chrome {
  my ($l, $key, $lang_link, $lastmod) = @_;
  my $b = path_for($l, '/business/');
  my @svc = grep { $_->{page} // 1 } @{ $BIZ->{services} };
  my $svc_page = $key =~ m{^/business/[^/]+/$} && $key ne '/business/qr-menu-generator/';
  my $nav = qq{<a class="nav-desk" href="$b#services"} . ($svc_page ? ' aria-current="page"' : '') . '><span class="nav-ic">' . icon('store') . '</span><span>' . T($l, 'biz_nav_services') . '</span>' . icon('arrow', 'nav-go flip') . '</a>'
    . join('', map { qq{<a class="nav-desk" href="$b#$_->[0]"><span class="nav-ic">} . icon('store') . '</span><span>' . T($l, $_->[1]) . '</span>' . icon('arrow', 'nav-go flip') . '</a>' } ['gallery', 'biz_nav_gallery'], ['work', 'biz_nav_work'])
    . join('', map { my $p = "/business/$_->{key}/"; '<a class="nav-svc" href="' . path_for($l, $p) . '"' . ($key eq $p ? ' aria-current="page"' : '') . '><span class="nav-ic">' . icon($_->{icon}) . '</span><span>' . esc($_->{name}{$l}) . '</span>' . icon('arrow', 'nav-go flip') . '</a>' } @svc)
    . ($BIZ->{tool} ? '<a href="' . path_for($l, '/business/qr-menu-generator/') . '"' . ($key eq '/business/qr-menu-generator/' ? ' aria-current="page"' : '') . '><span class="nav-ic">' . icon('qr') . '</span><span>' . T($l, 'qr_nav') . '</span>' . icon('arrow', 'nav-go flip') . '</a>' : '')
    . qq{<a href="$b#plans"><span class="nav-ic">} . icon('tag') . '</span><span>' . T($l, 'biz_nav_plans') . '</span>' . icon('arrow', 'nav-go flip') . '</a>'
    . qq{<div class="nav-extra"><a class="bz-btn bz-pri" href="$b#join">} . T($l, 'biz_quote') . ' ' . icon('arrow', 'flip') . '</a>' . biz_wa_link($l, 'info', 'bz-btn bz-wa', T($l, 'biz_wa_btn')) . '</div>';
  my $logo = qq{<a class="bz-logo" href="$b" aria-label="Foodidu Business"><img src="$LOGO" alt="Foodidu" width="106" height="42"><span>Business</span></a>};
  my $header = qq{<header class="site-header bz-header"><div class="wrap header-in">$logo<nav class="nav" id="site-nav" aria-label="Foodidu Business">$nav</nav><div class="nav-backdrop" data-nav-close hidden></div>$lang_link}
    . ($BIZ->{whatsapp} ? '<a class="bz-head-wa" href="' . biz_wa($l, 'info') . '" target="_blank" rel="noopener" data-track="business_whatsapp_click" aria-label="' . T($l, 'biz_wa_float') . '">' . icon('whatsapp') . '<bdi dir="ltr">' . esc($BIZ->{whatsapp}{display}) . '</bdi></a>' : '')
    . qq{<a class="bz-btn bz-pri bz-head-cta" href="$b#join">} . T($l, 'biz_quote') . '</a>'
    . '<button class="menu-btn" type="button" aria-expanded="false" aria-controls="site-nav" aria-label="' . T($l, 'menu') . '">' . icon('menu', 'i-menu') . icon('close', 'i-close') . '</button></div></header>';
  my $wa = $BIZ->{whatsapp} ? biz_wa_link($l, 'info', 'bz-foot-wa', T($l, 'biz_wa_btn') . ': <bdi dir="ltr">' . esc($BIZ->{whatsapp}{display}) . '</bdi>') : '';
  my $footer = qq{<footer class="bz-foot"><div class="wrap"><div class="bz-foot-grid"><div class="bz-foot-brand">$logo<p>} . T($l, 'biz_foot_blurb') . "</p>$wa" . '<p class="bz-foot-mail"><a href="mailto:' . esc($CONTACT->{email}) . '"><bdi dir="ltr">' . esc($CONTACT->{email}) . '</bdi></a></p>' . ($CONTACT->{address}{$l} ? '<p class="bz-foot-addr">' . esc($CONTACT->{address}{$l}) . '</p>' : '') . "<img class=\"bz-foot-didu\" src=\"/img/mascot/didu-party.svg\" alt=\"\" width=\"120\" height=\"120\" loading=\"lazy\"></div>"
    . '<nav aria-label="' . T($l, 'biz_foot_svc') . '"><h2>' . T($l, 'biz_foot_svc') . '</h2><ul>' . join('', map { '<li><a href="' . path_for($l, "/business/$_->{key}/") . '">' . esc($_->{name}{$l}) . '</a></li>' } @svc)
    . ($BIZ->{tool} ? '<li><a href="' . path_for($l, '/business/qr-menu-generator/') . '">' . esc($BIZ->{tool}{name}{$l}) . '</a></li>' : '')
    . join('', map { '<li><a href="' . path_for($l, "/business/$_->{key}/") . '">' . esc($_->{name}{$l}) . '</a></li>' } @{ $BIZ->{audiences} // [] }, @{ $BIZ->{guides} // [] })
    . qq{<li><a href="$b#plans">} . T($l, 'biz_nav_plans') . '</a></li><li><a href="' . path_for($l, '/business/pay/') . '" rel="nofollow">' . ($l eq 'ar' ? 'ادفع بكود الدفع' : 'Pay with a code') . '</a></li></ul></nav>'
    . '<nav aria-label="Foodidu"><h2>Foodidu</h2><ul><li><a href="' . path_for($l, '/') . '">' . T($l, 'biz_foot_main') . '</a></li><li><a href="' . path_for($l, '/privacy-policy/') . '">' . T($l, 'privacy') . '</a></li>'
    . '<li><a href="' . path_for($l, '/terms-and-conditions/') . '">' . T($l, 'terms') . '</a></li><li><a href="' . path_for($l, '/refund-policy/') . '">' . T($l, 'rf_nav') . '</a></li></ul></nav>'
    . qq{</div><p class="bz-foot-bottom">© $YEAR Foodidu Business} . ($lastmod ? '<span class="bz-updated">' . T($l, 'updated', date => qq{<time datetime="$lastmod">} . fmt_date($l, $lastmod) . '</time>') . '</span>' : '') . '</p></div></footer>'
    . ($BIZ->{whatsapp} ? '<a class="bz-float-wa" href="' . biz_wa($l, 'info') . '" target="_blank" rel="noopener" data-track="business_whatsapp_click" aria-label="' . T($l, 'biz_wa_float') . '">' . icon('whatsapp') . '</a>' : '');
  ($header, $footer);
}
sub crumbs_html {
  my ($l, $crumbs) = @_;
  my @li;
  for my $i (0 .. $#$crumbs) {
    my ($n, $p) = @{ $crumbs->[$i] };
    push @li, $i == $#$crumbs ? '<li><span aria-current="page">' . esc($n) . '</span></li>' : qq{<li><a href="$p">} . esc($n) . '</a></li>';
  }
  qq{<nav class="crumbs" aria-label="Breadcrumb"><ol>} . join('', @li) . '</ol></nav>';
}

# ------------------------------------------------------------------ layout
# The Saudi pages (/ksa/, the Gulf brands' pages, the posts with "region": "gcc") have their own header and footer, so a
# visitor from Saudi Arabia stays among them: no tab, logo or footer link leads to the Egyptian pages, except the one that
# says so. The contact and legal pages are shared: they carry this chrome in a <template>, and static/js/site.js puts it in
# when the address ends in #sa (nothing is stored). Words: data/ksa.json, "menu".
sub sa_brand { my $b = shift; @KSA && $KSA_BRAND{ $b->{key} } && !ref $b->{region} && ($b->{region} // '') eq 'gcc' }
sub ksa_card {   # $b: one of @KSA with its url for this language
  my ($b, $l, $h, $name) = @_;
  my $n = $b->{logo} =~ s/\.webp$//r; my ($x, $y) = map { esc($_) } @{ $b->{badge}{$l} };
  '<li class="ksa-code" style="--k:' . $b->{color}[0] . ';--on:' . $b->{color}[1] . '"><p class="ksa-pct"><img src="/img/brands/' . $n . '-192.webp" alt="" width="44" height="44" decoding="async"><b dir="ltr">' . $x . '</b> <span>' . $y . '</span></p>'
    . qq{<div class="ksa-in"><$h>$name</$h><p>} . esc($b->{offer}{$l}) . '</p>' . code_btn($b, $l) . '</div></li>';
}
# The body of a Saudi code page, one design for the stores of brands.json and of ksa-pages.json: the ticket on the skyline, a receipt of
# facts beside the steps, the tips on green, the questions, then the other Saudi codes in a strip. On phones a small bar keeps the code at hand.
sub sa_ticket {   # %$o: badge, offer, color, terms (text) and the code_btn fields
  my ($o, $l) = @_;
  my ($x, $y) = map { esc($_) } @{ $o->{badge}{$l} };
  '<div class="sp-ticket" style="--k:' . $o->{color}[0] . ';--on:' . $o->{color}[1] . '"><p class="sp-pct' . (length($o->{badge}{$l}[0]) > 4 ? ' long' : '') . '"><b dir="auto">' . $x . '</b><span>' . $y . '</span></p><div class="sp-in"><p class="sp-offer">' . esc($o->{offer}{$l}) . '</p>' . code_btn($o, $l, 1)
    . ($o->{terms} ? '<details class="sp-terms"><summary>' . T($l, 'b_terms') . icon('plus') . '</summary><p>' . esc($o->{terms}{$l}) . '</p></details>' : '') . '</div></div>';
}
sub sp_link { my ($e, $l, $t) = @_; '<a href="' . path_for($l, "/$KSA_SP{ $e->{key} }{slug}/") . qq{">$t</a>} }
sub shown_card {   # a code a store shows on its own site ("shown" in ksa.json), with a link to its page
  my ($e, $l, $h, $add) = @_; $h //= 'h3';
  my ($x, $y) = map { esc($_) } @{ $e->{badge}{$l} };
  '<li class="ksa-code" style="--k:' . $e->{color}[0] . ';--on:' . $e->{color}[1] . '"><p class="ksa-pct"><b dir="auto">' . $x . '</b> <span>' . $y . '</span></p><div class="ksa-in">' . "<$h>" . sp_link($e, $l, esc($e->{name}{$l})) . "</$h><p>" . esc($e->{offer}{$l}) . ($add ? ' <b>' . esc($add) . '</b>' : '') . '</p>'
    . code_btn({ %$e, url => $e->{url}{$l}, category => 'shopping' }, $l) . '</div></li>';
}
sub sa_strip {   # every other Saudi code, as small tickets, the stores of the same kind first ("groups" in ksa-pages.json)
  my ($l, $key) = @_;
  my @c = ((map { [$_, brand_url($_, $l)] } grep { sa_brand($_) } @KSA), (map { [$_->{e}, path_for($l, "/$_->{slug}/")] } grep { $_->{live} } @KSA_SP));
  my %near = map { ($_ => 1) } map { @$_ } grep { grep { $_ eq $key } @$_ } @{ $KSP->{groups} // [] };
  @c = ((grep { $near{ $_->[0]{key} } } @c), (grep { !$near{ $_->[0]{key} } } @c));
  '<section class="wrap section-tight sp-more" aria-labelledby="sp-more"><div class="sp-more-h"><h2 class="h2" id="sp-more">' . esc($KSP->{text}{$l}{strip}) . '</h2><a href="' . path_for($l, '/ksa/') . '">' . esc($KSP->{text}{$l}{all}) . ' ' . icon('arrow', 'flip') . '</a></div><ul class="sp-strip">'
    . join('', map { my ($e, $u) = @$_; my ($x, $y) = map { esc($_) } @{ $e->{badge}{$l} };
      qq{<li><a href="$u" style="--k:$e->{color}[0];--on:$e->{color}[1]"><span class="sp-chip"><b dir="auto">$x</b><small>$y</small></span><span class="sp-name">} . esc($e->{name}{$l}) . '</span></a></li>' } grep { $_->[0]{key} ne $key } @c) . '</ul></section>';
}
sub sa_body {   # crumbs, logo, h1, chip, note, tickets, go, left, right, wide, about, faqh, faq (html), key, bar (a code_btn hash)
  my ($l, %p) = @_;
  $_ //= '' for @p{qw(logo chip note tickets go left right wide about foot)};
  my $two = $p{left} && $p{right} ? ' two' : '';
  my $mid = $p{left} || $p{right} ? qq{<div class="wrap sp-mid$two">$p{left}$p{right}</div>} : '';
  my $bar = '';
  if (my $o = $p{bar}) { my ($x, $y) = map { esc($_) } @{ $o->{badge}{$l} }; $bar = qq{<div class="sp-bar" id="sp-bar"><p><b dir="auto">$x</b> $y</p>} . code_btn($o, $l) . '</div>' }
  <<"HTML";
<div class="sp">
<section class="page-hero ksa-hero sp-hero">
<div class="wrap">
@{[ crumbs_html($l, $p{crumbs}) ]}
<div class="sp-top">
<div class="sp-id">$p{logo}<div><h1>$p{h1}</h1>$p{chip}</div></div>
<div class="sp-tickets" id="sp-tickets">$p{tickets}$p{note}$p{go}</div>
</div>
</div>
</section>
$mid
$p{wide}
<section class="wrap section-tight two-col sp-faq" aria-labelledby="faq-title">
<div><h2 class="h2" id="faq-title">$p{faqh}</h2><p>$p{about}</p></div>
<div>$p{faq}$p{foot}</div>
</section>
@{[ sa_strip($l, $p{key}) ]}
$bar
</div>
HTML
}
sub sp_tips { my ($h, $li, $more) = @_; '<section class="wrap sp-tips" aria-labelledby="tips-title"><div><h2 id="tips-title">' . $h . '</h2><ul>' . join('', map { '<li>' . icon($_->[0]) . '<div><b>' . esc($_->[1]) . '</b><span>' . esc($_->[2]) . '</span></div></li>' } @$li) . '</ul>' . ($more // '') . '</div></section>' }
sub sa_posts { grep { ($_->{region} // '') eq 'gcc' && (!$_->{seasonEnd} || $_->{seasonEnd} ge $TODAY) } @PUB }
sub sa_chrome {
  my ($l, $key, $lang_link) = @_;
  my $m = $KSA->{text}{$l}{menu}; my $k = path_for($l, '/ksa/');
  my @nav = ([$m->{all}, $k, '/ksa/', 'tag'], (@KSA_SHOWN ? [$m->{stores}, "$k#ksa-shown", '', 'bag'] : ()), (@KSA_APPS ? [$m->{cards}, "$k#ksa-apps", '', 'gift'] : ()),
    map { [$m->{posts}{ $_->{slug} } // $_->{h1}{$l}, post_url($_, $l), "/blog/$_->{slug}/", $m->{icons}{ $_->{slug} } // 'menubook'] } sa_posts());
  my $tile = 0;
  my $nav = join '', map { qq{<a href="$_->[1]"} . (++$tile > 2 * int(@nav / 2) ? ' class="row"' : '') . ($_->[2] eq $key ? ' aria-current="page"' : '') . '><span class="nav-ic">' . icon($_->[3]) . '</span><span>' . esc($_->[0]) . '</span>' . icon('arrow', 'nav-go flip') . '</a>' } @nav;
  my $home = esc($m->{all});
  my $logo = sub { my ($w, $h, $lazy) = @_; qq{<a class="brand" href="$k" aria-label="Foodidu: $home"><img src="$LOGO" width="$w" height="$h" alt="Foodidu"$lazy></a>} };
  my $header = '<header class="site-header is-home sa"><div class="wrap header-in">' . $logo->(116, 46, '') . '<nav class="nav" id="site-nav" aria-label="' . T($l, 'mainnav') . qq{">$nav</nav><div class="nav-backdrop" data-nav-close hidden></div>$lang_link}
    . '<button class="menu-btn" type="button" aria-expanded="false" aria-controls="site-nav" aria-label="' . T($l, 'menu') . '">' . icon('menu', 'i-menu') . icon('close', 'i-close') . '</button></div></header>';
  my $li = sub { qq{<li><a href="$_[0]">} . esc($_[1]) . '</a></li>' };
  my $col = sub { my ($t, @li) = @_; '<nav aria-label="' . esc($t) . '"><details class="foot-d" open><summary><h2>' . esc($t) . '</h2></summary><ul class="foot-links">' . join('', @li) . '</ul></details></nav>' };
  my $footer = '<footer class="site-footer"><div class="wrap"><div class="foot-grid"><div class="foot-brand">' . $logo->(140, 55, ' loading="lazy"') . '<p>' . esc($m->{blurb}) . '</p></div>'
    . $col->($KSA->{text}{$l}{nav}, map { $li->(brand_url($_, $l), T($l, 'foot_code_link', name => $_->{name}{$l})) } grep { sa_brand($_) } @KSA)
    . $col->('Foodidu', $li->($k, $m->{all}), (map { $li->(post_url($_, $l), $_->{h1}{$l}) } sa_posts()), $li->(path_for($l, '/contact/') . '#sa', T($l, 'foot_contact')),
        $li->(path_for($l, '/privacy-policy/') . '#sa', T($l, 'privacy')), $li->(path_for($l, '/terms-and-conditions/') . '#sa', T($l, 'terms')), $li->(path_for($l, '/'), $m->{egypt}))
    . qq{</div><div class="foot-bottom"><span>© $YEAR Foodidu.</span><span>} . T($l, 'disclaimer') . '</span></div></div></footer>';
  ($header, $footer);
}
my @PAGES;   # for the sitemap and llms.txt: { key, lang, lastmod, title, desc }
sub layout {
  my (%a) = @_;
  my $l = $a{lang}; my $key = $a{key};
  my $other = $l eq 'en' ? 'ar' : 'en';
  my $url = absu(path_for($l, $key));
  my $title = $a{title};
  my $og = absu($a{og} // "/img/og/home-$l.png");
  my @g = (
    { '@type' => 'Organization', '@id' => "$SITE/#org", name => 'Foodidu', alternateName => 'فوديدو', url => "$SITE/", description => T($l, 'org_desc'),
      logo => { '@type' => 'ImageObject', url => "$SITE/img/foodidu-logo-512.png", width => 512, height => 512 }, image => "$SITE/img/foodidu-logo-512.png",
      sameAs => [ (map { $_->[2] } @SOCIAL), $YOUTUBE_URL, $APPSTORE_URL, $PLAY_URL ] },
    { '@type' => 'WebSite', '@id' => "$SITE/#website", url => "$SITE/", name => 'Foodidu', alternateName => 'فوديدو', inLanguage => ['en', 'ar'], publisher => { '@id' => "$SITE/#org" } },
    { '@type' => ($a{pagetype} // 'WebPage'), '@id' => "$url#webpage", url => $url, name => $title, description => $a{desc}, inLanguage => $l,
      isPartOf => { '@id' => "$SITE/#website" }, dateModified => ($a{lastmod} // $DATA_DATE), primaryImageOfPage => { '@type' => 'ImageObject', url => $og },
      ($a{crumbs} ? (breadcrumb => { '@id' => "$url#breadcrumb" }) : ()), ($a{about} ? (about => $a{about}) : ()) },
  );
  if ($a{crumbs}) {
    my $i = 0;
    push @g, { '@type' => 'BreadcrumbList', '@id' => "$url#breadcrumb",
      itemListElement => [ map { { '@type' => 'ListItem', position => ++$i, name => $_->[0], item => absu($_->[1]) } } @{ $a{crumbs} } ] };
  }
  push @g, biz_org() if ($a{skin} // '') eq 'biz';
  push @g, @{ $a{ld} // [] };
  my $ld = JSON::PP->new->canonical->encode({ '@context' => 'https://schema.org', '@graph' => \@g });
  $ld =~ s{</}{<\\/}g;

  my %fd = (t => { map { ($_ => T($l, $_)) } qw(copy copied copiedToast copyFail noResults srCodes srOffers srGuide srAll sending formOk formErr) }, %{ $a{fd} // {} });
  my $fd = JSON::PP->new->canonical->encode(\%fd); $fd =~ s{</}{<\\/}g;

  my $home = path_for($l, '/');
  my $codes = path_for($l, '/promo-codes/');
  my @nav = (
    [T($l, 'nav_codes'), $codes, 'codes', 'tag'], ($OF ? [T($l, 'nav_offers'), path_for($l, '/offers/'), 'offers', 'fork'] : ()),
    (@DDEALS ? [T($l, 'dd_nav'), path_for($l, '/day-deals/'), 'daydeals', 'calendar'] : ()), [T($l, 'nav_groc'), "$codes#groceries", '', 'basket'],
    [T($l, 'nav_shop'), "$codes#shopping", '', 'bag'], (-f "$ROOT/data/places.json" ? [T($l, 'nav_best'), path_for($l, '/best/'), 'best', 'pin'] : ()), (@PUB ? [T($l, 'blog_nav'), path_for($l, '/blog/'), 'blog', 'menubook'] : ()), [T($l, 'nav_partner'), path_for($l, '/business/'), 'business', 'store'],
  );
  my $tile = 0;   # on phones an even number of tiles, then rows (static/css/site.css)
  my $nav = join '', map { qq{<a href="$_->[1]"} . (++$tile > 2 * int((@nav - 2) / 2) ? ' class="row"' : '') . ($_->[2] && ($a{nav} // '') eq $_->[2] ? ' aria-current="page"' : '') . '><span class="nav-ic">' . icon($_->[3]) . "</span><span>$_->[0]</span>" . icon('arrow', 'nav-go flip') . '</a>' } @nav;
  my $other_label = $other eq 'ar' ? 'العربية' : 'English';
  $nav .= '<div class="nav-extra"><p class="nav-label">' . T($l, 'menu_more') . '</p>'
    . store_buttons($l, 'stores-menu') . '</div>';
  # hold: a real page for visitors that Google is asked to leave out for now (noindex, not in the sitemap), but it keeps
  # the app banners that noindex pages (drafts, ad landings, 404) drop
  my $unlisted = $a{noindex} || $a{hold};
  my $alt_links = $unlisted ? '' : join("\n", map { qq{<link rel="alternate" hreflang="$_->[0]" href="$_->[1]">} } alternates($key));
  my $lang_link = $a{nolang} ? '' : qq{<a class="lang" href="} . path_for($other, $key) . qq{" hreflang="$other" lang="$other" aria-label="$other_label">} . icon('globe') . qq{<span class="lang-long">$other_label</span></a>};
  my $robots = $unlisted ? 'noindex,follow' : 'index,follow,max-image-preview:large,max-snippet:-1';
  my $locale = $a{locale} // ($l eq 'ar' ? 'ar_EG' : 'en_US');
  my $olocale = $l eq 'ar' ? 'en_US' : 'ar_EG';
  my $css = asset('/css/site.css'); my $js = asset('/js/site.js');
  my $etitle = esc($title); my $edesc = esc($a{desc});

  my $foot_codes = join '', map { qq{<li><a href="} . brand_url($_, $l) . '">' . Te($l, 'foot_code_link', name => $_->{name}{$l}) . '</a></li>' } @BRANDS;
  my $social = join '', map { qq{<a href="$_->[2]" rel="noopener" target="_blank" aria-label="Foodidu on $_->[1]">} . icon($_->[0]) . '</a>' } @SOCIAL;

  my $html = <<"HTML";
<!doctype html>
<html lang="$l" dir="@{[ $l eq 'ar' ? 'rtl' : 'ltr' ]}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>$etitle</title>
<meta name="description" content="$edesc">
<meta name="robots" content="$robots">
@{[ $unlisted ? '' : qq{<link rel="canonical" href="$url">} ]}
$alt_links
<meta name="theme-color" content="#FFD15C">
@{[ $a{noindex} || ($a{skin} // '') eq 'biz' ? '' : qq{<meta name="apple-itunes-app" content="app-id=$APP_ID@{[ $APP_PT ? ", affiliate-data=pt=$APP_PT&amp;ct=website-smart-banner" : '' ]}">} ]}
<meta property="og:type" content="website">
<meta property="og:site_name" content="Foodidu">
<meta property="og:title" content="$etitle">
<meta property="og:description" content="$edesc">
<meta property="og:url" content="$url">
<meta property="og:image" content="$og">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="630">
<meta property="og:image:alt" content="$etitle">
<meta property="og:locale" content="$locale">
<meta property="og:locale:alternate" content="$olocale">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:site" content="\@foodidu_official">
<meta name="twitter:title" content="$etitle">
<meta name="twitter:description" content="$edesc">
<meta name="twitter:image" content="$og">
<link rel="icon" href="/favicon.ico" sizes="32x32">
<link rel="icon" href="/img/icon-192.png" type="image/png" sizes="192x192">
<link rel="apple-touch-icon" href="/apple-touch-icon.png">
<link rel="manifest" href="/site.webmanifest">
<link rel="preload" href="/fonts/readex-pro-@{[ $l eq 'ar' ? 'arabic' : 'latin' ]}-v27.woff2" as="font" type="font/woff2" crossorigin>
<link rel="preload" href="/fonts/lalezar-@{[ $l eq 'ar' ? 'arabic' : 'latin' ]}-v16.woff2" as="font" type="font/woff2" crossorigin>
<link rel="stylesheet" href="$css">
<script type="application/ld+json">$ld</script>
<script src="$js" defer></script>
</head>
<body>
<a class="skip" href="#main">@{[ T($l, 'skip') ]}</a>
<header class="site-header is-home">
<div class="wrap header-in">
<a class="brand" href="$home" aria-label="@{[ T($l, 'home_logo') ]}"><img src="$LOGO" width="116" height="46" alt="Foodidu"></a>
<nav class="nav" id="site-nav" aria-label="@{[ T($l, 'mainnav') ]}">$nav</nav>
<div class="nav-backdrop" data-nav-close hidden></div>
$lang_link
<button class="menu-btn" type="button" aria-expanded="false" aria-controls="site-nav" aria-label="@{[ T($l, 'menu') ]}">@{[ icon('menu', 'i-menu') . icon('close', 'i-close') ]}</button>
</div>
</header>
<main id="main">
$a{body}
</main>
<footer class="site-footer">
<div class="wrap">
<div class="foot-grid">
<div class="foot-brand"><a class="brand" href="$home" aria-label="@{[ T($l, 'home_logo') ]}"><img src="$LOGO" width="140" height="55" alt="Foodidu" loading="lazy"></a><p>@{[ T($l, 'foot_blurb') ]}</p><p class="foot-sister">@{[ T($l, 'foot_sister', link => qq{<a href="https://dealora-offers.online/$l">} . T($l, 'foot_sister_name') . '</a>') ]}</p><div class="social">$social</div><h2 class="foot-app">@{[ T($l, 'foot_app') ]}</h2>@{[ store_buttons($l, 'stores-foot') ]}</div>
<nav aria-label="@{[ T($l, 'foot_codes') ]}"><details class="foot-d" open><summary><h2>@{[ T($l, 'foot_codes') ]}</h2></summary><ul class="foot-links cols">$foot_codes</ul></details></nav>
<nav aria-label="Foodidu"><details class="foot-d" open><summary><h2>Foodidu</h2></summary><ul class="foot-links">
<li><a href="@{[ path_for($l, '/about/') ]}">@{[ T($l, 'foot_about') ]}</a></li>
<li><a href="@{[ path_for($l, '/contact/') ]}">@{[ T($l, 'foot_contact') ]}</a></li>
<li><a href="$codes">@{[ T($l, 'foot_all') ]}</a></li>
@{[ @FO ? '<li><a href="' . path_for($l, '/first-order-promo-codes/') . '">' . T($l, 'fo_h1') . '</a></li>' : '' ]}
@{[ @KSA ? '<li><a href="' . path_for($l, '/ksa/') . '">' . esc($KSA->{text}{$l}{nav}) . '</a></li>' : '' ]}
<li><a href="@{[ path_for($l, '/noon-food-offers/') ]}">@{[ esc($NF->{text}{$l}{nav}) ]}</a></li>
<li><a href="@{[ path_for($l, '/code-finder/') ]}">@{[ T($l, 'cf_nav') ]}</a></li>
@{[ $OF ? '<li><a href="' . path_for($l, '/offers/') . '">' . T($l, 'of_nav') . '</a></li>' : '' ]}
@{[ @DDEALS ? '<li><a href="' . path_for($l, '/day-deals/') . '">' . T($l, 'dd_nav') . '</a></li>' : '' ]}
@{[ @PUB ? '<li><a href="' . path_for($l, '/blog/') . '">' . T($l, 'blog_h1') . '</a></li>' : '' ]}
@{[ -f "$ROOT/data/places.json" ? '<li><a href="' . path_for($l, '/best/') . '">' . ($l eq 'ar' ? 'أفضل المطاعم في مصر' : 'Best restaurants in Egypt') . '</a></li>' : '' ]}
@{[ join '', map { '<li><a href="' . rest_url($_, $l) . '">' . Te($l, 'ro_h1', name => $_->{name}{$l}) . '</a></li>' } @RESTS ]}
<li><a href="@{[ path_for($l, '/business/') ]}">Foodidu Business</a></li>
@{[ $BIZ ? join '', map { '<li><a href="' . path_for($l, "/business/$_->{key}/") . '">' . esc($_->{name}{$l}) . '</a></li>' } grep { $_->{page} // 1 } @{ $BIZ->{services} } : '' ]}
@{[ $BIZ && $BIZ->{tool} ? '<li><a href="' . path_for($l, '/business/qr-menu-generator/') . '">' . esc($BIZ->{tool}{name}{$l}) . '</a></li>' : '' ]}
@{[ $BIZ && $BIZ->{whatsapp} ? qq{<li><a href="https://wa.me/$BIZ->{whatsapp}{number}" target="_blank" rel="noopener" data-track="business_whatsapp_click">} . T($l, 'foot_biz_wa') . ' <bdi dir="ltr">' . esc($BIZ->{whatsapp}{display}) . '</bdi></a></li>' : '' ]}
<li><a href="@{[ path_for($l, '/privacy-policy/') ]}">@{[ T($l, 'privacy') ]}</a></li>
<li><a href="@{[ path_for($l, '/terms-and-conditions/') ]}">@{[ T($l, 'terms') ]}</a></li>
<li><a href="@{[ path_for($l, '/refund-policy/') ]}">@{[ T($l, 'rf_nav') ]}</a></li>
</ul></details></nav>
</div>
<div class="foot-bottom"><span>© $YEAR Foodidu. @{[ T($l, 'made') ]}</span><span>@{[ T($l, 'disclaimer') ]}</span></div>
</div>
</footer>
<div class="toast" id="toast" role="status" aria-live="polite"><img class="didu" src="/img/mascot/didu-party.svg" alt="" width="48" height="48"><span></span><a class="toast-go" target="_blank" rel="nofollow sponsored noopener" data-track="brand_link_click" hidden>@{[ T($l, 'goSite') . ' ' . icon('external') ]}</a></div>
@{[ $a{noindex} || ($a{skin} // '') eq 'biz' ? '' : qq{<div class="app-pop" id="app-pop" hidden><img src="/img/icon-192.png" alt="" width="48" height="48"><div class="app-pop-t"><b>} . ($l eq 'ar' ? 'تطبيق فوديدو' : 'Foodidu app') . '</b><span>' . ($l eq 'ar' ? 'أكواد خصم وأماكن قريبة منك. مجانًا.' : 'Promo codes and places near you. Free.') . qq{</span></div><a class="btn btn-ink" href="$APPSTORE_URL" data-ios="@{[ $APP_PT ? "https://apps.apple.com/app/apple-store/id$APP_ID?pt=$APP_PT&amp;ct=website-banner&amp;mt=8" : $APPSTORE_URL ]}" data-android="$PLAY_URL&amp;referrer=utm_source%3Dfoodidu.com%26utm_medium%3Dinstall_banner%26utm_campaign%3Dwebsite-banner" data-get="/get/?c=website-banner-desktop" rel="noopener" target="_blank" data-track="app_download_click" data-store="install_banner">} . ($l eq 'ar' ? 'حمّل التطبيق' : 'Get the app') . qq{</a><div class="app-pop-qr"><img src="/img/app-qr.svg" alt="} . ($l eq 'ar' ? 'كود QR لتحميل تطبيق فوديدو' : 'QR code to download the Foodidu app') . qq{" width="96" height="96" loading="lazy"><span>} . ($l eq 'ar' ? 'صوّر الكود بكاميرا موبايلك وحمّل التطبيق على طول.' : 'Point your phone camera at the code to get the app.') . qq{</span></div><button type="button" class="app-pop-x" data-app-pop-close aria-label="} . ($l eq 'ar' ? 'إغلاق' : 'Close') . qq{">×</button></div>} ]}
<script id="fd-data" type="application/json">$fd</script>
</body>
</html>
HTML
  $html =~ s/\n{2,}/\n/g;
  if ($a{sa}) {   # a Saudi page: its own header and footer, and no app pop-up or App Store banner (the app is about Egypt)
    my ($sh, $sf) = sa_chrome($l, $key, $lang_link);
    $html =~ s{<header class="site-header is-home">.*?</header>}{$sh}s or die "Saudi header\n";
    $html =~ s{<footer class="site-footer">.*?</footer>}{$sf}s or die "Saudi footer\n";
    $html =~ s{<meta name="apple-itunes-app"[^>]*>\n?}{};
    $html =~ s{<div class="app-pop" id="app-pop".*?(?=<script id="fd-data")}{}s or $a{noindex} or die "Saudi pop-up\n";   # a page out of Google has none
  } elsif (@KSA && $key =~ m{^/(?:contact|privacy-policy|terms-and-conditions)/$}) {
    my ($sh, $sf) = sa_chrome($l, $key, $lang_link =~ s{(href="[^"#]+)"}{$1#sa"}r);
    $html =~ s{(<script id="fd-data")}{<template id="sa-chrome">$sh$sf</template>\n$1} or die "Saudi template\n";
  }
  if (($a{skin} // '') eq 'biz') {   # Foodidu Business: its own header, footer, colours and fonts (static/css/biz.css)
    my ($bh, $bf) = $a{bare} ? ('', '') : biz_chrome($l, $key, $lang_link, $a{lastmod});   # bare: the page brings its own top (the demo menu)
    $html =~ s{<header class="site-header is-home">.*?</header>}{$bh}s or die "biz header\n";
    $html =~ s{<footer class="site-footer">.*?</footer>}{$bf}s or die "biz footer\n";
    $html =~ s{<body>}{'<body class="biz' . ($a{bare} ? ' bare' : ' bz-ag') . ($a{bodyclass} ? " $a{bodyclass}" : '') . '">'}e;   # bz-ag: the agency look in biz.css
    $html =~ s{<meta name="theme-color" content="#FFD15C">}{'<meta name="theme-color" content="' . ($a{bare} ? '#0B6E4F' : '#17100A') . '">'}e;   # the night colour of the header
    $html =~ s{<link rel="preload" href="/fonts/lalezar[^>]*>\n}{} if $a{bare};   # the bold look's headlines use Lalezar; the bare demo menu does not
    my $bcss = asset('/css/biz.css');
    my $more = join '', map { qq{\n<link rel="stylesheet" href="$_">} } @{ $a{styles} // [] };
    $html =~ s{(<link rel="stylesheet" href="[^"]+">)}{$1\n<link rel="stylesheet" href="$bcss">$more};
  }
  my $pagejs = join '', map { qq{\n<script src="$_" defer></script>} } @{ $a{scripts} // [] };
  $html =~ s{(<script src="[^"]+" defer></script>)}{$1$pagejs} if $pagejs;
  # the icons this page uses, once each, right after <body> (icon() only points at them)
  my %seen; my @used = grep { $ICON{$_} && !$seen{$_}++ } $html =~ /#ic-([A-Za-z0-9_]+)/g;
  my $sprite = '<svg class="sprite" width="0" height="0" style="position:absolute;overflow:hidden" aria-hidden="true" focusable="false">' . join('', map { qq{<symbol id="ic-$_" viewBox="0 0 24 24">$ICON{$_}</symbol>} } @used) . '</svg>';
  $html =~ s{(<body[^>]*>)}{$1
$sprite} or die "no <body> in $key
";
  my $file = $a{file} // "$OUT" . path_for($l, $key) . 'index.html';
  spit($file, $html);
  push @PAGES, { key => $key, lang => $l, lastmod => ($a{lastmod} // $DATA_DATE), title => $title, desc => $a{desc} } unless $unlisted;
}

# A brand's codes: the main one first, then any "moreCodes" (each rendered as its own ticket).
sub offers_of {
  my $b = shift;
  # an extra code has its own lastVerified when it was checked on another day ("" = not checked yet); otherwise the brand's
  return ($b, map { +{ %$b, code => ($_->{noCode} ? '' : $_->{code}), noCode => ($_->{noCode} // 0), badge => $_->{badge}, offer => $_->{offer}, terms => $_->{terms}, exclusive => ($_->{exclusive} // 0), firstOrder => ($_->{firstOrder} // 0), extra => 1,
    lastVerified => (exists $_->{lastVerified} ? $_->{lastVerified} : $b->{lastVerified}) } } grep { !$_->{until} || $_->{until} ge $TODAY } @{ $b->{moreCodes} // [] });   # "until": gone after that day
}
sub offers_text { my ($b, $l) = @_; join ' · ', map { $_->{offer}{$l} } offers_of($b) }
sub search_index {   # $biz: + the Foodidu Business pages (home page only: the codes page is at its size limit)
  my ($l, $biz) = @_;
  [ (map { my $b = $_; { n => $b->{name}{$l}, s => join(' ', $b->{name}{en}, $b->{name}{ar}, map { $_->{code} } offers_of($b)), u => brand_url($b, $l), l => logo_src($b), o => offers_text($b, $l) } } @BRANDS),
    (map { my $r = $_; { n => $r->{name}{$l}, s => join(' ', $r->{name}{en}, $r->{name}{ar}, $r->{key}), u => rest_url($r, $l), l => logo_src($r), o => noffers($l, scalar @{ $r->{offers} }) . ' · ' . T($l, 'ro_from', min => fmt_n(rest_min($r))) } } @RESTS),
    { n => $NF->{text}{$l}{nav}, s => join(' ', 'noon Food نون فود', map { $_->{code} } @NF_CODES), u => path_for($l, '/noon-food-offers/'), l => '/img/brands/noon-192.webp', o => (@NF_CODES ? $NF_CODES[0]{offer}{$l} : '') },
    (@KSA ? { n => $KSA->{text}{$l}{nav}, s => join(' ', 'Saudi Arabia KSA السعودية', map { ($_->{name}{en}, $_->{name}{ar}, $_->{code}) } @KSA_APPS), u => path_for($l, '/ksa/'), l => '/img/brands/noon-192.webp', o => join(' · ', map { $_->{name}{$l} } @KSA, @KSA_APPS) } : ()),
    ($BIZ && $biz ? biz_search($l) : ()) ];
}
# Foodidu Business in the site search: the landing page, each service page and the free QR tool (their "search" words in business.json)
sub biz_search {
  my ($l) = @_;
  my $ic = sub { "/img/biz/ic-$_[0].svg" };
  ({ n => 'Foodidu Business', s => 'business بيزنس للمطاعم restaurant', u => path_for($l, '/business/'), l => $ic->('store'), o => T($l, 'biz_search_o') },
   (map { { n => $_->{name}{$l}, s => join(' ', $_->{name}{en}, $_->{name}{ar}, $_->{search} // ''), u => path_for($l, "/business/$_->{key}/"), l => $ic->($_->{icon}), o => '' } } grep { $_->{page} // 1 } @{ $BIZ->{services} }),
   (map { { n => "Foodidu Business " . $_->{name}{$l}, s => join(' ', $_->{name}{en}, $_->{name}{ar}, $_->{search} // ''), u => path_for($l, "/business/$_->{key}/"), l => $ic->('store'), o => '' } } @{ $BIZ->{audiences} // [] }),
   (map { { n => $_->{name}{$l}, s => join(' ', $_->{name}{en}, $_->{name}{ar}, $_->{search} // ''), u => path_for($l, "/business/$_->{key}/"), l => $ic->('target'), o => '' } } @{ $BIZ->{guides} // [] }),
   ($BIZ->{tool} ? { n => $BIZ->{tool}{name}{$l}, s => join(' ', $BIZ->{tool}{name}{en}, $BIZ->{tool}{name}{ar}, $BIZ->{tool}{search} // ''), u => path_for($l, '/business/qr-menu-generator/'), l => $ic->('qr'), o => '' } : ()));

}
my %BYKEY = map { ($_->{key} => $_) } @BRANDS;
# Regional twins (brands.json "regionalTwin": the key of the store's main page): two pages for one store in different
# countries, like noon Egypt and noon GCC. Their hreflang tags name each page's countries (en-EG, ar-SA ...), so Google
# shows each country its own page instead of the two competing; plain en/ar and x-default point at the main page.
my %REGION_CC = (eg => ['EG'], gcc => [qw(SA AE KW QA BH OM)]);
my %TWINS;   # page key "/Slug/" => [main brand, regional brand]
for my $b (grep { $_->{regionalTwin} } @BRANDS, values %ENDED) {
  my $main = $BYKEY{ $b->{regionalTwin} } // $ENDED{ $b->{regionalTwin} } or die "regionalTwin: there is no brand \"$b->{regionalTwin}\"\n";
  $TWINS{"/$_->{slug}/"} = [$main, $b] for $main, $b;
}
my %KSA_TWIN = map { my $m = $BYKEY{ $_->{key} } // $ENDED{ $_->{key} }; ("/$m->{slug}/" => [$m, $_], "/$_->{slug}/" => [$m, $_]) } @KSA_PAGES;
sub alternates {   # [hreflang, absolute url] for a page key, used by the page head and the sitemap
  my $key = shift;
  if (my $k = $KSA_TWIN{$key}) {   # the main page for everyone, the Saudi one for Saudi Arabia
    my ($main, $sa) = @$k;
    return ((map { [$_, absu(brand_url($main, $_))] } @LANGS), (map { ["$_-SA", absu(brand_url($sa, $_))] } @LANGS), ['x-default', absu(brand_url($main, 'en'))]);
  }
  my $t = $TWINS{$key};
  return ((map { [$_, absu(path_for($_, $key))] } @LANGS), (map { ["$_-SA", absu(path_for($_, $key))] } @LANGS), ['x-default', absu(path_for('en', $key))]) if $key eq '/ksa/' || $KSA_SPKEY{$key};
  return ((map { [$_, absu(path_for($_, $key))] } @LANGS), ['x-default', absu(path_for($key eq '/meet/' ? 'ar' : 'en', $key))]) unless $t;
  my ($main, $reg) = @$t;
  my @out;
  for my $b ($main, $reg) {
    for my $l (@LANGS) { push @out, ["$l-$_", absu(brand_url($b, $l))] for map { @{ $REGION_CC{$_} // [] } } regions($b->{region}) }
  }
  push @out, [$_, absu(brand_url($main, $_))] for @LANGS;
  push @out, ['x-default', absu(brand_url($main, 'en'))];
  @out;
}
sub count_cat { my $c = shift; my @o = map { offers_of($_) } grep { $_->{category} eq $c } @BRANDS; scalar @o }
my @ALL_OFFERS = map { offers_of($_) } @BRANDS;
@FO = grep { $_->{firstOrder} } @ALL_OFFERS;   # codes for a new account's first order: /first-order-promo-codes/

# ------------------------------------------------------------------ blog (data/blog.json)
# Articles are written in a small Markdown (the dashboard shows the same help):
#   a blank line between blocks · ## section · ### subsection · - list · 1. list · > tip
#   **bold** · [text](brand:key) a code page · [text](page:/path/) a page of this site · [text](https://...) another site
#   {{code:key}} the brand's code and {{offer:key}} its offer, read from brands.json so an article never shows a stale code
#   [[codes: key, key]] on its own line: those brands' code tickets
#   [[ksa: key, key]] the same for a Saudi article, with the wording, discount and Saudi store address of data/ksa.json; use it for
#   the brands whose own page has the Egyptian menu (iHerb, Dr. Nutrition), so a Saudi reader stays on the Saudi pages
#   [[amazon]] on its own line: the first 4 Amazon picks (data/amazon-picks.json), [[amazon: ASIN, ASIN]] those picks; with the affiliate note
# A published article must pass a quality gate (%BLOG_MIN) or the build stops: no thin or unlinked article goes live.
my %BLOG_MIN = (words => 400, sections => 2, links => 2);   # the dashboard checks the same numbers
sub post_url { my ($p, $l) = @_; path_for($l, "/blog/$p->{slug}/") }
sub md_brand { $BYKEY{ $_[0] } // $ENDED{ $_[0] } // die "blog: there is no brand \"$_[0]\" in brands.json\n" }
sub md_ref {
  my ($what, $k, $l) = @_;
  my $b = md_brand($k);
  return esc($b->{offer}{$l}) if $what eq 'offer' || $b->{ended};   # its "offer" says that there is no code now
  $b->{noCode} ? T($l, 'nocode') : '<strong dir="ltr">' . esc($b->{code}) . '</strong>';
}
sub md_link {
  my ($text, $href, $l, $st) = @_;   # both already escaped
  if ($href =~ /^brand:([a-z0-9-]+)$/) { $st->{links}++; return '<a href="' . brand_url($st->{sa} && $KSA_VER{$1} || md_brand($1), $l) . qq{">$text</a>} }
  if ($href =~ m{^page:(/[A-Za-z0-9/-]*)$}) { $st->{links}++; return '<a href="' . path_for($l, $1) . qq{">$text</a>} }
  if ($href =~ m{^https://(?:www\.)?(amazon\.[a-z.]+|amzn\.to)/}) {   # affiliate link: "sponsored" for Google, tracked like a brand's own link
    my $host = $1; my ($b) = grep { ($_->{url} // '') =~ m{^https://(?:www\.)?\Q$host\E/} } @BRANDS;
    return qq{<a href="$href" rel="nofollow sponsored noopener" target="_blank" data-track="brand_link_click"} . ($b ? qq{ data-brand="$b->{key}"} : '') . ">$text</a>";
  }
  return qq{<a href="$href" rel="noopener" target="_blank">$text</a>} if $href =~ m{^https://};
  die "blog: the link \"$href\" must start with brand:, page:/ or https://\n";
}
sub md_inline {
  my ($s, $l, $st) = @_;
  $s = esc($s);
  $s =~ s/\{\{(code|offer):([a-z0-9-]+)\}\}/md_ref($1, $2, $l)/ge;
  $s =~ s/\*\*(.+?)\*\*/<strong>$1<\/strong>/g;
  $s =~ s/\[([^\]]+)\]\(([^)\s]+)\)/md_link($1, $2, $l, $st)/ge;
  $s;
}
sub md_html {   # -> (html, [[id, heading html], ...] for the table of contents)
  my ($src, $l, $st) = @_;
  $src = ($src // '') =~ s/^((?:#{2,3}\s|\[\[codes:|\[\[ksa:|\[\[amazon[:\]]).*)$/\n$1\n/mgr;   # headings, ticket rows and picks are blocks of their own
  my (@out, @toc);
  for my $blk (split /\n[ \t]*\n/, $src) {
    $blk =~ s/^\s+|\s+$//g;
    next unless length $blk;
    my @lines = split /\n/, $blk;
    if ($blk =~ /^\[\[codes:\s*([a-z0-9,\s-]+)\]\]$/) {
      my @bs = grep { !$_->{ended} } map { md_brand($_) } grep { length } split /[\s,]+/, $1;
      $st->{links} += @bs;
      push @out, '<ul class="ticket-list post-codes">' . join('', map { map { ticket_li($_, $l) } offers_of($_) } @bs) . '</ul>' if @bs;
    } elsif ($blk =~ /^\[\[ksa:\s*([a-z0-9,\s-]+)\]\]$/) {   # the store's name opens its Saudi page here, or its Saudi site when it has none; a code that left /ksa/ leaves the article too
      my @k = map { my $k = $_; $KSA_SP{$k} ? (grep { $_->{key} eq $k } @KSA_SHOWN) : md_brand($k) && grep { $_->{key} eq $k } @KSA } grep { length } split /[\s,]+/, $1;
      $st->{links} += @k;
      push @out, '<ul class="ksa-codes post-ksa">' . join('', map {
        $KSA_SP{ $_->{key} } ? shown_card($_, $l) : do {
        my $b = ref $_->{url} ? { %$_, url => $_->{url}{$l} } : $_;
        ksa_card($b, $l, 'h3', sa_brand($b) ? '<a href="' . brand_url($b, $l) . '">' . esc($b->{name}{$l}) . '</a>'
          : '<a href="' . esc($b->{url}) . qq{" rel="nofollow sponsored noopener" target="_blank" data-track="brand_link_click" data-brand="$b->{key}">} . esc($b->{name}{$l}) . ' ' . icon('external') . '</a>') }
      } @k) . '</ul>' if @k;
    } elsif ($blk =~ /^\[\[amazon(?::\s*([A-Za-z0-9,\s]+))?\]\]$/) {   # only products the owner picked: an ASIN that is not in amazon-picks.json stops the build
      my @all = @{ $PICKS->{items} // [] };
      my @it = defined $1
        ? map { my $asin = uc; (grep { $_->{asin} eq $asin } @all)[0] // die "blog: there is no Amazon pick \"$asin\" in data/amazon-picks.json\n" } grep { length } split /[\s,]+/, $1
        : @all[0 .. ($#all < 3 ? $#all : 3)];
      push @out, '<div class="post-picks"><p class="note pk-note">' . T($l, 'pk_note') . '</p>' . pick_list($l, '', @it) . '</div>' if @it;
    } elsif ($blk =~ /^(#{2,3})\s+(.+)$/) {
      my ($lvl, $h) = (length $1, md_inline($2, $l, $st));
      if ($lvl == 2) { my $id = 's' . (@toc + 1); push @toc, [$id, $h]; push @out, qq{<h2 id="$id">$h</h2>} }
      else { push @out, "<h3>$h</h3>" }
    } elsif (!grep { !/^-\s+/ } @lines) {
      push @out, '<ul>' . join('', map { '<li>' . md_inline(s/^-\s+//r, $l, $st) . '</li>' } @lines) . '</ul>';
    } elsif (!grep { !/^\d+\.\s+/ } @lines) {
      push @out, '<ol>' . join('', map { '<li>' . md_inline(s/^\d+\.\s+//r, $l, $st) . '</li>' } @lines) . '</ol>';
    } elsif ($blk =~ /^>/) {
      push @out, '<p class="post-tip">' . icon('info') . '<span>' . md_inline(join(' ', map { s/^>\s?//r } @lines), $l, $st) . '</span></p>';
    } else {
      push @out, '<p>' . md_inline(join(' ', @lines), $l, $st) . '</p>';
    }
  }
  (join("\n", @out), \@toc);
}
sub md_words { my $s = shift // ''; $s =~ s/\[\[(?:codes|ksa|amazon)[^\]]*\]\]//g; $s =~ s/\{\{[^}]*\}\}/x/g; $s =~ s/\]\([^)]*\)/]/g; my $n = () = $s =~ /[\p{L}\p{N}]+/g; $n }
my $NCODES = scalar @ALL_OFFERS;
my @VERIFIED = sort grep { $_ } map { $_->{lastVerified} } @BRANDS;
# Brands without lastVerified were never checked by us: they never count as checked anywhere on the site.
my @CHECKED_BRANDS = grep { $_->{lastVerified} } @BRANDS;
my $ALL_FRESH = !grep { !fresh($_->{lastVerified}) } @CHECKED_BRANDS;
my $NCHECKED = scalar grep { $_->{lastVerified} } map { offers_of($_) } @CHECKED_BRANDS;

# ---------- day deals (offers that repeat on a fixed weekday)
sub dd_brand { my $d = shift; $d->{brand} ? $BYKEY{ $d->{brand} } : undef }
sub dd_rest  { my $d = shift; return undef unless $d->{brand}; (grep { $_->{key} eq $d->{brand} } @RESTS)[0] }
sub dd_name  { my ($d, $l) = @_; my $x = dd_brand($d) // dd_rest($d) // $d; $x->{name}{$l} }
sub dd_range {   # 3+ consecutive weekdays, e.g. Sunday to Wednesday
  my @ix = map { $DAYI{$_} } @{ $_[0]{days} };
  return 0 if @ix < 3;
  for (1 .. $#ix) { return 0 unless $ix[$_] == $ix[$_ - 1] + 1 }
  1;
}
sub dd_days {    # plain: "Tuesday" / "Sunday to Wednesday" (card meta line)
  my ($d, $l) = @_; my @dd = @{ $d->{days} };
  return $l eq 'ar' ? "من $DAYN{ar}{$dd[0]} إلى $DAYN{ar}{$dd[-1]}" : "$DAYN{en}{$dd[0]} to $DAYN{en}{$dd[-1]}" if dd_range($d);
  join($l eq 'ar' ? ' و' : ' & ', map { $DAYN{$l}{$_} } @dd);
}
sub dd_when {    # in a sentence: "Tuesday" / "Sunday-to-Wednesday"; Arabic adds "يوم" for one day
  my ($d, $l) = @_; my @dd = @{ $d->{days} };
  if (dd_range($d)) { return $l eq 'ar' ? "من $DAYN{ar}{$dd[0]} إلى $DAYN{ar}{$dd[-1]}" : "$DAYN{en}{$dd[0]}-to-$DAYN{en}{$dd[-1]}" }
  return $l eq 'ar' ? "يوم $DAYN{ar}{$dd[0]}" : $DAYN{en}{$dd[0]} if @dd == 1;
  $l eq 'ar' ? 'أيام ' . join(' و', map { $DAYN{ar}{$_} } @dd) : join(' & ', map { $DAYN{en}{$_} } @dd);
}
sub dd_mark {    # the logo: a brand with codes, a restaurant with a menu page, a file named in the deal, or a restaurant of the offers page
  my ($d, $l) = @_;
  if (my $x = dd_brand($d) // dd_rest($d)) { return logo_img($x, $l, 52) }
  $d->{logo} ? qq{<img } . logo_attrs($d->{logo}, 52) . qq{ alt="" width="52" height="52" loading="lazy" decoding="async">} : of_mark($d->{name}, $l);
}
sub dday_card {   # the offer card's look (.ofc) with the day on a calendar page. The price comes out of the title ("... for 234 EGP")
  my ($d, $l, $used) = @_;
  my $b = dd_brand($d);
  my $r = $b ? undef : dd_rest($d);
  my $name = dd_name($d, $l);
  my $href = $b ? brand_url($b, $l) : $r ? rest_url($r, $l) : ($d->{url} // '');
  my $robj = $b // $r // $d;
  my $nameh = $href ? qq{<a href="$href">} . esc($name) . '</a>' : esc($name);
  my @days = @{ $d->{days} };
  my $cal = @days == 1 ? $DAYC{$l}{ $days[0] }
    : dd_range($d) ? "$DSHORT{$l}{$days[0]}–$DSHORT{$l}{$days[-1]}"
    : join('<br>', map { $DSHORT{$l}{$_} } @days);
  my $title = $d->{title}{$l};
  my $price = $title =~ s/ بـ ?(\d+) جنيه$// || $title =~ s/ for (\d+) EGP$// ? $1 : 0;
  my ($was) = $d->{details}{en} =~ /instead of (\d+) EGP/;
  my $deal = $price ? '<b>' . fmt_n($price) . '</b> ' . T($l, 'egp') . ($was ? ' <s>' . fmt_n($was) . '</s>' : '')
    : $d->{title}{en} =~ /\bget (?:one|another one) free\b/i ? '<b><bdi>1 + 1</bdi></b> ' . T($l, 'dd_free')
    : $d->{title}{en} =~ /^(\d) .* for the price of (\d)/ ? T($l, 'dd_for', a => "<b>$1</b>", b => "<b>$2</b>") : '';
  my $tel = $d->{source} =~ /^tel:/;
  my $ph = of_photo({ offer => { en => "$d->{title}{en} | $d->{details}{en}" }, cat => 'grills' }, $used // {});
  qq{<article class="ofc dday" data-days="@days"><div class="ofc-top ph"><img src="/img/of/$ph.webp" alt="" width="576" height="300" loading="lazy" decoding="async"><span class="today-tag" hidden>} . T($l, 'dd_today') . '</span>'
  . '<span class="dday-cal' . (@days > 1 ? ' multi' : '') . '" aria-hidden="true"><span>' . T($l, 'dd_every') . "</span><b>$cal</b></span></div>" . duo(dd_mark($d, $l), $l, 'of_pick')
  . qq{<h3 class="dday-name">$nameh</h3><p class="dday-title">} . esc($title) . '</p><p class="dday-text">' . esc($d->{details}{$l}) . '</p>'
  . '<p class="ofr-meta"><span>' . icon('calendar') . esc(dd_days($d, $l)) . '</span>' . ($robj->{region} ? '<span>' . icon('pin') . region_label($robj, $l) . '</span>' : '')
  . '<span class="dday-src">' . icon('info') . '<span>' . esc($d->{sourceLabel}{$l}) . '</span></span></p>'
  . '<div class="ofc-buy">' . ($deal ? qq{<p class="ofr-price">$deal</p>} : '')
  . '<a class="btn btn-ink" href="' . esc($d->{source}) . '"' . ($tel ? '' : ' rel="nofollow noopener" target="_blank"') . ' data-track="day_deal_source_click" data-deal="' . esc($d->{id}) . '">' . T($l, $tel ? 'dd_call' : 'dd_open') . '</a></div></article>';
}
sub by_weekday { sort { $DAYI{ $a->{days}[0] } <=> $DAYI{ $b->{days}[0] } } @_ }   # Saturday first; JS moves today's deal to the top
sub dday_list { my ($l, @ds) = @_; my $used = ref $ds[0] eq 'HASH' && !$ds[0]{id} ? shift @ds : {}; '<ul class="dday-list">' . join('', map { '<li>' . dday_card($_, $l, $used) . '</li>' } by_weekday(@ds)) . '</ul>' }
sub dd_home {    # home page: a yellow band with the week on top, so the weekly deals do not read as more of the offers above. site.js marks today
  my $l = shift;
  return '' unless @DDEALS;
  my $url = path_for($l, '/day-deals/');
  my $all = qq{<a class="btn btn-ink" href="$url">} . T($l, 'dd_all') . ' (' . @DDEALS . ') ' . icon('arrow', 'flip') . '</a>';
  my $week = join '', map {
    my $day = $_;
    my @d = grep { grep { $_ eq $day } @{ $_->{days} } } @DDEALS;
    @d = ((grep { dd_mark($_, $l) =~ /^<img/ } @d), (grep { dd_mark($_, $l) !~ /^<img/ } @d));   # a letter in place of a logo stands last, where nothing covers it
    @d ? qq{<a href="$url#$day" data-day="$day" aria-label="} . esc("$DAYN{$l}{$day}: " . join($l eq 'ar' ? '، ' : ', ', map { dd_name($_, $l) } @d)) . qq{"><b><span>$DSHORT{$l}{$day}</span><span hidden>} . T($l, 'dd_today') . '</span></b><span class="dd-w-logos">' . join('', map { '<span>' . dd_mark($_, $l) . '</span>' } @d) . '</span></a>' : ();
  } sort { $DAYI{$a} <=> $DAYI{$b} } keys %DAYI;
  '<section class="home-dd" aria-labelledby="dd-title"><div class="wrap"><div class="section-head"><div><p class="eyebrow">' . T($l, 'dd_eyebrow') . '</p><h2 class="h2" id="dd-title">' . T($l, 'dd_title') . "</h2></div>$all</div>"
  . '<nav class="dd-week" aria-label="' . T($l, 'dd_eyebrow') . qq{">$week</nav>} . dday_list($l, @DDEALS) . qq{<p class="more-mobile">$all</p></div></section>};
}
# ---------- offers collected from the internet (data/offers.json)
sub of_cat_url { my ($c, $l) = @_; path_for($l, "/offers/$OFCAT{$c}{slug}/") }
sub of_all_n { $OF ? @{ $OF->{coupons} } + @{ $OF->{direct} } + @{ $OF->{events} } + @{ $OF->{instagram} } + of_banks_n() : 0 }
sub of_max { my $m = 0; for (@_) { my $p = $_->{pct} // save_pct($_); $m = $p if $p > $m } $m }
sub of_until { my ($l, $d) = @_; '<span>' . icon('calendar') . ($d ? T($l, 'of_until', date => fmt_date($l, $d, 1)) : T($l, 'of_nodate')) . '</span>' }
sub of_logo { (my $n = shift) =~ s/’/'/g; $VLOGO{$n} }
sub of_mark {   # the restaurant's logo, or its first letter
  my ($name, $l) = @_;
  my $v = of_logo($name->{en});
  return qq{<img src="/img/$v->{img}" alt="" width="52" height="52" loading="lazy" decoding="async">} if $v;
  (my $n = $name->{$l}) =~ s/^ال(?=\p{Arabic}{2})//;
  '<b>' . esc(uc substr($n, 0, 1)) . '</b>';
}
sub of_duo { my ($o, $l, $cap) = @_; duo(of_mark($o->{name}, $l), $l, $cap) }
sub of_photo {   # a food photo that fits the offer: the first dish it names decides, then the kind of food. $used counts the photos of the same list
  my ($o, $used, $long) = @_;   # $long: a long list repeats a photo of the right dish; a short one takes another photo of the same kind of food
  my @kind = @{ $OFPH{ $o->{cat} } };
  my @fit;
  for my $dish (split /\s*[+|]\s*/, $o->{offer}{en} =~ s/\(no wings\)//gir) {
    my @hit = grep { $dish =~ $_->[0] } @OFPH;
    my ($same) = grep { my @f = @$_[1 .. $#$_]; grep { my $k = $_; grep { $_ eq $k } @f } @kind } @hit;   # "Sandwich/Pizza/Burger meal" of a pizza place: the pizza
    my $g = ($dish =~ m{/} ? $same : undef) // $hit[0] or next;
    @fit = @$g[1 .. $#$g];
    last;
  }
  @fit = qw(chicken-box chicken-dip chicken-crispy chicken-pile) if !@fit && $o->{cat} eq 'burgers' && $o->{offer}{en} =~ /\d pcs/i;
  @fit = qw(wrap-grilled wrap-hand) if !@fit && $o->{cat} eq 'grills' && $o->{offer}{en} =~ /sandwich/i;
  @fit = 'croissant-latte' if $o->{cat} eq 'breakfast' && $o->{name}{en} =~ /caf[eé]|coffee|bakery|lounge|\bth[eé]\b|\bpie\b/i && $o->{offer}{en} !~ /oriental|egyptian|eastern|falahi/i;
  if ($o->{cat} eq 'sushi') { @fit = $o->{offer}{en} =~ /sushi/i ? qw(sushi-boat sushi-row) : @fit ? @fit : $o->{offer}{en} =~ /chicken|beef/i ? 'chicken-rice' : () }
  my ($p) = grep { !$used->{$_} } $long && @fit ? @fit : (@fit, @kind);
  $p //= (sort { ($used->{$a} // 0) <=> ($used->{$b} // 0) } @fit ? @fit : @kind)[0];
  $used->{$p}++;
  $p;
}
sub of_rows {   # a list of coupons; photo => 1 for the short lists of picks (a long list of one kind would repeat the same photos)
  my ($l, $h, $list, %x) = @_;
  my %used;
  '<ul class="ofc-list"' . ($x{attr} // '') . '>' . join('', map { of_row($_, $l, $h, photo => ($x{photo} ? of_photo($_, \%used) : ''), cap => $x{photo} ? 'of_pick' : 'of_on', here => $x{here}, more => $x{more}) } @$list) . '</ul>'
  . ($x{photo} ? '<p class="ofc-note">' . T($l, 'of_ph_note') . '</p>' : '');
}
sub of_row {   # one Waffarha coupon: the food, the restaurant and Foodidu, what you get, the price and where to buy it
  my ($o, $l, $h, %x) = @_;
  my @a = $x{here} ? ($x{here}, (1) x $x{more}->($o)) : map { $OFAREA{$_}{$l} } @{ $o->{areas} };   # here: a page of the guide names its own area, then how many more
  my $where = '<span>' . (@a ? esc($a[0]) : T($l, 'of_branches')) . '</span>' . (@a > 1 ? '<bdi>+' . (@a - 1) . '</bdi>' : '');   # one line: the first area and how many more
  (my $url = $o->{url}) =~ s{/ar/}{/en/} if $l eq 'en'; $url //= $o->{url};
  qq{<li class="ofc" id="o$o->{id}" data-cat="} . $o->{cat} . '" data-region="' . join(' ', @{ $o->{areas} }) . qq{" data-until="$o->{until}"><div class="ofc-top} . ($x{photo} ? qq{ ph"><img src="/img/of/$x{photo}.webp" alt="" width="576" height="300" loading="lazy" decoding="async">} : '">')
  . '<span class="ofr-pct">' . T($l, 'of_save', p => save_pct($o)) . '</span></div>' . of_duo($o, $l, $x{cap} // 'of_on')
  . qq{<$h dir="auto">} . esc($o->{name}{$l}) . qq{</$h><p class="ofr-what" dir="auto">} . esc($o->{offer}{$l}) . '</p>'
  . '<p class="ofr-meta"><span>' . icon('pin') . "$where</span>" . of_until($l, $o->{until}) . join('', map { '<span>' . icon('info') . T($l, "of_$_") . '</span>' } @{ $o->{flags} // [] }) . ($o->{more} ? '<span class="ofr-more">' . T($l, 'of_more', n => $o->{more}) . '</span>' : '') . '</p>'
  . '<div class="ofc-buy"><p class="ofr-price"><b>' . fmt_n($o->{price}) . '</b> ' . T($l, 'egp') . ' <s>' . fmt_n($o->{was}) . '</s></p>'
  . '<a class="btn btn-ink" href="' . esc($url) . '" rel="nofollow noopener" target="_blank" data-track="offer_source_click" data-deal="waffarha-' . $o->{id} . '">' . T($l, 'of_buy') . '</a></div></li>';
}
sub of_card_row {   # an offer without a price: bank cards and the restaurant's own
  my ($o, $l, $h, $url, $label) = @_;
  '<li class="ofr"' . ($o->{until} ? qq{ data-until="$o->{until}"} : '') . '><span class="ofr-pct">' . T($l, 'of_save', p => $o->{pct}) . qq{</span><$h dir="auto">} . esc($o->{name}{$l}) . "</$h>"
  . ($o->{offer} ? '<p class="ofr-what">' . esc($o->{offer}{$l}) . '</p>' : '') . ($o->{note} ? '<p class="ofr-what">' . esc($o->{note}{$l}) . '</p>' : '')
  . '<p class="ofr-meta">' . of_until($l, $o->{until}) . ($o->{check} ? '<span>' . icon('info') . T($l, 'of_check') . '</span>' : '') . '</p>'
  . '<a class="ofr-src" href="' . esc($o->{url} // $url) . '" rel="nofollow noopener" target="_blank" data-track="offer_source_click">' . $label . ' ' . icon('external') . '</a></li>';
}
sub of_ig_id { $_[0]{url} =~ m{/(?:p|reel)/([\w-]+)} ? "g-$1" : 'of-i' }   # its place on the offers page, for the site search
sub of_ig_row {   # an offer from the restaurant's own Instagram post
  my ($o, $l, $h) = @_;
  '<li class="ofc" id="' . of_ig_id($o) . '" data-until="' . ($o->{until} // $o->{drop}) . '"><div class="ofc-top"><span class="ofr-pct">' . esc($o->{tag}{$l}) . '</span></div>' . of_duo($o, $l, 'of_pick')
  . qq{<$h dir="auto">} . esc($o->{name}{$l}) . qq{</$h><p class="ofr-what" dir="auto">} . esc($o->{offer}{$l}) . '</p>'
  . '<p class="ofr-meta">' . ($o->{where} ? '<span>' . icon('pin') . '<span>' . esc($o->{where}{$l}) . '</span></span>' : '') . of_until($l, $o->{until}) . '<span>' . icon('info') . T($l, 'of_posted', date => fmt_date($l, $o->{posted}, 1)) . '</span></p>'
  . '<div class="ofc-buy">' . ($o->{code} ? '<p class="ofr-code">' . T($l, 'of_code') . ' <bdi dir="ltr">' . esc($o->{code}) . '</bdi></p>' : '')
  . '<a class="btn btn-ink" href="' . esc($o->{url}) . '" rel="nofollow noopener" target="_blank" data-track="offer_source_click">' . T($l, 'of_ig_post') . '</a></div></li>';
}
sub of_cats {   # links to the kinds of food, with how many offers each has
  my ($l, $not) = @_;
  join '', map { my $c = $_; my @o = grep { $_->{cat} eq $c } @{ $OF->{coupons} };
    @o && $c ne ($not // '') ? '<a class="cat" href="' . of_cat_url($c, $l) . '"><span class="ic">' . icon($OFCAT{$c}{icon}) . '</span><span><b>' . esc($OFCAT{$c}{$l}) . '</b><small>' . noffers($l, scalar @o) . '</small></span>' . icon('arrow', 'go flip') . '</a>' : '' } @OFCATS;
}
sub of_top {   # the biggest savings, one per place; an offer that needs one bank wallet comes after the ones everybody can use
  my %s; my $wallet = sub { scalar grep { $_ eq 'etisalat' } @{ $_[0]{flags} // [] } };
  my @o = grep { !$s{ $_->{name}{en} }++ } sort { $wallet->($a) <=> $wallet->($b) || save_pct($b) <=> save_pct($a) } @{ $OF->{coupons} }; my $n = shift; @o > $n ? @o[0 .. $n - 1] : @o;
}
sub of_mix {   # home page: places whose logo we have come first, as the card shows it next to Foodidu's. The best saving of each kind of food, then the next best, one per place; an offer that needs one bank wallet waits for /offers/
  my $n = shift;
  my (%kind, %place, @pick);
  my @o = grep { !grep { $_ eq 'etisalat' } @{ $_->{flags} // [] } } sort { save_pct($b) <=> save_pct($a) } @{ $OF->{coupons} };
  for my $from ([grep { of_logo($_->{name}{en}) } @o], \@o) {
    push @pick, grep { !$kind{ $_->{cat} } && !$place{ $_->{name}{en} } && ($kind{ $_->{cat} } = $place{ $_->{name}{en} } = 1) } @$from;
    push @pick, grep { !$place{ $_->{name}{en} }++ } @$from;
  }
  splice @pick, $n if @pick > $n;
  return sort { save_pct($b) <=> save_pct($a) } @pick;
}
sub home_offers {
  my $l = shift;
  return '' unless $OF && @{ $OF->{coupons} };
  my $all = '<a class="btn btn-ink" href="' . path_for($l, '/offers/') . '">' . T($l, 'of_all') . ' (' . of_all_n() . ') ' . icon('arrow', 'flip') . '</a>';
  '<section class="wrap section-tight home-of" aria-labelledby="hof-title"><div class="section-head"><div><p class="eyebrow">' . T($l, 'of_eyebrow') . '</p><h2 class="h2" id="hof-title">' . T($l, 'of_h1') . '</h2><p class="section-sub">'
    . T($l, 'of_lede', n => noffers($l, of_all_n()), max => of_max(@{ $OF->{coupons} })) . "</p></div>$all</div>"
    . '<nav class="home-kinds" aria-label="' . T($l, 'of_kinds') . '">' . of_chips($l) . '</nav>' . of_rows($l, 'h3', [of_mix(8)], photo => 1) . qq{<p class="more-mobile">$all</p></section>};
}
sub direct_card {   # an offer on the restaurant's own site, as wide and as high as the menu deals next to it
  my ($o, $l) = @_;
  (my $save = '<span>' . T($l, 'of_save', p => $o->{pct}) . '</span>') =~ s{<bdi>(.*?)</bdi>}{</span><b dir="auto">$1</b><span>};
  $save =~ s{<span>\s*</span>}{}g;   # the word goes before the number in Arabic, after it in English
  '<li' . ($o->{until} ? qq{ data-until="$o->{until}"} : '') . '><a class="bcard" href="' . esc($o->{url}) . '" rel="nofollow noopener" target="_blank" data-track="offer_source_click"><span class="bcard-top"><span class="logo-tile">' . of_mark($o->{name}, $l) . '</span></span>'
    . '<span class="bcard-name">' . esc($o->{name}{$l}) . '</span><span class="bcard-meta">' . esc($o->{offer}{$l}) . '</span><span class="bcard-offer">' . ($o->{until} ? T($l, 'of_until', date => fmt_date($l, $o->{until}, 1)) : T($l, 'of_nodate')) . '</span>'
    . '<span class="bcard-foot"><span class="bcard-deal">' . $save . '</span>' . icon('external', 'go') . '</span></a></li>';
}
sub of_banks_n { my $n = 0; $n += @{ $_->{items} } for @{ $OF->{banks} }; $n }
sub of_add {   # fills the last row of a list of $n cards (four in a row; two on a phone) with a card that leads on: $kind is a category
  my ($l, $n, $kind) = @_;
  return '' unless $n % 4;
  $kind = 'restaurants' unless $kind && ($kind eq 'shopping' || $kind eq 'groceries' && @FO);
  my ($title, $text, $btn, $url) = $kind eq 'shopping' ? (T($l, 'cf_h1'), T($l, 'cf_hint'), T($l, 'of_add_finder'), path_for($l, '/code-finder/'))
    : $kind eq 'groceries' ? (T($l, 'fo_h1'), T($l, 'of_add_first', n => ncodes($l, scalar @FO)), T($l, 'fo_all'), path_for($l, '/first-order-promo-codes/'))
    : (T($l, 'of_add'), T($l, 'of_add_p'), T($l, 'of_add_btn'), path_for($l, '/business/'));
  '<li class="ofc-add' . ($n % 2 ? '' : ' wide') . '" style="--span:' . (4 - $n % 4) . '"><img class="didu" src="/img/mascot/didu-point.svg" alt="" width="96" height="96" loading="lazy"><div><h3>' . $title . '</h3><p>' . $text . qq{</p><a class="btn btn-ink" href="$url">$btn</a></div></li>};
}
sub of_chips {   # the kinds of food, the bank cards and the dated dinners as one row of links (home page)
  my $l = shift;
  my $chip = sub { my ($url, $ic, $t, $n) = @_; $n ? qq{<a class="chip" href="$url">} . icon($ic) . qq{$t <span class="n">$n</span></a>} : '' };
  my %n; $n{ $_->{cat} }++ for @{ $OF->{coupons} };
  join '', $chip->(path_for($l, '/offers/') . '#of-i', 'gift', T($l, 'of_ig_chip'), scalar @{ $OF->{instagram} }),
    (map { $chip->(of_cat_url($_, $l), $OFCAT{$_}{icon}, esc($OFCAT{$_}{$l}), $n{$_}) } @OFCATS),
    $chip->(path_for($l, '/offers/bank-cards/'), 'shield', T($l, 'of_bank_h1'), of_banks_n()),
    $chip->(path_for($l, '/offers/') . '#of-n', 'calendar', T($l, 'of_ny'), scalar @{ $OF->{events} });
}
# ---------- restaurant menu offers (no code; price vs. menu price)
sub noffers  { my ($l, $n) = @_; return $n == 1 ? '1 offer' : "$n offers" if $l eq 'en'; return $n == 1 ? 'عرض واحد' : $n == 2 ? 'عرضان' : $n <= 10 ? "$n عروض" : "$n عرضاً" }
sub fmt_n    { my $n = shift; 1 while $n =~ s/^(\d+)(\d{3})/$1,$2/; $n }
sub save_pct { my $o = shift; $o->{was} ? int((1 - $o->{price} / $o->{was}) * 100 + 0.5) : 0 }
sub rest_url { my ($r, $l) = @_; path_for($l, "/$r->{slug}/") }
sub and_list { my ($l, @x) = @_; @x < 2 ? ($x[0] // '') : join($l eq 'ar' ? '، ' : ', ', @x[0 .. $#x - 1]) . ($l eq 'ar' ? '، و' : ', and ') . $x[-1] }
sub rest_logo { my ($r, $l, $size) = @_; qq{<img } . logo_attrs($r->{logo}, $size) . qq{ alt="} . Te($l, 'logo_alt', name => $r->{name}{$l}) . qq{" width="$size" height="$size" loading="lazy" decoding="async">} }
sub rest_min { my $r = shift; (sort { $a <=> $b } map { $_->{price} } @{ $r->{offers} })[0] }
sub rest_max_save { my $r = shift; (sort { $b <=> $a } map { save_pct($_) } @{ $r->{offers} })[0] }
sub oname { my ($o, $l) = @_; ref $o->{name} ? $o->{name}{$l} : $o->{name} }   # offer name: plain string or {en, ar}
sub moffer_card {
  my ($o, $l, $h) = @_;
  $h //= 'h3';
  my $egp = T($l, 'egp');
  qq{<article class="moffer"><span class="moffer-save">} . T($l, 'ro_save', p => save_pct($o)) . '</span>'
  . qq{<$h class="moffer-name"><bdi>} . esc(oname($o, $l)) . "</bdi></$h>"
  . '<p class="moffer-items">' . esc($o->{items}{$l}) . '</p>'
  . '<p class="moffer-price"><b>' . fmt_n($o->{price}) . "</b> <span>$egp</span> <span class=\"moffer-was\">" . T($l, 'ro_was', was => '<s>' . fmt_n($o->{was}) . " $egp</s>") . '</span></p></article>';
}
# A restaurant's menu offers as a card in the same grid as the brand cards (home, codes page, other restaurant pages).
sub rest_card {
  my ($r, $l) = @_;
  my $deal = '<span>' . T($l, 'ro_card_save') . '</span><b dir="auto">' . rest_max_save($r) . '%</b>';
  my $meta = join ' · ', esc($CATN{ $r->{category} }{$l}), region_label($r, $l), noffers($l, scalar @{ $r->{offers} });
  return '<li><a class="bcard" href="' . rest_url($r, $l) . '"><span class="bcard-top"><span class="logo-tile">' . rest_logo($r, $l, 56) . '</span></span>'
    . '<span class="bcard-name">' . Te($l, 'ro_h1', name => $r->{name}{$l}) . qq{</span><span class="bcard-meta">$meta</span>}
    . '<span class="bcard-offer">' . T($l, 'ro_from', min => fmt_n(rest_min($r))) . '</span>'
    . qq{<span class="bcard-foot"><span class="bcard-deal">$deal</span>} . icon('arrow', 'flip go') . '</span></a></li>';
}
# Amazon picks (data/amazon-picks.json): the full list on the Amazon page, the first four on the home page under the featured banners.
# A price from the Creators API: "EGP 1,299" / "1,299 جنيه", with piasters only when there are some
sub al_price {
  my ($l, $p) = @_;
  my ($i, $d) = split /\./, sprintf('%.2f', $p->{amount});
  my $n = fmt_n($i) . ($d eq '00' ? '' : ".$d");
  return "$n $p->{currency}" if ($p->{currency} // 'EGP') ne 'EGP';
  $l eq 'en' ? "EGP $n" : "$n جنيه";
}
# when the live data was fetched, in Cairo time: "3 December, 00:05"
sub al_when { my $l = shift; my @t = localtime $AL_T; sprintf('%d %s%s %02d:%02d', $t[3], ($l eq 'en' ? ($MONTHS_EN[$t[4]], ',') : ($MONTHS_AR[$t[4]], '،')), $t[2], $t[1]) }
sub pick_list {
  my ($l, $cls, @items) = @_;
  # badges are the owner's own words (star = "Foodidu recommends", tags = what it is for), never Amazon data like prices or ratings
  my $tags = sub { my $p = shift; my $t = join '', ($p->{star} ? '<span class="pill pill-leaf">' . icon('gift') . T($l, 'pk_star') . '</span>' : ()), map { '<span class="pill">' . esc($_) . '</span>' } @{ ($p->{tags} // {})->{$l} // [] }; $t ? qq{<p class="pick-tags">$t</p>} : '' };
  # Amazon's own image and price, while the live data is under a day old; every price says when it was fetched and links to the
  # disclaimer under the list, as the IP License asks. data-exp lets site.js drop them once the day is over.
  my $nid = 'amz-note-' . ++$AL_N;
  my $live = 0;
  my $card = sub {
    my $p = shift;
    my $a = $ALIVE->{items}{ $p->{asin} } // {};
    my $img = $a->{img} ? '<img src="' . esc($a->{img}{url}) . '" width="' . ($a->{img}{w} || 160) . '" height="' . ($a->{img}{h} || 160) . qq{" alt="" loading="lazy" data-exp="$AL_EXP">} : '';   # the name is right next to it
    my $price = $a->{price} ? qq{<p class="pick-price" data-exp="$AL_EXP"><b>} . al_price($l, $a->{price}) . '</b> <small>(' . T($l, 'pk_asof', when => al_when($l)) . qq{ · <a href="#$nid">} . T($l, 'pk_details') . '</a>)</small></p>' : '';
    $live ||= $img || $price;
    '<li class="pick' . ($p->{star} ? ' star' : '') . '"><span class="pick-ic pk-' . ($p->{icon} // 'bag') . ($img ? ' has-img' : '') . '" aria-hidden="true">' . icon($p->{icon} ? "pk_$p->{icon}" : 'bag') . $img . '</span><div>' . $tags->($p) . '<b>' . esc($p->{name}{$l}) . '</b><span>' . esc($p->{note}{$l}) . "</span>$price</div>"
      . '<a class="btn btn-sun" href="' . esc("$PICKS->{store}/dp/$p->{asin}?tag=$PICKS->{tag}") . qq{" rel="nofollow sponsored noopener" target="_blank" data-track="brand_link_click" data-brand="$PICKS->{brand}">} . T($l, 'pk_go') . ' ' . icon('external') . '</a></li>';
  };
  my $list = '<ul class="picks' . ($cls ? " $cls" : '') . '">' . join('', map { $card->($_) } @items) . '</ul>';
  $list . ($live ? qq{<p class="note pk-live" id="$nid" data-exp="$AL_EXP">} . T($l, 'pk_live') . '</p>' : '');
}
# The latest published articles about food on the home page, without those whose sale season is over (nothing when none is left).
sub blog_home {
  my $l = shift;
  my @p = grep { my @b = grep { $_ } map { $BYKEY{$_} } @{ $_->{brands} // [] }; (!$_->{seasonEnd} || $_->{seasonEnd} ge $TODAY) && (!@b || grep { $_->{category} ne 'shopping' } @b) } @PUB or return '';
  splice @p, 2 if @p > 2;
  my $all = '<a class="btn btn-ink" href="' . path_for($l, '/blog/') . '">' . T($l, 'blog_all') . ' ' . icon('arrow', 'flip') . '</a>';
  qq{<section class="wrap section-tight home-blog" aria-labelledby="hblog-title"><div class="section-head"><div><p class="eyebrow">} . T($l, 'blog_eyebrow') . qq{</p><h2 class="h2" id="hblog-title">} . T($l, 'blog_h1') . "</h2></div>$all</div><ul class=\"post-list\">"
    . join('', map { '<li class="post-card"><h3><a href="' . post_url($_, $l) . '">' . esc($_->{h1}{$l}) . '</a></h3><p>' . esc($_->{lede}{$l}) . '</p><p class="post-meta"><span>' . icon('calendar') . T($l, 'blog_pub', date => fmt_date($l, $_->{published})) . '</span></p></li>' } @p)
    . qq{</ul><p class="more-mobile">$all</p></section>};
}
sub picks_home {
  my $l = shift;
  my @items = @{ $PICKS->{items} };
  my $b = $BYKEY{ $PICKS->{brand} // '' };
  return '' unless @items && $b;
  $#items = 3 if @items > 4;
  qq{<section class="wrap section-tight" aria-labelledby="hpk-title"><div class="section-head"><div><p class="eyebrow">} . T($l, 'pk_eyebrow') . qq{</p><h2 class="h2" id="hpk-title">} . T($l, 'pk_h2') . '</h2><p class="section-sub">' . T($l, 'pk_note') . '</p></div>'
    . '<a class="btn btn-paper" href="' . brand_url($b, $l) . '#picks-title">' . T($l, 'pk_all') . ' ' . icon('arrow', 'flip') . '</a></div>' . pick_list($l, 'grid2', @items) . '</section>';
}
# Amazon deals (data/amazon-deals.json): the full section on the Amazon page ($home false), a short one on the home page.
# Every link opens Amazon itself (its deals page, or a category with its loose discount filter), tagged, nofollow sponsored.
sub amazon_deals {
  my ($l, $home) = @_;
  my @cats = @{ $ADEALS->{categories} // [] };
  my $b = $BYKEY{ $PICKS->{brand} // '' };
  return '' unless @cats && $b && $PICKS->{tag} && $PICKS->{store};
  my $q = "tag=$PICKS->{tag}&language=" . ($l eq 'ar' ? 'ar_AE' : 'en_AE');   # Amazon opens in the page's language
  my $go = sub {   # (url, deal for the partner report, class, inner html, aria-label)
    my ($url, $deal, $cls, $html, $aria) = @_;
    '<a class="' . $cls . '" href="' . esc($url) . '" rel="nofollow sponsored noopener" target="_blank" data-track="brand_link_click" data-brand="' . esc($b->{key}) . qq{" data-deal="$deal"}
      . ($aria ? ' aria-label="' . esc($aria) . '"' : '') . ">$html</a>";
  };
  my $cat_url = sub { my $c = shift; "$PICKS->{store}/s?rh=n%3A$c->{node}%2Cp_8%3A$AD_FILTER-&$q" };
  my $flash = '<div class="ad-flash"><span class="ad-bolt" aria-hidden="true">' . icon('bolt') . '</span><div class="ad-flash-txt"><p class="ad-kicker"><span class="ad-live" aria-hidden="true"></span>'
    . T($l, 'ad_kicker') . '</p><h3>' . T($l, 'ad_flash_h') . '</h3><p>' . T($l, 'ad_flash_p') . '</p></div>'
    . $go->($PICKS->{store} . ($ADEALS->{flash} // '/deals') . "?$q", 'flash', 'btn btn-sun', T($l, 'ad_flash_btn') . ' ' . icon('external')) . '</div>';
  my $note = '<p class="note pk-note">' . T($l, 'ad_note') . '</p>';
  if ($home) {   # one chip per category; the full cards are on the Amazon page
    my $chips = join '', map { my $c = $_; '<li>' . $go->($cat_url->($c), $c->{key}, 'ad-chip',
      '<span class="ad-ic" aria-hidden="true">' . icon($c->{icon}) . '</span><span><b>' . esc($c->{name}{$l}) . '</b><small>' . T($l, 'ad_see') . '</small></span>') . '</li>' } @cats;
    return qq{<section class="wrap section-tight amz-deals home-ad" aria-labelledby="had-title"><div class="section-head"><div><p class="eyebrow">} . T($l, 'ad_eyebrow') . qq{</p><h2 class="h2" id="had-title">} . T($l, 'ad_h2')
      . '</h2><p class="section-sub">' . T($l, 'ad_sub') . '</p></div><a class="btn btn-ink" href="' . brand_url($b, $l) . '#amz-deals">' . T($l, 'ad_all') . ' ' . icon('arrow', 'flip') . '</a></div>'
      . $flash . qq{<ul class="ad-chips">$chips</ul>$note</section>};
  }
  my $cards = join '', map { my $c = $_; my $name = $c->{name}{$l};
    '<li class="ad-cat"><span class="ad-ic" aria-hidden="true">' . icon($c->{icon}) . '</span><div class="ad-txt"><b>' . esc($name) . '</b><span>' . esc($c->{note}{$l}) . '</span></div>'
    . $go->($cat_url->($c), $c->{key}, 'ad-go', T($l, 'ad_see') . ' ' . icon('external'), T($l, 'ad_see_aria', name => $name))
    . '</li>' } @cats;
  '<section class="amz-deals" id="amz-deals" aria-labelledby="ad-title"><h2 id="ad-title">' . T($l, 'ad_h2') . '</h2><p>' . T($l, 'ad_sub') . "</p>$flash"
    . '<h3 class="ad-cats-h">' . T($l, 'ad_cats_h') . qq{</h3><ul class="ad-cats">$cards</ul>$note</section>};
}
# Featured-partner banners under the home hero (data/featured.json): one or more partners side by side ("partners",
# or the older single "partner"). Gone after "until"; site.js also hides them on that date when the site was not rebuilt.
# A brand that is already among the hero's code cards gets no second banner, unless the slot is sponsored.
sub hero_brands { my @b = grep { $_ } map { $BYKEY{$_} } @{ $HOME->{heroCodes} || [qw(noon rabbit waffarha)] }; splice @b, 3 if @b > 3; @b }   # data/home.json
sub feat_keys { my $p = $FEAT->{partners} // ($FEAT->{partner} ? [$FEAT->{partner}] : []); grep { !$ENDED{$_} } @$p }
sub featured_html {
  my $l = shift;
  my @keys = feat_keys();
  unless ($FEAT->{sponsored}) { my %hero = map { ($_->{key} => 1) } hero_brands(); @keys = grep { !$hero{$_} } @keys }
  return '' unless $FEAT->{active} && @keys && !($FEAT->{until} && $FEAT->{until} lt $TODAY);
  my $tag = T($l, $FEAT->{sponsored} ? 'ft_sponsored' : 'ft_label');
  my $until = $FEAT->{until} ? qq{ data-until="$FEAT->{until}"} : '';
  my $cards = join '', map { feat_card($_, $l, $tag, @keys == 1) } @keys;
  return qq{<aside class="wrap feat-slot} . (@keys > 1 ? ' multi' : '') . qq{" aria-label="$tag"$until>$cards</aside>};
}
sub season_decor {
  return '' unless $SEASON;
  return qq{<div class="xmas-decor" aria-hidden="true" data-until="$SEASON->{until}">} . '<i></i>' x 16 . '</div>';
}
sub season_didu {   # Didu in the Santa hat on the promo code pages
  return $SEASON ? qq{<img class="xmas-didu" src="/img/mascot/didu-santa-2.svg" alt="" width="104" height="104" data-until="$SEASON->{until}">} : '';
}
sub season_banner {
  my ($l, $url) = @_;
  return '' unless $SEASON;
  return qq{<aside class="wrap xmas-slot" data-until="$SEASON->{until}"><a class="xmas-banner" href="$url" data-track="season_click"><img src="/img/mascot/didu-santa-2.svg" alt="" width="104" height="104">}
    . '<span class="xmas-txt"><b>' . esc($SEASON->{title}{$l}) . '</b><span>' . esc($SEASON->{text}{$l}) . '</span></span>'
    . '<span class="btn btn-sun">' . esc($SEASON->{cta}{$l}) . ' ' . icon('arrow', 'flip') . '</span></a></aside>';
}
sub feat_card {   # one partner's banner; the custom title/text/cta/url apply only when the slot has a single partner
  my ($key, $l, $tag, $single) = @_;
  my ($r) = grep { $_->{key} eq $key } @RESTS;
  my $b = $BYKEY{$key};
  die "data/featured.json: unknown partner '$key'\n" unless $r || $b;
  my $name = ($r // $b)->{name}{$l};
  my ($title, $text, $cta, $url, $logo) = $r
    ? (Te($l, 'ft_rest_title', name => $name, p => rest_max_save($r)), T($l, 'ft_rest_text', n => noffers($l, scalar @{ $r->{offers} }), min => fmt_n(rest_min($r))),
       T($l, 'ft_rest_cta'), rest_url($r, $l), rest_logo($r, $l, 64))
    : (Te($l, 'ft_code_title', name => $name), esc(offers_text($b, $l)), T($l, 'ft_code_cta'), brand_url($b, $l), logo_img($b, $l, 64));
  my %own = !$single ? () : map { my $v = $FEAT->{$_}; ($_ => ref $v ? $v->{$l} : $v) } grep { $FEAT->{$_} } qw(title text cta url);
  ($title, $text, $cta) = map { defined $own{$_->[0]} ? esc($own{$_->[0]}) : $_->[1] } [title => $title], [text => $text], [cta => $cta];
  $url = $own{url} if $own{url};
  $text .= ' · ' . T($l, 'ft_until', date => fmt_date($l, $FEAT->{until})) if $FEAT->{until};
  my $rel = $url =~ m{^https?://} ? ($FEAT->{sponsored} ? ' rel="sponsored noopener"' : ' rel="noopener"') . ' target="_blank"' : '';
  my $trk = qq{ data-brand="$key" data-sponsored="} . ($FEAT->{sponsored} ? 'yes' : 'no') . '"';   # views and clicks for the partner's report
  return qq{<a class="feat" href="} . esc($url) . qq{"$rel data-track="featured_click" data-track-view="featured_view"$trk>}
    . '<span class="logo-tile">' . ($logo =~ s/ loading="lazy"//r) . qq{</span><span class="feat-body"><span class="feat-tag">$tag</span>}
    . qq{<span class="feat-title">$title</span><span class="feat-text">$text</span></span>}
    . qq{<span class="feat-cta">$cta } . icon('arrow', 'flip') . '</span></a>';
}
sub dd_qa { my ($l, @ds) = @_; map { [Te($l, 'dd_q', brand => dd_name($_, $l), day => dd_when($_, $l)), esc($_->{details}{$l}) . ' ' . T($l, 'dd_note')] } @ds }

# ------------------------------------------------------------------ the guide to the best places (data/places.json), for its own
# pages (/best/, at the end of this file), the home page and the site search
my $PL = -f "$ROOT/data/places.json" ? JSON::PP->new->utf8->decode(slurp("$ROOT/data/places.json", 1)) : undef;
undef $PL unless $PL && @{ $PL->{areas} };
my (@PCATS, %PCAT, %PAREA, @SCOPES);
my $pkey = sub { my ($s, $c) = @_; $c eq $s->{main} ? $s->{key} : "$s->{key}$c/" };   # the address of a list
my $nplaces = sub { my ($l, $n) = @_; return $n == 1 ? '1 place' : "$n places" if $l eq 'en'; $n == 1 ? 'مكان واحد' : $n == 2 ? 'مكانان' : $n <= 10 ? "$n أماكن" : "$n مكانًا" };
# a picture for each category: its emoji
my %EMO = (restaurants => '🍽️', cafes => '☕', desserts => '🍰', bakery => '🥐', 'ice-cream' => '🍦', juice => '🥤', breakfast => '🍳', burger => '🍔',
  pizza => '🍕', italian => '🍝', sushi => '🍣', asian => '🥡', indian => '🍛', seafood => '🦐', koshary => '🍲', egyptian => '🧆', grills => '🍖',
  'syrian-lebanese' => '🌯', chicken => '🍗', 'fast-food' => '🍟', healthy => '🥗');
if ($PL) {
  @PCATS = @{ $PL->{categories} };
  %PCAT = map { ($_->{slug} => $_) } @PCATS;
  %PAREA = map { ($_->{slug} => $_) } @{ $PL->{areas} };
  # ---- everything a list can be about: Egypt, a city, an area
  my $country = { kind => 'country', key => '/best/', en => 'Egypt', ar => 'مصر', full_en => 'Egypt', full_ar => 'مصر',
    lists => $PL->{country}{lists}, numbers => $PL->{country}{numbers}, places => $PL->{country}{places}, up => [] };
  @SCOPES = ($country);
  for my $h (@{ $PL->{hubs} }) {
    my @members = map { $PAREA{$_} } @{ $h->{areas} };
    if (!$h->{city}) {   # a town is one area: a single set of pages at /best/<town>/
      my $a = $members[0];
      push @SCOPES, { kind => 'area', key => "/best/$h->{slug}/", en => $a->{en}, ar => $a->{ar}, full_en => $a->{en}, full_ar => $a->{ar},
        lists => $a->{lists}, numbers => $a->{numbers}, places => $a->{places}, up => [$country], parent => $country, area => $a };
      next;
    }
    my $hs = { kind => 'hub', key => "/best/$h->{slug}/", en => $h->{en}, ar => $h->{ar}, full_en => $h->{en}, full_ar => $h->{ar},
      lists => $h->{lists}, numbers => $h->{numbers}, places => $h->{places}, up => [$country], parent => $country };
    push @SCOPES, $hs;
    for my $a (@members) {
      push @SCOPES, { kind => 'area', key => "/best/$h->{slug}/$a->{slug}/", en => $a->{en}, ar => $a->{ar},
        full_en => (index($a->{en}, $a->{city_en}) >= 0 ? $a->{en} : "$a->{en}, $a->{city_en}"), full_ar => "$a->{ar}، $a->{city_ar}",
        lists => $a->{lists}, numbers => $a->{numbers}, places => $a->{places}, up => [$country, $hs], parent => $hs, area => $a };
    }
  }
  @SCOPES = grep { %{ $_->{lists} // {} } } @SCOPES;
  my %taken;   # /best/<x>/ is a city or a category, /best/<hub>/<x>/ an area or a category: one slug must not mean both
  for my $s (@SCOPES) {
    $s->{main} = $s->{lists}{restaurants} ? 'restaurants' : (grep { $s->{lists}{$_} } map { $_->{slug} } @PCATS)[0];
    $s->{kids} = [ grep { $_->{parent} && $_->{parent} == $s } @SCOPES ];
    die "places: $s->{key} is used twice\n" if $taken{ $s->{key} }++;
    for my $c (grep { $_ ne $s->{main} } keys %{ $s->{lists} }) { die "places: $s->{key}$c/ is both a place and a category\n" if $taken{"$s->{key}$c/"}++ }
  }
}
sub guide_rows {   # every list of the guide for the site search: [name, how many, link, -2 (the guide), other words that find it]
  my $l = shift;
  my $o = $l eq 'ar' ? 'en' : 'ar';
  map { my $s = $_; map { my $c = $PCAT{$_};
    [$l eq 'ar' ? "أفضل $c->{ar_best} في $s->{full_ar}" : "Best $c->{en_best} in $s->{full_en}", $nplaces->($l, scalar @{ $s->{lists}{ $c->{slug} } }), path_for($l, $pkey->($s, $c->{slug})), -2, "$c->{$l} $c->{$o} $s->{$o}"]
  } grep { $s->{lists}{$_} } map { $_->{slug} } @PCATS } @SCOPES;
}
sub guide_home {   # the home page: the areas people ask for most, each with the place at the top of its list, and the kinds of food
  my $l = shift;
  return '' unless $PL;
  my %s = map { ($_->{key} => $_) } @SCOPES;
  my %short = $l eq 'en' ? (cafes => 'Cafés', desserts => 'Desserts', 'syrian-lebanese' => 'Shawarma & Syrian') : ();   # the chips are small; the pages keep the full names
  my @a = grep { $_ && $_->{lists}{restaurants} } map { $s{"/best/$_/"} } qw(cairo/maadi cairo/zamalek cairo/heliopolis cairo/nasr-city cairo/fifth-settlement cairo/mohandessin cairo/sheikh-zayed alexandria);
  my $all = '<a class="btn btn-ink" href="' . path_for($l, '/best/') . '">' . T($l, 'gd_all') . ' ' . icon('arrow', 'flip') . '</a>';
  '<section class="wrap section-tight home-guide" aria-labelledby="gd-title"><div class="section-head"><div><p class="eyebrow">' . T($l, 'gd_eyebrow') . '</p><h2 class="h2" id="gd-title">' . T($l, 'gd_title') . '</h2><p class="section-sub">'
    . T($l, 'gd_sub', date => fmt_date($l, $PL->{updated})) . "</p></div>$all</div>"
    . '<nav class="best-nav" aria-label="' . T($l, 'gd_kinds') . '">' . join('', map { '<a href="' . path_for($l, $pkey->($SCOPES[0], $_)) . qq{"><span class="e" aria-hidden="true">$EMO{$_}</span>} . esc($short{$_} // $PCAT{$_}{$l}) . '</a>' } grep { $SCOPES[0]{lists}{$_} } qw(pizza burger sushi cafes breakfast desserts seafood grills koshary syrian-lebanese)) . '</nav>'
    . '<ul class="gd-list">' . join('', map { my $p = $PL->{places}{ $_->{lists}{restaurants}[0] };
        '<li><a href="' . path_for($l, $_->{key}) . '"><b>' . esc($_->{$l}) . '</b><small>' . $nplaces->($l, scalar @{ $_->{lists}{restaurants} }) . '</small><span class="gd-top"><em>' . T($l, 'gd_first') . '</em> <bdi>' . esc($p->{n}) . '</bdi> <span class="gd-r"><span aria-hidden="true">★</span> ' . sprintf('%.1f', $p->{r}) . '</span></span></a></li>' } @a)
    . qq{</ul><p class="more-mobile">$all</p></section>};
}

# The offers in the site search: one file per language, fetched when a visitor opens the search box (site.js), so no page
# carries them. A row is [name, what it is, link, saving in % (-1: a whole kind of food, -2: a list of the guide), other words
# that find it].
if ($OF) {
  for my $l (@LANGS) {
    my $o2 = $l eq 'ar' ? 'en' : 'ar';
    my ($hub, $banks) = map { path_for($l, $_) } '/offers/', '/offers/bank-cards/';
    my %n; $n{ $_->{cat} }++ for @{ $OF->{coupons} };
    my @rows = (
      (map { [$OFCAT{$_}{$l}, noffers($l, $n{$_}), of_cat_url($_, $l), -1, join(' ', $OFCAT{$_}{$o2}, $OFCAT{$_}{find} // ())] } grep { $n{$_} } @OFCATS),
      (of_banks_n() ? [T($l, 'of_bank_h1'), noffers($l, of_banks_n()), $banks, -1, 'bank cards بنك كارت فيزا visa'] : ()),
      (@{ $OF->{events} } ? [T($l, 'of_ny'), noffers($l, scalar @{ $OF->{events} }), "$hub#of-n", -1, T($o2, 'of_ny') . ' new year راس السنة'] : ()),
      (map { my $o = $_; [$o->{name}{$l}, "$o->{offer}{$l} · " . T($l, 'of_deal', price => fmt_n($o->{price}), was => fmt_n($o->{was})), of_cat_url($o->{cat}, $l) . "#o$o->{id}", save_pct($o),
        join(' ', $o->{name}{$o2}, map { ($_->{en}, $_->{ar}) } $OFCAT{ $o->{cat} }, map { $OFAREA{$_} } @{ $o->{areas} })] } sort { save_pct($b) <=> save_pct($a) } @{ $OF->{coupons} }),
      (map { my $b = $_; map { [$_->{name}{$l}, $b->{name}{$l}, "$banks#b-$b->{key}", $_->{pct}, "$_->{name}{$o2} $b->{name}{$o2}"] } @{ $b->{items} } } @{ $OF->{banks} }),
      (map { [$_->{name}{$l}, $_->{offer}{$l}, "$hub#of-d", $_->{pct}, $_->{name}{$o2}] } @{ $OF->{direct} }),
      (map { [$_->{name}{$l}, $_->{offer}{$l}, "$hub#" . of_ig_id($_), $_->{tag}{en} =~ /^(\d+)% off$/ ? $1 + 0 : 0, "$_->{name}{$o2} $_->{offer}{$o2} " . ($_->{code} // '')] } @{ $OF->{instagram} }),
      (map { [$_->{name}{$l}, "$_->{title}{$l} · " . fmt_n($_->{price}) . ' ' . T($l, 'egp') . ' ' . T($l, 'of_person'), "$hub#of-n", 0, "$_->{name}{$o2} " . T($o2, 'of_ny')] } @{ $OF->{events} }),
      guide_rows($l),
    );
    my $json = JSON::PP->new->utf8->encode(\@rows);
    $OF_SEARCH{$l} = "/js/offers-$l." . substr(md5_hex($json), 0, 10) . '.json';   # /js/ files are cached for a year, so the name changes with the content
    spit("$OUT$OF_SEARCH{$l}", $json, 1);
  }
}

# The guide's links on the code, offer and blog pages: lists that fit the page (the same food, the areas with a branch), so people
# and Google reach the guide from the pages they already visit. Only lists that are open to Google (see $hold on the guide's pages).
# What a restaurant or app serves, as categories of the guide; a new restaurant without a line here links to areas only.
my %GFOOD = (
  kfc => ['chicken', 'fast-food'], 'pizza-hut' => ['pizza'], 'butchers-burger' => ['burger'], 'just-smash' => ['burger'], 'mini-beirut' => ['syrian-lebanese'],
  'my-buffalo' => ['chicken', 'burger'], 'lil-kitchen' => ['grills', 'fast-food'], farooja => ['chicken'], garnell => ['sushi', 'asian'], 'pizza-king' => ['pizza'],
  'vinnys-pizza' => ['pizza', 'italian'], 'clams-and-claws' => ['seafood'], hurryapp => ['koshary', 'grills'], 'klay-deli' => ['healthy', 'breakfast'], 'bf-burger' => ['burger'],
  '8orders' => [], lavania => ['syrian-lebanese', 'italian'], tbs => ['bakery', 'breakfast'], urkitchen => ['egyptian'], 'buffalo-burger' => ['burger'],
  'willys-kitchen' => ['burger', 'chicken'], bazooka => ['chicken', 'burger'], 'crispy-hen' => ['chicken', 'fast-food'], 'melt-chocolate' => ['desserts', 'cafes'],
  'abu-auf' => ['cafes', 'desserts'], 'coffee-and-cream' => ['cafes', 'desserts'], 'dr-nutrition' => ['healthy'], iherb => ['healthy'],
);
my %GAREAS = ('8orders' => ['hurghada', 'el-gouna']);   # places known to be served, when the guide has no branch of its own
my %OFGUIDE = (burgers => ['burger', 'chicken', 'fast-food'], pizza => ['pizza', 'italian'], grills => ['grills', 'seafood', 'egyptian', 'koshary', 'syrian-lebanese'],
  sushi => ['sushi', 'asian'], breakfast => ['breakfast'], sweets => ['desserts', 'bakery', 'ice-cream'], coffee => ['cafes', 'juice']);
my %GSCOPE = map { ($_->{key} => $_) } @SCOPES;
my @GAREA = grep { $_->{kind} eq 'area' } @SCOPES;
my %GAREA = map { ($_->{area}{slug} => $_) } @GAREA;
my %GBRANCH;   # brand => { area => 1 }: where the guide has a branch of it
if ($PL) { $GBRANCH{ $_->{code} }{ $_->{a} } = 1 for grep { $_->{code} } values %{ $PL->{places} } }
my %GUSED;     # how many links each area got so far, per language: the least linked come next, so every area gets some
sub guide_areas {   # $n areas, out of the given ones or all of them
  my ($l, $n, @from) = @_;
  my %pos; @pos{ map { $_->{key} } @GAREA } = 0 .. $#GAREA;
  my @s = sort { ($GUSED{$l}{ $a->{key} } // 0) <=> ($GUSED{$l}{ $b->{key} } // 0) || $pos{ $a->{key} } <=> $pos{ $b->{key} } } (@from ? @from : @GAREA);
  splice @s, $n if @s > $n;
  $GUSED{$l}{ $_->{key} }++ for @s;
  return map { [$_, $_->{main}] } @s;
}
sub guide_food {   # the lists of some kinds of food in Egypt, Cairo and Alexandria
  my ($cats, @keys) = @_;
  return grep { $_->[0]{lists}{ $_->[1] } } map { my $c = $_; map { [$_, $c] } grep { $_ } @GSCOPE{@keys} } @$cats;
}
sub guide_more {
  my ($l, $title, $sub, @lists) = @_;
  return '' unless @lists;
  my $all = '<a class="btn btn-ink" href="' . path_for($l, '/best/') . '">' . T($l, 'gd_all') . ' ' . icon('arrow', 'flip') . '</a>';
  '<section class="wrap section-tight guide-more" aria-labelledby="gm-title"><div class="section-head"><div><p class="eyebrow">' . T($l, 'gd_eyebrow') . qq{</p><h2 class="h2" id="gm-title">$title</h2><p class="section-sub">$sub</p></div>$all</div><ul class="best-grid} . (@lists % 4 ? ' by3' : '') . '">'
    . join('', map { my ($s, $c) = @$_;
        '<li><a href="' . path_for($l, $pkey->($s, $c)) . '"><b>' . esc($l eq 'ar' ? "أفضل $PCAT{$c}{ar_best} في $s->{ar}" : "Best $PCAT{$c}{en_best} in $s->{en}") . '</b><small>' . $nplaces->($l, scalar @{ $s->{lists}{$c} }) . '</small></a></li>' } @lists)
    . qq{</ul><p class="more-mobile">$all</p></section>};
}
sub guide_for {   # the section for a brand or a restaurant: its food, then areas with a branch of it (or areas in turn)
  my ($l, $key, $restaurant) = @_;
  return '' unless $PL;
  my $food = $GFOOD{$key} // [];
  my @food = guide_food($food, @$food > 1 ? ('/best/', '/best/cairo/') : ('/best/', '/best/cairo/', '/best/alexandria/'));
  my @near = grep { $_ } map { $GAREA{$_} } @{ $GAREAS{$key} // [ sort keys %{ $GBRANCH{$key} // {} } ] };
  my @areas = guide_areas($l, 8 - @food, @near);
  my @more = @near && @food + @areas < 8 ? guide_areas($l, 8 - @food - @areas, grep { my $s = $_; !grep { $_ == $s } @near } @GAREA) : ();
  return guide_more($l, T($l, $restaurant ? 'gm_food' : 'gm_out'), T($l, 'gm_sub', date => fmt_date($l, $PL->{updated})), @food, @areas, @more);
}

# Every live offer, code and day deal for the mobile app (/feed/app-deals-v1.json): the app shows its own list from the dashboard
# first and adds what is only here. Released apps read this file, so fields may be added but never renamed or removed: a change
# that breaks them needs a new file (v2) next to this one. Texts are one string, or {en, ar} when the two differ.
{
  my $loc = sub { my $x = shift; !ref $x ? $x : $x->{en} eq $x->{ar} ? $x->{en} : { en => $x->{en}, ar => $x->{ar} } };
  my $slug = sub { my $s = lc shift; $s =~ s/['’]//g; $s =~ s/[^a-z0-9]+/-/g; $s =~ s/^-|-$//g; $s };
  my $badge = sub { my $b = shift; $loc->({ en => join(' ', @{ $b->{en} }), ar => join(' ', reverse @{ $b->{ar} }) }) };
  my $brand_img = sub { my $f = shift; '/img/brands/' . (small_logo($f) // $f) };
  my %brand_named = map { ($slug->($_->{name}{en}) => $_) } values %ENDED, @BRANDS;
  my $name_img = sub { my $v = of_logo($_[0]{en}); my $b = $brand_named{ $slug->($_[0]{en}) }; $v ? "/img/$v->{img}" : $b ? $brand_img->($b->{logo}) : undef };
  my %kind_of = (Burgers => 'burgers', 'Fried chicken' => 'burgers', Pizza => 'pizza', Pasta => 'pizza', Sushi => 'sushi', Desserts => 'sweets', 'Ice cream' => 'sweets', Coffee => 'coffee');
  my $kind_in = sub {   # the kind of food an offer that is not filed under one is about, from its words or its photo's name
    local $_ = lc shift;
    /sushi|\brolls\b/ ? 'sushi' : /pizza|pasta/ ? 'pizza' : /dessert|bakery|cake|brownie|ice-?cream|chocolate/ ? 'sweets' : /burger|sandwich|chicken-(?!rice)|chicken\b(?!-)|wings|wrap/ ? 'burgers'
      : /juice|coffee|latte|mint/ ? 'coffee' : /steak|shawarma|spread|chicken-rice|mezze|seafood|grill/ ? 'grills' : undef;
  };
  my (@offers, @codes, @weekly, %used);
  my $add = sub { my ($to, %o) = @_; delete $o{$_} for grep { !defined $o{$_} || (ref $o{$_} eq 'ARRAY' && !@{ $o{$_} }) } keys %o; push @$to, \%o };
  if ($OF) {
    my $n = 0;
    my %pick = map { ($_->{id} => ++$n) } of_mix(12);   # the same picks as the home page, best saving first
    for my $c (sort { save_pct($b) <=> save_pct($a) || $a->{id} cmp $b->{id} } @{ $OF->{coupons} }) {
      (my $en = $c->{url}) =~ s{/ar/}{/en/};
      $add->(\@offers, id => "w-$c->{id}", src => 'waffarha', kind => $c->{cat}, name => $loc->($c->{name}), title => $loc->($c->{offer}), price => $c->{price} + 0, was => $c->{was} + 0, pct => save_pct($c),
        until => $c->{until}, areas => $c->{areas}, flags => $c->{flags}, more => $c->{more}, url => $loc->({ en => $en, ar => $c->{url} }), logo => $name_img->($c->{name}), photo => of_photo($c, $used{ $c->{cat} } //= {}, 1), pick => $pick{ $c->{id} });
    }
    for my $e (@{ $OF->{events} }) {
      $add->(\@offers, id => 'e-' . $slug->("$e->{name}{en} $e->{title}{en}"), src => 'event', kind => 'event', name => $loc->($e->{name}), title => $loc->($e->{title}), price => $e->{price} + 0, flags => ['person'], until => $e->{date}, url => $e->{url}, logo => $name_img->($e->{name}));
    }
    for my $d (@{ $OF->{direct} }) {
      $add->(\@offers, id => 'r-' . $slug->($d->{name}{en}), src => 'restaurant', kind => $kind_in->("$d->{name}{en} $d->{offer}{en}"), name => $loc->($d->{name}), title => $loc->($d->{offer}), pct => $d->{pct} + 0, until => $d->{until}, url => $d->{url}, logo => $name_img->($d->{name}));
    }
    for my $g (@{ $OF->{instagram} }) {   # "drop" is our own day to take it down, not an end the restaurant announced
      $add->($g->{code} ? \@codes : \@offers, id => of_ig_id($g), src => 'instagram', kind => $kind_in->("$g->{name}{en} $g->{offer}{en}"), name => $loc->($g->{name}), badge => $loc->($g->{tag}), title => $loc->($g->{offer}), code => $g->{code},
        where => $g->{where} && $loc->($g->{where}), posted => $g->{posted}, until => $g->{until}, ($g->{until} ? () : (drop => $g->{drop})), url => $g->{url}, logo => $name_img->($g->{name}));
    }
    for my $b (@{ $OF->{banks} }) {
      (my $en = $b->{name}{en}) =~ s/:.*//; (my $ar = $b->{name}{ar}) =~ s/:.*//;
      for my $i (@{ $b->{items} }) {
        my ($cen, $car) = ("$en cards", "كروت $ar");   # whose card; a group of several banks says it in each offer's note
        ($cen, $car) = map { (split /\s*[,،]\s*/, $i->{note}{$_})[0] } qw(en ar) if $b->{key} eq 'other-banks';
        $add->(\@offers, id => "b-$b->{key}-" . $slug->($i->{name}{en}), src => 'bank', kind => 'bank', name => $loc->($i->{name}), title => { en => "$i->{pct}% off with $cen", ar => "خصم $i->{pct}% ب$car" }, pct => $i->{pct} + 0,
          details => $loc->({ map { my $l = $_; ($l => join(' ', map { s/([^.!؟?])$/$1./r } grep { $_ } ($i->{note} // {})->{$l}, $b->{note}{$l})) } qw(en ar) }), until => $i->{until}, flags => ($i->{check} ? ['check'] : undef), url => $i->{url} // $b->{url}, logo => $name_img->($i->{name}));
      }
    }
  }
  for my $r (@RESTS) {
    my ($kind) = grep { $_ } map { $kind_of{$_} } @{ $r->{cuisine} // [] };
    for my $o (@{ $r->{offers} }) {
      $add->(\@offers, id => "m-$r->{key}-" . $slug->(oname($o, 'en')), src => 'menu', kind => $kind, brand => $r->{key}, name => $loc->($r->{name}), title => $loc->($o->{name}), details => $loc->($o->{items}), price => $o->{price} + 0, was => $o->{was} + 0, pct => save_pct($o),
        where => $r->{regionLabel} && $loc->($r->{regionLabel}), url => $loc->($r->{menu}), logo => $brand_img->($r->{logo}), photo => of_photo({ offer => { en => oname($o, 'en') . " | $o->{items}{en}" }, cat => $kind // 'grills' }, $used{ $r->{key} } //= {}, 1));
    }
  }
  for my $b (@BRANDS) {
    my $i = 0;
    my @ph = split ' ', $BRPH{ $b->{key} } // $CATPH{ $b->{category} } // $CATPH{shopping};
    for my $o (offers_of($b)) {
      my $photo = $ph[$i++ % @ph];
      # a deal without a code is an offer in the app, and only a restaurant's has a kind of food
      $add->($o->{noCode} ? \@offers : \@codes, id => $o->{noCode} ? 'n-' . $slug->("$b->{key} " . join ' ', @{ $o->{badge}{en} }) : "c-$b->{key}-" . $slug->($o->{code}), src => 'brand', brand => $b->{key}, cat => $b->{category}, kind => $b->{category} eq 'restaurants' ? $kind_in->($photo) : undef, name => $loc->($b->{name}), badge => $badge->($o->{badge}),
        title => $loc->($o->{offer}), details => $loc->($o->{terms}), code => $o->{noCode} ? undef : $o->{code}, first => $o->{firstOrder} ? 1 : undef, where => $b->{regionLabel} && $loc->($b->{regionLabel}), regions => [ regions($b->{region}) ],
        url => $b->{url} || undef, logo => $brand_img->($b->{logo}), photo => $photo);
    }
  }
  for my $d (@DDEALS) {
    my $b = dd_brand($d) // dd_rest($d);
    $add->(\@weekly, id => "d-$d->{id}", brand => $d->{brand}, name => $loc->({ map { ($_ => dd_name($d, $_)) } qw(en ar) }), days => $d->{days}, title => $loc->($d->{title}), details => $loc->($d->{details}), where => $d->{regionLabel} && $loc->($d->{regionLabel}), url => $d->{source},
      logo => $b ? $brand_img->($b->{logo}) : $d->{logo} ? $brand_img->($d->{logo}) : $name_img->($d->{name}));
  }
  my %id;
  for my $o (@offers, @codes, @weekly) { die "feed: the id \"$o->{id}\" is used twice\n" if $id{ $o->{id} }++ }
  spit("$OUT/feed/app-deals-v1.json", JSON::PP->new->utf8->canonical->encode({
    v => 1, ($OF ? (checked => $OF->{lastChecked}) : ()),
    kinds => [ (map { { key => $_, en => $OFCAT{$_}{en}, ar => $OFCAT{$_}{ar} } } @OFCATS), { key => 'bank', en => T('en', 'of_bank_h1'), ar => T('ar', 'of_bank_h1') }, { key => 'event', en => T('en', 'of_ny'), ar => T('ar', 'of_ny') } ],
    areas => [ map { { key => $_->[0], en => $_->[1], ar => $_->[2] } } @OFAREAS ],
    offers => \@offers, codes => \@codes, weekly => \@weekly }), 1);
}

# ------------------------------------------------------------------ pages
for my $l (@LANGS) {
  my $codes = path_for($l, '/promo-codes/');
  my $n = scalar @BRANDS;

  # ---------- home
  {
    my @stack = hero_brands();
    my $stack = join '', map { qq{<div class="mini"><div class="mini-wrap">} . ticket($_, $l, mini => 1, eager => 1) . '</div></div>' } @stack;
    my %instack = map { $_->{key} => 1 } @stack;   # brand logos around the hero deck: each opens its codes (data/home.json heroOrbit, else these)
    my @orbit = grep { $_ && !$instack{$_->{key}} } map { $BYKEY{$_} } @{ $HOME->{heroOrbit} || [qw(kfc pizza-hut noon-egypt talabat-mart breadfast instashop abu-auf butchers-burger waffarha)] };
    @orbit = @orbit[0 .. 6] if @orbit > 7;   # seven: the bottom left of the ring is Didu's
    my $orbit = join '', map { '<li><a href="' . brand_url($_, $l) . '" title="' . esc($_->{name}{$l}) . '">' . logo_img($_, $l, 56) . '</a></li>' } @orbit;
    # under the search: every way into the codes and the offers, with how many each holds
    my $chip = sub { my ($url, $ic, $k, $n) = @_; qq{<a class="chip" href="$url">} . icon($ic) . T($l, "h_c_$k") . ($n ? qq{ <span class="n">$n</span>} : '') . '</a>' };
    my $chips = join '', ($OF ? $chip->(path_for($l, '/offers/'), 'fork', 'offers', of_all_n()) : ()),
      (map { $chip->("$codes#$_", $CATICON{$_} eq 'fork' ? 'tag' : $CATICON{$_}, $_, count_cat($_)) } @CATS),
      (@FO ? $chip->(path_for($l, '/first-order-promo-codes/'), 'gift', 'first', scalar @FO) : ()), (@KSA ? $chip->(path_for($l, '/ksa/'), 'pin', 'ksa', @KSA + @KSA_SHOWN + @KSA_APPS) : ()), $chip->(path_for($l, '/code-finder/'), 'search', 'link');
    # top codes: the brands marked "featured" with as many restaurants among them, in turns, filled up to whole rows of four. On a
    # phone the hero's three cards are right above, so the list leaves them out there and shows the codes that follow instead.
    my @top = grep { $_->{featured} } @BRANDS;
    my $eats = sub { $_[0]{category} eq 'restaurants' };
    my @next = grep { !$_->{featured} && !$_->{noCode} && !$instack{ $_->{key} } } @BRANDS;
    while (2 * grep({ $eats->($_) } @top) < @top) { my ($r) = grep { $eats->($_) } @next or last; push @top, $r; @next = grep { $_ != $r } @next }
    push @top, shift @next while @next && @top % 4;
    { my @r = grep { $eats->($_) } @top; my @o = grep { !$eats->($_) } @top; @top = map { (splice(@r, 0, 1), splice(@o, 0, 1)) } 1 .. @top }
    my ($seen, $more) = (0, 8 - grep { !$instack{ $_->{key} } } @top);   # a phone shows eight
    splice @next, $more > 0 ? $more : 0 if @next > ($more > 0 ? $more : 0);
    my $featured = join '', (map { ticket_li($_, $l, $instack{ $_->{key} } ? (cls => 'in-hero') : ++$seen > 8 ? (cls => 'wide-only') : ()) } @top), (map { ticket_li($_, $l, cls => 'phone-only') } @next);
    my $tile = sub { my $b = $_[0]; my ($big, $small) = map { esc($_) } @{ $b->{badge}{$l} };
      brand_tile(brand_url($b, $l), logo_img($b, $l, 52), esc($b->{name}{$l}), $l eq 'ar' ? "$small <bdi>$big</bdi>" : "$big $small", $b->{exclusive} ? T($l, 'exclusive') : '') };
    my $logos = join '', (map { $tile->($_) } grep { ($_->{priority} // '') ne 'low' } @BRANDS),
      (map { brand_tile(rest_url($_, $l), rest_logo($_, $l, 52), esc($_->{name}{$l}), T($l, 'ro_card_save') . ' <bdi>' . rest_max_save($_) . '%</bdi>') } @RESTS),
      (map { $tile->($_) } grep { ($_->{priority} // '') eq 'low' } @BRANDS);
    my $all = qq{<a class="btn btn-ink" href="$codes">} . T($l, 'h_see_all', n => $NCODES) . ' ' . icon('arrow', 'flip') . '</a>';
    my $checked = $ALL_FRESH && @VERIFIED ? ' ' . T($l, $NCHECKED < $NCODES ? 'h_fact_checked_n' : 'h_fact_checked', n => $NCHECKED, date => month_year($l, $VERIFIED[0])) . '.' : '';
    my @qa = map { [T($l, "q$_"), T($l, "a$_", partners => path_for($l, '/business/'))] } 1 .. 4, 6, 5;   # 6: how codes are checked, before the restaurants' question
    my $body = <<"HTML";
<section class="hero@{[ $SEASON ? ' xmas' : '' ]}">@{[ season_decor() ]}
<div class="wrap hero-grid">
<div class="hero-copy">
@{[ $SEASON ? qq{<p class="xmas-hi" data-until="$SEASON->{until}">} . esc($SEASON->{greeting}{$l}) . '</p>' : '' ]}
<h1><span class="h1-kw">@{[ T($l, 'h_kw') ]}</span> <span class="display">@{[ T($l, 'h_display') ]}</span></h1>
<p class="lede">@{[ $OF ? T($l, 'h_lede_of', n => noffers($l, of_all_n())) : T($l, 'h_lede') ]}</p>
@{[ search_form($l, 1) ]}
<nav class="hero-chips" aria-label="@{[ T($l, 'h_cats') ]}">$chips</nav>
</div>
<div class="hero-art">
<p class="stack-label" aria-hidden="true">@{[ T($l, 'h_top') ]}</p>
<div class="stack" role="group" aria-label="@{[ T($l, 'h_top') ]}">$stack</div>
<img class="sticker" src="/img/mascot/@{[ $SEASON ? 'didu-santa-2' : 'didu-party' ]}.svg" alt="" width="170" height="170">
<ul class="orbit" aria-label="@{[ T($l, 'h_orbit') ]}">$orbit</ul>
</div>
</div>
</section>
<div class="scallop" aria-hidden="true"></div>
@{[ featured_html($l) ]}
<section class="wrap section-tight home-feat" aria-labelledby="feat-title">
<div class="section-head"><div><p class="eyebrow">@{[ T($l, 'h_feat_eyebrow') ]}</p><h2 class="h2" id="feat-title">@{[ T($l, 'h_feat_title') ]}</h2><p class="section-sub">@{[ T($l, 'h_feat_sub') ]}$checked</p></div>$all</div>
<ul class="ticket-list">$featured</ul>
<p class="more-mobile">$all</p>
</section>
@{[ season_banner($l, $codes) ]}
@{[ home_offers($l) ]}
@{[ dd_home($l) ]}
<section class="wrap section-tight home-brands" aria-labelledby="brands-title">
<div class="section-head"><div><p class="eyebrow">@{[ T($l, 'h_brands_eyebrow') ]}</p><h2 class="h2" id="brands-title">@{[ T($l, 'h_brands_title') ]}</h2><p class="section-sub">@{[ T($l, 'h_brands_sub') ]}</p></div>$all</div>
<ul class="brand-tiles">$logos</ul>
<p class="more-mobile">$all</p>
</section>
@{[ wa_cta($l) ]}
@{[ guide_home($l) ]}
@{[ app_section($l) ]}
@{[ blog_home($l) ]}
@{[ band($l, 1) ]}
<section class="wrap section-tight two-col" aria-labelledby="faq-title">
<div><p class="eyebrow">@{[ T($l, 'faq_eyebrow') ]}</p><h2 class="h2" id="faq-title">@{[ T($l, 'faq_title') ]}</h2></div>
@{[ faq_html(@qa) ]}
</section>
HTML
    layout(lang => $l, key => '/', title => T($l, 'h_title'), desc => T($l, 'h_desc'), body => $body,
      ld => [ faq_ld(@qa), app_ld($l) ],
      fd => { brands => search_index($l, 1) }, og => "/img/og/home-$l.png");
  }

  # ---------- all codes
  {
    my $chips = qq{<button type="button" class="chip" data-filter="cat" data-value="all" aria-pressed="true">} . T($l, 'all') . qq{ <span class="n">$NCODES</span></button>}
      . join('', map { qq{<button type="button" class="chip" data-filter="cat" data-value="$_" aria-pressed="false">} . icon($CATICON{$_}) . esc($CATN{$_}{$l}) . ' <span class="n">' . count_cat($_) . '</span></button>' } @CATS)
      . '<span class="sep" aria-hidden="true"></span>'
      . qq{<button type="button" class="chip" data-filter="region" data-value="all" aria-pressed="true">} . T($l, 'all_regions') . '</button>'
      . join('', map { qq{<button type="button" class="chip" data-filter="region" data-value="$_" aria-pressed="false">} . icon('pin') . T($l, $_) . '</button>' } qw(eg gcc));
    my $groups = join '', map {
      my $c = $_;
      my @bs = map { offers_of($_) } grep { $_->{category} eq $c } @BRANDS;
      qq{<section class="group" data-group id="$c" aria-labelledby="g-$c"><div class="group-head"><span class="ic">} . icon($CATICON{$c}) . qq{</span><h2 id="g-$c">} . T($l, "c_group_$c") . '</h2><span class="n">' . ncodes($l, scalar @bs) . '</span></div>'
      . code_cards($l, 'h3', @bs) . '</section>';
    } @CATS;
    my $crumbs = [[T($l, 'home'), path_for($l, '/')], [T($l, 'c_h1'), $codes]];
    my $body = <<"HTML";
<section class="page-hero codes-hero">
<div class="wrap">@{[ season_didu() ]}
@{[ crumbs_html($l, $crumbs) ]}
<h1>@{[ T($l, 'c_h1') ]}</h1>
<p class="lede">@{[ T($l, 'c_lede', n => nbrands($l, $n)) ]}</p>
@{[ @FO ? '<p class="lede-link codes-links"><a href="' . path_for($l, '/first-order-promo-codes/') . '">' . icon('gift') . T($l, 'fo_all') . ' ' . icon('arrow', 'flip') . '</a>' . (@KSA ? ' <a href="' . path_for($l, '/ksa/') . '">' . icon('pin') . esc($KSA->{text}{$l}{nav}) . ' ' . icon('arrow', 'flip') . '</a>' : '') . ' <a href="' . path_for($l, '/noon-food-offers/') . '">' . icon('store') . esc($NF->{text}{$l}{nav}) . ' ' . icon('arrow', 'flip') . '</a></p>' : '' ]}
@{[ search_form($l) ]}
</div>
</section>
<div class="scallop" aria-hidden="true"></div>
<section class="wrap section-tight codes-all">
<div class="filters" role="group" aria-label="@{[ T($l, 'c_filters') ]}">$chips</div>
<div id="codes" data-filterable>$groups</div>
<p class="ofc-note">@{[ T($l, 'ph_note') ]}</p>
<p class="empty" data-empty hidden><img class="didu" src="/img/mascot/didu-search.svg" alt="" width="120" height="120" loading="lazy">@{[ T($l, 'c_empty') ]}</p>
<section class="ro-hub" id="restaurant-offers" aria-labelledby="g-ro"><div class="group-head"><span class="ic">@{[ icon('fork') ]}</span><h2 id="g-ro">@{[ T($l, 'c_rest_title') ]}</h2></div>
<p class="section-sub">@{[ T($l, 'c_rest_sub') ]}</p>
<ul class="brand-cards row4">@{[ join '', map { rest_card($_, $l) } @RESTS ]}</ul></section>
</section>
@{[ wa_cta($l) ]}
@{[ band($l) ]}
HTML
    my $i = 0;
    layout(lang => $l, key => '/promo-codes/', title => T($l, 'c_title') . ' | Foodidu', desc => T($l, 'c_desc'), body => $body, nav => 'codes',
      crumbs => $crumbs, pagetype => 'CollectionPage', og => "/img/og/codes-$l.png", fd => { brands => search_index($l) },
      ld => [ { '@type' => 'ItemList', name => T($l, 'c_h1'), numberOfItems => $n,
        itemListElement => [ map { { '@type' => 'ListItem', position => ++$i, name => $_->{name}{$l}, url => absu(brand_url($_, $l)) } } @BRANDS ] } ]);
  }

  # ---------- first-order codes: every code that works on a new account's first order ("firstOrder": true)
  if (@FO) {
    my $fo_url = path_for($l, '/first-order-promo-codes/');
    my @fob = do { my %s; grep { !$s{ $_->{key} }++ } @FO };   # brands with a first-order code, in list order
    my $list = join($l eq 'ar' ? '، ' : ', ', map { $_->{name}{$l} } @fob[0 .. ($#fob < 3 ? $#fob : 3)]);
    my $groups = join '', map {
      my $c = $_;
      my @bs = grep { $_->{category} eq $c } @FO;
      @bs ? qq{<section class="group" id="fo-$c" aria-labelledby="fo-g-$c"><div class="group-head"><span class="ic">} . icon($CATICON{$c}) . qq{</span><h2 id="fo-g-$c">} . T($l, "c_group_$c") . '</h2><span class="n">' . ncodes($l, scalar @bs) . '</span></div>'
        . code_cards($l, 'h3', @bs) . '</section>' : '';
    } @CATS;
    my @qa = map { [T($l, "fo_q$_"), T($l, "fo_a$_")] } 1 .. 3;
    my $crumbs = [[T($l, 'home'), path_for($l, '/')], [T($l, 'c_h1'), $codes], [T($l, 'fo_h1'), $fo_url]];
    my $body = <<"HTML";
<section class="page-hero">
<div class="wrap">
@{[ crumbs_html($l, $crumbs) ]}
<h1>@{[ T($l, 'fo_h1') ]}</h1>
<p class="lede">@{[ T($l, 'fo_lede', n => ncodes($l, scalar @FO), b => nbrands($l, scalar @fob)) ]}</p>
</div>
</section>
<div class="scallop" aria-hidden="true"></div>
<section class="wrap section-tight">
$groups
<p class="ofc-note">@{[ T($l, 'ph_note') ]}</p>
</section>
<section class="wrap section-tight" aria-labelledby="fo-how-title">
<div class="section-head"><h2 class="h2" id="fo-how-title">@{[ T($l, 'fo_how') ]}</h2></div>
<ol class="steps">
<li class="step"><span class="num" aria-hidden="true">@{[ $l eq 'ar' ? '١' : '1' ]}</span><h3>@{[ T($l, 'fo_s1') ]}</h3><p>@{[ T($l, 'fo_s1p') ]}</p></li>
<li class="step"><span class="num" aria-hidden="true">@{[ $l eq 'ar' ? '٢' : '2' ]}</span><h3>@{[ T($l, 'fo_s2') ]}</h3><p>@{[ T($l, 'fo_s2p') ]}</p></li>
<li class="step"><span class="num" aria-hidden="true">@{[ $l eq 'ar' ? '٣' : '3' ]}</span><h3>@{[ T($l, 'fo_s3') ]}</h3><p>@{[ T($l, 'fo_s3p') ]}</p></li>
</ol>
</section>
@{[ wa_cta($l) ]}
@{[ band($l) ]}
<section class="wrap section-tight two-col" aria-labelledby="fofaq-title">
<div><p class="eyebrow">@{[ T($l, 'faq_eyebrow') ]}</p><h2 class="h2" id="fofaq-title">@{[ T($l, 'faq_title') ]}</h2></div>
@{[ faq_html(@qa) ]}
</section>
HTML
    my $i = 0;
    layout(lang => $l, key => '/first-order-promo-codes/', title => T($l, 'fo_title') . ' | Foodidu', desc => T($l, 'fo_desc', n => scalar @FO, list => $list),
      body => $body, nav => 'codes', crumbs => $crumbs, pagetype => 'CollectionPage', og => "/img/og/codes-$l.png",
      ld => [ { '@type' => 'ItemList', name => T($l, 'fo_h1'), numberOfItems => scalar @fob,
        itemListElement => [ map { { '@type' => 'ListItem', position => ++$i, name => $_->{name}{$l}, url => absu(brand_url($_, $l)) } } @fob ] }, faq_ld(@qa) ]);
  }

  # ---------- Saudi Arabia: the codes that work there (data/ksa.json)
  if (@KSA) {
    my $k = $KSA->{text}{$l}; my $k_url = path_for($l, '/ksa/');
    my @names = map { $_->{name}{$l} } @KSA;
    my $last = pop @names;
    my $list = @names ? join($l eq 'ar' ? ' و' : ', ', @names) . ($l eq 'ar' ? ' و' : ' and ') . $last : $last;
    my @t3 = map { $_->{name}{$l} } grep { defined } @KSA[0 .. 2]; my $top = $l eq 'ar' ? join(' و', @t3) : join(', ', @t3);
    my $fill = sub { my $s = shift; my $n = ncodes($l, scalar @KSA); $s =~ s/\{list\}/$list/g; $s =~ s/\{top\}/$top/g; my $all = ncodes($l, @KSA + @KSA_SHOWN + @KSA_APPS); $s =~ s/\{all\}/$all/g; my $tried = @KSA + grep { $_->{tried} } @KSA_SHOWN; $s =~ s/\{tried\}/$tried/g; $s =~ s/\{n\}/$n/g; $s };
    my @ks = map { my $b = $_; ref $b->{url} ? { %$b, url => $b->{url}{$l} } : $b } @KSA;
    my @qa = map { [esc($_->{q}), esc($_->{a})] } grep { my $q = $_; !defined $q->{apps} || !$q->{apps} == !(grep { $_->{key} eq 'hungerstation' } @KSA_APPS) } grep { my $q = $_; !$q->{brand} || grep { $_->{key} eq $q->{brand} } @KSA } @{ $k->{qa} };
    my $sn = 0;
    my $cards = join '', map {   # a short ticket: the discount on the store's colour, then the condition and the code
      ksa_card($_, $l, 'h2', sa_brand($_) ? '<a href="' . brand_url($_, $l) . '">' . esc($_->{name}{$l}) . '</a>' : esc($_->{name}{$l}))
    } @ks;   # iHerb and Dr. Nutrition: no link, their pages are the Egyptian ones too
    my $apps = @KSA_APPS ? '<section class="wrap section-tight" aria-labelledby="ksa-apps"><div class="section-head"><h2 class="h2" id="ksa-apps">' . esc($k->{apps}) . '</h2><p>' . esc($k->{appsP}) . '</p></div><ul class="ksa-codes">' . join('', map {
      my ($x, $y) = map { esc($_) } @{ $_->{badge}{$l} };
      '<li class="ksa-code" style="--k:' . $_->{color}[0] . ';--on:' . $_->{color}[1] . '"><p class="ksa-pct"><b dir="ltr">' . $x . '</b> <span>' . $y . '</span></p><div class="ksa-in"><h3>' . sp_link($_, $l, esc($k->{appTitle} =~ s/\{name\}/$_->{name}{$l}/r)) . '</h3><p>' . esc($_->{offer}{$l})
      . ' <a href="' . esc($_->{source}) . '" rel="nofollow noopener" target="_blank">' . esc($k->{source}) . '</a></p>' . code_btn($_, $l) . '</div></li>'
    } @KSA_APPS) . '</ul></section>' : '';
    my $ntry = grep { $_->{tried} } @KSA_SHOWN; my @seen = sort map { $_->{checked} } $ntry ? (grep { $_->{tried} } @KSA_SHOWN) : @KSA_SHOWN;   # one day, or the first and the last
    my $seen = @seen ? join(' - ', map { fmt_date($l, $_) } $seen[0], ($seen[-1] ne $seen[0] ? $seen[-1] : ())) : '';
    my $ntried = grep { $_->{tried} } @KSA_SHOWN;
    die "ksa.json: in \"shown\" the tried codes come first\n" if grep { !$_->{tried} } @KSA_SHOWN[0 .. $ntried - 1];
    my %in; $in{$_}++ for map { @{ $_->{keys} } } @{ $KSA->{cats} };
    for (@KSA_SHOWN) { die "ksa.json: \"$_->{key}\" has to be in one of the \"cats\"\n" unless ($in{ $_->{key} } // 0) == 1 }
    my @cats = grep { @{ $_->{on} } } map { my $c = $_; my %c = map { ($_ => 1) } @{ $c->{keys} }; +{ %$c, on => [grep { $c{ $_->{key} } } @KSA_SHOWN] } } @{ $KSA->{cats} };   # a group whose codes have all ended leaves the page
    my $shown = @KSA_SHOWN ? '<section class="wrap section-tight" aria-labelledby="ksa-shown"><div class="section-head"><h2 class="h2" id="ksa-shown">' . esc($k->{shown}) . '</h2>' . ($ntried == @KSA_SHOWN ? '' : '<p>' . esc(($ntried ? $k->{shownT} : $k->{shownP}) =~ s/\{date\}/$seen/r) . '</p>') . '</div>'
      . '<nav class="ksa-cats" aria-label="' . esc($k->{shown}) . '">' . join('', map { qq{<a class="chip" href="#ksa-$_->{id}">} . esc($_->{short}{$l}) . ' <span class="n">' . @{ $_->{on} } . '</span></a>' } @cats) . '</nav>'
      . join('', map { qq{<h3 class="ksa-cat" id="ksa-$_->{id}">} . esc($_->{$l}) . '</h3><ul class="ksa-codes">' . join('', map { shown_card($_, $l, 'h4', $ntried && !$_->{tried} ? $k->{untried} : '') } @{ $_->{on} }) . '</ul>' } @cats) . '</section>' : '';
    my $steps = join '', map { $sn++; '<li class="step"><span class="num" aria-hidden="true">' . ($l eq 'ar' ? (qw(١ ٢ ٣))[$sn - 1] : $sn) . '</span><h3>' . esc($_->[0]) . '</h3><p>' . esc($_->[1]) . '</p></li>' } @{ $k->{steps} };
    my $body = <<"HTML";
<section class="page-hero ksa-hero">
<div class="wrap">
<h1>@{[ esc($k->{h1}) ]}</h1>
<p class="lede">@{[ esc($fill->($k->{lede})) ]}</p>
</div>
</section>
<section class="wrap section-tight" aria-label="@{[ esc($k->{h1}) ]}">
<ul class="ksa-codes">$cards</ul>
</section>
$shown
$apps
<section class="wrap section-tight ksa-steps" aria-labelledby="ksa-how">
<div class="section-head"><h2 class="h2" id="ksa-how">@{[ esc($k->{how}) ]}</h2></div>
<ol class="steps">$steps</ol>
</section>
<section class="wrap section-tight two-col" aria-labelledby="ksa-faq">
<div><h2 class="h2" id="ksa-faq">@{[ esc($k->{faq}) ]}</h2>@{[ join '', map { '<p class="lede-link"><a href="' . post_url($_, $l) . '">' . icon('calendar') . esc($_->{h1}{$l}) . ' ' . icon('arrow', 'flip') . '</a></p>' } sa_posts() ]}</div>
@{[ faq_html(@qa) ]}
</section>
HTML
    my $i = 0;
    my @list = ((map { [$_->{name}{$l}, brand_url($_, $l)] } @ks), (map { [$_->{name}{$l}, path_for($l, "/$KSA_SP{ $_->{key} }{slug}/")] } (map { @{ $_->{on} } } @cats), @KSA_APPS));   # every code of the page, in its order
    layout(lang => $l, key => '/ksa/', crumbs => [[T($l, 'home'), path_for($l, '/')], [$k->{h1}, $k_url]],   # for Google only: the page itself shows no way to the Egyptian pages
      title => $fill->($k->{title}) . ' | Foodidu', desc => $fill->($k->{desc}), locale => "${l}_SA", lastmod => (sort { $a cmp $b } mdate($KSA_FILE), map { $_->{switched} // () } values %ENDED)[-1],
      body => $body, sa => 1, pagetype => 'CollectionPage', og => "/img/og/ksa-$l.png", about => { '@type' => 'Country', name => $l eq 'ar' ? 'السعودية' : 'Saudi Arabia' },
      ld => [ { '@type' => 'ItemList', name => $k->{h1}, numberOfItems => scalar @list,
        itemListElement => [ map { { '@type' => 'ListItem', position => ++$i, name => $_->[0], url => absu($_->[1]) } } @list ] }, faq_ld(@qa) ]);
  }

  # ---------- one page for each store and bank code of /ksa/ that is not in brands.json (data/ksa-pages.json)
  for my $p (@KSA_SP) {
    my $e = $p->{e}; my $x = $KSP->{text}{$l}; my $name = $p->{short} // $e->{name}{$l}; my $live = $p->{live};
    my $put = sub { my ($s, %v) = @_; $s =~ s/\{(\w+)\}/$v{$1} \/\/ "{$1}"/ge; $s };
    my $o = { %$e, url => $e->{url} ? $e->{url}{$l} : '', category => 'shopping' };
    my $on = fmt_date($l, $e->{checked});
    my $chip = !$live ? '' : $e->{tried} ? '<p class="sp-chip-ok">' . icon('check') . esc($put->($x->{tried}, date => $on)) . '</p>' : '<p class="sp-chip-ok read">' . icon('info') . esc($put->($p->{bank} ? $x->{bank} : $x->{untried}, date => $on)) . '</p>';
    my $url = $p->{bank} ? $e->{source} : $e->{url}{$l};
    my $go = !$live && $p->{bank} ? '' : '<div class="coupon-actions"><a class="btn btn-leaf" href="' . esc($url) . qq{" rel="nofollow noopener" target="_blank" data-track="brand_link_click" data-brand="$e->{key}">} . esc($p->{bank} ? $x->{goBank} : $put->($x->{go}, name => $name)) . ' ' . icon('external') . '</a></div>';
    my $money = sub { sprintf('%.2f', $_[0]) =~ s/\.00$//r };
    my $cart = $p->{cart} && $live ? '<div class="sp-cart"><b>' . esc($x->{cart}) . '</b><p><span>' . esc($x->{before}) . '<s>' . $money->($p->{cart}[0]) . '</s></span>' . icon('arrow', 'flip') . '<span>' . esc($x->{after}) . '<strong>' . $money->($p->{cart}[1]) . ' <small>' . esc($x->{currency}) . '</small></strong></span></p><em>' . esc($put->($x->{saved}, n => $money->($p->{cart}[0] - $p->{cart}[1]))) . '</em></div>' : '';
    my %ic = (ship => 'bag', time => 'calendar', returns => 'shield', pay => 'tag', fees => 'info', where => 'store', card => 'tag', cashback => 'gift', max => 'info', min => 'bag', until => 'calendar', not => 'info');
    my $facts = $p->{bank} && !$live ? '' : '<section aria-labelledby="facts-title"><h2 id="facts-title">' . esc($p->{bank} ? $x->{factsBank} : $x->{facts}) . '</h2><dl class="sp-facts">'
      . join('', map { '<div><dt>' . icon($ic{ $_->{k} } // die "ksa-pages.json: unknown row $_->{k}\n") . esc($x->{k}{ $_->{k} }) . '</dt><dd>' . esc($_->{$l}) . '</dd></div>' } @{ $p->{rows} }) . '</dl><p class="sp-src">' . esc($put->($p->{bank} ? $x->{readBank} : $x->{read}, date => fmt_date($l, $p->{read}))) . '</p></section>';
    my $how = !$live ? '' : "<section aria-labelledby=\"how-title\">$cart<h2 id=\"how-title\">" . esc($x->{how}) . '</h2><ol class="how">' . join('', map { '<li><div><b>' . esc($put->($_->[0], code => $e->{code})) . '</b><span>' . esc($put->($_->[1], code => $e->{code})) . '</span></div></li>' } @{ $p->{steps} ? $p->{steps}{$l} : $x->{steps} }) . '</ol></section>';
    my @qa = !$live ? () : ([esc($put->($x->{q1}, name => $name)), esc($put->($x->{a1}, code => $e->{code}, offer => $e->{offer}{$l}))], map { [esc($_->{q}{$l}), esc($_->{a}{$l})] } @{ $p->{faq} });
    my $title = $live ? $p->{title}{$l} : $put->($x->{overTitle}, name => $name);
    if ($live && $e->{tried} && this_month($e->{checked})) { my $t = "$title (" . month_year($l, $e->{checked}) . ')'; $title = $t if length($t) <= 65 }
    $title .= ' | Foodidu' if length($title) + 10 <= 65;
    my $crumbs = [[$KSA->{text}{$l}{nav}, path_for($l, '/ksa/')], [$name, path_for($l, "/$p->{slug}/")]];
    my $end = $p->{bank} ? add_days($e->{until}, 1) : add_days($e->{checked}, 31);
    layout(lang => $l, key => "/$p->{slug}/", title => $title, desc => $live ? $p->{desc}{$l} : $put->($x->{overDesc}, name => $name), nav => 'codes', sa => 1, locale => "${l}_SA", og => "/img/og/ksa-$l.png", crumbs => $crumbs, ($live ? () : (noindex => 1)),
      about => { '@type' => 'Brand', name => $e->{name}{en}, alternateName => $e->{name}{ar} }, (@qa ? (ld => [ faq_ld(@qa) ]) : ()), lastmod => (sort grep { $_ le $TODAY } mdate($KSP_FILE), $e->{checked}, $end)[-1],
      body => sa_body($l, key => $e->{key}, crumbs => $crumbs, h1 => esc($p->{h1}{$l}), chip => $chip, go => $go, left => $facts, right => $how, about => esc($p->{about}{$l}),
        tickets => ($live ? sa_ticket($o, $l) : '<p class="bp-note">' . icon('info') . '<span><strong>' . esc($x->{over}) . '.</strong> ' . esc($put->($x->{overP}, name => $name)) . '</span></p>'),
        wide => ($live ? sp_tips(esc($x->{tips}), [map { [$_->{icon}, $_->{title}{$l}, $_->{text}{$l}] } @{ $p->{tips} }]) : ''), faqh => $live ? Te($l, 'b_faq', name => $name) : Te($l, 'b_about', name => $name), faq => (@qa ? faq_html(@qa) : ''),
        foot => '<p class="note">' . Te($l, 'b_note', name => $name) . '</p>', ($live ? (bar => $o) : ())));
  }

  # ---------- noon Food in the UAE: the codes and discounts noon Food itself shows (data/noon-food.json)
  {
    my $k = $NF->{text}{$l}; my $n_url = path_for($l, '/noon-food-offers/'); my $go = esc($NF->{url}{$l});
    my $on = fmt_date($l, $NF->{checked});
    my @qa = map { [esc($_->{q}), esc($_->{a})] } grep { my $q = $_; !$q->{code} || grep { $_->{code} eq $q->{code} } @NF_CODES } @{ $k->{qa} };
    my $cards = join '', map {
      my ($x, $y) = map { esc($_) } @{ $_->{badge}{$l} };
      '<li class="ksa-code" style="--k:#FEEE00;--on:#2B2B2B"><p class="ksa-pct"><img src="/img/brands/noon-192.webp" alt="" width="44" height="44" decoding="async"><b dir="ltr">' . $x . '</b> <span>' . $y . '</span></p><div class="ksa-in"><h2>' . esc($_->{title}{$l}) . '</h2><p>' . esc($_->{offer}{$l}) . '</p>'
      . code_btn({ key => 'noon-food', code => $_->{code}, url => $NF->{url}{$l}, category => 'food' }, $l) . '</div></li>'
    } @NF_CODES;
    my $deals = join '', map {
      '<li><b>' . esc($_->{name}) . '</b><span><bdi>' . $_->{off} . '</bdi> ' . esc($_->{max} ? $k->{max} =~ s/\{n\}/$_->{max}/r : $k->{items}) . '</span></li>'
    } @NF_DEALS;
    my $title = @NF_CODES && !$NF_CODES[0]{until} ? $k->{titleCode} =~ s/\{code\}/$NF_CODES[0]{code}/r =~ s/\{off\}/$NF_CODES[0]{badge}{$l}[0]/r : $k->{title};
    my $crumbs = [[T($l, 'home'), path_for($l, '/')], [T($l, 'c_h1'), $codes], [$k->{nav}, $n_url]];
    my $open = qq{<a class="btn btn-ink" href="$go" rel="nofollow noopener" target="_blank">} . esc($k->{open}) . ' ' . icon('external') . '</a>';
    my $body = '<section class="page-hero nf-hero"><div class="wrap">' . crumbs_html($l, $crumbs) . '<h1>' . esc($k->{h1}) . '</h1><p class="lede">' . esc(@NF_CODES ? $k->{lede} : $k->{ledeNone}) . '</p>'
      . (@NF_CODES || @NF_DEALS ? '<p class="nf-seen">' . icon('shield') . esc($k->{seen} =~ s/\{date\}/$on/r) . '</p>' : $open) . '</div></section><div class="scallop" aria-hidden="true"></div>'
      . ($cards ? '<section class="wrap section-tight" aria-label="' . esc($k->{h1}) . '"><ul class="ksa-codes ksa-wide">' . $cards . '</ul></section>' : '')
      . ($deals ? '<section class="wrap section-tight" aria-labelledby="nf-deals"><div class="section-head"><h2 class="h2" id="nf-deals">' . esc($k->{dealsH}) . '</h2><p>' . esc($k->{dealsP} =~ s/\{date\}/$on/r) . '</p></div><ul class="nf-deals">' . $deals . '</ul><p class="nf-open">' . $open . '</p></section>' : '')
      . '<section class="wrap section-tight"><div class="nf-ksa"><h2>' . esc($k->{ksaH}) . '</h2><p>' . esc($k->{ksaP}) . '</p>' . (@KSA ? '<a href="' . path_for($l, '/ksa/') . '">' . esc($k->{ksaL}) . ' ' . icon('arrow', 'flip') . '</a>' : '') . '</div></section>'
      . '<section class="wrap section-tight two-col" aria-labelledby="nf-faq"><div><h2 class="h2" id="nf-faq">' . esc($k->{faq}) . '</h2></div>' . faq_html(@qa) . '</section>';
    layout(lang => $l, key => '/noon-food-offers/', title => "$title | Foodidu", desc => (@NF_CODES && !$NF_CODES[0]{until} ? $k->{descCode} =~ s/\{code\}/$NF_CODES[0]{code}/r =~ s/\{off\}/$NF_CODES[0]{badge}{$l}[0]/r =~ s/\{date\}/$on/r : $k->{desc}), locale => "${l}_AE", lastmod => mdate($NF_FILE), body => $body, nav => 'codes', crumbs => $crumbs,
      pagetype => 'CollectionPage', og => "/img/og/noon-$l.png", about => { '@type' => 'Brand', name => 'noon Food' }, ld => [ faq_ld(@qa) ]);
  }

  # ---------- code finder: the visitor pastes a product link and sees that store's codes (static/js/code-finder.js, all in the browser).
  # amazon.eg policy: "All Special Links must be accessed directly from your Site", so an Amazon link only ever exists as a button on this
  # page, with no copy button; and no reward for using it. Its social post links to this page (#amazon.eg/dp/ASIN), never to Amazon.
  # Low-priority brands are left out, as everywhere we suggest a code.
  {
    my @sb = grep { ($_->{priority} // '') ne 'low' && store_hosts($_) } @BRANDS;
    my %cft = map { ($_ => T($l, "cf_js_$_")) } qw(bad none all short other noasin open copy copied found aff ref post pname pname_ph fb ig copy_post post_note
      h_name h_code h_plain code offer link amz how more more_ig amz_ig amz_disc tag_code tag_deal);
    # the ready social post: no code or offer for Amazon (SAVE10 runs one week a month), and no post at all for a store
    # whose program bans posting its code on social media ("noSocial" in brands.json, like noon Egypt's Boostiny terms)
    my @stores = map { my $b = $_; my $amz = $b->{key} eq ($PICKS->{brand} // '');
      (my $tg = $b->{name}{$l}) =~ s/[\x{064B}-\x{0652}\x{0640}]//g;   # hashtags break on Arabic diacritics
      $tg =~ s/[^\p{L}\p{N}]+/$l eq 'ar' ? '_' : ''/ge; $tg =~ s/^_+|_+$//g;
      {
      k => $b->{key}, n => $b->{name}{$l}, m => [ map { [ split m{(?=/)}, $_, 2 ] } store_hosts($b) ],
      ($b->{refParam} ? (ref => $b->{refParam}, code => $b->{code}) : ()), ($amz ? (amazon => 1) : ()),
      ($b->{noSocial} ? (nocap => 1) : (c => ($amz || $b->{noCode} ? '' : $b->{code} // ''), o => ($amz ? '' : $b->{offer}{$l} // ''), p => absu(brand_url($b, $l)), tg => $tg)) } } @sb;
    my $tpls = join '', map { my $b = $_; qq{<template id="cf-s-$b->{key}"><ul class="ticket-list post-codes">} . join('', map { ticket_li($_, $l) } offers_of($b)) . '</ul></template>' } @sb;
    my $logos = join '', map { '<li><a href="' . brand_url($_, $l) . '"><span class="logo-tile">' . logo_img($_, $l, 42) . '</span><b>' . esc($_->{name}{$l}) . '</b></a></li>' } @sb;
    my @qa = map { [T($l, "cf_q$_"), T($l, "cf_a$_")] } 1 .. 4;
    my $url = path_for($l, '/code-finder/');
    my $crumbs = [[T($l, 'home'), path_for($l, '/')], [T($l, 'cf_nav'), $url]];
    my $steps = join '', map { "<li><div><b>" . T($l, "cf_s$_") . '</b><span>' . T($l, "cf_s${_}p") . '</span></div></li>' } 1 .. 3;
    my $body = <<"HTML";
<section class="page-hero">
<div class="wrap">
@{[ crumbs_html($l, $crumbs) ]}
<h1>@{[ T($l, 'cf_h1') ]}</h1>
<p class="lede">@{[ T($l, 'cf_lede') ]}</p>
<form class="cf-form" id="cf-form" novalidate>
<label class="sr-only" for="cf-url">@{[ T($l, 'cf_label') ]}</label>
<input id="cf-url" type="text" dir="ltr" inputmode="url" autocapitalize="off" autocomplete="off" spellcheck="false" maxlength="2000" placeholder="https://www.amazon.eg/dp/...">
<button class="btn btn-ink" type="submit">@{[ T($l, 'cf_go') ]}</button>
</form>
<p class="cf-private">@{[ icon('shield') ]}<span>@{[ T($l, 'cf_private') ]}</span></p>
</div>
</section>
<div class="scallop" aria-hidden="true"></div>
<section class="wrap section-tight cf-out" id="cf-out" aria-live="polite" hidden></section>
<section class="wrap section-tight" aria-labelledby="cf-how-title">
<div class="section-head"><h2 class="h2" id="cf-how-title">@{[ T($l, 'cf_how') ]}</h2></div>
<ol class="how">$steps</ol>
</section>
<section class="wrap section-tight" aria-labelledby="cf-stores-title">
<div class="section-head"><h2 class="h2" id="cf-stores-title">@{[ T($l, 'cf_stores') ]}</h2></div>
<ul class="cf-stores">$logos</ul>
</section>
@{[ wa_cta($l) ]}
@{[ band($l) ]}
<section class="wrap section-tight two-col" aria-labelledby="cf-faq-title">
<div><p class="eyebrow">@{[ T($l, 'faq_eyebrow') ]}</p><h2 class="h2" id="cf-faq-title">@{[ T($l, 'faq_title') ]}</h2></div>
@{[ faq_html(@qa) ]}
</section>
$tpls
HTML
    layout(lang => $l, key => '/code-finder/', title => T($l, 'cf_title'), desc => T($l, 'cf_desc'), body => $body, crumbs => $crumbs, og => "/img/og/codes-$l.png",
      fd => { cf => { stores => \@stores, tag => $PICKS->{tag}, store => $PICKS->{store}, all => path_for($l, '/promo-codes/'), self => absu($url), t => \%cft } }, scripts => [asset('/js/code-finder.js')],
      ld => [ { '@type' => 'WebApplication', name => T($l, 'cf_nav'), url => absu($url), description => T($l, 'cf_desc'), applicationCategory => 'ShoppingApplication', operatingSystem => 'Any',
        browserRequirements => 'Requires JavaScript', isAccessibleForFree => JSON::PP::true, offers => { '@type' => 'Offer', price => '0', priceCurrency => 'EGP' } }, faq_ld(@qa) ]);
  }

  # ---------- blog: every article at /blog/<slug>/ (a draft is built too, for review, but noindex and linked from nowhere)
  for my $p (@POSTS) {
    my $draft = ($p->{status} // '') ne 'published';
    my $st = { links => 0, sa => @KSA && ($p->{region} // '') eq 'gcc' };
    my ($art, $toc) = md_html($p->{body}{$l}, $l, $st);
    my @pb = grep { !$_->{ended} } map { md_brand($_) } @{ $p->{brands} // [] };
    my @qa = map { [esc($_->{q}{$l}), md_inline($_->{a}{$l}, $l, { links => 0, sa => $st->{sa} })] } @{ $p->{faq} // [] };
    unless ($draft) {   # quality gate: a thin or unlinked article never goes live
      my $w = md_words($p->{body}{$l});
      my @bad = (
        ($w < $BLOG_MIN{words} ? "$w words (needs $BLOG_MIN{words})" : ()),
        (@$toc < $BLOG_MIN{sections} ? scalar(@$toc) . " sections (needs $BLOG_MIN{sections} ## headings)" : ()),
        ($st->{links} < $BLOG_MIN{links} ? "$st->{links} links to code pages (needs $BLOG_MIN{links})" : ()),
        ($p->{published} ? () : 'no published date'),
      );
      die "blog \"$p->{slug}\" ($l) can't be published yet: " . join('; ', @bad) . "\n" if @bad;
      warn "blog \"$p->{slug}\": its season ended on $p->{seasonEnd}, update it for the next one\n" if $l eq 'en' && $p->{seasonEnd} && $TODAY gt $p->{seasonEnd};
    }
    my $purl = post_url($p, $l);
    my $sa = @KSA && ($p->{region} // '') eq 'gcc';   # with the Saudi header and footer (sa_chrome)
    my $crumbs = $sa ? [[$KSA->{text}{$l}{nav}, path_for($l, '/ksa/')], [$p->{h1}{$l}, $purl]]
      : [[T($l, 'home'), path_for($l, '/')], (@PUB ? [T($l, 'blog_h1'), path_for($l, '/blog/')] : ()), [$p->{h1}{$l}, $purl]];
    my $upd = $p->{updated} && $p->{published} && $p->{updated} gt $p->{published} ? $p->{updated} : '';
    my $meta = '<p class="post-meta"><span>' . T($l, 'blog_by') . '</span>'
      . ($p->{published} ? '<span>' . icon('calendar') . T($l, 'blog_pub', date => fmt_date($l, $p->{published})) . '</span>' : '')
      . ($upd ? '<span>' . T($l, 'blog_upd', date => fmt_date($l, $upd)) . '</span>' : '') . '</p>';
    my $notes = ($draft ? '<p class="note post-note">' . T($l, 'blog_draft') . '</p>' : '')
      . ($p->{seasonEnd} && $TODAY gt $p->{seasonEnd} ? '<p class="note post-note">' . T($l, 'blog_ended', date => fmt_date($l, $p->{seasonEnd})) . '</p>' : '');
    my $tocnav = @$toc >= 3 ? '<nav class="post-toc" aria-label="' . T($l, 'blog_toc') . '"><p><b>' . T($l, 'blog_toc') . '</b></p><ol>'
      . join('', map { qq{<li><a href="#$_->[0]">} . ($_->[1] =~ s/<[^>]+>//gr) . '</a></li>' } @$toc) . '</ol></nav>' : '';
    my $faq = @qa ? qq{<section class="post-faq" aria-labelledby="pfaq-title"><h2 id="pfaq-title">} . T($l, 'faq_eyebrow') . '</h2>' . faq_html(@qa) . '</section>' : '';
    my $side = @pb ? '<div class="side-card"><h2>' . T($l, 'blog_codes') . '</h2><ul class="side-list">' . join('', map {
      my $b = $_; my ($k) = $sa ? grep { $_->{key} eq $b->{key} } @KSA : ();   # a Saudi article: the Saudi wording, and /ksa/ in place of a page with the Egyptian menu
      '<li><a href="' . ($sa && !sa_brand($k // $b) ? path_for($l, '/ksa/') : brand_url($k // $b, $l)) . '"><span class="logo-tile">' . logo_img($b, $l, 42) . '</span><span><b>' . esc($b->{name}{$l}) . '</b><small>' . esc(($k // $b)->{offer}{$l}) . '</small></span></a></li>'
    } @pb) . '</ul></div>' : '';
    my $body = <<"HTML";
<section class="page-hero">
<div class="wrap">
@{[ crumbs_html($l, $crumbs) ]}
<h1>@{[ esc($p->{h1}{$l}) ]}</h1>
<p class="lede">@{[ esc($p->{lede}{$l}) ]}</p>
$meta
</div>
</section>
<div class="scallop" aria-hidden="true"></div>
<div class="wrap brand-body post-body">
<article class="prose post">
$notes$tocnav
$art
$faq
</article>
<aside class="side">
$side
@{[ $sa ? '' : wa_cta($l, 1) ]}
</aside>
</div>
@{[ $PL && ($p->{region} // '') ne 'gcc' ? guide_more($l, T($l, 'gm_out'), T($l, 'gm_sub', date => fmt_date($l, $PL->{updated})), guide_areas($l, 8)) : '' ]}
@{[ $sa ? '' : band($l) ]}
HTML
    my $t = $p->{seo}{$l}{title};
    layout(lang => $l, key => "/blog/$p->{slug}/", title => (length($t) + 10 <= 65 ? "$t | Foodidu" : $t), desc => $p->{seo}{$l}{description},
      body => $body, nav => 'blog', sa => $sa, crumbs => $crumbs, noindex => $draft, og => "/img/og/codes-$l.png", lastmod => ($upd || $p->{published} || $TODAY),
      ld => [ { '@type' => 'BlogPosting', headline => $p->{h1}{$l}, description => $p->{seo}{$l}{description}, inLanguage => $l,
        ($p->{published} ? (datePublished => $p->{published}, dateModified => ($upd || $p->{published})) : ()),
        author => { '@type' => 'Organization', name => T($l, 'blog_author'), url => "$SITE/" }, publisher => { '@id' => "$SITE/#org" },
        mainEntityOfPage => { '@id' => absu($purl) . '#webpage' }, image => absu("/img/og/codes-$l.png") }, (@qa ? faq_ld(@qa) : ()) ]);
  }

  # ---------- blog index: once an article is published
  if (@PUB) {
    my $burl = path_for($l, '/blog/');
    my $crumbs = [[T($l, 'home'), path_for($l, '/')], [T($l, 'blog_h1'), $burl]];
    my $cards = join '', map {
      '<li class="post-card"><h2><a href="' . post_url($_, $l) . '">' . esc($_->{h1}{$l}) . '</a></h2><p>' . esc($_->{lede}{$l}) . '</p>'
      . '<p class="post-meta"><span>' . icon('calendar') . T($l, 'blog_pub', date => fmt_date($l, $_->{published})) . '</span></p></li>'
    } @PUB;
    my $body = <<"HTML";
<section class="page-hero">
<div class="wrap">
@{[ crumbs_html($l, $crumbs) ]}
<h1>@{[ T($l, 'blog_h1') ]}</h1>
<p class="lede">@{[ T($l, 'blog_lede') ]}</p>
</div>
</section>
<div class="scallop" aria-hidden="true"></div>
<section class="wrap section-tight"><ul class="post-list">$cards</ul></section>
@{[ $PL ? guide_more($l, T($l, 'gm_out'), T($l, 'gm_sub', date => fmt_date($l, $PL->{updated})), guide_areas($l, 8)) : '' ]}
@{[ wa_cta($l) ]}
@{[ band($l) ]}
HTML
    my $i = 0;
    layout(lang => $l, key => '/blog/', title => T($l, 'blog_title') . ' | Foodidu', desc => T($l, 'blog_desc'), body => $body, nav => 'blog', crumbs => $crumbs,
      pagetype => 'CollectionPage', og => "/img/og/codes-$l.png", lastmod => (sort map { $_->{updated} // $_->{published} } @PUB)[-1],
      ld => [ { '@type' => 'ItemList', name => T($l, 'blog_h1'), numberOfItems => scalar @PUB,
        itemListElement => [ map { { '@type' => 'ListItem', position => ++$i, name => $_->{h1}{$l}, url => absu(post_url($_, $l)) } } @PUB ] } ]);
  }

  # ---------- offers collected from the internet: /offers/, one page per kind of food, and the bank cards
  if ($OF) {
    my $hub = path_for($l, '/offers/');
    my $root = [[T($l, 'home'), path_for($l, '/')], [T($l, 'of_h1'), $hub]];
    my $date = fmt_date($l, $OF->{lastChecked});
    my $hero = sub { my ($crumbs, $h1, $lede, $search) = @_;
      '<section class="page-hero of-hero"><div class="wrap">' . season_didu() . crumbs_html($l, $crumbs) . "<h1>$h1</h1><p class=\"lede\">$lede</p>" . ($search // '') . "<p class=\"checked\">" . icon('shield') . T($l, 'of_checked', date => $date) . '</p></div></section><div class="scallop" aria-hidden="true"></div>' };
    my $head = sub { my ($id, $t, $sub, $btn) = @_; qq{<div class="section-head"><div><h2 class="h2" id="$id">$t</h2>} . ($sub ? qq{<p class="section-sub">$sub</p>} : '') . '</div>' . ($btn // '') . '</div>' };
    my $note = '<p class="ofr-note">' . icon('info') . '<span>' . T($l, 'of_buy_note') . '</span></p>';
    my $og = "/img/og/codes-$l.png";
    my $page = sub { my (%p) = @_; my $t = $p{title};
      layout(lang => $l, key => $p{key}, title => (length($t) + 10 <= 65 ? "$t | Foodidu" : $t), desc => $p{desc}, body => $p{body}, nav => 'offers', crumbs => $p{crumbs}, pagetype => 'CollectionPage', og => $og, lastmod => $OF_DATE, ld => $p{ld} // [], hold => $p{hold}, fd => $p{fd} // {}) };
    my @cp = @{ $OF->{coupons} };
    my @bi = map { @{ $_->{items} } } @{ $OF->{banks} };

    # the guide: the areas the offers are in
    my $garea = sub { $PL ? guide_more($l, T($l, 'gm_area'), T($l, 'gm_sub', date => fmt_date($l, $PL->{updated})), map { [$_, $_->{main}] } grep { $_ } (map { $GAREA{$_} } qw(fifth-settlement nasr-city heliopolis maadi sheikh-zayed 6th-of-october dokki mohandessin zamalek haram faisal)), $GSCOPE{'/best/alexandria/'}) : '' };

    # the hub
    my %v = (n => noffers($l, of_all_n()), max => of_max(@cp, @bi));
    my @qa = map { [T($l, "of_q$_"), T($l, "of_a$_", date => $date)] } 1 .. 3;
    my $cats = of_cats($l);
    $cats .= '<a class="cat" href="' . path_for($l, '/offers/bank-cards/') . '"><span class="ic">' . icon('shield') . '</span><span><b>' . T($l, 'of_bank_h1') . '</b><small>' . noffers($l, scalar @bi) . '</small></span>' . icon('arrow', 'go flip') . '</a>' if @bi;
    # what the site search found among the offers (/offers/?q=...): site.js fills the list from the search file
    my $found = qq{<section class="wrap section-tight" id="offer-results" aria-labelledby="of-r" hidden>} . $head->('of-r', T($l, 'of_res') . ': <bdi></bdi>')
      . '<ul class="ofr-list"></ul><p class="empty" hidden>' . T($l, 'of_res_none') . '</p><template><li class="ofr"><span class="ofr-pct">' . T($l, 'of_save', p => '') . '</span><h3 dir="auto"></h3><p class="ofr-what" dir="auto"></p><a class="btn btn-line">' . T($l, 'of_res_go') . '</a></li></template></section>';
    my $body = $hero->($root, T($l, 'of_h1'), T($l, 'of_lede', %v), search_form($l, 1)) . $found
      # the offers themselves come first, to catch the eye (the owner's choice, December 2026); the kinds of food after them
      . (@cp ? '<section class="wrap section-tight" aria-labelledby="of-t">' . $head->('of-t', T($l, 'of_top'), T($l, 'of_top_sub')) . of_rows($l, 'h3', [of_top(12)], photo => 1) . $note . '</section>' : '')
      . '<section class="wrap section-tight" aria-labelledby="of-k">' . $head->('of-k', T($l, 'of_kinds')) . "<div class=\"cats\">$cats</div></section>"
      . (@{ $OF->{instagram} } ? '<section class="wrap section-tight" aria-labelledby="of-i">' . $head->('of-i', T($l, 'of_ig'), T($l, 'of_ig_sub')) . '<ul class="ofc-list">' . join('', map { of_ig_row($_, $l, 'h3') } @{ $OF->{instagram} }) . of_add($l, scalar @{ $OF->{instagram} }) . '</ul></section>' : '')
      . (@{ $OF->{events} } ? '<section class="wrap section-tight" aria-labelledby="of-n">' . $head->('of-n', T($l, 'of_ny'), T($l, 'of_ny_sub')) . '<ul class="ofr-list ofr-three">' . join('', map { my $e = $_;
          qq{<li class="ofr" data-until="$e->{date}"><h3 dir="auto">} . esc($e->{name}{$l}) . '</h3><p class="ofr-what">' . esc($e->{title}{$l}) . '</p><p class="ofr-price"><b>' . fmt_n($e->{price}) . '</b> ' . T($l, 'egp') . ' ' . T($l, 'of_person') . '</p><p class="ofr-meta"><span>' . icon('calendar') . fmt_date($l, $e->{date}) . '</span></p><a class="ofr-src" href="' . esc($e->{url}) . '" rel="nofollow noopener" target="_blank" data-track="offer_source_click">' . T($l, 'of_details') . ' ' . icon('external') . '</a></li>' } @{ $OF->{events} }) . '</ul></section>' : '')
      . '<section class="wrap section-tight" aria-labelledby="of-d">' . $head->('of-d', T($l, 'of_direct'), T($l, 'of_direct_sub'), '<a class="btn btn-ink" href="' . path_for($l, '/day-deals/') . '">' . T($l, 'dd_all') . ' ' . icon('arrow', 'flip') . '</a>') . '<ul class="brand-cards row' . (@RESTS + @{ $OF->{direct} }) . '">' . join('', map { rest_card($_, $l) } @RESTS) . join('', map { direct_card($_, $l) } @{ $OF->{direct} }) . '</ul></section>'
      . $garea->() . wa_cta($l) . '<section class="wrap section-tight two-col" aria-labelledby="of-f"><div><p class="eyebrow">' . T($l, 'faq_eyebrow') . '</p><h2 class="h2" id="of-f">' . T($l, 'faq_title') . '</h2></div>' . faq_html(@qa) . '</section>';
    $page->(key => '/offers/', title => T($l, 'of_title'), desc => strip_tags(T($l, 'of_desc', %v)), body => $body, crumbs => $root, ld => [ faq_ld(@qa) ], fd => { brands => search_index($l) });

    # one page per kind of food; a kind with nothing left keeps its address, out of Google until it has offers again
    for my $c (@OFCATS) {
      my @o = grep { $_->{cat} eq $c } @cp;
      my $cn = $OFCAT{$c}{$l};
      my %cv = (n => noffers($l, scalar @o), max => of_max(@o), cat => $cn);
      my %in; $in{$_}++ for map { @{ $_->{areas} } } @o;
      my $chips = qq{<button type="button" class="chip" data-filter="region" data-value="all" aria-pressed="true">} . T($l, 'of_all_areas') . ' <span class="n">' . @o . '</span></button>'
        . join('', map { qq{<button type="button" class="chip" data-filter="region" data-value="$_->[0]" aria-pressed="false">} . esc($_->[$l eq 'ar' ? 2 : 1]) . qq{ <span class="n">$in{$_->[0]}</span></button>} } grep { $in{ $_->[0] } } @OFAREAS);
      my $t = Te($l, 'of_cat_title', cat => $l eq 'en' ? ucfirst $cn : $cn);
      my $crumbs = [@$root, [$cn, of_cat_url($c, $l)]];
      my $cb = $hero->($crumbs, $t, @o ? T($l, 'of_cat_lede', %cv) : T($l, 'of_empty'));
      $cb .= '<section class="wrap section-tight"><div class="filters ofr-areas" role="group" aria-label="' . T($l, 'of_areas') . qq{">$chips</div>$note} . of_rows($l, 'h2', \@o, attr => ' data-filterable') . '<p class="empty" data-empty hidden>' . T($l, 'of_none_area') . '</p></section>' if @o;
      $cb .= '<section class="wrap section-tight" aria-labelledby="of-o">' . $head->('of-o', T($l, 'of_kinds')) . '<div class="cats">' . of_cats($l, $c) . '</div></section>'
        . ($PL ? guide_more($l, T($l, 'gm_kind', cat => esc($cn)), T($l, 'gm_sub', date => fmt_date($l, $PL->{updated})), guide_food($OFGUIDE{$c}, '/best/', '/best/cairo/', '/best/alexandria/')) : '') . wa_cta($l);
      $page->(key => "/offers/$OFCAT{$c}{slug}/", title => T($l, 'of_cat_title', cat => $cn), desc => T($l, 'of_cat_desc', %cv, ($l eq 'en' ? (cat => lcfirst $cn) : ())), body => $cb, crumbs => $crumbs, hold => !@o);
    }

    # bank cards
    my %bv = (max => of_max(@bi));
    my $crumbs = [@$root, [T($l, 'of_bank_h1'), path_for($l, '/offers/bank-cards/')]];
    my $bb = $hero->($crumbs, T($l, 'of_bank_h1'), @bi ? T($l, 'of_bank_lede', %bv) : T($l, 'of_empty'))
      . '<div class="wrap section-tight">' . join('', map { my $b = $_; qq{<section class="group" aria-labelledby="b-$b->{key}"><div class="group-head"><h2 id="b-$b->{key}">} . esc($b->{name}{$l}) . '</h2><span class="n">' . noffers($l, scalar @{ $b->{items} }) . '</span></div><p class="ofr-note">' . icon('info') . '<span>' . esc($b->{note}{$l}) . '</span></p><ul class="ofr-list">'
        . join('', map { of_card_row($_, $l, 'h3', $b->{url}, T($l, $_->{check} ? 'dd_source' : 'of_source')) } @{ $b->{items} }) . '</ul></section>' } @{ $OF->{banks} }) . '</div>'
      . '<section class="wrap section-tight" aria-labelledby="of-o">' . $head->('of-o', T($l, 'of_kinds')) . '<div class="cats">' . of_cats($l) . '</div></section>' . $garea->() . wa_cta($l);
    $page->(key => '/offers/bank-cards/', title => T($l, 'of_bank_title'), desc => T($l, 'of_bank_desc', %bv), body => $bb, crumbs => $crumbs, hold => !@bi);
  }

  # ---------- day deals page
  if (@DDEALS) {
    my %photos;   # used so far on the page
    my $groups = join '', map {
      my $day = $_;
      my @ds = grep { my $d = $_; grep { $_ eq $day } @{ $d->{days} } } @DDEALS;
      @ds ? qq{<section class="group" id="$day" aria-labelledby="g-$day" style="--n:} . (@ds > 3 ? 3 : scalar @ds) . qq{"><div class="group-head"><span class="ic">} . icon('calendar') . qq{</span><h2 id="g-$day">} . T($l, 'dd_day_h2', day => $DAYN{$l}{$day}) . '</h2></div>' . dday_list($l, \%photos, @ds) . '</section>' : '';
    } @DAYS;
    my @qa = dd_qa($l, @DDEALS);
    my ($first) = ((grep { $_->{featured} } @DDEALS), $DDEALS[0]);   # the deal named in the page title
    my %fv = (brand => dd_name($first, $l), day => dd_when($first, $l));
    my $tbase = T($l, 'dd_page_title', %fv);
    my $crumbs = [[T($l, 'home'), path_for($l, '/')], [T($l, 'dd_h1'), path_for($l, '/day-deals/')]];
    my $social = join '', map { qq{<a class="btn btn-line" href="$_->[2]" rel="noopener" target="_blank">} . icon($_->[0]) . " $_->[1]</a>" } grep { $_->[0] =~ /^(?:facebook|instagram)$/ } @SOCIAL;
    my $body = <<"HTML";
<section class="page-hero dd-hero">
<div class="wrap">@{[ season_didu() ]}
@{[ crumbs_html($l, $crumbs) ]}
<h1>@{[ T($l, 'dd_h1') ]}</h1>
<p class="lede">@{[ T($l, 'dd_lede') ]}</p>
</div>
</section>
<div class="scallop" aria-hidden="true"></div>
<section class="wrap section-tight">
<div class="dd-days">$groups</div>
<p class="ofc-note">@{[ T($l, 'of_ph_note') ]}</p>
<p class="note">@{[ T($l, 'dd_note') ]}</p>
<div class="dd-know"><div><h2>@{[ T($l, 'dd_know') ]}</h2><p>@{[ T($l, 'dd_know_p') ]}</p></div><div class="dd-know-links">$social</div></div>
</section>
@{[ wa_cta($l) ]}
<section class="wrap section-tight two-col" aria-labelledby="ddfaq-title">
<div><p class="eyebrow">@{[ T($l, 'faq_eyebrow') ]}</p><h2 class="h2" id="ddfaq-title">@{[ T($l, 'faq_title') ]}</h2></div>
@{[ faq_html(@qa) ]}
</section>
HTML
    layout(lang => $l, key => '/day-deals/', title => (length($tbase) + 10 <= 65 ? "$tbase | Foodidu" : $tbase), desc => T($l, 'dd_page_desc', %fv),
      body => $body, nav => 'daydeals', crumbs => $crumbs, pagetype => 'CollectionPage', og => "/img/og/day-deals-$l.png",
      ld => [ faq_ld(@qa) ], lastmod => $DD_DATE);
  }

  # ---------- restaurant offer pages
  for my $r (@RESTS) {
    my $name = $r->{name}{$l};
    my $en = esc($name);
    my $url = rest_url($r, $l);
    my @os = @{ $r->{offers} };
    my $min = fmt_n(rest_min($r));
    my $cheap = (sort { $a->{price} <=> $b->{price} } @os)[0];
    my $is_fresh = fresh($r->{lastChecked});
    my $tbase = $r->{seo}{$l}{title} . ($is_fresh && this_month($r->{lastChecked}) ? ' (' . month_year($l, $r->{lastChecked}) . ')' : '');
    # priceSource "facebook": the prices come from the restaurant's official Facebook post (menu = that post), not a menu page.
    # branches [{name, place, phone}]: orders are by phone only, one call button per branch instead of the order button.
    my $fb = ($r->{priceSource} // '') eq 'facebook';
    my @br = @{ $r->{branches} // [] };
    my $branches = sub { my $bdi = shift; and_list($l, map { T($l, 'ro_branch', branch => esc($_->{name}{$l}), place => esc($_->{place}{$l}), phone => ($bdi ? "<bdi>$_->{phone}</bdi>" : $_->{phone})) } @br) };
    my $checked = $r->{lastChecked} ? '<p class="checked">' . icon('shield') . T($l, $fb ? 'ro_checked_fb' : 'ro_checked', name => $en, date => fmt_date($l, $r->{lastChecked})) . '</p>' : '';
    $checked .= '<p class="checked">' . icon('calendar') . T($l, 'ro_valid', date => fmt_date($l, $r->{validUntil})) . '</p>' if $r->{validUntil};
    my $menu = esc($r->{menu}{$l} // $r->{website});
    my $actions = @br
      ? '<div class="coupon-actions">' . join('', map { my $b = $br[$_]; qq{<a class="btn } . ($_ ? 'btn-line' : 'btn-leaf') . qq{" href="tel:$b->{phone}" data-track="restaurant_call_click" data-brand="$r->{key}">} . icon('phone') . ' ' . T($l, 'ro_call_branch', branch => esc($b->{name}{$l}), phone => "<bdi>$b->{phone}</bdi>") . '</a>' } 0 .. $#br) . '</div>'
      : qq{<div class="coupon-actions"><a class="btn btn-leaf" href="$menu" rel="nofollow noopener" target="_blank" data-track="restaurant_order_click" data-brand="$r->{key}">} . T($l, 'ro_order', name => $en) . ' ' . icon('external') . '</a>'
      . ($r->{phone} ? qq{<a class="btn btn-line" href="tel:$r->{phone}" data-track="restaurant_call_click" data-brand="$r->{key}">} . icon('phone') . ' ' . T($l, 'ro_call', phone => "<bdi>$r->{phone}</bdi>") . '</a>' : '') . '</div>';
    my $list = join($l eq 'ar' ? '، ' : ', ', map { esc(oname($_, $l)) . ' (' . fmt_n($_->{price}) . ' ' . T($l, 'egp') . ')' } @os);
    my @qa = (
      [Te($l, 'ro_q1', name => $name), T($l, $fb ? 'ro_a1_fb' : 'ro_a1', name => $en, count => noffers($l, scalar @os), list => $list)],
      [Te($l, 'ro_q2', name => $name), T($l, 'ro_a2', offer => esc(oname($cheap, $l)), price => fmt_n($cheap->{price}), items => esc($cheap->{items}{$l}))],
      [Te($l, 'ro_q3', name => $name), @br ? T($l, 'ro_a3_br', name => $en, branches => $branches->(0)) : T($l, 'ro_a3', name => $en, phone => $r->{phone} // '')],
      [T($l, 'ro_q4'), T($l, $fb ? 'ro_a4_fb' : 'ro_a4', name => $en, date => fmt_date($l, $r->{lastChecked} // $RO_DATE))],
    );
    my @steps = @br
      ? ([T($l, 'ro_bs1'), T($l, 'ro_bs1p', branches => $branches->(1))], [T($l, 'ro_bs2'), T($l, 'ro_bs2p')], [T($l, 'ro_bs3'), T($l, 'ro_bs3p')])
      : ([Te($l, 'ro_s1', name => $name), T($l, 'ro_s1p')], [T($l, 'ro_s2'), T($l, 'ro_s2p')], [T($l, 'ro_s3'), T($l, 'ro_s3p', phone => qq{<bdi>$r->{phone}</bdi>})]);
    my $steps = join "\n", map { "<li><div><b>$_->[0]</b><span>$_->[1]</span></div></li>" } @steps;
    my $src = $fb ? T($l, 'ro_src_fb', name => $en, url => $menu) : Te($l, 'ro_src', name => $name);
    my $crumbs = [[T($l, 'home'), path_for($l, '/')], [T($l, 'ro_h1', name => $name), $url]];
    my $cards = join '', map { '<li>' . moffer_card($_, $l, 'h3') . '</li>' } @os;
    my @rcodes = (grep { $_->{category} eq 'restaurants' && ($_->{priority} // '') ne 'low' } @BRANDS)[0 .. 3];
    my $more = join '', (map { rest_card($_, $l) } grep { $_ ne $r } @RESTS), (map { brand_card($_, $l) } grep { defined } @rcodes);
    my $i = 0;
    my $body = <<"HTML";
<section class="page-hero">
<div class="wrap">
@{[ crumbs_html($l, $crumbs) ]}
<div class="brand-id"><span class="logo-tile">@{[ rest_logo($r, $l, 88) ]}</span><div class="pill-row"><span class="pill">@{[ icon($CATICON{$r->{category}} // 'fork') ]}@{[ esc($CATN{$r->{category}}{$l}) ]}</span><span class="pill">@{[ icon('pin') ]}@{[ region_label($r, $l) ]}</span></div></div>
<h1>@{[ Te($l, 'ro_h1', name => $name) ]}</h1>
<p class="lede">@{[ T($l, 'ro_lede', count => noffers($l, scalar @os), min => $min, max => rest_max_save($r)) ]}</p>
$checked
$actions
</div>
</section>
<div class="scallop" aria-hidden="true"></div>
<section class="wrap section-tight" aria-labelledby="ro-list-title">
<h2 class="sr-only" id="ro-list-title">@{[ Te($l, 'ro_all', name => $name) ]}</h2>
<ul class="moffer-list all">$cards</ul>
<p class="note">$src</p>
</section>
<div class="wrap brand-body ro-body">
<article class="prose">
<section aria-labelledby="how-title"><h2 id="how-title">@{[ Te($l, 'ro_how', name => $name) ]}</h2>
<ol class="how">
$steps
</ol></section>
<section aria-labelledby="about-title"><h2 id="about-title">@{[ Te($l, 'b_about', name => $name) ]}</h2><p>@{[ esc($r->{about}{$l}) ]}</p></section>
<section aria-labelledby="faq-title"><h2 id="faq-title">@{[ T($l, 'faq_title') ]}</h2>@{[ faq_html(@qa) ]}</section>
</article>
</div>
<section class="wrap section-tight" aria-labelledby="more-title">
<div class="section-head"><h2 class="h2" id="more-title">@{[ T($l, 'ro_more') ]}</h2></div>
<ul class="brand-cards">$more</ul>
</section>
@{[ guide_for($l, $r->{key}, 1) ]}
@{[ wa_cta($l) ]}
@{[ band($l) ]}
HTML
    layout(lang => $l, key => "/$r->{slug}/", title => (length($tbase) + 10 <= 65 ? "$tbase | Foodidu" : $tbase), desc => $r->{seo}{$l}{description},
      body => $body, crumbs => $crumbs, og => "/img/og/$r->{key}-$l.png",
      about => { '@type' => 'Restaurant', name => $r->{name}{en}, alternateName => $r->{name}{ar}, url => $r->{website}, ($r->{phone} ? (telephone => $r->{phone}) : ()), servesCuisine => $r->{cuisine} // [] },
      ld => [ faq_ld(@qa), { '@type' => 'ItemList', name => T($l, 'ro_h1', name => $name), numberOfItems => scalar @os,
        itemListElement => [ map { { '@type' => 'ListItem', position => ++$i, item => { '@type' => 'Offer', name => oname($_, $l), description => $_->{items}{$l}, price => $_->{price}, priceCurrency => 'EGP', ($r->{validUntil} ? (priceValidUntil => $r->{validUntil}) : ()), url => $r->{menu}{$l} // $r->{website} } } } @os ] } ],
      lastmod => (sort grep { $_ } $r->{lastChecked}, $RO_DATES{"$r->{key}/$l"} // $RO_DATE)[-1]);
  }

  # ---------- brand pages
  for my $b (@BRANDS, (map { $ENDED{$_} } sort keys %ENDED), @KSA_PAGES) {
    my $over = $b->{ended};   # no code now: the page says so, with the store's links and codes that work in the same countries
    my $name = $b->{name}{$l};
    my $en = esc($name);
    my $url = brand_url($b, $l);
    my $where = esc($b->{where}{$l});
    my $offer = esc($b->{offer}{$l});
    my $terms = esc($b->{terms}{$l});
    my $code = esc($b->{code});
    my @offers = offers_of($b);
    my ($ks) = sa_brand($b) && !$b->{links} ? grep { $_->{key} eq $b->{key} } @KSA : ();   # a Saudi page's buttons open the Saudi store
    my $shop = $ks && $ks->{url} ? (ref $ks->{url} ? $ks->{url}{$l} : $ks->{url}) : $b->{url};
    @offers = map { +{ %$_, url => $shop } } @offers if $ks;
    my $multi = @offers > 1;
    my @coded = grep { !$_->{noCode} } @offers;   # an extra offer can apply by itself, with no code
    my $mixed = @coded && @coded < @offers;
    my $nn = sub { $mixed ? noffers(@_) : ncodes(@_) };
    my $strong = sub { '<strong dir="ltr">' . esc($_[0]{code}) . '</strong>' };
    my $codes_or = join($l eq 'ar' ? ' أو ' : ' or ', map { $strong->($_) } @coded);
    my $is_fresh = !$over && fresh($b->{lastVerified});
    my $tbase = $b->{seo}{$l}{title} . ($is_fresh && this_month($b->{lastVerified}) ? ' (' . month_year($l, $b->{lastVerified}) . ')' : '');
    my $title = length($tbase) + 10 <= 65 ? "$tbase | Foodidu" : $tbase;   # keep the month visible in Google; drop the suffix if too long
    my $verified = $is_fresh ? '<span class="bp-check" role="img" aria-label="' . T($l, 'b_f_checked') . '" title="' . T($l, 'b_f_checked') . '">' . icon('check') . '</span>' : '';
    my @facts = ([pin => T($l, 'b_f_region'), region_label($b, $l)], [store => T($l, 'b_f_where'), $where]);
    push @facts, [shield => T($l, 'b_f_checked'), fmt_date($l, $b->{lastVerified})] if $is_fresh;
    push @facts, [gift => T($l, 'b_f_cost'), T($l, 'h_fact_free')];
    my $facts = join '', map { '<li>' . icon($_->[0]) . "<span><small>$_->[1]</small><b>$_->[2]</b></span></li>" } @facts;
    # "links" in brands.json ([{url, label {en, ar}}]): the store's own buttons, one per country (affiliate links), in place of url
    my $go = $b->{links} ? join('', map { qq{<a class="btn btn-leaf" href="} . esc($_->{url}) . qq{" rel="nofollow sponsored noopener" target="_blank" data-track="brand_link_click" data-brand="$b->{key}">} . esc($_->{label}{$l}) . ' ' . icon('external') . '</a>' } @{ $b->{links} })
      : $shop ? qq{<a class="btn btn-leaf" href="} . esc($shop) . qq{" rel="nofollow sponsored noopener" target="_blank" data-track="brand_link_click" data-brand="$b->{key}">} . ($b->{urlLabel} ? esc($b->{urlLabel}{$l}) : Te($l, 'b_go', name => $name)) . ' ' . icon('external') . '</a>' : '';
    my $a1 = $multi
      ? T($l, $mixed ? 'b_a1_mixed' : 'b_a1_multi', name => $en, list => join($l eq 'ar' ? '، و' : ' and ', map { $_->{noCode} ? T($l, 'nocode_item', offer => esc($_->{offer}{$l})) : ($l eq 'ar' ? 'كود ' : '') . $strong->($_) . ' (' . esc($_->{offer}{$l}) . ')' } @offers))
      : T($l, 'b_a1', name => $en, code => qq{<strong dir="ltr">$code</strong>}, offer => $offer);
    my $nc = $b->{noCode};   # a discount without a code
    my @qa = $over ? () : $nc ? (
      [Te($l, 'b_nq1', name => $name), $b->{steps} ? T($l, 'b_na1s', offer => $offer, terms => $terms) : T($l, 'b_na1', offer => $offer, where => $where)],
      [T($l, 'b_nq3'), $terms],
      [Te($l, 'b_nq4', name => $name), T($l, 'b_na4', name => $en, where => $where)],
    ) : (
      [Te($l, 'b_q1', name => $name), $a1],
      [Te($l, 'b_q2', name => $name), T($l, 'b_a2', code => $codes_or, where => $where)],
      [T($l, 'b_q3'), $multi ? join(' ', map { ($_->{noCode} ? '<strong>' . T($l, 'nocode') . '</strong>' : $strong->($_)) . ': ' . esc($_->{terms}{$l}) } @offers) : $terms],
      [Te($l, 'b_q4', name => $name), $b->{whyNot} ? esc($b->{whyNot}{$l}) : Te($l, 'b_a4', name => $name)],
    );
    my @bdd = grep { ($_->{brand} // '') eq $b->{key} } @DDEALS;
    push @qa, map { [esc($_->{q}{$l}), esc($_->{a}{$l})] } @{ $b->{faq} // [] };   # the brand's own questions (brands.json "faq": [{q, a}])
    push @qa, dd_qa($l, @bdd);
    my $bdd = @bdd ? qq{<section class="bdd" aria-labelledby="bdd-title"><h2 id="bdd-title">} . Te($l, @bdd > 1 ? 'dd_brand_h2s' : 'dd_brand_h2', brand => $name, day => dd_when($bdd[0], $l)) . '</h2>'
      . dday_list($l, @bdd) . '<p class="dd-more"><a href="' . path_for($l, '/day-deals/') . '">' . T($l, 'dd_all') . ' ' . icon('arrow', 'flip') . '</a></p></section>' : '';
    my $coupons = join '', map {
      # the code first: the ticket holds only the discount and the code; its conditions fold open under it
      qq{<div class="coupon-card"><div class="ticket"><div class="ticket-main">} . deal_html($_, $l)
      . '<p class="ticket-offer">' . esc($_->{offer}{$l}) . '</p>'
      . '</div><div class="ticket-stub">' . code_btn($_, $l, 1) . '</div></div>'
      . '<details class="terms"><summary>' . icon('info') . '<strong>' . T($l, 'b_terms') . '</strong>' . icon('plus', 'terms-x') . '</summary><p>' . esc($_->{terms}{$l}) . '</p></details></div>'
    } @offers;
    $coupons = '<p class="bp-note">' . icon('info') . "<span><strong>$offer.</strong> $terms</span></p>" if $over;
    my $side_codes = join '', map { code_btn($_, $l, 1) } @offers;
    # seasons [{post, icon, ends "MM-DD", name, when}]: the brand's big sales with last year's dates; the next one by today's date is marked
    my %postby = map { $_->{key} => $_ } @PUB;
    my $seasons = '';
    if (my @ss = @{ $b->{seasons} // [] }) {
      my $md = substr($TODAY, 5, 5);
      my ($next) = grep { $_->{ends} ge $md } @ss;
      $next //= $ss[0];
      $seasons = '<section aria-labelledby="seasons-title"><h2 id="seasons-title">' . Te($l, 'b_seasons', name => $name) . '</h2><ul class="seasons">' . join('', map {
        my $p = $postby{ $_->{post} // '' };
        '<li class="season' . ($_ == $next ? ' next' : '') . '"><span class="pick-ic">' . icon($_->{icon}) . '</span><div>'
        . ($_ == $next ? '<span class="pill pill-leaf">' . T($l, 'b_season_next') . '</span>' : '') . '<b>' . esc($_->{name}{$l}) . '</b><span>' . esc($_->{when}{$l}) . '</span></div>'
        . ($p ? '<a class="btn btn-line" href="' . post_url($p, $l) . '">' . T($l, 'b_season_read') . ' ' . icon('arrow', 'flip') . '</a>' : '') . '</li>'
      } @ss) . '</ul></section>';
    }
    # a store with a code can write its own three steps (codeSteps) and its own answer to "why isn't it working" (whyNot {en, ar})
    # tips {en, ar: [[icon, title, text]]} (tipsTitle {en, ar}: their own heading), plus tipsPost: an article that explains them in full
    my $tp = $postby{ $b->{tipsPost} // '' };
    my $tips = $b->{tips} && !$over ? '<section aria-labelledby="tips-title"><h2 id="tips-title">' . ($b->{tipsTitle} ? esc($b->{tipsTitle}{$l}) : Te($l, 'b_tips', name => $name)) . '</h2><ul class="tips">'
      . join('', map { '<li><span class="pick-ic">' . icon($_->[0]) . '</span><div><b>' . esc($_->[1]) . '</b><span>' . esc($_->[2]) . '</span></div></li>' } @{ $b->{tips}{$l} }) . '</ul>'
      . ($tp ? '<p class="dd-more"><a href="' . post_url($tp, $l) . '">' . esc($tp->{h1}{$l}) . ' ' . icon('arrow', 'flip') . '</a></p>' : '') . '</section>' : '';
    # saudi {title, points {en, ar: [[icon, title, text]]}, btn}: what a shopper in Saudi Arabia needs, on a page shared with other countries;
    # the button opens the store's Saudi address (ksa.json "url"), so the section shows only while the code is on /ksa/
    my ($sk) = $b->{saudi} && !$over ? grep { $_->{key} eq $b->{key} } @KSA : ();
    my $sv = $KSA_VER{ $b->{key} };   # the brand's own Saudi page, which the main page links to
    undef $sv if $sv && $sv->{slug} eq $b->{slug};
    my $saudi = $sk ? '<section aria-labelledby="saudi-title"><h2 id="saudi-title">' . esc($b->{saudi}{title}{$l}) . '</h2><ul class="tips">'
      . join('', map { '<li><span class="pick-ic">' . icon($_->[0]) . '</span><div><b>' . esc($_->[1]) . '</b><span>' . esc($_->[2]) . '</span></div></li>' } @{ $b->{saudi}{points}{$l} }) . '</ul>'
      . '<p class="saudi-go"><a class="btn btn-leaf" href="' . esc(ref $sk->{url} ? $sk->{url}{$l} : $sk->{url}) . qq{" rel="nofollow sponsored noopener" target="_blank" data-track="brand_link_click" data-brand="$b->{key}">} . esc($b->{saudi}{btn}{$l}) . ' ' . icon('external') . '</a>'
      . '<a href="' . ($sv ? brand_url($sv, $l) . '">' . esc($sv->{seo}{$l}{h1}) : path_for($l, '/ksa/') . '">' . esc($KSA->{text}{$l}{nav})) . ' ' . icon('arrow', 'flip') . '</a></p></section>' : '';
    my @cat = grep { $_->{category} eq $b->{category} } @BRANDS;
    my @top = grep { ($_->{priority} // '') ne 'low' } @cat;   # low-priority codes are never the suggested ones
    my ($pos) = grep { $top[$_] eq $b } 0 .. $#top;
    my @same = defined $pos ? map { $top[($pos + $_) % @top] } 1 .. $#top : @top;   # the brands after this one, wrapping round
    my @rest = grep { $_->{category} ne $b->{category} } @BRANDS;
    my @more = (@same, @rest);
    if ($over) { my %in = map { ($_ => 1) } regions($b->{region}), 'all'; @more = grep { grep { $in{$_} } regions($_->{region}) } @more }
    my @related = grep { defined } @more[0 .. 2];
    my $catlinks = join '', (map { '<li><a href="' . brand_url($_, $l) . '">' . esc($_->{name}{$l}) . '</a></li>' } grep { $_ ne $b } @cat),
      ($b->{category} eq 'restaurants' ? map { '<li><a href="' . rest_url($_, $l) . '">' . Te($l, 'ro_h1', name => $_->{name}{$l}) . '</a></li>' } @RESTS : ()),
      ((grep { $_->{firstOrder} } @offers) ? '<li><a href="' . path_for($l, '/first-order-promo-codes/') . '">' . T($l, 'fo_all') . '</a></li>' : ()),
      ($b->{key} eq 'noon' ? '<li><a href="' . path_for($l, '/noon-food-offers/') . '">' . esc($NF->{text}{$l}{nav}) . '</a></li>' : ()),
      (@KSA && $KSA_BRAND{ $b->{key} } ? '<li><a href="' . path_for($l, '/ksa/') . '">' . esc($KSA->{text}{$l}{nav}) . '</a></li>' : ()),
      (map { '<li><a href="' . post_url($_, $l) . '">' . esc($_->{h1}{$l}) . '</a></li>' } grep { my $p = $_; grep { $_ eq $b->{key} } @{ $p->{brands} // [] } } @PUB);
    my $sa = sa_brand($b);   # with the Saudi header and footer (sa_chrome): only the Gulf stores and articles next to it
    if ($sa) {
      my @o = grep { $_->{key} ne $b->{key} && sa_brand($_) } @KSA;
      @related = grep { defined } @o[0 .. 2];
      $catlinks = join '', map { '<li><a href="' . $_->[0] . '">' . esc($_->[1]) . '</a></li>' } (map { [brand_url($_, $l), $_->{name}{$l}] } @o), [path_for($l, '/ksa/'), $KSA->{text}{$l}{nav}], map { [post_url($_, $l), $_->{h1}{$l}] } sa_posts();
    }
    my $related = join '', map { ticket_li($_, $l) } @related;
    my $sidecats = join '', map { qq{<li><a href="} . path_for($l, '/promo-codes/') . qq{#$_"><span class="logo-tile">} . icon($CATICON{$_}) . '</span><span><b>' . esc($CATN{$_}{$l}) . '</b><small>' . ncodes($l, count_cat($_)) . '</small></span></a></li>' } @CATS;
    my $crumbs = $sa ? [[$KSA->{text}{$l}{nav}, path_for($l, '/ksa/')], [$name, $url]] : [[T($l, 'home'), path_for($l, '/')], [T($l, 'c_h1'), path_for($l, '/promo-codes/')], [$name, $url]];
    my $flag = $b->{exclusive} && !$over ? '<span class="pill pill-leaf">' . icon('gift') . T($l, 'exclusive') . '</span>' : '';
    my $count = $multi ? '<span class="pill">' . icon('tag') . $nn->($l, scalar @offers) . '</span>' : '';
    my $how = $over ? '' : '<section aria-labelledby="how-title"><h2 id="how-title">' . Te($l, $nc ? 'b_how_nocode' : 'b_how', name => $name) . qq{</h2>\n<ol class="how">\n}
      . (($nc ? $b->{steps} : $b->{codeSteps}) ? join('', map { '<li><div><b>' . esc($_->[0]) . '</b><span>' . esc($_->[1]) . '</span></div></li>' } @{ ($nc ? $b->{steps} : $b->{codeSteps})->{$l} })
        : $nc ? join('', map { '<li><div><b>' . T($l, "b_nst$_", where => $where) . '</b><span>' . T($l, $_ == 1 && !$b->{url} ? 'b_nst1p_self' : "b_nst${_}p") . '</span></div></li>' } 1 .. 3) : <<"STEPS") . "\n</ol></section>\n";
<li><div><b>@{[ T($l, 'b_st1') ]}</b><span>@{[ @coded > 1 ? T($l, 'b_st1p_multi') : T($l, 'b_st1p', code => qq{<strong dir="ltr">$code</strong>}) ]}</span></div></li>
<li><div><b>@{[ T($l, 'b_st2', where => $where) ]}</b><span>@{[ T($l, 'b_st2p') ]}</span></div></li>
<li><div><b>@{[ T($l, 'b_st3') ]}</b><span>@{[ T($l, 'b_st3p') ]}</span></div></li>
STEPS
    my $body = <<"HTML";
<section class="page-hero brand-hero">
<div class="wrap">
@{[ crumbs_html($l, $crumbs) ]}
<div class="bp">
<div class="bp-id"><span class="bp-logo"><span class="logo-tile">@{[ logo_img($b, $l, 104, 1) ]}</span>$verified</span>
<div class="bp-head"><div class="pill-row"><span class="pill">@{[ icon($CATICON{$b->{category}}) ]}@{[ esc($CATN{$b->{category}}{$l}) ]}</span>$flag$count</div>
<h1>@{[ $b->{seo}{$l}{h1} ? esc($b->{seo}{$l}{h1}) : Te($l, $nc ? 'b_h1_nocode' : @coded > 1 ? 'b_h1_multi' : 'b_h1', name => $name) ]}</h1></div></div>
@{[ $b->{note} && $b->{note}{$l} ? '<div class="bp-lede"><p class="bp-note">' . icon('info') . '<span>' . md_inline($b->{note}{$l}, $l, { links => 0 }) . '</span></p></div>' : '' ]}
<div class="coupons bp-coupons@{[ $multi ? ' multi' : '' ]}">
@{[ $coupons =~ s{(<details class="terms">)}{season_didu() . $1}er ]}
@{[ $go ? qq{<div class="coupon-actions">$go</div>} : '' ]}
</div>
@{[ $over ? '' : qq{<ul class="bp-facts">$facts</ul>} ]}
</div>
</div>
</section>
<div class="scallop" aria-hidden="true"></div>
<div class="wrap brand-body">
<article class="prose">
$seasons
$saudi
$tips
$how<section aria-labelledby="about-title"><h2 id="about-title">@{[ Te($l, 'b_about', name => $name) ]}</h2><p>@{[ esc($b->{about}{$l}) ]}</p></section>
$bdd
<section aria-labelledby="faq-title"><h2 id="faq-title">@{[ Te($l, $nc ? 'b_faq_nocode' : 'b_faq', name => $name) ]}</h2>@{[ faq_html(@qa) ]}
<p class="note">@{[ Te($l, 'b_note', name => $name) ]}</p></section>
</article>
<aside class="side">
@{[ $over ? '' : '<div class="side-card side-codes"><h2>' . Te($l, $nc ? 'b_side_nocode' : @coded > 1 ? 'b_side_codes' : 'b_side_code', name => $name) . "</h2>$side_codes</div>" ]}
@{[ $sa ? '' : wa_cta($l, 1) . '<div class="side-card"><h2>' . T($l, 'b_side_cats') . qq{</h2><ul class="side-list">$sidecats</ul></div>} ]}
</aside>
</div>
<section class="wrap section-tight" aria-labelledby="rel-title">
<div class="section-head"><h2 class="h2" id="rel-title">@{[ T($l, $over ? 'b_related_over' : 'b_related', cat => T($l, "cat_def_$b->{category}")) ]}</h2></div>
<ul class="ticket-list">$related</ul>
<nav class="cat-links" aria-labelledby="cat-links-title"><h3 id="cat-links-title">@{[ T($l, 'b_all_cat', cat => T($l, "cat_def_$b->{category}")) ]}</h3><ul>$catlinks</ul></nav>
</section>
@{[ (grep { $_ eq 'eg' || $_ eq 'all' } ref $b->{region} ? @{ $b->{region} } : $b->{region} // 'eg') ? guide_for($l, $b->{key}, $b->{category} eq 'restaurants') : '' ]}
HTML
    if ($sa) {
      my ($kc) = grep { $_->{key} eq $b->{key} } @KSA;
      my @to = map { my $o = $_; +{ %$o, color => $kc->{color} } } @offers;
      my $checked = $is_fresh ? '<p class="sp-chip-ok">' . icon('check') . esc($KSP->{text}{$l}{checked} =~ s/\{date\}/fmt_date($l, $b->{lastVerified})/er) . '</p>' : '';
      my $rec = $sk ? $saudi =~ s{<p class="saudi-go">.*?</p>}{}sr : $over ? '' : '<section aria-labelledby="facts-title"><h2 id="facts-title">' . esc($KSP->{text}{$l}{facts}) . '</h2><dl class="sp-facts">' . join('', map { "<div><dt>" . icon($_->[0]) . "$_->[1]</dt><dd>$_->[2]</dd></div>" } grep { $_->[0] !~ /^(?:gift|shield)$/ } @facts) . '</dl></section>';
      my $wide = ($b->{tips} && !$over ? sp_tips($b->{tipsTitle} ? esc($b->{tipsTitle}{$l}) : Te($l, 'b_tips', name => $name), $b->{tips}{$l}, $tp ? '<p class="dd-more"><a href="' . post_url($tp, $l) . '">' . esc($tp->{h1}{$l}) . ' ' . icon('arrow', 'flip') . '</a></p>' : '') : '')
        . ($seasons || $bdd ? qq{<div class="wrap sp-mid">$seasons$bdd</div>} : '');
      $body = sa_body($l, key => $b->{key}, crumbs => $crumbs, logo => '<span class="logo-tile">' . logo_img($b, $l, 72, 1) . '</span>', h1 => $b->{seo}{$l}{h1} ? esc($b->{seo}{$l}{h1}) : Te($l, $nc ? 'b_h1_nocode' : @coded > 1 ? 'b_h1_multi' : 'b_h1', name => $name),
        chip => $checked, tickets => ($over ? $coupons : join('', map { sa_ticket($_, $l) } @to)), note => ($b->{note} && $b->{note}{$l} ? '<p class="bp-note">' . icon('info') . '<span>' . md_inline($b->{note}{$l}, $l, { links => 0 }) . '</span></p>' : ''),
        go => ($go ? qq{<div class="coupon-actions">$go</div>} : ''), left => $rec, right => $how, wide => $wide, about => esc($b->{about}{$l}), faqh => Te($l, !@qa ? 'b_about' : $nc ? 'b_faq_nocode' : 'b_faq', name => $name), faq => (@qa ? faq_html(@qa) : ''),
        foot => '<p class="note">' . Te($l, 'b_note', name => $name) . '</p>', ($over || $nc ? () : (bar => $to[0])));
    }
    # sitemap date: this brand's own data and day deals, plus the days the page changed by itself (its "next" block, an extra offer past its
    # "until", the title's month on the 1st of the next month, the "checked" line 45 days after the check)
    my @lm = ($BRAND_DATES{"$b->{key}/$l"} // $DATA_DATE, $b->{lastVerified}, $b->{switched}, (@bdd ? $DD_DATES{"$b->{key}/$l"} // $DD_DATE : ()),
      map { add_days($_->{until}, 1) } grep { ($_->{until} // '') =~ /^\d{4}-\d\d-\d\d$/ } @{ $b->{moreCodes} // [] });
    if (($b->{lastVerified} // '') =~ /^(\d{4})-(\d\d)-\d\d$/) { push @lm, ($2 == 12 ? sprintf('%04d-01-01', $1 + 1) : sprintf('%04d-%02d-01', $1, $2 + 1)), add_days($b->{lastVerified}, 46) }
    layout(lang => $l, key => "/$b->{slug}/", title => $title, desc => $b->{seo}{$l}{description}, body => $body, nav => 'codes', sa => $sa, ($KSA_VER{ $b->{key} } && $KSA_VER{ $b->{key} } == $b ? (locale => "${l}_SA") : ()),
      crumbs => $crumbs, og => brand_og($b, $l), about => { '@type' => 'Brand', name => $b->{name}{en}, alternateName => $b->{name}{ar} },
      ld => [ faq_ld(@qa) ], lastmod => (sort grep { $_ && $_ le $TODAY } @lm)[-1]);
  }

  # ---------- Foodidu Business (data/business.json): /business/ and one page per service; /partners/ redirects here.
  # Its own look, like a software company's site (layout skin 'biz', static/css/biz.css), not the Foodidu deals style.
  if ($BIZ) {
    my $burl = path_for($l, '/business/');
    my @svc = @{ $BIZ->{services} };
    my $surl = sub { path_for($l, "/business/$_[0]{key}/") };
    my $has_page = sub { $_[0]{page} // 1 };
    my $num = sub { my $n = "$_[0]"; $n =~ tr/0123456789/٠١٢٣٤٥٦٧٨٩/ if $l eq 'ar'; $n };   # Arabic-Indic digits on Arabic pages
    my $btns = sub { '<div class="bz-btns"><a class="bz-btn bz-pri" href="' . $burl . '#join">' . T($l, 'biz_start') . ' ' . icon('arrow', 'flip') . '</a><a class="bz-btn bz-ghost" href="' . $burl . '#plans">' . T($l, 'biz_plans_btn') . '</a>'
      . biz_wa_link($l, $_[0] // 'info', 'bz-btn bz-waghost', T($l, 'biz_wa_btn')) . '</div>' };
    # a photo from static/img/biz/ph/ (free stock photos, named in data/business.json as { img, w, h, alt }; README, Photos);
    # $eager: it is on the page's first screen
    my $photo = sub { my ($p, $eager) = @_; -f "$ROOT/static/img/biz/ph/$p->{img}.webp" or die "business.json: there is no photo \"$p->{img}\" in static/img/biz/ph/\n";
      qq{<img src="/img/biz/ph/$p->{img}.webp" alt="} . esc($p->{alt}{$l}) . qq{" width="$p->{w}" height="$p->{h}"} . ($eager ? '' : ' loading="lazy"') . ' decoding="async">' };
    my $ticks = sub { '<ul class="bz-ticks">' . join('', map { '<li>' . icon('check') . '<span>' . T($l, $_) . '</span></li>' } @_) . '</ul>' };
    # the quick request: name, contact, phone (static/js/site.js sends it like the full form; businessType is set on the audience pages)
    my $quick = sub { my ($type) = @_; my $q = $BIZ->{quick} or return '';
      '<form class="bz-quick" id="quick-lead-form" novalidate aria-labelledby="quick-title"><p class="bz-quick-t" id="quick-title">' . esc($q->{title}{$l}) . '</p><div class="bz-quick-row">'
      . join('', map { my ($id, $name, $lab, $more) = @$_; qq{<div class="field"><label class="sr-only" for="$id">} . T($l, $lab) . qq{</label><input id="$id" name="$name" required placeholder="} . T($l, $lab) . qq{" $more></div>} }
          ['q-business', 'businessName', 'f_business', 'maxlength="200" autocomplete="organization"'], ['q-contact', 'contactPerson', 'f_contact', 'maxlength="200" autocomplete="name"'],
          ['q-phone', 'phone', 'f_phone', 'type="tel" maxlength="40" autocomplete="tel" inputmode="tel"'])
      . ($type ? qq{<input type="hidden" name="businessType" value="$type">} : '')
      . '<button class="bz-btn bz-pri" type="submit">' . esc($q->{button}{$l}) . ' ' . icon('arrow', 'flip') . '</button></div>'
      . '<p class="form-status" id="quick-status" role="status" tabindex="-1" hidden></p>'
      . '<p class="bz-quick-alt"><a href="' . $burl . '#plans">' . T($l, 'biz_plans_btn') . '</a>' . biz_wa_link($l, 'info', 'bz-quick-wa', T($l, 'biz_wa_btn')) . '</p></form>';
    };
    # our work (data/business.json "work"): websites we built, each as a card with a screenshot, what it shows and its link;
    # in a list every other card has the screenshot on the other side
    my $olang = $l eq 'ar' ? 'en' : 'ar';
    my $work_case = sub { my ($w, $flip) = @_;
      '<article class="fw-case' . ($w->{best} ? ' fw-best' : '') . ($flip ? ' fw-case--flip' : '') . '" id="work-' . $w->{key} . '"><a class="fw-shot" href="' . $w->{url}{$l} . '"><img src="' . $w->{img} . '" alt="' . esc($w->{alt}{$l}) . qq{" width="$w->{w}" height="$w->{h}" loading="lazy" decoding="async"></a>}
      . '<div class="fw-copy"><p class="fw-tag">' . esc($w->{tag}{$l}) . '</p><h3 class="fw-name">' . esc($w->{name}{$l}) . '</h3><p>' . esc($w->{text}{$l}) . '</p><ul class="bz-list">' . join('', map { '<li>' . icon('check') . '<span>' . esc($_->{$l}) . '</span></li>' } @{ $w->{points} }) . '</ul>'
      . '<div class="bz-btns"><a class="bz-btn bz-pri" href="' . $w->{url}{$l} . '">' . esc($w->{btn}{$l}) . ' ' . icon('arrow', 'flip') . '</a>'
      . ($w->{dash} ? '<a class="bz-btn bz-ghost" href="' . $w->{dash}{url}{$l} . '">' . esc($w->{dash}{btn}{$l}) . '</a></div><a class="bz-link fw-other" href="' . $w->{url}{$olang} . qq{" lang="$olang">} . T($l, 'biz_work_other') . '</a>'
          : '<a class="bz-btn bz-ghost" href="' . $w->{url}{$olang} . qq{" lang="$olang">} . T($l, 'biz_work_other') . '</a></div>') . '</div>'
      . ($w->{flow} ? '<ol class="fw-flow">' . join('', map { '<li>' . esc($_->{$l}) . '</li>' } @{ $w->{flow} }) . '</ol>' : '') . '</article>' };   # dash: the owner's dashboard built with the site; flow: what happens to an order, on the best work
    # the owner's dashboard (data/business.json "dashboard"): a card like a website's, after the websites of its service
    my $dash_case = sub { my ($flip) = @_; my $x = $BIZ->{dashboard} or return '';
      '<article class="fw-case fw-dash' . ($flip ? ' fw-case--flip' : '') . '" id="dashboard"><a class="fw-shot" href="' . $x->{url}{$l} . '"><img src="' . $x->{img} . '" alt="' . esc($x->{alt}{$l}) . qq{" width="$x->{w}" height="$x->{h}" loading="lazy" decoding="async"></a>}
      . '<div class="fw-copy"><p class="fw-tag">' . esc($x->{tag}{$l}) . '</p><h3 class="fw-name">' . esc($x->{name}{$l}) . '</h3><p>' . esc($x->{text}{$l}) . '</p><ul class="bz-list">' . join('', map { '<li>' . icon('check') . '<span>' . esc($_->{$l}) . '</span></li>' } @{ $x->{points} }) . '</ul>'
      . '<div class="bz-btns"><a class="bz-btn bz-pri" href="' . $x->{url}{$l} . '">' . esc($x->{btn}{$l}) . ' ' . icon('arrow', 'flip') . '</a></div><p class="fw-note">' . esc($x->{note}{$l}) . '</p></div></article>' };
    my @work = @{ $BIZ->{work} // [] };
    my $work_list = sub { my $i = 0; join '', map { $work_case->($_, $i++ % 2) } @_ };
    my $hero = sub {
      my ($crumbs, $pill, $h1, $lede, $visual, $what, $form) = @_;
      '<section class="bz-hero"><div class="wrap bz-hero-in"><div class="bz-copy">' . crumbs_html($l, $crumbs) . '<p class="bz-pill"><span class="dot" aria-hidden="true"></span>' . esc($pill) . '</p>'
      . '<h1>' . esc($h1) . '</h1><p class="bz-lede">' . esc($lede) . '</p>' . ($form || $btns->($what)) . $ticks->(qw(biz_tick1 biz_tick2 biz_tick3))
      . qq{</div><div class="bz-visual">$visual</div></div></section>};
    };
    my $head = sub { my ($id, $eyebrow, $title, $sub, $n) = @_; '<div class="bz-head">' . ($eyebrow ? '<p class="bz-eyebrow">' . ($n ? qq{<span class="n" aria-hidden="true">$n</span>} : '') . "$eyebrow</p>" : '') . qq{<h2 id="$id">$title</h2>} . ($sub ? "<p>$sub</p>" : '') . '</div>' };
    my $steps = sub {
      '<ol class="bz-steps' . (@{ $_[0] } == 4 ? ' n4' : '') . '">' . join('', map { my $i = $_; my $st = $_[0][$i];
        '<li><span class="bz-num" aria-hidden="true">' . $num->($i + 1) . '</span><h3>' . esc($st->{title}{$l}) . '</h3><p>' . esc($st->{text}{$l}) . '</p></li>' } 0 .. $#{ $_[0] }) . '</ol>';
    };
    my $faq = sub { my ($id, @qa) = @_; my $n = ref $qa[0] ? '' : shift @qa;   # optional section number first
      qq{<section class="bz-sec" id="faq" aria-labelledby="$id"><div class="wrap bz-faq">} . $head->($id, T($l, 'faq_eyebrow'), T($l, 'faq_title'), '', $n) . faq_html(@qa) . '</div></section>' };
    my $toolband = $BIZ->{tool} ? '<div class="bz-toolband"><img src="/img/mascot/didu-point.svg" alt="" width="110" height="110" loading="lazy"><div><h2>' . T($l, 'qr_band_title') . '</h2><p>' . T($l, 'qr_band_text') . '</p></div>'
      . '<a class="bz-btn bz-pri" href="' . path_for($l, '/business/qr-menu-generator/') . '">' . T($l, 'qr_band_btn') . ' ' . icon('arrow', 'flip') . '</a></div>' : '';
    my $cta = '<section class="bz-sec"><div class="wrap"><div class="bz-cta"><div><h2>' . T($l, 'biz_cta_title') . '</h2><p>' . T($l, 'biz_cta_text') . '</p></div><a class="bz-btn bz-sunbtn" href="' . $burl . '#join">' . T($l, 'biz_join') . ' ' . icon('arrow', 'flip') . '</a></div></div></section>';

    # the landing page, laid out like a media agency's: a wall of photos drifting behind the headline, a marquee, who we are in
    # one sentence with photos in it, the marketing services as three photo panels, a photo gallery, the websites we built,
    # then the tools and the plans in short, the request form and the FAQ
    {
      my $crumbs = [[T($l, 'home'), path_for($l, '/')], ['Foodidu Business', $burl]];
      my @ag = grep { $_->{agency} } @svc;       # the marketing services (social media, ads, video): on this page only
      my @tools = grep { !$_->{agency} } @svc;   # the tools, each with a page of its own
      my $wa_n = $BIZ->{whatsapp} ? $BIZ->{whatsapp}{number} : '';
      # a small 3:4 copy of a photo (static/img/biz/ph/wall/, 480x640): the wall and the sentence under it. Decoration: no alt text
      my $thumb = sub { my ($n, $lazy) = @_; -f "$ROOT/static/img/biz/ph/wall/$n.webp" or die "business.json: there is no photo \"$n\" in static/img/biz/ph/wall/\n";
        qq{<img src="/img/biz/ph/wall/$n.webp" alt="" width="480" height="640"} . ($lazy ? ' loading="lazy"' : '') . ' decoding="async">' };

      # the hero (data/business.json "hero.wall": 20 names, five columns of four). Phones show three columns: the other two load late
      my @wall = @{ $BIZ->{hero}{wall} };
      @wall == 20 or die "business.json: \"hero.wall\" needs 20 photo names, it has " . scalar(@wall) . "\n";
      my $wall = '<div class="ag-wall" aria-hidden="true">' . join('', map { my $c = $_; my $set = join '', map { $thumb->($_, $c > 2) } @wall[$c * 4 .. $c * 4 + 3];
        qq{<div class="ag-wall-col"><div class="ag-wall-track">$set$set</div></div>} } 0 .. 4) . '</div>';
      my $ring = $l eq 'ar' ? 'اطلب عرضك · سوشيال · إعلانات · فيديو · ' x 2 : 'GET A QUOTE · SOCIAL · ADS · VIDEO · QR MENU · ';   # about one turn of the circle
      my $sticker = qq{<a class="ag-ring" href="#join" aria-label="} . T($l, 'biz_quote') . qq{"><svg viewBox="-100 -100 200 200" aria-hidden="true"><circle r="96" class="r-bg"/><defs><path id="agrp" d="M0 -72A72 72 0 1 1 -0.1 -72"/></defs>}
        . qq{<g class="spin"><text class="r-t"><textPath href="#agrp">$ring</textPath></text></g><circle r="46" class="r-in"/><path class="r-ar" d="M-18 0H18M4 -15L19 0 4 15"/></svg></a>};
      (my $h1 = esc($BIZ->{h1}{$l})) =~ s{\*([^*<]+)\*}{<em>$1</em>};   # the *starred* words of "h1" are the ones in yellow
      my $top = '<section class="bz-hero ag-hero" aria-labelledby="biz-h1">' . $wall . '<div class="wrap ag-hero-in">' . crumbs_html($l, $crumbs)
        . qq{<h1 id="biz-h1">$h1</h1><p class="bz-lede">} . esc($BIZ->{lede}{$l}) . '</p>'
        . '<div class="bz-btns"><a class="bz-btn bz-pri" href="#join">' . T($l, 'biz_quote') . ' ' . icon('arrow', 'flip') . '</a>' . biz_wa_link($l, 'info', 'bz-btn bz-waghost', T($l, 'biz_wa_btn')) . '</div>'
        . '<ul class="ag-hero-tags">' . join('', map { qq{<li><a href="#svc-$_->{key}">} . icon($_->{icon}) . '<span>' . esc($_->{name}{$l}) . '</span></a></li>' } @ag)
        . '<li><a href="#tools">' . icon('layers') . '<span>' . T($l, 'biz_soft') . '</span></a></li></ul>'   # the software we build: the tools section
        . "</div>$sticker</section>";
      {   # a marquee of the services across the hero's lower edge
        my $mq = join '', map { '<span>' . esc($_) . '<i></i></span>' } (map { $_->{name}{$l} } @svc), ($BIZ->{tool} ? $BIZ->{tool}{name}{$l} : ());
        $top .= qq{<div class="ag-mq-wrap" aria-hidden="true"><div class="ag-marquee"><div class="ag-mq-track">$mq$mq</div></div></div>};
      }
      # who we are, in one big sentence: {name} in "manifesto" puts a small photo between the words
      my $mani = '';
      if ($BIZ->{manifesto}) {
        my $n = 0; (my $t = esc($BIZ->{manifesto}{$l})) =~ s{\{([a-z0-9-]+)\}}{'<span class="ag-inl ag-inl-' . (++$n) . '">' . $thumb->($1, 1) . '</span>'}ge;
        $mani = qq{<section class="bz-sec ag-mani" aria-label="Foodidu Business"><div class="wrap"><p class="ag-mani-t">$t</p></div></section>};
      }
      # the marketing services: three photo panels side by side, the one under the pointer opens (phones: one under the other, all open).
      # Each asks on WhatsApp with its own message ("wa")
      my %ag_chip = ('social-media' => ['instagram', 'biz_fr_post'], ads => ['megaphone', 'biz_fr_ad'], video => ['play', 'biz_fr_reel']);
      my $pi = 0;
      my $panels = '<div class="ag-panels">' . join('', map { my $s = $_; my $c = $ag_chip{$s->{key}};
        qq{<article class="ag-panel" id="svc-$s->{key}">} . $photo->($s->{photo}) . ($c ? '<span class="ag-chip' . ($s->{key} eq 'ads' ? ' ag-chip-hot' : '') . '" aria-hidden="true">' . icon($c->[0]) . T($l, $c->[1]) . '</span>' : '')
        . '<div class="ag-panel-in"><span class="ag-n" aria-hidden="true">' . $num->(++$pi) . '</span><h3>' . esc($s->{name}{$l}) . '</h3><div class="ag-panel-more"><div><p>' . esc($s->{short}{$l}) . '</p>'
        . '<ul class="bz-list">' . join('', map { '<li>' . icon('check') . '<span>' . esc($_->{title}{$l}) . '</span></li>' } @{ $s->{features} }[0 .. 2]) . '</ul>'
        . ($wa_n && $s->{wa} ? qq{<a class="bz-btn bz-sunbtn" href="https://wa.me/$wa_n?text=} . url_enc($s->{wa}{$l}) . '" target="_blank" rel="noopener" data-track="business_whatsapp_click">' . icon('whatsapp') . '<span>' . T($l, 'biz_ag_cta') . '</span></a>' : '')
        . '</div></div></div></article>' } @ag) . '</div>';
      # the gallery (data/business.json "gallery"): every photo with its kind, buttons that show one kind (static/js/site.js),
      # and the first eight until "show all" is pressed. Without scripts every photo shows
      my $gal = $BIZ->{gallery}; my $gallery = '';
      if ($gal) {
        my $chips = '<div class="ag-filter" role="group" aria-label="' . esc($gal->{title}{$l}) . '"><button type="button" aria-pressed="true" data-gal-filter="">' . T($l, 'biz_gal_all') . '</button>'
          . join('', map { qq{<button type="button" aria-pressed="false" data-gal-filter="$_->{key}">} . esc($_->{name}{$l}) . '</button>' } @{ $gal->{cats} }) . '</div>';
        my %cat = map { ($_->{key} => 1) } @{ $gal->{cats} };
        my $items = join '', map { my $it = $gal->{items}[$_]; $cat{ $it->{cat} } or die "business.json: gallery photo $it->{img} has an unknown \"cat\"\n";
          qq{<li data-cat="$it->{cat}"} . ($_ >= 8 ? ' class="ag-late"' : '') . '>' . $photo->($it) . '</li>' } 0 .. $#{ $gal->{items} };
        $gallery = qq{<section class="bz-sec ag-gallery" id="gallery" aria-labelledby="gal-title"><div class="wrap">} . $head->('gal-title', T($l, 'biz_gal_eyebrow'), esc($gal->{title}{$l}), esc($gal->{text}{$l}), $num->(2))
          . $chips . qq{<ul class="ag-masonry" data-gallery>$items</ul>}
          . '<div class="ag-gal-foot"><button type="button" class="bz-btn bz-ghost" data-gal-more hidden>' . T($l, 'biz_gal_more') . '</button><p class="ag-note">' . icon('info') . '<span>' . esc($gal->{note}{$l}) . '</span></p></div></div></section>';
      }
      # our work: the websites we built as cards (the first, our best, is the wide one), then the dashboard; their full story is on the website service's page
      my $work_card = sub { my ($w, $cls) = @_;
        qq{<li class="ag-work-card$cls"><a class="fw-shot" href="$w->{url}{$l}"><img src="$w->{img}" alt="} . esc($w->{alt}{$l}) . qq{" width="$w->{w}" height="$w->{h}" loading="lazy" decoding="async"></a>}
        . '<div class="ag-work-t"><p class="fw-tag">' . esc($w->{tag}{$l}) . '</p><h3 class="fw-name">' . esc($w->{name}{$l}) . '</h3><p>' . esc($w->{text}{$l}) . '</p>'
        . '<div class="bz-btns"><a class="bz-btn bz-pri" href="' . $w->{url}{$l} . '">' . esc($w->{btn}{$l}) . ' ' . icon('arrow', 'flip') . '</a>'
        . ($w->{dash} ? '<a class="bz-btn bz-ghost" href="' . $w->{dash}{url}{$l} . '">' . esc($w->{dash}{btn}{$l}) . '</a>' : '') . '</div></div></li>' };
      my ($web) = grep { $_->{key} eq 'restaurant-website' } @tools;
      my $worksec = @work ? qq{<section class="bz-sec fw-band" id="work" aria-labelledby="work-title"><div class="wrap">} . $head->('work-title', T($l, 'biz_work_eyebrow'), T($l, 'biz_work_title'), T($l, 'biz_work_sub'), $num->(3))
        . '<ul class="ag-workgrid">' . join('', map { $work_card->($work[$_], $_ == 0 ? ' best' : '') } 0 .. $#work) . ($BIZ->{dashboard} ? $work_card->($BIZ->{dashboard}, '') : '') . '</ul>'
        . ($web ? '<p class="ag-more"><a class="bz-link" href="' . $surl->($web) . '#work">' . T($l, 'biz_more') . ': ' . esc($web->{name}{$l}) . ' ' . icon('arrow', 'flip') . '</a></p>' : '') . '</div></section>' : '';
      # the tools in short: a card each, how they follow the marketing (the journey), and the free tool, the guide and the pages per kind of place
      my $g1 = ($BIZ->{guides} // [])->[0];
      my $toolgrid = '<ul class="ag-toolgrid">' . join('', map { my $s = $_; '<li' . ($s->{featured} ? ' class="main"' : '') . '><a href="' . $surl->($s) . '"><span class="bz-ic">' . icon($s->{icon}) . '</span><b>' . esc($s->{name}{$l}) . '</b>'
        . '<small>' . esc($s->{short}{$l}) . '</small>' . icon('arrow', 'ag-go flip') . '</a></li>' } @tools) . '</ul>';
      my @steps = @{ $BIZ->{journey}{steps} };
      my $flow = '<ol class="ag-flow">' . join('', map { '<li><span class="ag-n" aria-hidden="true">' . $num->($_ + 1) . '</span><b>' . esc($steps[$_]{title}{$l}) . '</b><span>' . esc($steps[$_]{text}{$l}) . '</span></li>' } 0 .. $#steps) . '</ol>';
      my @extra = (($BIZ->{tool} ? [path_for($l, '/business/qr-menu-generator/'), 'qr', T($l, 'qr_band_title')] : ()), ($g1 ? [path_for($l, "/business/$g1->{key}/"), 'page', esc($g1->{band}{title}{$l})] : ()),
        (map { [path_for($l, "/business/$_->{key}/"), $_->{icon}, esc($_->{name}{$l})] } @{ $BIZ->{audiences} // [] }));
      my $extras = '<ul class="ag-extras">' . join('', map { qq{<li><a href="$_->[0]">} . icon($_->[1]) . "<span>$_->[2]</span>" . icon('arrow', 'flip') . '</a></li>' } @extra) . '</ul>';
      # the plans in short: name, price and for whom; what each holds folds open
      my $plans = '<ul class="bz-plans">' . join('', map { my $p = $_;
        '<li class="bz-plan' . ($p->{featured} ? ' bz-plan-main' : '') . '">' . ($p->{featured} ? '<span class="bz-tag">' . T($l, 'biz_plan_tag') . '</span>' : '')
        . '<h3>' . esc($p->{name}{$l}) . '</h3><p class="bz-price">' . esc($p->{price}{$l}) . '</p><p class="bz-note">' . esc($p->{note}{$l}) . '</p>'
        . '<details class="ag-plan-more"><summary>' . T($l, 'biz_plan_more') . '</summary><ul class="bz-list">' . join('', map { '<li>' . icon('check') . '<span>' . esc($_->{$l}) . '</span></li>' } @{ $p->{features} }) . '</ul></details>'
        . '<a class="bz-btn ' . ($p->{featured} ? 'bz-pri' : 'bz-ghost') . '" href="#join" data-track="business_plan_click" data-plan="' . $p->{key} . '" data-plan-name="' . esc($p->{name}{$l} . ' · ' . $p->{price}{$l}) . '">' . T($l, 'biz_plan_cta') . '</a></li>' } @{ $BIZ->{plans} }) . '</ul>';
      my $plans_note = $BIZ->{plansNote} ? '<p class="ag-plans-note">' . icon('megaphone') . '<span>' . esc($BIZ->{plansNote}{$l}) . '</span></p>' : '';
      my $req = ' <span class="req" aria-hidden="true">*</span>';
      my $opts = join '', map { qq{<option value="$_->[0]">} . T($l, $_->[1]) . '</option>' } (['restaurant', 'f_restaurant'], ['cafe', 'f_cafe'], ['cloud-kitchen', 'f_cloud'], ['food-truck', 'f_truck'], ['bakery', 'f_bakery'], ['other', 'f_other']);
      my $svc_checks = join '', map { '<label class="check"><input type="checkbox" name="services" value="' . esc($_->{name}{$l}) . '"><span>' . esc($_->{name}{$l}) . '</span></label>' } @svc;   # nothing ticked in advance: a request shows only what the restaurant chose
      my @qa = map { [esc($_->{q}{$l}), esc($_->{a}{$l})] } @{ $BIZ->{faq} };
      my $body = $top . $mani . <<"HTML";
<section class="bz-sec ag-services" id="services" aria-labelledby="svc-title"><div class="wrap">
@{[ $head->('svc-title', T($l, 'biz_svc_eyebrow'), T($l, 'biz_svc_title'), T($l, 'biz_svc_sub'), $num->(1)) ]}
$panels
</div></section>
$gallery
$worksec
<section class="bz-sec ag-tools" id="tools" aria-labelledby="tools-title"><div class="wrap">
@{[ $head->('tools-title', T($l, 'biz_tools_eyebrow'), T($l, 'biz_tools_title'), T($l, 'biz_tools_sub'), $num->(4)) ]}
$toolgrid
<h3 class="ag-sub" id="how">@{[ esc($BIZ->{journey}{title}{$l}) ]}</h3>
$flow
$extras
</div></section>
<section class="bz-sec bz-alt" id="plans" aria-labelledby="plans-title"><div class="wrap">
@{[ $head->('plans-title', T($l, 'biz_plans_eyebrow'), T($l, 'biz_plans_title'), T($l, 'biz_plans_sub'), $num->(5)) ]}
$plans
$plans_note
</div></section>
<section class="bz-sec ag-contact" id="join" aria-labelledby="form-title"><div class="wrap bz-join">
<div class="bz-join-copy"><p class="bz-eyebrow"><span class="n" aria-hidden="true">@{[ $num->(6) ]}</span>Foodidu Business</p><h2 id="form-title">@{[ T($l, 'biz_form_title') ]}</h2><p>@{[ T($l, 'biz_form_text') ]}</p>@{[ $ticks->(qw(biz_form_t1 biz_form_t2 biz_form_t3)) ]}@{[ biz_wa_link($l, 'info', 'bz-btn bz-wa', T($l, 'biz_wa_btn')) ]}</div>
<div class="form-card">
<p class="bz-form-sub"><b>@{[ T($l, 'biz_form_time') ]}</b> · @{[ T($l, 'p_form_sub') ]}</p>
<form id="vendor-application-form" novalidate>
<input type="hidden" id="f-plan" name="plan" value="">
<p class="bz-chosen" id="f-plan-chosen" hidden><span>@{[ T($l, 'f_plan') ]}</span><b></b><button type="button" aria-label="@{[ T($l, 'f_plan_clear') ]}">×</button></p>
<div class="form-grid">
<div class="field"><label for="f-business">@{[ T($l, 'f_business') ]}$req</label><input id="f-business" name="businessName" required maxlength="200" autocomplete="organization"></div>
<div class="field"><label for="f-contact">@{[ T($l, 'f_contact') ]}$req</label><input id="f-contact" name="contactPerson" required maxlength="200" autocomplete="name" pattern="^[\\p{L}\\s\\-]+\$" aria-describedby="f-contact-hint"><span class="hint" id="f-contact-hint">@{[ T($l, 'f_contact_hint') ]}</span></div>
<div class="field"><label for="f-phone">@{[ T($l, 'f_phone_wa') ]}$req</label><input id="f-phone" name="phone" type="tel" required maxlength="40" autocomplete="tel" inputmode="tel"></div>
<div class="field"><label for="f-type">@{[ T($l, 'f_type') ]} <span class="opt">@{[ T($l, 'f_opt') ]}</span></label><select id="f-type" name="businessType"><option value="">@{[ T($l, 'f_type_ph') ]}</option>$opts</select></div>
<fieldset class="field full checks"><legend data-name="@{[ T($l, 'f_services') ]}">@{[ T($l, 'f_services') ]} <span class="opt">@{[ T($l, 'f_opt') ]}</span></legend>$svc_checks</fieldset>
<div class="field full"><label for="f-desc">@{[ T($l, 'f_notes') ]} <span class="opt">@{[ T($l, 'f_opt') ]}</span></label><textarea id="f-desc" name="description" rows="3" maxlength="2500" placeholder="@{[ T($l, 'f_desc_ph') ]}"></textarea></div>
</div>
<div class="form-foot"><button class="bz-btn bz-pri" type="submit">@{[ T($l, 'f_submit') ]} @{[ icon('arrow', 'flip') ]}</button><small>@{[ T($l, 'f_privacy') ]} <a href="@{[ path_for($l, '/privacy-policy/') ]}">@{[ T($l, 'privacy') ]}</a></small></div>
<p class="form-status" id="form-status" role="status" tabindex="-1" hidden></p>
</form>
</div>
</div></section>
@{[ $faq->('bfaq-title', $num->(7), @qa) ]}
HTML
      layout(lang => $l, key => '/business/', title => $BIZ->{seo}{$l}{title}, desc => $BIZ->{seo}{$l}{description}, body => $body, skin => 'biz', lastmod => mdate($BIZ_FILE), bodyclass => 'bz-home',
        crumbs => $crumbs, og => "/img/og/biz-home-$l.jpg", fd => { formUrl => $FORM_URL, api => $SITE_API },
        ld => [ { '@type' => 'ItemList', name => 'Foodidu Business', itemListElement => [ map { my $i = $_; { '@type' => 'ListItem', position => $i + 1, name => $svc[$i]{name}{$l}, ($has_page->($svc[$i]) ? (url => absu($surl->($svc[$i]))) : ()) } } 0 .. $#svc ] },
          { '@type' => 'OfferCatalog', '@id' => absu($burl) . '#plans', name => 'Foodidu Business: ' . T($l, 'biz_plans_eyebrow'), itemListElement => [ map { my $p = $_;
            +{ '@type' => 'Offer', name => $p->{name}{$l}, description => "$p->{price}{$l}. $p->{note}{$l}", ($p->{price}{en} =~ /^free$/i ? (price => '0', priceCurrency => 'EGP') : ()),
              seller => { '@id' => "$SITE/business/#org" }, 
              itemOffered => { '@type' => 'Service', name => "Foodidu Business $p->{name}{en}", description => join('; ', map { $_->{$l} } @{ $p->{features} }) } } } @{ $BIZ->{plans} } ] },
          faq_ld(@qa) ]);
    }

    # one page per service
    my %hero_mock = ('loyalty-program' => ['card'], 'qr-menu' => ['phone', 'stand'], 'restaurant-website' => ['web'], 'google-maps' => ['maps'], visibility => ['ticket']);
    for my $s (grep { $has_page->($_) } @svc) {
      my $url = $surl->($s);
      my $crumbs = [[T($l, 'home'), path_for($l, '/')], ['Foodidu Business', $burl], [$s->{name}{$l}, $url]];
      my $m = $hero_mock{$s->{key}};
      my $tk = $m && $m->[0] eq 'ticket';   # the code ticket: Didu below it, on the other side, so it does not cover the offer
      my $back = $s->{photo} ? '<figure class="ag-fr ag-back">' . $photo->($s->{photo}, 1) . '</figure>' : '';   # the service's photo, behind its drawn example
      my $visual = $m ? '<div class="bz-duo n' . scalar(@$m) . ($tk ? ' n-ticket' : '') . ($back ? ' has-back' : '') . '">' . $back . join('', map { biz_mock($l, $_) } @$m)
        . ($back ? '' : '<img class="bz-didu ' . ($tk ? 'at-end' : 'at-start') . '" src="/img/mascot/didu-point.svg" alt="" width="120" height="120">') . '</div>' : '<span class="bz-ic bz-ic-xl">' . icon($s->{icon}) . '</span>';
      my $guide = $s->{guide} ? qq{<section class="bz-sec bz-alt" aria-labelledby="guide-title"><div class="wrap">} . $head->('guide-title', esc($s->{name}{$l}), esc($s->{guide}{title}{$l}), esc($s->{guide}{intro}{$l}))
        . '<ol class="bz-guide">' . join('', map { '<li><h3>' . esc($_->{title}{$l}) . '</h3><p>' . esc($_->{text}{$l}) . '</p></li>' } @{ $s->{guide}{items} }) . '</ol></div></section>' : '';
      my $about = $s->{about} ? qq{<section class="bz-sec" aria-labelledby="about-title"><div class="wrap bz-about"><h2 id="about-title">} . esc($s->{about}{title}{$l}) . '</h2><div>'
        . join('', map { '<p>' . esc($_->{$l}) . '</p>' } @{ $s->{about}{text} }) . '</div></div></section>' : '';
      my $feats = '<ul class="bz-feats">' . join('', map { '<li><div class="bz-ttl"><span class="bz-ic">' . icon('check') . '</span><h3>' . esc($_->{title}{$l}) . '</h3></div><p>' . esc($_->{text}{$l}) . '</p></li>' } @{ $s->{features} }) . '</ul>';
      my $others = '<ul class="bz-cards">' . join('', map { my $o = $_;
        '<li><div class="bz-ttl"><span class="bz-ic">' . icon($o->{icon}) . '</span><h3><a href="' . ($has_page->($o) ? $surl->($o) : "$burl#svc-$o->{key}") . '">' . esc($o->{name}{$l}) . '</a></h3></div><p>' . esc($o->{short}{$l}) . '</p></li>' } grep { $_ ne $s } @svc) . '</ul>';
      # the newest features, first and marked "new"
      my $hl = $s->{highlight} ? '<div class="bz-hl">' . $head->('hl-title', T($l, 'biz_new'), esc($s->{highlight}{title}{$l}), esc($s->{highlight}{intro}{$l}))
        . '<ul class="bz-feats">' . join('', map { '<li><span class="bz-tag">' . T($l, 'biz_new') . '</span><div class="bz-ttl"><span class="bz-ic">' . icon($_->{icon}) . '</span><h3>' . esc($_->{title}{$l}) . '</h3></div><p>' . esc($_->{text}{$l}) . '</p></li>' } @{ $s->{highlight}{items} }) . '</ul>'
        . '<p class="bz-hl-cta">' . ($BIZ->{demo} ? '<a class="bz-btn bz-pri" href="' . path_for($l, '/business/menu-demo/') . '?t=7">' . esc($BIZ->{demo}{btn}{$l}) . ' ' . icon('arrow', 'flip') . '</a>' : '')
        . biz_wa_link($l, 'menu', 'bz-btn bz-wa', esc($s->{highlight}{cta}{$l})) . '</p>' . ($BIZ->{demo} ? '<p class="bz-hl-note">' . esc($BIZ->{demo}{note}{$l}) . '</p>' : '') . '</div>' : '';
      my @qa = map { [esc($_->{q}{$l}), esc($_->{a}{$l})] } @{ $s->{faq} };
      my @sw = grep { $_->{service} eq $s->{key} } @work;   # what we built for this service, first thing under the hero
      my $worksec = @sw ? qq{<section class="bz-sec fw-band" id="work" aria-labelledby="work-title"><div class="wrap">}
        . $head->('work-title', T($l, 'biz_work_eyebrow'), (@sw > 1 ? T($l, 'biz_work_title') : esc($sw[0]{example}{$l})), T($l, 'biz_work_sub')) . $work_list->(@sw) . ($BIZ->{dashboard} && $BIZ->{dashboard}{service} eq $s->{key} ? $dash_case->(@sw % 2) : '') . '</div></section>' : '';
      # real restaurant pages on Foodidu (services "examples": brand keys), to show what the restaurant's page looks like
      my $ex = $s->{examples};
      $worksec .= qq{<section class="bz-sec fw-band" id="examples" aria-labelledby="ex-title"><div class="wrap">} . $head->('ex-title', T($l, 'biz_examples'), esc($ex->{title}{$l}), esc($ex->{text}{$l}))
        . '<ul class="bz-cards bz-ex">' . join('', map { my $bd = $BYKEY{$_} // die "business.json: there is no brand \"$_\" in brands.json\n";
            '<li><a href="' . brand_url($bd, $l) . '"><span class="bz-ex-logo"><img ' . logo_attrs($bd->{logo}, 52) . ' alt="" width="52" height="52" loading="lazy" decoding="async"></span>'
            . '<span class="t"><b>' . esc($bd->{name}{$l}) . '</b><small>' . esc($bd->{offer}{$l}) . '</small></span>' . icon('arrow', 'flip') . '</a></li>' } @{ $ex->{brands} }) . '</ul></div></section>' if $ex;
      my $band = $s->{key} eq 'qr-menu' && $toolband ? qq{<section class="bz-sec" style="padding-top:0"><div class="wrap">$toolband</div></section>} : '';
      my ($sg) = grep { ($_->{for} // '') eq $s->{key} } @{ $BIZ->{guides} // [] };   # a guide written for this service
      $band .= qq{<section class="bz-sec" style="padding-top:0"><div class="wrap">} . '<div class="bz-toolband bz-guideband" style="margin-top:0"><img src="/img/mascot/didu-point.svg" alt="" width="110" height="110" loading="lazy"><div><h2>' . esc($sg->{band}{title}{$l}) . '</h2><p>' . esc($sg->{band}{text}{$l}) . '</p></div>'
        . '<a class="bz-btn bz-pri" href="' . path_for($l, "/business/$sg->{key}/") . '">' . esc($sg->{band}{btn}{$l}) . ' ' . icon('arrow', 'flip') . '</a></div></div></section>' if $sg;
      my $body = $hero->($crumbs, $s->{name}{$l}, $s->{h1}{$l}, $s->{lede}{$l}, $visual, { 'google-maps' => 'maps', 'qr-menu' => 'menu' }->{$s->{key}}) . $worksec . $about . $guide . $band . <<"HTML";
<section class="bz-sec bz-alt" aria-labelledby="feat-title"><div class="wrap">
$hl
@{[ $head->('feat-title', esc($s->{name}{$l}), T($l, 'biz_feats_title')) ]}
$feats
</div></section>
<section class="bz-sec" aria-labelledby="how-title"><div class="wrap">
@{[ $head->('how-title', '', T($l, 'biz_how_title')) ]}
@{[ $steps->($s->{steps}) ]}
</div></section>
$cta
<section class="bz-sec bz-alt" aria-labelledby="more-title"><div class="wrap">
@{[ $head->('more-title', 'Foodidu Business', T($l, 'biz_other_title')) ]}
$others
</div></section>
@{[ $faq->('sfaq-title', @qa) ]}
HTML
      my $t = $s->{seo}{$l}{title};
      layout(lang => $l, key => "/business/$s->{key}/", title => (length($t) + 10 <= 65 ? "$t | Foodidu" : $t), desc => $s->{seo}{$l}{description}, body => $body, skin => 'biz', lastmod => biz_date($l, "services:$s->{key}", ($s->{highlight} ? "demo" : ())),
        crumbs => $crumbs, og => "/img/og/biz-$s->{key}-$l.jpg",
        ld => [ { '@type' => 'Service', name => $s->{name}{$l}, serviceType => $s->{name}{en}, description => $s->{seo}{$l}{description}, url => absu($url),
          provider => { '@id' => "$SITE/business/#org" }, areaServed => { '@type' => 'Country', name => 'Egypt' } }, faq_ld(@qa) ]);
    }

    # one page per kind of place (cafés, cloud kitchens): what is different about it and which services fit, with the quick form
    my %svc_by = map { ($_->{key} => $_) } @svc;
    my %aud_type = (cafes => 'cafe', 'cloud-kitchens' => 'cloud-kitchen');   # the form's businessType values
    for my $au (@{ $BIZ->{audiences} // [] }) {
      my $url = path_for($l, "/business/$au->{key}/");
      my $crumbs = [[T($l, 'home'), path_for($l, '/')], ['Foodidu Business', $burl], [$au->{name}{$l}, $url]];
      my $back = $au->{photo} ? '<figure class="ag-fr ag-back">' . $photo->($au->{photo}, 1) . '</figure>' : '';
      my $visual = '<div class="bz-duo n' . scalar(@{ $au->{visual} }) . ($back ? ' has-back' : '') . '">' . $back . join('', map { biz_mock($l, $_) } @{ $au->{visual} })
        . ($back ? '' : '<img class="bz-didu at-start" src="/img/mascot/didu-point.svg" alt="" width="120" height="120">') . '</div>';
      my $why = qq{<section class="bz-sec" aria-labelledby="why-title"><div class="wrap">} . $head->('why-title', esc($au->{name}{$l}), esc($au->{why}{title}{$l}))
        . '<ol class="bz-guide two">' . join('', map { '<li><h3>' . esc($_->{title}{$l}) . '</h3><p>' . esc($_->{text}{$l}) . '</p></li>' } @{ $au->{why}{items} }) . '</ol></div></section>';
      my $g0 = ($BIZ->{guides} // [])->[0];
      my $ideas = $au->{ideas} ? qq{<section class="bz-sec" aria-labelledby="ideas-title" style="padding-top:0"><div class="wrap">} . $head->('ideas-title', esc($au->{name}{$l}), esc($au->{ideas}{title}{$l}))
        . '<ul class="bz-feats">' . join('', map { '<li><div class="bz-ttl"><span class="bz-ic">' . icon('check') . '</span><h3>' . esc($_->{title}{$l}) . '</h3></div><p>' . esc($_->{text}{$l}) . '</p></li>' } @{ $au->{ideas}{items} }) . '</ul>'
        . ($g0 ? '<p class="bz-more-link"><a class="bz-link" href="' . path_for($l, "/business/$g0->{key}/") . '">' . esc($g0->{band}{title}{$l}) . ' ' . icon('arrow', 'flip') . '</a></p>' : '') . '</div></section>' : '';
      my $tools = '<ul class="bz-cards">' . join('', map { my $o = $svc_by{$_->{service}} or die "audience $au->{key}: no service $_->{service}\n";
        '<li><div class="bz-ttl"><span class="bz-ic">' . icon($o->{icon}) . '</span><h3>' . ($has_page->($o) ? '<a href="' . $surl->($o) . '">' . esc($o->{name}{$l}) . '</a>' : esc($o->{name}{$l})) . '</h3></div><p>' . esc($_->{text}{$l}) . '</p></li>' } @{ $au->{tools} }) . '</ul>';
      my $more = '<ul class="bz-cards">' . join('', map { '<li><div class="bz-ttl"><span class="bz-ic">' . icon($_->{icon}) . '</span><h3><a href="' . path_for($l, "/business/$_->{key}/") . '">' . esc($_->{name}{$l}) . '</a></h3></div><p>' . esc($_->{seo}{$l}{description}) . '</p></li>' } grep { $_ ne $au } @{ $BIZ->{audiences} })
        . '<li><div class="bz-ttl"><span class="bz-ic">' . icon('store') . '</span><h3><a href="' . $burl . '#services">' . T($l, 'biz_all_svc') . '</a></h3></div><p>' . esc($BIZ->{seo}{$l}{description}) . '</p></li></ul>';
      my @qa = map { [esc($_->{q}{$l}), esc($_->{a}{$l})] } @{ $au->{faq} };
      my $band = $au->{key} eq 'cafes' && $toolband ? qq{<section class="bz-sec" style="padding-top:0"><div class="wrap">$toolband</div></section>} : '';
      my $body = $hero->($crumbs, $au->{name}{$l}, $au->{h1}{$l}, $au->{lede}{$l}, $visual, undef, $quick->($aud_type{$au->{key}})) . $why . $ideas . <<"HTML" . $band . $cta . <<"HTML2";
<section class="bz-sec bz-alt" aria-labelledby="tools-title"><div class="wrap">
@{[ $head->('tools-title', esc($au->{name}{$l}), T($l, 'biz_aud_tools')) ]}
$tools
</div></section>
HTML
<section class="bz-sec bz-alt" aria-labelledby="more-title"><div class="wrap">
@{[ $head->('more-title', 'Foodidu Business', T($l, 'biz_aud_more')) ]}
$more
</div></section>
@{[ $faq->('afaq-title', @qa) ]}
HTML2
      layout(lang => $l, key => "/business/$au->{key}/", title => $au->{seo}{$l}{title}, desc => $au->{seo}{$l}{description}, body => $body, skin => 'biz', lastmod => biz_date($l, "audiences:$au->{key}"),
        crumbs => $crumbs, og => "/img/og/biz-home-$l.jpg", fd => { formUrl => $FORM_URL, api => $SITE_API, quickNote => ($BIZ->{quick} ? $BIZ->{quick}{note}{$l} : '') },
        ld => [ { '@type' => 'Service', name => "Foodidu Business " . ($l eq 'en' ? lcfirst $au->{name}{$l} : $au->{name}{$l}), serviceType => 'Restaurant marketing', description => $au->{seo}{$l}{description}, url => absu($url),
          audience => { '@type' => 'BusinessAudience', audienceType => $au->{name}{en} =~ s/^For //r }, provider => { '@id' => "$SITE/business/#org" }, areaServed => { '@type' => 'Country', name => 'Egypt' } }, faq_ld(@qa) ]);
    }

    # guides for restaurant owners (data/business.json "guides"): a real article built from its sections
    # (cards, ideas, weeks, phrases, table, sheet), with the quick form, links to the services and to the other guides
    my @guides = @{ $BIZ->{guides} // [] };
    my $guide_band = sub { my ($g, $img) = @_; '<div class="bz-toolband bz-guideband"><img src="/img/mascot/' . ($img // 'didu-party') . '.svg" alt="" width="110" height="110" loading="lazy"><div><h2>' . esc($g->{band}{title}{$l}) . '</h2><p>' . esc($g->{band}{text}{$l}) . '</p></div>'
      . '<a class="bz-btn bz-pri" href="' . path_for($l, "/business/$g->{key}/") . '">' . esc($g->{band}{btn}{$l}) . ' ' . icon('arrow', 'flip') . '</a></div>' };
    my $printbtn = sub { my ($sec) = @_; $sec->{print} ? qq{<p class="bz-print"><button class="bz-btn bz-pri" type="button" data-print="$sec->{id}">} . icon('print') . ' ' . esc($sec->{print}{$l}) . '</button></p>' : '' };
    my %part = (
      cards => sub { my ($sec) = @_; '<ol class="bz-guide' . (@{ $sec->{items} } == 4 ? ' two' : '') . '">' . join('', map { '<li><h3>' . esc($_->{title}{$l}) . '</h3><p>' . esc($_->{text}{$l}) . '</p></li>' } @{ $sec->{items} }) . '</ol>'
        . ($sec->{example} ? '<div class="bz-example"><h3>' . esc($sec->{example}{title}{$l}) . '</h3><ul>' . join('', map { '<li>' . esc($_->{$l}) . '</li>' } @{ $sec->{example}{lines} }) . '</ul></div>' : '') },
      ideas => sub { my ($sec) = @_; '<ol class="bz-ideas">' . join('', map { my $i = $_; my $o = $sec->{items}[$i]; my $sv = $o->{service} ? $svc_by{$o->{service}} : undef;
        '<li><span class="n" aria-hidden="true">' . $num->($i + 1) . '</span><div><h3>' . esc($o->{title}{$l}) . '</h3><p>' . esc($o->{text}{$l}) . '</p>'
        . ($o->{tip} ? '<p class="tip">' . icon('info') . '<span>' . esc($o->{tip}{$l}) . '</span></p>' : '')
        . ($sv ? '<a class="bz-link" href="' . ($has_page->($sv) ? $surl->($sv) : "$burl#svc-$sv->{key}") . '">' . T($l, 'biz_more') . ': ' . esc($sv->{name}{$l}) . ' ' . icon('arrow', 'flip') . '</a>' : '')
        . '</div></li>' } 0 .. $#{ $sec->{items} }) . '</ol>' },
      weeks => sub { my ($sec) = @_; '<div class="bz-weeks">' . join('', map { '<article><h3>' . esc($_->{title}{$l}) . '</h3><ul>' . join('', map { '<li><span class="box" aria-hidden="true"></span>' . esc($_->{$l}) . '</li>' } @{ $_->{tasks} }) . '</ul></article>' } @{ $sec->{weeks} }) . '</div>' . $printbtn->($sec) },
      phrases => sub { my ($sec) = @_; '<ul class="bz-phrases">' . join('', map { '<li>' . esc($_->{$l}) . '</li>' } @{ $sec->{items} }) . '</ul>' },
      table => sub { my ($sec) = @_; '<div class="bz-table-wrap"><table class="bz-table"><thead><tr>' . join('', map { '<th scope="col">' . esc($_->{$l}) . '</th>' } @{ $sec->{head} }) . '</tr></thead><tbody>'
        . join('', map { my $r = $_; '<tr>' . join('', map { ($_ == 0 ? '<th scope="row">' : '<td>') . '<bdi>' . esc($r->[$_]{$l}) . '</bdi>' . ($_ == 0 ? '</th>' : '</td>') } 0 .. $#$r) . '</tr>' } @{ $sec->{rows} }) . '</tbody></table></div>'
        . ($sec->{note} ? '<p class="bz-tnote">' . icon('info') . '<span>' . esc($sec->{note}{$l}) . '</span></p>' : '') },
      sheet => sub { my ($sec) = @_; '<div class="bz-table-wrap"><table class="bz-table bz-sheet"><thead><tr>' . join('', map { '<th scope="col">' . esc($_->{$l}) . '</th>' } @{ $sec->{cols} }) . '</tr></thead><tbody>'
        . join('', map { '<tr>' . ('<td></td>' x scalar @{ $sec->{cols} }) . '</tr>' } 1 .. $sec->{rows}) . '</tbody></table></div>' . $printbtn->($sec) },
    );
    for my $g (@guides) {
      my $url = path_for($l, "/business/$g->{key}/");
      my $crumbs = [[T($l, 'home'), path_for($l, '/')], ['Foodidu Business', $burl], [$g->{name}{$l}, $url]];
      my $visual = '<div class="bz-goals"><img src="/img/mascot/didu-point.svg" alt="" width="120" height="120"><ul>' . join('', map { my $i = $_; my $o = $g->{goals}[$i];
        '<li><span class="bz-ic">' . icon($o->{icon}) . '</span><span class="n">' . $num->($i + 1) . '</span><b>' . esc($o->{text}{$l}) . '</b></li>' } 0 .. $#{ $g->{goals} }) . '</ul></div>';
      my @secs = @{ $g->{sections} };
      my $toc = '<nav class="bz-toc" aria-label="' . T($l, 'biz_guide_toc') . '"><b>' . T($l, 'biz_guide_toc') . '</b><ol>' . join('', map { qq{<li><a href="#$_->{id}">} . esc($_->{title}{$l}) . '</a></li>' } @secs) . '<li><a href="#faq">' . T($l, 'faq_title') . '</a></li></ol></nav>';
      my $parts = join "\n", map { my $i = $_; my $sec = $secs[$i]; my $render = $part{$sec->{type}} or die "guide $g->{key}: unknown section type $sec->{type}\n";
        qq{<section class="bz-sec} . ($i % 2 ? ' bz-alt' : '') . qq{" id="$sec->{id}" aria-labelledby="$sec->{id}-title"><div class="wrap">} . ($i == 0 ? $toc : '')
        . $head->("$sec->{id}-title", esc($g->{name}{$l}), esc($sec->{title}{$l}), ($sec->{intro} ? esc($sec->{intro}{$l}) : ''), $num->($i + 1)) . $render->($sec) . '</div></section>' } 0 .. $#secs;
      my $types = $g->{types} && @{ $BIZ->{audiences} // [] } ? qq{<section class="bz-sec" aria-labelledby="types-title"><div class="wrap">} . $head->('types-title', 'Foodidu Business', esc($g->{types}{title}{$l}))
        . '<ul class="bz-cards">' . join('', map { '<li><div class="bz-ttl"><span class="bz-ic">' . icon($_->{icon}) . '</span><h3><a href="' . path_for($l, "/business/$_->{key}/") . '">' . esc($_->{name}{$l}) . '</a></h3></div><p>' . esc($_->{seo}{$l}{description}) . '</p></li>' } @{ $BIZ->{audiences} }) . '</ul></div></section>' : '';
      my @others = grep { $_ ne $g } @guides;
      my $more = @others ? qq{<section class="bz-sec" aria-labelledby="more-guides"><div class="wrap">} . $head->('more-guides', 'Foodidu Business', T($l, 'biz_guide_more'))
        . '<ul class="bz-cards">' . join('', map { '<li><div class="bz-ttl"><span class="bz-ic">' . icon('page') . '</span><h3><a href="' . path_for($l, "/business/$_->{key}/") . '">' . esc($_->{name}{$l}) . '</a></h3></div><p>' . esc($_->{seo}{$l}{description}) . '</p></li>' } @others) . '</ul></div></section>' : '';
      my @qa = map { [esc($_->{q}{$l}), esc($_->{a}{$l})] } @{ $g->{faq} };
      my $body = $hero->($crumbs, $g->{pill}{$l}, $g->{h1}{$l}, $g->{lede}{$l}, $visual, undef, $quick->()) . "$parts\n$types\n$more\n$cta\n" . $faq->('gfaq-title', $num->(@secs + 1), @qa);
      my $t = $g->{seo}{$l}{title};
      layout(lang => $l, key => "/business/$g->{key}/", title => (length($t) + 10 <= 65 ? "$t | Foodidu" : $t), desc => $g->{seo}{$l}{description}, body => $body, skin => 'biz', lastmod => (sort $g->{published}, biz_date($l, "guides:$g->{key}"))[-1],
        crumbs => $crumbs, og => "/img/og/biz-home-$l.jpg", fd => { formUrl => $FORM_URL, api => $SITE_API, quickNote => ($BIZ->{quick} ? $BIZ->{quick}{note}{$l} : '') },
        ld => [ { '@type' => 'Article', headline => $g->{h1}{$l}, description => $g->{seo}{$l}{description}, inLanguage => $l, datePublished => $g->{published}, dateModified => (sort $g->{published}, biz_date($l, "guides:$g->{key}"))[-1],
          author => { '@id' => "$SITE/business/#org" }, publisher => { '@id' => "$SITE/business/#org" }, mainEntityOfPage => { '@id' => absu($url) . '#webpage' }, image => absu("/img/og/biz-home-$l.jpg") }, faq_ld(@qa) ]);
    }

    # the demo QR menu (data/menu-demo.json): a made-up restaurant with every QR menu feature, run by static/js/menu-demo.js.
    # noindex: it is a product demo, not a real restaurant, and the page says so at the top. Photos: free Unsplash photos.
    if (-f "$ROOT/data/menu-demo.json") {
      my $M = JSON::PP->new->utf8->decode(slurp("$ROOT/data/menu-demo.json", 1));
      my $u = sub { $M->{ui}{$_[0]}{$l} };
      my $price = sub { (my $p = $u->('egp')) =~ s/\{n\}/$_[0]/; $p };
      my $other = path_for($l eq 'ar' ? 'en' : 'ar', '/business/menu-demo/');
      my $qrm = path_for($l, '/business/qr-menu/');
      my $img = sub { "/img/menu-demo/$_[0]" };
      my $users = '<svg class="icon" viewBox="0 0 24 24" aria-hidden="true"><circle cx="9" cy="8" r="3.2"/><path d="M3 19c.6-3.3 3-5 6-5s5.4 1.7 6 5"/><path d="M16 5.2a3 3 0 0 1 0 5.6M18 14.4c1.6.7 2.6 2.3 3 4.6"/></svg>';
      my @all = map { @{ $_->{items} } } @{ $M->{categories} };
      my %items = map { my $i = $_; ($i->{id} => { n => $i->{name}{$l}, p => $i->{price}, img => $img->($i->{img}), ($i->{desc} ? (d => $i->{desc}{$l}) : ()),
        ($i->{tags} ? (t => [ map { [$_, $M->{ui}{tags}{$_}{$l}] } @{ $i->{tags} } ]) : ()), ($i->{suggest} ? (s => $i->{suggest}) : ()) }) } @all, @{ $M->{extras} // [] };
      my $tags = sub { my ($i) = @_; $i->{tags} ? '<div class="md-tags">' . join('', map { qq{<span class="md-tag t-$_">} . esc($M->{ui}{tags}{$_}{$l}) . '</span>' } @{ $i->{tags} }) . '</div>' : '' };
      my $qty = sub { my ($i) = @_; qq{<span class="md-qty" data-id="$i->{id}"><button class="md-plus" type="button" data-add="$i->{id}" aria-label="} . esc($u->('add') . ' ' . $i->{name}{$l}) . '">+</button></span>' };
      my @pop = grep { grep { $_ eq 'popular' } @{ $_->{tags} // [] } } @all;
      my $chips = join '', ((@pop ? qq{<a href="#cat-popular" data-cat="popular">} . esc($u->('popular')) . '</a>' : ()), map { qq{<a href="#cat-$_->{key}" data-cat="$_->{key}">} . esc($_->{name}{$l}) . '</a>' } @{ $M->{categories} });
      my $popular = @pop ? qq{<section class="md-cat md-popsec" id="cat-popular" data-cat="popular"><h2>} . esc($u->('popular')) . '</h2><ul class="md-carousel">' . join('', map { my $i = $_;
        qq{<li class="md-pc"><button class="md-pc-pic" type="button" data-open="$i->{id}" tabindex="-1" aria-hidden="true"><img src="} . $img->($i->{img}) . qq{" alt="" width="600" height="600" loading="lazy"></button><div class="md-pc-b"><h3><button class="md-iname" type="button" data-open="$i->{id}">} . esc($i->{name}{$l}) . '</button></h3>'
        . '<div class="md-pc-r"><b class="md-price">' . $price->($i->{price}) . '</b>' . $qty->($i) . '</div></div></li>' } @pop) . '</ul></section>' : '';
      my $cats = join '', map { my $c = $_;
        qq{<section class="md-cat" id="cat-$c->{key}" data-cat="$c->{key}"><h2>} . esc($c->{name}{$l}) . '</h2><ul class="md-items">' . join('', map { my $i = $_;
          qq{<li class="md-item" data-id="$i->{id}"><div class="md-txt"><h3><button class="md-iname" type="button" data-open="$i->{id}">} . esc($i->{name}{$l}) . '</button></h3>'
          . ($i->{desc} ? '<p>' . esc($i->{desc}{$l}) . '</p>' : '') . $tags->($i) . '<b class="md-price">' . $price->($i->{price}) . '</b></div>'
          . qq{<div class="md-pic"><button class="md-pic-btn" type="button" data-open="$i->{id}" tabindex="-1" aria-hidden="true"><img src="} . $img->($i->{img}) . qq{" alt="" width="600" height="600" loading="lazy"></button>} . $qty->($i) . '</div></li>' } @{ $c->{items} }) . '</ul></section>' } @{ $M->{categories} };
      my $lo = $M->{loyalty};
      my $body = qq{<div class="md">
<div class="md-demo"><span class="md-demo-tag">Demo</span><span>} . esc($u->('demo')) . qq{</span> <a href="$qrm">} . esc($u->('want')) . qq{</a></div>
<header class="md-cover"><img class="md-cover-img" src="} . $img->($M->{restaurant}{cover}) . qq{" alt="" width="600" height="600" fetchpriority="high"><div class="md-cover-top"><span class="md-table" hidden>} . esc($u->('table')) . qq{ <b></b></span><a class="md-lang" href="$other" hreflang="} . ($l eq 'ar' ? 'en' : 'ar') . '">' . icon('globe') . esc($u->('lang')) . qq{</a></div></header>
<section class="md-card"><span class="md-logo"><img src="/img/mascot/didu.svg" alt="" width="52" height="52"></span><div class="md-card-t"><h1>} . esc($M->{restaurant}{name}{$l}) . '</h1><p>' . esc($M->{restaurant}{tagline}{$l}) . '</p></div><ul class="md-info"><li class="open"><i></i>' . esc($M->{restaurant}{hours}{$l}) . '</li><li>' . esc($u->('taxNote')) . qq{</li></ul></section>
<div class="md-offer"><span class="md-offer-ic">} . icon('gift') . '</span><div><b>' . esc($M->{offer}{title}{$l}) . '</b><span>' . esc($M->{offer}{text}{$l}) . qq{</span></div></div>
<div class="md-tools"><div class="md-searchbox">} . icon('search') . qq{<label class="sr-only" for="md-q">} . esc($u->('search')) . qq{</label><input id="md-q" class="md-search" type="search" placeholder="} . esc($u->('search')) . qq{" autocomplete="off"></div><button class="md-group-btn" type="button">$users<span>} . esc($u->('group')) . qq{</span></button></div>
<div class="md-groupbar" hidden></div>
<nav class="md-cats" aria-label="} . esc($u->('orderFor')) . qq{">$chips</nav>
$popular
$cats
<p class="md-none" hidden>} . esc($u->('noResults')) . qq{</p>
<section class="md-loyal" aria-labelledby="md-loyal-t"><div class="md-loyal-top"><div><small>} . esc($u->('loyaltyTitle')) . qq{</small><h2 id="md-loyal-t">} . esc($u->('loyaltyName')) . '</h2></div><span class="md-loyal-reward">' . icon('gift') . esc($lo->{reward}{$l}) . qq{</span></div><ol class="md-stamps" data-max="$lo->{stamps}" data-start="$lo->{start}">}
        . join('', map { '<li></li>' } 1 .. $lo->{stamps}) . qq{</ol><p class="md-loyal-left"></p></section>
<button class="md-rate" type="button"><span class="md-stars" aria-hidden="true">} . ('<svg viewBox="0 0 24 24"><path d="m12 3 2.7 5.6 6.1.9-4.4 4.3 1 6.1L12 17l-5.4 2.9 1-6.1-4.4-4.3 6.1-.9z"/></svg>' x 5) . '</span><span>' . esc($u->('rate')) . qq{</span></button>
<p class="md-foot"><a href="$qrm">} . esc($u->('poweredBy')) . '</a> · <a href="https://unsplash.com" target="_blank" rel="noopener">' . esc($u->('photos')) . qq{</a></p>
<div class="md-bar" hidden><button class="md-view" type="button"><span class="md-count"></span><b>} . esc($u->('viewOrder')) . qq{</b><span class="md-total"></span></button></div>
</div>
<div class="md-back" hidden></div>
<div class="md-sheet" role="dialog" aria-modal="true" aria-labelledby="md-sheet-t" hidden></div>
<p class="md-toast" role="status" aria-live="polite"></p>};
      layout(lang => $l, key => '/business/menu-demo/', title => $M->{seo}{$l}{title}, desc => $M->{seo}{$l}{description}, body => $body, skin => 'biz', bare => 1, noindex => 1, lastmod => mdate("$ROOT/data/menu-demo.json"),
        og => "/img/og/biz-qr-menu-$l.jpg", styles => [asset('/css/menu-demo.css')], scripts => [asset('/js/qr.js'), asset('/js/menu-demo.js')],
        fd => { api => $SITE_API, md => { items => \%items, suggestions => { map { my $k = $_; ($k => { add => $M->{suggestions}{$k}{add}, t => $M->{suggestions}{$k}{title}{$l}, x => $M->{suggestions}{$k}{text}{$l} }) } keys %{ $M->{suggestions} } },
          ui => { map { ($_ => $M->{ui}{$_}{$l}) } grep { $_ ne 'tags' } keys %{ $M->{ui} } }, stamps => $lo->{stamps}, start => $lo->{start} + 0, lang => $l } });
    }

    # where a restaurant pays for a service with the code the team sent it. The form only hands the code to app.foodidu.com/pay
    # (foodidu-mobile-dashbaord, docs/PAYMENTS.md), which knows the price and opens XPay's page: no key, price or card data here.
    {
      my $ar = $l eq 'ar';
      my $purl = path_for($l, '/business/pay/');
      my $h1 = $ar ? 'ادفع لفوديدو بزنس' : 'Pay Foodidu Business';
      my $lede = $ar ? 'اكتب كود الدفع اللي بعتهولك فريق فوديدو، وهتشوف الخدمة والمبلغ قبل ما تدفع.' : 'Enter the payment code the Foodidu team sent you. You will see the service and the amount before you pay.';
      my $crumbs = [[T($l, 'home'), path_for($l, '/')], ['Foodidu Business', $burl], [$h1, $purl]];
      my $body = qq{<section class="bz-hero" aria-labelledby="pay-h1"><div class="wrap qr-head">} . crumbs_html($l, $crumbs) . qq{<h1 id="pay-h1">$h1</h1><p class="bz-lede">$lede</p></div></section>
<section class="bz-sec"><div class="wrap"><form class="bz-pay" action="https://app.foodidu.com/pay" method="get">}
        . ($ar ? '' : '<input type="hidden" name="lang" value="en">')
        . '<div class="field"><label for="pay-code">' . ($ar ? 'كود الدفع' : 'Payment code') . '</label><input id="pay-code" name="code" type="text" dir="ltr" required maxlength="200" autocomplete="off" autocapitalize="characters" spellcheck="false" aria-describedby="pay-hint"><span class="hint" id="pay-hint">'
        . ($ar ? 'الكود 16 حرف ورقم. تقدر كمان تلصق اللينك كله.' : 'The code has 16 letters and numbers. You can also paste the whole link.') . '</span></div>'
        . '<button class="bz-btn bz-pri" type="submit">' . ($ar ? 'كمّل للدفع' : 'Continue to payment') . '</button>'
        . '<p class="qr-private">' . icon('shield') . '<span>' . ($ar ? 'الدفع بيتم على صفحة XPay الآمنة. فوديدو مش بتشوف ولا بتحفظ بيانات كارتك.' : 'You pay on XPay’s secure page. Foodidu never sees or stores your card details.') . '</span></p><p class="hint"><a href="' . path_for($l, '/refund-policy/') . '">' . T($l, 'rf_title') . '</a> · <a href="mailto:' . esc($CONTACT->{email}) . '"><bdi dir="ltr">' . esc($CONTACT->{email}) . '</bdi></a></p></form></div></section>';
      layout(lang => $l, key => '/business/pay/', title => "$h1 | Foodidu", desc => $lede, body => $body, skin => 'biz', noindex => 1, crumbs => $crumbs, og => "/img/og/biz-qr-menu-$l.jpg");
    }

    # the free QR code tool: the restaurant pastes its menu link and gets a code + a table card (static/js/qr.js and qr-tool.js, all in the browser)
    if (my $tl = $BIZ->{tool}) {
      my $turl = path_for($l, '/business/qr-menu-generator/');
      my $crumbs = [[T($l, 'home'), path_for($l, '/')], ['Foodidu Business', $burl], [$tl->{name}{$l}, $turl]];
      my @colors = (['#3A280D', 'qr_c_brown'], ['#111111', 'qr_c_black'], ['#2F5310', 'qr_c_green'], ['#B42318', 'qr_c_red'], ['#1D4ED8', 'qr_c_blue']);
      my $colors = join '', map { my $i = $_; '<label style="background:' . $colors[$i][0] . '" title="' . T($l, $colors[$i][1]) . '"><input type="radio" name="qr-color" value="' . $colors[$i][0] . '"' . ($i == 0 ? ' checked' : '') . '><span class="sr-only">' . T($l, $colors[$i][1]) . '</span></label>' } 0 .. $#colors;
      my $tips = '<ul class="bz-feats">' . join('', map { '<li><div class="bz-ttl"><span class="bz-ic">' . icon('check') . '</span><h3>' . esc($_->{title}{$l}) . '</h3></div><p>' . esc($_->{text}{$l}) . '</p></li>' } @{ $tl->{tips} }) . '</ul>';
      my @qa = map { [esc($_->{q}{$l}), esc($_->{a}{$l})] } @{ $tl->{faq} };
      my $req = ' <span class="req" aria-hidden="true">*</span>';
      my $body = <<"HTML";
<section class="bz-hero qr-page" aria-labelledby="qr-h1">
<div class="wrap qr-head">@{[ crumbs_html($l, $crumbs) ]}<p class="bz-pill"><span class="dot" aria-hidden="true"></span>@{[ T($l, 'qr_pill') ]}</p><h1 id="qr-h1">@{[ esc($tl->{h1}{$l}) ]}</h1><p class="bz-lede">@{[ esc($tl->{lede}{$l}) ]}</p></div>
<div class="wrap qr-tool">
<form class="qr-form" id="qr-form" novalidate>
<div class="field"><label for="qr-url">@{[ T($l, 'qr_link') ]}$req</label><input id="qr-url" type="text" dir="ltr" inputmode="url" autocapitalize="off" spellcheck="false" autocomplete="url" placeholder="https://" maxlength="400" required aria-describedby="qr-url-hint"><span class="hint" id="qr-url-hint">@{[ T($l, 'qr_link_hint') ]}</span>@{[ biz_wa($l, 'menu') ? '<p class="qr-nomenu">' . icon('whatsapp') . '<span>' . T($l, 'qr_nomenu', wa => biz_wa($l, 'menu')) . '</span></p>' : '' ]}<p class="qr-err" id="qr-url-err" role="alert" hidden></p></div>
<div class="qr-row"><div class="field"><label for="qr-name">@{[ T($l, 'qr_name') ]}</label><input id="qr-name" maxlength="40" autocomplete="organization" placeholder="@{[ T($l, 'qr_name_ph') ]}"></div>
<div class="field"><label for="qr-table">@{[ T($l, 'qr_table') ]}</label><input id="qr-table" maxlength="6" inputmode="numeric" placeholder="7"></div></div>
<div class="field"><label for="qr-text">@{[ T($l, 'qr_text') ]}</label><input id="qr-text" maxlength="50" value="@{[ T($l, 'qr_text_def') ]}"></div>
<fieldset class="qr-opts"><legend>@{[ T($l, 'qr_style') ]}</legend><div class="qr-styles"><label><input type="radio" name="qr-style" value="sun" checked><span class="sw" style="background:#FFD15C"></span>@{[ T($l, 'qr_style_sun') ]}</label><label><input type="radio" name="qr-style" value="white"><span class="sw" style="background:#fff"></span>@{[ T($l, 'qr_style_white') ]}</label></div></fieldset>
<fieldset class="qr-opts"><legend>@{[ T($l, 'qr_color') ]}</legend><div class="qr-colors">$colors</div></fieldset>
<label class="qr-check"><input type="checkbox" id="qr-didu" checked>@{[ T($l, 'qr_didu') ]}</label>
<label class="qr-check"><input type="checkbox" id="qr-credit" checked>@{[ T($l, 'qr_credit') ]}</label>
</form>
<div class="qr-side">
<div class="qr-preview"><span>@{[ T($l, 'qr_preview') ]}</span><div class="qr-card" id="qr-card"><img src="/img/biz/qr-$l.svg" alt="@{[ T($l, 'qr_sample_alt') ]}" width="330" height="330"></div></div>
<p class="qr-note" id="qr-note" aria-live="polite">@{[ T($l, 'qr_sample') ]}</p>
<div class="qr-actions"><button class="bz-btn bz-pri" type="button" id="qr-dl-card" disabled>@{[ icon('download') ]} @{[ T($l, 'qr_dl_card') ]}</button>
<div class="row"><button class="bz-btn bz-ghost" type="button" id="qr-dl-code" disabled>@{[ T($l, 'qr_dl_code') ]}</button><button class="bz-btn bz-ghost" type="button" id="qr-print" disabled>@{[ icon('print') ]} @{[ T($l, 'qr_print') ]}</button></div></div>
<p class="qr-private">@{[ icon('shield') ]}<span>@{[ T($l, 'qr_private') ]}</span></p>
</div>
</div>
</section>
<section class="bz-sec bz-alt" aria-labelledby="how-title"><div class="wrap">
@{[ $head->('how-title', esc($tl->{name}{$l}), T($l, 'qr_how_title')) ]}
@{[ $steps->($tl->{steps}) ]}
</div></section>
@{[ $tl->{uses} ? qq{<section class="bz-sec" aria-labelledby="uses-title"><div class="wrap">} . $head->('uses-title', '', esc($tl->{uses}{title}{$l}))
  . '<ul class="bz-feats">' . join('', map { '<li><div class="bz-ttl"><span class="bz-ic">' . icon('qr') . '</span><h3>' . esc($_->{title}{$l}) . '</h3></div><p>' . esc($_->{text}{$l}) . '</p></li>' } @{ $tl->{uses}{items} }) . '</ul></div></section>' : '' ]}
<section class="bz-sec bz-alt" aria-labelledby="tips-title"><div class="wrap">
@{[ $head->('tips-title', '', T($l, 'qr_tips_title')) ]}
$tips
</div></section>
<section class="bz-sec"><div class="wrap"><div class="bz-cta"><div><h2>@{[ T($l, 'qr_up_title') ]}</h2><p>@{[ T($l, 'qr_up_text') ]}</p></div><img src="/img/mascot/didu-party.svg" alt="" width="130" height="130" loading="lazy"><a class="bz-btn bz-sunbtn" href="@{[ path_for($l, '/business/qr-menu/') ]}">@{[ T($l, 'qr_up_btn') ]} @{[ icon('arrow', 'flip') ]}</a></div></div></section>
@{[ $faq->('tfaq-title', @qa) ]}
HTML
      my %qrt = map { ($_ => T($l, "qr_js_$_")) } qw(word table bad long sample ready credit);
      layout(lang => $l, key => '/business/qr-menu-generator/', title => $tl->{seo}{$l}{title}, desc => $tl->{seo}{$l}{description}, body => $body, skin => 'biz', lastmod => biz_date($l, "tool"),
        crumbs => $crumbs, og => "/img/og/biz-qr-menu-generator-$l.jpg", fd => { qr => { %qrt, namePh => T($l, 'qr_name_ph') } }, scripts => [asset('/js/qr.js'), asset('/js/qr-tool.js')],
        ld => [ { '@type' => 'WebApplication', name => $tl->{name}{$l}, url => absu($turl), description => $tl->{seo}{$l}{description}, applicationCategory => 'BusinessApplication', operatingSystem => 'Any',
          browserRequirements => 'Requires JavaScript', isAccessibleForFree => JSON::PP::true, offers => { '@type' => 'Offer', price => '0', priceCurrency => 'EGP' }, provider => { '@id' => "$SITE/business/#org" } }, faq_ld(@qa) ]);
    }
  }

  # ---------- legal
  for my $doc (['privacy-policy', 'privacy', 'pr'], ['terms-and-conditions', 'terms', 'te'], ['refund-policy', 'refund', 'rf']) {
    my ($slug, $file, $p) = @$doc;
    my $src = "$ROOT/content/$file.$l.html";
    my $content = slurp($src);
    my $addr = $CONTACT->{address}{$l};
    $content =~ s/\{email\}/esc($CONTACT->{email})/ge;
    $content =~ s/\{address\}/$addr ? '<br>' . T($l, 'ct_addr_h') . ': ' . esc($addr) : ''/ge;
    $content =~ s/\{privacy\}/path_for($l, '\/privacy-policy\/')/ge;
    my $crumbs = [[T($l, 'home'), path_for($l, '/')], [T($l, "${p}_title"), path_for($l, "/$slug/")]];
    my $body = qq{<section class="page-hero"><div class="wrap">} . crumbs_html($l, $crumbs) . '<h1>' . T($l, "${p}_title") . '</h1><p class="updated">'
      . T($l, 'updated', date => ($p eq 'pr' ? fmt_date($l, mdate($src)) : $p eq 'rf' ? fmt_date($l, '2026-12-28') : $l eq 'en' ? 'October 2026' : 'أكتوبر 2026')) . qq{</p></div></section><div class="scallop" aria-hidden="true"></div><div class="wrap legal">$content</div>};
    layout(lang => $l, key => "/$slug/", title => T($l, "${p}_seo"), desc => T($l, "${p}_desc"), body => $body, crumbs => $crumbs, lastmod => mdate($src));
  }

  # ---------- about: what Foodidu is (website and app), how codes are checked, the official links and logo. Plain facts that
  # search engines and AI assistants can quote; its JSON-LD repeats the app with both stores and real screenshots.
  {
    my $key = '/about/';
    my $crumbs = [[T($l, 'home'), path_for($l, '/')], [T($l, 'ab_h1'), path_for($l, $key)]];
    my $biz = '<a href="' . path_for($l, '/business/') . '">Foodidu Business</a>';
    my @qa = ([T($l, 'q1'), T($l, 'a1')], map { [T($l, "ab_q$_"), T($l, "ab_a$_", link => $biz)] } 2 .. 6);
    my @links = ([T($l, 'ab_l_site'), absu(path_for($l, '/'))], [T($l, 'ab_l_ios'), $APPSTORE_URL], [T($l, 'ab_l_android'), $PLAY_URL],
      ($WA ? [T($l, 'ab_l_wa'), $WA] : ()), (map { [$_->[1], $_->[2]] } grep { $_->[0] ne 'whatsapp' } @SOCIAL), ['YouTube', $YOUTUBE_URL]);
    my $links = '<ul class="about-links">' . join('', map { my $t = $_->[1] =~ s{^https?://(?:www\.)?}{}r =~ s{/$}{}r;
      '<li>' . $_->[0] . ': <a href="' . esc($_->[1]) . '" rel="noopener" target="_blank"><bdi dir="ltr">' . esc($t) . '</bdi></a></li>' } @links) . '</ul>';
    my $body = qq{<section class="page-hero"><div class="wrap">} . crumbs_html($l, $crumbs) . '<h1>' . T($l, 'ab_h1') . '</h1><p class="lede">' . T($l, 'ab_lead') . '</p></div></section>'
      . '<div class="scallop" aria-hidden="true"></div><div class="wrap legal about">'
      . '<h2>' . T($l, 'ab_web_h') . '</h2><p>' . T($l, 'ab_web_p', brands => nbrands($l, scalar @BRANDS)) . '</p>'
      . '<h2>' . T($l, 'ab_app_h') . '</h2><p>' . T($l, 'ab_app_p') . '</p>' . store_buttons($l)
      . '<h3>' . T($l, 'ab_shots_h') . '</h3>' . app_shots($l)
      . '<h2>' . T($l, 'ab_check_h') . '</h2><p>' . T($l, 'ab_check_p') . '</p>'
      . '<h2>' . T($l, 'ab_biz_h') . '</h2><p>' . T($l, 'ab_biz_p', link => $biz) . '</p>'
      . '<h2>' . T($l, 'ab_links_h') . '</h2><p>' . T($l, 'ab_links_p') . "</p>$links"
      . '<p>' . T($l, 'ab_logo_p') . qq{</p><img class="about-logo" src="$LOGO" alt="} . T($l, 'ab_logo_alt') . '" width="304" height="120" loading="lazy" decoding="async">'
      . '</div>'
      . qq{<section class="wrap section-tight two-col" aria-labelledby="faq-title"><div><h2 class="h2" id="faq-title">} . T($l, 'ab_faq_h') . '</h2></div>' . faq_html(@qa) . '</section>';
    layout(lang => $l, key => $key, title => T($l, 'ab_seo'), desc => T($l, 'ab_desc'), body => $body, crumbs => $crumbs, pagetype => 'AboutPage',
      about => { '@id' => "$SITE/#org" }, lastmod => '2026-11-27', ld => [ app_ld($l), faq_ld(@qa) ]);
  }
}

# ---------- contact (/contact/, /ar/contact/): the ways to reach Foodidu that exist today, nothing more: the WhatsApp
# number from business.json (a chat), the official accounts, and the WhatsApp channel (updates only).
for my $l (@LANGS) {
  my $key = '/contact/';
  my $crumbs = [[T($l, 'home'), path_for($l, '/')], [T($l, 'ct_h1'), path_for($l, $key)]];
  my $biz = '<a href="' . path_for($l, '/business/') . '">Foodidu Business</a>';
  my $wa = $BIZ && $BIZ->{whatsapp} ? $BIZ->{whatsapp} : undef;
  my $chat = $wa ? '<h2>' . T($l, 'ct_wa_h') . '</h2><p>' . T($l, 'ct_wa_p') . ' <bdi dir="ltr">' . esc($wa->{display}) . '</bdi></p>'
    . qq{<p><a class="btn btn-leaf" href="https://wa.me/$wa->{number}?text=} . url_enc(T($l, 'ct_wa_msg')) . qq{" target="_blank" rel="noopener" data-track="contact_whatsapp_click">} . icon('whatsapp') . ' ' . T($l, 'ct_wa_btn') . '</a></p>' : '';
  my $social = '<ul class="about-links">' . join('', map { my $u = $_->[2]; my $s = $u =~ s{^https?://(?:www\.)?}{}r =~ s{/$}{}r;
    '<li>' . $_->[1] . ': <a href="' . esc($u) . '" rel="noopener" target="_blank"><bdi dir="ltr">' . esc($s) . '</bdi></a></li>' } grep { $_->[0] ne 'whatsapp' } @SOCIAL) . '</ul>';
  my $body = qq{<section class="page-hero"><div class="wrap">} . crumbs_html($l, $crumbs) . '<h1>' . T($l, 'ct_h1') . '</h1><p class="lede">' . T($l, 'ct_lead') . '</p></div></section>'
    . '<div class="scallop" aria-hidden="true"></div><div class="wrap legal about">'
    . $chat
    . '<h2>' . T($l, 'ct_mail_h') . '</h2><p>' . T($l, 'ct_mail_p') . ' <a href="mailto:' . esc($CONTACT->{email}) . '"><bdi dir="ltr">' . esc($CONTACT->{email}) . '</bdi></a></p>'
    . ($CONTACT->{address}{$l} ? '<h2>' . T($l, 'ct_addr_h') . '</h2><p>' . esc($CONTACT->{address}{$l}) . '</p>' : '')
    . '<h2>' . T($l, 'ct_social_h') . '</h2><p>' . T($l, 'ct_social_p') . "</p>$social"
    . '<h2>' . T($l, 'ct_code_h') . '</h2><p>' . T($l, 'ct_code_p') . '</p>'
    . '<h2>' . T($l, 'ct_biz_h') . '</h2><p>' . T($l, 'ct_biz_p', link => $biz) . '</p>'
    . ($WA ? '<h2>' . T($l, 'ct_news_h') . '</h2><p>' . T($l, 'ct_news_p') . qq{</p><p><a class="btn btn-line" href="$WA" rel="noopener" target="_blank" data-track="whatsapp_channel_click">} . icon('whatsapp') . ' ' . T($l, 'wa_btn') . '</a></p>' : '')
    . '</div>';
  layout(lang => $l, key => $key, title => T($l, 'ct_seo'), desc => T($l, 'ct_desc'), body => $body, crumbs => $crumbs, pagetype => 'ContactPage',
    about => { '@id' => "$SITE/#org" }, lastmod => '2026-12-28');
}

# ------------------------------------------------------------------ best places by area and category (data/places.json)
# The data file is made by tools/places/build_data.py from Google Maps listings (tools/places/README.md).
# /best/ is Egypt, /best/<hub>/ a city (or a town that is one area) and /best/<hub>/<area>/ an area of Cairo or
# Alexandria. Each of them lists its restaurants; the same address + /<category>/ lists one category there.
{
  # QUICK=1 perl tools/build.pl leaves these pages out: a preview build in a fraction of the time while designing another
  # part of the site. Never deploy such a build (the deploy and the audit run the full one).
  if ($PL && !$ENV{QUICK}) {
    my %P = %{ $PL->{places} };
    my $PDATE = $PL->{updated};
    my ($MINR, $MINV) = (sprintf('%.1f', $PL->{rules}{min_rating}), $PL->{rules}{min_reviews});
    my %BS = (
      en => {
        crumb => 'Best places', h1 => 'Best {cat} in {place}',
        five => '{p}% of its reviews are 5 stars', five_s => '{p}% five stars', top_tag => 'First place',
        eyebrow => 'By the Foodidu team, from Google ratings', st_top => 'highest rating', st_late => 'open after midnight', st_reviews => 'Google reviews behind the list',
        t_late => 'Open after midnight', t_reviews => '{v} reviews', most_days => 'Most days {h}', hours_vary => 'Hours differ by day',
        app_t => 'The same places, sorted by how close they are to you', app_p => 'The Foodidu app shows what is open near you right now, with today\'s promo codes. Free, no sign-up.',
        s1 => '{seen} places read', s1p => 'Every one Google Maps lists for {best} in {place}, read on {date}.',
        s2 => '{kept} made the cut', s2p => 'A place needs {minr} stars or more from at least {minv} reviews. A chain counts once, however many branches it has.',
        s3 => 'Rating first, weighed by reviews', s3p => 'A 4.9 from 40 people does not beat a 4.7 from 3,000. The ratings are Google\'s, the order is the Foodidu team\'s, and a place our team tried says so. None paid to be here.',
        lede => 'The Foodidu team read {seen} places in {place} and ranked the best {n} by Google rating and number of reviews. Checked on {date}.',
        updated => 'Updated {date}', reviews => '{v} Google reviews', directions => 'Directions', website => 'Website',
        call => 'Call', in_app => 'In the app', code => '{name} promo code', deal_on => '{name} deal on Foodidu',
        cats_h => 'Browse {place} by category', in_city => 'City', in_area => 'Area', all_cities => 'All {n} cities', all_areas => 'All {n} areas',
        cities_h => 'Cities and towns in {place}', areas_h => 'Areas of {place}', by_area_h => '{cat} by area', by_city_h => '{cat} by city', near_h => '{cat} in nearby areas', near_town_h => '{cat} in the nearest cities',
        all_in => 'All of {place}', list_h => 'The top {n}', rest_h => 'Places {a} to {b}', how_link => 'How this list is made',
        how_h => 'How this list is made',
        how_p => 'We read {seen} {best} in {place} on Google Maps. A place makes the list with {minr} stars or more from at least {minv} reviews: {kept} did. '
          . 'The order weighs each rating by the number of people behind it, so 4.9 from 40 reviews does not beat 4.7 from 3,000, and a chain appears once however many branches it has. '
          . 'The ratings are Google\'s, read on {date}. Foodidu did not rate these places and none of them paid to be listed.',
        q_top => 'Which {best} in {place} have the highest rating?', a_top => '{a} comes first with {ar} stars from {av} Google reviews', a_then => ', followed by {rest}',
        q_late => 'Which {best} in {place} are open after midnight?', a_late => '{names} stay open past midnight on at least one day of the week.',
        q_count => 'How many {best} are there in {place}?', a_count => 'Google Maps lists {seen} in {place}. {kept} of them have {minr} stars or more from at least {minv} reviews.',
        and => ' and ', comma => ', ', by_google => 'by Google Rating', top => 'Top {n}',
        desc => 'The {n} best {best} in {place} by Google rating: {top}.', desc_tail => ' Address, opening hours and phone for each.',
      },
      ar => {
        crumb => 'أفضل الأماكن', h1 => 'أفضل {cat} في {place}',
        five => '{p}% من تقييماته 5 نجوم', five_s => '{p}% خمس نجوم', top_tag => 'المركز الأول',
        eyebrow => 'إعداد فريق Foodidu من تقييمات جوجل', st_top => 'أعلى تقييم', st_late => 'مفتوح بعد منتصف الليل', st_reviews => 'تقييم على جوجل وراء القائمة',
        t_late => 'مفتوح بعد منتصف الليل', t_reviews => '{v} تقييم', most_days => 'معظم الأيام {h}', hours_vary => 'المواعيد تختلف حسب اليوم',
        app_t => 'نفس الأماكن مرتبة حسب قربها منك', app_p => 'تطبيق فوديدو يعرض المفتوح الآن بالقرب منك مع أكواد خصم اليوم. مجاني وبدون تسجيل.',
        s1 => 'راجعنا {seen} مكانًا', s1p => 'كل ما تعرضه خرائط جوجل من {best} في {place}، وقرأناه يوم {date}.',
        s2 => '{kept} دخلت القائمة', s2p => 'المكان يحتاج {minr} نجوم أو أكثر من {minv} تقييمًا على الأقل. السلسلة تُحسب مرة واحدة مهما كان عدد فروعها.',
        s3 => 'التقييم أولًا مع عدد المقيّمين', s3p => 'تقييم 4.9 من 40 شخصًا لا يسبق 4.7 من 3,000. التقييمات من جوجل، والترتيب من فريق فوديدو، والمكان الذي جرّبه فريقنا مكتوب عليه ذلك. لم يدفع أي مكان ليظهر هنا.',
        lede => 'راجع فريق فوديدو {seen} مكانًا في {place}، ورتّب أفضل {n} منها حسب تقييم جوجل وعدد من قيّموا. آخر مراجعة {date}.',
        updated => 'آخر تحديث {date}', reviews => '{v} تقييم على جوجل', directions => 'الاتجاهات', website => 'الموقع',
        call => 'اتصل', in_app => 'في التطبيق', code => 'كود خصم {name}', deal_on => 'عرض {name} على فوديدو',
        cats_h => 'تصفّح {place} حسب الفئة', in_city => 'المدينة', in_area => 'المنطقة', all_cities => 'كل المدن ({n})', all_areas => 'كل المناطق ({n})',
        cities_h => 'مدن {place}', areas_h => 'مناطق {place}', by_area_h => '{cat} حسب المنطقة', by_city_h => '{cat} حسب المدينة', near_h => '{cat} في مناطق قريبة', near_town_h => '{cat} في أقرب المدن',
        all_in => 'كل {place}', list_h => 'أفضل {places}', rest_h => 'المراكز من {a} إلى {b}', how_link => 'كيف رتّبنا القائمة؟',
        how_h => 'كيف رتّبنا القائمة',
        how_p => 'راجعنا {seen} من {best} في {place} على خرائط جوجل. المكان يدخل القائمة إذا كان تقييمه {minr} نجوم أو أكثر من {minv} تقييمًا على الأقل، وانطبق ذلك على {kept}. '
          . 'الترتيب يحسب التقييم مع عدد المقيّمين، فتقييم 4.9 من 40 شخصًا لا يسبق 4.7 من 3,000، والسلسلة تظهر مرة واحدة مهما كان عدد فروعها. '
          . 'التقييمات من جوجل وقرأناها يوم {date}. فوديدو لم يقيّم هذه الأماكن، ولا يوجد مكان دفع ليظهر في القائمة.',
        q_top => 'ما أعلى {best} تقييمًا في {place}؟', a_top => '{a} في المركز الأول بتقييم {ar} من {av} تقييم على جوجل', a_then => '، ثم {rest}',
        q_late => 'ما {best} المفتوحة بعد منتصف الليل في {place}؟', a_late => '{names} تفتح بعد منتصف الليل في يوم واحد على الأقل من الأسبوع.',
        q_count => 'كم عدد {best} في {place}؟', a_count => 'خرائط جوجل تعرض {seen} في {place}، منها {kept} بتقييم {minr} نجوم أو أكثر من {minv} تقييمًا على الأقل.',
        and => ' و', comma => '، ', by_google => 'حسب تقييمات جوجل', top => 'أفضل {n}',
        desc => 'أفضل {best} في {place} حسب تقييم جوجل: {top}.', desc_tail => ' العنوان ومواعيد العمل ورقم الهاتف لكل مكان.',
      },
    );
    # Foodidu's own part of a page (data/guide-extras.json): offers in the area, codes, and reviews by our team and the app's users
    $BS{en}{$_->[0]} = $_->[1], $BS{ar}{$_->[0]} = $_->[2] for (
      ['x_of_eyebrow', 'Only on Foodidu', 'من فوديدو'],
      ['x_of_h', 'Offers in {place} right now', 'عروض شغالة الآن في {place}'],
      ['x_of_p', '{n} in {place}, up to {max}% off. Checked on {date}; each one leaves this page when it ends.', '{n} في {place}، بخصم يصل إلى {max}%. آخر مراجعة {date}، وكل عرض يختفي من الصفحة عند انتهائه.'],
      ['x_of_all', 'All offers', 'كل العروض'],
      ['x_codes_h', 'Brands in {place} with a Foodidu code or deal', 'علامات في {place} لها كود أو عرض على فوديدو'],
      ['x_offer', 'Offer: {pct}% off', 'عليه عرض: خصم {pct}%'],
      ['x_team', 'The Foodidu team tried it', 'فريق فوديدو جرّبه'],
      ['x_users', 'from {n} Foodidu users', 'من {n} مستخدمين على فوديدو'],
      ['x_rate', 'Rate it', 'قيّم المكان'],
      ['x_google', 'Google', 'جوجل'],
      ['x_pick', 'Tried by the Foodidu team', 'جرّبه فريق Foodidu بنفسه'],
      ['x_pick_go', 'See the place', 'شوف المكان'],
      ['x_open', 'Open now', 'مفتوح الآن'],
      ['x_rest', 'Show the other {n}', 'اعرض باقي الأماكن ({n})'],
      ['x_q', 'Which restaurants in {place} have offers now?', 'ما المطاعم التي عليها عروض الآن في {place}؟'],
      ['x_a', '{names}. The offers were checked on {date}.', '{names}. آخر مراجعة للعروض {date}.'],
      ['x_a1', '{name} ({pct}% off)', '{name} (خصم {pct}%)'],
    );
    my $EXF = "$ROOT/data/guide-extras.json";
    my $EXTRA = -f $EXF ? JSON::PP->new->utf8->decode(slurp($EXF, 1)) : {};
    my %OFID = $OF ? map { ($_->{id} => $_) } @{ $OF->{coupons} } : ();
    my $xbest = sub { my ($ex, $id) = @_; (sort { save_pct($b) <=> save_pct($a) || $a->{id} cmp $b->{id} } grep { $_ } map { $OFID{$_} } @{ $ex->{offers}{$id} // [] })[0] };   # a place's biggest live offer
    # which areas have a branch that takes a coupon (data/offer-branches.json, made by tools/offer-branches.py)
    my $OBF = "$ROOT/data/offer-branches.json";
    my $OBR = -f $OBF ? JSON::PP->new->utf8->decode(slurp($OBF, 1))->{branches} : {};
    my %OFHERE; for my $o ($OF ? @{ $OF->{coupons} } : ()) { push @{ $OFHERE{$_} }, $o for @{ $OBR->{ $o->{id} } // [] } }   # area => its live offers
    my $ofslug = sub { my $s = shift; $s->{area} ? $s->{area}{slug} : $s->{key} =~ m{/([^/]+)/$} ? $1 : '' };
    my %OFMORE = map { my $id = $_; ($id => scalar(grep { $_ ne 'alexandria' } @{ $OBR->{$id} }) - 1) } keys %$OBR;
    my $OFMIN = 8;   # an area with offers at fewer places than this gets no section
    for my $s (@SCOPES) {
      my @under = $s->{kind} eq 'area' ? ($s) : ($s, map { ($_, @{ $_->{kids} // [] }) } @{ $s->{kids} });   # a city or the country: the offers of all its areas
      my %once; my $here = [ grep { !$once{ $_->{id} }++ } map { @{ $OFHERE{ $ofslug->($_) } // [] } } @under ];
      my %n = map { ($_->{name}{en} => 1) } @$here;
      my $x = $EXTRA->{ $s->{key} };
      for my $id (keys %{ $x->{offers} // {} }) {
        die "data/guide-extras.json: unknown place $id\n" unless $P{$id};
        for my $c (grep { $OFID{$_} && $OBR->{$_} } @{ $x->{offers}{$id} }) { die "data/guide-extras.json: coupon $c has no branch in $s->{key}\n" unless grep { $_->{id} eq $c } @$here }
      }
      if (keys %n >= $OFMIN) { ($EXTRA->{ $s->{key} } //= {})->{here} = $here }
      elsif ($x) { delete $x->{offers} }   # its cards would point to a section that is not there
    }
    my $B = sub { my ($l, $k, %v) = @_; my $s = $BS{$l}{$k} // die "missing best string $l.$k\n"; $s =~ s/\{(\w+)\}/exists $v{$1} ? $v{$1} : "{$1}"/ge; $s };
    my $join = sub { my ($l, @x) = @_; @x < 2 ? ($x[0] // '') : join($B->($l, 'comma'), @x[0 .. $#x - 1]) . $B->($l, 'and') . $x[-1] };

    my $flat_km = sub { my ($a, $b) = @_; my $x = ($a->{lon} - $b->{lon}) * 96; my $y = ($a->{lat} - $b->{lat}) * 111; sqrt($x * $x + $y * $y) };
    # What is close to a list's place, the closest first. Straight-line distance lies across the Red Sea and on the desert roads:
    # those towns are set by hand. A town far from Cairo or Alexandria gets the city, not a row of its districts.
    my %NEAR_BY_HAND = ('sharm-el-sheikh' => ['dahab'], dahab => ['sharm-el-sheikh'], hurghada => ['el-gouna', 'marsa-alam', 'luxor', 'qena'],
      'el-gouna' => ['hurghada', 'marsa-alam', 'luxor', 'qena'], 'marsa-alam' => ['hurghada', 'el-gouna', 'luxor', 'aswan']);
    my %around;   # list address => what $nearby gave
    my $nearby = sub { my $s = shift;
      my @areas = grep { $_->{kind} eq 'area' && $_ != $s } @SCOPES;
      my $town = sub { $_[0]{parent}{kind} eq 'country' };
      if ($s->{kind} eq 'hub') {   # a city: the towns around it, by the distance from its closest area
        my %d;
        for my $t (grep { $town->($_) } @areas) { ($d{ $t->{key} }) = sort { $a <=> $b } map { $flat_km->($_->{area}, $t->{area}) } @{ $s->{kids} } }
        return [ sort { $d{ $a->{key} } <=> $d{ $b->{key} } } grep { defined $d{ $_->{key} } && $d{ $_->{key} } <= 120 } @areas ];
      }
      if (my $hand = $NEAR_BY_HAND{ $s->{area}{slug} }) {
        return [ map { my $k = $_; (grep { $_->{area}{slug} eq $k } @areas)[0] // die "nearby: there is no area $k\n" } @$hand ];
      }
      my %km = map { ($_->{key} => $flat_km->($_->{area}, $s->{area})) } @areas;
      my @s = sort { $km{ $a->{key} } <=> $km{ $b->{key} } } @areas;
      return [ grep { $_->{parent} == $s->{parent} || $town->($_) } @s ] unless $town->($s);
      my (@out, %in);
      for my $x (@s) {
        last if $km{ $x->{key} } > 120 && @out >= 2;
        my $y = $town->($x) || $km{ $x->{key} } <= 30 ? $x : $x->{parent};
        push @out, $y unless $in{ $y->{key} }++;
      }
      return \@out;
    };

    # ---- the look of a list: the first three places are photo cards, the others are tickets with the place's number on a stub in the
    # colour of its food. The photos are free stock photos (static/img/of/), never the place's own; the page says so.
    my %TINT = (restaurants => '#FFE4A1', cafes => '#E8D3B7', desserts => '#F9CFDD', bakery => '#F3DDB8', 'ice-cream' => '#FAD7E3', juice => '#FFDF8E', breakfast => '#CFE2F3',
      burger => '#FFD0A6', pizza => '#FFC6BA', italian => '#FFC6BA', sushi => '#C9E6D2', asian => '#C9E6D2', indian => '#FFD79A', seafood => '#C5E2EE', koshary => '#EBCBAE',
      egyptian => '#EBCBAE', grills => '#F2C4AC', 'syrian-lebanese' => '#DCEBC6', chicken => '#FFDDA1', 'fast-food' => '#FFD0A6', healthy => '#DCEBC6');
    my %KPH = map { my ($k, @p) = split ' '; ($k => \@p) } (   # photos per kind of food: the first is the hero's, the next ones are for the first three places
      'restaurants table-spread', 'any chef-garnish plate-sauce table-photo', 'turkish mezze chicken-rice steak-fire', 'cafes latte-pour latte-hold croissant-latte coffee-roast turkish-coffee barista',
      'desserts chocolate-pour cheesecake brownie fudge-icecream', 'bakery croissant-latte bread-milk cheesecake brownie', 'ice-cream fudge-icecream ice-cream', 'juice mango-juice lemon-mint fruit-market',
      'breakfast croissant-latte turkish-coffee bread-milk table-spread', 'burger burger-melt burger-tower burger-cheese burger-stack burger-wood burger-double', 'pizza pizza-pull pizza-steam pizza-board pizza-family pizza-olive',
      'italian pasta-fork pizza-olive pizza-board pizza-steam', 'sushi chef-garnish sushi-boat sushi-row sushi-close', 'asian sushi-row', 'indian spices chicken-rice', 'seafood seafood', 'koshary spices',
      'egyptian table-spread chicken-rice mezze steak-fire', 'grills steak-fire chicken-rice shawarma-spit mezze', 'syrian-lebanese shawarma-spit mezze wrap-grilled wrap-hand',
      'chicken chicken-box chicken-crispy chicken-pile chicken-dip wings-sauce', 'fast-food burger-cheese chicken-dip wrap-grilled burger-double', 'healthy salad-bowl table-photo veg-fresh lemon-mint',
    );
    for (map { @$_ } values %KPH) { die "tools/build.pl: there is no static/img/of/$_.webp\n" unless -f "$ROOT/static/img/of/$_.webp" }
    for (@PCATS) { die "tools/build.pl: %TINT and %KPH need a line for $_->{slug}\n" unless $TINT{ $_->{slug} } && $KPH{ $_->{slug} } }
    my @NKIND = (   # what a place's name says it serves; it is more exact than Google's categories
      [koshary => qr/koshar|كشري/i], [sushi => qr/sushi|سوشي/i], [pizza => qr/pizz|بيتزا/i], [burger => qr/burger|برجر|بورجر/i], ['syrian-lebanese' => qr/shaw[ae]rma|شاورما|syria|سوري|الشام|leban|lebnan|لبنان/i],
      [seafood => qr/sea ?food|\bfish|shrimp|أسماك|اسماك|سمك|جمبري|مأكولات بحرية/i], [chicken => qr/chicken|chickin|broast|فراخ|دجاج|تشيكن|بروست/i], [grills => qr/grill|ke?bab|steak|مشويات|كباب|حاتي/i],
      ['ice-cream' => qr/ice ?cream|gelat|جيلاتي|[اآ]يس كريم/i], [juice => qr/juice|عصير|عصائر/i], [desserts => qr/p[aâ]tiss|dessert|sweets|حلواني|حلويات|chocolat|waffle|donut/i], [bakery => qr/baker|مخبز|مخبوزات/i],
      [cafes => qr/coffee|caf[eé]\b|كافيه|قهوة|كوفي/i], [italian => qr/pasta|trattoria|ristorante|باستا/i],
    );
    my $kind = sub { my $p = shift; for (@NKIND) { return $_->[0] if $p->{n} =~ $_->[1] } (grep { $EMO{$_} && $_ ne 'restaurants' } @{ $p->{c} // [] })[0] // 'restaurants' };
    my $shots = sub {   # the hero's photo, then one for each of the first three places; none of the three when one would be left without
      my ($c, @three) = @_;
      my $hero = $KPH{$c}[0];
      my %used = ($hero => 1);
      my @ph;
      for my $p (map { $P{$_} } @three) {
        my $k = $kind->($p);
        my @fit = $c ne 'restaurants' ? @{ $KPH{$c} } : (($k eq 'restaurants' || $k eq 'asian' && $p->{g} !~ /japan|sushi|izakaya/i ? () : @{ $KPH{$k} }), ($p->{g} =~ /turkish|middle eastern|yemeni/i ? @{ $KPH{turkish} } : ()), @{ $KPH{any} });
        my ($x) = grep { !$used{$_} } @fit or return $hero;
        $used{$x} = 1; push @ph, $x;
      }
      return ($hero, @ph);
    };
    my $names = sub {   # "Chickin Worx - تشيكن وركس": the part in the page's language, then the other one. Any other name stays whole.
      my ($l, $n) = @_;
      $n =~ s/[\x{200e}\x{200f}\x{202a}-\x{202e}]//g;
      return $n if $n =~ /[^\p{Latin}\p{Arabic}\P{L}]/;
      my ($x, $y) = $n =~ /^([^\p{Arabic}]*\p{Latin}[^\p{Arabic}]*)(\p{Arabic}[^\p{Latin}]*)$/ ? ($1, $2) : $n =~ /^([^\p{Latin}]*\p{Arabic}[^\p{Latin}]*)(\p{Latin}[^\p{Arabic}]*)$/ ? ($1, $2) : return $n;
      s/^[\s\-–—|_\/.,:&]+|[\s\-–—|_\/.,:&(]+$//g for $x, $y;
      $x =~ s/\s+[Il]$//;   # an I typed as a line between the two
      for ($x, $y) { s/\)$// if tr/(// < tr/)//; return $n if (() = /\p{L}/g) < 3 }
      return ($x =~ /\p{Arabic}/ ? 1 : 0) == ($l eq 'ar' ? 1 : 0) ? ($x, $y) : ($y, $x);
    };
    my $addr = sub { my $s = shift; $s =~ s/^[2-9CFGHJMPQRVWX]{4,}\+[2-9CFGHJMPQRVWX]{2,}\s*[,،]?\s*//; 1 while $s =~ s/\s*[,،][^,،]*(?:Governorate|محافظة)[^,،]*(?:[,،]\s*(?:Egypt|مصر)\s*)?$//; $s };   # no map code, no governorate: the card names the area
    my $hours = sub {   # one or two sets of hours on a line; more of them open on a tap, under the hours of most days
      my ($l, $p) = @_;
      my @h = split / · /, $l eq 'ar' ? $p->{ha} : $p->{he};
      return join ' · ', map { '<span class="nb">' . esc($_) . '</span>' } @h if @h < 3;
      my @D = $l eq 'ar' ? qw(السبت الأحد الاثنين الثلاثاء الأربعاء الخميس الجمعة) : qw(Sat Sun Mon Tue Wed Thu Fri);
      my $d = join '|', @D;
      my (%i, %n); @i{@D} = 0 .. 6;
      for (@h) { /^($d)(?:\s*–\s*($d))?\s+(.+)$/ and $n{$3} += $2 ? $i{$2} - $i{$1} + 1 : 1 }
      my ($most) = sort { $n{$b} <=> $n{$a} || $a cmp $b } keys %n;
      '<details><summary>' . ($most && $n{$most} > 3 ? $B->($l, 'most_days', h => '<span class="nb">' . esc($most) . '</span>') : $B->($l, 'hours_vary')) . '</summary>' . join('', map { '<span>' . esc($_) . '</span>' } @h) . '</details>';
    };
    my $card = sub {
      my ($l, $id, $rank, $wide, $c, $ex, $ph) = @_;   # $wide: the list covers several areas, so say where each place is; $c: the list's category; $ex: Foodidu's own part of this page; $ph: a photo (the first three)
      my $p = $P{$id} // die "places: unknown place $id\n";
      my $a = $PAREA{ $p->{a} };
      my $k = $c eq 'restaurants' ? $kind->($p) : $c;   # the general list shows what each place is
      my $kinds = $l eq 'ar' ? join(' · ', map { $PCAT{$_}{ar} } grep { $PCAT{$_} } @{ $p->{c} // [] }) : $p->{g};
      my $meta = join ' · ', grep { ($_ // '') ne '' } $kinds, ($wide ? ($l eq 'ar' ? "$a->{ar}، $a->{city_ar}" : (index($a->{en}, $a->{city_en}) >= 0 ? $a->{en} : "$a->{en}, $a->{city_en}")) : ()),
        ($p->{br} ? ($l eq 'en' ? "$p->{br} branches" : $p->{br} == 2 ? 'فرعان' : $p->{br} <= 10 ? "$p->{br} فروع" : "$p->{br} فرعًا") : ());
      my $maps = 'https://www.google.com/maps/search/?api=1&amp;query=' . url_enc($p->{n}) . '&amp;query_place_id=' . url_enc($p->{pid});
      my ($name, $other) = $names->($l, $p->{n});
      my @facts;
      push @facts, '<li>' . icon('clock') . '<div>' . $hours->($l, $p) . ($p->{late} ? ' <span class="moon" role="img" aria-label="' . $B->($l, 't_late') . '" title="' . $B->($l, 't_late') . '">🌙</span>' : '') . '</div></li>' if $p->{he};
      push @facts, '<li>' . icon('pin') . '<span class="ad" dir="auto">' . esc($addr->($p->{ad})) . '</span></li>' if $p->{ad};
      push @facts, '<li>' . icon('phone') . '<a class="tel" href="tel:' . esc($p->{tel}) . '" aria-label="' . $B->($l, 'call') . ' ' . esc($p->{ph}) . '"><bdi dir="ltr">' . esc($p->{ph}) . '</bdi></a></li>' if $p->{ph};
      my @acts = (qq{<a class="go" href="$maps" target="_blank" rel="noopener nofollow">} . icon('pin') . $B->($l, 'directions') . '</a>');
      push @acts, '<a class="ic" href="' . esc($p->{w}) . '" target="_blank" rel="noopener nofollow" aria-label="' . $B->($l, 'website') . '" title="' . $B->($l, 'website') . '">' . icon('globe') . '</a>' if $p->{w};
      push @acts, qq{<a class="app" href="$SITE/place/} . esc($p->{app}) . '">' . icon('bolt') . $B->($l, $ex && !$wide ? 'x_rate' : 'in_app') . '</a>' if $p->{app};
      my $deals = '';   # what Foodidu adds: a live offer on this page, a code or a deal of the brand
      if (my $o = $xbest->($ex, $id)) {
        $deals .= qq{<a class="best-deal" href="#o$o->{id}" data-until="$o->{until}"><span class="logo-tile pct" aria-hidden="true">} . save_pct($o) . '%</span><span><b>' . $B->($l, 'x_offer', pct => save_pct($o)) . '</b><small dir="auto">' . esc($o->{offer}{$l}) . '</small></span>' . icon('gift') . '</a>';
      }
      if (my $b = $p->{code} ? $BYKEY{ $p->{code} } : undef) {
        $deals .= '<a class="best-deal" href="' . brand_url($b, $l) . '"><span class="logo-tile">' . logo_img($b, $l, 40) . '</span><span><b>' . $B->($l, $b->{noCode} ? 'deal_on' : 'code', name => esc($b->{name}{$l})) . '</b><small>' . esc($b->{offer}{$l}) . '</small></span>' . icon('arrow', 'flip') . '</a>';
      }
      my $rv = $ex->{reviews}{$id} // {};
      my $ours = '';
      $ours .= '<p class="best-rate fd"><img src="/img/mascot/didu-point.svg" alt="" width="22" height="22"><b>' . sprintf('%.1f', $rv->{users}{rating}) . '</b><span>' . $B->($l, 'x_users', n => $rv->{users}{count}) . '</span></p>' if ($rv->{users}{count} // 0) >= 3;
      $ours .= '<figure class="best-team"><figcaption><img src="/img/mascot/didu-party.svg" alt="" width="34" height="34" loading="lazy"><span><b>' . $B->($l, 'x_team') . '</b><small>' . ('★' x $rv->{team}{rating}) . ' · ' . fmt_date($l, $rv->{team}{date}) . '</small></span></figcaption><blockquote>' . esc($rv->{team}{text}{$l}) . '</blockquote></figure>' if $rv->{team};
      my $big = $rank <= 3;
      qq{<li class="best} . ($big ? " r$rank" : '') . qq{" id="p-$id" style="--k:$TINT{$k}"} . ($p->{he} ? ' data-h="' . esc($p->{he}) . '"' : '') . '>'
        . ($big ? '<div class="best-pic' . ($ph ? ' ph"><img src="/img/of/' . $ph . '.webp" alt="" width="576" height="300" decoding="async"' . ($rank > 1 ? ' loading="lazy"' : '') . '>' : qq{"><span class="e" aria-hidden="true">$EMO{$k}</span>}) . ($rank == 1 ? season_didu() : '')
            . qq{<span class="best-rank" aria-hidden="true">$rank</span>} . ($rank == 1 ? '<span class="best-flag">' . $B->($l, 'top_tag') . '</span>' : '') . '</div>'
          : qq{<div class="best-stub" aria-hidden="true"><b>$rank</b><span class="e">$EMO{$k}</span></div>})
        . '<div class="best-in"><h3><span dir="auto">' . esc($name) . '</span>' . (defined $other ? ' <small dir="auto">' . esc($other) . '</small>' : '') . '</h3>'
        . '<p class="best-meta">' . esc($meta) . '</p>'
        . '<p class="best-rate"><span class="star" aria-hidden="true">★</span><b>' . sprintf('%.1f', $p->{r}) . '</b><span>' . $B->($l, $big ? 'reviews' : 't_reviews', v => fmt_n($p->{v})) . '</span>' . (defined $p->{s5} && !$big ? '<span class="five">' . $B->($l, 'five_s', p => $p->{s5}) . '</span>' : '') . '</p>'
        . (defined $p->{s5} && $big ? qq{<p class="best-five"><span class="best-bar" aria-hidden="true"><i style="width:$p->{s5}%"></i></span>} . $B->($l, 'five', p => $p->{s5}) . '</p>' : '')
        . $ours
        . (@facts ? '<ul class="best-facts">' . join('', @facts) . '</ul>' : '')
        . $deals
        . '<div class="best-acts">' . join('', @acts) . '</div></div></li>';
    };
    my %CHIP = (   # shorter names for the row of categories
      en => { cafes => 'Cafés', desserts => 'Desserts', juice => 'Juice', italian => 'Italian', asian => 'Asian', indian => 'Indian', egyptian => 'Egyptian', grills => 'Grills', 'syrian-lebanese' => 'Shawarma', healthy => 'Healthy' },
      ar => { italian => 'إيطالي', asian => 'آسيوي', indian => 'هندي', grills => 'مشويات', 'syrian-lebanese' => 'شاورما وسوري' },
    );
    my @ASKED = map { "/best/cairo/$_/" } qw(maadi zamalek heliopolis nasr-city fifth-settlement mohandessin sheikh-zayed);   # the areas people ask for most, as on the home page

    my ($pages, $held) = (0, 0);
    for my $l (@LANGS) {
      for my $s (@SCOPES) {
        next if $ENV{BEST} && $s->{key} ne $ENV{BEST};   # BEST=/best/cairo/maadi/ builds one place's pages: for previews only
        my @cats = grep { $s->{lists}{$_} } map { $_->{slug} } @PCATS;
        for my $c (@cats) {
          my @ids = @{ $s->{lists}{$c} };
          my $n = scalar @ids;
          my $cat = $PCAT{$c};
          my $key = $pkey->($s, $c);
          my $best = $l eq 'ar' ? $cat->{ar_best} : $cat->{en_best};
          my $catn = $l eq 'ar' ? $cat->{ar_best} : $cat->{en};
          my ($short, $full) = ($s->{$l}, $s->{"full_$l"});
          my $date = fmt_date($l, $PDATE);
          my $num = $s->{numbers}{$c} // { seen => $n, kept => $n };
          my $h1 = $B->($l, 'h1', cat => esc($catn), place => esc($short));

          # title: the longest of these that fits in 65 characters (they stay unique: every page has its own place + category)
          my $base = $B->($l, 'h1', cat => $catn, place => $full);
          my @titles = $l eq 'ar'
            ? ("$base " . $B->($l, 'by_google'), "$base | فوديدو", $base, $B->($l, 'h1', cat => $catn, place => $short))
            : ("$base: " . $B->($l, 'top', n => $n) . ' ' . $B->($l, 'by_google'), "$base: " . $B->($l, 'top', n => $n) . ' | Foodidu', "$base: " . $B->($l, 'top', n => $n), $base);
          my ($title) = grep { length($_) <= 65 } @titles;
          $title //= $titles[-1];

          # description: as many of the first three names as fit in 165 characters
          my @named = map { "$P{$_}{n} (" . sprintf('%.1f', $P{$_}{r}) . ')' } @ids[0 .. ($n > 3 ? 2 : $n - 1)];
          my $desc;
          for my $take (reverse 1 .. scalar @named) {
            for my $tail ($B->($l, 'desc_tail'), '') {
              my $d = $B->($l, 'desc', n => $n, best => $best, place => $full, top => $join->($l, @named[0 .. $take - 1])) . $tail;
              if (length($d) <= 165) { $desc = $d; last }
            }
            last if $desc;
          }
          $desc //= $B->($l, 'desc', n => $n, best => $best, place => $full, top => $named[0]);

          my @crumbs = ([T($l, 'home'), path_for($l, '/')], [$B->($l, 'crumb'), path_for($l, '/best/')]);
          push @crumbs, [$_->{$l}, path_for($l, $_->{key})] for grep { $_->{kind} ne 'country' } @{ $s->{up} };
          push @crumbs, [$short, path_for($l, $s->{key})] if $s->{kind} ne 'country';
          push @crumbs, [$cat->{$l}, path_for($l, $key)] if $c ne $s->{main};

          my $chips = join '', map {   # the page's own category comes first, so a phone shows it without a swipe
            my $k = $_;
            qq{<a href="} . path_for($l, $pkey->($s, $k)) . '"' . ($k eq $c ? ' aria-current="page"' : '') . qq{><span class="e" aria-hidden="true">$EMO{$k}</span>} . esc($CHIP{$l}{$k} // $PCAT{$k}{$l}) . '</a>';
          } sort { ($b eq $c) <=> ($a eq $c) } @cats;

          # the places under this one that have the same list (Egypt -> cities, a city -> its areas): the busiest ones under the title, all of them after the list
          my @kids = grep { $_->{lists}{$c} } @{ $s->{kids} };
          my $cities = $s->{kind} eq 'country';
          my $kid = sub { my $x = shift; '<a href="' . path_for($l, $pkey->($x, $c)) . '">' . esc($x->{$l}) . '</a>' };
          my ($kids, $hot) = ('', '');
          if (@kids) {
            $kids = '<section class="wrap section-tight" aria-labelledby="best-kids"><div class="section-head"><h2 class="h2" id="best-kids">'
              . ($c eq $s->{main} ? $B->($l, $cities ? 'cities_h' : 'areas_h', place => esc($short)) : $B->($l, $cities ? 'by_city_h' : 'by_area_h', cat => esc($cat->{$l}))) . '</h2></div><ul class="best-where">'
              . join('', map { '<li>' . $kid->($_) . '</li>' } sort { $l eq 'ar' ? ($a->{ar} =~ s/^ال//r) cmp ($b->{ar} =~ s/^ال//r) : $a->{en} cmp $b->{en} } @kids) . '</ul></section>';
            my %asked; my $z = 0; $asked{$_} = ++$z for @ASKED;
            my %busy; for my $x (@kids) { $busy{ $x->{key} } += $P{$_}{v} for @{ $x->{lists}{ $x->{main} } } }
            my @hot = sort { ($asked{ $a->{key} } // 99) <=> ($asked{ $b->{key} } // 99) || $busy{ $b->{key} } <=> $busy{ $a->{key} } } @kids;
            splice @hot, 7 if @hot > 8;
            $hot = '<nav class="best-nav where" aria-label="' . $B->($l, $cities ? 'in_city' : 'in_area') . '"><b>' . icon('pin') . $B->($l, $cities ? 'in_city' : 'in_area') . '</b>' . join('', map { $kid->($_) } @hot)
              . (@hot < @kids ? '<a class="all" href="#best-kids">' . $B->($l, $cities ? 'all_cities' : 'all_areas', n => scalar @kids) . '</a>' : '') . '</nav>';
          }

          # the same list close by: an area of a city gets the whole city and what is around it, a town its nearest towns and
          # cities. The page of a city itself (not its categories, whose pages in towns are held) gets the towns around it.
          my $near = '';
          if ($s->{kind} eq 'area' || ($s->{kind} eq 'hub' && $c eq $s->{main})) {
            my $in_city = $s->{kind} eq 'area' && $s->{parent}{kind} eq 'hub';
            my @around = grep { $_->{lists}{$c} } @{ $around{ $s->{key} } //= $nearby->($s) };
            splice @around, 6 if @around > 6;
            my @links = map { qq{<li><a href="} . path_for($l, $pkey->($_, $c)) . '"><b>' . esc($_->{$l}) . '</b><small>' . $nplaces->($l, scalar @{ $_->{lists}{$c} }) . '</small></a></li>' } @around;
            unshift @links, qq{<li><a href="} . path_for($l, $pkey->($s->{parent}, $c)) . '"><b>' . $B->($l, 'all_in', place => esc($s->{parent}{$l})) . '</b><small>'
              . $nplaces->($l, scalar @{ $s->{parent}{lists}{$c} }) . '</small></a></li>' if $in_city && $s->{parent}{lists}{$c};
            $near = qq{<section class="wrap section-tight" aria-labelledby="best-near"><div class="section-head"><h2 class="h2" id="best-near">} . $B->($l, (grep { $_->{kind} eq 'area' && $_->{parent}{kind} eq 'hub' } $s, @around) ? 'near_h' : 'near_town_h', cat => esc($cat->{$l}))
              . '</h2></div><ul class="best-grid' . (@links % 3 ? '' : ' by3') . '">' . join('', @links) . '</ul></section>' if @links;
          }

          my $wide = $s->{kind} ne 'area';
          my $ex = $c eq $s->{main} ? $EXTRA->{$key} : undef;
          my ($offers, @xqa) = ('');
          if ($ex && $ex->{here}) {
            my @here = @{ $ex->{here} };
            my %mine = map { ($_ => 1) } map { @$_ } values %{ $ex->{offers} // {} };   # places of the guide come first, one offer per place
            # then the big savings; a chain with branches all over the city and an offer that needs one bank wallet stand back, so each area shows its own places
            my %score = map { ($_->{id} => save_pct($_) + ($mine{ $_->{id} } ? 1000 : ($wide ? 0 : -3 * ($OFMORE{ $_->{id} } > 10 ? 10 : $OFMORE{ $_->{id} })) - (grep({ $_ eq 'etisalat' } @{ $_->{flags} // [] }) ? 40 : 0))) } @here;
            my %seen; my @pick = grep { !$seen{ lc($_->{name}{en}) =~ tr/é/e/r }++ } sort { $score{ $b->{id} } <=> $score{ $a->{id} } || $a->{id} cmp $b->{id} } @here;
            # an offer a card on this page points to must be in the section
            my %need = map { ($_->{id} => 1) } grep { $_ } map { $xbest->($ex, $_) } @ids;
            @pick = ((grep { $need{ $_->{id} } } @pick), (grep { !$need{ $_->{id} } } @pick));
            splice @pick, 8 if @pick > 8;
            @pick = sort { save_pct($b) <=> save_pct($a) } @pick;
            my %in = map { ($_->{area}{slug} => 1) } grep { $_->{area} } $s, map { ($_, @{ $_->{kids} // [] }) } @{ $s->{kids} };
            my %b; my @codes = grep { !$b{ $_->{key} }++ } map { $BYKEY{ $_->{code} } // () } sort { $a->{n} cmp $b->{n} } grep { $_->{code} && $in{ $_->{a} } } values %P;
            splice @codes, 8 if @codes > 8;
            if (@pick) {
              my $all = '<a class="btn btn-ink" href="' . path_for($l, '/offers/') . '">' . $B->($l, 'x_of_all') . ' ' . icon('arrow', 'flip') . '</a>';
              $offers = '<section class="wrap section-tight best-offers" aria-labelledby="best-offers"><div class="section-head"><div><p class="eyebrow">' . $B->($l, 'x_of_eyebrow') . '</p><h2 class="h2" id="best-offers">' . $B->($l, 'x_of_h', place => esc($short))
                . '</h2><p class="section-sub">' . $B->($l, 'x_of_p', n => noffers($l, scalar @here), max => of_max(@here), place => esc($short), date => fmt_date($l, $OF->{lastChecked} =~ /^\d/ ? $OF->{lastChecked} : $OF_DATE)) . "</p></div>$all</div>" . of_rows($l, 'h3', \@pick, photo => 1, here => ($wide ? undef : $short), more => sub { my $n = $OFMORE{ $_[0]{id} } // 0; $n > 0 ? $n : 0 })
                . (@codes ? '<h3 class="best-h best-codes-h">' . $B->($l, 'x_codes_h', place => esc($short)) . '</h3><ul class="best-codes">' . join('', map { '<li><a href="' . brand_url($_, $l) . '"><span class="logo-tile">' . logo_img($_, $l, 40) . '</span><span><b>' . esc($_->{name}{$l}) . '</b><small>' . esc($_->{offer}{$l}) . '</small></span></a></li>' } @codes) . '</ul>' : '')
                . "<p class=\"more-mobile\">$all</p></section>";
              my @top = @pick > 5 ? @pick[0 .. 4] : @pick;
              @xqa = ([$B->($l, 'x_q', place => esc($short)), $B->($l, 'x_a', names => $join->($l, map { $B->($l, 'x_a1', name => esc($_->{name}{$l}), pct => save_pct($_)) } @top), date => fmt_date($l, $OF->{lastChecked}))]);
            }
          }
          my ($hero, @ph) = $shots->($c, @ids[0 .. 2]);
          my $i = 0;
          my @cards = map { my $id = $_; $card->($l, $id, ++$i, $wide, $c, $ex, $ph[$i - 1]) } @ids;
          my $band = '<aside class="best-app"><img src="/img/mascot/didu-point.svg" alt="" width="96" height="96" loading="lazy"><div><p class="best-app-t">' . $B->($l, 'app_t')
            . '</p><p>' . $B->($l, 'app_p') . '</p></div>' . store_buttons($l) . '</aside>';
          my $top = '<ol class="best-list top">' . join('', @cards[0 .. 2]) . '</ol>';
          my $m = @cards - 3;
          my $gap = -$m % 3;   # the last row of three gets a card for restaurant owners when it is not full
          my $team = '';   # a city or the country shows a place our team tried in one of its areas (data/guide-extras.json)
          if ($wide && $c eq $s->{main}) {
            my @tried = sort { $b->[2]{date} cmp $a->[2]{date} } map { my $x = $_; my $rv = $EXTRA->{ $x->{key} }{reviews} // {}; map { [$x, $_, $rv->{$_}{team}] } grep { $rv->{$_}{team} && $P{$_} } sort keys %$rv }
              grep { $_->{kind} eq 'area' && $EXTRA->{ $_->{key} } } map { ($_, @{ $_->{kids} // [] }) } @{ $s->{kids} };
            if (my $t = $tried[0]) {
              my ($x, $id, $rv) = @$t;
              $team = '<aside class="best-tried"><img src="/img/mascot/didu-party.svg" alt="" width="72" height="72" loading="lazy"><div><p class="best-tried-k">' . $B->($l, 'x_pick') . '</p><p class="best-tried-n"><b dir="auto">' . esc(($names->($l, $P{$id}{n}))[0]) . '</b> <span>' . esc($x->{$l}) . ' · ' . ('★' x $rv->{rating}) . '</span></p><blockquote>'
                . esc($rv->{text}{$l}) . '</blockquote><a href="' . path_for($l, $x->{key}) . "#p-$id\">" . $B->($l, 'x_pick_go') . ' ' . icon('arrow', 'flip') . '</a></div></aside>';
            }
          }
          my $rest = '<p class="best-h">' . $B->($l, 'rest_h', a => 4, b => $n) . '</p><ol class="best-list' . ($m > 9 ? ' cut' : '') . '" start="4">' . join('', @cards[3 .. $#cards])
            . ($gap ? '<li class="best-add' . ($m % 2 ? '' : ' even') . qq{" style="--span:$gap"><img class="didu" src="/img/mascot/didu-point.svg" alt="" width="80" height="80" loading="lazy"><div><h3>} . T($l, 'of_add') . '</h3><p>' . T($l, 'of_add_p') . '</p><a class="btn btn-ink" href="' . path_for($l, '/business/') . '">' . T($l, 'of_add_btn') . '</a></div></li>' : '') . '</ol>'
            . ($m > 9 ? '<button class="btn btn-line best-more" type="button">' . $B->($l, 'x_rest', n => $m - 7) . '</button>' : '');
          # Foodidu's offers for the area stand between the first three and the others; without them the app does, on a long list
          my $list = $offers ? "$top$team</section>$offers<section class=\"wrap section-tight\">$rest$band" : $m > 4 ? "$top$team$band$rest" : "$top$team$rest$band";
          my $late_n = scalar grep { $P{$_}{late} } @ids;
          my $reviews_n = 0; $reviews_n += $P{$_}{v} for @ids;
          my $best_r = sprintf('%.1f', (sort { $b <=> $a } map { $P{$_}{r} } @ids)[0]);
          my @stats = ([$n, $nplaces->($l, $n) =~ s/^[\d,]+\s*//r || $nplaces->($l, $n)], [$best_r, $B->($l, 'st_top')],
            ($late_n >= 3 ? [$late_n, $B->($l, 'st_late')] : [fmt_n($reviews_n), $B->($l, 'st_reviews')]));
          my $stats = '<ul class="best-stats">' . join('', map { "<li><b>$_->[0]</b> $_->[1]</li>" } @stats) . '</ul>';
          my @nums = $l eq 'ar' ? ('١', '٢', '٣') : (1, 2, 3);
          my $shot = '<div class="best-shot" aria-hidden="true"><picture><source media="(min-width: 960px)" srcset="/img/of/' . $hero . '.webp"><img src="data:image/gif;base64,R0lGODlhAQABAAAAACH5BAEKAAEALAAAAAABAAEAAAICTAEAOw==" alt="" width="576" height="300"></picture>'
            . qq{<p class="st"><b>$best_r</b> <span>★</span></p><img class="didu" src="/img/mascot/@{[ $SEASON ? 'didu-santa-2' : 'didu-party' ]}.svg" alt="" width="104" height="104" loading="lazy"></div>};
          my %v = (best => esc($best), place => esc($full), seen => fmt_n($num->{seen}), kept => fmt_n($num->{kept}), minr => $MINR, minv => $MINV, date => $date);
          my @qa;
          {
            my ($first, @rest) = @ids[0 .. ($n > 3 ? 2 : $n - 1)];
            my $ans = $B->($l, 'a_top', a => esc($P{$first}{n}), ar => sprintf('%.1f', $P{$first}{r}), av => fmt_n($P{$first}{v}));
            $ans .= $B->($l, 'a_then', rest => $join->($l, map { esc($P{$_}{n}) . ' (' . sprintf('%.1f', $P{$_}{r}) . ')' } @rest)) if @rest;
            push @qa, [$B->($l, 'q_top', %v), "$ans."];
            my @late = grep { $P{$_}{late} } @ids;
            push @qa, [$B->($l, 'q_late', %v), $B->($l, 'a_late', names => $join->($l, map { esc($P{$_}{n}) } @late[0 .. ($#late < 4 ? $#late : 4)]))] if @late;
            push @qa, [$B->($l, 'q_count', %v), $B->($l, 'a_count', %v)];
            unshift @qa, @xqa;
          }

          my $body = <<"HTML";
<section class="page-hero best-hero">
<div class="wrap best-hero-in">
<div>
@{[ crumbs_html($l, \@crumbs) ]}
<p class="eyebrow">@{[ $B->($l, 'eyebrow') ]}</p>
<h1>$h1</h1>
<p class="lede">@{[ $B->($l, 'lede', %v, n => $n) ]}</p>
$stats
</div>
$shot
</div>
<div class="wrap">
<nav class="best-nav" aria-label="@{[ $B->($l, 'cats_h', place => esc($short)) ]}">$chips</nav>
$hot
</div>
</section>
<div class="scallop" aria-hidden="true"></div>
<section class="wrap section-tight" aria-labelledby="best-list">
<div class="section-head"><h2 class="h2" id="best-list">@{[ $B->($l, 'list_h', n => $n, places => $nplaces->($l, $n)) ]}</h2>
<p class="best-note"><a href="#best-how">@{[ $B->($l, 'how_link') ]}</a> @{[ T($l, 'of_ph_note') ]}</p>
<button class="best-open" type="button" aria-pressed="false" hidden><i aria-hidden="true"></i><span>@{[ $B->($l, 'x_open') ]}</span> <b></b></button></div>
$list
</section>
$kids
$near
<section class="wrap section-tight" aria-labelledby="best-how">
<div class="section-head"><h2 class="h2" id="best-how">@{[ $B->($l, 'how_h') ]}</h2></div>
<ol class="steps">
<li class="step"><span class="num" aria-hidden="true">$nums[0]</span><h3>@{[ $B->($l, 's1', %v) ]}</h3><p>@{[ $B->($l, 's1p', %v) ]}</p></li>
<li class="step"><span class="num" aria-hidden="true">$nums[1]</span><h3>@{[ $B->($l, 's2', %v) ]}</h3><p>@{[ $B->($l, 's2p', %v) ]}</p></li>
<li class="step"><span class="num" aria-hidden="true">$nums[2]</span><h3>@{[ $B->($l, 's3', %v) ]}</h3><p>@{[ $B->($l, 's3p', %v) ]}</p></li>
</ol>
</section>
@{[ app_section($l) ]}
<section class="wrap section-tight two-col" aria-labelledby="best-faq">
<div><p class="eyebrow">@{[ T($l, 'faq_eyebrow') ]}</p><h2 class="h2" id="best-faq">@{[ T($l, 'faq_title') ]}</h2></div>
@{[ faq_html(@qa) ]}
</section>
HTML
          # Google gets Egypt, the cities, the areas and the categories of Egypt and of a city. A category inside an area or a
          # town ("Best sushi in Maadi", 560 pages per language on 3 Dec 2026) is held back: noindex and out of the sitemap, still
          # linked for visitors. 1,380 near-identical pages at once on a young site would spread Google's crawl and could make
          # it judge the whole site thin (scaled content). Open them in steps once the area pages are indexed and get impressions.
          my $hold = $s->{kind} eq 'area' && $c ne $s->{main};
          my $pos = 0;
          layout(lang => $l, key => $key, title => $title, desc => $desc, body => $body, crumbs => \@crumbs, pagetype => 'CollectionPage', lastmod => ($offers && $OF_DATE gt $PDATE ? $OF_DATE : $PDATE), hold => $hold, nav => 'best',
            ld => [ { '@type' => 'ItemList', name => strip_tags($h1), numberOfItems => $n,
              itemListElement => [ map { { '@type' => 'ListItem', position => ++$pos, name => $P{$_}{n}, url => absu(path_for($l, $key)) . "#p-$_" } } @ids ] }, faq_ld(@qa) ]);
          $pages++;
          $held++ if $hold;
        }
      }
    }
    printf "Built %d best-places pages for %d areas (%d places), %d of them held out of Google\n", $pages, scalar(grep { $_->{kind} eq 'area' } @SCOPES), scalar keys %P, $held;
  }
}

# ---------- /get/ : one link to the app for every campaign. static/js/site.js sends a phone straight to its own store;
# a computer sees both buttons. /get/?c=instagram-bio names the campaign: the App Store gets it as ct (with $APP_PT),
# Google Play as utm_campaign. The app banner's QR code is /get/?c=website-qr. Not indexed, not in the sitemap.
{
  my $body = '<section class="page-hero"><div class="wrap"><h1>Get the Foodidu app</h1><p class="lede">Promo codes and places near you. Free, no sign-up.</p>'
    . '<p class="lede" lang="ar" dir="rtl">حمّل تطبيق فوديدو: أكواد خصم وأماكن قريبة منك. مجاني وبدون تسجيل.</p><div class="get-stores" data-app-id="' . $APP_ID . '" data-pt="' . $APP_PT . '">' . store_buttons('en') . '</div></div></section><div class="scallop" aria-hidden="true"></div>';
  layout(lang => 'en', key => '/get/', title => 'Get the Foodidu app | Foodidu', desc => 'Download Foodidu for iPhone and Android: promo codes and places near you.', body => $body, noindex => 1, nolang => 1);
}

# ---------- 404 (bilingual, noindex)
{
  my $body = <<"HTML";
<section class="wrap lost">
<img class="didu" src="/img/mascot/didu-search.svg" alt="" width="220" height="220">
<h1>This page went out for delivery.</h1>
<p>We couldn't find that page. The code you're looking for is probably on our promo codes page.</p>
<div class="row"><a class="btn btn-ink" href="/promo-codes/">Browse promo codes</a><a class="btn btn-line" href="/">Back to home</a></div>
<div lang="ar" dir="rtl" style="margin-top:48px">
<h2 class="h2">يبدو أن هذه الصفحة خرجت للتوصيل.</h2>
<p>لم نجد هذه الصفحة. الكود الذي تبحث عنه موجود غالباً في صفحة أكواد الخصم.</p>
<div class="row"><a class="btn btn-ink" href="/ar/promo-codes/">تصفّح أكواد الخصم</a><a class="btn btn-line" href="/ar/">العودة للرئيسية</a></div>
</div>
</section>
HTML
  layout(lang => 'en', key => '/404/', title => 'Page not found | Foodidu', desc => "We couldn't find that page.", body => $body, noindex => 1, nolang => 1, file => "$OUT/404.html");
}

# ---------- ad landing pages (data/landings.json): one language each, noindex, not in the sitemap, linked from nowhere on the site.
# The code, offer, terms, logo and checked date come from the brand in brands.json; the rest of the copy is the landing's own.
for my $p (@LANDINGS) {
  my $l = $p->{lang};
  my $b = $BYKEY{ $p->{brand} // '' } // die "data/landings.json: \"$p->{slug}\" needs a brand from brands.json\n";
  die "data/landings.json: \"$p->{slug}\": $b->{key} has no code\n" if $b->{noCode} || !$b->{code};
  my %post = map { $_->{key} => $_ } @PUB;
  my $season = $p->{season} && $post{ $p->{season}{post} } ? '<p class="dd-more"><a href="' . post_url($post{ $p->{season}{post} }, $l) . '">' . esc($p->{season}{text}) . ' ' . icon('arrow', 'flip') . '</a></p>' : '';
  my $checked = fresh($b->{lastVerified}) ? '<p class="checked">' . icon('shield') . esc($p->{checked} =~ s/\{date\}/fmt_date($l, $b->{lastVerified})/er) . '</p>' : '';
  my $why = join '', map { '<li><span class="pick-ic">' . icon($_->[0]) . '</span><div><b>' . esc($_->[1]) . '</b><span>' . esc($_->[2]) . '</span></div></li>' } @{ $p->{why} };
  my $steps = join '', map { '<li><div><b>' . esc($_->[0]) . '</b><span>' . esc($_->[1]) . '</span></div></li>' } @{ $p->{steps} };
  my $go = qq{<a class="btn btn-leaf" href="} . esc($p->{url}) . qq{" rel="nofollow sponsored noopener" target="_blank" data-track="brand_link_click" data-brand="$b->{key}">} . esc($p->{go}) . ' ' . icon('external') . '</a>';
  my $body = <<"HTML";
<section class="page-hero brand-hero lp-hero">
<div class="wrap">
<div class="bp">
<div class="bp-id"><span class="bp-logo"><span class="logo-tile">@{[ logo_img($b, $l, 104, 1) ]}</span></span>
<div class="bp-head"><h1>@{[ esc($p->{h1}) ]}</h1></div></div>
<div class="bp-lede"><p class="lede">@{[ esc($p->{lede}) ]}</p>$checked</div>
<div class="coupons bp-coupons">
<div class="coupon-card"><div class="ticket"><div class="ticket-main">@{[ deal_html($b, $l) ]}<p class="terms">@{[ icon('info') ]}<span><strong>@{[ T($l, 'b_terms') ]}:</strong> @{[ esc($b->{terms}{$l}) ]}</span></p></div><div class="ticket-stub">@{[ code_btn($b, $l, 1) ]}</div></div></div>
<div class="coupon-actions">$go</div>
</div>
</div>
</div>
</section>
<div class="scallop" aria-hidden="true"></div>
<div class="wrap brand-body ro-body">
<article class="prose">
<ul class="tips">$why</ul>
<section aria-labelledby="how-title"><h2 id="how-title">@{[ esc($p->{steps_title}) ]}</h2><ol class="how">$steps</ol></section>
$season
<section aria-labelledby="faq-title"><h2 id="faq-title">@{[ esc($p->{faq_title}) ]}</h2>@{[ faq_html(map { [esc($_->[0]), esc($_->[1])] } @{ $p->{faq} }) ]}</section>
<p class="note">@{[ esc($p->{disclosure}) ]}</p>
<p class="dd-more"><a href="@{[ brand_url($b, $l) ]}">@{[ esc($p->{more}) ]} @{[ icon('arrow', 'flip') ]}</a></p>
</article>
</div>
HTML
  layout(lang => $l, key => "/offer/$p->{slug}/", title => $p->{title}, desc => $p->{description}, body => $body, noindex => 1, nolang => 1, og => brand_og($b, $l));
  print 'Built ' . path_for($l, "/offer/$p->{slug}/") . " (ad landing, noindex)\n";
}

# ---------- /meet/ (Arabic) and /en/meet/ (English): the app's landing page (what Foodidu does, every feature, real screens, Didu). Hand-made
# pages in static/ (copied as they are), so only their sitemap entries come from here: title, description and date are read
# from each page itself (its JSON-LD dateModified), and alternates() pairs the two languages.
for my $l (@LANGS) {
  my $f = "$ROOT/static" . path_for($l, '/meet/') . 'index.html';
  next unless -f $f;
  my $h = slurp($f);
  my ($t) = $h =~ /<title>(.*?)<\/title>/s; my ($d) = $h =~ /<meta name="description" content="([^"]*)"/; my ($m) = $h =~ /"dateModified":\s*"(\d{4}-\d\d-\d\d)"/;
  push @PAGES, { key => '/meet/', lang => $l, lastmod => ($m // $DATA_DATE), title => $t, desc => $d };
}

# ------------------------------------------------------------------ sitemap, robots, manifest
{
  my %by;
  push @{ $by{$_->{key}} }, $_ for @PAGES;
  my $xml = qq{<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">\n};
  for my $key (sort { ($a eq '/' ? '' : $a) cmp ($b eq '/' ? '' : $b) } keys %by) {
    for my $p (sort { $a->{lang} cmp $b->{lang} } @{ $by{$key} }) {
      $xml .= "<url><loc>" . absu(path_for($p->{lang}, $key)) . "</loc><lastmod>$p->{lastmod}</lastmod>";
      $xml .= qq{<xhtml:link rel="alternate" hreflang="$_->[0]" href="$_->[1]"/>} for alternates($key);
      $xml .= "</url>\n";
    }
  }
  $xml .= "</urlset>\n";
  spit("$OUT/sitemap.xml", $xml);
  spit("$OUT/robots.txt", "User-agent: *\nAllow: /\n\nSitemap: $SITE/sitemap.xml\n");
  # llms.txt (llmstxt.org): a plain summary for AI assistants, built from the same data as the pages, so it never goes stale.
  {
    my $u = sub { absu(path_for('en', $_[0])) };
    my $sect = sub { my $re = shift; grep { $_->{lang} eq 'en' && $_->{key} =~ $re } sort { $a->{key} cmp $b->{key} } @PAGES };   # a section's English pages, the hub first
    my @best = $sect->(qr{^/best/});
    my @bizp = $BIZ ? $sect->(qr{^/business/}) : ();
    my $biz_txt = @bizp ? "\n## Foodidu Business (for restaurant and café owners in Egypt)\n\n"
      . "Foodidu Business is Foodidu's set of tools for restaurants and cafés in Egypt. Plans: "
      . join('; ', map { "$_->{name}{en}: $_->{price}{en} (" . lcfirst($_->{note}{en}) . ")" } @{ $BIZ->{plans} }) . ". "
      . ($BIZ->{whatsapp} ? "WhatsApp: +$BIZ->{whatsapp}{number}. " : '') . "Every page below has an Arabic version at the same address after /ar.\n\n"
      . join('', map { "- [" . ($_->{title} =~ s/ \| Foodidu(?: Business)?$//r) . "](" . absu($_->{key}) . "): $_->{desc}\n" } @bizp) : '';
    my $best_txt = @best ? "\n## Best places to eat in Egypt\n\n"
      . "Lists of restaurants and cafés ranked by their Google Maps rating and number of reviews: for Egypt, its cities and their areas, and by category (cafés, burgers, sushi and more) for Egypt and each city. "
      . "Foodidu did not rate these places and no place paid to appear. Every list has an Arabic version at the same address after /ar.\n\n"
      . join('', map { "- [" . ($_->{title} =~ s/ \| Foodidu$//r) . "](" . absu($_->{key}) . ")\n" } @best) : '';
    my $t = "# Foodidu (فوديدو)\n\n> " . strip_tags(T('en', 'a1')) . "\n\n"
      . "Foodidu lists promo codes and discounts for " . nbrands('en', scalar @BRANDS) . " in restaurants, groceries and online shopping. "
      . "Every code shows its conditions, and codes are checked by hand. The website and the app are free."
      . (@best ? " The website also lists the best restaurants and cafés in Egypt by Google rating." : '')
      . ($BIZ ? " Foodidu Business is the part of Foodidu for restaurant and café owners in Egypt." : '') . "\n\n"
      . "- Official logo: $SITE/img/foodidu-logo-512.png\n- iPhone app (App Store): $APPSTORE_URL\n- Android app (Google Play): $PLAY_URL\n"
      . "- Arabic version of the website: " . absu(path_for('ar', '/')) . "\n\n## Main pages\n\n"
      . "- [About Foodidu](" . $u->('/about/') . "): what Foodidu is, the website and the app, how codes are checked, official links\n"
      . "- [All promo codes](" . $u->('/promo-codes/') . "): every code on Foodidu, by category\n"
      . (@FO ? "- [First order promo codes](" . $u->('/first-order-promo-codes/') . "): codes for a first order on an app or website\n" : '')
      . (@KSA ? "- [Saudi Arabia promo codes](" . $u->('/ksa/') . "): the codes that work in Saudi Arabia, with the discount in riyals and what each one does not cover\n" : '')
      . "- [noon Food offers](" . $u->('/noon-food-offers/') . "): noon Food promo codes and restaurant discounts in the UAE, with their conditions and the day we read them\n"
      . ($OF ? "- [Restaurant offers in Egypt](" . $u->('/offers/') . "): coupons and bank card offers with their source and end date\n" : '')
      . (@DDEALS ? "- [Weekly day deals](" . $u->('/day-deals/') . "): offers that come back on the same weekday\n" : '')
      . "- [Code finder](" . $u->('/code-finder/') . "): paste a product link and get that store's codes\n"
      . (@PUB ? "- [Blog](" . $u->('/blog/') . "): saving guides and sale dates\n" : '')
      . (@best ? "- [Best restaurants in Egypt](" . $u->('/best/') . "): restaurants and cafés ranked by Google rating, by city, area and category\n" : '')
      . "- [Foodidu Business](" . $u->('/business/') . "): QR menu, loyalty program, ordering website and visibility for restaurants and cafés in Egypt\n"
      . $biz_txt
      . "\n## Promo codes by brand\n\n"
      . join('', map { "- [" . strip_tags(T('en', 'foot_code_link', name => $_->{name}{en})) . "](" . absu(brand_url($_, 'en')) . "): " . strip_tags(offers_text($_, 'en')) . "\n" } @BRANDS)
      . (@RESTS ? "\n## Restaurant offers\n\n" . join('', map { "- [" . strip_tags(T('en', 'ro_h1', name => $_->{name}{en})) . "](" . absu(rest_url($_, 'en')) . ")\n" } @RESTS) : '')
      . $best_txt
      . "\n## Official profiles\n\n" . join('', map { "- $_->[1]: $_->[2]\n" } @SOCIAL) . "- YouTube: $YOUTUBE_URL\n";
    spit("$OUT/llms.txt", $t);
  }
  spit("$OUT/site.webmanifest", JSON::PP->new->canonical->pretty->encode({
    name => 'Foodidu', short_name => 'Foodidu', description => 'Promo codes & discounts in Egypt and the GCC',
    start_url => '/', scope => '/', display => 'standalone', background_color => '#FFF9EB', theme_color => '#FFD15C',
    icons => [ { src => '/img/icon-192.png', sizes => '192x192', type => 'image/png' }, { src => '/img/icon-512.png', sizes => '512x512', type => 'image/png' } ] }));
  for my $f (['favicon.ico', 'img/favicon.ico'], ['apple-touch-icon.png', 'img/apple-touch-icon.png']) {
    my $src = "$ROOT/static/$f->[1]";
    spit("$OUT/$f->[0]", slurp($src, 1), 1) if -f $src;
  }
  printf "Built %d pages (%d indexable) into public/\n", scalar(@PAGES) + 1, scalar @PAGES;
}

# ------------------------------------------------------------------ /dashboard/ (internal: noindex, not in the sitemap)
# Everything the site holds, with health checks; live Google Analytics, Search Console and partner applications load
# in static/js/dashboard.js only after the owner signs in with Google.
{
  my $T = JSON::PP::true; my $F = JSON::PP::false;
  my ($measurement) = slurp("$ROOT/static/js/site.js") =~ /GA_ID = "([^"]+)"/;
  my @codes = map { my $b = $_; map { +{
      brand => $b->{name}{ar}, brandEn => $b->{name}{en}, key => $b->{key}, code => ($_->{noCode} ? 'بدون كود' : $_->{code}), offer => $_->{offer}{ar},
      category => $CATN{ $b->{category} }{ar}, region => strip_tags(region_label($b, 'ar')),
      exclusive => ($_->{exclusive} ? $T : $F), low => (($b->{priority} // '') eq 'low' ? $T : $F),
      checked => $_->{lastVerified}, page => brand_url($b, 'ar'), pageEn => brand_url($b, 'en') } } offers_of($b) } @BRANDS;
  my @rests = map { +{ key => $_->{key}, name => $_->{name}{ar}, offers => scalar(@{ $_->{offers} }), min => rest_min($_), save => rest_max_save($_),
      until => $_->{validUntil}, checked => $_->{lastChecked}, page => rest_url($_, 'ar'), pageEn => rest_url($_, 'en'), nameEn => $_->{name}{en}, menu => $_->{menu}{ar} // $_->{website} } } @RESTS;
  my @deals = map { my $d = $_; my $b = dd_brand($d) // dd_rest($d); +{ name => ($b ? $b->{name}{ar} : $d->{name}{ar}), title => $d->{title}{ar},
      days => [ map { $DAYN{ar}{$_} } @{ $d->{days} } ], checked => $d->{lastChecked}, source => $d->{source} } } @DDEALS;
  my @fps = grep { $_->[1] } map { my $k = $_; my ($r) = grep { $_->{key} eq $k } @RESTS; [$r, $r // $BYKEY{$k}] } feat_keys();   # [restaurant, partner]
  my ($fr, $fp) = @{ $fps[0] // [] };
  my %data = (
    built => (sort { $b cmp $a } $DATA_DATE, $RO_DATE, $DD_DATE, mdate($FT_FILE))[0],   # newest data file's date: stable between builds
    site => $SITE, pages => scalar(@PAGES),
    codes => \@codes, restaurants => \@rests, deals => \@deals,
    featured => ($fp ? { active => ($FEAT->{active} ? $T : $F), partner => join('، ', map { $_->[1]{name}{ar} } @fps), until => $FEAT->{until}, sponsored => ($FEAT->{sponsored} ? $T : $F),
      page => ($fr ? rest_url($fr, 'ar') : brand_url($fp, 'ar')) } : undef),
    ga => { measurementId => $measurement }, gsc => { site => "$SITE/" }, play => $PLAY_URL, appStore => $APPSTORE_URL,
    assets => { admin => asset('/js/admin.js'), art => asset('/js/art.js') }, repo => 'Abdelrahmann1/foodidu_website',
  );
  my $json = JSON::PP->new->canonical->encode(\%data); $json =~ s{</}{<\\/}g;
  my ($css, $dcss, $djs) = (asset('/css/site.css'), asset('/css/dashboard.css'), asset('/js/dashboard.js'));
  spit("$OUT/dashboard/index.html", <<"HTML");
<!doctype html>
<html lang="ar" dir="rtl">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>لوحة تحكم Foodidu</title>
<meta name="description" content="لوحة التحكم الداخلية لفريق Foodidu: المحتوى والإحصائيات وطلبات الشراكة.">
<meta name="robots" content="noindex,nofollow">
<meta name="theme-color" content="#FFD15C">
<link rel="icon" href="/favicon.ico" sizes="32x32">
<link rel="stylesheet" href="$css">
<link rel="stylesheet" href="$dcss">
<script src="$djs" defer></script>
</head>
<body class="dash-body">
<header class="dash-top">
<div class="dash-wrap dash-top-in">
<a class="dash-brand" href="/ar/"><img src="$LOGO" width="120" height="48" alt="Foodidu"><span>لوحة التحكم</span></a>
<div class="dash-auth" id="dash-auth"></div>
</div>
<nav class="dash-tabs dash-wrap" aria-label="أقسام لوحة التحكم">
<a href="#overview">نظرة عامة</a><a href="#content">المحتوى</a><a href="#manage">إدارة المحتوى</a><a href="#visitors">الزوار</a><a href="#google">جوجل</a><a href="#clarity">سلوك الزوار</a><a href="#applications">طلبات الشراكة</a><a href="#tools">الأدوات</a>
</nav>
</header>
<main id="main" class="dash dash-wrap">
<noscript><p class="dash-note">لوحة التحكم محتاجة JavaScript.</p></noscript>
<section id="overview" class="dash-sec" aria-labelledby="h-overview"></section>
<section id="content" class="dash-sec" aria-labelledby="h-content"></section>
<section id="manage" class="dash-sec" aria-labelledby="h-manage"></section>
<div class="dash-range" id="dash-range"></div>
<section id="visitors" class="dash-sec" aria-labelledby="h-visitors"></section>
<section id="google" class="dash-sec" aria-labelledby="h-google"></section>
<section id="clarity" class="dash-sec" aria-labelledby="h-clarity"></section>
<section id="applications" class="dash-sec" aria-labelledby="h-applications"></section>
<section id="tools" class="dash-sec" aria-labelledby="h-tools"></section>
<p class="dash-foot">آخر تحديث لبيانات المحتوى: <bdi>$data{built}</bdi> · الصفحة دي مش ظاهرة في جوجل.</p>
</main>
<script type="application/json" id="dash-data">$json</script>
</body>
</html>
HTML
  print "Built /dashboard/ (noindex)\n";
}
