"""Wait for an OPNsense WebGUI and check that root can log in.

Usage: python3 check_webgui.py [--reject-default] [--no-legacy-rules] <password> <url> [<url> ...]

The VM reboots into OPNsense about a minute after the deployment finishes, and the
WebGUI can answer briefly before that reboot. So each URL must accept the login
twice, STABLE_WAIT seconds apart, within TIMEOUT seconds. With --reject-default
(and a password other than 'opnsense'), each URL must then also reject the
default password 'opnsense'. With --no-legacy-rules, each firewall must have no
legacy (pre-26.1) filter or outbound NAT rules left (Firewall > Rules > Migration
counts 0): the templates ship rules in the MVC model only. Exit 0 when every URL passes, 1 otherwise. Never
prints the password.
"""
import http.cookiejar
import json
import re
import ssl
import sys
import time
import urllib.parse
import urllib.request

TIMEOUT = 20 * 60
STABLE_WAIT = 120
RETRY_WAIT = 30


def login(url, password, session=None):
    """Return 'ok', 'rejected' or 'unreachable: <reason>'. With session (a dict), store
    the signed-in opener and CSRF token in it for api()."""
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
    if 'usernamefld' in body:
        return 'rejected'
    if session is not None:
        tok = re.search(r'X-CSRFToken["\']\s*,\s*["\']([^"\']+)', body)
        session.update(opener=opener, token=tok.group(1) if tok else '')
    return 'ok'


def legacy_rule_counts(url, password):
    """Return {'filter': n, 'outbound': n} from the migration API, or raise."""
    session = {}
    if login(url, password, session) != 'ok':
        raise RuntimeError('login failed')
    counts = {}
    for kind, path in [('filter', 'api/firewall/migration/count_rules'),
                       ('outbound', 'api/firewall/migration/count_outbound')]:
        req = urllib.request.Request(url + path, headers={'X-CSRFToken': session['token']})
        counts[kind] = json.loads(session['opener'].open(req, timeout=30).read())['count']
    return counts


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
    args = sys.argv[1:]
    reject_default = '--reject-default' in args
    no_legacy = '--no-legacy-rules' in args
    args = [a for a in args if a not in ('--reject-default', '--no-legacy-rules')]
    password, urls = args[0], [u.rstrip('/') + '/' for u in args[1:]]
    rc = 0
    for u in urls:
        if not check(u, password):
            print(f'::error::{u}: no stable root login within {TIMEOUT // 60} minutes')
            rc = 1
            continue
        print(f'OK {u}: root login works')
        if no_legacy:
            try:
                counts = legacy_rule_counts(u, password)
            except Exception as e:
                print(f'::error::{u}: could not read the legacy rule counts: {type(e).__name__}: {e}')
                rc = 1
            else:
                if any(counts.values()):
                    print(f'::error::{u}: legacy rules left (Firewall > Rules > Migration): {counts}')
                    rc = 1
                else:
                    print(f'OK {u}: no legacy rules')
        if reject_default and password != 'opnsense':
            if login(u, 'opnsense') == 'rejected':
                print(f'OK {u}: default password rejected')
            else:
                print(f"::error::{u}: the default password 'opnsense' is not rejected")
                rc = 1
    sys.exit(rc)


if __name__ == '__main__':
    main()
