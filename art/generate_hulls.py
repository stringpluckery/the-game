#!/usr/bin/env python3
"""
Generate ship hull silhouettes that wrap the room area, FTL Kestrel-inspired.
Output: art/processed/hulls/{player,enemy}_hull.png

Each hull PNG is sized larger than the room area so engines / bow / bridge
extend beyond. Ship.gd draws the hull at a known offset so the room tiles
line up with the interior of the hull.
"""
import os
import random
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(ROOT, "processed", "hulls")
os.makedirs(OUT, exist_ok=True)

TILE = 32

# --- Palette (matches our processed tiles) ---
P = {
    "outline":    (10, 14, 20),
    "hull_d":     (22, 30, 38),
    "hull":       (40, 52, 62),
    "hull_l":     (60, 76, 88),
    "metal":      (96, 112, 126),
    "panel_seam": (16, 22, 28),
    "rust_d":     (74, 42, 22),
    "rust":       (122, 72, 32),
    "scorch":     (16, 14, 14),
    "engine_d":   (132, 84, 36),
    "engine":     (216, 152, 60),
    "engine_h":   (244, 196, 96),
    "engine_hh":  (255, 235, 180),
    "led_g":      (60, 130, 84),
    "led_r":      (172, 60, 44),
    "led_b":      (72, 144, 188),
    "patch":      (72, 58, 50),
}


def _alpha(c, a=255):
    return c + (a,)


def _on_hull(img, x, y):
    """True if (x,y) is opaque on the image."""
    if 0 <= x < img.size[0] and 0 <= y < img.size[1]:
        return img.getpixel((x, y))[3] > 0
    return False


def _put(img, x, y, color):
    if 0 <= x < img.size[0] and 0 <= y < img.size[1]:
        img.putpixel((x, y), _alpha(color))


def _put_if_hull(img, x, y, color):
    if _on_hull(img, x, y):
        img.putpixel((x, y), _alpha(color))


def _outline_against_transparent(img, color=P["outline"]):
    W, H = img.size
    edges = []
    for y in range(H):
        for x in range(W):
            if img.getpixel((x, y))[3] == 0:
                # check neighbours
                for nx, ny in [(x-1, y), (x+1, y), (x, y-1), (x, y+1)]:
                    if 0 <= nx < W and 0 <= ny < H and img.getpixel((nx, ny))[3] > 0:
                        edges.append((x, y))
                        break
    for x, y in edges:
        img.putpixel((x, y), _alpha(color))


def _engine(d, img, x_inner_edge, y_center, scale=1.0):
    """Engine pod centered at (x_inner_edge - housing, y_center). Flares LEFT."""
    hw = int(20 * scale)  # housing half-height
    hl = int(36 * scale)  # housing length (extends left from x_inner_edge)
    x2 = x_inner_edge  # right edge of housing
    x1 = x_inner_edge - hl  # left edge of housing
    d.rectangle([(x1, y_center - hw), (x2, y_center + hw)], fill=_alpha(P["hull_d"]))
    d.rectangle([(x1 + 2, y_center - hw + 2), (x2 - 1, y_center + hw - 2)], fill=_alpha(P["hull"]))
    # cooling fins on top/bottom
    for fy_off in range(-hw + 3, hw - 3, max(4, int(5 * scale))):
        d.rectangle([(x1 + 4, y_center + fy_off), (x1 + 6, y_center + fy_off + 2)],
                    fill=_alpha(P["metal"]))
        d.rectangle([(x2 - 6, y_center + fy_off), (x2 - 4, y_center + fy_off + 2)],
                    fill=_alpha(P["metal"]))
    # nozzle (extends further left)
    nozzle_len = int(20 * scale)
    nx1 = x1 - nozzle_len
    nh = int(hw * 0.55)
    d.rectangle([(nx1 + 4, y_center - nh - 2), (x1 + 2, y_center + nh + 2)], fill=_alpha(P["rust_d"]))
    d.rectangle([(nx1 + 4, y_center - nh), (x1 + 2, y_center + nh)], fill=_alpha(P["hull_d"]))
    # exhaust glow (gradient from amber to white-hot)
    d.rectangle([(nx1 - 2, y_center - nh + 2), (nx1 + 6, y_center + nh - 2)],
                fill=_alpha(P["engine_d"]))
    d.rectangle([(nx1 - 6, y_center - nh + 4), (nx1 + 2, y_center + nh - 4)],
                fill=_alpha(P["engine"]))
    d.rectangle([(nx1 - 10, y_center - 4), (nx1 - 2, y_center + 4)],
                fill=_alpha(P["engine_h"]))
    d.rectangle([(nx1 - 14, y_center - 2), (nx1 - 6, y_center + 2)],
                fill=_alpha(P["engine_hh"]))
    # heat scorch around nozzle
    for _ in range(8):
        sx = random.randint(x1, x2 - 4)
        sy = random.randint(y_center - hw, y_center + hw)
        _put_if_hull(img, sx, sy, P["scorch"])


def _bow_mount(d, img, x_inner, y_center, scale=1.0):
    """Forward weapon mount, extends RIGHT from x_inner."""
    hl = int(18 * scale)
    hw = int(22 * scale)
    d.rectangle([(x_inner - 4, y_center - hw), (x_inner + hl, y_center + hw)],
                fill=_alpha(P["hull_d"]))
    d.rectangle([(x_inner - 2, y_center - hw + 2), (x_inner + hl - 2, y_center + hw - 2)],
                fill=_alpha(P["hull"]))
    # twin gun barrels
    bar_len = int(20 * scale)
    for dy in [-int(8 * scale), int(7 * scale)]:
        d.rectangle([(x_inner + hl, y_center + dy - 2),
                     (x_inner + hl + bar_len, y_center + dy + 2)],
                    fill=_alpha(P["panel_seam"]))
        d.rectangle([(x_inner + hl + bar_len, y_center + dy - 1),
                     (x_inner + hl + bar_len + int(6 * scale), y_center + dy + 1)],
                    fill=_alpha(P["metal"]))
    _put(img, x_inner + 4, y_center, P["led_g"])


def _bridge_dome(d, img, x_center, y_top, scale=1.0):
    """Bridge dome sticking up from top of hull."""
    half_w = int(34 * scale)
    h = int(22 * scale)
    # trapezoidal dome
    pts = [
        (x_center - half_w, y_top + h),
        (x_center - half_w + 8, y_top + 2),
        (x_center + half_w - 8, y_top + 2),
        (x_center + half_w, y_top + h),
    ]
    d.polygon(pts, fill=_alpha(P["hull_l"]))
    d.line([(pts[0]), (pts[1])], fill=_alpha(P["hull_d"]), width=1)
    d.line([(pts[2]), (pts[3])], fill=_alpha(P["hull_d"]), width=1)
    # window stripe
    win_x1 = x_center - half_w + 14
    win_x2 = x_center + half_w - 14
    win_y1 = y_top + 6
    win_y2 = y_top + 12
    d.rectangle([(win_x1, win_y1), (win_x2, win_y2)], fill=_alpha(P["panel_seam"]))
    d.rectangle([(win_x1 + 1, win_y1 + 1), (win_x2 - 1, win_y2 - 2)], fill=_alpha(P["engine"]))
    d.rectangle([(win_x1 + 1, win_y1 + 1), (win_x2 - 1, win_y1 + 2)], fill=_alpha(P["engine_h"]))
    # LEDs along the lip
    for n in range(4):
        lx = win_x1 + 4 + n * ((win_x2 - win_x1 - 8) // 3)
        _put(img, lx, win_y2 + 2, P["led_g"])


def _antenna(d, img, x, y_base, height=22, dish=False):
    for i in range(height):
        _put(img, x, y_base - i, P["outline"])
        _put(img, x + 1, y_base - i, P["panel_seam"])
    if dish:
        d.rectangle([(x - 3, y_base - height - 3), (x + 4, y_base - height)],
                    fill=_alpha(P["metal"]))
        d.rectangle([(x - 2, y_base - height - 2), (x + 3, y_base - height - 1)],
                    fill=_alpha(P["hull_d"]))
    else:
        _put(img, x, y_base - height - 1, P["led_r"])


def _weathering(img, rooms_rect, count_rust=24, count_rivets=22, scar=True):
    rx1, ry1, rx2, ry2 = rooms_rect
    random.seed(7)
    # Rust
    for _ in range(count_rust):
        x = random.randint(0, img.size[0] - 1)
        y = random.randint(0, img.size[1] - 1)
        if not _on_hull(img, x, y):
            continue
        # don't put rust inside rooms area
        if rx1 < x < rx2 and ry1 < y < ry2:
            continue
        size = random.choice([1, 1, 2, 2, 3])
        color = random.choice([P["rust_d"], P["rust"]])
        for ddx in range(-size, size + 1):
            for ddy in range(-size, size + 1):
                if ddx * ddx + ddy * ddy <= size * size and random.random() < 0.7:
                    _put_if_hull(img, x + ddx, y + ddy, color)
    # Rivets
    random.seed(13)
    for _ in range(count_rivets):
        x = random.randint(0, img.size[0] - 1)
        y = random.randint(0, img.size[1] - 1)
        if not _on_hull(img, x, y):
            continue
        if rx1 < x < rx2 and ry1 < y < ry2:
            continue
        _put_if_hull(img, x, y, P["metal"])
        _put_if_hull(img, x + 1, y, P["panel_seam"])
    # Scar
    if scar:
        random.seed(3)
        sx0 = rx1 + 20
        sy0 = ry1 - 22
        for i in range(40):
            jx = random.choice([-1, 0, 0, 0, 1])
            jy = random.choice([-1, 0, 0, 1])
            x = sx0 + i + jx
            y = sy0 + i // 3 + jy
            if _on_hull(img, x, y) and not (rx1 < x < rx2 and ry1 < y < ry2):
                _put(img, x, y, P["scorch"])
                if i % 3 == 0:
                    _put_if_hull(img, x + 1, y, P["rust_d"])


# ============================================================================
#  PLAYER HULL — Kestrel-inspired
# ============================================================================
def make_player_hull():
    ROOMS_W = 8 * TILE  # 256
    ROOMS_H = 6 * TILE  # 192
    PAD_L = 76   # engines
    PAD_R = 72   # bow + weapon
    PAD_T = 40   # bridge + antennas
    PAD_B = 22
    W = ROOMS_W + PAD_L + PAD_R
    H = ROOMS_H + PAD_T + PAD_B
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    rx = PAD_L
    ry = PAD_T

    # Main hull body — asymmetric horizontal capsule with bow taper on the right
    # and tail flare on the left for engines.
    body = [
        (rx - 14, ry - 6),                                  # 0 top-left
        (rx + ROOMS_W - 30, ry - 14),                       # 1 top — slight upward sweep toward bow
        (rx + ROOMS_W + 8, ry + 14),                        # 2 bow upper shoulder
        (rx + ROOMS_W + 32, ry + ROOMS_H // 2 - 22),        # 3 bow forward
        (rx + ROOMS_W + 44, ry + ROOMS_H // 2 - 8),         # 4 bow tip upper
        (rx + ROOMS_W + 44, ry + ROOMS_H // 2 + 8),         # 5 bow tip lower
        (rx + ROOMS_W + 32, ry + ROOMS_H // 2 + 22),        # 6 bow forward (lower)
        (rx + ROOMS_W + 8, ry + ROOMS_H - 14),              # 7 bow lower shoulder
        (rx + ROOMS_W - 30, ry + ROOMS_H + 14),             # 8 bottom-right
        (rx - 14, ry + ROOMS_H + 6),                        # 9 bottom-left
        (rx - 26, ry + ROOMS_H - 30),                       # 10 tail lower
        (rx - 32, ry + ROOMS_H // 2 + 24),                  # 11 tail spine lower
        (rx - 32, ry + ROOMS_H // 2 - 24),                  # 12 tail spine upper
        (rx - 26, ry + 30),                                 # 13 tail upper
    ]
    d.polygon(body, fill=_alpha(P["hull"]))

    # Light gradient: lighter on top half (simulated overhead light)
    light_top = [
        (rx - 14, ry - 6),
        (rx + ROOMS_W - 30, ry - 14),
        (rx + ROOMS_W + 8, ry + 14),
        (rx + ROOMS_W + 32, ry + ROOMS_H // 2 - 22),
        (rx + ROOMS_W + 32, ry + ROOMS_H // 2 - 18),
        (rx + ROOMS_W - 30, ry - 8),
        (rx - 14, ry - 0),
    ]
    d.polygon(light_top, fill=_alpha(P["hull_l"]))

    # Shadow on the bottom
    shadow_bot = [
        (rx - 14, ry + ROOMS_H + 0),
        (rx + ROOMS_W - 30, ry + ROOMS_H + 8),
        (rx + ROOMS_W + 32, ry + ROOMS_H // 2 + 18),
        (rx + ROOMS_W + 32, ry + ROOMS_H // 2 + 22),
        (rx + ROOMS_W + 8, ry + ROOMS_H - 14),
        (rx + ROOMS_W - 30, ry + ROOMS_H + 14),
        (rx - 14, ry + ROOMS_H + 6),
    ]
    d.polygon(shadow_bot, fill=_alpha(P["hull_d"]))

    # Engine pods (two, stacked vertically on the LEFT)
    _engine(d, img, rx - 26, ry + 40, scale=0.9)
    _engine(d, img, rx - 26, ry + ROOMS_H - 40, scale=0.9)

    # Bow weapon mount
    _bow_mount(d, img, rx + ROOMS_W + 8, ry + ROOMS_H // 2, scale=0.9)

    # Bridge dome top-center, slightly forward of midline
    _bridge_dome(d, img, rx + ROOMS_W // 2 + 24, ry - 22, scale=1.0)

    # Antennas
    _antenna(d, img, rx + 40,  ry - 6, height=20, dish=True)
    _antenna(d, img, rx + 90,  ry - 6, height=14, dish=False)
    _antenna(d, img, rx + ROOMS_W - 80, ry - 6, height=14, dish=False)
    _antenna(d, img, rx + ROOMS_W - 40, ry - 6, height=22, dish=True)

    # Long panel seams along the hull
    d.line([(rx - 14, ry + 8), (rx + ROOMS_W - 30, ry + 2)], fill=_alpha(P["panel_seam"]), width=1)
    d.line([(rx - 14, ry + ROOMS_H - 8), (rx + ROOMS_W - 30, ry + ROOMS_H - 2)],
           fill=_alpha(P["panel_seam"]), width=1)
    for vx_offset in [60, 120, 180]:
        d.line([(rx + vx_offset, ry - 6), (rx + vx_offset, ry + ROOMS_H + 6)],
               fill=_alpha(P["panel_seam"]), width=1)

    # Patched plate
    pp_x = rx + ROOMS_W - 80
    pp_y = ry + ROOMS_H + 4
    if _on_hull(img, pp_x, pp_y):
        d.rectangle([(pp_x, pp_y - 10), (pp_x + 28, pp_y + 6)], fill=_alpha(P["patch"]))
        for cx in [pp_x, pp_x + 14, pp_x + 28]:
            for cy in [pp_y - 10, pp_y + 6]:
                _put_if_hull(img, cx, cy, P["metal"])

    # Weathering — avoid the rooms area
    rooms_rect = (rx, ry, rx + ROOMS_W, ry + ROOMS_H)
    _weathering(img, rooms_rect, count_rust=28, count_rivets=20, scar=True)

    # Mask out the rooms area to transparent — the room tiles will draw on top.
    # We KEEP it opaque so rooms-area still shows hull color underneath the tiles
    # (this gives the floor tiles a hull-tinted background through any cracks).
    # No-op here intentionally.

    # 1-pixel outline against transparent
    _outline_against_transparent(img)

    out_path = os.path.join(OUT, "player_hull.png")
    img.save(out_path)
    img.resize((W * 3, H * 3), Image.NEAREST).save(os.path.join(OUT, "player_hull_x3.png"))
    print(f"player_hull.png  {W}x{H}   rooms_offset = ({PAD_L}, {PAD_T})")
    # Emit the offset constant for Ship.gd convenience
    return PAD_L, PAD_T, W, H


# ============================================================================
#  ENEMY HULL — smaller, scrappier
# ============================================================================
def make_enemy_hull():
    ROOMS_W = 6 * TILE  # 192
    ROOMS_H = 6 * TILE  # 192
    PAD_L = 50
    PAD_R = 60
    PAD_T = 32
    PAD_B = 18
    W = ROOMS_W + PAD_L + PAD_R
    H = ROOMS_H + PAD_T + PAD_B
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    rx = PAD_L
    ry = PAD_T

    # Boxier hull, single forward prow
    body = [
        (rx - 10, ry - 4),
        (rx + ROOMS_W - 12, ry - 12),
        (rx + ROOMS_W + 6, ry + 10),
        (rx + ROOMS_W + 28, ry + ROOMS_H // 2 - 18),
        (rx + ROOMS_W + 38, ry + ROOMS_H // 2),
        (rx + ROOMS_W + 28, ry + ROOMS_H // 2 + 18),
        (rx + ROOMS_W + 6, ry + ROOMS_H - 10),
        (rx + ROOMS_W - 12, ry + ROOMS_H + 12),
        (rx - 10, ry + ROOMS_H + 4),
        (rx - 22, ry + ROOMS_H - 24),
        (rx - 22, ry + 24),
    ]
    d.polygon(body, fill=_alpha(P["hull"]))

    # Shading
    d.polygon([
        (rx - 10, ry - 4),
        (rx + ROOMS_W - 12, ry - 12),
        (rx + ROOMS_W - 12, ry - 6),
        (rx - 10, ry + 2),
    ], fill=_alpha(P["hull_l"]))
    d.polygon([
        (rx - 10, ry + ROOMS_H + 0),
        (rx + ROOMS_W - 12, ry + ROOMS_H + 8),
        (rx + ROOMS_W - 12, ry + ROOMS_H + 12),
        (rx - 10, ry + ROOMS_H + 4),
    ], fill=_alpha(P["hull_d"]))

    # Single big engine in the middle-rear
    _engine(d, img, rx - 16, ry + ROOMS_H // 2, scale=1.1)

    # Forward weapon mount
    _bow_mount(d, img, rx + ROOMS_W + 6, ry + ROOMS_H // 2, scale=0.8)

    # Small dome
    _bridge_dome(d, img, rx + ROOMS_W // 2, ry - 14, scale=0.7)

    # Antennas (sparser, looks rattier)
    _antenna(d, img, rx + 20,  ry - 4, height=10, dish=False)
    _antenna(d, img, rx + ROOMS_W - 30, ry - 4, height=16, dish=True)

    # Panel seams
    d.line([(rx - 10, ry + 6), (rx + ROOMS_W - 12, ry + 2)],
           fill=_alpha(P["panel_seam"]), width=1)
    d.line([(rx - 10, ry + ROOMS_H - 6), (rx + ROOMS_W - 12, ry + ROOMS_H - 2)],
           fill=_alpha(P["panel_seam"]), width=1)
    for vx_off in [50, 100, 150]:
        d.line([(rx + vx_off, ry - 4), (rx + vx_off, ry + ROOMS_H + 4)],
               fill=_alpha(P["panel_seam"]), width=1)

    # More rust + a bigger scar (this ship's been around)
    rooms_rect = (rx, ry, rx + ROOMS_W, ry + ROOMS_H)
    _weathering(img, rooms_rect, count_rust=36, count_rivets=14, scar=True)

    _outline_against_transparent(img)
    out_path = os.path.join(OUT, "enemy_hull.png")
    img.save(out_path)
    img.resize((W * 3, H * 3), Image.NEAREST).save(os.path.join(OUT, "enemy_hull_x3.png"))
    print(f"enemy_hull.png  {W}x{H}   rooms_offset = ({PAD_L}, {PAD_T})")
    return PAD_L, PAD_T, W, H


if __name__ == "__main__":
    p = make_player_hull()
    e = make_enemy_hull()
    print()
    print("=== USE IN Ship.gd ===")
    print(f"PLAYER_HULL_OFFSET = Vector2(-{p[0]}, -{p[1]})  # ship local space")
    print(f"ENEMY_HULL_OFFSET  = Vector2(-{e[0]}, -{e[1]})")
