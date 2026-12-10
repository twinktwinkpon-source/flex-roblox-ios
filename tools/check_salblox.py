"""Brace/paren balance for the SalBlox app sources.

The simulator lane is the real compiler; this is the cheap gate that catches a mismatched brace
before a 6 minute build. It skips string literals and // and /* */ comments, so an apostrophe in
prose cannot lie to it.

    python tools/check_salblox.py [files...]
"""
import glob
import io
import sys

PAIRS = {"(": ")", "[": "]", "{": "}"}
CLOSING = {v: k for k, v in PAIRS.items()}


def balanced(src):
    stack, i, n = [], 0, len(src)
    while i < n:
        c = src[i]
        if src.startswith("/*", i):
            end = src.find("*/", i + 2)
            if end < 0:
                return False, "unclosed block comment"
            i = end + 2
            continue
        if src.startswith("//", i):
            end = src.find("\n", i)
            i = n if end < 0 else end + 1
            continue
        if c == '"':
            i += 1
            while i < n and src[i] != '"':
                i += 2 if src[i] == "\\" else 1
            i += 1
            continue
        if c in PAIRS:
            stack.append(c)
        elif c in CLOSING:
            if not stack or stack[-1] != CLOSING[c]:
                return False, "unexpected %r at %d" % (c, i)
            stack.pop()
        i += 1
    if stack:
        return False, "unclosed %r" % stack[-5:]
    return True, "ok"


def main(paths):
    bad = 0
    for path in sorted(paths):
        ok, msg = balanced(io.open(path, encoding="utf-8").read())
        print(("OK   " if ok else "FAIL ") + path + ("" if ok else "  " + msg))
        if not ok:
            bad += 1
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:] or glob.glob("salblox/App/**/*.swift", recursive=True)))
