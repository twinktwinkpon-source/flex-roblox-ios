"""Offline look at a served avatar OBJ with the app's own camera and podium.

Mirrors AvatarScene.make()/fit() (App/Avatar/Avatar3D.swift):
  new  the soles on y=0, the eye 3% of the height above the middle, 12% farther back than a tight
       fit, a disc cut to the shoes.
  old  build 24: the mesh centred on its own middle, the eye 10% of the height above that middle,
       a disc cut to the arm span.
A red line is drawn on the soles' plane so a float is measured, not felt.

    python tools/objshot.py <folder-with-a.obj> <out.png> [--old] [--side]
"""
import math
import os
import sys

import numpy as np
from PIL import Image

W = H = 720


def read(folder):
    verts, uvs, norms = [], [], []
    faces = []
    material, page = None, {}
    for line in open(os.path.join(folder, "a.obj"), encoding="utf-8", errors="replace"):
        p = line.split()
        if not p:
            continue
        if p[0] == "v":
            verts.append([float(x) for x in p[1:4]])
        elif p[0] == "vt":
            uvs.append([float(p[1]), float(p[2])])
        elif p[0] == "vn":
            norms.append([float(x) for x in p[1:4]])
        elif p[0] == "usemtl":
            material = p[1]
        elif p[0] == "f":
            corner = []
            for tok in p[1:]:
                bits = tok.split("/")
                corner.append((int(bits[0]) - 1,
                               int(bits[1]) - 1 if len(bits) > 1 and bits[1] else -1,
                               int(bits[2]) - 1 if len(bits) > 2 and bits[2] else -1))
            for k in range(1, len(corner) - 1):
                faces.append((material, [corner[0], corner[k], corner[k + 1]]))
    mtl = os.path.join(folder, "a.mtl")
    if os.path.isfile(mtl):
        name = None
        for line in open(mtl, encoding="utf-8", errors="replace"):
            p = line.split()
            if not p:
                continue
            if p[0] == "newmtl":
                name = p[1]
                page[name] = {"map": None, "kd": (0.8, 0.8, 0.8)}
            elif name and p[0] == "map_Kd":
                page[name]["map"] = p[1]
            elif name and p[0] == "Kd":
                page[name]["kd"] = tuple(float(x) for x in p[1:4])
    return np.array(verts), uvs, norms, faces, page


def look_at(eye, target, up=(0, 1, 0)):
    eye, target, up = (np.array(a, dtype=float) for a in (eye, target, up))
    z = eye - target
    z /= np.linalg.norm(z)
    x = np.cross(up, z)
    x /= np.linalg.norm(x)
    y = np.cross(z, x)
    m = np.eye(4)
    m[0, :3], m[1, :3], m[2, :3] = x, y, z
    m[0, 3], m[1, 3], m[2, 3] = -x @ eye, -y @ eye, -z @ eye
    return m


def disc_faces(radius, segments=48):
    pts = [[radius * math.cos(2 * math.pi * i / segments), 0.0, radius * math.sin(2 * math.pi * i / segments)]
           for i in range(segments)]
    return [("__disc__", [(i, -1, -1), ((i + 1) % segments, -1, -1), (0, -1, -1)]) for i in range(segments)], pts


def main(folder, out, old=False, side=False):
    verts, uvs, norms, faces, page = read(folder)
    lo, hi = verts.min(0), verts.max(0)
    height = hi[1] - lo[1]
    width = max(hi[0] - lo[0], hi[2] - lo[2])
    centre = (lo + hi) / 2

    # the shoes: the bottom 6% of the height
    foot = verts[verts[:, 1] <= lo[1] + height * 0.06]
    stance = max(foot[:, 0].max() - foot[:, 0].min(), foot[:, 2].max() - foot[:, 2].min()) if len(foot) else 0
    radius = max(stance, width * 0.12) * 0.85

    if old:
        distance = max(max(height, width) / 2 / math.tan(math.radians(15)) * 1.08, width * 2.4) * 1.22
        shift = np.array([-centre[0], -centre[1], -centre[2]])
        eye = np.array([0.0, height * 0.10, -distance])
        target = np.array([0.0, height * 0.01, 0.0])
        radius = width * 0.62
    else:
        distance = max(height, width) / 2 / math.tan(math.radians(15)) * 1.12
        shift = np.array([-centre[0], -lo[1], -centre[2]])       # soles on y = 0
        eye = np.array([0.0, height * 0.53, -distance])
        target = np.array([0.0, height * 0.50, 0.0])

    v = verts + shift
    extra, disc = disc_faces(radius)
    faces = faces + extra
    v = np.vstack([v, np.array(disc)])

    if side:
        ang = math.radians(35)
        eye = np.array([math.sin(ang) * distance, eye[1], -math.cos(ang) * distance])
    view = look_at(eye, target)
    f = 0.5 * H / math.tan(math.radians(15))

    def project(p):
        c = np.append(p, 1.0) @ view.T
        c = c[:3]
        if c[2] >= -0.01:
            return None
        return np.array([W / 2 + f * c[0] / -c[2], H / 2 - f * c[1] / -c[2], -c[2]])

    colour = np.zeros((H, W, 3), dtype=np.float32) + np.array([0.13, 0.13, 0.13], dtype=np.float32)
    depth = np.full((H, W), np.inf)
    light = np.array([-0.35, 0.75, -0.55])
    light /= np.linalg.norm(light)

    for material, tri in faces:
        pts = [v[vi] for vi, _, _ in tri]
        sp = [project(p) for p in pts]
        if any(s is None for s in sp):
            continue
        fn = np.cross(pts[1] - pts[0], pts[2] - pts[0])
        ln = np.linalg.norm(fn)
        if ln < 1e-9:
            continue
        fn /= ln
        shade = abs(fn @ light)
        if material == "__disc__":
            info, tex = {"kd": (0.30, 0.30, 0.32)}, None
        else:
            info = page.get(material, {"map": None, "kd": (0.8, 0.8, 0.8)})
            tex = None
            if info["map"]:
                path = os.path.join(folder, info["map"])
                if os.path.isfile(path):
                    tex = np.asarray(Image.open(path).convert("RGB"), dtype=np.float32) / 255.0
        tone = 0.55 + 0.45 * shade
        x0 = max(int(min(s[0] for s in sp)), 0)
        x1 = min(int(max(s[0] for s in sp)) + 1, W)
        y0 = max(int(min(s[1] for s in sp)), 0)
        y1 = min(int(max(s[1] for s in sp)) + 1, H)
        if x0 >= x1 or y0 >= y1:
            continue
        (ax, ay), (bx, by), (cx, cy) = [(s[0], s[1]) for s in sp]
        den = (by - cy) * (ax - cx) + (cx - bx) * (ay - cy)
        if abs(den) < 1e-9:
            continue
        X, Y = np.meshgrid(np.arange(x0, x1) + 0.5, np.arange(y0, y1) + 0.5)
        w0 = ((by - cy) * (X - cx) + (cx - bx) * (Y - cy)) / den
        w1 = ((cy - ay) * (X - cx) + (ax - cx) * (Y - cy)) / den
        w2 = 1 - w0 - w1
        inside = (w0 >= -1e-4) & (w1 >= -1e-4) & (w2 >= -1e-4)
        if not inside.any():
            continue
        z = w0 * sp[0][2] + w1 * sp[1][2] + w2 * sp[2][2]
        block = depth[y0:y1, x0:x1]
        win = inside & (z < block)
        if not win.any():
            continue
        if tex is not None:
            tu = [uvs[ti][0] if ti >= 0 else 0.0 for _, ti, _ in tri]
            tv = [1 - uvs[ti][1] if ti >= 0 else 0.0 for _, ti, _ in tri]
            u = w0 * tu[0] + w1 * tu[1] + w2 * tu[2]
            w = w0 * tv[0] + w1 * tv[1] + w2 * tv[2]
            px = np.clip((u % 1.0) * (tex.shape[1] - 1), 0, tex.shape[1] - 1).astype(int)
            py = np.clip((w % 1.0) * (tex.shape[0] - 1), 0, tex.shape[0] - 1).astype(int)
            base = tex[py, px]
        else:
            base = np.ones(X.shape + (3,), dtype=np.float32) * np.array(info["kd"], dtype=np.float32)
        block[win] = z[win]
        colour[y0:y1, x0:x1][win] = np.clip(base * tone * 1.1, 0, 1)[win]

    ground = project(np.array([0.0, 0.0, 0.0]))
    if ground is not None:
        row = int(round(ground[1]))
        if 0 <= row < H:
            colour[max(row - 1, 0):row + 2, :, :] = np.array([0.9, 0.2, 0.2])
    Image.fromarray((np.clip(colour, 0, 1) * 255).astype(np.uint8)).save(out)
    print("%s %s height=%.2f width=%.2f stance=%.2f disc=%.2f distance=%.2f sole_row=%s" %
          (folder, "OLD" if old else "NEW", height, width, stance, radius, distance,
           None if ground is None else round(ground[1])))


if __name__ == "__main__":
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    main(args[0], args[1], "--old" in sys.argv, "--side" in sys.argv)
