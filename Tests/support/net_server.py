# Local server for NetworkToolsTests: downloads, redirects, size limit, errors.
import http.server, sys, urllib.parse
DOC = b"""<!DOCTYPE html><html><head><title>Sample &amp;  Docs</title><style>body{color:red}</style>
<script>var x = "<p>script text</p>";</script></head><body><nav><a href="/home">Home</a></nav><h1>Main   Title</h1>
<p>First paragraph with <b>bold</b> and a <a href="/dl/pkg-1.0.tar.gz">download link</a>.<br>Second line &lt;ok&gt; &amp; fine.</p>
<ul><li>one</li><li>two <a href='https://example.com/x#frag'>ext</a></li></ul>
<pre>def f():
    return 1</pre>
<table><tr><td>a</td><td>b</td></tr></table>
<a href="javascript:void(0)">js</a><a href="#top">top</a><a href="mailto:a@b.c">mail</a><a href="/home">Home again</a>
<!-- hidden comment --><noscript>enable js</noscript><h2>Sub</h2><p>End.</p></body></html>"""
DDG = {"html": 0, "lite": 0, "warm_html": 0, "warm_lite": 0}
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def send(self, code, body=b'', ctype='application/octet-stream', extra=None):
        self.send_response(code)
        self.send_header('Content-Type', ctype); self.send_header('Content-Length', str(len(body)))
        for k, v in (extra or {}).items(): self.send_header(k, v)
        self.end_headers(); self.wfile.write(body)
    def do_GET(self):
        p = self.path.split('?')[0]
        if p == '/file.bin': self.send(200, b'hello download')
        elif p == '/redir': self.send(302, extra={'Location': '/file.bin'})
        elif p == '/loop': self.send(302, extra={'Location': '/loop'})
        elif p == '/big': self.send(200, b'\0' * (3 * 1024 * 1024))
        elif p == '/nf': self.send(404, b'nope')
        elif p == '/page': self.send(200, b'<!DOCTYPE html><html><body>sign in</body></html>', 'text/html')
        elif p.startswith('/dl/'): self.send(200, b'named')
        elif p == '/doc': self.send(200, DOC, 'text/html; charset=utf-8')
        elif p == '/doc-redir': self.send(302, extra={'Location': '/doc'})
        elif p == '/text': self.send(200, b'just text\nline two', 'text/plain')
        elif p == '/json': self.send(200, b'{"name": "pkg", "version": "1.0"}', 'application/json')
        elif p == '/long': self.send(200, ('<html><body>' + ''.join('<p>Paragraph %d %s</p>' % (i, 'word ' * 60) for i in range(60)) + '</body></html>').encode(), 'text/html')
        elif p == '/js-only': self.send(200, b'<html><head><title>App</title></head><body><div id=root></div><script>render()</script></body></html>', 'text/html')
        elif p == '/bin2': self.send(200, b'PK\x03\x04\x00\x00binary', 'application/zip')
        elif p == '/latin1': self.send(200, b'<html><body><p>caf\xe9 cr\xe8me</p></body></html>', 'text/html; charset=iso-8859-1')
        elif p in ('/ddg/html/', '/ddg/lite/'):
            DDG['warm_' + p.split('/')[2]] += 1
            self.send(200, b'<html><form>search</form></html>', 'text/html', {'Set-Cookie': 'sid=abc; Path=/'})
        elif p == '/ddg/count':
            self.send(200, ('html=%d lite=%d warm_html=%d warm_lite=%d' % (DDG['html'], DDG['lite'], DDG['warm_html'], DDG['warm_lite'])).encode(), 'text/plain')
        elif p == '/repo.tar.gz': self.send(200, open('/tmp/agnet/repo.tar.gz', 'rb').read())
        else: self.send(404, b'?')
def do_POST(self):
    raw = self.rfile.read(int(self.headers.get('Content-Length', 0)))
    p = self.path
    if p not in ('/ddg/html/', '/ddg/lite/'): return self.send(404, b'?')
    kind = p.split('/')[2]
    q = urllib.parse.parse_qs(raw.decode()).get('q', [''])[0]
    DDG[kind] += 1
    h = self.headers
    bad = []
    if 'Firefox' not in h.get('User-Agent', ''): bad.append('user-agent')
    if not h.get('Referer', '').endswith(p): bad.append('referer')
    if not h.get('Origin', '').startswith('http://127.0.0.1'): bad.append('origin')
    if 'sid=abc' not in h.get('Cookie', ''): bad.append('cookie')
    if bad: return self.send(418, ('not a browser-like request: ' + ','.join(bad)).encode(), 'text/plain')
    if 'blockall' in q or ('blockhtml' in q and kind == 'html'): return self.send(202, b'<html>home</html>', 'text/html')
    if 'empty' in q: return self.send(200, b'<html>No results.</html>', 'text/html')
    if kind == 'html':
        body = ''.join('<div class="result"><a rel="nofollow" class="result__a" href="//duckduckgo.com/l/?uddg=https%%3A%%2F%%2Fexample.com%%2Fhtml%d&amp;rut=x">Result html %d</a><a class="result__snippet" href="#">Snippet html %d</a></div>' % (n, n, n) for n in (1, 2))
    else:
        body = ''.join('<tr><td><a rel="nofollow" href="//duckduckgo.com/l/?uddg=https%%3A%%2F%%2Fexample.com%%2Flite%d&amp;rut=y" class=\'result-link\'>Result lite %d</a></td></tr><tr><td class=\'result-snippet\'>Snippet lite %d</td></tr>' % (n, n, n) for n in (1, 2))
    self.send(200, ('<html>' + body + '</html>').encode(), 'text/html')
H.do_POST = do_POST
http.server.ThreadingHTTPServer(('127.0.0.1', int(sys.argv[1]) if len(sys.argv) > 1 else 18765), H).serve_forever()
