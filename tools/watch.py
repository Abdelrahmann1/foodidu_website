#!/usr/bin/env python3
"""Is foodidu.com up? Opens the website and the app's address from outside and sends the owner an e-mail when one is down.

.github/workflows/watch.yml runs this about every 15 minutes. The e-mail is GitHub's own: this script opens an issue that
names the owner, and closes it (one more e-mail) when everything answers again. No account and no key of its own.

    python3 tools/watch.py      looks and prints; without GITHUB_TOKEN nobody is told
"""
import concurrent.futures
import datetime
import functools
import json
import os
import re
import socket
import ssl
import sys
import time
import urllib.error
import urllib.request

SITE = os.environ.get('WATCH_SITE', 'https://foodidu.com')
WWW = os.environ.get('WATCH_WWW', 'https://www.foodidu.com')
APP = os.environ.get('WATCH_APP', 'https://app.foodidu.com')
OTHERS = os.environ.get('WATCH_OTHERS', 'https://www.google.com/generate_204 https://www.cloudflare.com/cdn-cgi/trace').split()
TIMEOUT = int(os.environ.get('WATCH_TIMEOUT', '15'))
PAUSES = [int(x) for x in os.environ.get('WATCH_PAUSES', '30,60,60').split(',')]  # seconds before each new try: one hiccup is no alarm

API = os.environ.get('GITHUB_API_URL', 'https://api.github.com')
REPO = os.environ.get('GITHUB_REPOSITORY', '')
OWNER = os.environ.get('GITHUB_REPOSITORY_OWNER', '')
TOKEN = os.environ.get('GITHUB_TOKEN', '')
BOT = 'github-actions[bot]'
AGAIN = 3 * 3600  # while something stays down: another e-mail after this many seconds


# ---------- one request ----------

class Stay(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None  # a redirect is an answer to look at, not to follow


def get(url):
    request = urllib.request.Request(url, headers={'User-Agent': 'foodidu-watch (GitHub Actions)'})
    try:
        with urllib.request.build_opener(Stay).open(request, timeout=TIMEOUT) as answer:
            return answer.status, answer.headers, answer.read(4_000_000).decode('utf-8', 'replace')
    except urllib.error.HTTPError as error:
        return error.code, error.headers, ''


def why(error):
    reason = getattr(error, 'reason', error)
    if isinstance(reason, ssl.SSLCertVerificationError):
        return 'شهادة الأمان مرفوضة، والمتصفح بيطلّع تحذير للزوار'
    if isinstance(reason, socket.timeout):
        return f'مابيردش خالص (استنينا {TIMEOUT} ثانية)'
    if isinstance(reason, socket.gaierror):
        return 'الاسم مالوش عنوان (DNS)'
    if isinstance(reason, ConnectionRefusedError):
        return 'السيرفر رافض الاتصال'
    if isinstance(reason, (ValueError, KeyError, AttributeError, TypeError)):
        return 'بيرد بحاجة مش مفهومة'
    return f'الاتصال بيقطع ({type(reason).__name__})'


# ---------- what has to be right; each returns what is wrong, or nothing ----------

def home():
    code, head, text = get(SITE + '/')
    if code != 200:
        return f'الصفحة الرئيسية بترد بخطأ {code}'
    if len(text) < 30_000 or '<link rel="canonical" href="https://foodidu.com/">' not in text:
        return 'الصفحة الرئيسية بتفتح ناقصة'
    if 'noindex' in (head.get('X-Robots-Tag') or '') + ''.join(re.findall(r'<meta name="robots"[^>]*>', text)):
        return 'الصفحة الرئيسية مقفولة قدام جوجل (noindex)'


def sitemap():
    code, _, text = get(SITE + '/sitemap.xml')
    if code != 200:
        return f'خريطة الموقع (sitemap.xml) بترد بخطأ {code}'
    if text.count('<loc>') < 300:
        return f'خريطة الموقع (sitemap.xml) فيها {text.count("<loc>")} صفحة بس'


def robots():
    code, _, text = get(SITE + '/robots.txt')
    if code != 200:
        return f'robots.txt بيرد بخطأ {code}'
    if re.search(r'(?mi)^\s*disallow:\s*/\s*$', text):
        return 'robots.txt بيمنع جوجل من الموقع كله'


def www():
    code, head, _ = get(WWW + '/')
    if (code, head.get('Location')) != (301, 'https://foodidu.com/'):
        return f'www.foodidu.com مش بيحوّل على foodidu.com (رد بـ {code})'


def dashboard():
    code, _, text = get(APP + '/api/v1/health/ready')
    if code != 200 or '"ok":true' not in text.replace(' ', ''):
        return f'الداشبورد مش جاهزة (ردت بـ {code})'


def login():
    code, _, text = get(APP + '/login')
    if code != 200 or len(text) < 2_000:
        return f'صفحة دخول الداشبورد مش بتفتح (ردت بـ {code})'


def lists():
    code, _, text = get(APP + '/api/app/v1/lists')
    if code != 200:
        return f'عروض وأكواد التطبيق بترد بخطأ {code}'
    counts = {name: len(items) for name, items in json.loads(text)['lists'].items()}
    if counts.get('categories', 0) < 10 or sum(counts.values()) < 40:
        return f'عروض وأكواد التطبيق راجعة ناقصة ({sum(counts.values())} بس)'


def places():
    code, _, text = get(APP + '/api/app/v1/places/count')
    if code != 200:
        return f'أماكن التطبيق بترد بخطأ {code}'
    count = json.loads(text)['count']
    if count < 300:
        return f'أماكن التطبيق راجعة ناقصة ({count} بس)'


DOWN = [('foodidu.com', home), ('foodidu.com', sitemap), ('foodidu.com', robots), ('foodidu.com', www),
        ('app.foodidu.com', dashboard), ('app.foodidu.com', login), ('app.foodidu.com', lists), ('app.foodidu.com', places)]


# ---------- what is not down yet, but will be ----------

def certificate(host):
    with socket.create_connection((host, 443), timeout=TIMEOUT) as line:
        with ssl.create_default_context().wrap_socket(line, server_hostname=host) as safe:
            days = int((ssl.cert_time_to_seconds(safe.getpeercert()['notAfter']) - time.time()) // 86400)
    if days < 14:
        return f'شهادة الأمان بتخلص بعد {days} يوم، ومااتجددتش لوحدها'


def build():
    built = json.loads(get(SITE + '/.well-known/build.json')[2])['built']
    days = (datetime.datetime.now(datetime.timezone.utc) - datetime.datetime.fromisoformat(built.replace('Z', '+00:00'))).days
    if days >= 3:  # the nightly build can come a day late
        return f'الموقع مااتحدّثش من {days} أيام، يعني النشر اليومي واقف'


SOON = [('foodidu.com', build)]
if SITE.startswith('https:'):
    SOON += [(host, functools.partial(certificate, host)) for host in (url.split('//')[1] for url in (SITE, WWW, APP))]


def look(checks, errors=True):
    """[(check, what is wrong)] for the checks that are not right, all looked at together."""
    def one(check):
        try:
            return check[1]()
        except Exception as error:  # no answer at all, or one that cannot be read
            return why(error) if errors else None
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        return [(check, wrong) for check, wrong in zip(checks, pool.map(one, checks)) if wrong]


def online():
    """Whether this machine reaches anybody else: if not, it is not our server that is down."""
    for url in OTHERS:
        try:
            if get(url)[0] in (200, 204):
                return True
        except Exception:
            pass
    return False


# ---------- telling the owner ----------

def github(method, path, body=None):
    request = urllib.request.Request(f'{API}/repos/{REPO}{path}', method=method, data=json.dumps(body).encode() if body else None, headers={
        'Authorization': f'Bearer {TOKEN}', 'Accept': 'application/vnd.github+json', 'Content-Type': 'application/json', 'User-Agent': 'foodidu-watch'})
    for wait in (5, 20, 40, 0):
        try:
            with urllib.request.urlopen(request, timeout=20) as answer:
                return json.load(answer)
        except (urllib.error.URLError, socket.timeout, ConnectionError):
            if not wait:
                raise
            time.sleep(wait if API.startswith('https:') else 0)


def alarms():
    """The alarms that are open now, by kind. Only our own: anybody can open an issue in a public repository."""
    found = {}
    for issue in github('GET', '/issues?state=open&per_page=100'):
        mark = re.search(r'<!-- foodidu-watch (\w+) (.*?) -->', issue['body'] or '')
        if mark and issue['user']['login'] == BOT:
            found.setdefault(mark[1], {**issue, 'about': mark[2]})
    return found


def tell(kind, about, title, text):
    issue = github('POST', '/issues', {'title': title, 'assignees': [OWNER], 'body': f'@{OWNER}\n\n{text}\n\n<!-- foodidu-watch {kind} {about} -->'})
    print(f'told the owner: {issue["html_url"]}')


def close(issue, title):
    github('PATCH', f'/issues/{issue["number"]}', {'title': title, 'state': 'closed', 'state_reason': 'completed'})
    print(f'closed: {issue["html_url"]}')


def since(stamp):
    return time.time() - datetime.datetime.fromisoformat(stamp.replace('Z', '+00:00')).timestamp()


def long(seconds):
    hours, minutes = divmod(max(1, round(seconds / 60)), 60)
    return ' و'.join(x for x in (f'{hours} ساعة' if hours else '', f'{minutes} دقيقة' if minutes else '') if x)


def in_words(wrong):
    return '\n'.join(dict.fromkeys(f'- **{place}**: {text}' for (place, _), text in wrong))


def main():
    test = os.environ.get('TEST_ALARM') == 'true'
    clock = datetime.datetime.now(datetime.timezone.utc)
    try:
        from zoneinfo import ZoneInfo
        clock = clock.astimezone(ZoneInfo('Africa/Cairo'))
    except Exception:
        pass
    now = clock.strftime('%H:%M')

    down = look(DOWN)
    for pause in PAUSES:
        if not down:
            break
        print(f'not right, looking again in {pause} seconds: ' + '; '.join(f'{place} {check.__name__}' for (place, check), _ in down))
        time.sleep(pause)
        down = look([check for check, _ in down])
    if down and not online():
        print('This machine reaches nobody else either: nothing is said about our server.')
        return
    soon = [] if down else look(SOON, errors=False)
    print(f'{now} in Cairo: ' + ('everything answers' if not down and not soon else ''))
    if down or soon:
        print(in_words(down + soon))
    if not TOKEN:
        return

    is_open = alarms()
    alarm, about = is_open.get('down'), ','.join(sorted({place for (place, _), _ in down}))
    if alarm and not down:
        close(alarm, f'رجع شغال بعد {long(since(alarm["created_at"]))}: {alarm["about"].replace(",", " و ")}')
    elif alarm and alarm['about'] != about:
        close(alarm, 'الوضع اتغير، شوف الإنذار الجديد')
        alarm = None
    if down and not alarm:
        tell('down', about, f'إنذار: {about.replace(",", " و ")} مش شغال', f'الساعة {now} بتوقيت القاهرة، بعد {len(PAUSES) + 1} محاولات ورا بعض:\n\n{in_words(down)}\n\nالفحص بيتكرر كل ربع ساعة، والإنذار ده بيتقفل لوحده أول ما كل حاجة ترجع.')
    elif down and since(alarm['updated_at']) > AGAIN:
        github('POST', f'/issues/{alarm["number"]}/comments', {'body': f'@{OWNER} لسه مش شغال، بقاله {long(since(alarm["created_at"]))}:\n\n{in_words(down)}'})

    warning, about = is_open.get('soon'), ','.join(sorted({f'{place}:{getattr(check, "__name__", "certificate")}' for (place, check), _ in soon}))
    if warning and not down and warning['about'] != about:
        close(warning, 'اتحلّت: ' + warning['title'].removeprefix('تنبيه: '))
        warning = None
    if soon and not warning:
        tell('soon', about, 'تنبيه: حاجة في الموقع محتاجة تتظبط قبل ما تقف', f'الموقع شغال، بس:\n\n{in_words(soon)}')

    if test:
        tell('test', 'only', 'تجربة: إنذار الموقع شغال', 'دي تجربة بس، ومفيش حاجة واقعة. لو وصلتك كإيميل يبقى الإنذار الحقيقي هيوصلك بنفس الطريقة.\n\nهتتقفل لوحدها في الفحص اللي بعده، بعد ربع ساعة تقريبًا.')
    elif 'test' in is_open:
        close(is_open['test'], 'تجربة: كده بيوصلك خبر إن الموقع رجع شغال')


if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8')
    main()
