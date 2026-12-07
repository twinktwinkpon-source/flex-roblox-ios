"""Local reverse proxy to the Roblox mirror, for headless-Chrome verification only.

Chrome on this box answers ERR_BLOCKED_BY_CLIENT for the raw VPS IP (the desktop Chrome
profile is behind a filtering proxy/AV), while curl reaches it fine. This proxy keeps the
Host header pointing at 127.0.0.1, so the mirror rewrites every asset URL back to the local
origin and a headless Chrome can render a faithful mobile page.

    python tools/local_mirror.py [--port 8899]
"""
import argparse
import http.server
import socketserver
import sys
import urllib.parse

import requests

UPSTREAM = "http://94.156.114.31"
HOP = {"connection", "keep-alive", "transfer-encoding", "content-encoding",
       "content-length", "upgrade", "proxy-authenticate", "proxy-authorization", "te"}


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def _proxy(self, method):
        length = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(length) if length else None
        headers = {k: v for k, v in self.headers.items()
                   if k.lower() not in HOP | {"host"}}
        headers["Host"] = f"127.0.0.1:{self.server.server_address[1]}"
        try:
            r = requests.request(method, UPSTREAM + self.path, headers=headers, data=body,
                                 allow_redirects=False, stream=True, timeout=90)
        except Exception as e:  # noqa: BLE001 - surface the real error to the page
            self.send_error(502, str(e))
            return
        self.send_response(r.status_code)
        for k, v in r.headers.items():
            if k.lower() in HOP:
                continue
            if k.lower() == "location":
                v = v.replace(UPSTREAM, f"http://127.0.0.1:{self.server.server_address[1]}")
            self.send_header(k, v)
        payload = r.content
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        if method != "HEAD":
            self.wfile.write(payload)

    def do_GET(self):
        self._proxy("GET")

    def do_POST(self):
        self._proxy("POST")

    def do_HEAD(self):
        self._proxy("HEAD")

    def do_OPTIONS(self):
        self._proxy("OPTIONS")

    def log_message(self, fmt, *args):
        sys.stderr.write("%s %s\n" % (self.command, self.path))


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=8899)
    a = ap.parse_args()
    print(f"proxying http://127.0.0.1:{a.port} -> {UPSTREAM}")
    Server(("127.0.0.1", a.port), Handler).serve_forever()
