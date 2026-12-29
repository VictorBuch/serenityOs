"""Plays the browser in a NetBird device login: browser.py URL EMAIL PASSWORD"""

import html
import http.cookiejar
import re
import sys
import urllib.parse
import urllib.request

url, email, password = sys.argv[1:]


class Show404(urllib.request.HTTPDefaultErrorHandler):
    """The dashboard has no page for where a login ends: its 404 page finishes it."""

    def http_error_404(self, req, fp, code, msg, headers):
        return fp


opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()), Show404)
page = opener.open(url, timeout=20)
for _ in range(6):
    text, here = page.read().decode(), page.geturl()
    print(here.partition("?")[0], re.sub(r"\s+", " ", re.sub(r"(?s)<(style|script).*?</\1>|<[^>]+>", " ", text))[:200])
    form = re.search(r"(?s)<form(.*?)>(.*?)</form>", text)
    if not form:
        # With Pocket-ID attached, the login starts with a choice.
        local = re.search(r'href="([^"]*/auth/local[^"]*)"', text)
        if not local:
            break
        page = opener.open(urllib.parse.urljoin(here, html.unescape(local[1])), timeout=20)
        continue
    action = re.search(r'action="([^"]*)"', form[1])
    fields = {}
    for tag in re.findall(r"<input[^>]*>", form[2]):
        attrs = dict(re.findall(r'([\w-]+)="([^"]*)"', tag))
        if "name" in attrs:
            fields[attrs["name"]] = html.unescape(attrs.get("value", ""))
    if "password" in fields:
        fields |= {"login": email, "password": password}
    target = urllib.parse.urljoin(here, html.unescape(action[1])) if action and action[1] else here
    page = opener.open(target, urllib.parse.urlencode(fields).encode(), timeout=20)
print("ended at", page.geturl())
