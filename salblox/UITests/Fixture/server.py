#!/usr/bin/env python3
"""The shots lane's avatar service, replayed from what the real one answered.

The evidence lane used to need one machine — `94.156.114.31:8099` — and when that machine died the
lane went green with nothing in it: run 35 logged `copying Stickmasterluke failed: Couldn't reach
Roblox` and published a single shelf PNG. A build's frames must not depend on a box being awake, so
this serves the answers that box gave, captured on 2026-12-13 while it was still up:

    data/me.json              who the cookie belongs to
    data/wardrobe.json        the account, its items, and its look (definition + model URLs)
    data/look-stick.json      `/look?user=Stickmasterluke` — the skin the lane copies
    data/look-wear-192.json   bundle 192 (Korblox Deathspeaker) worn as Left Leg ONLY — asset 139607673
    data/look-wear-244.json   bundle 244 (Korblox Mage) worn as Left Leg ONLY — asset 77518696
    data/search-*.json        the catalog pages the shelves ask for
    data/anim-id-*.json       real clips: the skin's own six (Stylish idle 619511648, jump 619522088,
                              fall 619527817, run 619528716, walk 619529601, swim 619543721), the
                              Ninja idle 658832408, and the emotes the Animations page lists
    data/anim-bundle-*.json   the four animation packages that page lists
    data/files/<hash>/        a.obj, a.mtl and the textures each of those looks points at

Every route answers the same JSON shape the app already parses, and every model URL inside those
captures points back here (`http://127.0.0.1:8099/file/...`), so the app downloads the mesh the same
way it does from the real service. What the frames then show is the app's OWN renderer and its own
stance — the fixture only stands in for the network, never for the drawing.

The lane's file is `tools/shots_fixture.log`-shaped: one line per request, so a build that gets no
frames says which request the app never made.
"""
import hashlib
import http.server
import json
import os
import sys
import time
import urllib.parse

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, "data")
PORT = int(os.environ.get("FIXTURE_PORT", "8099"))
HOST = os.environ.get("FIXTURE_HOST", "127.0.0.1")

BODY_PACKAGES = "kfHzJwaNYM8s2CWRqYUhRa"      # Slot.bodyPackages / Full Body / Avatars
BODY_PARTS = "mwkR3QvDBVzYk4o9RAVVa2"         # Torso, arms, legs
ANIMATIONS = "9fPpW3SJ6UkieQU5jJ4dgP"         # the Animations shelf

# The packages page the part slots ask for. It is the capture of `keyword=Korblox`, which is the page
# that actually lists the bundles the owner's report is about — Korblox Deathspeaker (192) first,
# Korblox Mage (244) second, every one of them naming assetType 27/28/29/30/31.
PACKAGES_PAGE = "search-korblox.json"

TYPES = {".png": "image/png", ".json": "application/json", ".obj": "text/plain", ".mtl": "text/plain"}

# How many figures the app has built (`POST /stage` from `Probe.stage`), so the test can wait for the
# builds to STOP instead of sleeping a number that is only right on a quiet runner.
STAGE = {"count": 0, "ticks": 0, "built": -1, "drawn": -1}


def stage_state():
    """What the lane polls: how many figures were built, and the versions of the last build and of
    the last frame DRAWN after one. A build with no frame drawn yet means the main run loop is still
    inside the dress — the window in which every UI query and every screenshot times out."""
    return {"count": STAGE["count"], "ticks": STAGE["ticks"],
            "built": STAGE["built"], "drawn": STAGE["drawn"]}


def read(name):
    with open(os.path.join(DATA, name), "rb") as f:
        return f.read()


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def reply(self, code, body, kind="application/json", headers=None, log=True):
        if isinstance(body, (dict, list)):
            body = json.dumps(body).encode()
        if isinstance(body, str):
            body = body.encode()
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Access-Control-Allow-Origin", "*")
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)
        if log:
            sys.stdout.write("%s %s %s %d\n" % (time.strftime("%H:%M:%S"), self.command,
                                                self.path[:110], code))
            sys.stdout.flush()

    # ------------------------------------------------------------------ GET
    def do_GET(self):
        asked = urllib.parse.urlparse(self.path)
        q = urllib.parse.parse_qs(asked.query, keep_blank_values=True)
        if asked.path == "/budget":
            # No render is ever done here, so there is no Roblox budget to report.
            return self.reply(200, {"left": None, "resetIn": 0})
        if asked.path == "/stage":
            # Quiet: the lane polls this every 2 s for minutes, and a request line per poll would
            # bury the `wear:` line the report is read for.
            return self.reply(200, stage_state(), log=False)
        if asked.path == "/me":
            return self.reply(200, read("me.json"))
        if asked.path == "/me/wardrobe":
            return self.reply(200, read("wardrobe.json"))
        if asked.path == "/user":
            # One stranger is needed: the skin the lane copies. Anything else is that look too, so a
            # typo in the lane's seed cannot cost it the run — the request line names what was asked.
            return self.reply(200, read("user-stick.json"))
        if asked.path == "/search":
            tax = (q.get("taxonomy") or [""])[0]
            # A part slot asks for its own part taxonomy AND for the packages page; both are answered
            # with the packages page, which is the page that holds the bundle the owner's report is
            # about (Korblox Deathspeaker first, Korblox Mage second, each naming 27/28/29/30/31). A
            # leg slot therefore offers a package to tap, which is what makes the one-part wear
            # reachable in the lane at all.
            page = {BODY_PACKAGES: PACKAGES_PAGE, BODY_PARTS: PACKAGES_PAGE,
                    ANIMATIONS: "search-anims.json"}.get(tax, "search-front.json")
            return self.reply(200, read(page))
        if asked.path == "/anim":
            params = urllib.parse.parse_qs(asked.query)
            aid = (params.get("id") or [""])[0]
            bid = (params.get("bundle") or [""])[0]
            # One real clip per id the shelf can ask for: the copied skin's own six slots, the
            # packages the Animations page lists, and the idle the profile carries. A tap has to
            # CHANGE the playing line, so an id the fixture does not hold answers 422 and the log
            # says which one was wanted, instead of a wrong clip standing in for it.
            for name in (("anim-id-%s.json" % aid) if aid.isdigit() else None,
                         ("anim-bundle-%s.json" % bid) if bid.isdigit() else None):
                if name and os.path.isfile(os.path.join(DATA, name)):
                    return self.reply(200, read(name))
            return self.reply(422, {"error": "the fixture has no clip for id=%r bundle=%r" % (aid, bid)})
        if asked.path == "/img":
            return self.proxy_image((q.get("u") or [""])[0])
        if asked.path.startswith("/file/"):
            return self.file(asked.path)
        return self.reply(404, {"error": "not found"})

    def do_POST(self):
        asked = urllib.parse.urlparse(self.path)
        if asked.path == "/stage":
            # The app's own beacon (`Probe.stage`, `-uitest` only) after it has BUILT a figure. The
            # lane polls GET /stage and waits for the builds to stop, because a UI query fired while
            # the app's main thread is inside the OBJ parse times out instead of answering.
            n = int(self.headers.get("Content-Length", 0) or 0)
            raw = self.rfile.read(n) if n else b""
            try:
                said = json.loads(raw or b"{}") or {}
            except ValueError:
                said = {}
            version, drew = said.get("v"), bool(said.get("tick"))
            if drew:
                STAGE["ticks"] += 1
                STAGE["drawn"] = version
            else:
                STAGE["count"] += 1
                STAGE["built"] = version
            sys.stdout.write("stage: %s v%s (built %d, drawn %d)\n"
                             % ("a frame drawn for" if drew else "figure built",
                                version, STAGE["count"], STAGE["ticks"]))
            sys.stdout.flush()
            return self.reply(200, stage_state())
        if asked.path != "/look":
            return self.reply(404, {"error": "not found"})
        n = int(self.headers.get("Content-Length", 0) or 0)
        try:
            body = json.loads(self.rfile.read(n) or b"{}")
        except ValueError:
            return self.reply(422, {"error": "not JSON"})
        user = str(body.get("user") or "")
        if user:
            if user.strip().lower() == "stickmasterluke":
                return self.reply(200, read("look-stick.json"))
            return self.reply(200, read("look-me.json"))
        # A wear: the app sends {"base": …, "wear": [{"id":…, "bundle":true, "part":30}]} when a body
        # package is picked from a PART slot, and the fixture answers with the render of exactly that —
        # the leg of the package, on the body the app sent, which is what the server did at capture
        # time (`wear: bundle 192 part=30 -> asset 139607673`).
        wear = [w for w in (body.get("wear") or []) if isinstance(w, dict)]
        for w in wear:
            name = "look-wear-%s.json" % w.get("id")
            if os.path.isfile(os.path.join(DATA, name)):
                answer = read(name)
                # The line the owner reads, the same shape the real service writes to its own log
                # when it unfolds a package for one slot: `wear: bundle 192 part=LeftLeg -> asset
                # 139607673`. The asset is not spelled here — it is READ out of the captured answer,
                # so a capture that ever wore the whole body would say so instead.
                worn = []
                try:
                    definition = json.loads(answer).get("definition") or {}
                    worn = [int(a["id"]) for a in definition.get("assets") or [] if a.get("id")]
                except (ValueError, TypeError, KeyError):
                    worn = []
                sys.stdout.write("wear: bundle %s part=%s -> %s (the captured one-part render)\n"
                                 % (w.get("id"), w.get("part"),
                                    ", ".join("asset %d" % i for i in worn) if worn else "no asset"))
                sys.stdout.flush()
                return self.reply(200, answer)
        if any(w.get("part") for w in wear):
            # A part asked for and no capture: say it, or the run would show a plain body and read
            # as "the part filter does nothing" when the lane simply has no answer for it.
            sys.stdout.write("wear: part asked for but no capture for %s — answering the plain body\n"
                             % ", ".join(str(w.get("id")) for w in wear))
            sys.stdout.flush()
        return self.reply(200, read("look-me.json"))

    # ----------------------------------------------------------------- helpers
    def file(self, path):
        bits = path.strip("/").split("/")
        if len(bits) != 3 or bits[0] != "file":
            return self.reply(404, {"error": "not found"})
        folder, name = bits[1], bits[2]
        if not (len(folder) == 20 and all(c in "0123456789abcdef" for c in folder)):
            return self.reply(404, {"error": "not found"})
        if "/" in name or name.startswith("."):
            return self.reply(404, {"error": "not found"})
        full = os.path.join(DATA, "files", folder, name)
        if not os.path.isfile(full):
            return self.reply(404, {"error": "not found"})
        kind = TYPES.get(os.path.splitext(name)[1], "application/octet-stream")
        return self.reply(200, open(full, "rb").read(), kind)

    def proxy_image(self, raw):
        """The phone cannot open tr.rbxcdn.com; the lane replays the pictures it captured, from
        `data/img/<sha1 of the url>.bin`, like the real service's /img.

        It used to fetch rbxcdn live, and a run where DNS died mid-test left five slow `/img`
        connections holding the app's six-connection pool: the Left Leg shelf's two `/search`
        calls then timed out at 20 s each without ever reaching this server (run 48: `slot: Left
        Leg — 0 pickable … 40825 ms`). A replay that answers locally cannot do that."""
        host = (urllib.parse.urlparse(raw).hostname or "").lower()
        if host not in ("tr.rbxcdn.com", "thumbnails.roblox.com"):
            return self.reply(403, {"error": "only Roblox pictures"})
        key = hashlib.sha1(raw.encode()).hexdigest()
        path = os.path.join(DATA, "img", key + ".bin")
        if os.path.isfile(path):
            return self.reply(200, open(path, "rb").read(), "image/png")
        # Not captured: answer at once. Waiting on a dead host is what starved the search calls;
        # a missing picture is already reported by the app's own `picture: FAILED` line.
        return self.reply(404, {"error": "picture not in the capture"})


if __name__ == "__main__":
    os.makedirs(DATA, exist_ok=True)
    server = http.server.ThreadingHTTPServer((HOST, PORT), Handler)
    sys.stdout.write("fixture on %s:%d, %d captures\n" % (HOST, PORT, len(os.listdir(DATA))))
    sys.stdout.flush()
    server.serve_forever()
