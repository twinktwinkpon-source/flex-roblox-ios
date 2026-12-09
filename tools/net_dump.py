"""List every network request one mirror route makes, with its status.

    python tools/net_dump.py /users/11934909547/profile [--wait 16] [--grep profile|avatar|api]

Debugging aid for the client-rendered pages: they fetch their content after load, so a route that
looks blank in a screenshot is usually one failing API call away.
"""
import argparse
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
    ap.add_argument("--grep", default=None)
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
        url = args.route if args.route.startswith("http") else BASE + "/" + args.route.lstrip("/")
        c.send("Page.navigate", url=url)

        reqs, status = {}, {}
        end = time.time() + args.wait
        c.ws.settimeout(1.0)
        while time.time() < end:
            try:
                msg = json.loads(c.ws.recv())
            except Exception:
                continue
            m = msg.get("method")
            p = msg.get("params", {})
            if m == "Network.requestWillBeSent":
                reqs[p.get("requestId")] = (p.get("request", {}).get("url", ""),
                                            p.get("type", ""))
            elif m == "Network.responseReceived":
                status[p.get("requestId")] = (p.get("response", {}).get("status"),
                                              p.get("response", {}).get("mimeType", ""))

        for rid, (u, typ) in reqs.items():
            if args.grep and args.grep not in u:
                continue
            st, mime = status.get(rid, ("(none)", ""))
            print(f"{st} {typ:<10} {u[:130]} {mime}")
        print("== text:", (c.eval("(document.body.innerText||'').slice(0,120)") or "").replace("\n", " | "))
    finally:
        proc.terminate()
        try:
            proc.wait(5)
        except Exception:
            proc.kill()


if __name__ == "__main__":
    main()
