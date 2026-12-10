"""Test web server for curl: static files with Range, /redir/NAME, and an echo of any other request."""
import http.server, os
class H(http.server.BaseHTTPRequestHandler):
    def reply(self, code, body, **headers):
        self.send_response(code)
        for k, v in headers.items(): self.send_header(k.replace("_", "-"), v)
        self.send_header("Content-Length", str(len(body))); self.end_headers()
        if self.command != "HEAD": self.wfile.write(body)
    def do_GET(self):
        name = self.path.lstrip("/")
        if name.startswith("redir/"): return self.reply(302, b"", Location="/" + name[6:])
        if not os.path.isfile(name): return self.echo(b"")
        data, rng = open(name, "rb").read(), self.headers.get("Range")
        if not rng: return self.reply(200, data)
        start = int(rng[6:].rstrip("-"))
        self.reply(206, data[start:], Content_Range=f"bytes {start}-{len(data)-1}/{len(data)}")
    do_HEAD = do_GET
    def do_POST(self): self.echo(self.rfile.read(int(self.headers["Content-Length"])))
    def echo(self, body): self.reply(200, f"{self.command}\n{self.headers}".encode() + body)
http.server.ThreadingHTTPServer(("127.0.0.1", 8123), H).serve_forever()
