/* KOBAYA — a fresh juice bar. A showcase website by Foodidu Business: the brand, the branches and the prices are
   made up, and nothing on it is sent anywhere. Content in English and Arabic. */
window.KOBAYA = (() => {
  const L = document.documentElement.lang === 'ar' ? 'ar' : 'en';
  const t = (v) => (v && typeof v === 'object' && !Array.isArray(v) ? v[L] : v);

  // every drink on the menu. juice = the colours in the cup, top to bottom ("layers" keeps them apart as bands);
  // garnish = the fruit on the rim (a kind from art.js)
  const DRINKS = [
    { key: 'mango', cat: 'juice', price: 75, juice: ['#FFC02E', '#FF9100'], garnish: 'mango', name: { en: 'Mango Ewais', ar: 'مانجا عويس' } },
    { key: 'strawberry', cat: 'juice', price: 65, juice: ['#FA5C7E', '#E02650'], garnish: 'strawberry', name: { en: 'Strawberry Rush', ar: 'فراولة فريش' } },
    { key: 'cane', cat: 'juice', price: 35, juice: ['#DCE97A', '#A9C93C'], garnish: 'lime', name: { en: 'Cane & Lime', ar: 'قصب بالليمون' } },
    { key: 'orange', cat: 'juice', price: 55, juice: ['#FFA63D', '#FF7A00'], garnish: 'orange', name: { en: 'Orange & Carrot', ar: 'برتقال بالجزر' } },
    { key: 'guava', cat: 'juice', price: 60, juice: ['#FFD0D8', '#FF9DAE'], garnish: 'guava', name: { en: 'Guava Cloud', ar: 'جوافة باللبن' } },
    { key: 'pom', cat: 'juice', price: 85, juice: ['#D42A4F', '#8E0F2A'], garnish: 'pom', name: { en: 'Pomegranate', ar: 'رمان' } },
    { key: 'lemon', cat: 'juice', price: 45, juice: ['#F1F48A', '#C6DE4E'], garnish: 'mint', name: { en: 'Lemon Mint', ar: 'ليمون بالنعناع' } },
    { key: 'berry', cat: 'smoothie', price: 95, juice: ['#8E6FF2', '#5132B8'], garnish: 'blueberry', name: { en: 'Berry Blue', ar: 'توت أزرق' } },
    { key: 'avocado', cat: 'smoothie', price: 110, juice: ['#CFE58A', '#86B53A'], garnish: 'avocado', name: { en: 'Avocado Royale', ar: 'أفوكادو بالعسل' } },
    { key: 'dates', cat: 'smoothie', price: 60, juice: ['#E6C7A2', '#B98552'], garnish: 'date', name: { en: 'Dates & Milk', ar: 'بلح باللبن' } },
    { key: 'banana', cat: 'smoothie', price: 55, juice: ['#FFF4BF', '#FFE07A'], garnish: 'banana', name: { en: 'Banana Milk', ar: 'موز باللبن' } },
    { key: 'fakh', cat: 'classic', price: 90, juice: ['#FFC02E', '#FA5C7E', '#FFF4BF'], layers: true, garnish: 'strawberry', name: { en: 'Fakhfakhina', ar: 'فخفخينا' } },
    { key: 'sobia', cat: 'classic', price: 40, juice: ['#FFFDF3', '#EFE4C8'], garnish: 'mint', name: { en: 'Sobia', ar: 'سوبيا' } },
    { key: 'tamr', cat: 'classic', price: 35, juice: ['#A35E2C', '#5E2F12'], garnish: 'lemon', name: { en: 'Tamarind', ar: 'تمر هندي' } },
    { key: 'karkade', cat: 'classic', price: 35, juice: ['#D62A58', '#8C0F33'], garnish: 'mint', name: { en: 'Hibiscus', ar: 'كركديه' } },
    { key: 'kharoub', cat: 'classic', price: 35, juice: ['#74441F', '#3A1F0C'], garnish: 'ice', name: { en: 'Carob', ar: 'خروب' } },
  ];

  const CATS = [
    { key: 'juice', name: { en: 'Fresh juice', ar: 'عصير فريش' } },
    { key: 'smoothie', name: { en: 'Smoothies', ar: 'سموذي' } },
    { key: 'classic', name: { en: 'Cairo classics', ar: 'مشاريب بلدي' } },
  ];

  // the hero: one slide per drink. big = the two giant words, c = the page's colours, on = the text colour on them,
  // floats = the fruit drifting round the cup
  const HERO = [
    { key: 'mango', c: ['#FFD34D', '#FFA21F'], on: '#2B1708', bar: '#FFC533', floats: ['mango', 'mint', 'ice', 'drop:#FFB21A'],
      big: { en: ['Mango', 'tango'], ar: ['مانجا', 'عويس'] }, badge: { en: 'Best seller', ar: 'الأكثر طلبًا' },
      line: { en: 'Ewais mango from Ismailia and nothing else. Thick enough to need the wide straw.', ar: 'مانجا عويس من الإسماعيلية ومفيش غيرها. تقيلة ومحتاجة الشاليموه العريض.' } },
    { key: 'strawberry', c: ['#FF7E9A', '#E5305A'], on: '#FFF7E0', bar: '#F0476A', floats: ['strawberry', 'mint', 'ice', 'drop:#FA5C7E'],
      big: { en: ['Straw', 'berry'], ar: ['فراولة', 'فريش'] }, badge: { en: 'In season', ar: 'في موسمها' },
      line: { en: 'Strawberries pressed while you watch, with their own sweetness and no syrup.', ar: 'فراولة بتتعصر قدامك، بحلاوتها هي ومن غير شربات.' } },
    { key: 'cane', c: ['#9BD957', '#4FA32A'], on: '#FFF7E0', bar: '#63B23B', floats: ['cane', 'lime', 'ice', 'mint'],
      big: { en: ['Sugar', 'cane'], ar: ['قصب', 'بلدي'] }, badge: { en: 'Pressed now', ar: 'معصور حالًا' },
      line: { en: 'Sugarcane through the press, a squeeze of lime and a lot of ice. The Cairo classic.', ar: 'قصب من العصّارة، عليه ليمون وتلج كتير. مشروب القاهرة الأصلي.' } },
    { key: 'berry', c: ['#9B80F7', '#5A3BD1'], on: '#FFF7E0', bar: '#6C4BD8', floats: ['blueberry', 'banana', 'ice', 'drop:#8E6FF2'],
      big: { en: ['Berry', 'blue'], ar: ['توت', 'أزرق'] }, badge: { en: 'New', ar: 'جديد' },
      line: { en: 'Blueberries, banana and cold milk, blended thick. Breakfast in a cup.', ar: 'توت أزرق وموز ولبن ساقع، مضروبين تقيل. فطار في كوباية.' } },
    { key: 'orange', c: ['#FFAE57', '#F2620F'], on: '#FFF7E0', bar: '#FF8A1F', floats: ['orange', 'carrot', 'ice', 'drop:#FFA63D'],
      big: { en: ['Orange', 'crush'], ar: ['برتقال', 'وجزر'] }, badge: { en: 'No sugar added', ar: 'من غير سكر' },
      line: { en: 'Baladi oranges and carrots, squeezed to order. Sweet enough without sugar.', ar: 'برتقال بلدي وجزر، معصورين على الطلب. حلوين من غير سكر.' } },
  ];

  // the words that go round the arc under the hero
  const RING = [
    { en: 'Pressed when you order', ar: 'بيتعصر لما تطلب' }, { en: 'No syrup', ar: 'من غير شربات' }, { en: 'No powder', ar: 'من غير بودرة' },
    { en: 'Ice cold', ar: 'ساقع تلج' }, { en: 'Open till late', ar: 'فاتحين لآخر الليل' }, { en: 'The 10th cup is on us', ar: 'الكوباية العاشرة علينا' },
  ];

  // mix your own: up to three fruits, a size and extras
  const FRUITS = [
    { key: 'mango', col: '#FFB21A', name: { en: 'Mango', ar: 'مانجا' } },
    { key: 'strawberry', col: '#F8486E', name: { en: 'Strawberry', ar: 'فراولة' } },
    { key: 'orange', col: '#FF8A1F', name: { en: 'Orange', ar: 'برتقال' } },
    { key: 'guava', col: '#FFA9B8', name: { en: 'Guava', ar: 'جوافة' } },
    { key: 'pom', col: '#B5173B', name: { en: 'Pomegranate', ar: 'رمان' } },
    { key: 'kiwi', col: '#9BCB4B', name: { en: 'Kiwi', ar: 'كيوي' } },
    { key: 'blueberry', col: '#6B4BD6', name: { en: 'Blueberry', ar: 'توت أزرق' } },
    { key: 'banana', col: '#FFE07A', name: { en: 'Banana', ar: 'موز' } },
  ];
  const SIZES = [
    { key: 'S', price: 45, scale: 0.8, name: { en: 'Small', ar: 'صغير' } },
    { key: 'M', price: 60, scale: 0.9, name: { en: 'Medium', ar: 'وسط' } },
    { key: 'L', price: 75, scale: 1, name: { en: 'Large', ar: 'كبير' } },
  ];
  const EXTRAS = [
    { key: 'mint', price: 5, name: { en: 'Mint', ar: 'نعناع' } },
    { key: 'ginger', price: 5, name: { en: 'Ginger', ar: 'جنزبيل' } },
    { key: 'honey', price: 10, name: { en: 'Honey', ar: 'عسل' } },
    { key: 'chia', price: 10, name: { en: 'Chia', ar: 'شيا' } },
  ];
  const MAX_FRUITS = 3;

  // the drinks on the wheel
  const WHEEL = ['mango', 'strawberry', 'cane', 'berry', 'orange', 'guava', 'pom', 'lemon', 'avocado', 'fakh', 'karkade', 'banana'];

  // branches. open/close in Cairo time; a close hour past midnight is written past 24. Days: 0 = Sunday.
  const HOURS = [
    { days: [6, 0, 1, 2, 3], open: 10, close: 25, label: { en: 'Saturday to Wednesday', ar: 'السبت للأربعاء' }, time: { en: '10 am to 1 am', ar: '١٠ الصبح لـ ١ بالليل' } },
    { days: [4, 5], open: 10, close: 27, label: { en: 'Thursday and Friday', ar: 'الخميس والجمعة' }, time: { en: '10 am to 3 am', ar: '١٠ الصبح لـ ٣ الفجر' } },
  ];
  const BRANCHES = [
    { key: 'zamalek', x: 172, y: 112, name: { en: 'Zamalek', ar: 'الزمالك' }, where: { en: 'A few steps from the Nile, with a window for walk-up orders.', ar: 'على بُعد خطوات من النيل، وشباك للطلبات السريعة.' } },
    { key: 'maadi', x: 262, y: 236, name: { en: 'Maadi', ar: 'المعادي' }, where: { en: 'Under the trees of Road 9, with seats outside.', ar: 'تحت شجر شارع ٩، وقعدة برّه.' } },
    { key: 'zayed', x: 66, y: 74, name: { en: 'Sheikh Zayed', ar: 'الشيخ زايد' }, where: { en: 'Drive up, order from the car, drive off.', ar: 'تعالى بعربيتك، اطلب وإنت قاعد، وامشي.' } },
  ];

  const T = {
    add: { en: 'Add to my order', ar: 'ضيف لطلبي' },
    added: { en: 'Added to your order:', ar: 'اتضاف لطلبك:' },
    less: { en: 'One less', ar: 'واحدة أقل' }, more: { en: 'One more', ar: 'واحدة كمان' },
    qty: { en: 'How many', ar: 'العدد' },
    pick: { en: 'Pick a drink', ar: 'اختار مشروب' }, prev: { en: 'Previous drink', ar: 'المشروب السابق' }, next: { en: 'Next drink', ar: 'المشروب التالي' },
    size: { en: '1. Size', ar: '١. الحجم' },
    fruits: { en: '2. Up to three fruits', ar: '٢. لحد تلات فواكه' },
    extras: { en: '3. Extras', ar: '٣. إضافات' },
    pour: { en: 'Pour it', ar: 'صُبّها' },
    mixName: { en: 'Your mix', ar: 'خلطتك' },
    mixEmpty: { en: 'Press a fruit to start', ar: 'دوس على فاكهة وابدأ' },
    mixFull: { en: 'Three fruits is the limit. Take one out first.', ar: 'تلات فواكه كفاية. شيل واحدة الأول.' },
    mixNeed: { en: 'Pick at least one fruit first.', ar: 'اختار فاكهة واحدة على الأقل.' },
    slipTitle: { en: 'Your order', ar: 'طلبك' },
    slipEmpty: { en: 'Nothing here yet. Add a drink or pour a mix.', ar: 'لسه مفيش حاجة. ضيف مشروب أو صُبّ خلطة.' },
    cups: { en: 'Cups', ar: 'عدد الكوبايات' }, total: { en: 'Total', ar: 'الإجمالي' },
    send: { en: 'Send my order', ar: 'ابعت طلبي' },
    clear: { en: 'Empty it', ar: 'فضّيه' },
    note: { en: 'This is a showcase website: nothing is sent and nothing is charged.', ar: 'ده موقع للعرض: مفيش حاجة بتتبعت ومفيش فلوس بتتدفع.' },
    sent: { en: 'Got it (demo). On a real website this order lands on the kitchen screen and on WhatsApp.', ar: 'تمام (تجربة). في موقع حقيقي الطلب ده بيوصل شاشة المطبخ والواتساب.' },
    remove: { en: 'Remove', ar: 'شيل' },
    addOne: { en: 'Add', ar: 'ضيف' },
    spin: { en: 'Drag to spin', ar: 'اسحب ولفّ' },
    stampsNone: { en: 'Add a cup to your order and watch it get stamped.', ar: 'ضيف كوباية لطلبك وشوف الختم.' },
    stampsSome: { en: 'Your order earns {n} of 9 stamps.', ar: 'طلبك بياخد {n} من ٩ أختام.' },
    stampsFull: { en: 'Nine stamps: your next cup is free.', ar: 'تسع أختام: الكوباية الجاية هدية.' },
    free: { en: 'FREE', ar: 'هدية' },
    openNow: { en: 'Open now', ar: 'فاتحين دلوقتي' }, closedNow: { en: 'Closed now', ar: 'قافلين دلوقتي' },
    directions: { en: 'Get directions', ar: 'الاتجاهات' },
    demoMap: { en: 'KOBAYA is a made-up brand for this showcase, so there is no real branch to drive to.', ar: 'كوباية براند من خيالنا للعرض، فمفيش فرع حقيقي تروحله.' },
    orderBtn: { en: 'Your order', ar: 'طلبك' },
  };

  return { L, t, T, DRINKS, CATS, HERO, RING, FRUITS, SIZES, EXTRAS, MAX_FRUITS, WHEEL, HOURS, BRANCHES };
})();
