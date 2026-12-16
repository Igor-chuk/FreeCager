import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFont

frames = Path(sys.argv[1])
ref = Image.open(sys.argv[2]).convert("RGB")
crops = [(158, 82, 634, 540), (820, 82, 1298, 540), (57, 652, 679, 991), (769, 652, 1391, 991)]
per_view = ["FRONT", "REAR", "LEFT", "RIGHT"]
w, h = 760, 512
quarter = Image.new("RGB", (1520, 1154), "#181c22")
d = ImageDraw.Draw(quarter)


def font(size):
    return ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", size)


d.text((20, 14), "VANTA • FOUR-VIEW CHECK", font=font(31), fill="#f7fafb")
d.text(
    (22, 54),
    "Common scale: side length 5.12 units, floor-aligned; exact same cameras and lighting for the three assets.",
    font=font(16),
    fill="#b1bece",
)
d.text(
    (22, 77),
    "Reference: left/right calibrated to side length, front/rear to the matching side-view height (not a metric drawing).",
    font=font(16),
    fill="#b1bece",
)
qd = ImageDraw.Draw(quarter)
out = {}


def mask(im):
    bg = Image.new("RGB", im.size, im.getpixel((0, 0)))
    hit = ImageChops.difference(im, bg).convert("L").point(lambda p: 255 if p > 32 else 0)
    return hit


for col, name in enumerate(per_view):
    x = col * 380
    qd.text((x + 12, 104), name, font=font(17), fill="#72e0cb")
    p = ref.crop(crops[col])
    pmask = mask(p)
    bounds = pmask.getbbox()
    p = p.crop(bounds)
    rescale = (5.12 * 142.222 / p.width) if col >= 2 else ((2.73 * 142.222) / p.height)
    p = p.resize((round(p.width * rescale), round(p.height * rescale)), Image.Resampling.LANCZOS)
    c = Image.new("RGB", (w, h), p.getpixel((0, 0)))
    c.paste(p, ((w - p.width) // 2, 448 - p.height))
    pm = mask(c)
    for row, asset in enumerate(["Reference", "Vanta", "Mistral", "Nightjar"]):
        im = c if row == 0 else Image.open(frames / f"{asset}{col}.png").convert("RGB")
        if row:
            md = mask(Image.open(frames / f"{asset}{col}_mask.png").convert("RGB"))
            n = lambda m: m.histogram()[255]
            i = n(ImageChops.multiply(pm, md)) / max(1, n(ImageChops.lighter(pm, md)))
            out.setdefault(asset, []).append(round(i, 3))
        basey = 130 + row * 256
        quarter.paste(im.resize((380, 256), Image.Resampling.LANCZOS), (x, basey))
        qd.rounded_rectangle((x + 7, basey + 7, x + 136, basey + 29), radius=5, fill="#28313c")
        qd.text((x + 14, basey + 8), asset, font=font(15), fill="#ffffff")
quarter.save(sys.argv[3])
print(out)
