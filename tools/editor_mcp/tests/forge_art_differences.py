"""Make a four-view IoU and mismatch sheet from native renderer masks."""

import argparse
import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFont

W, H = 760, 512
CROPS = [(158, 82, 634, 540), (820, 82, 1298, 540), (57, 652, 679, 991), (769, 652, 1391, 991)]
VIEWS = ["FRONT", "REAR", "LEFT", "RIGHT"]


def mask(im):
    bg = Image.new("RGB", im.size, im.getpixel((0, 0)))
    return ImageChops.difference(im, bg).convert("L").point(lambda p: 255 if p > 32 else 0)


def target(im, i):
    sub = im.crop(CROPS[i])
    sub = sub.crop(mask(sub).getbbox())
    s = 142.222 * (5.12 / sub.width if i >= 2 else 2.73 / sub.height)
    sub = sub.resize((round(sub.width * s), round(sub.height * s)), Image.Resampling.LANCZOS)
    frame = Image.new("RGB", (W, H), sub.getpixel((0, 0)))
    frame.paste(sub, ((W - sub.width) // 2, 448 - sub.height))
    return np.asarray(mask(frame)) > 0


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("frames", type=Path)
    p.add_argument("reference", type=Path)
    p.add_argument("output", type=Path)
    p.add_argument("--asset", default="Vanta")
    args = p.parse_args()
    src = Image.open(args.reference).convert("RGB")
    sheet = Image.new("RGB", (W * 2, 2 * H + 92), "#1a2028")
    d = ImageDraw.Draw(sheet)
    face = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
    d.text((24, 16), "VANTA / NATIVE SILHOUETTE ERROR", font=ImageFont.truetype(face, 27), fill="white")
    d.text(
        (25, 55),
        "teal: missing from model    orange: extra model    gray: overlap",
        font=ImageFont.truetype(face, 17),
        fill="#b6c1d1",
    )
    scores = {}
    for i, view in enumerate(VIEWS):
        ref = target(src, i)
        built = np.asarray(mask(Image.open(args.frames / f"{args.asset}{i}_mask.png").convert("RGB"))) > 0
        overlap = int((built & ref).sum())
        missing = int((ref & ~built).sum())
        extra = int((built & ~ref).sum())
        score = overlap / (overlap + missing + extra)
        scores[view] = {
            "iou": score,
            "error": 1 - score,
            "overlap_px": overlap,
            "missing_px": missing,
            "extra_px": extra,
        }
        tile = np.full((H, W, 3), [26, 32, 40], np.uint8)
        tile[built & ref] = [135, 148, 164]
        tile[ref & ~built] = [69, 220, 186]
        tile[built & ~ref] = [250, 128, 99]
        x, y = (i % 2) * W, 92 + (i // 2) * H
        sheet.paste(Image.fromarray(tile), (x, y))
        d.text(
            (x + 25, y + 9),
            f"{view}   {score:.2%} overlap / {1 - score:.2%} error",
            font=ImageFont.truetype(face, 19),
            fill="white",
        )
    sheet.save(args.output)
    args.output.with_suffix(".json").write_text(json.dumps(scores, indent=2) + "\n")


if __name__ == "__main__":
    main()
