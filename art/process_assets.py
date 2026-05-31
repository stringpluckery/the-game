#!/usr/bin/env python3
"""
Take selected Kenney CC0 sprites and recolor them to our eerie teal/amber palette.
Outputs to art/processed/ for Godot to load.

License: source assets are Kenney CC0 (kenney.nl). Output derivatives are also CC0.
"""

import os
from PIL import Image

ROOT = os.path.dirname(os.path.abspath(__file__))
SRC_TILES = os.path.join(ROOT, "kenney", "top-down-shooter", "PNG", "Tiles")
SRC_CHARS = os.path.join(ROOT, "kenney", "top-down-shooter", "PNG")
OUT_DIR = os.path.join(ROOT, "processed")
OUT_TILES = os.path.join(OUT_DIR, "tiles")
OUT_CREW = os.path.join(OUT_DIR, "crew")
OUT_FX = os.path.join(OUT_DIR, "fx")
for d in (OUT_DIR, OUT_TILES, OUT_CREW, OUT_FX):
    os.makedirs(d, exist_ok=True)

# ---- Eerie recolor pass ------------------------------------------------------
# Kenney's pack uses bright orange trim + light gray floors. We shift toward
# dim amber + cold teal-gray, with overall darkening.
#
# Strategy: per-pixel HSL adjustment + selective hue remap on the orange/teal.

def eerie_recolor(img):
    """Recolor a PIL image to eerie teal/amber palette. Returns new RGBA image."""
    img = img.convert("RGBA")
    px = img.load()
    W, H = img.size
    for y in range(H):
        for x in range(W):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            # Convert to HSL approximation; we just need luminance + hue family
            mx = max(r, g, b)
            mn = min(r, g, b)
            lum = (mx + mn) / 2.0
            # Classify which "Kenney color" this is roughly
            is_orange = r > 160 and g < 160 and b < 90 and (r - b) > 80
            is_orange_dark = 100 < r < 200 and 50 < g < 130 and b < 80
            is_gray_floor = abs(r - g) < 30 and abs(g - b) < 30 and 40 < lum < 130
            is_gray_dark = abs(r - g) < 30 and abs(g - b) < 30 and lum < 50
            is_white = r > 220 and g > 220 and b > 220
            is_green = g > 140 and r < 130 and b < 100
            is_blue = b > 140 and r < 130
            if is_orange:
                # dim amber
                nr, ng, nb = 154, 96, 38
            elif is_orange_dark:
                nr, ng, nb = 108, 64, 24
            elif is_gray_floor:
                # cold teal-gray, darkened
                shift = (lum - 80) * 0.5
                nr = int(46 + shift)
                ng = int(58 + shift)
                nb = int(68 + shift)
            elif is_gray_dark:
                nr, ng, nb = 22, 28, 34
            elif is_white:
                # warm amber for screens/highlights
                nr, ng, nb = 220, 178, 110
            elif is_green:
                # console green stays but darker, more sickly
                nr, ng, nb = 60, 130, 84
            elif is_blue:
                nr, ng, nb = 68, 120, 156
            else:
                # general dim/desat shift toward teal
                avg = (r + g + b) // 3
                nr = max(0, int(avg * 0.65 + r * 0.25))
                ng = max(0, int(avg * 0.75 + g * 0.20))
                nb = max(0, int(avg * 0.85 + b * 0.15))
            px[x, y] = (
                max(0, min(255, nr)),
                max(0, min(255, ng)),
                max(0, min(255, nb)),
                a,
            )
    return img


def load_tile(tile_id):
    path = os.path.join(SRC_TILES, f"tile_{tile_id:02d}.png")
    return Image.open(path)


# ---- Tile picks --------------------------------------------------------------
# Curated subset for ship interior. Original Kenney IDs noted in comments.
TILE_PICKS = {
    "floor":         88,    # plain gray w/ subtle center pin
    "floor_b":       38,    # same family, alternate
    "floor_grate":  359,    # round vent — for engines/oxygen
    "floor_panel":  296,    # console-looking panel
    "wall_top":     136,    # orange edge top
    "wall_bot":     147,    # orange edge bottom
    "wall_left":    138,    # orange edge left
    "wall_right":   146,    # orange edge right
    "corner_tl":    140,    # orange L top-left
    "corner_tr":    144,    # orange L top-right
    "corner_bl":    152,    # orange L bottom-left
    "corner_br":    154,    # orange L bottom-right
    "console":      297,    # 2x2 console with 4 buttons — system indicator
    "bunk":         105,    # bed — medbay indicator
    "reactor":      316,    # orange portal/reactor core
    "crate":        156,    # cargo crate — generic loose decoration
    "hatch":        198,    # round hatch — door
}

print("Processing tiles...")
for name, tile_id in TILE_PICKS.items():
    try:
        src = load_tile(tile_id)
    except FileNotFoundError:
        print(f"  ! missing tile_{tile_id}: skip {name}")
        continue
    out = eerie_recolor(src)
    out.save(os.path.join(OUT_TILES, f"{name}.png"))
    print(f"  {name:14s} (tile_{tile_id}) -> {name}.png")

# ---- Crew picks --------------------------------------------------------------
# Five distinct character types so crew look distinguishable.
# Each gets recolored with a slight tint.

CREW_SOURCES = [
    ("crew_pilot",     "Man Blue/manBlue_stand.png",        (210, 170, 90)),    # amber
    ("crew_engineer",  "Man Brown/manBrown_stand.png",      (110, 180, 130)),   # green
    ("crew_weapons",   "Hitman 1/hitman1_stand.png",        (200, 100, 90)),    # red
    ("crew_medic",     "Woman Green/womanGreen_stand.png",  (190, 150, 200)),   # violet
    ("crew_misc",      "Survivor 1/survivor1_stand.png",    (130, 170, 200)),   # blue
]

def tint(img, color, strength=0.55):
    """Apply a color tint to non-transparent pixels."""
    img = img.convert("RGBA")
    px = img.load()
    cr, cg, cb = color
    W, H = img.size
    for y in range(H):
        for x in range(W):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            nr = int(r * (1 - strength) + cr * strength)
            ng = int(g * (1 - strength) + cg * strength)
            nb = int(b * (1 - strength) + cb * strength)
            px[x, y] = (
                max(0, min(255, nr)),
                max(0, min(255, ng)),
                max(0, min(255, nb)),
                a,
            )
    return img


print("\nProcessing crew sprites...")
for out_name, rel_path, color in CREW_SOURCES:
    src_path = os.path.join(SRC_CHARS, rel_path)
    if not os.path.exists(src_path):
        print(f"  ! missing {rel_path}: skip {out_name}")
        continue
    src = Image.open(src_path)
    out = eerie_recolor(src)
    out = tint(out, color, strength=0.35)
    out.save(os.path.join(OUT_CREW, f"{out_name}.png"))
    print(f"  {out_name:14s} ({rel_path}) -> {out_name}.png")

print("\nDONE")
