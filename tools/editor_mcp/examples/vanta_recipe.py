"""Design-source for a static decorative game model. Stdlib only.

All parts go through Forge's bounded solid authoring operations. No imported
mesh, simulation, inferred internal engineering, textures, or Blender API.
Coordinates are art units, not a mechanical specification.
"""

import json
from math import asin, atan2, cos, degrees, hypot, radians, sin
from pathlib import Path

out = []


def put(op, id, finish, **kw):
    out.append(dict(op=op, part=id, finish=finish, **kw))


def pair(id):
    out.append(dict(op="duplicate", part=id, mirror="z", **{"as": id + "_R"}))


def cube(id, at, size, finish="carbon", ch=0.27, rot=(0, 0, 0)):
    put("box", id, finish, at=at, size=size, chamfer=ch, rotate=rot)


def loft(id, sec, finish="carbon", ch=0.32):
    put("loft", id, finish, rings=sec, chamfer=ch)


def lathe(id, y, z, radial, finish="gunmetal", sides=48, bands=(), rot=(0, 0, 0), x=0):
    put("lathe", id, finish, radial=radial, sides=sides, bands=bands, at=[x, y, z], rotate=rot)


def cylinder(id, at, radius, length, finish="gunmetal", rot=(0, 0, 0), sides=24):
    put("cylinder", id, finish, at=at, radius=radius, length=length, rotate=rot, sides=sides)


def strut(id, a, b, radius, finish="gunmetal", sides=16):
    x, y, z = (j - i for i, j in zip(a, b))
    length = hypot(x, y, z)
    cylinder(
        id,
        [(i + j) / 2 for i, j in zip(a, b)],
        radius,
        length,
        finish,
        (0, degrees(atan2(-z, x)), degrees(asin(y / length))),
        sides,
    )


def plate(id, xy, z, depth, finish="carbon", sweep=(0, 0), rot=(0, 0, 0), pos=(0, 0)):
    area = sum(xy[i - 1][0] * y - xy[i - 1][1] * x for i, (x, y) in enumerate(xy))
    put("profile", id, finish, outline=xy if area > 0 else xy[::-1], depth=depth, sweep=sweep, rotate=rot, at=[*pos, z])


# Real front geometry first: broad dark assembled nose, not a bright hood decal.
loft(
    "Nose__Cowl",
    [
        [-2.56, 0.51, 0, 0.121, 0.267],
        [-2.34, 0.563, 0, 0.177, 0.394],
        [-1.63, 0.655, 0, 0.357, 0.493],
        [-1.12, 0.782, 0, 0.462, 0.476],
        [-0.93, 0.596, 0, 0.266, 0.386],
    ],
    "carbon",
    0.37,
)
loft(
    "Nose__UpperDeck",
    [
        [-2.54, 0.644, 0, 0.023, 0.191],
        [-2.12, 0.842, 0, 0.019, 0.244],
        [-1.13, 1.238, 0, 0.021, 0.258],
        [-1.026, 1.188, 0, 0.029, 0.239],
    ],
    "panel",
    0.29,
)
loft(
    "Nose__Underside",
    [
        [-2.523, 0.416, 0, 0.036, 0.221],
        [-2.17, 0.429, 0, 0.101, 0.335],
        [-1.5, 0.408, 0, 0.113, 0.402],
        [-0.93, 0.22, 0, 0.08, 0.35],
    ],
    "void",
    0.43,
)
cube("Nose__LampInset", (-2.569, 0.507, 0), (0.031, 0.125, 0.482), "void", 0.34)
cube("Nose__Lamp", (-2.592, 0.507, 0), (0.019, 0.072, 0.408), "whiteled", 0.17)
for i in range(2, 9):
    cube(f"Nose__Slot{i}", (-2.608, 0.507, (i - 5) * 0.039), (0.011, 0.082, 0.0045), "carbon", 0)
loft(
    "Body__Spine",
    [
        [-1.60, 0.135, 0, 0.143, 0.256],
        [-1.42, 0.106, 0, 0.282, 0.351],
        [-0.85, 0.252, 0, 0.379, 0.414],
        [0.46, 0.148, 0, 0.424, 0.422],
        [1.37, 0.425, 0, 0.192, 0.366],
        [1.92, 0.79, 0, 0.089, 0.274],
    ],
    "void",
)
loft(
    "Body__Console",
    [
        [-1.19, 0.808, 0, 0.213, 0.428],
        [-0.89, 0.789, 0, 0.215, 0.449],
        [-0.35, 0.722, 0, 0.199, 0.420],
        [0.224, 0.633, 0, 0.159, 0.334],
    ],
    "carbon",
    0.44,
)
loft(
    "Body__Belly",
    [
        [-1.66, -0.592, 0, 0.097, 0.251],
        [-1.28, -0.59, 0, 0.228, 0.371],
        [-0.17, -0.579, 0, 0.122, 0.383],
        [1.11, -0.615, 0, 0.116, 0.268],
        [1.59, -0.55, 0, 0.085, 0.239],
    ],
    "carbon",
    0.46,
)
plate(
    "Body__Cheek",
    [(-2.22, 0.412), (-1.62, 0.36), (-0.94, 0.478), (-1.05, 0.72), (-1.56, 0.744)],
    0.405,
    0.091,
    "panel",
    sweep=(0.04, -0.047),
)
pair("Body__Cheek")
plate("Body__VentBed", [(-0.894, 0.84), (-0.667, 0.464), (0.134, 0.325), (-0.043, 0.698)], 0.406, 0.056, "carbon")
pair("Body__VentBed")
plate("Body__Vent", [(-0.799, 0.774), (-0.623, 0.517), (0.009, 0.412), (-0.117, 0.66)], 0.439, 0.024, "void")
pair("Body__Vent")
for i in range(4):
    # [upper & lower ends trace the bezel inside the recess]
    x = -0.675 + i * 0.125
    strut(
        "Body__VentRib" + str(i),
        (x, 0.725 - i * 0.022, 0.454),
        (x + 0.109, 0.564 - i * 0.03, 0.454),
        0.009,
        "gunmetal",
        6,
    )
    pair("Body__VentRib" + str(i))
plate(
    "Body__ArmourKnee",
    [(-1.662, 0.399), (-1.064, 0.459), (-0.394, 0.166), (0.358, -0.294), (0.328, -0.494), (-0.214, -0.479)],
    0.437,
    0.097,
    "carbon",
    sweep=(0.027, -0.045),
)
pair("Body__ArmourKnee")
plate(
    "Body__ArmourRail",
    [(-0.13, 0.325), (0.337, 0.48), (1.274, 0.688), (1.681, 0.642), (1.295, 0.377), (0.588, 0.186), (0.281, 0.065)],
    0.371,
    0.092,
    "panel",
    sweep=(0.062, -0.03),
)
pair("Body__ArmourRail")
plate(
    "Body__Insulator",
    [(-0.198, -0.409), (0.335, -0.473), (1.059, -0.3), (1.332, 0.044), (0.813, 0.011)],
    0.396,
    0.041,
    "void",
)
pair("Body__Insulator")
for i, (x, y, z) in enumerate([
    (-1.62, 0.38, 0.462),
    (-0.544, 0.193, 0.489),
    (0.261, -0.37, 0.489),
    (0.321, 0.373, 0.423),
]):
    cylinder(f"Body__Rivet{i}", (x, y, z), 0.013, 0.014, "gunmetal", rot=(0, -90, 0), sides=8)
    pair(f"Body__Rivet{i}")

# Seat crest, upholstered rounded sections and narrow separate grabrail.
loft(
    "Seat__Pan",
    [
        [0.092, 0.585, 0, 0.103, 0.292],
        [0.52, 0.56, 0, 0.097, 0.329],
        [1.132, 0.64, 0, 0.088, 0.346],
        [1.554, 0.93, 0, 0.061, 0.325],
    ],
    "carbon",
    0.42,
)
loft(
    "Seat__Welt",
    [
        [0.15, 0.694, 0, 0.029, 0.254],
        [0.30, 0.678, 0, 0.033, 0.304],
        [0.91, 0.697, 0, 0.038, 0.315],
        [1.264, 0.754, 0, 0.055, 0.33],
        [1.591, 1.011, 0, 0.022, 0.315],
    ],
    "gunmetal",
    0.51,
)
loft(
    "Seat__Pad",
    [
        [0.151, 0.737, 0, 0.079, 0.245],
        [0.33, 0.765, 0, 0.122, 0.296],
        [0.896, 0.776, 0, 0.117, 0.308],
        [1.208, 0.804, 0, 0.096, 0.331],
        [1.385, 0.926, 0, 0.115, 0.328],
        [1.542, 1.092, 0, 0.096, 0.318],
    ],
    "leather",
    0.59,
)
loft(
    "Seat__Tail",
    [
        [1.378, 0.813, 0, 0.17, 0.343],
        [1.563, 0.969, 0, 0.212, 0.378],
        [1.987, 0.901, 0, 0.188, 0.321],
        [2.438, 0.885, 0, 0.091, 0.262],
        [2.533, 0.874, 0, 0.039, 0.224],
    ],
    "carbon",
    0.29,
)
loft(
    "Seat__Kamm",
    [[1.55, 0.819, 0, 0.046, 0.337], [1.76, 0.777, 0, 0.07, 0.327], [2.491, 0.804, 0, 0.051, 0.248]],
    "void",
    0.40,
)
cube("Seat__RearLamp", (2.506, 0.828, 0), (0.049, 0.044, 0.474), "redled", 0.25, (0, 0, 18))

# Round external housing and deep cosmetic pockets. Coordinates are for shape only.
# Pull the mouth back against the body in side view without flattening the recess.
intake_start = len(out)
lathe(
    "Pod__IntakeCowl",
    -0.24,
    0,
    [[-1.8, 0.385], [-2.071, 0.414], [-2.097, 0.448], [-2.065, 0.48], [-1.86, 0.513], [-1.6, 0.506], [-1.43, 0.466]],
    "void",
    56,
    ["void", "carbon", "satin", "gunmetal", "carbon", "gunmetal"],
)
lathe(
    "Pod__FrontFlange",
    -0.24,
    0,
    [[-1.75, 0.471], [-1.725, 0.519], [-1.664, 0.518], [-1.623, 0.482]],
    "gunmetal",
    56,
    ["gunmetal", "panel", "gunmetal"],
)
for i in range(16):
    a = i * 360 / 16
    cube(
        f"Pod__Vane{i:02}",
        (-1.947, -0.24 + 0.274 * cos(radians(a)), 0.276 * sin(radians(a))),
        (0.074, 0.249, 0.046),
        "soot",
        0.16,
        (a, 23, 0),
    )
lathe(
    "Pod__Spinner",
    -0.24,
    0,
    [[-2.024, 0.03], [-2.003, 0.081], [-1.965, 0.13], [-1.886, 0.149], [-1.763, 0.156]],
    "carbon",
    40,
)
for intake_piece in out[intake_start:]:
    intake_piece["at"] = list(intake_piece["at"])
    intake_piece["at"][0] += 0.18
lathe(
    "Pod__CentralSleeve",
    -0.13,
    0,
    [[-1.48, 0.401], [-0.84, 0.463], [-0.27, 0.44], [0.15, 0.378], [0.74, 0.376], [1.01, 0.422], [1.13, 0.462]],
    "void",
    48,
    ["carbon", "carbon", "void", "void", "gunmetal", "gunmetal"],
)
lathe(
    "Pod__RearBarrel",
    -0.14,
    0,
    [
        [0.87, 0.443],
        [1.018, 0.482],
        [1.39, 0.474],
        [1.591, 0.455],
        [1.66, 0.473],
        [1.843, 0.48],
        [1.943, 0.452],
        [2.05, 0.462],
    ],
    "gunmetal",
    56,
    ["satin", "gunmetal", "gunmetal", "satin", "gunmetal", "panel", "carbon"],
)
lathe(
    "Pod__NozzleLip",
    -0.14,
    0,
    [
        [1.94, 0.439],
        [2.011, 0.477],
        [2.212, 0.47],
        [2.503, 0.406],
        [2.568, 0.363],
        [2.542, 0.324],
        [2.335, 0.309],
        [2.153, 0.253],
        [2.018, 0.225],
    ],
    "soot",
    64,
    ["gunmetal", "carbon", "gunmetal", "panel", "satin", "gunmetal", "carbon", "void"],
)
for i, (x, length, r, mat) in enumerate([
    (0.58, 0.033, 0.407, "satin"),
    (0.672, 0.025, 0.415, "gunmetal"),
    (0.77, 0.035, 0.419, "gunmetal"),
    (0.887, 0.027, 0.46, "satin"),
    (1.438, 0.022, 0.478, "satin"),
    (1.624, 0.016, 0.481, "void"),
    (1.688, 0.03, 0.497, "gunmetal"),
    (1.887, 0.033, 0.498, "gunmetal"),
    (1.981, 0.032, 0.483, "satin"),
]):
    cylinder(f"Pod__Rim{i}", (x, -0.14, 0), r, length, mat, sides=48)
for i in [-2, -1, 0, 1, 2]:
    a = radians(i * 17)
    cylinder(
        f"Pod__SleeveRib{i + 2}", (0.436, -0.14 + 0.402 * sin(a), 0.402 * cos(a)), 0.014, 0.75, "gunmetal", sides=8
    )
    pair(f"Pod__SleeveRib{i + 2}")
for n, a, b, r in [
    ("Stay", (-1.45, 0.285, 0.42), (-1.219, -0.34, 0.54), 0.052),
    ("ReturnPipe", (-0.446, -0.602, 0.446), (0.561, -0.593, 0.433), 0.038),
    ("PipeBend", (0.56, -0.593, 0.433), (0.813, -0.436, 0.43), 0.038),
]:
    strut("Pod__" + n, a, b, r)
    pair("Pod__" + n)

# Side marker blocks with four opaque reflectors (no holes or functional innards).
loft(
    "Markers__Housing",
    [
        [-1.705, -0.191, 0.605, 0.199, 0.184],
        [-1.64, -0.19, 0.618, 0.241, 0.193],
        [-0.77, -0.19, 0.618, 0.222, 0.194],
        [-0.616, -0.19, 0.579, 0.172, 0.158],
    ],
    "carbon",
    0.33,
)
pair("Markers__Housing")
cube("Markers__DarkBezel", (-1.726, -0.191, 0.617), (0.046, 0.391, 0.345), "void", 0.23)
pair("Markers__DarkBezel")
for i, (y, z) in enumerate([(-0.095, 0.541), (-0.095, 0.694), (-0.281, 0.541), (-0.281, 0.694)]):
    lathe(
        f"Markers__Reflector{i}",
        y,
        z,
        [[0, 0.028], [0.011, 0.057], [0.032, 0.062], [0.05, 0.054]],
        "reflector",
        24,
        rot=(0, 180, 0),
        x=-1.718,
    )
    pair(f"Markers__Reflector{i}")
cube("Markers__Rib", (-1.235, -0.183, 0.818), (0.771, 0.062, 0.014), "panel", 0.17)
pair("Markers__Rib")

# Four swept, asymmetric vanes; front pair sits lower and ahead. Thin side tabs.
loft(
    "Fins__Shoulder",
    [
        [-1.932, 0.332, 0.402, 0.027, 0.053],
        [-1.528, 0.291, 0.536, 0.095, 0.145],
        [-1.24, 0.256, 0.638, 0.037, 0.223],
        [-0.977, 0.253, 0.588, 0.021, 0.159],
    ],
    "carbon",
    0.21,
)
pair("Fins__Shoulder")
# Build profile in x/y and swing around X: broad planform and bounded taper, not blocks.
plate(
    "Fins__FrontRunner",
    [(-2.106, -1.69), (-1.871, -1.61), (-0.706, -0.794), (-0.518, -0.575), (-0.817, -0.539), (-1.912, -1.071)],
    0,
    0.094,
    "carbon",
    rot=(56, 0, 0),
    pos=(0, -0.286),
)
# Adjust origin and sweep to place broad thin runners laterally outside the pod.
# Positive local y maps to positive z; this authored profile flares to negative z.
pair("Fins__FrontRunner")
plate(
    "Fins__RearRunner",
    [(1.018, -0.537), (1.378, -0.55), (2.23, -1.326), (1.955, -1.302), (0.987, -0.927), (0.777, -0.739)],
    0.0,
    0.075,
    "carbon",
    rot=(56, 0, 0),
    pos=(0, -0.286),
)
pair("Fins__RearRunner")

# Tubular steering assembly; four visible fastenings and slim drop levers.
strut("Controls__Stem", (-1.08, 1.048, 0.104), (-0.894, 1.42, 0.175), 0.043, "gunmetal")
pair("Controls__Stem")
strut("Controls__Bar", (-0.961, 1.433, 0.155), (-0.818, 1.503, 0.421), 0.038, "carbon")
pair("Controls__Bar")
strut("Controls__Grip", (-0.836, 1.467, 0.421), (-0.69, 1.357, 1.037), 0.063, "leather", 24)
pair("Controls__Grip")
strut("Controls__Lever", (-0.787, 1.415, 0.454), (-0.683, 1.257, 0.978), 0.017, "gunmetal", 10)
pair("Controls__Lever")
cube("Controls__Clamp", (-0.832, 1.485, 0.403), (0.139, 0.12, 0.174), "carbon", 0.23, (0, 12, 9))
pair("Controls__Clamp")
cube("Controls__Instrument", (-0.995, 1.415, 0), (0.188, 0.132, 0.341), "void", 0.30, (0, 0, 31))
cube("Controls__Glass", (-0.939, 1.472, 0), (0.129, 0.034, 0.26), "panel", 0.25, (0, 0, 31))


def align_observed_features(ops):
    """Adjust closed parts at reference landmarks; do not generate contour cards."""
    nose_shift = 0.09
    tail_shift = 0.08
    barrel_shift = 0.13
    neck_adjust = -0.067
    # Tool coordinates are X length, Y height, Z width.
    for op in ops:
        id = op["part"]
        if "at" in op:
            op["at"] = list(op["at"])
        if id == "Nose__Cowl":
            for j, r in enumerate(op["rings"]):
                r[1] += nose_shift
                r[4] += 0.043 if j else 0.022
        elif id == "Body__Belly":
            for r in op["rings"]:
                r[1] += 0.058
        elif id == "Body__Spine":
            for j, r in enumerate(op["rings"][:2]):
                r[1] += 0.124
                r[3] *= 0.76
        elif id == "Pod__Stay" and "at" in op:
            op["at"][1] += 0.053
            op["at"][2] += 0.076
        elif id == "Nose__Underside":
            for j, r in enumerate(op["rings"]):
                r[1] += nose_shift + (0.027 if j < 2 else -0.02)
        elif id in ["Nose__UpperDeck", "Body__Console"]:
            for r in op["rings"]:
                r[1] += nose_shift
        elif id.startswith("Nose__") and "at" in op and op["op"] != "duplicate":
            op["at"][1] += nose_shift
        elif id in ["Seat__Tail", "Seat__Kamm", "Seat__Pan", "Seat__Welt", "Seat__Pad"]:
            for r in op["rings"]:
                r[1] += tail_shift
        elif id == "Seat__RearLamp" and "at" in op:
            op["at"][1] += tail_shift
        elif id == "Fins__Shoulder" and op["op"] == "loft":
            for r in op["rings"]:
                r[1] += 0.223
                r[4] += 0.021
        elif id.startswith("Controls__") and "at" in op:
            op["at"][1] += neck_adjust
        elif id.startswith(("Pod__Intake", "Pod__Vane", "Pod__Spinner")) and "at" in op:
            op["at"][0] += 0.248
        elif id.startswith(("Pod__Rear", "Pod__Nozzle", "Pod__Rim", "Pod__SleeveRib")) and "at" in op:
            op["at"][1] += barrel_shift
        elif id == "Pod__CentralSleeve":
            # Make the seat-side gap and rear sleeve read separately.
            op["radial"] = [[x, r - (0.025 if 0.01 < x < 0.92 else 0)] for x, r in op["radial"]]
        elif id == "Fins__RearRunner" and "at" in op:
            op["at"][1] += 0.015
        elif id == "Markers__Housing" and op["op"] == "loft":
            for r in op["rings"]:
                r[1] -= 0.032
                r[3] += 0.023
                r[4] += 0.025
        elif id.startswith("Markers__") and "at" in op:
            op["at"][1] -= 0.032
    # Sculpted lower intake guard, seen below the ring in both end views.
    ops.append({
        "op": "loft",
        "part": "Pod__LowerGuard",
        "finish": "carbon",
        "chamfer": 0.45,
        "rings": [
            [-1.742, -0.742, 0, 0.068, 0.229],
            [-1.514, -0.855, 0, 0.173, 0.185],
            [-1.115, -0.819, 0, 0.137, 0.22],
            [-0.91, -0.69, 0, 0.084, 0.269],
        ],
    })
    ops.append({
        "op": "box",
        "part": "Pod__LowerInset",
        "finish": "soot",
        "chamfer": 0.28,
        "at": [-1.742, -0.752, 0],
        "size": [0.024, 0.12, 0.217],
        "rotate": [0, 0, -12],
    })
    ops.append({
        "op": "loft",
        "part": "Pod__BraceCollar",
        "finish": "carbon",
        "chamfer": 0.33,
        "rings": [
            [-1.684, 0.219, 0.46, 0.042, 0.063],
            [-1.573, 0.126, 0.52, 0.094, 0.064],
            [-1.392, -0.028, 0.544, 0.070, 0.048],
        ],
    })
    ops.append({"op": "duplicate", "part": "Pod__BraceCollar", "mirror": "z", "as": "Pod__BraceCollar_R"})
    return ops


def author_non_destructively(ops):
    overrides = [
        {
            "op": "material",
            "part": "PanelCoat",
            "params": {"type": "PBR", "color": "353638", "metallic": 0.26, "roughness": 0.51},
        },
        {
            "op": "material",
            "part": "OxideBrush",
            "params": {
                "type": "Brushed",
                "color": "484640",
                "metallic": 0.63,
                "roughness": 0.38,
                "grain": 0.63,
                "grain_scale": 101,
            },
        },
    ]
    curve = {"panel": "PanelCoat", "gunmetal": "OxideBrush"}
    built = []
    for op in ops:
        if op["part"] == "Pod__Rim3":
            continue
        if op["op"] == "duplicate" and op.get("mirror") == "z":
            built.append({
                "op": "modifiers",
                "part": op["part"],
                "stack": [{"kind": "Mirror", "axis": "z", "pivot": 0}],
            })
            continue
        if op["part"].startswith("Nose__Slot") and op["part"] != "Nose__Slot2":
            continue
        if op.get("finish") in curve:
            op["finish"] = curve[op["finish"]]
        if "bands" in op:
            op["bands"] = [curve.get(f, f) for f in op["bands"]]
        built.append(op)
        if op["part"] == "Nose__Slot2":
            built.append({
                "op": "modifiers",
                "part": op["part"],
                "stack": [{"kind": "Array", "count": 7, "offset": [0, 0, 0.039]}],
            })
    return overrides + built


def round_tree(x):
    if isinstance(x, dict):
        return {k: round_tree(v) for k, v in x.items()}
    if isinstance(x, (tuple, list)):
        return [round_tree(v) for v in x]
    return round(x, 6) if isinstance(x, float) else x


if __name__ == "__main__":
    out = author_non_destructively(align_observed_features(out))
    assert len(out) <= 128, len(out)
    Path(__file__).with_name("vanta.json").write_text(
        "[\n" + ",\n".join("  " + json.dumps(round_tree(op), separators=(",", ":")) for op in out) + "\n]\n"
    )
    print(len(out), "Forge operations")
