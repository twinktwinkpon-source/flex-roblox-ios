"""Crude Swift brace/paren balance check: skips string literals and // comments."""
import io
import glob
import sys


def balanced(src: str):
    stack = []
    pairs = {"(": ")", "[": "]", "{": "}"}
    closing = {v: k for k, v in pairs.items()}
    i, n = 0, len(src)
    in_str = False
    in_block = False
    while i < n:
        c = src[i]
        if in_block:
            if src.startswith("/*", i):
                in_block = False
                i += 2
                continue
            i += 1
            continue
        if in_str:
            if c == "\\":
                i += 2
                continue
            if c == '"':
                in_str = False
            elif c == "\n":
                return False, "newline in string at %d" % i
            i += 1
            continue
        if c == '"':
            # Swift multi-line literals (""" … """) span lines and embed raw quotes, which the
            # naive scanner below cannot survive — and every injected script in this repo is one.
            if src.startswith('"""', i):
                j = src.find('"""', i + 3)
                if j < 0:
                    return False, "unterminated multi-line string at %d" % i
                i = j + 3
                continue
            in_str = True
            i += 1
            continue
        if src.startswith("//", i):
            j = src.find("\n", i)
            i = n if j < 0 else j + 1
            continue
        if src.startswith("/*", i):
            in_block = True
            i += 2
            continue
        if c in pairs:
            stack.append(c)
        elif c in closing:
            if not stack or stack[-1] != closing[c]:
                return False, "mismatch %r at %d" % (c, i)
            stack.pop()
        i += 1
    if stack:
        return False, "unclosed %r" % stack[-5:]
    return True, "ok"


bad = 0
for path in sorted(glob.glob("ios/Sources/*.swift")):
    ok, msg = balanced(io.open(path, encoding="utf-8").read())
    print(("OK   " if ok else "FAIL ") + path + " " + ("" if ok else msg))
    if not ok:
        bad += 1
sys.exit(1 if bad else 0)
