#!/usr/bin/env python3
"""Compose a single preview image showing all processed assets, 4x upscaled."""
import os
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.abspath(__file__))
PROC = os.path.join(ROOT, "processed")
SCALE = 4

tiles = sorted(os.listdir(os.path.join(PROC, "tiles")))
crew  = sorted(os.listdir(os.path.join(PROC, "crew")))

CELL = 64 * SCALE + 20
PER_ROW = 6
W = PER_ROW * CELL
rows_tiles = (len(tiles) + PER_ROW - 1) // PER_ROW
rows_crew  = (len(crew)  + PER_ROW - 1) // PER_ROW
H = (rows_tiles + rows_crew + 1) * CELL

img = Image.new("RGB", (W, H), (8, 12, 16))
d = ImageDraw.Draw(img)

def place(file_list, src_dir, row_offset):
	for i, name in enumerate(file_list):
		col = i % PER_ROW
		row = i // PER_ROW + row_offset
		x = col * CELL + 10
		y = row * CELL + 10
		s = Image.open(os.path.join(src_dir, name)).convert("RGBA")
		s = s.resize((s.size[0] * SCALE, s.size[1] * SCALE), Image.NEAREST)
		img.paste(s, (x, y), s)
		d.text((x, y + 64 * SCALE + 2), name, fill=(220, 200, 120))

place(tiles, os.path.join(PROC, "tiles"), 0)
# Separator label
sep_y = rows_tiles * CELL
d.text((10, sep_y + 4), "--- CREW ---", fill=(220, 180, 120))
place(crew, os.path.join(PROC, "crew"), rows_tiles + 1)

out = os.path.join(ROOT, "processed_preview.png")
img.save(out)
print(f"Wrote {out}")
