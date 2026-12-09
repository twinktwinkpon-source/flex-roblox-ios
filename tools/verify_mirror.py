#!/usr/bin/env python3
"""Render the mirror the way the iPhone shell does, and prove the app script bites.

`MirrorWebView` asks the mirror for the mobile page (iPhone Safari UA) and injects
`MirrorWebView.appShellScript` at document end to hide the cookie sheet, the footer,
the app upsell and the site's own nav row. Neither can be checked on this Windows
box by opening the URL in a browser:

  * the system proxy (127.0.0.1:10809) makes Chrome answer raw-IP navigations with
    net::ERR_BLOCKED_BY_CLIENT, and
  * the mirror's gateway only answers requests whose Host header is its own IP, so a
    fake hostname mapped by --host-resolver-rules gets an empty reply.

So this script runs a tiny reverse proxy on 127.0.0.1 that forwards to the mirror
with the right Host header (rewriting absolute mirror URLs in text bodies), drives a
headless Chrome over CDP at 390x844 with the iPhone UA, measures the DOM before and
after the app script, and writes before/after screenshots.

    python tools/verify_mirror.py                     # home + catalog
    python tools/verify_mirror.py --routes /home /catalog /users/profile

Exit status is non-zero when a banner the script is supposed to remove is still
visible afterwards, or the mobile viewport did not come out at 390 px.
"""

from __future__ import annotations

import argparse
import base64
import json
import os
import re
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request
from http.client import HTTPConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

try:
    import websocket
except ImportError:
    sys.exit("pip install websocket-client")

CHROME_CANDIDATES = [
    r"C:\Program Files\Google\Chrome\Application\chrome.exe",
    r"C:\Program Files (x86)\Google\Chrome\Application\chrome.exe",
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
    "google-chrome",
]

MOBILE_UA = ("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 "
             "(KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1")

MEASURE = r"""(() => {
  if (!document.body) return {blank: true, url: location.href};
  const vis = el => { const r = el.getBoundingClientRect(); const cs = getComputedStyle(el);
    return cs.display !== 'none' && cs.visibility !== 'hidden' && r.width > 1 && r.height > 1; };
  const txt = el => (el.textContent || '').trim().toLowerCase();
  const all = [...document.querySelectorAll('body *')];
  const out = {vw: innerWidth, vh: innerHeight, title: document.title, url: location.href};
  out.cookie = all.filter(el => vis(el) && txt(el).includes('we use cookies')
                              && el.children.length < 12).length;
  out.upsell = [...document.querySelectorAll('a,button')].filter(el => vis(el)
      && /open roblox app|get the app|download the app/.test(txt(el)) && txt(el).length < 40).length;
  out.footer = [...document.querySelectorAll('footer')].filter(vis).length;
  out.navRow = [...document.querySelectorAll(
      'ul.nav.rbx-navbar,[data-testid="navigation-container"] ul.nav')].filter(vis).length;
  out.menuBtn = [...document.querySelectorAll(
      'button.menu-button,.btn-navigation-nav-menu-md')].filter(vis).length;
  out.injected = document.querySelectorAll('style[data-flex-app-shell]').length;
  const hdr = document.querySelector('.navbar-fixed-top.rbx-header');
  if (hdr) out.hdrH = Math.round(hdr.getBoundingClientRect().height);
  out.text = (document.body.innerText || '').replace(/\s+/g, ' ').slice(0, 160);
  return out;
})()"""


def app_shell_script(repo: Path) -> str:
    src = (repo / "ios" / "Sources" / "MirrorWebView.swift").read_text(encoding="utf-8")
    m = re.search(r'appShellScript = """\n(.*?)\n    """', src, re.S)
    if not m:
        sys.exit("could not read appShellScript out of MirrorWebView.swift")
    return m.group(1)


class MirrorProxy(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    origin = "94.156.114.31"
    local = ""

    def log_message(self, *a):
        pass

    def _forward(self):
        length = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(length) if length else None
        headers = {k: v for k, v in self.headers.items()
                   if k.lower() not in ("host", "accept-encoding", "connection", "origin", "referer")}
        headers["Host"] = self.origin
        headers["Accept-Encoding"] = "identity"
        conn = HTTPConnection(self.origin, 80, timeout=90)
        try:
            conn.request(self.command, self.path, body=body, headers=headers)
            resp = conn.getresponse()
            data = resp.read()
            status, out_headers = resp.status, resp.getheaders()
            ctype = resp.getheader("Content-Type", "")
        except Exception:
            try:
                self.send_response(504)
                self.send_header("Content-Length", "0")
                self.end_headers()
            except Exception:
                pass
            conn.close()
            return

        if any(t in ctype for t in ("text", "javascript", "json", "css")):
            text = data.decode("utf-8", "ignore")
            text = text.replace(f"http://{self.origin}", self.local)
            data = text.encode("utf-8")

        self.send_response(status)
        for k, v in out_headers:
            lk = k.lower()
            if lk in ("content-length", "transfer-encoding", "connection", "content-encoding",
                      "strict-transport-security"):
                continue
            if lk == "set-cookie":
                v = re.sub(r";\s*domain=[^;]*", "", v, flags=re.I)
                v = re.sub(r";\s*secure", "", v, flags=re.I)
            if lk == "location":
                v = v.replace(f"http://{self.origin}", self.local)
            self.send_header(k, v)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        if self.command != "HEAD":
            try:
                self.wfile.write(data)
            except Exception:
                pass
        conn.close()

    do_GET = do_POST = do_HEAD = do_PUT = do_DELETE = do_OPTIONS = _forward


def chrome_path() -> str:
    for c in CHROME_CANDIDATES:
        if os.path.exists(c) or c == "google-chrome":
            return c
    sys.exit("Chrome not found")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--routes", nargs="+", default=["/home", "/catalog"])
    ap.add_argument("--origin", default="94.156.114.31")
    ap.add_argument("--port", type=int, default=8125)
    ap.add_argument("--out", default=tempfile.gettempdir())
    ap.add_argument("--settle", type=float, default=16.0, help="seconds to let the SPA hydrate")
    args = ap.parse_args()

    repo = Path(__file__).resolve().parent.parent
    script = app_shell_script(repo)
    local = f"http://127.0.0.1:{args.port}"
    MirrorProxy.origin, MirrorProxy.local = args.origin, local

    srv = ThreadingHTTPServer(("127.0.0.1", args.port), MirrorProxy)
    threading.Thread(target=srv.serve_forever, daemon=True).start()

    debug_port = args.port + 200
    profile = os.path.join(args.out, f"flex-verify-prof-{args.port}")
    chrome = subprocess.Popen(
        [chrome_path(), "--headless=new", f"--remote-debugging-port={debug_port}",
         f"--user-data-dir={profile}", "--no-first-run", "--no-default-browser-check",
         "--disable-gpu", "--hide-scrollbars", "--no-proxy-server", "about:blank"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    for _ in range(80):
        try:
            urllib.request.urlopen(f"http://127.0.0.1:{debug_port}/json/version", timeout=2)
            break
        except Exception:
            time.sleep(0.5)
    else:
        chrome.terminate()
        sys.exit("Chrome did not start")

    tab = json.load(urllib.request.urlopen(urllib.request.Request(
        f"http://127.0.0.1:{debug_port}/json/new?about:blank", method="PUT"), timeout=5))
    ws = websocket.create_connection(tab["webSocketDebuggerUrl"], timeout=180)
    seq = [0]

    def send(method, **params):
        seq[0] += 1
        ws.send(json.dumps({"id": seq[0], "method": method, "params": params}))
        while True:
            msg = json.loads(ws.recv())
            if msg.get("id") == seq[0]:
                return msg.get("result", {})

    def ev(expr):
        r = send("Runtime.evaluate", expression=expr, returnByValue=True, awaitPromise=True)
        if "exceptionDetails" in r:
            return {"error": (r["exceptionDetails"].get("exception") or {}).get("description", "")[:160]}
        return r.get("result", {}).get("value")

    def shot(name):
        data = send("Page.captureScreenshot", format="png")["data"]
        path = os.path.join(args.out, f"{name}.png")
        Path(path).write_bytes(base64.b64decode(data))
        return path

    send("Page.enable")
    send("Runtime.enable")
    send("Emulation.setDeviceMetricsOverride", width=390, height=844, deviceScaleFactor=2, mobile=True)
    send("Emulation.setTouchEmulationEnabled", enabled=True, maxTouchPoints=5)
    send("Network.setUserAgentOverride", userAgent=MOBILE_UA, platform="iPhone",
         acceptLanguage="en-US,en")

    failures, report = [], {}
    for route in args.routes:
        # A route can carry a query (`/catalog?Category=1`); '?' and '&' are not legal in a Windows
        # file name, and the tag lands in the PNG name — sanitise it or the before shot dies with
        # OSError 22 before the page is even measured.
        tag = re.sub(r"[^A-Za-z0-9_.-]+", "_", route.strip("/")) or "root"
        send("Page.navigate", url=local + route)
        time.sleep(args.settle)
        before = ev(MEASURE)
        before_png = shot(f"flex_{tag}_before")
        ev(script + "\n;'ok'")
        time.sleep(2)
        after = ev(MEASURE)
        after_png = shot(f"flex_{tag}_after")
        report[route] = {"before": before, "after": after,
                         "before_png": before_png, "after_png": after_png}
        if isinstance(after, dict) and not after.get("blank"):
            if after.get("vw") != 390:
                failures.append(f"{route}: viewport {after.get('vw')}px, expected 390")
            for key in ("cookie", "footer", "navRow", "menuBtn"):
                if after.get(key):
                    failures.append(f"{route}: {key} still visible after the app script")
        else:
            failures.append(f"{route}: page did not render")

    print(json.dumps(report, ensure_ascii=False, indent=1))
    chrome.terminate()
    srv.shutdown()
    if failures:
        print("\nFAILED: " + "; ".join(failures), file=sys.stderr)
        return 1
    print("\nOK: mobile viewport 390x844, no cookie sheet / footer / nav row / menu button left")
    return 0


if __name__ == "__main__":
    sys.exit(main())
