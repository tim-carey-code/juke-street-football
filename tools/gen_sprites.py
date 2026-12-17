#!/usr/bin/env python3
"""Generates every image in assets/sprites/ plus sprites.json. Re-run any time:
    python tools/gen_sprites.py
Needs Pillow. Colours come only from assets/palette.json. Output is deterministic."""
import json
import random
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "assets" / "sprites"
PAL = {k: tuple(int(v[i:i + 2], 16) for i in (1, 3, 5)) + (255,)
       for k, v in json.loads((ROOT / "assets" / "palette.json").read_text()).items()}
CLEAR = (0, 0, 0, 0)
FRAME = 24

# name: (row, frames, fps). Rows 0-6 face the camera ("down"), 7-13 face away ("up").
ANIMS = {"idle": (0, 2, 3), "run": (1, 4, 12), "juke": (2, 4, 16), "stiff": (3, 2, 10),
         "hurdle": (4, 3, 8), "tackled": (5, 3, 10), "flash": (6, 1, 1)}
ROWS = len(ANIMS)

# torso width, torso height, leg length, leg width, head width, head height
BODIES = {"small": (6, 5, 4, 2, 7, 6), "medium": (8, 6, 4, 2, 8, 7),
          "big": (13, 8, 3, 3, 8, 7), "carrier": (8, 6, 4, 2, 8, 7)}
TEAMS = {"teal": ("teal", "blue_dark"), "purple": ("purple", "purple_dark"),
         "blue": ("blue", "blue_dark")}
SKINS = ["skin_light", "skin_mid", "skin_dark"]


def outline(img):
    """1 px dark outline around every opaque shape."""
    src = img.load()
    out = img.copy()
    dst = out.load()
    w, h = img.size
    for y in range(h):
        for x in range(w):
            if src[x, y][3]:
                continue
            for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                if 0 <= x + dx < w and 0 <= y + dy < h and src[x + dx, y + dy][3]:
                    dst[x, y] = PAL["outline"]
                    break
    return out


def rect(d, x, y, w, h, c):
    if w > 0 and h > 0:
        d.rectangle([x, y, x + w - 1, y + h - 1], fill=PAL[c])


def character(body, look, facing, anim, f):
    """One 24x24 frame. Feet sit on y=22."""
    tw, th, ll, lw, hw, hh = BODIES[body]
    jersey, pants, skin, hat, is_carrier = look
    img = Image.new("RGBA", (FRAME, FRAME), CLEAR)
    d = ImageDraw.Draw(img)
    cx = 12
    bob = lean = 0
    legs = [0, 0]          # how far each foot is lifted
    spread = 0             # extra gap between feet
    arms = [(0, 0), (0, 0)]  # (outward, downward) offsets for left/right hand
    if anim == "idle":
        bob = f
    elif anim == "run":
        legs = [[2, 0], [0, 0], [0, 2], [0, 0]][f]
        bob = [0, -1, 0, -1][f]
        arms = [[(0, -2), (0, 1)], [(0, 0), (0, 0)], [(0, 1), (0, -2)], [(0, 0), (0, 0)]][f]
    elif anim == "juke":
        lean = [-2, -3, 2, 1][f]
        spread = [2, 3, 2, 1][f]
        legs = [[0, 1], [0, 2], [1, 0], [0, 0]][f]
        arms = [(2, -2), (2, -2)]
        bob = [1, 1, 0, 0][f]
    elif anim == "stiff":
        arms = [(0, 0), [(3, -3), (5, -4)][f]]
        lean = -1
        legs = [[1, 0], [0, 1]][f]
    elif anim == "hurdle":
        bob = [-2, -3, -1][f]
        legs = [[3, 0], [3, 3], [0, 2]][f]
        spread = [1, 3, 1][f]
        arms = [(2, -3), (2, -3)]

    if anim == "tackled" and f > 0:
        return lying(body, look, facing, f)
    if anim == "tackled":
        lean, spread, bob = 3, 2, 1
        arms = [(2, -3), (2, -3)]
        legs = [2, 0]

    foot_y = 22
    hip = foot_y - ll + bob
    top = hip - th
    # legs and shoes
    for i, side in enumerate((-1, 1)):
        lx = cx + side * (1 + spread) - (lw if side < 0 else 0)
        ly = foot_y - ll - legs[i]
        rect(d, lx, ly, lw, ll, pants)
        rect(d, lx, ly + ll - 1, lw, 1, "paint")
        rect(d, cx - tw // 2 if side < 0 else cx, hip - 1, (tw + 1) // 2, 2, pants)
    # torso
    tx = cx - tw // 2 + lean // 2
    rect(d, tx, top, tw, th, jersey)
    stripe = "paint" if is_carrier else pants
    rect(d, tx, top + th - 2, tw, 1, stripe)
    if facing == "up":     # number patch on the back
        rect(d, cx - 1 + lean // 2, top + 1, 2, 2, "paint")
    # arms
    for i, side in enumerate((-1, 1)):
        out, down = arms[i]
        ax = (tx - 2 if side < 0 else tx + tw) + side * min(out, 2)
        rect(d, ax, top + max(down, -1), 2, 3, jersey)
        hand_x = ax + side * max(out - 2, 0)
        rect(d, hand_x, top + 3 + down, 2, 2, skin)
        if out >= 5:       # fully extended stiff arm
            rect(d, min(ax, hand_x), top + 3 + down, abs(hand_x - ax) + 2, 2, skin)
    # ball, tucked in the carrier's left arm (side flips with facing)
    if is_carrier:
        bx = tx - 2 if facing == "up" else tx + 1
        rect(d, bx, top + 2, 4, 3, "skin_dark")
        rect(d, bx + 1, top + 2, 2, 1, "paint")
    # head
    hx = cx - hw // 2 + lean
    hy = top - hh + 1
    d.rounded_rectangle([hx, hy, hx + hw - 1, hy + hh - 1], radius=2, fill=PAL[skin])
    kind, col = hat
    if facing == "down":
        rect(d, hx + 1, hy, hw - 2, 2, col)
        rect(d, hx, hy + 1, hw, 1, col)
        rect(d, hx + 2, hy + 3, 1, 2, "outline")
        rect(d, hx + hw - 3, hy + 3, 1, 2, "outline")
        if body == "big":  # scowl
            rect(d, hx + 2, hy + hh - 2, hw - 4, 1, "outline")
    else:
        d.rounded_rectangle([hx, hy, hx + hw - 1, hy + hh - 3], radius=2, fill=PAL[col])
    if kind == "band":     # headband with a trailing tail
        rect(d, hx, hy + 2, hw, 1, "paint")
        rect(d, hx + hw, hy + 2 + (f % 2), 2, 1, "paint")
    elif kind == "cap" and facing == "down":
        rect(d, hx + 1, hy + 2, hw - 2, 1, col)
    elif kind == "puff":
        rect(d, hx + hw // 2 - 2, hy - 2, 4, 2, col)
    return outline(img)


def lying(body, look, facing, f):
    """Flat on the asphalt."""
    tw, th, ll, lw, hw, hh = BODIES[body]
    jersey, pants, skin, hat, is_carrier = look
    img = Image.new("RGBA", (FRAME, FRAME), CLEAR)
    d = ImageDraw.Draw(img)
    cx, cy = 12, 16 + f
    w = min(tw, 11)
    rect(d, cx - 3, cy - w // 2, th, w, jersey)
    rect(d, cx - 3 + th, cy - w // 2 + 1, ll, lw, pants)
    rect(d, cx - 3 + th, cy + w // 2 - lw - 1 + (f == 2), ll, lw, pants)
    rect(d, cx - 3 + th + ll, cy - w // 2 + 1, 1, lw, "paint")
    rect(d, cx - 3 + th + ll, cy + w // 2 - lw - 1 + (f == 2), 1, lw, "paint")
    d.rounded_rectangle([cx - 4 - hw + 2, cy - hh // 2, cx - 3, cy + hh // 2], radius=2, fill=PAL[skin])
    rect(d, cx - 4 - hw + 2, cy - hh // 2, 3, hh, hat[1])
    rect(d, cx - 2, cy - w // 2 - 2, 2, 2, skin)
    rect(d, cx - 2, cy + w // 2, 2, 2, skin)
    if f == 1:             # stars
        for sx, sy in ((3, 7), (8, 5), (13, 7)):
            rect(d, sx, sy, 2, 2, "flash")
    if is_carrier and f == 2:
        rect(d, 17, cy - 8, 4, 3, "skin_dark")
    return outline(img)


def sheet(body, look):
    img = Image.new("RGBA", (FRAME * 4, FRAME * ROWS * 2), CLEAR)
    for d_i, facing in enumerate(("down", "up")):
        for anim, (row, n, _fps) in ANIMS.items():
            for f in range(n):
                if anim == "flash":
                    base = character(body, look, facing, "idle", 0)
                    white = Image.new("RGBA", base.size, PAL["paint"])
                    fr = Image.composite(white, base, base.split()[3].point(lambda a: 255 if a else 0))
                else:
                    fr = character(body, look, facing, anim, f)
                img.paste(fr, (f * FRAME, (d_i * ROWS + row) * FRAME))
    return img


def fx():
    """Impact burst (4 frames of 32x32), shadow oval, confetti-free helpers."""
    img = Image.new("RGBA", (128, 32), CLEAR)
    for f in range(4):
        cell = Image.new("RGBA", (32, 32), CLEAR)
        d = ImageDraw.Draw(cell)
        r_in, r_out = [(1, 8), (4, 12), (8, 14), (12, 15)][f]
        for i, (dx, dy) in enumerate(((1, 0), (-1, 0), (0, 1), (0, -1), (.7, .7), (-.7, .7), (.7, -.7), (-.7, -.7))):
            ro = r_out if i < 4 else r_out * .75
            d.line([16 + dx * r_in, 16 + dy * r_in, 16 + dx * ro, 16 + dy * ro],
                   fill=PAL["flash" if f < 3 else "paint"], width=3 - min(f, 2))
        if f == 0:
            d.ellipse([11, 11, 20, 20], fill=PAL["paint"])
        img.paste(outline(cell) if f < 3 else cell, (f * 32, 0))
    return img


def shadow():
    img = Image.new("RGBA", (18, 7), CLEAR)
    ImageDraw.Draw(img).ellipse([0, 0, 17, 6], fill=PAL["outline"][:3] + (110,))
    return img


def asphalt():
    """128x128 tileable cracked asphalt. Deliberately low contrast."""
    rng = random.Random(7)
    img = Image.new("RGBA", (128, 128), PAL["asphalt"])
    px = img.load()
    for _ in range(330):
        x, y = rng.randrange(128), rng.randrange(128)
        px[x, y] = PAL["asphalt_light"]
        if rng.random() < .35:
            px[(x + 1) % 128, y] = PAL["asphalt_light"]
    for _ in range(6):     # cracks
        x, y = rng.randrange(128), rng.randrange(128)
        dx = rng.choice((-1, 1))
        for i in range(rng.randrange(14, 34)):
            px[x % 128, y % 128] = PAL["asphalt_light"]
            x += dx if rng.random() < .7 else 0
            y += rng.choice((0, 0, 1, -1)) if i % 2 else 1
    return img


def endzone(col, word, glyphs):
    img = Image.new("RGBA", (168, 64), PAL[col])
    d = ImageDraw.Draw(img)
    for x in range(-64, 168, 24):  # worn diagonal paint chips
        d.line([x, 63, x + 6, 57], fill=PAL["asphalt_light"])
    rect(d, 0, 0, 168, 2, "paint")
    rect(d, 0, 62, 168, 2, "paint")
    big = text_image(word, glyphs, "paint").resize((len(word) * 6 * 4, 7 * 4), Image.NEAREST)
    img.alpha_composite(big, ((168 - big.width) // 2 + 2, 18))
    rng = random.Random(len(word))
    px = img.load()
    for _ in range(260):   # scuffs
        px[rng.randrange(168), rng.randrange(2, 62)] = PAL[col]
    return img


def neighbours():
    """8 cheering neighbours, 2 frames each (arms down / arms up), 16x20."""
    img = Image.new("RGBA", (16 * 8, 40), CLEAR)
    rng = random.Random(3)
    shirts = ["blue", "purple", "blue_dark", "purple_dark", "blue", "purple", "blue_dark", "purple"]
    for i in range(8):
        skin, hair = SKINS[i % 3], rng.choice(["outline", "purple_dark", "blue_dark", "skin_dark", "paint"])
        for f in range(2):
            cell = Image.new("RGBA", (16, 20), CLEAR)
            d = ImageDraw.Draw(cell)
            y = 1 - f + 1
            rect(d, 5, 14 + y, 2, 3, "blue_dark")
            rect(d, 9, 14 + y, 2, 3, "blue_dark")
            rect(d, 4, 9 + y, 8, 6, shirts[i])
            ay = 4 + y if f else 10 + y
            for ax in (2, 12):
                rect(d, ax, ay, 2, 5, shirts[i])
                rect(d, ax, ay - 1 if f else ay + 5, 2, 2, skin)
            d.rounded_rectangle([5, 3 + y, 10, 9 + y], radius=2, fill=PAL[skin])
            rect(d, 5, 3 + y, 6, 2, hair)
            rect(d, 6, 6 + y, 1, 1, "outline")
            rect(d, 9, 6 + y, 1, 1, "outline")
            img.paste(outline(cell), (i * 16, f * 20))
    return img


def props():
    """Sideline junk: trash can, cooler, boombox, cone, hydrant (16x16 each)."""
    img = Image.new("RGBA", (80, 16), CLEAR)
    cells = []
    for _ in range(5):
        cells.append(Image.new("RGBA", (16, 16), CLEAR))
    d = ImageDraw.Draw(cells[0])
    rect(d, 4, 5, 8, 10, "blue"); rect(d, 3, 3, 10, 2, "blue_dark")
    rect(d, 6, 6, 1, 8, "blue_dark"); rect(d, 9, 6, 1, 8, "blue_dark")
    d = ImageDraw.Draw(cells[1])
    rect(d, 2, 7, 12, 7, "teal"); rect(d, 2, 5, 12, 2, "paint")
    d = ImageDraw.Draw(cells[2])
    rect(d, 1, 6, 14, 8, "purple_dark"); rect(d, 3, 8, 4, 4, "outline"); rect(d, 9, 8, 4, 4, "outline")
    rect(d, 4, 3, 8, 1, "purple"); rect(d, 4, 4, 1, 2, "purple"); rect(d, 11, 4, 1, 2, "purple")
    d = ImageDraw.Draw(cells[3])
    d.polygon([(7, 3), (8, 3), (12, 13), (3, 13)], fill=PAL["orange"])
    rect(d, 2, 13, 12, 2, "orange"); rect(d, 5, 8, 6, 2, "paint")
    d = ImageDraw.Draw(cells[4])
    rect(d, 5, 5, 6, 10, "orange"); rect(d, 3, 8, 10, 3, "orange"); rect(d, 6, 3, 4, 2, "paint")
    for i, c in enumerate(cells):
        img.paste(outline(c), (i * 16, 0))
    return img


def houses():
    """Four backyard house fronts, 48x56, kept muted so they sit behind the action."""
    img = Image.new("RGBA", (192, 56), CLEAR)
    looks = [("blue_dark", "blue", "purple"), ("purple", "purple_dark", "blue"),
             ("blue", "blue_dark", "purple_dark"), ("purple_dark", "purple", "blue_dark")]
    for i, (wall, roof, door) in enumerate(looks):
        cell = Image.new("RGBA", (48, 56), CLEAR)
        d = ImageDraw.Draw(cell)
        rect(d, 4, 20, 40, 32, wall)
        d.polygon([(1, 20), (10, 5), (37, 5), (46, 20)], fill=PAL[roof])
        for y in (9, 13, 17):
            rect(d, 12 - (y - 9) // 2, y, 24 + (y - 9), 1, wall)
        for x in (9, 31):
            rect(d, x, 26, 8, 8, "outline")
            rect(d, x + 1, 27, 6, 6, "flash" if (i + x) % 3 == 0 else door)
            rect(d, x + 4, 27, 1, 6, "outline")
        rect(d, 20, 36, 9, 16, "outline")
        rect(d, 21, 37, 7, 15, door)
        rect(d, 26, 44, 1, 2, "paint")
        rect(d, 16, 52, 17, 3, roof)
        img.paste(outline(cell), (i * 48, 0))
    return img


# 5x7 pixel font
FONT = {
    "A": "01110 10001 10001 11111 10001 10001 10001", "B": "11110 10001 11110 10001 10001 10001 11110",
    "C": "01110 10001 10000 10000 10000 10001 01110", "D": "11110 10001 10001 10001 10001 10001 11110",
    "E": "11111 10000 10000 11110 10000 10000 11111", "F": "11111 10000 10000 11110 10000 10000 10000",
    "G": "01110 10001 10000 10111 10001 10001 01110", "H": "10001 10001 10001 11111 10001 10001 10001",
    "I": "01110 00100 00100 00100 00100 00100 01110", "J": "00111 00010 00010 00010 00010 10010 01100",
    "K": "10001 10010 10100 11000 10100 10010 10001", "L": "10000 10000 10000 10000 10000 10000 11111",
    "M": "10001 11011 10101 10101 10001 10001 10001", "N": "10001 11001 10101 10011 10001 10001 10001",
    "O": "01110 10001 10001 10001 10001 10001 01110", "P": "11110 10001 10001 11110 10000 10000 10000",
    "Q": "01110 10001 10001 10001 10101 10010 01101", "R": "11110 10001 10001 11110 10100 10010 10001",
    "S": "01111 10000 10000 01110 00001 00001 11110", "T": "11111 00100 00100 00100 00100 00100 00100",
    "U": "10001 10001 10001 10001 10001 10001 01110", "V": "10001 10001 10001 10001 10001 01010 00100",
    "W": "10001 10001 10001 10101 10101 11011 10001", "X": "10001 10001 01010 00100 01010 10001 10001",
    "Y": "10001 10001 01010 00100 00100 00100 00100", "Z": "11111 00001 00010 00100 01000 10000 11111",
    "0": "01110 10001 10011 10101 11001 10001 01110", "1": "00100 01100 00100 00100 00100 00100 01110",
    "2": "01110 10001 00001 00110 01000 10000 11111", "3": "11110 00001 00001 01110 00001 00001 11110",
    "4": "00010 00110 01010 10010 11111 00010 00010", "5": "11111 10000 11110 00001 00001 10001 01110",
    "6": "00110 01000 10000 11110 10001 10001 01110", "7": "11111 00001 00010 00100 01000 01000 01000",
    "8": "01110 10001 10001 01110 10001 10001 01110", "9": "01110 10001 10001 01111 00001 00010 01100",
    "!": "00100 00100 00100 00100 00100 00000 00100", ":": "00000 00100 00100 00000 00100 00100 00000",
    "+": "00000 00100 00100 11111 00100 00100 00000", "-": "00000 00000 00000 11111 00000 00000 00000",
    ".": "00000 00000 00000 00000 00000 00100 00100", "/": "00001 00010 00010 00100 01000 01000 10000",
    "'": "00100 00100 01000 00000 00000 00000 00000", "?": "01110 10001 00001 00110 00100 00000 00100",
}


def text_image(text, glyphs, col):
    img = Image.new("RGBA", (len(text) * 6, 7), CLEAR)
    px = img.load()
    for i, ch in enumerate(text):
        for y, row in enumerate(glyphs.get(ch, "").split()):
            for x, bit in enumerate(row):
                if bit == "1":
                    px[i * 6 + x, y] = PAL[col]
    return img


def icon():
    img = Image.new("RGBA", (32, 32), PAL["orange"])
    hero = character("carrier", ("teal", "outline", "skin_mid", ("band", "outline"), True), "down", "run", 0)
    img.alpha_composite(hero, (4, 4))
    return img.resize((128, 128), Image.NEAREST)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    for old in OUT.glob("*.png"):
        old.unlink()
    images = {"carrier": sheet("carrier", ("orange", "outline", "skin_mid", ("band", "outline"), True))}
    hats = {"small": "cap", "medium": "puff", "big": "beanie"}
    for t_i, (team, (jersey, pants)) in enumerate(TEAMS.items()):
        for b_i, body in enumerate(("small", "medium", "big")):
            look = (jersey, pants, SKINS[(t_i + b_i) % 3], (hats[body], "outline" if body == "medium" else pants), False)
            images[f"def_{body}_{team}"] = sheet(body, look)
    images.update({"fx_impact": fx(), "shadow": shadow(), "asphalt": asphalt(),
                   "endzone_far": endzone("teal", "JUKE", FONT), "endzone_near": endzone("orange", "STREET", FONT),
                   "neighbours": neighbours(), "houses": houses(), "props": props(), "icon": icon()})
    order = "".join(FONT)
    colours = ["paint", "outline", "flash", "orange", "teal"]
    font = Image.new("RGBA", (len(order) * 6, 7 * len(colours)), CLEAR)
    for i, col in enumerate(colours):
        font.paste(text_image(order, FONT, col), (0, i * 7))
    images["font"] = font
    for name, img in images.items():
        img.save(OUT / f"{name}.png", optimize=True)
    meta = {"frame": FRAME, "rows_per_facing": ROWS,
            "anims": {k: {"row": r, "frames": n, "fps": f} for k, (r, n, f) in ANIMS.items()},
            "font": {"chars": order, "w": 6, "h": 7, "colours": colours}}
    (OUT / "sprites.json").write_text(json.dumps(meta, indent=1) + "\n")
    total = sum(p.stat().st_size for p in OUT.glob("*.png"))
    print(f"{len(images)} images, {total / 1024:.1f} KB in {OUT}")


if __name__ == "__main__":
    main()
