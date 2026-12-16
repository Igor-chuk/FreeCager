"""Print exact prior-protocol silhouette errors and assemble the captured native test sheets.
Usage: python tests/forge_quality_sheet.py /path/to/QA /path/to/user-supplied-reference.png
QA/frames is the output of forge_compare.gd. QA/details is from forge_details.gd.
"""

import json
from pathlib import Path
import sys
from PIL import Image, ImageChops, ImageDraw, ImageFont

root = Path(sys.argv[1])
ref = Image.open(sys.argv[2]).convert("RGB")
base = root / "frames"
details = root / "details"
out = root / "proof"
out.mkdir(exist_ok=True)
assert ref.size == (1448, 1086)
areas = [(158, 82, 634, 540), (820, 82, 1298, 540), (57, 652, 679, 991), (769, 652, 1391, 991)]
names = ["Cinder", "Nightjar", "Vanta"]
sides = ["Спереди", "Сзади", "Слева", "Справа"]
dark = "#151a20"
mint = "#93edd1"
paper = "#f2f4f6"
quiet = "#bec9d5"


def txt(draw, x, y, value, size=25, fill=paper):
    draw.text(
        (x, y), value, font=ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", size), fill=fill
    )


def mask(im):
    bg = Image.new("RGB", im.size, im.getpixel((0, 0)))
    return ImageChops.difference(im, bg).convert("L").point(lambda p: 255 if p > 32 else 0)


def discrepancy(a, b):
    inter = ImageChops.multiply(a, b).histogram()[255]
    union = ImageChops.lighter(a, b).histogram()[255]
    return round(100 * (1 - inter / union), 4)


errors = {n: [] for n in names}
sheet = Image.new("RGB", (4 * 760, 4 * 572 + 174), dark)
d = ImageDraw.Draw(sheet)
txt(d, 22, 10, "CINDER   •   ЧЕТЫРЕ ОРТОГРАФИЧЕСКИХ ВИДА", 45)
txt(
    d,
    22,
    71,
    "Ошибка внешней маски = 100 × (1 − IoU). Фиксированный масштаб по длине 5,12, общие оси и пол. Цвет, детали и глубину маска не оценивает.",
    27,
    quiet,
)
for i, box in enumerate(areas):
    p = ref.crop(box)
    p = p.crop(mask(p).getbbox())
    scale = 142.222 * (2.73 / p.height if i < 2 else 5.12 / p.width)
    p = p.resize(tuple(round(x * scale) for x in p.size), Image.Resampling.LANCZOS)
    canvas = Image.new("RGB", (760, 512), p.getpixel((0, 0)))
    canvas.paste(p, ((760 - p.width) // 2, 448 - p.height))
    x = 760 * i
    for j, key in enumerate(["Референс", *names]):
        y = 114 + 572 * j
        label = sides[i] + "   /   " + key
        if j:
            m = mask(Image.open(base / f"{key}{i}_mask.png").convert("RGB"))
            err = discrepancy(mask(canvas), m)
            errors[key].append(err)
            label += f"    {err:.2f} %"
        txt(d, x + 22, y, label, 32, mint if j == 1 else paper)
        sheet.paste(canvas if j == 0 else Image.open(base / f"{key}{i}.png"), (x, y + 48))
txt(
    d,
    22,
    2408,
    "FreeCager 4.7.2    /    GLB • OpenGL Compatibility • llvmpipe    /    Неизменённый протокол Vanta. Без индивидуальной подгонки камер.",
    29,
    quiet,
)
sheet.save(out / "Cinder-4view.png")
(out / "silhouettes.json").write_text(json.dumps(errors, indent=2) + "\n")
print(errors)


def contact(file, cols, rows, title, caption, labels=None):
    cols = list(cols)
    card = Image.new("RGB", (len(cols) * 1068 + 12, len(rows) * 792 + 142), dark)
    draw = ImageDraw.Draw(card)
    txt(draw, 22, 13, title, 43)
    txt(draw, 22, 76, caption, 25, quiet)
    for j, (key, label) in enumerate(rows):
        for i, col in enumerate(cols):
            x = 1068 * i + 12
            y = 792 * j + 124
            actual = col if labels is None else labels[i]
            txt(draw, x + 10, y, actual + "    /    " + label, 33, mint if i == 0 else paper)
            shot = Image.open(details / f"{col}_{key}.png")
            assert shot.size == (1056, 720)
            card.paste(shot, (x, y + 53))
    card.save(out / file)


contact(
    "Cinder-studio.png",
    ["Cinder", "Nightjar"],
    [("studio", "Три четверти"), ("reverse", "Сзади")],
    "CINDER   /   NIGHTJAR",
    "Одни и те же ракурсы и свет Softbox • GLB в FreeCager • слева Forge, справа исходная модель из Blender.",
)
contact(
    "Cinder-details.png",
    names,
    [("controls", "Руль"), ("seat", "Седло"), ("grille", "Решётка"), ("shell", "Задний кожух")],
    "ДЕТАЛИ   /   МАТЕРИАЛЫ",
    "Слева направо: новая модель Forge, образец из Blender и предыдущая Forge. Все три GLB импортированы в одну штатную сцену FreeCager с нейтральным светом.",
)
contact(
    "Cinder-geometry.png",
    ["Cinder", "Nightjar"],
    [
        (key + "_clay", title)
        for key, title in [
            ("studio", "Силуэт"),
            ("controls", "Руль"),
            ("seat", "Седло"),
            ("grille", "Решётка"),
            ("shell", "Задний кожух"),
        ]
    ],
    "ФОРМА БЕЗ ТЕКСТУР",
    "Одинаковый серый материал, без карт цвета, нормалей и шероховатости. Сравнение формы, а не итогового вида.",
)
contact(
    "Cinder-native.png",
    ["Cinder_native", "Cinder"],
    [("studio", "Общий вид"), ("front", "Спереди"), ("rear", "Сзади"), ("seat", "Седло")],
    "ИЗ РЕДАКТОРА В ИГРУ",
    "Слева исходная редактируемая сцена. Справа экспорт и новый импорт GLB без плагина и без кастомного шейдера.",
    ["TSCN", "GLB"],
)
