#!/usr/bin/env python3
"""Tiny local server for the web-form scenario: serves form.html and records the POST body as JSON."""
import http.server, json, sys, urllib.parse
from pathlib import Path
HERE = Path(__file__).parent
OUT = Path(sys.argv[2])
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        body = (HERE / "form.html").read_bytes()
        self.send_response(200); self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def do_POST(self):
        data = self.rfile.read(int(self.headers.get("Content-Length", 0))).decode()
        OUT.write_text(json.dumps({k: v[0] for k, v in urllib.parse.parse_qs(data).items()}))
        body = b"<h1>Thank you, registration received.</h1>"
        self.send_response(200); self.send_header("Content-Type", "text/html"); self.send_header("Content-Length", str(len(body)))
        self.end_headers(); self.wfile.write(body)
http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
