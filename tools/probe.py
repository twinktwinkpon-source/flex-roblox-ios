"""Print the DOM around a phrase on a mirror route, at iPhone metrics.

    python tools/probe.py my/avatar "We use cookies" [--wait 10] [--useragent mobile|desktop]
"""
import argparse
import json
import os
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from mobile_shot import CDP, free_port, CHROME, UA, BASE  # noqa: E402

DESKTOP_UA = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
              "(KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36")

PATH_JS = """
(function(phrase){
  function path(e){
    var out = [];
    while (e && e.nodeType === 1 && out.length < 7) {
      var s = e.tagName.toLowerCase();
      if (e.id) { s += '#' + e.id; }
      var c = (e.getAttribute('class') || '').trim().split(/\\s+/).filter(Boolean).slice(0, 5);
      if (c.length) { s += '.' + c.join('.'); }
      out.unshift(s);
      e = e.parentElement;
    }
    return out.join(' > ');
  }
  var hits = [], all = document.querySelectorAll('div,section,aside,footer,span,p,a,button');
  for (var i = 0; i < all.length; i++) {
    var el = all[i];
    var t = (el.innerText || '').trim();
    if (t.toLowerCase().indexOf(phrase.toLowerCase()) < 0) { continue; }
    if (el.offsetParent === null) { continue; }
    var r = el.getBoundingClientRect();
    hits.push({path: path(el), len: t.length, y: Math.round(r.top), h: Math.round(r.height),
               text: t.slice(0, 90).replace(/\\n/g, ' | ')});
  }
  hits.sort(function(a, b){ return a.len - b.len; });
  return {count: hits.length, hits: hits.slice(0, 8), bodyText: (document.body.innerText || '').slice(0, 300)};
})(%s)
"""


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("route")
    ap.add_argument("phrase", nargs="?", default="")
    ap.add_argument("--wait", type=float, default=10)
    ap.add_argument("--ua", default="mobile")
    ap.add_argument("--expr", default=None, help="raw expression instead of the phrase probe")
    args = ap.parse_args()

    profile = tempfile.mkdtemp(prefix="flexprobe-")
    port = free_port()
    proc = subprocess.Popen([CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars",
                             "--no-proxy-server", "--disable-extensions",
                             f"--user-data-dir={profile}", f"--remote-debugging-port={port}",
                             "--no-first-run", "--no-default-browser-check", "about:blank"],
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        c = CDP(port)
        c.send("Page.enable")
        c.send("Network.enable")
        c.send("Emulation.setDeviceMetricsOverride", width=390, height=844,
               deviceScaleFactor=3, mobile=True, screenWidth=390, screenHeight=844)
        c.send("Emulation.setUserAgentOverride",
               userAgent=UA if args.ua == "mobile" else DESKTOP_UA,
               platform="iPhone" if args.ua == "mobile" else "Win32",
               acceptLanguage="en-US,en")
        url = args.route if args.route.startswith("http") else BASE + "/" + args.route.lstrip("/")
        c.send("Page.navigate", url=url)
        time.sleep(args.wait)
        out = {"url": c.eval("location.href"),
               "h1": c.eval("Array.from(document.querySelectorAll('h1')).map(function(e){return e.innerText}).slice(0,5)"),
               "text": (c.eval("document.body.innerText") or "")[:600]}
        if args.expr:
            out["expr"] = c.eval(args.expr)
        elif args.phrase:
            out["probe"] = c.eval(PATH_JS % json.dumps(args.phrase))
        print(json.dumps(out, ensure_ascii=False, indent=2))
    finally:
        proc.terminate()
        try:
            proc.wait(5)
        except Exception:
            proc.kill()


if __name__ == "__main__":
    main()
