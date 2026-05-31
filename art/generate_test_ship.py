#!/usr/bin/env python3
"""
Procedural pixel-art ship generator — proof of concept.
Generates a single player ship sprite (CRADLE-7) to art/test_ship.png.
Run from this folder: python generate_test_ship.py
"""

import os
import random
import math
from PIL import Image, ImageDraw

OUT_DIR = os.path.dirname(os.path.abspath(__file__))
OUT_PATH = os.path.join(OUT_DIR, "test_ship.png")
SCALE_OUT_PATH = os.path.join(OUT_DIR, "test_ship_x4.png")

W, H = 256, 192

# ---- Limited, deliberate palette ---------------------------------------------
# Eerie cold-metal teal + warm window/rust accents
P = {
    "void":      (10, 14, 18),
    "outline":   (14, 18, 24),
    "hull_d":    (38, 48, 58),
    "hull":      (60, 74, 86),
    "hull_l":    (84, 100, 114),
    "metal_h":   (118, 134, 148),
    "plate_seam":(28, 36, 44),
    "floor_d":   (32, 40, 48),
    "floor":     (48, 58, 68),
    "floor_l":   (66, 78, 90),
    "wall":      (44, 54, 64),
    "wall_d":    (24, 30, 38),
    "patch":     (72, 58, 50),
    "rust_d":    (86, 48, 28),
    "rust":      (132, 74, 34),
    "scorch":    (28, 22, 22),
    "win_d":     (132, 84, 40),
    "win":       (216, 152, 60),
    "win_h":     (244, 196, 96),
    "led_g":     (78, 156, 96),
    "led_r":     (172, 60, 44),
    "led_b":     (72, 144, 188),
    "pipe":      (52, 44, 38),
}

img = Image.new("RGB", (W, H), P["void"])
draw = ImageDraw.Draw(img)


def rect(x1, y1, x2, y2, color):
    if x2 <= x1 or y2 <= y1:
        return
    draw.rectangle([(x1, y1), (x2 - 1, y2 - 1)], fill=color)


def put(x, y, color):
    if 0 <= x < W and 0 <= y < H:
        img.putpixel((x, y), color)


# ---- Step 1: Main hull body --------------------------------------------------
# Hull is a long horizontal capsule with a tapered bow on the right and engine
# pods on the left.  Asymmetric — a dorsal bridge dome sits forward of center.

# Base hull rectangle
rect(28, 32, 228, 160, P["hull"])

# Edges (top / bottom darker bands for depth)
rect(28, 32, 228, 34, P["hull_d"])
rect(28, 158, 228, 160, P["hull_d"])
rect(28, 32, 30, 160, P["hull_d"])
rect(226, 32, 228, 160, P["hull_d"])

# Highlight band — single-pixel top edge
rect(30, 34, 226, 35, P["hull_l"])

# ---- Step 2: Bow taper (front of ship, right side) ---------------------------
# Stepped pixel-art ramp on top
for i, (yi, height) in enumerate([(40, 7), (48, 5), (56, 4), (62, 4), (68, 3), (72, 2)]):
    rect(228 + i * 2, yi, 240 + i * 2, yi + height + 6, P["hull"])
# Stepped ramp on bottom (mirror)
for i, (yi, height) in enumerate([(112, 7), (120, 5), (126, 4), (130, 4), (134, 3), (136, 2)]):
    rect(228 + i * 2, yi - height, 240 + i * 2, yi, P["hull"])
# Forward weapon mount tip
rect(238, 86, 252, 108, P["hull_d"])
rect(240, 88, 250, 106, P["hull"])
rect(248, 92, 254, 102, P["hull_d"])
# Gun barrel
rect(252, 94, 260, 100, P["pipe"])
rect(258, 95, 262, 99, P["wall_d"])

# ---- Step 3: Engine pods (rear, left) ----------------------------------------
def engine_pod(top_y):
    # housing
    rect(10, top_y, 30, top_y + 22, P["hull_d"])
    rect(12, top_y + 2, 28, top_y + 20, P["hull"])
    # cooling fins
    for i in range(3):
        rect(16 + i * 4, top_y - 2, 18 + i * 4, top_y + 2, P["metal_h"])
    # nozzle
    rect(4, top_y + 6, 12, top_y + 16, P["rust_d"])
    rect(2, top_y + 9, 6, top_y + 13, P["win"])
    rect(0, top_y + 10, 4, top_y + 12, P["win_h"])
    # heat scorch around nozzle
    for _ in range(8):
        sx = random.randint(4, 12)
        sy = random.randint(top_y + 2, top_y + 20)
        if random.random() < 0.6:
            put(sx, sy, P["scorch"])


random.seed(11)
engine_pod(58)
engine_pod(112)

# ---- Step 4: Bridge dome (top center, slightly forward) ----------------------
# Round-cornered raised section with viewports
DX1, DY1, DX2, DY2 = 112, 12, 152, 32
rect(DX1, DY1, DX2, DY2, P["hull_l"])
rect(DX1, DY1, DX2, DY1 + 2, P["hull_d"])
rect(DX1, DY1, DX1 + 2, DY2, P["hull_d"])
rect(DX2 - 2, DY1, DX2, DY2, P["hull_d"])
# Round the top corners by 1 px
put(DX1, DY1, P["void"])
put(DX2 - 1, DY1, P["void"])
# Viewport stripe
rect(DX1 + 4, DY1 + 6, DX2 - 4, DY1 + 14, P["win_d"])
rect(DX1 + 5, DY1 + 7, DX2 - 5, DY1 + 11, P["win"])
rect(DX1 + 5, DY1 + 7, DX2 - 5, DY1 + 8, P["win_h"])
# Bridge LEDs
put(DX1 + 8, DY1 + 12, P["led_g"])
put(DX1 + 14, DY1 + 12, P["led_r"])
put(DX1 + 22, DY1 + 12, P["led_g"])
put(DX1 + 30, DY1 + 12, P["led_b"])

# ---- Step 5: Antennas / sensor masts -----------------------------------------
def mast(x, height, has_dish=False):
    for i in range(height):
        put(x, 12 - i, P["outline"])
        put(x + 1, 12 - i, P["wall_d"])
    if has_dish:
        rect(x - 3, 12 - height - 3, x + 4, 12 - height, P["metal_h"])
        rect(x - 2, 12 - height - 2, x + 3, 12 - height - 1, P["hull_d"])


mast(68, 8, has_dish=True)
mast(86, 6)
mast(176, 6)
mast(198, 10, has_dish=True)

# ---- Step 6: Rooms (interior floors) -----------------------------------------
# Two columns of 3 rooms each, separated by a central spine corridor.
ROOMS = [
    # (x1, y1, x2, y2, label, accent_color)
    (40,  40, 102, 76,  "PLOT", P["led_g"]),
    (40,  84, 102, 120, "MED",  P["led_r"]),
    (40, 128, 102, 154, "ENG",  P["led_b"]),
    (154, 40, 216, 76,  "WPN",  P["led_r"]),
    (154, 84, 216, 120, "O2",   P["led_g"]),
    (154,128, 216, 154, "SLD",  P["led_b"]),
]

# Central spine / corridor between the room columns
rect(102, 40, 154, 154, P["wall_d"])
rect(106, 44, 150, 150, P["floor_d"])
# Floor diamond plating in corridor — visible texture
for cy in range(48, 150, 4):
    for cx in range(108, 150, 4):
        put(cx, cy, P["floor"])
        put(cx + 1, cy + 1, P["floor"])
# Corridor ceiling lights
for cy in range(54, 150, 18):
    put(127, cy, P["win"])
    put(128, cy, P["win_h"])
    put(129, cy, P["win"])

# Each room
for (x1, y1, x2, y2, label, accent) in ROOMS:
    # Floor (mid)
    rect(x1, y1, x2, y2, P["floor"])
    # Top-left highlight
    rect(x1, y1, x2, y1 + 1, P["floor_l"])
    rect(x1, y1, x1 + 1, y2, P["floor_l"])
    # Bottom-right shadow
    rect(x1, y2 - 1, x2, y2, P["floor_d"])
    rect(x2 - 1, y1, x2, y2, P["floor_d"])
    # Floor tile pattern: 2x2 dot grid every 8 px
    for ty in range(y1 + 5, y2 - 4, 8):
        for tx in range(x1 + 5, x2 - 4, 8):
            put(tx, ty, P["floor_d"])
            put(tx + 1, ty + 1, P["floor_d"])
    # Console: small panel near the center
    cx = (x1 + x2) // 2
    cy = (y1 + y2) // 2
    # base
    rect(cx - 8, cy - 5, cx + 8, cy + 5, P["wall_d"])
    rect(cx - 7, cy - 4, cx + 7, cy + 4, P["wall"])
    rect(cx - 7, cy - 4, cx + 7, cy - 3, P["metal_h"])
    # LEDs row
    leds = [accent, P["win"], accent, P["win"], P["led_b"]]
    for i, c in enumerate(leds):
        put(cx - 5 + i * 3, cy, c)
        put(cx - 5 + i * 3, cy + 1, c)
    # screen glow
    put(cx + 6, cy - 1, P["led_g"])

# ---- Step 7: Walls around rooms ----------------------------------------------
for (x1, y1, x2, y2, *_rest) in ROOMS:
    # Outer wall (2 px thick): darker outer ring + lighter inner trim
    draw.rectangle([(x1 - 2, y1 - 2), (x2 + 1, y2 + 1)], outline=P["wall_d"])
    draw.rectangle([(x1 - 1, y1 - 1), (x2, y2)], outline=P["wall"])
    # Door opening on the corridor-facing side
    cy = (y1 + y2) // 2
    if x1 < 128:  # left column → right wall has door
        rect(x2 - 1, cy - 3, x2 + 2, cy + 3, P["floor_d"])
        put(x2, cy - 4, P["led_g"])  # door indicator light
        put(x2, cy + 3, P["led_g"])
    else:         # right column → left wall has door
        rect(x1 - 2, cy - 3, x1 + 1, cy + 3, P["floor_d"])
        put(x1 - 1, cy - 4, P["led_g"])
        put(x1 - 1, cy + 3, P["led_g"])

# ---- Step 8: Hull plating seams + rivets -------------------------------------
# Horizontal seams across the hull (avoid rooms — they have their own floor)
def is_on_floor(px, py):
    for (x1, y1, x2, y2, *_rest) in ROOMS:
        if x1 - 2 <= px <= x2 + 1 and y1 - 2 <= py <= y2 + 1:
            return True
    # corridor
    if 102 <= px <= 154 and 40 <= py <= 154:
        return True
    return False


for seam_y in [50, 88, 126]:
    for sx in range(32, 226, 1):
        if not is_on_floor(sx, seam_y):
            put(sx, seam_y, P["plate_seam"])

# Vertical seams
for seam_x in [60, 90, 166, 196]:
    for sy in range(32, 160, 1):
        if not is_on_floor(seam_x, sy):
            put(seam_x, sy, P["plate_seam"])

# Rivets at intersections (and a few extras)
rivet_pts = [(seam_x, seam_y) for seam_x in [60, 90, 166, 196] for seam_y in [50, 88, 126]]
random.seed(99)
for _ in range(20):
    rx = random.randint(40, 220)
    ry = random.randint(40, 156)
    if not is_on_floor(rx, ry):
        rivet_pts.append((rx, ry))
for (rx, ry) in rivet_pts:
    put(rx, ry, P["metal_h"])
    put(rx + 1, ry, P["wall_d"])
    put(rx, ry + 1, P["wall_d"])

# ---- Step 9: Weathering + patches --------------------------------------------
# Rust splotches scattered across the hull (avoiding floors)
random.seed(7)
for _ in range(34):
    rx = random.randint(32, 224)
    ry = random.randint(34, 158)
    if is_on_floor(rx, ry):
        continue
    size = random.choice([1, 1, 2, 2, 3])
    base = random.choice([P["rust_d"], P["rust"], P["patch"]])
    for dx in range(-size, size + 1):
        for dy in range(-size, size + 1):
            if dx * dx + dy * dy <= size * size and random.random() < 0.7:
                px = rx + dx
                py = ry + dy
                if not is_on_floor(px, py):
                    put(px, py, base)

# A diagonal scorch scar across the front-upper hull (combat damage)
random.seed(3)
sx0, sy0 = 174, 60
for i in range(42):
    jx = random.choice([-1, 0, 0, 0, 1])
    jy = random.choice([-1, 0, 0, 1])
    px = sx0 + i + jx
    py = sy0 + i // 3 + jy
    if not is_on_floor(px, py):
        put(px, py, P["scorch"])
        if i % 2 == 0:
            put(px + 1, py, P["rust_d"])
        if i % 5 == 0 and not is_on_floor(px, py - 1):
            put(px, py - 1, P["scorch"])

# A patched plate (mismatched, slightly off-color repair)
rect(178, 130, 196, 144, P["patch"])
rect(178, 130, 196, 131, P["wall_d"])
# rivets around the patch
for px in [178, 184, 190, 196]:
    put(px, 130, P["metal_h"])
    put(px, 144, P["metal_h"])
for py in [130, 136, 144]:
    put(178, py, P["metal_h"])
    put(196, py, P["metal_h"])

# ---- Step 10: Hull outline (dark border against void) ------------------------
NON_HULL = {P["void"]}
hull_pixels = set()
for y in range(H):
    for x in range(W):
        if img.getpixel((x, y)) not in NON_HULL:
            hull_pixels.add((x, y))

outline_pixels = []
for (x, y) in hull_pixels:
    for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]:
        if 0 <= nx < W and 0 <= ny < H and img.getpixel((nx, ny)) == P["void"]:
            outline_pixels.append((nx, ny))
for (x, y) in outline_pixels:
    img.putpixel((x, y), P["outline"])

# Make image transparent where void
img_rgba = img.convert("RGBA")
data = img_rgba.getdata()
new_data = []
for px in data:
    if px[:3] == P["void"]:
        new_data.append((0, 0, 0, 0))
    elif px[:3] == P["outline"]:
        new_data.append((P["outline"][0], P["outline"][1], P["outline"][2], 255))
    else:
        new_data.append(px)
img_rgba.putdata(new_data)
img_rgba.save(OUT_PATH)

# Also save a 4x scaled-up preview for inspection
scaled = img_rgba.resize((W * 4, H * 4), Image.NEAREST)
scaled.save(SCALE_OUT_PATH)

print(f"Wrote {OUT_PATH}")
print(f"Wrote {SCALE_OUT_PATH} (4x preview)")
