"""Check an OPNsense WebGUI login without printing the password.

Usage: python opnlogin.py <url> <password-file> [password-override] [api-path]
  password-override  use this password instead of the file ("" = use the file);
                     pass "opnsense" to check that the default is rejected
  api-path           after login, print the first 600 chars of this API path,
                     e.g. /api/diagnostics/system/system_information

Prints REACHABLE then LOGIN_OK or LOGIN_FAILED.
Exit codes: 0 login OK, 1 login rejected, 2 unreachable.
On Git Bash set MSYS_NO_PATHCONV=1 when passing an api-path, or it is
rewritten to a Windows path.
"""
import http.cookiejar
import re
import ssl
import sys
import urllib.parse
import urllib.request

url = sys.argv[1].rstrip('/') + '/'
pw = sys.argv[3] if len(sys.argv) > 3 and sys.argv[3] else open(sys.argv[2]).read().strip()
ctx = ssl.create_default_context()
ctx.check_hostname = False
ctx.verify_mode = ssl.CERT_NONE
op = urllib.request.build_opener(urllib.request.HTTPSHandler(context=ctx),
                                 urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))
try:
    page = op.open(url, timeout=20).read().decode('utf-8', 'replace')
except Exception as e:
    print('UNREACHABLE', type(e).__name__, e)
    sys.exit(2)
print('REACHABLE')
data = {'usernamefld': 'root', 'passwordfld': pw, 'login': '1'}
m = re.search(r'<input type="hidden" name="([^"]+)" value="([^"]+)"', page)
if m:  # CSRF token
    data[m.group(1)] = m.group(2)
try:
    body = op.open(url, urllib.parse.urlencode(data).encode(), timeout=20).read().decode('utf-8', 'replace')
except Exception as e:
    print('UNREACHABLE', type(e).__name__, e)
    sys.exit(2)
if 'usernamefld' in body:
    print('LOGIN_FAILED')
    sys.exit(1)
print('LOGIN_OK')
if len(sys.argv) > 4:
    print(op.open(url.rstrip('/') + sys.argv[4], timeout=30).read().decode('utf-8', 'replace')[:600])
