"""CINDER // build an editable hard-surface study entirely from Forge operations.

All dimensions are art-grid units. X,Y reference the hand-read side view of
the supplied concept; +Z is the near side. No imported mesh or reference file
is required. All details are static decoration; no simulated components.
"""

from pathlib import Path
import json
from math import asin, atan2, cos, degrees, dist, pi, sin

S = 120
ops = []
ids = set()
M = {"kind": "Mirror", "axis": "z"}


def pt(x, y, z=0):
    return [(x - 368) / S, (986 - y) / S, z / S]


def op(action, name, **more):
    ops.append({"op": action, "part": name, **more})


def material(name, color, m=0.25, r=0.48, kind="PBR", strength=0.24, scale=88):
    op(
        "material",
        name,
        params=dict(type=kind, color=color, metallic=m, roughness=r, grain=strength, grain_scale=scale),
    )


def array(n, x=0, y=0, z=0):
    return {"kind": "Array", "count": n, "offset": [x / S, -y / S, z / S]}


def polar(n, x, y):
    return {"kind": "Polar", "axis": "x", "count": n, "origin": pt(x, y)}


def build(kind, name, mat="carbon", mirror=False, stack=(), angle=0, weighted=False, uv=1, roll=0, edge=None, **kw):
    assert name not in ids, name
    ids.add(name)
    op(kind, name, finish=mat, **kw)
    if roll:
        attrs = {"finish": edge} if edge else {}
        op("round", name, face=1, width=roll / S, segments=3, **attrs)
    if angle or uv != 1:
        op("shade", name, angle=angle, weighted=weighted, uv_scale=uv)
    if mirror or stack:
        op("modifiers", name, stack=list(stack) + ([M] if mirror else []))
    return name


def plate(name, coords, z, depth, mat="carbon", shift=(0, 0), pair=True, **kw):
    points = [pt(u, v)[:2] for u, v in coords]
    if sum(points[i - 1][0] * p[1] - points[i - 1][1] * p[0] for i, p in enumerate(points)) < 0:
        points.reverse()
    return build(
        "profile",
        name,
        mat,
        mirror=pair,
        outline=points,
        at=[0, 0, z / S],
        depth=depth / S,
        sweep=[shift[0] / S, -shift[1] / S],
        **kw,
    )


def box(name, at, dims, mat, ch=0.19, pair=False, rot=(0, 0, 0), **kw):
    return build(
        "box", name, mat, mirror=pair, size=[a / S for a in dims], at=pt(*at), chamfer=ch, rotate=rot, **kw
    )


def shell(name, stations, mat="carbon", ch=0.35, sides=None, pair=False, **kw):
    rings = []
    for x, top, bottom, half, *z in stations:
        rings.append([*pt(x, (top + bottom) / 2, z[0] if z else 0), (bottom - top) / (2 * S), half / S])
    props = {"sides": sides} if sides else {"chamfer": ch}
    return build("loft", name, mat, mirror=pair, rings=rings, **props, **kw)


def turn(name, x, y, profile, mat, *, z=0, n=32, front=False, bands=(), pair=False, rot=None, angle=41, **kw):
    return build(
        "lathe",
        name,
        mat,
        mirror=pair,
        radial=[[u / S, r / S] for u, r in profile],
        at=pt(x, y, z),
        sides=n,
        rotate=rot or [0, 180 if front else 0, 0],
        bands=bands,
        angle=angle,
        **kw,
    )


def tube(name, coords, mat="carbon", pair=True, n=12, steps=3, **kw):
    return build(
        "tube",
        name,
        mat,
        mirror=pair,
        path=[[*pt(x, y, z), r / S] for x, y, z, r in coords],
        sides=n,
        steps=steps,
        **kw,
    )


def line(name, a, b, r, mat, **kw):
    return tube(name, [(*a, r), (*b, r)], mat, steps=1, **kw)


def tilt(a, b):
    v = [n - m for m, n in zip(a, b)]
    return [0, -degrees(atan2(v[2], v[0])), degrees(asin(-v[1] / dist(a, b)))]


def socket(name, x, y, z, r=2.2, **kw):
    return turn(
        name,
        x,
        y,
        [[0, r], [0.65, r], [0.91, r * 0.74], [0.91, r * 0.48], [0.6, r * 0.44]],
        "Recess",
        z=z,
        n=8,
        pair=True,
        rot=[0, -90, 0],
        bands=["Shadow", "Edge", "Worn", "Shadow"],
        angle=0,
        **kw,
    )


def pair_pin(name, x, y, z, width, height, **kw):
    return turn(
        name,
        x,
        y,
        [
            [0, width],
            [height * 0.7, width],
            [height, width * 0.8],
            [height, width * 0.35],
            [height * 0.8, width * 0.3],
        ],
        "Recess",
        z=z,
        n=10,
        pair=True,
        rot=[0, -90, 0],
        bands=["Worn", "Nickel", "Worn", "Recess"],
        angle=0,
        **kw,
    )


# The illuminated and polished materials are local, not supplied by an HDRI.
material("Shadow", "121213", 0.81, 0.59)
material("Recess", "080809", 0.96, 0.89)
material("Graphite", "282728", 0.55, 0.69, "Enamel", 0.067, 57)
material("Flank", "413e3f", 0.37, 0.68, "Enamel", 0.048, 63)
material("Topcoat", "4e4b4d", 0.40, 0.56, "Enamel", 0.055, 49)
material("Edge", "5e5a56", 0.48, 0.46)
material("Worn", "655f5a", 0.52, 0.64, "Alloy", 0.045, 102)
material("Nickel", "887e74", 0.58, 0.63, "Alloy", 0.042, 96)
material("Smoked", "514c49", 0.54, 0.59, "Alloy", 0.07, 71)
material("Glint", "a89e91", 0.80, 0.28)
material("Heat", "322922", 0.66, 0.59)
material("Seam", "282320", 0.35, 0.86)
material("SeatSkin", "353233", 0.16, 0.89, "Hide", 0.15, 211)
material("Tread", "211f1e", 0.23, 0.81, "Knurl", 0.12, 207)
material("Gasket", "191818", 0.05, 0.80)
material("Ruby", "8e2821", 0.29, 0.29)
material("Ivory", "999082", 0.12, 0.49)
material("Hub", "252323", 0.58, 0.56)
material("Bore", "201a15", 0.88, 0.84)
material("Pewter", "776854", 0.58, 0.37)
material("Coal", "111112", 0.21, 0.68)
material("Spar", "373233", 0.47, 0.38)
material("Glaze", "23262a", 0.68, 0.22)
material("Auburn", "5d271c", 0.15, 0.42)


# Forward shell: a narrow lighting recess, sloped brow and angular side cheeks.
def rails(name, data, mat, strips, angle=0, **kw):
    sections = []
    for x, points in data:
        sections.append({"x": (x - 368) / S, "yz": [[(986 - y) / S, z / S] for y, z in points]})
    return build("rails", name, mat, sections=sections, strips=strips, angle=angle, **kw)


def hood(name, rings, mat, colors):
    sections = []
    for x, top, y1, y2, bottom, half, deck in rings:
        side = [(top, deck), (y1, half), (y2, 0.977 * half), (bottom, 0.71 * half)]
        sections.append((x, side + [(y, -z) for y, z in side[::-1]]))
    return rails(name, sections, mat, [*colors[:3], colors[3], *colors[2::-1], colors[4]], 16)


hood(
    "Cowl__Shell",
    [
        (66, 753, 759, 774, 779, 29, 21),
        (101, 733, 756, 776, 781, 39, 26),
        (164, 702, 744, 780, 796, 50, 27),
        (198, 689, 738, 783, 799, 56, 30),
        (229, 681, 731, 780, 798, 56, 30),
        (239, 686, 727, 777, 797, 55, 29),
    ],
    "Graphite",
    ["Flank", "Graphite", "Shadow", "Shadow", "Topcoat"],
)
# Edge seams follow the actual rails rather than crossing the skin.
tube(
    "Cowl__Sill",
    [(69, 759, 30, 0.77), (101, 756, 39, 0.8), (164, 744, 50, 0.92), (198, 738, 56, 0.98), (229, 731, 56, 0.95)],
    "Spar",
    n=6,
    steps=1,
)
tube(
    "Cowl__Crease",
    [
        (66, 753, 21, 0.66),
        (101, 733, 26, 0.76),
        (164, 702, 27, 0.76),
        (198, 689, 30, 0.74),
        (229, 681, 30, 0.74),
        (239, 686, 29, 0.7),
    ],
    "Edge",
    n=6,
    steps=1,
)
shell(
    "Cowl__LampHousing",
    [(61, 755, 762, 25), (68, 756, 780, 31), (81, 751, 780, 33), (104, 764, 781, 28)],
    "Shadow",
    0.31,
)
shell("Cowl__Lamp", [(61.1, 762, 765, 21.5), (65.5, 762, 774, 22.4), (73, 762, 774, 22)], "whiteled", 0.15)
box("Cowl__Diffuser", (63.2, 768, -19.2), (1.6, 12.5, 0.95), "Worn", rot=[0, 0, 20], stack=[array(11, z=3.84)])
plate(
    "Cowl__Cheek",
    [(186, 750), (288, 722), (302, 725), (350, 792), (315, 810), (194, 796)],
    50,
    14,
    "Graphite",
    shift=(7, 2),
    roll=1.28,
    edge="Spar",
    angle=42,
)
plate("Cowl__Cutline", [(201, 741), (295, 721), (302, 724), (200, 746)], 56.6, 3.8, "Spar", roll=0.82, angle=46)
plate(
    "Cowl__BrowTrim",
    [(216, 737), (236, 712), (261, 713), (284, 722)],
    47.9,
    8.0,
    "Graphite",
    roll=0.55,
    angle=46,
    edge="Spar",
)
shell(
    "Cowl__Neck",
    [(222, 700, 754, 40), (240, 700, 776, 43), (263, 705, 774, 49), (298, 713, 766, 47)],
    "Graphite",
    0.33,
)


def wing(name, stations, mat="Flank", bevel=0.22):
    rings = []
    for z, lo, hi, top, bot in stations:
        rings.append([
            z / S,
            (986 - (top + bot) * 0.5) / S,
            (368 - (lo + hi) * 0.5) / S,
            (bot - top) / (2 * S),
            (hi - lo) / (2 * S),
        ])
    return build("loft", name, mat, mirror=True, rings=rings, chamfer=bevel, rotate=[0, -90, 0])


wing(
    "Cowl__Shoulder",
    [
        (52, 208, 296, 757, 783),
        (60, 186, 291, 753, 777),
        (66, 172, 278, 752, 774),
        (98, 192, 251, 768, 777),
        (104, 196, 243, 772, 776),
    ],
    "Flank",
)
plate(
    "Cowl__Fold",
    [(172, 774), (259, 758), (327, 798), (270, 800)],
    56,
    14,
    "Graphite",
    shift=(4, 0),
    roll=0.8,
    edge="Edge",
    angle=42,
)
for i, (x, y, z) in enumerate([
    (153, 770, 47.02),
    (181, 784, 50.4),
    (252, 746, 58.01),
    (303, 734, 58.04),
    (328, 786, 58.02),
]):
    socket("Cowl__Key%02d" % i, x, y, z, 1.9)
# Cabin panels with a real stepped frame; diagonal foil strips span a recessed insert.
shell(
    "Core__Backbone",
    [
        (178, 776, 794, 40),
        (273, 742, 839, 52),
        (352, 737, 868, 56),
        (404, 758, 867, 51),
        (515, 747, 800, 37),
        (582, 739, 780, 30),
    ],
    "Shadow",
    0.34,
)
shell(
    "Core__Console",
    [
        (264, 705, 747, 46),
        (303, 708, 776, 55),
        (345, 713, 787, 56),
        (383, 720, 795, 52),
        (399, 729, 781, 47),
        (428, 770, 787, 43),
    ],
    "Flank",
    0.37,
    angle=21,
)
plate(
    "Core__Hatch",
    [(300, 724), (347, 719), (386, 727), (399, 733), (422, 775), (347, 794)],
    55.4,
    8.0,
    "Graphite",
    shift=(4, 0),
)
plate(
    "Core__VentSeat",
    [(311, 734), (323, 728), (386, 740), (411, 774), (342, 787)],
    60.6,
    3,
    "Shadow",
    roll=1.5,
    angle=42,
    edge="Flank",
)
plate(
    "Core__GrilleBacking",
    [(317, 737), (322, 733), (384, 744), (403, 770), (345, 781)],
    63.06,
    1.0,
    "Recess",
    roll=0.65,
    angle=48,
    edge="Shadow",
)


# Honeycomb made of real joined zigzag runs with registered vertical ties.
# Clip the runs in the same local coordinates as the channel. The bars are
# full-depth geometry and keep their shape with a clay material or no maps.
def lattice():
    corners = [(316, 736), (322, 732), (385, 743), (405, 771), (344, 782)]

    def clip(a, b):
        low, high = 0, 1
        for i, p in enumerate(corners):
            q = corners[i - 1]

            def side(v):
                return (p[0] - q[0]) * (v[1] - q[1]) - (p[1] - q[1]) * (v[0] - q[0])

            sa, sb = side(a), side(b)
            if sa < 0 and sb < 0:
                return
            if sa < 0:
                low = max(low, sa / (sa - sb))
            if sb < 0:
                high = min(high, sa / (sa - sb))

        def point(t):
            return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, 64.16, 0.60)

        if low < high and dist(point(low), point(high)) > 1.3:
            return point(low), point(high)

    radius = 3.82
    dx = radius * 3**0.5 / 2
    for j in range(10):
        y = 730 + j * 1.5 * radius
        points = [(313 + dx * i, y + ((i + j) % 2) * 0.5 * radius) for i in range(31)]
        row = []
        links = []
        for k, b in enumerate(points):
            if k > 0:
                hit = clip(points[k - 1], b)
                if hit:
                    if not row or dist(row[-1], hit[0]) > 1.3:
                        row.append(hit[0])
                    row.append(hit[1])
            if (j + k) % 2:
                hit = clip(b, (b[0], b[1] + radius))
                if hit:
                    links.append(hit)
        if len(row) > 1:
            tube(f"Core__Grid{j}", row, "Spar", n=6, steps=1)
        seq = 0
        while links:
            a, b = links.pop(0)
            count = 1
            while (
                links
                and count < 12
                and abs(links[0][0][0] - a[0] - count * dx * 2) < 0.01
                and abs(links[0][0][1] - a[1]) + abs(links[0][1][1] - b[1]) < 0.001
            ):
                links.pop(0)
                count += 1
            stack = [array(count, x=dx * 2)] if count > 1 else []
            tube(f"Core__Tie{j}_{seq}", [a, b], "Spar", n=6, steps=1, stack=stack)
            seq += 1


lattice()
# A four-sided coaming above the lattice secures every rail end.
for i, (a, b) in enumerate(
    zip(
        [(316, 736), (322, 732), (385, 743), (405, 771), (344, 782)],
        [(322, 732), (385, 743), (405, 771), (344, 782), (316, 736)],
    )
):
    line(f"Core__Coaming{i}", (*a, 65.0), (*b, 65.0), 1.63, "Graphite", n=8)
plate(
    "Core__Frame",
    [(195, 785), (285, 779), (350, 813), (425, 867), (418, 872), (364, 872), (297, 823), (199, 796)],
    51,
    17,
    "Flank",
    shift=(5, 3),
)
plate(
    "Core__Knee",
    [(285, 799), (323, 798), (424, 860), (420, 871), (366, 870)],
    59.1,
    3.0,
    "Flank",
    roll=1.28,
    angle=45,
    edge="Spar",
)
line("Core__Accent", (316, 797, 62), (424, 862, 62), 0.82, "Graphite", n=6)
plate(
    "Core__Bridge",
    [(347, 812), (422, 773), (519, 757), (513, 767), (424, 784), (360, 823)],
    55,
    12,
    "Topcoat",
    shift=(2, 0),
    roll=0.8,
    edge="Edge",
    angle=43,
)
plate(
    "Core__Shield",
    [(363, 823), (424, 785), (482, 772), (495, 797), (435, 806), (425, 863), (418, 866)],
    54.5,
    10,
    "Graphite",
)
for i, (x, y) in enumerate([(367, 863), (402, 805), (390, 813), (418, 860), (471, 783), (389, 792)]):
    socket("Core__Rivet%02d" % i, x, y, 59.24 if i not in (0, 3) else 61.85)
# Separate split toe runners; their depth and rake follow the end view.
# The shallow diagonal in front comes from the full-width swept extrusion.
wing(
    "Floats__Front",
    [
        (36, 256, 342, 888, 907),
        (52, 235, 322, 895, 927),
        (63, 222, 294, 906, 935),
        (74, 206, 276, 918, 943),
        (84, 193, 262, 927, 948),
        (145, 133, 183, 963, 976),
        (166, 120, 165, 972, 985),
        (170, 118, 160, 974, 986),
    ],
    "Flank",
    0.28,
)
wing(
    "Floats__Rear",
    [
        (32, 480, 539, 896, 905),
        (49, 504, 555, 899, 918),
        (72, 543, 577, 919, 935),
        (112, 596, 626, 947, 951),
        (122, 610, 638, 954, 958),
    ],
    "Flank",
)
# Socket brackets connect both runner pairs to the body.
box(
    "Floats__ForwardKnuckle", (258, 894, 61), (44, 16, 40), "Spar", 0.23, pair=True, rot=(0, 0, 5), roll=2, angle=45
)
pair_pin("Floats__ForwardStud", 259, 893, 81, 4.2, 3.2)
plate(
    "Floats__RearKnuckle",
    [(479, 888), (543, 889), (552, 900), (528, 906), (486, 903)],
    40,
    25,
    "Graphite",
    roll=1.6,
    angle=44,
    edge="Spar",
)
socket("Floats__RearStud", 492, 898, 53.8, 2.1, stack=[array(2, x=43)])
shell(
    "Floats__Keel",
    [
        (205, 900, 953, 26),
        (216, 896, 961, 31),
        (239, 895, 948, 37),
        (266, 895, 929, 43),
        (303, 894, 916, 43),
        (326, 893, 911, 40),
    ],
    "Graphite",
    0.34,
)
shell("Floats__Baffle", [(204, 915, 942, 15), (214, 910, 951, 19), (240, 909, 935, 23)], "Recess", 0.4)
box("Floats__KeelSlit", (203, 920, 0), (2, 2.3, 25), "Flank", 0.12, stack=[array(4, y=6)])
# Seat over a metallic edge bead and inset piping on each side.
shell(
    "Seat__Pan",
    [
        (398, 737, 751, 40),
        (415, 747, 774, 44),
        (478, 743, 766, 43),
        (513, 728, 759, 41),
        (545, 699, 748, 35),
        (558, 717, 742, 26),
    ],
    "Graphite",
    0.48,
    angle=31,
)
seat_stations = [
    (401, 732, 740, 33),
    (405, 729, 751, 41),
    (413, 728, 763, 44),
    (430, 728, 769, 45),
    (464, 728, 766, 46),
    (485, 726, 762, 45),
    (497, 724, 760, 44),
    (506, 718, 756, 43),
    (517, 704, 744, 41),
    (525, 697, 731, 38),
    (533, 695, 721, 36),
    (543, 695, 713, 33),
    (549, 699, 708, 23),
]
shell("Seat__Cushion", seat_stations, "SeatSkin", sides=24, angle=64)
# Welded-in piping rides the actual 45-degree rail, with no free-floating trim.
for label, theta, r, mat in [("Piping", pi / 4, 0.86, "Seam"), ("Welt", pi * 2 / 3, 0.79, "Gasket")]:
    coords = [(x, (a + b) * 0.5 - (b - a) * 0.5 * cos(theta), w * sin(theta), r) for x, a, b, w in seat_stations]
    tube("Seat__" + label, coords, mat, n=8, steps=1)
for i in range(1, 11):
    u = 414 + 6.6 * i

    def seam(x):
        for j, (x2, t2, b2, z2) in enumerate(seat_stations):
            if x2 > x:
                x1, t1, b1, z1 = seat_stations[j - 1]
                f = (x - x1) / (x2 - x1)
                lerp = lambda a, b: a + (b - a) * f
                top = lerp(t1, t2)
                return (x, top + (lerp(b1, b2) - top) * 0.25, lerp(z1, z2) * sin(pi / 3))
        raise ValueError(x)

    line(f"Seat__Stitch{i}", seam(u), seam(u + 2.9), 0.43, "Worn", n=6)
shell(
    "Seat__Tail",
    [
        (505, 747, 767, 37),
        (532, 720, 765, 48),
        (549, 692, 759, 51),
        (566, 694, 754, 50),
        (611, 703, 749, 43),
        (650, 711, 739, 35),
        (664, 725, 729, 32),
    ],
    "Flank",
    0.4,
    angle=18,
)
plate(
    "Seat__TailPlate",
    [(514, 758), (538, 741), (607, 734), (577, 775), (541, 793), (496, 796)],
    47,
    7,
    "Graphite",
    shift=(-3, 1),
    roll=1.1,
    edge="Flank",
    angle=42,
)
plate(
    "Seat__BasePlate",
    [(458, 779), (518, 760), (488, 804), (424, 808)],
    45,
    7,
    "Graphite",
    roll=1,
    angle=41,
    edge="Spar",
)
socket("Seat__Latch", 540, 749, 51.25)
line("Seat__TopLip", (504, 793, 51.45), (542, 790, 51.45), 1.1, "Worn", n=6)
socket("Seat__LipStud", 506, 793, 51.1, 1.42, stack=[array(2, x=34, y=-2.83)])
shell(
    "Seat__TailGasket",
    [(606, 728, 748, 40), (646, 727, 746, 37), (657, 723, 736, 32), (660, 725, 733, 32)],
    "Recess",
    0.3,
)
op(
    "material",
    "SignalRuby",
    params=dict(type="PBR", color="b71607", emission="da1a08", metallic=0.16, roughness=0.38, energy=0.55),
)
shell(
    "Seat__Signal",
    [(632, 730, 737, 25), (653, 730, 737, 29), (657, 728, 734, 28), (660, 728, 731, 26)],
    "SignalRuby",
    0.4,
)
box("Seat__SignalGasket", (661, 729.5, 0), (6, 7.2, 57), "Shadow", 0.22)
box("Seat__SignalLens", (664, 729.5, 0), (1.2, 3.8, 51), "SignalRuby", 0.23)

# Controls: a transported variable-radius handle, beveled cast clamps, separate
# toggles, notched end plugs and a curved lever with an independent cable.
plate(
    "Seat__TailFlash", [(635, 736), (643, 732), (659, 730), (650, 737)], 34.6, 4, "SignalRuby", roll=0.75, angle=36
)
turn(
    "Controls__Cap",
    256,
    668,
    [(-8, 5.4), (-7, 7), (-5, 7.3), (2, 7.3), (4, 6.1), (4, 4.95), (3.25, 4.72)],
    "Graphite",
    z=34,
    n=14,
    pair=True,
    rot=(0, -88, -6),
    bands=["Shadow", "Smoked", "Graphite", "Flank", "Worn", "Shadow"],
)
pair_pin("Controls__Clamp", 256, 668, 37.25, 2.52, 1.3)
tube(
    "Controls__Bracket",
    [(245, 693, 24, 3.8), (249, 677, 27, 3.9), (256, 669, 31, 3.5), (264, 674, 35, 3.4)],
    "Shadow",
    n=10,
)
shell(
    "Controls__Inset",
    [(228, 689, 709, 28), (238, 687, 716, 42), (254, 697, 724, 46), (266, 705, 719, 39)],
    "Graphite",
    0.38,
    angle=38,
)
shell(
    "Controls__Column",
    [(237, 709, 732, 23), (248, 686, 723, 27), (259, 672, 714, 28), (270, 692, 713, 22)],
    "Graphite",
    0.26,
)
shell(
    "Controls__Console",
    [(246, 677, 694, 21), (255, 670, 695, 23), (275, 668, 695, 23), (288, 676, 692, 21)],
    "Shadow",
    0.27,
)
shell(
    "Controls__Glass",
    [(269, 674, 690, 18), (273, 673, 693, 19), (286, 681, 689, 18), (289, 683, 688, 17)],
    "Glaze",
    0.32,
)
# Rear-facing dial with a recessed bezel and three banks of ivory ticks.
box(
    "Controls__Dial", (288, 684, 0), (2.8, 12.7, 36), "Spar", 0.31, rot=(0, 0, 9), roll=0.6, angle=46, edge="Smoked"
)
box("Controls__Screen", (289, 684, 0), (2.5, 10.6, 32.4), "Glaze", 0.27, rot=(0, 0, 9))
box("Controls__Ticks", (290.3, 685, -11.65), (0.56, 2, 1.3), "Ivory", 0.18, rot=(0, 0, 9), stack=[array(4, z=2.1)])
box(
    "Controls__Bars", (290.4, 684, -2.5), (0.57, 3.8, 1.2), "whiteled", 0.18, rot=(0, 0, 9), stack=[array(3, z=2.3)]
)
box("Controls__Band", (290.4, 684, 8.0), (0.57, 1.9, 5.2), "SignalRuby", 0.18, rot=(0, 0, 9))
tube(
    "Controls__Bar",
    [
        (251, 704, 4, 5.6),
        (255, 683, 24, 6.4),
        (263, 675, 33, 5.6),
        (276, 673, 48, 6.6),
        (291, 674, 62, 5.8),
        (298, 678, 70, 5.6),
    ],
    "Spar",
    n=14,
)
tube(
    "Controls__Cable",
    [(241, 718, 23, 1.8), (249, 695, 29, 1.68), (262, 688, 44, 1.63), (268, 682, 52, 1.64), (276, 676, 61, 1.68)],
    "Gasket",
    n=8,
)
A = (293, 678, 63)
B = (330, 692, 118)
rad = tilt(A, B)
L = dist(A, B)
turn(
    "Controls__Grip",
    A[0],
    A[1],
    [
        (0, 6),
        (2, 9),
        (3, 10.3),
        (5.4, 10.3),
        (6.1, 8.8),
        (8, 7.3),
        (L - 5, 7.2),
        (L - 4, 8.1),
        (L - 1, 7.9),
        (L, 6.4),
        (L, 2.8),
        (L - 1.6, 2.45),
    ],
    "Recess",
    z=A[2],
    n=20,
    rot=rad,
    pair=True,
    angle=39,
    bands=[
        "Gasket",
        "Flank",
        "Shadow",
        "Graphite",
        "Gasket",
        "Tread",
        "Gasket",
        "Shadow",
        "Flank",
        "Graphite",
        "Shadow",
    ],
)
# Fine grooves survive untextured export. The pitch follows the tilted grip axis.
length = L - 18
spacing = length / 10
p = [(b - a) * spacing / L for a, b in zip(A, B)]
turn(
    "Controls__Rib",
    A[0],
    A[1],
    [(10, 7.12), (10.36, 7.47), (10.87, 7.48), (11.22, 7.12)],
    "Gasket",
    z=A[2],
    n=16,
    pair=True,
    rot=rad,
    bands=["Shadow", "Gasket", "Shadow"],
    stack=[array(11, *p)],
)
turn(
    "Controls__EndPlug",
    A[0],
    A[1],
    [(L - 0.8, 4.45), (L + 0.35, 4.3), (L + 0.75, 3.7), (L + 0.75, 1.4), (L + 0.2, 1.32)],
    "Shadow",
    z=A[2],
    n=16,
    pair=True,
    rot=rad,
    bands=["Shadow", "Worn", "Spar", "Recess"],
)
box(
    "Controls__Bloc",
    (282, 672, 61),
    (20, 21, 24),
    "Graphite",
    0.23,
    pair=True,
    rot=(13, -25, -7),
    roll=1.3,
    edge="Flank",
    angle=43,
)
box("Controls__Switch", (282, 663.2, 62), (16, 4.2, 18), "Shadow", pair=True, rot=(12, -25, -7))
box(
    "Controls__Lights",
    (279, 660.5, 57),
    (3.3, 1.8, 2.4),
    "Ivory",
    0.2,
    pair=True,
    rot=(10, -18, -8),
    stack=[array(3, x=-1.8, y=0.91, z=4.5)],
)
box("Controls__Button", (278, 669, 72.9), (6.1, 4.2, 3.2), "Auburn", 0.3, pair=True, rot=(0, -24, -9))
tube(
    "Controls__Lever",
    [(275, 674, 60, 2.7), (268, 686, 70, 2.4), (267, 691, 80, 2.05), (277, 695, 93, 1.87), (287, 701, 104, 1.81)],
    "Worn",
    n=12,
)
turn(
    "Controls__Stop",
    287,
    701,
    [(-2.75, 0.9), (-2.0, 2.15), (-1, 2.65), (0, 2.86), (1, 2.65), (2, 2.15), (2.75, 0.9)],
    "Spar",
    z=104,
    n=12,
    pair=True,
    angle=55,
)
line("Controls__Axis", (270, 669, 61), (268, 678, 61), 3.7, "Smoked", n=12)
turn(
    "Controls__Fastener",
    268,
    671,
    [(0, 1.49), (1.6, 1.59), (1.95, 1.39), (1.95, 0.72), (1.57, 0.62)],
    "Shadow",
    z=63,
    n=8,
    front=True,
    pair=True,
    bands=["Worn", "Nickel", "Worn", "Recess"],
    stack=[array(2, y=6)],
)

# Ventral form and the front and back blind reflector housings.
shell(
    "Skirt__Belly",
    [
        (236, 828, 870, 28),
        (258, 835, 902, 40),
        (316, 841, 909, 43),
        (444, 849, 909, 44),
        (483, 854, 908, 43),
        (521, 859, 896, 34),
    ],
    "Graphite",
    0.31,
)
shell(
    "Skirt__Chin",
    [(234, 886, 895, 19), (249, 881, 909, 20), (345, 888, 909, 18), (405, 886, 906, 17)],
    "Shadow",
    0.24,
)
plate(
    "Skirt__RunningBoard",
    [(214, 880), (346, 882), (380, 894), (493, 893), (482, 904), (229, 905)],
    40,
    19,
    "Graphite",
    roll=1.5,
    angle=43,
    edge="Spar",
)
plate(
    "Skirt__Foot",
    [(452, 871), (542, 866), (554, 873), (546, 893), (442, 897)],
    43,
    15,
    "Spar",
    roll=2,
    angle=48,
    edge="Flank",
)
plate(
    "Core__Stile",
    [(426, 786), (481, 773), (487, 798), (436, 810), (426, 853), (410, 844)],
    55,
    7,
    "Spar",
    shift=(2, 0),
)
plate(
    "Core__SeatRail",
    [(422, 773), (518, 757), (513, 767), (424, 784)],
    61.3,
    1.8,
    "Topcoat",
    roll=0.52,
    edge="Edge",
    angle=42,
)
socket("Core__RailLock", 451, 775, 62.6, 1.7, stack=[array(2, x=45, y=-7.6)])
tube(
    "Skirt__Return",
    [
        (360, 885, 56, 4.2),
        (388, 885, 55, 4.2),
        (416, 885, 55, 4.2),
        (439, 884, 55, 4.3),
        (448, 879, 54, 4.3),
        (458, 866, 49, 4.3),
        (464, 859, 44, 4.3),
        (477, 858, 41, 4.3),
    ],
    "Nickel",
    n=14,
)
turn(
    "Skirt__Join",
    392,
    885,
    [(0, 4.9), (2, 6.5), (4, 6.5), (5, 5.7), (12, 5.7), (13, 6.7), (15, 6.7), (16, 5.2)],
    "Shadow",
    z=55,
    n=16,
    pair=True,
    bands=["Smoked", "Worn", "Shadow", "Graphite", "Gasket", "Worn", "Smoked"],
)
turn("Skirt__Sleeve", 356, 885, [(0, 4.5), (2, 5.2), (31, 5.2), (34, 4.6)], "Graphite", z=56, n=16, pair=True)
pair_pin("Skirt__Disc", 541, 880, 50, 8.8, 3.5)
socket("Skirt__Mount", 463, 900, 50, 2.8)
line("Skirt__Stabilizer", (454, 858, 44), (492, 858, 39), 5.4, "Smoked", n=14)
turn("Skirt__Cap", 459, 858, [(0, 5.6), (1, 6.1), (5, 6.1), (6, 5.5)], "Worn", z=44, n=12, pair=True)
box(
    "Beacons__Housing", (244, 865, 80), (136, 58, 42), "Graphite", 0.29, pair=True, roll=2.2, angle=34, edge="Flank"
)
box("Beacons__Fascia", (176, 865, 80), (5.5, 54, 41), "Spar", 0.31, pair=True)
box("Beacons__Bezel", (173.5, 865, 80), (2.3, 48, 35), "Shadow", 0.31, pair=True)
box(
    "Beacons__Backplate", (313.6, 865, 80), (5, 52, 39), "Graphite", 0.21, pair=True, roll=1, angle=41, edge="Flank"
)
box("Beacons__Clip", (317, 865, 90), (3, 17, 7), "Spar", 0.29, pair=True)
for i in [0, 1]:
    y = 852 + 25 * i
    turn(
        f"Beacons__Surround{i}",
        175,
        y,
        [(0, 9), (1, 9.9), (3, 10.1), (5, 9.7), (5.4, 7.7), (3.1, 7.1)],
        "Recess",
        z=72,
        n=16,
        pair=True,
        front=True,
        bands=["Gasket", "Shadow", "Flank", "Shadow", "Gasket"],
        stack=[array(2, z=16)],
    )
    turn(
        f"Beacons__Ruby{i}",
        174,
        y,
        [(0, 6.6), (2.0, 6.8), (3.4, 6.6), (4.5, 5.6), (5.3, 4.2), (5.85, 2.2)],
        "Ruby",
        z=72,
        n=18,
        pair=True,
        front=True,
        angle=58,
        stack=[array(2, z=16)],
    )
    plate(
        f"Beacons__Flute{i}",
        [(184, y - 10), (300, y - 10), (304, y - 6), (304, y + 6), (300, y + 9), (185, y + 9)],
        101,
        4.1,
        "Graphite",
        roll=1.6,
        edge="Flank",
        angle=48,
    )
    line(f"Beacons__RaisedLine{i}", (194, y - 6, 104.68), (300, y - 6, 104.68), 0.84, "Spar", n=6)
    box(f"Beacons__Clasp{i}", (206, y, 104.4), (7, 19, 3.7), "Spar", 0.22, pair=True, stack=[array(2, x=36)])
    socket(f"Beacons__Bolt{i}", 189, y, 104.44, 1.7, stack=[array(2, x=105)])
box("Beacons__Tag", (282, 869, 105.6), (27, 11.2, 1.8), "Smoked", 0.14, pair=True, roll=0.78, edge="Worn", angle=42)
box("Beacons__Hinge", (241, 896, 72), (14, 20, 16), "Graphite", 0.36, pair=True)
pair_pin("Beacons__Knob", 241, 898, 80, 5.4, 2.2)
box("Beacons__Dock", (242, 838, 77), (18, 8, 23), "Spar", 0.2, pair=True)
box("Beacons__Joint", (230, 864, 56), (86, 38, 12), "Shadow", 0.21, pair=True)
box("Beacons__RearPlate", (316.5, 865, 79), (2.3, 47, 33), "Shadow", 0.27, pair=True, roll=1.1, angle=46)
box("Beacons__RearClasp", (319, 865, 89), (4, 15, 7), "Flank", 0.13, pair=True, roll=0.78, edge="Spar", angle=42)
turn(
    "Beacons__Screws",
    318.18,
    848,
    [(0, 1.5), (0.6, 1.5), (0.9, 0.6)],
    "Shadow",
    n=8,
    z=68,
    pair=True,
    stack=[array(2, y=34), array(2, z=20)],
    bands=["Smoked", "Worn"],
)
tube(
    "Beacons__Guard",
    [(219, 796, 57, 3.5), (226, 814, 60, 3.1), (229, 830, 62, 3.1), (232, 839, 63, 3.9)],
    "Spar",
    n=10,
)
tube(
    "Beacons__Strut",
    [(221, 788, 51, 4.9), (232, 808, 62, 4.3), (239, 816, 70, 4.3), (246, 838, 72, 4.3)],
    "Nickel",
    n=14,
)
line("Beacons__Socket", (222, 792, 53), (233, 809, 62), 6.7, "Smoked", n=14)
line("Beacons__Cap", (243, 830, 71), (246, 838, 72), 6.0, "Graphite", n=12)

# A dark, deeply set front rosette. Blades are visibly separated at the outer rim.
Y = 853
turn(
    "Ring__ShadowBox",
    234,
    Y,
    [
        (0, 42),
        (18, 50),
        (20, 51.5),
        (24, 53.0),
        (31, 53.4),
        (33, 52.4),
        (33, 49),
        (31, 48),
        (29, 44),
        (15, 42),
        (8, 40),
    ],
    "Recess",
    n=48,
    front=True,
    bands=["Shadow", "Smoked", "Worn", "Smoked", "Nickel", "Worn", "Flank", "Smoked", "Shadow", "Recess"],
)
turn(
    "Ring__Crown",
    229,
    Y,
    [(0, 16), (15, 19.7), (20, 20.2), (25, 19.2), (30, 16), (33, 13), (35.5, 9), (36.5, 5), (36.9, 1)],
    "Hub",
    n=28,
    front=True,
    angle=52,
)
plate(
    "Ring__Petal",
    [(206, Y - 49), (213, Y - 49), (221, Y - 18), (211, Y - 16)],
    0,
    8.9,
    "Bore",
    shift=(8, 0),
    pair=False,
    stack=[polar(18, 193, Y)],
)
line(
    "Ring__PetalEdge",
    (207, Y - 46, -4.0),
    (211, Y - 18, -4.0),
    0.65,
    "Heat",
    n=5,
    pair=False,
    stack=[polar(18, 191, Y)],
)
box("Ring__Inlay", (207, Y - 53.6, 0), (7, 1.08, 4.0), "Worn", 0.12, stack=[polar(12, 185, Y)])
# A sculpted ventral sleeve with broad stepped bands, recesses, fins, pins and
# overlapping, tapered radial petals around a real deep bowl (not a black disk).
Y = 836
shell(
    "Bell__Bridge",
    [(515, 754, 815, 21), (550, 750, 797, 29), (568, 754, 791, 27), (586, 746, 785, 20)],
    "Graphite",
    0.38,
)
box("Bell__Clasp", (566, 779, 0), (30, 14, 68), "Shadow", 0.35, roll=1.6, angle=41, edge="Spar")
turn(
    "Bell__Core",
    233,
    Y,
    [(0, 34), (31, 41), (145, 44), (188, 36), (207, 33), (290, 34), (336, 39.5)],
    "Graphite",
    n=40,
    angle=25,
)
turn(
    "Bell__Drum",
    529,
    Y,
    [
        (0, 41),
        (8, 46.6),
        (14, 48.6),
        (29, 49.5),
        (34, 52.9),
        (50, 54.1),
        (58, 53.4),
        (68, 50.9),
        (71, 48.6),
        (72, 46),
    ],
    "Worn",
    n=48,
    bands=["Shadow", "Smoked", "Heat", "Worn", "Nickel", "Worn", "Smoked", "Shadow", "Spar"],
)
turn(
    "Bell__Bowl",
    600,
    Y,
    [
        (0, 49),
        (15, 53.3),
        (29, 49),
        (37, 46.9),
        (61, 40.5),
        (71, 37),
        (72.7, 36.3),
        (73.3, 34.8),
        (73.3, 33.6),
        (71.8, 32),
        (67, 31.8),
        (65, 31.1),
        (63, 30.7),
        (54, 30.3),
        (45, 28.6),
        (42, 25.9),
        (40, 22.0),
        (39, 18.1),
        (38, 14.4),
        (37, 13),
    ],
    "Recess",
    n=48,
    angle=35,
    bands=[
        "Smoked",
        "Worn",
        "Smoked",
        "Heat",
        "Shadow",
        "Smoked",
        "Worn",
        "Nickel",
        "Pewter",
        "Heat",
        "Pewter",
        "Heat",
        "Smoked",
        "Heat",
        "Bore",
        "Bore",
        "Coal",
        "Recess",
        "Recess",
    ],
)
# Narrow metallic returns, recessed seams and tilted ribs give the lip depth.
plate(
    "Bell__Petal",
    [(627, 788), (635, 786.2), (667, 795.6), (673.7, 798.7), (674.2, 800.9), (668, 800.1), (629, 791)],
    0,
    13.2,
    "Smoked",
    shift=(0.1, 0.05),
    pair=False,
    stack=[polar(16, 651, Y)],
)
plate(
    "Bell__Lining",
    [(639, 809), (652, 805.3), (670, 803.7), (671, 804.8), (655, 806.7), (642, 810.3)],
    0,
    10.8,
    "Heat",
    pair=False,
    stack=[polar(16, 651, Y)],
)
line("Bell__Fold", (634, 812, -6.0), (672, 805, -6.0), 0.55, "Recess", pair=False, n=5, stack=[polar(16, 651, Y)])
turn(
    "Bell__Label",
    620,
    Y,
    [(0, 49), (1, 52), (3, 52.4), (8, 52), (11, 50.7), (13, 49), (13, 47)],
    "Spar",
    n=48,
    bands=["Shadow", "Glint", "Worn", "Nickel", "Worn", "Heat"],
    angle=26,
)
turn(
    "Bell__Lock",
    600,
    Y,
    [(0, 50), (2, 55.2), (4, 55.9), (19, 55.8), (23, 54.2), (24, 50)],
    "Spar",
    n=48,
    bands=["Worn", "Nickel", "Worn", "Nickel", "Worn"],
)
turn(
    "Bell__Lattice",
    585,
    Y,
    [(0, 49), (2, 52.4), (3.4, 53.7), (12, 53.7), (14, 52), (16, 49)],
    "Heat",
    n=48,
    bands=["Smoked", "Worn", "Shadow", "Heat", "Smoked"],
)
box("Bell__BandTeeth", (592.9, Y - 53.9, 0), (7.7, 1.8, 5.6), "Smoked", 0.16, stack=[polar(24, 592, Y)])
turn(
    "Bell__OuterHoop",
    582,
    Y,
    [(0, 51), (2, 54.9), (4, 56.1), (6.1, 54.9), (7.3, 51)],
    "Spar",
    n=48,
    bands=["Shadow", "Nickel", "Smoked", "Shadow"],
)
turn(
    "Bell__InnerHoop",
    540,
    Y,
    [(0, 50), (2, 52.7), (4.5, 53.8), (8, 53.4), (10.2, 50)],
    "Graphite",
    n=48,
    bands=["Smoked", "Nickel", "Worn", "Shadow"],
)
for i, (x, r, count) in enumerate([(544, 53.2, 14), (579, 53.9, 14), (610, 55.8, 12), (629, 51, 10)]):
    turn(
        f"Bell__Stud{i}",
        x,
        Y - r,
        [(0, 2.1), (1.2, 2.1), (1.8, 1.65), (1.8, 0.89), (1.22, 0.81)],
        "Recess",
        n=8,
        rot=[0, 0, 90],
        bands=["Smoked", "Nickel", "Worn", "Heat"],
        stack=[polar(count, x, Y)],
        angle=0,
    )
# Slim cage ribs with variable elevation, changing collar widths and enclosed ends.
turn("Bell__Neck", 439, Y, [(0, 36), (3, 40), (30, 36), (79, 36.5), (88, 41)], "Shadow", n=40)
for i, (x, r, d) in enumerate([(439, 45, 11), (483, 44, 4), (497, 44, 3.8), (525, 45, 9.5)]):
    turn(
        f"Bell__Brace{i}",
        x,
        Y,
        [(0, r - 4), (0.7, r - 0.6), (2, r), (d - 0.6, r), (d, r - 0.8), (d, r - 3)],
        "Spar",
        n=40,
        bands=["Shadow", "Worn", "Nickel" if i in (0, 3) else "Worn", "Worn", "Smoked"],
    )
line("Bell__Rail", (446, Y - 42, 0), (526, Y - 42, 0), 1.43, "Nickel", n=8, pair=False, stack=[polar(12, 446, Y)])
line(
    "Bell__Rod", (447, Y - 40.2, 6), (529, Y - 40.2, 6), 0.84, "Smoked", n=6, pair=False, stack=[polar(18, 447, Y)]
)
turn(
    "Bell__RailShoe",
    448,
    Y - 42,
    [(0, 2.25), (2, 2.25), (3.1, 1.7)],
    "Worn",
    n=8,
    angle=0,
    stack=[array(2, x=73.5), polar(12, 448, Y)],
)
# Slightly raised attachment ring on the side of the main pod.
socket("Bell__Inspection", 445, 837, 44.72, 2.2, stack=[array(2, x=84)])
box("Bell__Tab", (571, 788, 24), (36, 6.6, 13), "Smoked", 0.27, pair=True, rot=(26, 0, 0))
socket("Bell__Access", 555, 820, 46.19, 1.95)


def fixed(x):
    if isinstance(x, dict):
        return {k: fixed(v) for k, v in x.items()}
    if isinstance(x, (tuple, list)):
        return [fixed(v) for v in x]
    return round(x, 7) if isinstance(x, float) else x


if __name__ == "__main__":
    batches = [fixed(ops[i : i + 100]) for i in range(0, len(ops), 100)]
    assert len(batches) <= 6
    out = Path(__file__).with_suffix(".json")
    out.write_text(json.dumps({"batches": batches}, separators=(",", ":")) + "\n")
    print(len(ids), "editable parts,", len(ops), "operations,", len(batches), "batches")
