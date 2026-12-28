#!/usr/bin/env python3
"""Starts the nightly build of foodidu.com soon after midnight in Cairo, when no build has run yet that day.

Codes and offers change with the date when the site is built. GitHub brings the schedule of deploy.yml 5 hours late on
average and once 23 hours (60 nights to 27 December 2026). .github/workflows/watch.yml comes by every 15 minutes, on time,
and asks here. The schedule in deploy.yml stays as the second way.
"""
import datetime
import json
import os
import sys
import time
import urllib.error
import urllib.request
from zoneinfo import ZoneInfo

API = os.environ.get('GITHUB_API_URL', 'https://api.github.com')
REPO = os.environ.get('GITHUB_REPOSITORY', '')
TOKEN = os.environ.get('GITHUB_TOKEN', '')
BRANCH = os.environ.get('GITHUB_REF_NAME', 'main')
BOT = 'github-actions[bot]'
TRIES = 3  # a day; a build that the SEO audit stops would stop every time
CAIRO = ZoneInfo('Africa/Cairo')


def github(method, path, body=None):
    request = urllib.request.Request(f'{API}/repos/{REPO}{path}', method=method, data=json.dumps(body).encode() if body else None, headers={
        'Authorization': f'Bearer {TOKEN}', 'Accept': 'application/vnd.github+json', 'Content-Type': 'application/json', 'User-Agent': 'foodidu-nightly'})
    for wait in (5, 20, 0):
        try:
            with urllib.request.urlopen(request, timeout=20) as answer:
                return json.loads(answer.read() or b'null')
        except (urllib.error.URLError, TimeoutError, ConnectionError):
            if not wait:
                raise
            time.sleep(wait if API.startswith('https:') else 0)


def day(stamp):
    return datetime.datetime.fromisoformat(stamp.replace('Z', '+00:00')).astimezone(CAIRO).date()


def main():
    now = os.environ.get('NIGHTLY_NOW') or datetime.datetime.now(datetime.timezone.utc).isoformat()  # another time: only for tests
    builds = [run for run in github('GET', f'/actions/workflows/deploy.yml/runs?branch={BRANCH}&per_page=30')['workflow_runs'] if day(run['run_started_at']) == day(now)]
    if any(run['status'] != 'completed' or run['conclusion'] == 'success' for run in builds):
        print(f'{day(now)}: built today already.')
    elif sum(run['actor']['login'] == BOT for run in builds) >= TRIES:
        print(f'{day(now)}: {TRIES} builds failed today, no further try before tomorrow.')
    else:
        github('POST', '/actions/workflows/deploy.yml/dispatches', {'ref': BRANCH})
        print(f'{day(now)}: no build yet today, started one.')


if __name__ == '__main__':
    if not TOKEN:
        sys.exit('Runs in GitHub Actions (needs GITHUB_TOKEN).')
    main()
