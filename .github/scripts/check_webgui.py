"""Wait for an OPNsense WebGUI and check that root can log in.

Usage: python3 check_webgui.py <password> <url> [<url> ...]

The VM reboots into OPNsense about a minute after the deployment finishes, and the
WebGUI can answer briefly before that reboot. So each URL must accept the login
twice, STABLE_WAIT seconds apart, within TIMEOUT seconds. Exit 0 when every URL
passes, 1 otherwise. Never prints the password.
"""
import http.cookiejar
import re
import ssl
import sys
import time
import urllib.parse
import urllib.request

TIMEOUT = 20 * 60
STABLE_WAIT = 120
RETRY_WAIT = 30


def login(url, password):
    """Return 'ok', 'rejected' or 'unreachable: <reason>'."""
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    opener = urllib.request.build_opener(urllib.request.HTTPSHandler(context=ctx),
                                         urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))
    try:
        page = opener.open(url, timeout=20).read().decode('utf-8', 'replace')
        data = {'usernamefld': 'root', 'passwordfld': password, 'login': '1'}
        token = re.search(r'<input type="hidden" name="([^"]+)" value="([^"]+)"', page)
        if token:  # CSRF token
            data[token.group(1)] = token.group(2)
        body = opener.open(url, urllib.parse.urlencode(data).encode(), timeout=20).read().decode('utf-8', 'replace')
    except Exception as e:  # connection refused, timeouts, TLS errors while rebooting
        return f'unreachable: {type(e).__name__}: {e}'
    return 'rejected' if 'usernamefld' in body else 'ok'


def check(url, password):
    deadline = time.time() + TIMEOUT
    successes = 0
    while time.time() < deadline:
        result = login(url, password)
        print(f'{time.strftime("%H:%M:%S")} {url}: {result}', flush=True)
        if result == 'ok':
            successes += 1
            if successes == 2:
                return True
            time.sleep(STABLE_WAIT)
        else:
            successes = 0
            time.sleep(RETRY_WAIT)
    return False


def main():
    password, urls = sys.argv[1], [u.rstrip('/') + '/' for u in sys.argv[2:]]
    failed = [u for u in urls if not check(u, password)]
    for u in urls:
        if u in failed:
            print(f'::error::{u}: no stable root login within {TIMEOUT // 60} minutes')
        else:
            print(f'OK {u}: root login works')
    sys.exit(1 if failed else 0)


if __name__ == '__main__':
    main()
