"""Refit the existing editable Vanta. No Blender/GLB geometry is read.

Input: Forge operation recipe and a bounded transform table informed by the
measured four-view intersections. Output: plain Forge operation batches.
The second batch preserves source parts, their modifiers and finish slots.
"""

import json
from math import hypot
from pathlib import Path

DIR = Path(__file__).resolve().parent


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


def op(kind, part, **kw):
    return {"op": kind, "part": part, **kw}


def box(id, at, size, finish, ch=0.17, rot=(0, 0, 0)):
    return op("box", id, at=at, size=size, finish=finish, chamfer=ch, rotate=rot)


def mirror(id):
    return op("modifiers", id, stack=[{"kind": "Mirror", "axis": "z"}])


def transformed(p, opdata):
    return [
        opdata["pivot"][i] + (p[i] - opdata["pivot"][i]) * opdata["scale"][i] + opdata["delta"][i] for i in range(3)
    ]


def derive(base, table):
    sculpt = []
    groups = {}
    for step in base:
        id = step["part"]
        if step["op"] in {"box", "cylinder", "loft", "profile", "lathe"}:
            adj = table[group(id)]
            groups[id] = adj
            if adj["scale"] != [1, 1, 1] or adj["delta"] != [0, 0, 0]:
                sculpt.append(op("transform", id, **adj))
        elif step["op"] == "modifiers":
            adj = groups[id]
            a = []
            changed = False
            for mod in step["stack"]:
                if mod["kind"] == "Array":
                    m = {**mod, "offset": [adj["scale"][i] * mod["offset"][i] for i in range(3)]}
                    changed |= m != mod
                    a.append(m)
                else:
                    # All accepted fits preserve the original Z=0 mirror plane.
                    assert mod["axis"] == "z" and adj["pivot"][2] == adj["delta"][2] == 0
                    a.append(mod)
            if changed:
                sculpt.append(op("modifiers", id, stack=a))
    return sculpt


def details():
    out = [
        op("material", "SatinBlack", params={"type": "PBR", "color": "242529", "metallic": 0.29, "roughness": 0.53}),
        op(
            "material",
            "CeramicDark",
            params={
                "type": "Brushed",
                "color": "2c2d2e",
                "metallic": 0.40,
                "roughness": 0.54,
                "grain": 0.31,
                "grain_scale": 138,
            },
        ),
        op("material", "Crevice", params={"type": "PBR", "color": "050506", "metallic": 0.0, "roughness": 0.96}),
        op(
            "material",
            "Upholstery",
            params={
                "type": "Brushed",
                "color": "202020",
                "metallic": 0.0,
                "roughness": 0.85,
                "grain": 0.30,
                "grain_scale": 155,
            },
        ),
        op("finish", "Nose__Cowl", finish="CeramicDark"),
        op("finish", "Body__ArmourKnee", finish="SatinBlack"),
        op("finish", "Seat__Pad", finish="Upholstery"),
        op("finish", "Body__Vent", finish="Crevice"),
    ]
    # Contoured paired cheek returns cover the rectangular hole under the
    # fairing. Deliberate negative space remains directly at the intake mouth
    # and above the folded outboard plate, unlike filling the whole volume.
    xy = [[-1.807, 0.348], [-1.316, 0.362], [-1.178, 0.224], [-1.267, 0.039], [-1.469, 0.076], [-1.641, 0.192]]
    xy = sorted_outline(xy)
    out += [
        op(
            "profile",
            "Nose__FoldedReturn",
            outline=xy,
            depth=0.083,
            sweep=[0.018, -0.042],
            at=[0, 0, 0.402],
            finish="SatinBlack",
        ),
        mirror("Nose__FoldedReturn"),
    ]
    out += [
        op(
            "loft",
            "Nose__InletBrow",
            rings=[
                [-1.777, 0.306, 0, 0.035, 0.275],
                [-1.595, 0.243, 0, 0.074, 0.308],
                [-1.371, 0.175, 0, 0.076, 0.259],
            ],
            chamfer=0.48,
            finish="Crevice",
        )
    ]
    # Bezel and rib contrast follow the existing side vent plane. Real depth,
    # narrow seams and small louvres; not painted flat rectangles.
    for i, coords in enumerate([
        [(-0.833, 0.798, 0.487), (-0.132, 0.684, 0.463)],
        [(-0.721, 0.548, 0.485), (-0.024, 0.428, 0.471)],
    ]):
        a, b = coords
        mid = [(x + y) * 0.5 for x, y in zip(a, b)]
        length = hypot(*(y - x for x, y in zip(a, b)))
        id = f"Body__VentLip{i}"
        # Low metal strip placed against the raised bezel edge.
        out.extend([box(id, mid, (length, 0.014, 0.017), "OxideBrush", rot=(0, 1.8, -9.6)), mirror(id)])
    out.extend([
        box("Body__VentCell", (-0.699, 0.706, 0.468), (0.048, 0.011, 0.014), "OxideBrush", 0.28, (0, 0, -12)),
        op(
            "modifiers",
            "Body__VentCell",
            stack=[
                {"kind": "Mirror", "axis": "z"},
                {"kind": "Array", "count": 6, "offset": [0.076, -0.013, 0]},
                {"kind": "Array", "count": 3, "offset": [0.022, -0.042, 0]},
            ],
        ),
        box("Seat__NeedleLine", (0.734, 0.750, 0.312), (0.79, 0.013, 0.012), "SatinBlack", 0.26, (0, 1.6, 2.1)),
        mirror("Seat__NeedleLine"),
    ])
    # The outer nozzle collar uses slender repeating grooves; the inner
    # cavity still has the original inward walls and a dark back cap.
    for i, (x, r, span) in enumerate([(1.528, 0.455, 0.018), (1.602, 0.468, 0.011), (1.871, 0.476, 0.014)]):
        id = f"Pod__FineCollar{i}"
        out.append(op("cylinder", id, at=[x, 0.01, 0], radius=r, length=span, sides=48, finish="SatinBlack"))
    return out


def sorted_outline(xy):
    area = sum(xy[i - 1][0] * p[1] - xy[i - 1][1] * p[0] for i, p in enumerate(xy))
    return xy if area > 0 else list(reversed(xy))


def final_apertures(build):
    # The silhouette fit moves the intake against the central sleeve. Pull
    # the sleeve cap behind the visible blade faces; keep the outer lip in
    # place. Move the lower cosmetic insert behind the mouth. The
    # rear barrel ends behind the NozzleLip recess instead of filling it.
    edits = []
    for q in build:
        n = q["part"]
        if q["op"] != "box" or not n.startswith("Pod__Vane"):
            continue
        edits.append(op("transform", n, delta=[-0.125, 0, 0]))
    edits += [
        op("transform", "Pod__CentralSleeve", pivot=[1.122, 0, 0], scale=[0.89, 1, 1]),
        op("transform", "Body__Belly", pivot=[1.636, 0, 0], scale=[0.93, 1, 1]),
        op("transform", "Pod__Spinner", pivot=[0, -0.368, 0], scale=[1, 0.76, 0.76], delta=[-0.080, 0, 0]),
        op("transform", "Pod__LowerInset", delta=[0.194, 0, 0]),
        op("transform", "Pod__RearBarrel", pivot=[0.87, 0, 0], scale=[0.87, 1, 1]),
        op("finish", "Pod__NozzleLip", face=1, finish="Crevice"),
        # The measured side silhouette extends the grip/levers aft by about
        # one third of a unit. Change X only, so the end views stay framed.
        op("transform", "Controls__Grip", pivot=[-0.874, 0, 0], scale=[1.93, 1, 1]),
        op("transform", "Controls__Lever", pivot=[-0.78, 0, 0], scale=[1.95, 1, 1], delta=[0.067, 0, 0]),
    ]
    return edits


if __name__ == "__main__":
    base = json.loads((DIR / "vanta.json").read_text())
    table = json.loads((DIR / "vanta_fit_anchors.json").read_text())
    detail = details()
    fine = json.loads((DIR / "vanta_fit_fine.json").read_text())
    passes = [base, derive(base, table), detail, derive(base + detail, fine) + final_apertures(base)]
    assert all(len(p) <= 128 for p in passes)
    (DIR / "vanta_fit_batches.json").write_text(json.dumps({"batches": passes}, separators=(",", ":")) + "\n")
    print("Forge batch lengths:", [len(b) for b in passes])
