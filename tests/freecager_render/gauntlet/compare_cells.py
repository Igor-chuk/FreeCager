"""Measure batching tradeoffs. Never report a speedup from fewer submitted primitives."""
import json
from pathlib import Path
import sys
from PIL import Image, ImageChops
from compare import read


def compare(a, b):
    left, ca, ma, ra = read(a)
    right, cb, mb, rb = read(b)
    if not ca["capture"] or ca["cells"] or not cb["cells"] or not ca["scene"].startswith("F"):
        raise ValueError("use a plain forest capture followed by --cells")
    for k in ("engine_sha256","sources","scene","size","seed","mode","poses","warmup","profile","compute","v2","trace_side"):
        if ca[k] != cb[k]:
            raise ValueError(f"mismatched {k}")
    for k in ("placements_sha256","adapter","driver","method","viewport","projection","exposure","scale","msaa","sun"):
        if ma[k] != mb[k]:
            raise ValueError(f"mismatched {k}")
    if left["backend"] != right["backend"] or ma["counts"]["placements"] != mb["counts"]["placements"]:
        raise ValueError("backend or placement count changed")
    if ma["counts"]["multi"] >= mb["counts"]["multi"]:
        raise ValueError("no split observed")
    poses = []
    for x, y in zip(ra, rb, strict=True):
        if any(x[k] != y[k] for k in ("pose","camera","fov")):
            raise ValueError("trajectory mismatch")
        file = "%04d.png" % x["pose"]
        diff = ImageChops.difference(*(Image.open(d/file).convert("RGB") for d in (a,b)))
        r, g, blue = diff.split()
        peak = ImageChops.lighter(r,ImageChops.lighter(g,blue))
        poses.append({"pose": x["pose"], "color": [x["color"], y["color"]], "shadow": [x["shadow"], y["shadow"]],
                      "max_difference": peak.getextrema()[1], "pixels_above_one": sum(peak.histogram()[2:])})
    return {"scene": ca["scene"], "physical":ma["physical"],"placements_sha256":ma["placements_sha256"],
            "counts":[ma["counts"],mb["counts"]], "poses":poses}


if __name__ == "__main__":
    print(json.dumps(compare(*map(Path,sys.argv[1:])), indent=2))
