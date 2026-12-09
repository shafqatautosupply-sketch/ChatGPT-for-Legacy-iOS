#!/usr/bin/env python3
"""ddg_search.py - fetch ONE DuckDuckGo no-JavaScript search page for the Agentic app.

  python3 ddg_search.py <html|lite> "<query>" <cookie-file>

Prints "STATUS <http code>" on the first line and the raw page after it (the app parses it).
On a network problem it prints "ERROR <text>" and exits 2. Same request pattern as ddg_probe.py:
browser-like headers, search form opened first, cookies kept in <cookie-file> between runs.
Standard library only. No retries, no tricks: the app decides what to do about a block.
"""
import gzip
import http.cookiejar
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:128.0) Gecko/20100101 Firefox/128.0"
URLS = {"html": "https://html.duckduckgo.com/html/", "lite": "https://lite.duckduckgo.com/lite/"}
WARM_SECONDS = 1800


def fetch(opener, url, form=None, referer=None):
    headers = {
        "User-Agent": UA,
        "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
        "Accept-Language": "en-US,en;q=0.5",
        "Accept-Encoding": "gzip",
        "Upgrade-Insecure-Requests": "1",
    }
    data = None
    if form is not None:
        data = urllib.parse.urlencode(form).encode()
        headers["Content-Type"] = "application/x-www-form-urlencoded"
        parts = urllib.parse.urlsplit(url)
        headers["Origin"] = "%s://%s" % (parts.scheme, parts.netloc)
    if referer:
        headers["Referer"] = referer
    request = urllib.request.Request(url, data=data, headers=headers)
    try:
        response = opener.open(request, timeout=25)
        status, raw = response.getcode(), response.read()
    except urllib.error.HTTPError as err:
        status, raw = err.code, err.read()
    if raw[:2] == b"\x1f\x8b":
        try:
            raw = gzip.decompress(raw)
        except OSError:
            pass
    return status, raw


def main():
    if len(sys.argv) != 4 or sys.argv[1] not in URLS:
        print("ERROR usage: ddg_search.py <html|lite> <query> <cookie-file>")
        return 2
    page, query, cookie_file = sys.argv[1:4]
    url = URLS[page]
    jar = http.cookiejar.LWPCookieJar(cookie_file)
    try:
        jar.load(ignore_discard=True)
    except (OSError, http.cookiejar.LoadError):
        pass
    opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar))
    try:
        fresh = (len(jar) > 0 and os.path.exists(cookie_file)
                 and time.time() - os.path.getmtime(cookie_file) < WARM_SECONDS)
        if not fresh:   # open the form first, like a browser tab
            fetch(opener, url)
            time.sleep(1.0)
        status, raw = fetch(opener, url, form={"q": query}, referer=url)
    except (urllib.error.URLError, OSError) as err:
        print("ERROR %s" % err)
        return 2
    try:
        jar.save(ignore_discard=True)
    except OSError:
        pass
    sys.stdout.buffer.write(("STATUS %d\n" % status).encode() + raw)
    sys.stdout.buffer.flush()
    return 0


if __name__ == "__main__":
    sys.exit(main())
