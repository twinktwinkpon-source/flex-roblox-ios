"""How far the stance moves the head on a real avatar — without Xcode or a simulator.

`stance: idle` in probe.log is the authority, but it only prints on a device or the shots
lane, and both need the avatar service. This replays the two pieces the number is made of
on a model OBJ that the service already drew:

  * `RigBinder.bind` — the per-axis fit onto the body pool, one part per bone by bbox
    overlap, pivots as the midpoint of the closest points of the two boxes a joint
    separates, a bone node's world position = pivot - root pivot. The HEAD NODE is the
    NECK pivot, not the head's centre — that is what `measureStance` measures.
  * `Idle.pose` — breath about the bbox centre, lean about the soles, the trace weight
    shift, sampled over the same 24 s of clock the app sweeps.

Usage:
    python tools/stance.py m_Stickmasterluke.obj m_Roblox.obj ...
    python tools/stance.py --breath 0.04 --sway 3.4 --shift 0.006 avatar.obj

The OBJs are not in the repo (1 MB each): `POST /look {"user": "<name>"}` returns
`model.obj`, and any of them works. The numbers printed are the same unit the app uses:
percent of the figure's height, and the owner's band is 6–8 % with 15 % as the dance
ceiling (`Idle.band`, `Idle.ceiling`).
"""
import argparse
import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
RIG = os.path.normpath(os.path.join(HERE, '..', 'salblox', 'App', 'Resources', 'AvatarRig.json'))


def parse_obj(path):
    groups, cur = [], None
    for line in open(path, 'r', errors='ignore'):
        if line.startswith('g '):
            cur = {'name': line[2:].strip(), 'v': []}
            groups.append(cur)
        elif line.startswith('v ') and cur is not None:
            cur['v'].append([float(x) for x in line.split()[1:4]])
    out = []
    for g in groups:
        if not g['v']:
            continue
        lo = [min(p[i] for p in g['v']) for i in range(3)]
        hi = [max(p[i] for p in g['v']) for i in range(3)]
        out.append({'name': g['name'], 'lo': lo, 'hi': hi,
                    'c': [(lo[i] + hi[i]) / 2 for i in range(3)],
                    'isBody': g['name'].startswith('Player')})
    return out


def sub(a, b): return [a[i] - b[i] for i in range(3)]
def add(a, b): return [a[i] + b[i] for i in range(3)]
def mul(a, s): return [a[i] * s for i in range(3)]
def length(a): return math.sqrt(sum(x * x for x in a))
def vmin(a, b): return [min(a[i], b[i]) for i in range(3)]
def vmax(a, b): return [max(a[i], b[i]) for i in range(3)]
def vclamp(v, lo, hi): return [min(max(v[i], lo[i]), hi[i]) for i in range(3)]


def overlap(p, box):
    d = sub(vmin(p['hi'], box[1]), vmax(p['lo'], box[0]))
    if any(x <= 0 for x in d):
        return 0.0
    return d[0] * d[1] * d[2]


def bind(parts, rig):
    """RigBinder.bind, line for line: fit, one part one bone, pivots."""
    body = [i for i, p in enumerate(parts) if p['isBody']]
    pool = body if len(body) >= 4 else list(range(len(parts)))
    av_lo = [min(parts[i]['lo'][k] for i in pool) for k in range(3)]
    av_hi = [max(parts[i]['hi'][k] for i in pool) for k in range(3)]
    av_mid = [(av_lo[k] + av_hi[k]) / 2 for k in range(3)]
    r_lo, r_hi = [1e9] * 3, [-1e9] * 3
    for b in rig:
        for k in range(3):
            r_lo[k] = min(r_lo[k], b['center'][k] - b['size'][k] / 2)
            r_hi[k] = max(r_hi[k], b['center'][k] + b['size'][k] / 2)
    r_mid = [(r_lo[k] + r_hi[k]) / 2 for k in range(3)]
    scale = [max(av_hi[k] - av_lo[k], 0.001) / max(r_hi[k] - r_lo[k], 0.001) for k in range(3)]
    fitted = {b['name']: [(b['center'][k] - r_mid[k]) * scale[k] + av_mid[k] for k in range(3)]
              for b in rig}
    visible = [b['name'] for b in rig if b.get('hasPart', True)]

    def bone_box(name):
        b = next(x for x in rig if x['name'] == name)
        half = [abs(b['size'][k] * scale[k]) / 2 for k in range(3)]
        return (sub(fitted[name], half), add(fitted[name], half))

    pairs = []
    for g in pool:
        for name in visible:
            pairs.append((-overlap(parts[g], bone_box(name)),
                          length(sub(parts[g]['c'], fitted[name])), g, name))
    pairs.sort()
    took_part, took_bone, owned, boxes = set(), set(), {}, {}
    for _, _, g, name in pairs:
        if g in took_part or name in took_bone:
            continue
        took_part.add(g)
        took_bone.add(name)
        owned[name] = [g]
    for g in range(len(parts)):
        if g in took_part:
            continue
        best = (0.0, 1e18, None)
        for name in visible:
            key = (-overlap(parts[g], bone_box(name)), length(sub(parts[g]['c'], fitted[name])))
            if key < (best[0], best[1]):
                best = (key[0], key[1], name)
        owned.setdefault(best[2], []).append(g)
    for name, lst in owned.items():
        prim = next((g for g in lst if parts[g]['isBody']), lst[0])
        boxes[name] = (parts[prim]['lo'], parts[prim]['hi'])
    for name in visible:
        if name not in boxes:
            boxes[name] = bone_box(name)
    pivot = {}
    for b in rig:
        name = b['name']
        if name not in boxes:
            continue
        if not b.get('parent') or b['parent'] not in boxes:
            pivot[name] = mul(add(boxes[name][0], boxes[name][1]), 0.5)
            continue
        pb = boxes[b['parent']]
        child = mul(add(boxes[name][0], boxes[name][1]), 0.5)
        parent = mul(add(pb[0], pb[1]), 0.5)
        pivot[name] = mul(add(vclamp(child, pb[0], pb[1]),
                              vclamp(parent, boxes[name][0], boxes[name][1])), 0.5)
    lower = boxes.get('LowerTorso')
    if lower:
        for b in rig:
            if not b.get('parent') and b['name'] in boxes:
                pivot[b['name']] = mul(add(lower[0], lower[1]), 0.5)
    return pivot


def pose(p, half, width, breath, sway_deg, sway_w, clock):
    """Idle.pose: the three formulas the render tick applies."""
    s = 1 + breath * math.sin(clock * 1.6)
    shift = math.sin(clock * 0.55)
    lean = math.radians(sway_deg) * shift
    px, py = p[0] * s, p[1] * s
    rx = px * math.cos(lean) - py * math.sin(lean)
    ry = px * math.sin(lean) + py * math.cos(lean)
    tx = width * sway_w * shift - half * math.sin(lean)
    ty = half * (s - 1) - half * (1 - math.cos(lean))
    return rx + tx, ry + ty, p[2] * s


def measure(obj, breath, sway_deg, sway_w):
    parts = parse_obj(obj)
    rig = json.load(open(RIG, encoding='utf-8'))['rig']
    pivot = bind(parts, rig)
    lo = [min(p['lo'][k] for p in parts) for k in range(3)]
    hi = [max(p['hi'][k] for p in parts) for k in range(3)]
    height, width = hi[1] - lo[1], max(hi[0] - lo[0], hi[2] - lo[2])
    centre = [(lo[k] + hi[k]) / 2 for k in range(3)]
    head = sub(pivot['Head'], centre)
    half = height / 2
    xs, ys, zs = [], [], []
    for i in range(97):
        x, y, z = pose(head, half, width, breath, sway_deg, sway_w, i / 96 * 24)
        xs.append(x)
        ys.append(y)
        zs.append(z)
    return {'obj': os.path.basename(obj), 'height': height,
            'x': (max(xs) - min(xs)) / height * 100,
            'y': (max(ys) - min(ys)) / height * 100,
            'z': (max(zs) - min(zs)) / height * 100}


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('objs', nargs='+')
    ap.add_argument('--breath', type=float, default=0.040)
    ap.add_argument('--sway', type=float, default=3.8)
    ap.add_argument('--shift', type=float, default=0.006)
    a = ap.parse_args(argv)
    if not os.path.exists(RIG):
        sys.exit('no rig at ' + RIG)
    bad = 0
    for path in a.objs:
        m = measure(path, a.breath, a.sway, a.shift)
        head = max(m['x'], m['y'], m['z'])
        # The gate is the owner's own pair of limits: under 6 % is the statue he reported, past
        # 15 % it is a dance. 8 % is where a stance should sit, and a friendlier model that lands
        # a shade over it is reported, not failed — the ceiling is the rule.
        if head < 6:
            band, bad = 'UNDER the 6 % floor', bad + 1
        elif head > 15:
            band, bad = 'OVER the 15 % dance ceiling', bad + 1
        elif head > 8:
            band = 'over the 8 % mark, under the 15 % ceiling'
        else:
            band = 'inside the 6–8 % band'
        print('%-26s h=%.2f  head %.2f %% of the height (x %.2f, y %.2f, z %.2f) — %s'
              % (m['obj'], m['height'], head, m['x'], m['y'], m['z'], band))
    print('breath ±%.1f %%, lean ±%.1f° at the soles, weight shift ±%.2f %% of the width; '
          'ceiling 15 %%' % (a.breath * 100, a.sway, a.shift * 100))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
