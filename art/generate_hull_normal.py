#!/usr/bin/env python3
"""
Generate a tangent-space normal map for the hull plating, derived from a
height field matching the hex panel + bolt + hatch + seam pattern.

Output: art/processed/hulls/hull_plating_normal.png (1024x1024)
"""
import os
import math
import random
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

OUT_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "processed", "hulls")
os.makedirs(OUT_DIR, exist_ok=True)

W, H = 1024, 1024

# ============================================================
# Step 1: build the HEIGHT field (grayscale image, 128 = neutral)
# Higher = raised surface; lower = recess. We mirror the same
# panel/bolt/hatch layout as the albedo texture so they align.
# ============================================================
height = Image.new("L", (W, H), 128)
d = ImageDraw.Draw(height)

random.seed(7)
HEX_R = 52
HEX_H_SPACING = int(HEX_R * 1.5)
HEX_V_SPACING = int(HEX_R * math.sqrt(3))


def pointy_hex_corners(cx, cy, r):
	pts = []
	for i in range(6):
		ang = math.radians(60 * i - 30)
		pts.append((cx + r * math.cos(ang), cy + r * math.sin(ang)))
	return pts


# Hex panels — slight subtle variation in height between panels
rows = (H // HEX_H_SPACING) + 2
cols = (W // HEX_V_SPACING) + 2
panel_heights = []
for ri in range(-1, rows):
	for ci in range(-1, cols):
		cx = ci * HEX_V_SPACING + (HEX_V_SPACING // 2 if ri % 2 else 0)
		cy = ri * HEX_H_SPACING
		# Slight per-panel height: most at neutral (128), some +/-
		roll = random.random()
		if roll < 0.6:
			h = 134
		elif roll < 0.85:
			h = 130
		else:
			h = 122
		corners = pointy_hex_corners(cx, cy, HEX_R - 1)
		d.polygon(corners, fill=h)
		panel_heights.append((cx, cy, h))

# Etch hex SEAMS as deep grooves (lower height)
random.seed(7)
for ri in range(-1, rows):
	for ci in range(-1, cols):
		cx = ci * HEX_V_SPACING + (HEX_V_SPACING // 2 if ri % 2 else 0)
		cy = ri * HEX_H_SPACING
		corners = pointy_hex_corners(cx, cy, HEX_R - 1)
		d.polygon(corners, outline=92, width=2)

# Bolts — small RAISED bumps (use lighter ellipses)
random.seed(7)
for ri in range(-1, rows):
	for ci in range(-1, cols):
		cx = ci * HEX_V_SPACING + (HEX_V_SPACING // 2 if ri % 2 else 0)
		cy = ri * HEX_H_SPACING
		if random.random() < 0.18:
			# Soft round bump — paint center brighter
			d.ellipse((cx - 3, cy - 3, cx + 3, cy + 3), fill=168)
			d.ellipse((cx - 2, cy - 2, cx + 2, cy + 2), fill=180)

# Long structural seams as deep grooves
random.seed(13)
for _ in range(5):
	if random.random() < 0.5:
		y = random.randint(80, H - 80)
		d.line([(0, y), (W, y)], fill=92, width=2)
		for bx in range(40, W, random.randint(80, 130)):
			d.ellipse((bx - 3, y - 3, bx + 3, y + 3), fill=180)
	else:
		x = random.randint(80, W - 80)
		d.line([(x, 0), (x, H)], fill=92, width=2)
		for by in range(40, H, random.randint(80, 130)):
			d.ellipse((x - 3, by - 3, x + 3, by + 3), fill=180)

# Maintenance hatches — recessed plates
random.seed(31)
for _ in range(5):
	hw = random.randint(70, 130)
	hh = random.randint(60, 110)
	hx = random.randint(40, W - hw - 40)
	hy = random.randint(40, H - hh - 40)
	d.rectangle([(hx, hy), (hx + hw, hy + hh)], fill=112, outline=78, width=2)
	# Slot in the middle (deep)
	d.rectangle([(hx + hw // 2 - 10, hy + hh // 2 - 2),
				 (hx + hw // 2 + 10, hy + hh // 2 + 2)], fill=76)
	# Corner bolts (raised)
	for bx in [hx + 6, hx + hw - 6]:
		for by in [hy + 6, hy + hh - 6]:
			d.ellipse((bx - 4, by - 4, bx + 4, by + 4), fill=174)

# One mismatched repair patch — slightly raised, weld bead around the edge
random.seed(199)
patch_x = random.randint(W // 2, W - 150)
patch_y = random.randint(H // 2, H - 150)
patch_w, patch_h = 110, 80
d.rectangle([(patch_x, patch_y), (patch_x + patch_w, patch_y + patch_h)],
			fill=140)
d.rectangle([(patch_x, patch_y), (patch_x + patch_w, patch_y + patch_h)],
			outline=110, width=2)  # weld bead recess

# Slight blur to smooth the steep edges (so normal map isn't jagged)
height = height.filter(ImageFilter.GaussianBlur(radius=0.6))

# ============================================================
# Step 2: HEIGHT → NORMAL map via Sobel gradient
# ============================================================
hgt = np.array(height, dtype=np.float32) / 255.0

# Sobel kernels
sobel_x = np.array([[-1, 0, 1], [-2, 0, 2], [-1, 0, 1]], dtype=np.float32)
sobel_y = np.array([[-1, -2, -1], [0, 0, 0], [1, 2, 1]], dtype=np.float32)


def convolve2d(arr, kernel):
	"""Simple manual 2D convolution using numpy slicing."""
	out = np.zeros_like(arr)
	pad = np.pad(arr, 1, mode="edge")
	for i in range(3):
		for j in range(3):
			out += pad[i:i + arr.shape[0], j:j + arr.shape[1]] * kernel[i, j]
	return out


dx = convolve2d(hgt, sobel_x)
dy = convolve2d(hgt, sobel_y)

# Build tangent-space normals; strength controls how "deep" the bumps feel.
strength = 6.0
nx = -dx * strength
ny = -dy * strength
nz = np.ones_like(nx)
length = np.sqrt(nx * nx + ny * ny + nz * nz)
nx /= length
ny /= length
nz /= length

# Encode [-1,1] → [0,255]
r = ((nx + 1.0) * 0.5 * 255.0).clip(0, 255).astype(np.uint8)
g = ((ny + 1.0) * 0.5 * 255.0).clip(0, 255).astype(np.uint8)
b = ((nz + 1.0) * 0.5 * 255.0).clip(0, 255).astype(np.uint8)

normal_arr = np.stack([r, g, b], axis=-1)
normal_img = Image.fromarray(normal_arr, mode="RGB")
out_path = os.path.join(OUT_DIR, "hull_plating_normal.png")
normal_img.save(out_path)
print(f"Wrote {out_path} ({W}x{H})")
