"""Fit a set of bounded *part group* transforms against original orthographic masks.

This is an authoring guide/verification aid, not mesh reconstruction. It
does not output a voxel hull; the Forge kernel still owns every surface.
Run forge_art_dump.gd first to export evaluated closed-shell coordinates.
Example: python tests/forge_art_guide.py ORIGINAL.png evaluated.json guide/
"""

import json
import sys
import warnings
from pathlib import Path

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFont

W, H = (760, 512) if "--fine" in sys.argv else (456, 308)
PPU = 142.222 * (W / 760)
CX, FY = W / 2, 448 * (W / 760)
RAW = 132
SRC = 1080
REF_W, REF_H = 5.12, 2.73
CROPS = [(158, 82, 634, 540), (820, 82, 1298, 540), (57, 652, 679, 991), (769, 652, 1391, 991)]
OPEN = Image.Resampling.NEAREST
ZERO = Image.new("L", (W, H))
G = {
    # subassembly: scale limits, translation limits, anchors where needed
    "nose": ((0.83, 0.83, 0.84), (1.17, 1.17, 1.16), (0.0, 0.13), ("min", None)),
    "lamp": ((1, 1, 0.85), (1, 1, 1.15), (0.0, 0.13), (None, None)),
    "console": ((0.9, 0.86, 0.92), (1.10, 1.14, 1.1), (0.12, 0.12), (None, None)),
    "steering": ((0.87, 0.78, 0.85), (1.19, 1.22, 1.17), (0.17, 0.13), (None, None)),
    "seat": ((0.85, 0.85, 0.85), (1.16, 1.2, 1.17), (0.16, 0.12), (None, None)),
    "tail": ((0.86, 0.8, 0.84), (1.16, 1.23, 1.16), (0.15, 0.16), (None, None)),
    "ballast": ((0.90, 0.82, 0.86), (1.12, 1.20, 1.16), (0.1, 0.14), (None, None)),
    "side_armor": ((0.88, 0.86, 0.84), (1.15, 1.16, 1.15), (0.18, 0.13), (None, None)),
    "intake": ((0.86, 0.90, 0.90), (1.14, 1.09, 1.09), (0.22, 0.15), (None, None)),
    "lower_guard": ((0.84, 0.85, 0.85), (1.16, 1.15, 1.16), (0.12, 0.12), (None, None)),
    "nozzle": ((0.88, 0.90, 0.90), (1.12, 1.10, 1.10), (0.0, 0.18), ("max", None)),
    "sleeve": ((0.90, 0.87, 0.87), (1.12, 1.13, 1.13), (0.15, 0.13), (None, None)),
    "chassis_details": ((0.88, 0.88, 0.86), (1.12, 1.16, 1.14), (0.12, 0.14), (None, None)),
    "cargo": ((0.8, 0.85, 0.85), (1.15, 1.17, 1.18), (0.16, 0.15), (None, None)),
    "canards": ((0.81, 0.80, 0.85), (1.15, 1.23, 1.18), (0.10, 0.12), (None, None)),
    "front_fins": ((0.86, 0.8, 0.86), (1.18, 1.2, 1.16), (0.12, 0.0), (None, "min")),
    "rear_fins": ((0.84, 0.8, 0.86), (1.19, 1.22, 1.17), (0.13, 0.14), (None, None)),
}
ROUND_CASES = {"intake", "nozzle", "sleeve"}


def group(n):
    p = n.split("__", 1)[-1]
    if n.startswith("Nose__"):
        return "lamp" if p.startswith(("Lamp", "Slot")) else "nose"
    if n.startswith("Controls__"):
        return "steering"
    if n.startswith("Seat__"):
        return "tail" if p in ["Tail", "Kamm", "RearLamp"] else "seat"
    if n.startswith("Markers__"):
        return "cargo"
    if n.startswith("Fins__"):
        return "canards" if p == "Shoulder" else "front_fins" if p == "FrontRunner" else "rear_fins"
    if n.startswith("Pod__"):
        if p.startswith(("Intake", "Vane", "Spinner", "FrontFlange")):
            return "intake"
        if p.startswith("Lower"):
            return "lower_guard"
        if p.startswith(("Rear", "Nozzle")) or p in [f"Rim{i}" for i in range(4, 9)]:
            return "nozzle"
        if p.startswith(("Central", "Sleeve", "Rim")):
            return "sleeve"
        return "chassis_details"
    if p in ["Spine", "Belly"]:
        return "ballast"
    if p == "Console" or p.startswith("Vent"):
        return "console"
    return "side_armor"


def read_target(im, i, crop):
    sub = im.crop(crop).convert("RGB")
    # Same threshold and framing convention as forge_compare_sheet.
    bg = Image.new("RGB", sub.size, sub.getpixel((0, 0)))
    mask = ImageChops.difference(sub, bg).convert("L").point(lambda x: 255 if x > 32 else 0)
    mask = mask.crop(mask.getbbox())
    span = REF_W if i >= 2 else REF_H
    ratio = (span * PPU) / (mask.width if i >= 2 else mask.height)
    mask = mask.resize((round(mask.width * ratio), round(mask.height * ratio)), Image.Resampling.LANCZOS)
    r = ZERO.copy()
    r.paste(mask, ((W - mask.width) // 2, round(FY) - mask.height))
    if i in (1, 3):
        r = r.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
    return r.point(lambda x: 255 if x >= 128 else 0)


def poly_canvas(shells, j):
    im = Image.new("L", (SRC, SRC))
    d = ImageDraw.Draw(im)
    for r in shells:
        pts = [(SRC / 2 + v[j] * RAW, SRC / 2 - v[1] * RAW) for v in r["v"]]
        for f in r["f"]:
            d.polygon([pts[i] for i in f], fill=255)
    return im


def ious(a, b, targets):
    masks = [a, a, b, b]
    ratios = []
    for z, t in zip(masks, targets):
        overlap = ImageChops.multiply(z, t).histogram()[255]
        union = ImageChops.lighter(z, t).histogram()[255]
        ratios.append(overlap / union)
    return np.asarray(ratios)


def objective(a, b, targets):
    v = ious(a, b, targets)
    return np.mean(v[2:]) * (0.76 if "--fine" in sys.argv else 0.61) + np.mean(v[:2]) * (
        0.24 if "--fine" in sys.argv else 0.39
    )


def highlight(out, a, b, targets):
    comp = Image.new("RGB", (W * 2, H + 61), "#1d212a")
    d = ImageDraw.Draw(comp)
    f = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 15)
    for i, (current, target, title) in enumerate([(a, targets[0], "FRONT"), (b, targets[2], "LEFT")]):
        c, t = np.asarray(current) > 0, np.asarray(target) > 0
        data = np.full((H, W, 3), [29, 33, 42], np.uint8)
        data[c & t] = [128, 140, 154]
        data[t & ~c] = [59, 215, 182]
        data[c & ~t] = [251, 125, 105]
        comp.paste(Image.fromarray(data), (i * W, 61))
        d.text((14 + i * W, 40), title, font=f, fill="#fff")
    d.text((14, 12), "REFERENCE CHECK  /  teal = missing, orange = excess, gray = overlap", font=f, fill="#fff")
    comp.save(out)


def guide(source, geometry, dest):
    dest.mkdir(exist_ok=True, parents=True)
    pixels = Image.open(source).convert("RGB")
    targets = [read_target(pixels, i, rect) for i, rect in enumerate(CROPS)]
    # Only use intersections as volume *guides*, never emitted geometry.
    common_front = ImageChops.multiply(targets[0], targets[1])
    common_side = ImageChops.multiply(targets[2], targets[3])
    windows = {}
    for y in [2.65, 2.50, 2.23, 1.93, 1.74, 1.55, 1.35, 1.15, 0.88, 0.64, 0.41, 0.19]:
        row = round(FY - y * PPU)

        def intervals(im):
            x = np.where(np.asarray(im)[row] > 0)[0]
            return [
                [round((a[0] - CX) / PPU, 3), round((a[-1] - CX + 1) / PPU, 3)]
                for a in np.split(x, np.where(np.diff(x) > 1)[0] + 1)
                if len(a)
            ]

        windows[str(y)] = {"X_side": intervals(common_side), "Z_front": intervals(common_front)}
    (dest / "silhouette-anchors.json").write_text(json.dumps(windows, indent=2))
    draw = Image.new("RGB", (W * 2, H), "#1d212a")
    for x, m in [(0, common_front), (W, common_side)]:
        draw.paste(Image.new("RGB", (W, H), (88, 224, 193)), (x, 0), m)
    draw.save(dest / "silhouette-guide.png")
    model = json.loads(geometry.read_text())
    shells = model["shells"]
    lo, hi = np.asarray(model["summary"]["min"]), np.asarray(model["summary"]["max"])
    length = hi[0] - lo[0]
    norm = REF_W / length
    mid = (hi + lo) / 2
    sides = {}
    vertices = {}
    src = {}
    for g in G:
        parts = [s for s in shells if group(s["name"]) == g]
        if not parts:
            continue
        src[g] = [poly_canvas(parts, 2), poly_canvas(parts, 0)]
        vs = np.concatenate([np.asarray(s["v"]) for s in parts])
        low, high = vs.min(0), vs.max(0)
        vertices[g] = (low, high)
        anchor = np.mean(vs, axis=0)
        anchor[2] = 0
        for axis, rule in enumerate(G[g][3]):
            if rule is not None:
                anchor[axis] = (lo if rule == "min" else hi)[axis]
        sides[g] = anchor

    def placed(g, p):
        anchor = sides[g]
        a = np.array(p[:3])
        delta = np.r_[p[3:], 0.0]
        ans = []
        for i, j in enumerate([2, 0]):
            off = (mid[j] - delta[j] - anchor[j]) / a[j] + anchor[j]
            ox = SRC / 2 + (off - CX / (PPU * norm * a[j])) * RAW
            oy = SRC / 2 - ((lo[1] - delta[1] - anchor[1] + FY / (PPU * norm)) / a[1] + anchor[1]) * RAW
            ans.append(
                src[g][i].transform(
                    (W, H),
                    Image.Transform.AFFINE,
                    (RAW / (PPU * norm * a[j]), 0, ox, 0, RAW / (PPU * norm * a[1]), oy),
                    resample=OPEN,
                )
            )
        return ans

    def aggregate(fields):
        u = ZERO.copy()
        v = ZERO.copy()
        for a, b in fields:
            u = ImageChops.lighter(a, u)
            v = ImageChops.lighter(b, v)
        return u, v

    selected = {g: np.asarray([1.0, 1.0, 1.0, 0.0, 0.0]) for g in sides}
    masks = {g: placed(g, p) for g, p in selected.items()}
    front, hull = aggregate(masks.values())
    start = ious(front, hull, targets)
    highlight(dest / "guide-before.png", front, hull, targets)
    print("diagnostic coarse baseline", start.round(4), flush=True)

    def cost(p):
        return float(np.sum((p[:3] - 1) ** 2) * 0.008 + np.sum(p[3:] ** 2) * 0.018)

    for step in (0.10, 0.062, 0.037, 0.020, 0.012):
        for g in sides:
            hold = aggregate([v for k, v in masks.items() if k != g])
            lower, upper, move, _ = G[g]
            score0 = objective(*aggregate([hold, masks[g]]), targets) - cost(selected[g])
            best = selected[g]
            bestmask = masks[g]
            for j in range(5):
                if g in ROUND_CASES and j == 2:
                    continue
                for direction in [-2, -1, 1, 2]:
                    p = selected[g].copy()
                    p[j] += step * direction
                    if g in ROUND_CASES and j == 1:
                        p[2] = p[1]
                    if any(p[k] < lower[k] - 1e-8 or p[k] > upper[k] + 1e-8 for k in range(3)) or any(
                        abs(p[3 + k]) > move[k] + 1e-8 for k in range(2)
                    ):
                        continue
                    aabb = np.asarray(vertices[g])
                    bb = (aabb - sides[g]) * p[:3] + sides[g] + np.r_[p[3:], 0]
                    if "--fine" in sys.argv and (np.max(np.abs(p[:3] - 1.0)) > 0.089 or np.max(np.abs(p[3:])) > 0.071):
                        continue
                    if bb[0, 0] < lo[0] - 1e-6 or bb[1, 0] > hi[0] + 1e-6 or bb[0, 1] < lo[1] - 1e-6:
                        continue
                    m = placed(g, p)
                    score = objective(*aggregate([hold, m]), targets) - cost(p)
                    if score > score0:
                        best = p
                        bestmask = m
                        score0 = score
            selected[g] = best
            masks[g] = bestmask
        print("diagnostic", step, ious(*aggregate(masks.values()), targets).round(4), flush=True)
    front, hull = aggregate(masks.values())
    highlight(dest / "guide-after.png", front, hull, targets)
    out = {}
    for group_, p in selected.items():
        out[group_] = {
            "pivot": sides[group_].round(5).tolist(),
            "scale": p[:3].round(5).tolist(),
            "delta": np.r_[p[3:], 0.0].round(5).tolist(),
        }
    (dest / "guidance.json").write_text(json.dumps(out, indent=2))
    return out


if __name__ == "__main__":
    warnings.filterwarnings("ignore", category=RuntimeWarning)
    guide(Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]))
