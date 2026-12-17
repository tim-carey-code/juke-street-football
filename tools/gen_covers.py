#!/usr/bin/env python3
"""CrazyGames cover art: smooth cartoon versions of the in-game characters.
    python tools/gen_covers.py      -> crazygames/cover_{landscape,portrait,square}.png
Needs Pillow. Original art and lettering, drawn entirely here; no fonts or images used."""
import json
import math
import random
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "crazygames"
P = {k: tuple(int(v[i:i + 2], 16) for i in (1, 3, 5))
     for k, v in json.loads((ROOT / "assets" / "palette.json").read_text()).items()}
SS = 3   # supersample for smooth edges


def capsule(d, a, b, w, col):
    d.line([a, b], fill=col, width=int(w))
    for x, y in (a, b):
        d.ellipse([x - w / 2, y - w / 2, x + w / 2, y + w / 2], fill=col)


def figure(size, jersey, pants, skin, pose, carrier=False, hat="outline"):
    """A character on its own layer. Units: a 200x240 box, feet near y=225."""
    k = size / 200.0
    img = Image.new("RGBA", (int(260 * k), int(300 * k)), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    def pt(p):
        return ((p[0] + 30) * k, (p[1] + 30) * k)

    J = pose
    parts = []   # (kind, args, colour) painted back to front, each with its own outline

    def limb(a, b, w, col):
        parts.append(("cap", (a, b, w), P[col]))

    for side in ("l", "r"):
        limb(J["hip"], J["knee_" + side], 34, pants)
        limb(J["knee_" + side], J["foot_" + side], 28, pants)
        fx, fy = J["foot_" + side]
        limb((fx - 6, fy + 4), (fx + 14 * J["toe_" + side], fy + 6), 24, "paint")
    limb(J["chest"], J["hip"], 74, jersey)
    for side in ("l", "r"):
        sh = J["sh_" + side]
        limb(sh, J["elbow_" + side], 32, jersey)
        limb(J["elbow_" + side], J["hand_" + side], 22, skin)
        hx, hy = J["hand_" + side]
        limb((hx, hy), (hx, hy + 1), 28, skin)
    for kind, (a, b, w), col in parts:
        capsule(d, pt(a), pt(b), (w + 13) * k, P["outline"])
        capsule(d, pt(a), pt(b), w * k, col)

    # jersey stripe and number patch
    cx, cy = J["chest"]
    capsule(d, pt((cx - 26, cy + 27)), pt((cx + 26, cy + 27)), 10 * k, P["paint" if carrier else pants])
    d.rounded_rectangle([*pt((cx - 11, cy - 10)), *pt((cx + 11, cy + 15))], radius=6 * k, fill=P["paint"])

    if carrier:   # ball tucked under one arm
        bx, by = J["ball"]
        ball = Image.new("RGBA", img.size, (0, 0, 0, 0))
        bd = ImageDraw.Draw(ball)
        x, y = pt((bx, by))
        bd.ellipse([x - 40 * k, y - 25 * k, x + 40 * k, y + 25 * k], fill=P["outline"])
        bd.ellipse([x - 34 * k, y - 19 * k, x + 34 * k, y + 19 * k], fill=P["skin_dark"])
        bd.line([x - 15 * k, y - 4 * k, x + 15 * k, y - 4 * k], fill=P["paint"], width=int(5 * k))
        for i in (-10, 0, 10):
            bd.line([x + i * k, y - 10 * k, x + i * k, y + 2 * k], fill=P["paint"], width=int(4 * k))
        img.alpha_composite(ball.rotate(28, center=(x, y), resample=Image.BICUBIC))
        d = ImageDraw.Draw(img)
        e, h = J["elbow_" + J["ball_arm"]], J["hand_" + J["ball_arm"]]
        capsule(d, pt(e), pt(h), 34 * k, P["outline"])
        capsule(d, pt(e), pt(h), 22 * k, P[skin])

    hx, hy = J["head"]
    R = 47

    def disc(x, y, r, col):
        d.ellipse([*pt((x - r, y - r)), *pt((x + r, y + r))], fill=col)

    disc(hx, hy, R + 7, P["outline"])
    disc(hx, hy, R, P[skin])
    d.chord([*pt((hx - R, hy - R)), *pt((hx + R, hy + R))], 188, 352, fill=P[hat])
    if carrier:
        capsule(d, pt((hx - R + 3, hy - 17)), pt((hx + R - 3, hy - 17)), 15 * k, P["paint"])
        capsule(d, pt((hx + R - 4, hy - 17)), pt((hx + R + 27, hy - 30)), 11 * k, P["paint"])
    look = J.get("look", 0)
    for s in (-1, 1):
        ex, ey = hx + s * 16 + look, hy + 6
        d.ellipse([*pt((ex - 8, ey - 10)), *pt((ex + 8, ey + 10))], fill=P["paint"])
        disc(ex + look * .4, ey + 2, 5, P["outline"])
        inner = -1 if carrier else 1   # carrier looks sharp, defenders scowl
        capsule(d, pt((ex - s * 11, ey - 15 + inner * 5)), pt((ex + s * 10, ey - 15 - inner * 3)), 6 * k, P["outline"])
    if carrier:
        d.chord([*pt((hx - 16 + look, hy + 14)), *pt((hx + 16 + look, hy + 36))], 0, 180, fill=P["outline"])
    else:
        disc(hx + look, hy + 29, 9, P["outline"])
    return img


JUKE = {"head": (112, 62), "chest": (102, 120), "hip": (90, 152), "look": 5,
        "sh_l": (68, 108), "elbow_l": (26, 100), "hand_l": (4, 66),
        "sh_r": (138, 114), "elbow_r": (156, 154), "hand_r": (120, 146),
        "knee_l": (48, 178), "foot_l": (14, 218), "toe_l": -1,
        "knee_r": (126, 186), "foot_r": (106, 222), "toe_r": 1,
        "ball": (128, 140), "ball_arm": "r"}
DIVE = {"head": (44, 92), "chest": (102, 118), "hip": (138, 132), "look": -6,
        "sh_l": (80, 126), "elbow_l": (44, 152), "hand_l": (6, 158),
        "sh_r": (96, 92), "elbow_r": (64, 46), "hand_r": (26, 26),
        "knee_l": (170, 164), "foot_l": (198, 138), "toe_l": 1,
        "knee_r": (176, 120), "foot_r": (206, 92), "toe_r": 1}
CHARGE = {"head": (100, 66), "chest": (100, 120), "hip": (100, 152), "look": 0,
          "sh_l": (64, 112), "elbow_l": (26, 128), "hand_l": (20, 88),
          "sh_r": (136, 112), "elbow_r": (174, 128), "hand_r": (180, 88),
          "knee_l": (70, 188), "foot_l": (54, 222), "toe_l": -1,
          "knee_r": (132, 180), "foot_r": (146, 210), "toe_r": 1}

# Heavy slanted block letters, drawn as strokes on a 4x6 grid.
STROKES = {
    "J": [[(1, 0), (4, 0)], [(3, 0), (3, 5), (2, 6), (1, 6), (0, 5)]],
    "U": [[(0, 0), (0, 5), (1, 6), (3, 6), (4, 5), (4, 0)]],
    "K": [[(0, 0), (0, 6)], [(4, 0), (0, 3.4), (4, 6)]],
    "E": [[(4, 0), (0, 0), (0, 6), (4, 6)], [(0, 3), (3, 3)]],
    "S": [[(4, 0), (1, 0), (0, 1), (0, 2), (1, 3), (3, 3), (4, 4), (4, 5), (3, 6), (0, 6)]],
    "T": [[(0, 0), (4, 0)], [(2, 0), (2, 6)]],
    "R": [[(0, 6), (0, 0), (3, 0), (4, 1), (4, 2), (3, 3), (0, 3)], [(2, 3), (4, 6)]],
    "F": [[(4, 0), (0, 0), (0, 6)], [(0, 3), (3, 3)]],
    "O": [[(1, 0), (3, 0), (4, 1), (4, 5), (3, 6), (1, 6), (0, 5), (0, 1), (1, 0)]],
    "B": [[(0, 0), (3, 0), (4, 1), (4, 2), (3, 3), (0, 3)], [(3, 3), (4, 4), (4, 5), (3, 6), (0, 6), (0, 0)]],
    "A": [[(0, 6), (0, 2), (2, 0), (4, 2), (4, 6)], [(0, 4), (4, 4)]],
    "L": [[(0, 0), (0, 6), (4, 6)]],
}


def word(text, height, col):
    u = height / 6.0
    stroke = u * 1.25
    adv = 4 * u + stroke + u * .75
    pad = stroke * 1.6
    lean = 0.18
    w = int(adv * len(text.replace(" ", "")) + adv * .5 * text.count(" ") + pad * 2 + height * lean)
    img = Image.new("RGBA", (w, int(height + pad * 2.4)), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    for extra, colour, drop in ((stroke * .75, P["outline"], u * .7), (stroke * .75, P["outline"], 0), (0, col, 0)):
        x0 = pad
        for ch in text:
            if ch == " ":
                x0 += adv * .5
                continue
            for line in STROKES[ch]:
                pts = [(x0 + x * u + (6 - y) * u * lean, pad + y * u + drop) for x, y in line]
                for a, b in zip(pts, pts[1:]):
                    capsule(d, a, b, stroke + extra, colour)
            x0 += adv
    return img.crop(img.getbbox())


def backdrop(w, h, horizon):
    rng = random.Random(5)
    img = Image.new("RGBA", (w, h), P["teal"] + (255,))
    d = ImageDraw.Draw(img)
    cx = w / 2
    # sun burst behind the block
    for i in range(0, 36, 2):
        a0, a1 = math.radians(i * 10), math.radians(i * 10 + 10)
        r = w + h
        d.polygon([(cx, horizon), (cx + r * math.cos(a0), horizon + r * math.sin(a0)),
                   (cx + r * math.cos(a1), horizon + r * math.sin(a1))], fill=P["orange"])
    unit = min(w, h) / 1080
    x = -40 * unit
    while x < w:          # row of houses
        hw = rng.randint(130, 210) * unit
        hh = rng.randint(90, 150) * unit
        col, roof = rng.choice([("blue", "blue_dark"), ("purple", "purple_dark"), ("blue_dark", "purple")])
        top = horizon - hh
        d.rectangle([x, top, x + hw, horizon], fill=P[col], outline=P["outline"], width=int(7 * unit))
        d.polygon([(x - 10 * unit, top), (x + hw / 2, top - 70 * unit), (x + hw + 10 * unit, top)],
                  fill=P[roof], outline=P["outline"], width=int(7 * unit))
        for wx in (.18, .62):
            d.rectangle([x + hw * wx, top + 24 * unit, x + hw * wx + hw * .2, top + 62 * unit],
                        fill=P["flash"] if rng.random() < .4 else P["purple_dark"], outline=P["outline"], width=int(5 * unit))
        x += hw + rng.randint(0, 16) * unit
    # street field in perspective
    d.rectangle([0, horizon, w, h], fill=P["asphalt"])
    depth = h - horizon

    def edge(t, side):
        return cx + side * (w * .30 + w * .42 * t)
    for i in range(1, 9):
        t = (i / 8.0) ** 1.7
        y = horizon + depth * t
        d.line([edge(t, -1), y, edge(t, 1), y], fill=P["asphalt_light"], width=int(3 + 12 * t))
    for side in (-1, 1):
        d.polygon([(edge(0, side) - 4 * unit, horizon), (edge(0, side) + 4 * unit, horizon),
                   (edge(1, side) + 16 * unit, h), (edge(1, side) - 16 * unit, h)], fill=P["paint"])
    for _ in range(14):   # cracks
        px, py = rng.uniform(0, w), rng.uniform(horizon + depth * .1, h)
        pts = [(px, py)]
        for _ in range(5):
            px += rng.uniform(-40, 40) * unit
            py += rng.uniform(5, 30) * unit
            pts.append((px, py))
        d.line(pts, fill=P["asphalt_light"], width=int(5 * unit), joint="curve")
    d.line([0, horizon, w, horizon], fill=P["outline"], width=int(8 * unit))
    return img


def place(img, fig, cx, feet, angle=0, shadow=True):
    if shadow:
        sw = fig.width * .62
        layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
        ImageDraw.Draw(layer).ellipse([cx - sw / 2, feet - sw * .11, cx + sw / 2, feet + sw * .11], fill=P["outline"] + (130,))
        img.alpha_composite(layer)
    if angle:
        fig = fig.rotate(angle, resample=Image.BICUBIC, expand=True)
    fig = fig.crop(fig.getbbox())
    img.alpha_composite(fig, (int(cx - fig.width / 2), int(feet - fig.height)))


def cover(name, w, h, layout, path=None):
    W, H = w * SS, h * SS
    img = backdrop(W, H, H * layout["horizon"])
    d = ImageDraw.Draw(img)

    def at(key):
        x, y, s = layout[key]
        return x * W, y * H, s * min(W, H)

    x, y, s = at("big")
    place(img, figure(s, "purple", "purple_dark", "skin_dark", CHARGE, hat="purple_dark"), x, y)
    x, y, s = at("hero")
    for i in range(5):     # speed streaks off the cut
        yy = y - s * (.25 + i * .19)
        capsule(d, (x + s * .55 + i % 2 * s * .1, yy), (x + s * .95, yy - s * .05), s * .03, P["paint"])
    x2, y2, s2 = at("dive")
    place(img, figure(s2, "teal", "blue_dark", "skin_light", DIVE, hat="blue_dark"), x2, y2, shadow=True)
    place(img, figure(s, "orange", "outline", "skin_mid", JUKE, carrier=True), x, y)

    y = layout["title_y"] * H
    for text, col, frac in (("JUKE STREET", "paint", layout["title"]), ("FOOTBALL", "flash", layout["title"] * 1.12)):
        t = word(text, H * frac, P[col])
        limit = W * .92
        if t.width > limit:
            t = t.resize((int(limit), int(t.height * limit / t.width)), Image.LANCZOS)
        img.alpha_composite(t, ((W - t.width) // 2, int(y)))
        y += t.height + H * .012
    out = Path(path) if path else OUT / f"cover_{name}.png"
    out.parent.mkdir(parents=True, exist_ok=True)
    img.convert("RGB").resize((w, h), Image.LANCZOS).save(out, optimize=True)


def main():
    cover("landscape", 1920, 1080, {"horizon": .48, "title_y": .03, "title": .125,
          "hero": (.50, .99, .44), "big": (.19, .93, .36), "dive": (.80, .93, .38)})
    cover("portrait", 800, 1200, {"horizon": .42, "title_y": .045, "title": .09,
          "hero": (.53, .965, .66), "big": (.20, .62, .34), "dive": (.76, .66, .42)})
    cover("square", 800, 800, {"horizon": .48, "title_y": .035, "title": .125,
          "hero": (.47, .98, .50), "big": (.15, .80, .28), "dive": (.82, .84, .36)})
    # first frame of the portrait preview video (2:3 at 1080 wide)
    cover("portrait", 1080, 1620, {"horizon": .42, "title_y": .045, "title": .09,
          "hero": (.53, .965, .66), "big": (.20, .62, .34), "dive": (.76, .66, .42)},
          path=ROOT / "build" / "video" / "cover_1080x1620.png")
    print("wrote 3 covers to", OUT)


if __name__ == "__main__":
    main()
