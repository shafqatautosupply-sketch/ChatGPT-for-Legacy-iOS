# Local server for NetworkToolsTests: downloads, redirects, size limit, errors.
import http.server, sys
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def send(self, code, body=b'', ctype='application/octet-stream', extra=None):
        self.send_response(code)
        self.send_header('Content-Type', ctype); self.send_header('Content-Length', str(len(body)))
        for k, v in (extra or {}).items(): self.send_header(k, v)
        self.end_headers(); self.wfile.write(body)
    def do_GET(self):
        p = self.path
        if p == '/file.bin': self.send(200, b'hello download')
        elif p == '/redir': self.send(302, extra={'Location': '/file.bin'})
        elif p == '/loop': self.send(302, extra={'Location': '/loop'})
        elif p == '/big': self.send(200, b'\0' * (3 * 1024 * 1024))
        elif p == '/nf': self.send(404, b'nope')
        elif p == '/page': self.send(200, b'<!DOCTYPE html><html><body>sign in</body></html>', 'text/html')
        elif p.startswith('/dl/'): self.send(200, b'named')
        elif p == '/repo.tar.gz': self.send(200, open('/tmp/agnet/repo.tar.gz', 'rb').read())
        else: self.send(404, b'?')
http.server.ThreadingHTTPServer(('127.0.0.1', int(sys.argv[1]) if len(sys.argv) > 1 else 18765), H).serve_forever()
