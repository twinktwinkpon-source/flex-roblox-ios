"""Does the blank profile page come from the mirror's 403 on bundleVerifier.js?

Fetches the profile route, intercepts that one request with the CDP Fetch domain and answers it
with a harmless empty script, then reports whether .profile-platform-container mounted.

    python tools/fetch_stub.py /users/11934909547/profile
"""
import argparse
import base64
import json
import os
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from mobile_shot import CDP, UA, free_port, CHROME  # noqa: E402

BASE = "http://127.0.0.1:8899"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("route")
    ap.add_argument("--wait", type=float, default=16)
    ap.add_argument("--stub", default="bundleVerifier")
    args = ap.parse_args()

    profile = tempfile.mkdtemp(prefix="flexprobe-")
    port = free_port()
    proc = subprocess.Popen([
        CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars",
        "--no-proxy-server", "--disable-extensions",
        f"--user-data-dir={profile}", f"--remote-debugging-port={port}",
        "--no-first-run", "--no-default-browser-check", "about:blank",
    ], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        c = CDP(port)
        for domain in ("Page.enable", "Runtime.enable", "Network.enable"):
            c.send(domain)
        c.send("Emulation.setDeviceMetricsOverride", width=390, height=844,
               deviceScaleFactor=3, mobile=True, screenWidth=390, screenHeight=844)
        c.send("Emulation.setUserAgentOverride", userAgent=UA, platform="iPhone",
               acceptLanguage="en-US,en")
        c.send("Fetch.enable", patterns=[{"urlPattern": "*" + args.stub + "*",
                                          "requestStage": "Request"}])
        url = args.route if args.route.startswith("http") else BASE + "/" + args.route.lstrip("/")
        c.send("Page.navigate", url=url)

        stubbed = 0
        end = time.time() + args.wait
        c.ws.settimeout(1.0)
        while time.time() < end:
            try:
                msg = json.loads(c.ws.recv())
            except Exception:
                continue
            if msg.get("method") == "Fetch.requestPaused":
                p = msg["params"]
                c.send("Fetch.fulfillRequest", requestId=p["requestId"], responseCode=200,
                       responseHeaders=[{"name": "Content-Type",
                                         "value": "application/javascript"}],
                       body=base64.b64encode(b"/* stubbed */").decode())
                stubbed += 1

        print("stubbed:", stubbed)
        print("ctr:", c.eval("(function(){var c=document.querySelector('.profile-platform-container');"
                            "return c?[c.children.length,c.offsetHeight]:null})()"))
        print("text:", (c.eval("(document.body.innerText||'').replace(/\\n/g,'|').slice(0,200)") or ""))
    finally:
        proc.terminate()
        try:
            proc.wait(5)
        except Exception:
            proc.kill()


if __name__ == "__main__":
    main()
