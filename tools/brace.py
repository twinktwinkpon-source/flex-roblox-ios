import io, sys

def balance(p):
    s = io.open(p, encoding='utf-8').read()
    out = []
    i, n, mode = 0, len(s), None
    while i < n:
        c = s[i]
        if mode is None:
            if c == '"':
                mode = 'str'; i += 1; continue
            if c == '/' and i + 1 < n and s[i+1] == '/':
                while i < n and s[i] != '\n':
                    i += 1
                continue
            if c == '/' and i + 1 < n and s[i+1] == '*':
                i += 2
                while i + 1 < n and not (s[i] == '*' and s[i+1] == '/'):
                    i += 1
                i += 2; continue
            out.append(c); i += 1
        else:
            if c == chr(92):
                i += 2; continue
            if c == '"':
                mode = None
            i += 1
    t = ''.join(out)
    bad = []
    for a, b in ['{}', '()', '[]']:
        if t.count(a) != t.count(b):
            bad.append('%s%s %d/%d' % (a, b, t.count(a), t.count(b)))
    print(('BAD  ' if bad else 'OK   ') + p + (' ' + ', '.join(bad) if bad else ''))
    return not bad

files = sys.argv[1:]
ok = all(balance(p) for p in files)
sys.exit(0 if ok else 1)
