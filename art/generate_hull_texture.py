#!/usr/bin/env python3
"""
Generate a hull plating texture for the ship's main baseplate.
Hex panels + bolts + scratches + weathering + maintenance hatches.

Palette tokens match STYLE_GUIDE.md §2.
Output: art/processed/hulls/hull_plating.png
"""
import os
import math
import random
from PIL import Image, ImageDraw, ImageFilter

OUT_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "processed", "hulls")
os.makedirs(OUT_DIR, exist_ok=True)

W, H = 1024, 1024

# Style-guide palette
P = {
    "hull_dark":   (32, 40, 48),
    "hull_base_a": (44, 56, 68),
    "hull_base_b": (38, 50, 62),
    "hull_base_c": (50, 62, 74),
    "hull_mid":    (66, 82, 96),
    "hull_high":   (94, 110, 124),
    "seam_dark":   (16, 22, 28),
    "rust_dark":   (90, 50, 30),
    "rust_med":    (130, 78, 42),
    "patch":       (74, 60, 50),
    "scorch":      (26, 22, 18),
    "bolt":        (120, 138, 148),
    "bolt_shadow": (22, 28, 34),
}

img = Image.new("RGB", (W, H), P["hull_base_a"])
d = ImageDraw.Draw(img)


def put(x, y, color):
    if 0 <= x < W and 0 <= y < H:
        img.putpixel((x, y), color)


# ---- Step 1: hex panel grid (pointy-top hexagons) ---------------------------
random.seed(7)
HEX_R = 52  # circumradius
HEX_H = int(HEX_R * 1.5)          # vertical spacing between rows
HEX_W = int(HEX_R * math.sqrt(3)) # horizontal spacing between columns

def pointy_hex_corners(cx, cy, r):
    pts = []
    for i in range(6):
        ang = math.radians(60 * i - 30)
        pts.append((cx + r * math.cos(ang), cy + r * math.sin(ang)))
    return pts

# Hex grid covering the texture
rows = (H // HEX_H) + 2
cols = (W // HEX_W) + 2
for ri in range(-1, rows):
    for ci in range(-1, cols):
        cx = ci * HEX_W + (HEX_W // 2 if ri % 2 else 0)
        cy = ri * HEX_H
        # Slight per-panel color variation
        roll = random.random()
        if roll < 0.50:
            base = P["hull_base_a"]
        elif roll < 0.78:
            base = P["hull_base_b"]
        elif roll < 0.93:
            base = P["hull_base_c"]
        else:
            base = P["hull_dark"]
        corners = pointy_hex_corners(cx, cy, HEX_R - 2)
        d.polygon(corners, fill=base, outline=P["seam_dark"])
        # Bolt at center occasionally (sparse)
        if random.random() < 0.18:
            d.ellipse((cx - 3, cy - 3, cx + 3, cy + 3),
                      fill=P["bolt"], outline=P["bolt_shadow"])

# ---- Step 2: panel seam reinforcement (darker thicker seams on a subset) -----
random.seed(13)
# Run a few continuous straight seams across the surface (suggests structural ribs)
for _ in range(5):
    is_horiz = random.random() < 0.5
    if is_horiz:
        y = random.randint(80, H - 80)
        d.line([(0, y), (W, y)], fill=P["seam_dark"], width=2)
        # Bolts along the seam
        for bx in range(40, W, random.randint(80, 130)):
            d.ellipse((bx - 3, y - 3, bx + 3, y + 3),
                      fill=P["bolt"], outline=P["bolt_shadow"])
    else:
        x = random.randint(80, W - 80)
        d.line([(x, 0), (x, H)], fill=P["seam_dark"], width=2)
        for by in range(40, H, random.randint(80, 130)):
            d.ellipse((x - 3, by - 3, x + 3, by + 3),
                      fill=P["bolt"], outline=P["bolt_shadow"])

# ---- Step 3: maintenance hatches (darker bolted rectangles) ------------------
random.seed(31)
for _ in range(5):
    hw = random.randint(70, 130)
    hh = random.randint(60, 110)
    hx = random.randint(40, W - hw - 40)
    hy = random.randint(40, H - hh - 40)
    d.rectangle([(hx, hy), (hx + hw, hy + hh)],
                fill=P["hull_dark"], outline=P["seam_dark"])
    # Bolts at corners
    for bx in [hx + 6, hx + hw - 6]:
        for by in [hy + 6, hy + hh - 6]:
            d.ellipse((bx - 4, by - 4, bx + 4, by + 4),
                      fill=P["bolt"], outline=P["bolt_shadow"])
    # Slot in middle
    d.rectangle([(hx + hw // 2 - 10, hy + hh // 2 - 2),
                 (hx + hw // 2 + 10, hy + hh // 2 + 2)],
                fill=P["seam_dark"])

# ---- Step 4: weathering — rust patches (asymmetric, organic) -----------------
random.seed(53)
for _ in range(28):
    rx = random.randint(0, W - 1)
    ry = random.randint(0, H - 1)
    size = random.randint(10, 36)
    rust = random.choice([P["rust_dark"], P["rust_med"]])
    for dx in range(-size, size + 1):
        for dy in range(-size, size + 1):
            d_sq = dx * dx + dy * dy
            if d_sq <= size * size:
                p = 1.0 - d_sq / float(size * size)
                if random.random() < p * 0.55:
                    put(rx + dx, ry + dy, rust)

# ---- Step 5: scorch / damage scars (diagonal strikes) ------------------------
random.seed(73)
for _ in range(4):
    sx = random.randint(60, W - 60)
    sy = random.randint(60, H - 60)
    length = random.randint(80, 220)
    angle = random.uniform(0, math.pi * 2)
    dx = math.cos(angle); dy = math.sin(angle)
    for i in range(length):
        px = int(sx + dx * i)
        py = int(sy + dy * i)
        jit_x = random.choice([-1, 0, 0, 1])
        jit_y = random.choice([-1, 0, 0, 1])
        put(px + jit_x, py + jit_y, P["scorch"])
        if random.random() < 0.25:
            put(px + jit_x * 2, py + jit_y * 2, P["rust_dark"])

# ---- Step 6: scratch lines (lighter wear marks) ------------------------------
random.seed(101)
for _ in range(60):
    sx = random.randint(0, W - 1)
    sy = random.randint(0, H - 1)
    length = random.randint(8, 40)
    angle = random.uniform(0, math.pi * 2)
    dx = math.cos(angle); dy = math.sin(angle)
    for i in range(length):
        px = int(sx + dx * i)
        py = int(sy + dy * i)
        if random.random() < 0.7:
            put(px, py, P["hull_high"])

# ---- Step 7: a single mismatched repair patch (asymmetric character) ---------
random.seed(199)
patch_x = random.randint(W // 2, W - 150)
patch_y = random.randint(H // 2, H - 150)
patch_w = 110
patch_h = 80
d.rectangle([(patch_x, patch_y), (patch_x + patch_w, patch_y + patch_h)],
            fill=P["patch"])
# Crude weld bead around the patch
d.rectangle([(patch_x, patch_y), (patch_x + patch_w, patch_y + patch_h)],
            outline=P["rust_med"], width=2)
# Asymmetric bolts (some at edges)
for n in range(6):
    bx = patch_x + random.randint(8, patch_w - 8)
    by = patch_y + random.randint(8, patch_h - 8)
    d.ellipse((bx - 3, by - 3, bx + 3, by + 3),
              fill=P["bolt"], outline=P["bolt_shadow"])

# ---- Step 8: subtle vignette for texel-density variation ---------------------
# Very light darkening at the very corners — adds visual interest at tile borders.
img2 = Image.new("RGB", (W, H), (0, 0, 0))
img2_d = ImageDraw.Draw(img2)
# Draw a soft white ellipse in the center
img2_d.ellipse((-200, -200, W + 200, H + 200), fill=(255, 255, 255))
img2 = img2.filter(ImageFilter.GaussianBlur(radius=80))
# Multiply mask onto img (darken corners ~5%)
pix1 = img.load()
pix2 = img2.load()
for y in range(H):
    for x in range(W):
        r1, g1, b1 = pix1[x, y]
        m = pix2[x, y][0] / 255.0
        m = 0.95 + m * 0.05  # bias so we don't darken too much
        pix1[x, y] = (
            max(0, min(255, int(r1 * m))),
            max(0, min(255, int(g1 * m))),
            max(0, min(255, int(b1 * m))),
        )

out_path = os.path.join(OUT_DIR, "hull_plating.png")
img.save(out_path)
print(f"Wrote {out_path} ({W}x{H})")
