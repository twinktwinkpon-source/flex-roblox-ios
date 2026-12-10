"""Headless-Chrome iPhone viewport check for the mirror.

Launches a throwaway Chrome, emulates a 390x844 iPhone, loads a mirror route, optionally
injects the same CSS the app injects, and writes a screenshot + a small JSON report.

    python tools/mobile_shot.py home [--inject] [--out shot.png] [--wait 7]
"""
import argparse
import base64
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import urllib.request

import websocket

CHROME = r"C:\Program Files\Google\Chrome\Application\chrome.exe"
UA = ("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 "
      "(KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1")
# Chrome on this box cannot reach the VPS IP directly (that request dies as
# ERR_BLOCKED_BY_CLIENT), so the shots go through tools/local_mirror.py.
BASE = "http://127.0.0.1:8899"

SOURCE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..",
                      "ios", "Sources", "MirrorWebView.swift")


def app_script():
    """The exact script the app injects, lifted out of MirrorWebView.swift.

    Keeping a copy here would drift; the point of these shots is to see what the
    shipped build paints, so the source of truth is the Swift file itself.
    """
    try:
        src = open(SOURCE, encoding="utf-8").read()
    except OSError:
        return None
    start = src.index("static let appShellScript = \"\"\"")
    start = src.index("\"\"\"", start) + 3
    end = src.index('"""', start)
    return src[start:end]


INJECT = r"""
(function(){
  if (window.__flexAppShell) return 'already';
  window.__flexAppShell = true;
  var css = ''
    + '*{-webkit-user-select:none!important;-webkit-touch-callout:none!important;}'
    + 'input,textarea,select,[contenteditable="true"]{-webkit-user-select:text!important;-webkit-touch-callout:default!important;}'
    + '::-webkit-scrollbar{width:0!important;height:0!important;}'
    + 'a[href*="app"],a[href*="roblox.com/mobile"],a[href*="itunes.apple.com"],a[href*="play.google.com"],'
    + '[class*="app-upsell"],[class*="AppUpsell"],[class*="appBanner"],[class*="AppBanner"],'
    + '[data-testid*="upsell"],[data-testid*="Upsell"],[data-testid*="app"]{display:none!important;}'
    + 'footer,nav[aria-label="Footer"],[class*="footer"],[class*="Footer"]{display:none!important;}'
    + 'body>div[class*="cookie"],[class*="cookie"],[id*="cookie"]{display:none!important;}';
  var s = document.createElement('style');
  s.setAttribute('data-flex-app-shell','1');
  s.textContent = css;
  (document.head || document.documentElement).appendChild(s);
  document.addEventListener('contextmenu', function(e){e.preventDefault();}, true);
  document.addEventListener('dragstart', function(e){e.preventDefault();}, true);
  return 'injected';
})();
"""


def hide_upsell_js():
    """The banner sweep from the app script, callable on demand for the report."""
    return ("(function(){var n=document.querySelectorAll('a,button');"
            "var hit=0;for(var i=0;i<n.length;i++){var t=(n[i].innerText||'').trim().toLowerCase();"
            "if(['open roblox app','get the app','get roblox','open in app','download the app']"
            ".indexOf(t)<0){continue;}var b=n[i].closest('section');"
            "if(!b||(b.innerText||'').length>400){b=n[i];}"
            "b.style.setProperty('display','none','important');hit++;}return hit;})()")


# Every visible element whose text is one of the app-store prompts, plus cookie banners and
# the footer. Runs identically before and after the injection so the numbers are comparable.
# The `cookie` counter matches any element whose text carries the word, so a game called
# "My Cookie Factory" (a real tile in the home feed) counts as four or five hits — read the
# class names before calling a non-zero count a banner that leaked.
BANNER_PROBE = """
(function(){
  function visible(e){ return e.offsetParent !== null && e.getBoundingClientRect().height > 0; }
  var upsell = 0, cookie = 0, footer = 0;
  var n = document.querySelectorAll('a,button,div,span,section,p');
  for (var i = 0; i < n.length; i++) {
    var el = n[i];
    if (!visible(el)) { continue; }
    var t = (el.innerText || '').trim().toLowerCase();
    if (t.indexOf('open roblox app') === 0 || t.indexOf('get the app') === 0
        || t.indexOf('get roblox') === 0 || t.indexOf('open in app') === 0) { upsell++; }
    if (t.indexOf('cookie') >= 0 && t.length < 600) { cookie++; }
  }
  footer = document.querySelectorAll('footer').length;
  var visibleFooter = 0;
  var f = document.querySelectorAll('footer');
  for (var j = 0; j < f.length; j++) { if (visible(f[j])) { visibleFooter++; } }
  return {upsell: upsell, cookie: cookie, footers: footer, visibleFooters: visibleFooter};
})()
"""


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


class CDP:
    def __init__(self, port):
        for _ in range(120):
            try:
                data = json.load(urllib.request.urlopen(f"http://127.0.0.1:{port}/json/list"))
                pages = [t for t in data if t.get("type") == "page"]
                if pages:
                    self.ws = websocket.create_connection(pages[0]["webSocketDebuggerUrl"],
                                                          timeout=120, max_size=64 * 1024 * 1024)
                    self.n = 0
                    return
            except Exception:
                time.sleep(0.25)
        raise RuntimeError("chrome devtools did not come up")

    def send(self, method, **params):
        self.n += 1
        mid = self.n
        self.ws.send(json.dumps({"id": mid, "method": method, "params": params}))
        while True:
            msg = json.loads(self.ws.recv())
            if msg.get("id") == mid:
                if "error" in msg:
                    raise RuntimeError(f"{method}: {msg['error']}")
                return msg.get("result", {})

    def eval(self, expr):
        r = self.send("Runtime.evaluate", expression=expr, returnByValue=True,
                      awaitPromise=True, userGesture=True)
        return r.get("result", {}).get("value")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("route")
    ap.add_argument("--inject", action="store_true")
    ap.add_argument("--out", default=None)
    ap.add_argument("--wait", type=float, default=8,
                    help="seconds from navigation to measurement. Through this proxy the feed "
                         "needs 12-22 s (the page pulls ~250 resources); at the 8 s default an "
                         "unmounted shell reads as a 'blank page' that is not blank on a phone")
    ap.add_argument("--settle", type=float, default=2.2,
                    help="seconds to wait after the injection before measuring; raise it to "
                         "watch a delayed behaviour instead of the 2.2 s snapshot")
    ap.add_argument("--width", type=int, default=390)
    ap.add_argument("--height", type=int, default=844)
    ap.add_argument("--dark", action="store_true")
    ap.add_argument("--ua", choices=["mobile", "desktop"], default="mobile")
    ap.add_argument("--ua-string", default=None,
                    help="raw User-Agent header, overriding --ua; use it to test a UA the app "
                         "ships (e.g. the macOS Safari string the Avatar tab sends) without "
                         "editing the shell first")
    ap.add_argument("--warm", action="store_true",
                    help="navigate once before measuring: the first load in a cold profile "
                         "renders an empty shell through the local proxy (the connection is "
                         "dropped while the bundle set is fetched), which reads as a blank "
                         "mirror on every route. The second load is the honest picture.")
    ap.add_argument("--js", default=None, help="extra expression to evaluate and print")
    ap.add_argument("--css", default=None,
                    help="extra CSS applied after the app script (try a change before shipping it)")
    args = ap.parse_args()

    profile = tempfile.mkdtemp(prefix="flexshot-")
    port = free_port()
    proc = subprocess.Popen([
        CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars",
        # The box runs a system proxy on 127.0.0.1:10809 that cannot reach the VPS IP.
        "--no-proxy-server", "--disable-extensions",
        f"--user-data-dir={profile}", f"--remote-debugging-port={port}",
        "--no-first-run", "--no-default-browser-check", "--allow-insecure-localhost",
        "about:blank",
    ], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        c = CDP(port)
        c.send("Page.enable")
        c.send("Runtime.enable")
        # Network.enable is deliberately NOT called: switching the Network domain on turns the
        # renderer's cache off, so every one of Roblox's ~120 bundles is re-fetched through the
        # slow local proxy on each load and the page is still a white shell when the wait is
        # over. The resource report below reads performance entries, which need no domain.
        c.send("Emulation.setDeviceMetricsOverride", width=args.width, height=args.height,
               deviceScaleFactor=3, mobile=True, screenWidth=args.width, screenHeight=args.height)
        ua = args.ua_string or (UA if args.ua == "mobile" else (
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
            "(KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36"))
        c.send("Emulation.setUserAgentOverride",
               userAgent=ua,
               platform=("iPhone" if args.ua == "mobile" else "Win32") if not args.ua_string else "",
               acceptLanguage="en-US,en")
        if args.dark:
            c.send("Emulation.setEmulatedMedia",
                   features=[{"name": "prefers-color-scheme", "value": "dark"}])
        url = args.route if args.route.startswith("http") else BASE + "/" + args.route.lstrip("/")
        if args.warm:
            # One throwaway navigation: it pulls the bundle set into the profile's cache. The
            # measurement below is the second paint, which is what a phone that already has the
            # app open sees — and it stops a cold-start blank from being reported as a broken
            # mirror.
            c.send("Page.navigate", url=url)
            time.sleep(8)
        c.send("Page.navigate", url=url)
        time.sleep(args.wait)

        injected = None
        before = None
        if args.inject:
            # Count the things we mean to remove *before* touching the page, so the report
            # says what was actually there instead of assuming the banner exists.
            before = c.eval(BANNER_PROBE)
            # The shipped script is the source of truth, and it installs a `__flexAppShell`
            # guard on its first line. Run it BEFORE the fallback: the fallback sets the same
            # flag, and when it ran first the app script bailed out immediately, which made
            # every "cookie hidden" number in this report a lie (the panel was still on screen).
            script = app_script()
            if script:
                c.eval(script)
                injected = "app-shell"
            else:
                # Only the crude local fallback needs its own sweep: the shipped script runs
                # its own. Running both used to mask a script that missed a banner.
                injected = c.eval(INJECT)
                c.eval(hide_upsell_js())
            time.sleep(args.settle)

        if args.css:
            # Experiment hook: try a CSS change on the page before it goes into the app.
            c.eval("(function(css){var s=document.createElement('style');"
                   "s.setAttribute('data-flex-try','1');s.textContent=css;"
                   "document.documentElement.appendChild(s);})(%s)" % json.dumps(args.css))
            time.sleep(1.2)

        report = {
            "url": c.eval("location.href"),
            "title": c.eval("document.title"),
            "viewport": (c.eval("[innerWidth,innerHeight,devicePixelRatio]")),
            "docWidth": c.eval("document.documentElement.scrollWidth"),
            "bodyHeight": c.eval("document.documentElement.scrollHeight"),
            "text": (c.eval("document.body ? document.body.innerText.slice(0,500) : ''") or "")[:500],
            "injected": injected,
            "appScript": bool(app_script()),
            "before": before,
            "visibleBanner": c.eval(BANNER_PROBE),
            "footerVisible": c.eval("Array.from(document.querySelectorAll('footer')).filter(function(e){return e.offsetParent!==null}).length"),
            "viewportMeta": c.eval("(document.querySelector('meta[name=viewport]')||{}).content||null"),
            "css": c.eval("({sheets: document.styleSheets.length,"
                          " broken: Array.from(document.styleSheets).filter(function(s){try{return !s.cssRules}catch(e){return false}}).length,"
                          " bodyBg: getComputedStyle(document.body).backgroundColor,"
                          " font: getComputedStyle(document.body).fontFamily,"
                          " failed: performance.getEntriesByType('resource').filter(function(e){return e.responseStatus===0 && e.initiatorType!=='beacon'}).slice(0,8).map(function(e){return e.name.slice(-60)})})"),
        }
        shot = c.send("Page.captureScreenshot", format="png", captureBeyondViewport=False)
        out = args.out or os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "shots",
                                       re.sub(r"[^A-Za-z0-9._-]+", "_", args.route.strip("/")) + ("-inject" if args.inject else "") + ".png")
        out = os.path.abspath(out)
        os.makedirs(os.path.dirname(out), exist_ok=True)
        with open(out, "wb") as f:
            f.write(base64.b64decode(shot["data"]))
        report["screenshot"] = out
        if args.js:
            report["js"] = c.eval(args.js)
        print(json.dumps(report, ensure_ascii=False, indent=2))
    finally:
        proc.terminate()
        try:
            proc.wait(5)
        except Exception:
            proc.kill()
        shutil.rmtree(profile, ignore_errors=True)


if __name__ == "__main__":
    main()
