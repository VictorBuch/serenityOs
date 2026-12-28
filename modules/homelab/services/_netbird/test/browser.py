"""Plays the browser in a NetBird device login: browser.py URL EMAIL PASSWORD"""

import html
import http.cookiejar
import re
import sys
import urllib.parse
import urllib.request

url, email, password = sys.argv[1:]
opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))
page = opener.open(url, timeout=20)
for _ in range(6):
    text, here = page.read().decode(), page.geturl()
    print(here.partition("?")[0], re.sub(r"\s+", " ", re.sub(r"(?s)<(style|script).*?</\1>|<[^>]+>", " ", text))[:200])
    form = re.search(r"(?s)<form(.*?)>(.*?)</form>", text)
    if not form:
        break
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
