extends MarginContainer
class_name HudBracket
# Salvaged-terminal HUD frame. Angular bracket corners + edge lines + optional
# title strip — but rendered with phosphor halo, sub-pixel drift, and small
# corrosion gaps so the frame reads as a *dying ship's old CRT readout*, not
# a clean videogame panel. No solid background.
#
# Style: STYLE_GUIDE §10 (frame catalog) + §11 (sanity visual states).

@export var accent_color: Color = Color(0.40, 0.85, 1.0)
@export var title_text: String = ""
@export var bracket_size: float = 20.0
@export var border_thickness: float = 1.4
@export var inner_alpha: float = 0.04           # ≤ 0.06 per style guide
@export var title_band_height: float = 18.0
@export var critical: bool = false              # red shift for active threat
@export var corroded: bool = true               # halo + drift + gaps
@export var corrosion_seed: int = 0             # set per-instance for varied gaps

# Sanity-tier driven extra distortion. Set by parent. 0 = clean, 1 = broken.
# Keeps tier-aware visuals in one place instead of plumbing it through every
# label, button, and child.
@export var sanity_distortion: float = 0.0

var _t: float = 0.0
var _gap_offsets: Array = []  # cached per-frame so gaps stay put

func _ready() -> void:
	add_theme_constant_override("margin_left", 12)
	add_theme_constant_override("margin_right", 12)
	add_theme_constant_override("margin_top", int(title_band_height + 6))
	add_theme_constant_override("margin_bottom", 8)
	# Generate stable corrosion gap offsets per-instance from the seed.
	# These don't change at runtime — they read as intentional damage, not
	# noise. Sanity distortion separately animates drift on top.
	var rng := RandomNumberGenerator.new()
	rng.seed = corrosion_seed if corrosion_seed != 0 else hash(str(self))
	_gap_offsets = []
	for i in range(8):
		_gap_offsets.append(rng.randf_range(0.15, 0.75))
	set_process(true)

func _process(delta: float) -> void:
	_t += delta
	queue_redraw()

func _color_to_draw() -> Color:
	var col := accent_color
	if critical:
		# Real peril — shift toward warning red.
		col = Color(0.95, 0.30, 0.25)
	# Phosphor warm-bias on cool accents so even cyan frames read as a
	# slightly amber-tinted CRT, not a pure-Twitter-blue.
	col = col.lerp(Color(1.0, 0.75, 0.45), 0.05)
	# Sub-pixel brightness wobble at high distortion — frame "breathes".
	if sanity_distortion > 0.0:
		var wobble: float = sin(_t * 1.7) * 0.04 * sanity_distortion
		col = col.lerp(Color.BLACK, max(0.0, -wobble)).lerp(Color.WHITE, max(0.0, wobble))
	return col

func _draw_stroke(p0: Vector2, p1: Vector2, col: Color, t: float) -> void:
	# Phosphor halo first (wider, low alpha), then the crisp line on top.
	# Pre-multiplying glow alpha by accent saturation keeps it subtle.
	if corroded:
		var halo := Color(col.r, col.g, col.b, 0.20)
		draw_line(p0, p1, halo, t + 2.2)
		var halo_outer := Color(col.r, col.g, col.b, 0.06)
		draw_line(p0, p1, halo_outer, t + 4.5)
	draw_line(p0, p1, col, t)

func _draw_edge_with_gaps(p0: Vector2, p1: Vector2, col: Color, t: float, gap_indices: Array) -> void:
	# Draw an edge but break it with one or two tiny gaps at the cached
	# corrosion offsets. The gaps read as "this terminal has burned out
	# pixels", not as flicker.
	if not corroded or gap_indices.is_empty():
		_draw_stroke(p0, p1, col, t)
		return
	var segs: Array = [0.0]
	for gi in gap_indices:
		var u: float = _gap_offsets[gi % _gap_offsets.size()]
		segs.append(clampf(u - 0.012, 0.0, 1.0))
		segs.append(clampf(u + 0.012, 0.0, 1.0))
	segs.append(1.0)
	for i in range(0, segs.size(), 2):
		var a: float = segs[i]
		var b: float = segs[i + 1]
		if b <= a: continue
		_draw_stroke(p0.lerp(p1, a), p0.lerp(p1, b), col, t)

func _draw() -> void:
	var col := _color_to_draw()
	var s := size
	var b := bracket_size
	var t := border_thickness

	# 1. Faint inner fill (almost invisible — gives the frame a body)
	if inner_alpha > 0.0:
		draw_rect(Rect2(Vector2.ZERO, s),
			Color(col.r, col.g, col.b, inner_alpha))

	# 2. Title band — thin colored strip at the top. Slight horizontal
	# offset of the band background so it doesn't sit perfectly flush —
	# reads as a label sticker peeling off.
	if title_text != "":
		var band_h := title_band_height
		var band_off: float = 0.0
		if corroded:
			band_off = sin(_t * 0.7) * 0.3
		draw_rect(Rect2(Vector2(b + band_off, 0), Vector2(s.x - b * 2, band_h)),
			Color(col.r, col.g, col.b, 0.16))
		_draw_stroke(Vector2(b, band_h), Vector2(s.x - b, band_h), col, t)
		var font := ThemeDB.fallback_font
		var font_size := 11
		var text := title_text.to_upper()
		# Title text body — dark, sitting on the accent band so it reads
		# like a printed stencil rather than a glowing label.
		draw_string(font,
			Vector2(b + 6, band_h - 5),
			text,
			HORIZONTAL_ALIGNMENT_LEFT,
			-1, font_size,
			Color(0.04, 0.06, 0.08))

	# 3. Edge lines (top broken by title band; gaps at corrosion offsets)
	if title_text == "":
		_draw_edge_with_gaps(Vector2(b, 0), Vector2(s.x - b, 0), col, t, [0, 1])
	_draw_edge_with_gaps(Vector2(b, s.y), Vector2(s.x - b, s.y), col, t, [2, 3])

	# 4. Four angular brackets — drawn with the phosphor halo. Small
	# intentional 1-2px gap at the elbow so the corner reads as etched
	# rather than welded together.
	var elbow_gap := 1.6
	# top-left
	_draw_stroke(Vector2(0, 0), Vector2(b, 0), col, t)
	_draw_stroke(Vector2(0, elbow_gap), Vector2(0, b), col, t)
	# top-right
	_draw_stroke(Vector2(s.x - b, 0), Vector2(s.x, 0), col, t)
	_draw_stroke(Vector2(s.x, elbow_gap), Vector2(s.x, b), col, t)
	# bottom-left
	_draw_stroke(Vector2(0, s.y - b), Vector2(0, s.y - elbow_gap), col, t)
	_draw_stroke(Vector2(0, s.y), Vector2(b, s.y), col, t)
	# bottom-right
	_draw_stroke(Vector2(s.x - b, s.y), Vector2(s.x, s.y), col, t)
	_draw_stroke(Vector2(s.x, s.y - b), Vector2(s.x, s.y - elbow_gap), col, t)

	# 5. Tab notch top-corners — slight angle break, reads as armored frame
	var tab_w := 6.0
	_draw_stroke(Vector2(0, b), Vector2(tab_w, b + tab_w), col, t * 0.7)
	_draw_stroke(Vector2(s.x, b), Vector2(s.x - tab_w, b + tab_w), col, t * 0.7)
