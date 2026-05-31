#!/usr/bin/env python3
"""Create a labeled grid preview of Kenney tiles so we can pick by ID."""
import os
from PIL import Image, ImageDraw

SRC = os.path.join(os.path.dirname(os.path.abspath(__file__)),
	"kenney", "top-down-shooter", "PNG", "Tiles")
OUT_DIR = os.path.dirname(os.path.abspath(__file__))

# Build a grid: each tile shown with its tile_NN label below it.
tiles = sorted(
	[f for f in os.listdir(SRC) if f.startswith("tile_") and f.endswith(".png")],
	key=lambda f: int(f.replace("tile_", "").replace(".png", "")))

# Pages of 256 tiles each (16 wide x 16 tall)
PER_ROW = 16
TILE_DRAW = 64
LABEL_H = 14
CELL = TILE_DRAW + LABEL_H + 2

def render_page(file_list, page_num):
	rows = (len(file_list) + PER_ROW - 1) // PER_ROW
	W = PER_ROW * CELL
	H = rows * CELL
	img = Image.new("RGB", (W, H), (20, 24, 28))
	d = ImageDraw.Draw(img)
	for idx, name in enumerate(file_list):
		col = idx % PER_ROW
		row = idx // PER_ROW
		x = col * CELL
		y = row * CELL
		t = Image.open(os.path.join(SRC, name))
		if t.mode != "RGBA":
			t = t.convert("RGBA")
		img.paste(t, (x, y), t)
		label = name.replace("tile_", "").replace(".png", "")
		d.text((x + 2, y + TILE_DRAW), label, fill=(220, 200, 100))
	out = os.path.join(OUT_DIR, f"tiles_page_{page_num}.png")
	img.save(out)
	print(f"Wrote {out} ({len(file_list)} tiles)")

PAGE_SIZE = 16 * 8  # 128 per page
for i, start in enumerate(range(0, len(tiles), PAGE_SIZE)):
	page = tiles[start:start + PAGE_SIZE]
	render_page(page, i + 1)
