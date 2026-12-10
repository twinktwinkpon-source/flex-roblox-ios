"""Bounding boxes per OBJ group, so a served avatar can be inspected without a phone."""
import sys

def read(path):
    v, groups, g = [], {}, None
    for line in open(path, encoding='utf-8', errors='replace'):
        if line.startswith('v '):
            v.append(tuple(float(x) for x in line.split()[1:4]))
        elif line.startswith('g '):
            g = line[2:].strip()
            groups.setdefault(g, [])
        elif line.startswith('f ') and g:
            for tok in line.split()[1:]:
                groups[g].append(int(tok.split('/')[0]) - 1)
    return v, groups

def box(points):
    xs = [p[0] for p in points]; ys = [p[1] for p in points]; zs = [p[2] for p in points]
    return (min(xs), min(ys), min(zs)), (max(xs), max(ys), max(zs))

v, groups = read(sys.argv[1])
print("verts", len(v), "groups", len(groups))
lo, hi = box(v)
print("ALL  min %s max %s size %s" % (tuple(round(x, 2) for x in lo), tuple(round(x, 2) for x in hi),
                                     tuple(round(a - b, 2) for a, b in zip(hi, lo))))
for name, idx in groups.items():
    pts = [v[i] for i in sorted(set(i for i in idx if 0 <= i < len(v)))]
    if not pts:
        continue
    lo, hi = box(pts)
    print("%-9s n=%5d min=%s max=%s size=%s" % (name, len(pts),
          tuple(round(x, 2) for x in lo), tuple(round(x, 2) for x in hi),
          tuple(round(a - b, 2) for a, b in zip(hi, lo))))
