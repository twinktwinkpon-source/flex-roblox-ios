"""Load a mirror route in headless Chrome and print what the page consoles/exceptions say.

mobile_shot.py reports the DOM after the fact; when a page paints nothing the reason is
usually in Runtime.exceptionThrown or Log.entryAdded, which that tool does not subscribe to.

    python tools/cdp_trace.py http://127.0.0.1:8899/home [--wait 15]
"""
import argparse
import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from mobile_shot import CDP, CHROME, UA, free_port  # noqa: E402

import shutil  # noqa: E402
import subprocess  # noqa: E402
import tempfile  # noqa: E402


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("url")
    ap.add_argument("--wait", type=float, default=15)
    args = ap.parse_args()

    profile = tempfile.mkdtemp(prefix="flextrace-")
    port = free_port()
    proc = subprocess.Popen([
        CHROME, "--headless=new", "--disable-gpu", "--no-proxy-server",
        "--disable-extensions", f"--user-data-dir={profile}",
        f"--remote-debugging-port={port}", "--no-first-run",
        "--no-default-browser-check", "about:blank",
    ], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        c = CDP(port)
        c.send("Page.enable")
        c.send("Runtime.enable")
        c.send("Log.enable")
        c.send("Network.enable")
        c.send("Emulation.setDeviceMetricsOverride", width=390, height=844,
               deviceScaleFactor=3, mobile=True)
        c.send("Emulation.setUserAgentOverride", userAgent=UA, platform="iPhone",
               acceptLanguage="en-US,en")
        c.send("Page.navigate", url=args.url)

        errors, logs, failed = [], [], []
        deadline = time.time() + args.wait
        while time.time() < deadline:
            try:
                msg = json.loads(c.ws.recv())
            except Exception:
                break
            m = msg.get("method")
            if m == "Runtime.exceptionThrown":
                d = msg["params"]["exceptionDetails"]
                txt = d.get("exception", {}).get("description") or d.get("text")
                errors.append((d.get("url", "")[-60:], d.get("lineNumber"), txt))
            elif m == "Log.entryAdded":
                e = msg["params"]["entry"]
                if e.get("level") in ("error", "warning"):
                    logs.append((e.get("level"), (e.get("url") or "")[-55:], e.get("text")[:160]))
            elif m == "Network.loadingFailed":
                p = msg["params"]
                failed.append((p.get("errorText"), round(p.get("timestamp", 0), 0)))
            elif msg.get("id"):
                pass

        state = c.eval("({text: document.body.innerText.slice(0,250),"
                       " h: document.documentElement.scrollHeight,"
                       " cards: document.querySelectorAll('[class*=game-card],[class*=GameCard]').length,"
                       " main: (document.getElementById('container-main')||{}).children.length||0})")
        print(json.dumps({"state": state, "exceptions": errors[:8],
                          "logs": logs[:12], "failed": failed[:10]},
                         ensure_ascii=False, indent=1))
    finally:
        proc.terminate()
        try:
            proc.wait(5)
        except Exception:
            proc.kill()
        shutil.rmtree(profile, ignore_errors=True)


if __name__ == "__main__":
    main()
