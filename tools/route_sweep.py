"""Render several mirror routes in one headless Chrome and report what each one paints.

When the shell shows a white void the question is "is it this route, or the whole mirror?",
and one browser session with several loads answers it in a fraction of the time.

    python tools/route_sweep.py /home /charts /discover /catalog /users/profile
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from mobile_shot import CDP, CHROME, UA, free_port  # noqa: E402

PROBE = ("({txt: document.body.innerText.trim().slice(0,120),"
         " len: document.body.innerText.trim().length,"
         " h: document.documentElement.scrollHeight,"
         " cards: document.querySelectorAll('[class*=game-card],[class*=GameCard],[class*=card-item]').length,"
         " imgs: Array.from(document.images).filter(function(i){return i.naturalWidth>0}).length})")


def main():
    routes = sys.argv[1:] or ["/home"]
    base = os.environ.get("FLEX_PROBE_BASE", "http://127.0.0.1:8899")
    profile = tempfile.mkdtemp(prefix="flexsweep-")
    port = free_port()
    proc = subprocess.Popen([
        CHROME, "--headless=new", "--disable-gpu", "--no-proxy-server",
        "--disable-extensions", f"--user-data-dir={profile}",
        f"--remote-debugging-port={port}", "--no-first-run",
        "--no-default-browser-check", "about:blank",
    ], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    out = []
    try:
        c = CDP(port)
        c.send("Page.enable")
        c.send("Runtime.enable")
        c.send("Emulation.setDeviceMetricsOverride", width=390, height=844,
               deviceScaleFactor=3, mobile=True)
        c.send("Emulation.setUserAgentOverride", userAgent=UA, platform="iPhone",
               acceptLanguage="en-US,en")
        for r in routes:
            c.send("Page.navigate", url=base + r)
            time.sleep(10)
            got = c.eval(PROBE) or {}
            got["route"] = r
            got["url"] = c.eval("location.href")
            out.append(got)
            print(json.dumps(got, ensure_ascii=False))
    finally:
        proc.terminate()
        try:
            proc.wait(5)
        except Exception:
            proc.kill()
        shutil.rmtree(profile, ignore_errors=True)
    print(json.dumps({"summary": out}, ensure_ascii=False))


if __name__ == "__main__":
    main()
