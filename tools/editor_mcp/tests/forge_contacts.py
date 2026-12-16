"""Read the independent polygon export in Blender. Report surface-contact groups."""

import json
import sys
from pathlib import Path
from mathutils import Vector
from mathutils.bvhtree import BVHTree

data = json.loads(Path(sys.argv[sys.argv.index("--") + 1]).read_text())
desc = []
for mesh in data:
    v = mesh["v"]
    b = BVHTree.FromPolygons(v, mesh["f"], epsilon=0.00001)
    desc.append((mesh["part"], [min(r) for r in zip(*v)], [max(r) for r in zip(*v)], b))
groups = list(range(len(desc)))


def head(i):
    while groups[i] != i:
        i = groups[i]
    return i


def join(i, j):
    groups[head(i)] = head(j)


for i, (name, lo, hi, b) in enumerate(desc):
    for j, (other, u, v, t) in enumerate(desc[:i]):
        if head(i) == head(j):
            continue
        if any(hi[k] + 0.00001 < u[k] or lo[k] - 0.00001 > v[k] for k in range(3)):
            continue
        if len(t.overlap(b)):
            join(i, j)
comp = {}
for i, o in enumerate(desc):
    comp.setdefault(head(i), []).append(i)
order = sorted(comp.values(), key=len, reverse=True)
print("Surface contacts:", len(desc), "shells", len(order), "groups", len(order[0]), "in main group")
for g in order[1:]:
    print(len(g), [desc[t][0] for t in g[:6]])
    best = [float("inf")]
    for i in g:
        for j in order[0]:
            _, lo, hi, b = desc[i]
            name, u, v, t = desc[j]
            if any(hi[k] + best[0] < u[k] or lo[k] - best[0] > v[k] for k in range(3)):
                continue
            for point in data[i]["v"]:
                hit, normal, index, d = t.find_nearest(Vector(point))
                if d < best[0]:
                    best = [d, name, list(point), list(hit)]
    if len(best) > 1:
        print("Gap:", round(best[0], 6), "model units to", best[1])
assert len(order) == 1, "Detached shells in Cinder (overlap checks test surfaces, not solid containment)."
