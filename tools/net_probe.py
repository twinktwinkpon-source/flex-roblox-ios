"""Watch one mirror route through headless Chrome: failed requests, 4xx/5xx and console errors.

    python tools/net_probe.py /users/11934909547/profile [--wait 14]

Goes through tools/local_mirror.py (127.0.0.1:8899) because Chrome on this box is behind a
proxy that cannot reach the VPS IP, and prints the messages the page itself logs.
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
    ap.add_argument("--wait", type=float, default=14)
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
        for domain in ("Page.enable", "Runtime.enable", "Network.enable", "Log.enable"):
            c.send(domain)
        c.send("Emulation.setDeviceMetricsOverride", width=390, height=844,
               deviceScaleFactor=3, mobile=True, screenWidth=390, screenHeight=844)
        c.send("Emulation.setUserAgentOverride", userAgent=UA, platform="iPhone",
               acceptLanguage="en-US,en")
        url = args.route if args.route.startswith("http") else BASE + "/" + args.route.lstrip("/")
        c.send("Page.navigate", url=url)

        bad, failures, console = [], [], []
        end = time.time() + args.wait
        c.ws.settimeout(1.0)
        while time.time() < end:
            try:
                msg = json.loads(c.ws.recv())
            except Exception:
                continue
            m = msg.get("method")
            p = msg.get("params", {})
            if m == "Network.responseReceived":
                r = p.get("response", {})
                if r.get("status", 0) >= 400:
                    bad.append(f"{r.get('status')} {r.get('url')[:120]}")
            elif m == "Network.loadingFailed":
                failures.append(f"{p.get('errorText')} {p.get('type')}")
            elif m == "Runtime.exceptionThrown":
                d = p.get("exceptionDetails", {})
                console.append("EXC " + str(d.get("text"))[:160])
            elif m == "Runtime.consoleAPICalled":
                if p.get("type") in ("error", "warning"):
                    parts = [a.get("value") or a.get("description") or ""
                             for a in p.get("args", [])]
                    console.append("LOG " + " ".join(map(str, parts))[:200])
            elif m == "Log.entryAdded":
                e = p.get("entry", {})
                if e.get("level") in ("error", "warning"):
                    console.append("LOG " + str(e.get("text"))[:200])

        print("== 4xx/5xx")
        for line in bad[:40]:
            print("  " + line)
        print("== loadingFailed")
        from collections import Counter
        for err, n in Counter(failures).most_common():
            print(f"  {n}x {err}")
        print("== console")
        for line in console[:40]:
            print("  " + line)
        print("== text:", (c.eval("(document.body.innerText||'').slice(0,200)") or "").replace("\n", " | "))
    finally:
        proc.terminate()
        try:
            proc.wait(5)
        except Exception:
            proc.kill()


if __name__ == "__main__":
    main()
