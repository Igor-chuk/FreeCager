"""Conservative silhouette consistency bound for the supplied four-view PNG.

Usage (NumPy, Pillow and SciPy): python tests/forge_reference_limit.py ref.png conflict.png
The four crops exclude captions. All opposite-view comparisons retain
exact source pixel scale. No independent outline stretch or warping.
"""

import json
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFont
from scipy import ndimage, signal

CROPS = [(158, 82, 634, 540), (820, 82, 1298, 540), (57, 652, 679, 991), (769, 652, 1391, 991)]
W, H = 700, 500


def mask(im, crop, threshold):
    a = np.asarray(im.crop(crop))
    # Inclusive RGB distance from the studio background. Fill enclosed
    # specular spots/LEDs that do not alter the outside silhouette.
    binary = Image.fromarray(np.uint8(ndimage.binary_fill_holes((255 - a).max(2) > threshold)) * 255)
    return np.asarray(binary.crop(binary.getbbox())) != 0


def laid_out(a, delta=(0, 0)):
    canvas = np.zeros((H, W), dtype=bool)
    height, width = a.shape
    x, y = (W - width) // 2 + delta[0], H - height - 20 + delta[1]
    canvas[y : y + height, x : x + width] = a
    return canvas


def get_iou(intersection, union):
    return float(intersection) / float(union)


def compare(l, r):
    # For equal-size pixels interpreted as unit squares, overlap at
    # fractional offsets is bilinear in the four adjacent integer overlaps.
    # An exhaustive integer maximum thus also bounds fractional translations.
    cor = signal.fftconvolve(l, r[::-1, ::-1], mode="full")
    y, x = np.unravel_index(cor.argmax(), cor.shape)
    m = round(cor[y, x])
    fit = get_iou(m, l.sum() + r.sum() - m)
    a, b = laid_out(l), laid_out(r)
    fixed = get_iou((a & b).sum(), (a | b).sum())
    return {
        "size_left": l.shape[::-1],
        "size_right": r.shape[::-1],
        "floor_center_iou": fixed,
        "max_iou_over_all_translations": fit,
        "max_possible_min_iou_of_one_mesh": (1.0 + fit) / 2.0,
        "alignment": [int(x) - r.shape[1] + 1, int(y) - r.shape[0] + 1],
    }


def comparison_image(out, a, b, stats):
    b = laid_out(b)
    a = laid_out(a)
    shade = np.full((H, W, 3), [25, 30, 40], dtype=np.uint8)
    shade[a & b] = [202, 211, 221]
    shade[a & ~b] = [48, 215, 187]
    shade[b & ~a] = [252, 144, 104]
    im = Image.new("RGB", (W, H + 118), (25, 30, 40))
    im.paste(Image.fromarray(shade), (0, 90))
    face = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 20)
    small = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 15)
    p = ImageDraw.Draw(im)
    p.text((24, 16), "REFERENCE CONSISTENCY  /  FRONT vs MIRRORED REAR", fill="#f3f5fa", font=face)
    p.text((24, 45), "Teal: only front    Coral: only rear    Grey: overlap", fill="#b9c9de", font=small)
    p.text((24, 67), f"Same scale / aligned feet: IoU {stats['floor_center_iou']:.2%}.", fill="#b9c9de", font=small)
    p.text(
        (24, H + 88),
        f"Any translation: max {stats['max_iou_over_all_translations']:.2%}; any one mesh: at least one error ≥ {1 - stats['max_possible_min_iou_of_one_mesh']:.2%}.",
        fill="#b9c9de",
        font=small,
    )
    im.save(out)


if __name__ == "__main__":
    source = Image.open(sys.argv[1]).convert("RGB")
    assert source.size == (1448, 1086), "Supply the original reference sheet."
    report = {}
    for threshold in (18, 32, 55, 72):
        front, back, left, right = [mask(source, c, threshold) for c in CROPS]
        fb, lr = compare(front, back[:, ::-1]), compare(left, right[:, ::-1])
        report[str(threshold)] = {"front_rear": fb, "side_pair": lr}
        if threshold == 32:
            comparison_image(sys.argv[2], front, back[:, ::-1], fb)
    print(json.dumps(report, indent=2))
