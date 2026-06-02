extends Control
# ShieldsPanel — sits transparently OVER the 3D HUD asset viewport.
# The HUD asset carries the visual weight (rotating rings, gauges, frame
# chrome, all glowing cyan). This Control draws ONLY what the asset
# can't:
#   - the ship's actual hull silhouette (from Data.HULL_OUTLINE)
#   - the 4 colored quadrant arcs (gameplay-specific)
#   - room labels at their real positions
#   - the big SHIELD % readout in the center (reference)
#   - the right-column power knob and quadrant toggle buttons
#
# Reference: cockpit-screen image with cyan partial-ring + huge "SHIELD
# 87%" text. Let the HUD asset BE the chrome; we only add data.

const COL_CYAN_HOT  := Color(0.30, 0.95, 1.00)
const COL_CYAN_DIM  := Color(0.20, 0.55, 0.75)
const COL_RED_HOT   := Color(1.00, 0.30, 0.20)
const COL_GRAY      := Color(0.30, 0.35, 0.42)
const COL_TEXT_DIM  := Color(0.55, 0.78, 0.92, 0.70)
const COL_LOCKED    := Color(0.30, 0.32, 0.36, 0.60)
const COL_HIT_FLASH := Color(1.00, 1.00, 0.95)

const HIT_FLASH_S := 0.35

# Knob
const KNOB_RADIUS := 56.0
const KNOB_ANGLES := [
	-3.0 * PI / 4.0,
	-1.0 * PI / 4.0,
	 1.0 * PI / 4.0,
	 3.0 * PI / 4.0,
]

# Right-column geometry (the 3D HUD covers the left 720px).
const HUD_OVERLAY_W := 720.0
const HUD_OVERLAY_H := 540.0

const Q_NAMES := ["FWD", "STBD", "AFT", "PORT"]

# Room labels — name + relative position (-1..1) around the ship body.
const ROOMS := [
	["BRDG",  Vector2(-1, -1)],
	["MED",   Vector2( 1, -1)],
	["WKSP",  Vector2( 1,  1)],
	["QTRS",  Vector2(-1,  1)],
]

var _font: Font = null
var _time: float = 0.0
var _hit_flash_t: PackedFloat32Array = PackedFloat32Array([0.0, 0.0, 0.0, 0.0])

# Drag state
var _dragging_ring: bool = false
var _drag_start_angle: float = 0.0
var _drag_start_rotation: float = 0.0
var _dragging_knob: bool = false

# Cached layout (recomputed per frame)
var _viz_rect: Rect2 = Rect2()
var _knob_center: Vector2 = Vector2.ZERO

var _quadrant_buttons: Array = []

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	_font = ThemeDB.fallback_font
	_build_controls()
	if ShipState.has_signal("shields_changed"):
		ShipState.shields_changed.connect(_on_shields_changed)
	if ShipState.has_signal("shields_hit"):
		ShipState.shields_hit.connect(_on_shields_hit)
	set_process(true)

func _process(delta: float) -> void:
	_time += delta
	for i in range(_hit_flash_t.size()):
		_hit_flash_t[i] = max(0.0, _hit_flash_t[i] - delta)
	queue_redraw()

func _on_shields_changed() -> void:
	_refresh_controls()

func _on_shields_hit(quadrant_idx: int, absorbed: bool) -> void:
	if quadrant_idx < 0 or quadrant_idx >= _hit_flash_t.size(): return
	if absorbed:
		_hit_flash_t[quadrant_idx] = HIT_FLASH_S

# ============================================================
# Right-column controls (knob is drawn in _draw; only buttons here)
# ============================================================

func _build_controls() -> void:
	var x: float = HUD_OVERLAY_W + 24.0
	var w: float = size.x - x - 8.0
	# Knob occupies top 200px of right column (drawn, not built).
	var y: float = 220.0
	var qhdr := _mk_label("QUADRANTS", COL_CYAN_DIM, 14)
	qhdr.position = Vector2(x, y); qhdr.size = Vector2(w, 18)
	add_child(qhdr)
	y += 24
	for i in range(4):
		var b := Button.new()
		b.process_mode = Node.PROCESS_MODE_ALWAYS
		b.text = Q_NAMES[i]
		b.position = Vector2(x + (i % 2) * (w / 2.0), y + int(i / 2) * 42)
		b.size = Vector2(w / 2.0 - 6, 36)
		b.add_theme_font_size_override("font_size", 13)
		b.pressed.connect(_on_quadrant_pressed.bind(i))
		add_child(b)
		_quadrant_buttons.append(b)
	y += 100
	var hint := _mk_label("drag ring to rotate    drag knob for power",
		COL_TEXT_DIM, 11)
	hint.position = Vector2(x, y); hint.size = Vector2(w, 16)
	add_child(hint)
	_refresh_controls()

func _refresh_controls() -> void:
	for i in range(_quadrant_buttons.size()):
		var b: Button = _quadrant_buttons[i]
		var on: bool = ShipState.shields_quadrant_on[i]
		b.text = "%s  %s" % [Q_NAMES[i], "ON " if on else "OFF"]
		b.add_theme_color_override("font_color",
			COL_CYAN_HOT if on else COL_TEXT_DIM)

func _on_quadrant_pressed(idx: int) -> void:
	ShipState.toggle_shields_quadrant(idx)

# ============================================================
# Drawing — minimal, asset carries the rest
# ============================================================

func _draw() -> void:
	_viz_rect = Rect2(0, 0, HUD_OVERLAY_W, HUD_OVERLAY_H)
	var c: Vector2 = _viz_rect.position + _viz_rect.size * 0.5
	# Outer radius — tuned to sit on the HUD asset's outer ring cluster.
	var R: float = min(_viz_rect.size.x, _viz_rect.size.y) * 0.34
	# 1. Ship hull (real silhouette from Data.HULL_OUTLINE), small + centered.
	_draw_ship_silhouette(c, R * 0.45)
	# 2. Room labels around the hull.
	_draw_room_labels(c, R * 0.62)
	# 3. The 4 colored quadrant arcs — the gameplay info.
	for i in range(4):
		_draw_quadrant_arc(c, R, i, _quadrant_color(i))
	# 4. Big "SHIELD XX%" text in the dead center, like the reference.
	_draw_big_shield_readout(c, R)
	# 5. Power knob in the right column.
	_draw_power_knob()
	# 6. Bottom-of-viz live header
	_draw_bottom_telemetry()

# ----- ship hull (real polygon from Data) -----

func _draw_ship_silhouette(c: Vector2, half: float) -> void:
	var hull: PackedVector2Array = Data.HULL_OUTLINE
	if hull.is_empty(): return
	var max_extent: float = 0.0
	for p in hull:
		max_extent = max(max_extent, max(abs(p.x), abs(p.y)))
	if max_extent <= 0.0: return
	var s: float = half / max_extent
	var pts := PackedVector2Array()
	for p in hull:
		pts.append(c + Vector2(p.x, p.y) * s)
	# Filled body — DARK fill so the cyan rings BEHIND it still glow at
	# the edges. We're not the star here; the asset is.
	draw_colored_polygon(pts, Color(0.02, 0.05, 0.08, 0.88))
	# Bright cyan outline so the ship reads
	for i in range(pts.size()):
		var a: Vector2 = pts[i]
		var b: Vector2 = pts[(i + 1) % pts.size()]
		draw_line(a, b, COL_CYAN_HOT, 1.5, true)
	# Bow marker
	draw_circle(c + Vector2(0, -max_extent * s - 5), 3.5, COL_CYAN_HOT)

# ----- room labels -----

func _draw_room_labels(c: Vector2, radius: float) -> void:
	for entry in ROOMS:
		var short: String = entry[0]
		var rel: Vector2 = entry[1]
		var pos: Vector2 = c + Vector2(rel.x * radius * 0.55,
			rel.y * radius * 0.55) - Vector2(14, 6)
		draw_string(_font, pos, short, HORIZONTAL_ALIGNMENT_LEFT, -1,
			11, COL_CYAN_DIM)

# ----- quadrant arcs (ONLY the gameplay overlay) -----

func _quadrant_color(i: int) -> Color:
	if not ShipState.shields_quadrant_on[i]:
		return COL_GRAY
	var mx: int = ShipState.shields_max_charge()
	if mx <= 0:
		return COL_GRAY
	var ch: int = int(ShipState.shields_quadrant_charge[i])
	var t: float = clampf(float(ch) / float(mx), 0.0, 1.0)
	var base: Color = COL_RED_HOT.lerp(COL_CYAN_HOT, t)
	var fl: float = _hit_flash_t[i] / HIT_FLASH_S
	if fl > 0.0:
		base = base.lerp(COL_HIT_FLASH, fl)
	return base

func _quadrant_screen_angle(i: int) -> float:
	return ShipState.shields_rotation_rad + float(i) * (PI / 2.0) - PI / 2.0

func _draw_quadrant_arc(center: Vector2, radius: float, q_idx: int,
		color: Color) -> void:
	var center_sa: float = _quadrant_screen_angle(q_idx)
	var half: float = PI / 4.0 - 0.04   # small gap between adjacent arcs
	var a0: float = center_sa - half
	var a1: float = center_sa + half
	# Three concentric strokes so it glows even without a shader.
	draw_arc(center, radius + 6, a0, a1, 32, color.darkened(0.35), 1.5, true)
	draw_arc(center, radius, a0, a1, 32, color, 10.0, true)
	draw_arc(center, radius - 4, a0, a1, 32,
		color.lerp(Color.WHITE, 0.35), 2.5, true)

# ----- big center readout: "SHIELD XX%" -----

func _draw_big_shield_readout(c: Vector2, R: float) -> void:
	var hp_avg: float = _avg_charge_fraction()
	var pct: int = int(round(hp_avg * 100))
	var col: Color = COL_CYAN_HOT
	if hp_avg < 0.25: col = COL_RED_HOT
	elif hp_avg < 0.55: col = Color(1.0, 0.65, 0.25)
	# Big SHIELD number, just below the ship silhouette (offset down).
	# Sized large so it dominates like the reference.
	var pct_y: float = c.y + R * 0.55
	draw_string(_font, Vector2(0, pct_y + 64),
		"%d%%" % pct, HORIZONTAL_ALIGNMENT_CENTER, _viz_rect.size.x, 72, col)
	# Tiny label above the number
	draw_string(_font, Vector2(0, pct_y + 18),
		"SHIELD", HORIZONTAL_ALIGNMENT_CENTER, _viz_rect.size.x, 18,
		col.darkened(0.15))

func _avg_charge_fraction() -> float:
	var mx: int = ShipState.shields_max_charge()
	if mx <= 0: return 0.0
	var sum: int = 0
	var n_on: int = 0
	for i in range(4):
		if ShipState.shields_quadrant_on[i]:
			sum += int(ShipState.shields_quadrant_charge[i])
			n_on += 1
	if n_on == 0: return 0.0
	return float(sum) / float(n_on * mx)

# ----- bottom strip telemetry -----

func _draw_bottom_telemetry() -> void:
	var active_n: int = ShipState.shields_active_count()
	var pwr_active: bool = PowerManager.is_active("shields") if PowerManager else false
	var lvl_name: String = ShipState.SHIELDS_LEVEL_NAMES[ShipState.shields_power_level]
	var s := "[%s]   %d/%d Q   %.1f kW" % [
		lvl_name, active_n, 4, ShipState.shields_total_kw()]
	var col: Color = COL_CYAN_HOT if pwr_active else COL_RED_HOT
	draw_string(_font, Vector2(0, _viz_rect.end.y - 10),
		s, HORIZONTAL_ALIGNMENT_CENTER, _viz_rect.size.x, 14, col)
	if not pwr_active:
		draw_string(_font, Vector2(0, _viz_rect.end.y - 30),
			"MASTER POWER  OFFLINE", HORIZONTAL_ALIGNMENT_CENTER,
			_viz_rect.size.x, 13, COL_RED_HOT)

# ============================================================
# Power KNOB
# ============================================================

func _draw_power_knob() -> void:
	var x: float = HUD_OVERLAY_W + 24.0
	var w: float = size.x - x - 8.0
	# Header
	draw_string(_font, Vector2(x, 28), "POWER LEVEL",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 14, COL_CYAN_DIM)
	_knob_center = Vector2(x + w * 0.5, 130)
	# Outer ring + body
	_draw_circle_outline(_knob_center, KNOB_RADIUS, COL_CYAN_DIM, 2.0, 64)
	draw_circle(_knob_center, KNOB_RADIUS - 6.0,
		Color(0.04, 0.08, 0.12, 1.0))
	# Position ticks + labels
	for i in range(ShipState.SHIELDS_LEVEL_NAMES.size()):
		var ang: float = KNOB_ANGLES[i]
		var locked: bool = i > ShipState.shields_power_level_unlocked
		var current: bool = i == ShipState.shields_power_level
		var col: Color
		if locked: col = COL_LOCKED
		elif current: col = COL_CYAN_HOT
		else: col = COL_TEXT_DIM
		var p_out: Vector2 = _knob_center + Vector2(cos(ang), sin(ang)) * (KNOB_RADIUS + 4)
		var p_in: Vector2 = _knob_center + Vector2(cos(ang), sin(ang)) * (KNOB_RADIUS - 10)
		draw_line(p_out, p_in, col, 2.5, true)
		var lbl: String = ShipState.SHIELDS_LEVEL_NAMES[i]
		if locked: lbl += " ◆"
		var lp: Vector2 = _knob_center + Vector2(cos(ang), sin(ang)) * (KNOB_RADIUS + 24) \
			- Vector2(18, 6)
		draw_string(_font, lp, lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, col)
	# Indicator needle
	var cur_ang: float = KNOB_ANGLES[ShipState.shields_power_level]
	var needle_col: Color = COL_CYAN_HOT if ShipState.shields_power_level > 0 else COL_GRAY
	var needle_end: Vector2 = _knob_center + Vector2(cos(cur_ang), sin(cur_ang)) * (KNOB_RADIUS - 12)
	draw_line(_knob_center, needle_end, needle_col, 3.5, true)
	draw_circle(_knob_center, 5.0, needle_col)
	# Current value text below
	var v_y: float = _knob_center.y + KNOB_RADIUS + 34
	draw_string(_font, Vector2(x, v_y),
		"%s   %d hit cap" % [
			ShipState.SHIELDS_LEVEL_NAMES[ShipState.shields_power_level],
			ShipState.shields_max_charge()],
		HORIZONTAL_ALIGNMENT_CENTER, w, 14, needle_col)

func _level_from_angle(screen_angle: float) -> int:
	var best: int = 0
	var best_d: float = INF
	for i in range(KNOB_ANGLES.size()):
		var d: float = absf(wrapf(screen_angle - KNOB_ANGLES[i] + PI, 0, TAU) - PI)
		if d < best_d:
			best_d = d
			best = i
	return mini(best, ShipState.shields_power_level_unlocked)

# ============================================================
# Input — ring drag + knob drag
# ============================================================

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT: return
		var to_knob: Vector2 = mb.position - _knob_center
		if mb.pressed and to_knob.length() <= KNOB_RADIUS + 8:
			_dragging_knob = true
			ShipState.set_shields_power_level(
				_level_from_angle(to_knob.angle()))
			accept_event()
			return
		var center: Vector2 = _viz_rect.position + _viz_rect.size * 0.5
		var to_cursor: Vector2 = mb.position - center
		var d_ring: float = to_cursor.length()
		var R: float = min(_viz_rect.size.x, _viz_rect.size.y) * 0.34
		if mb.pressed and d_ring > R * 0.4 and d_ring < R * 1.6:
			_dragging_ring = true
			_drag_start_angle = to_cursor.angle()
			_drag_start_rotation = ShipState.shields_rotation_rad
			accept_event()
		elif not mb.pressed:
			_dragging_knob = false
			_dragging_ring = false
			accept_event()
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _dragging_knob:
			var to_knob: Vector2 = mm.position - _knob_center
			ShipState.set_shields_power_level(
				_level_from_angle(to_knob.angle()))
			accept_event()
		elif _dragging_ring:
			var center: Vector2 = _viz_rect.position + _viz_rect.size * 0.5
			var cur_sa: float = (mm.position - center).angle()
			var delta: float = cur_sa - _drag_start_angle
			ShipState.set_shields_rotation(_drag_start_rotation + delta)
			accept_event()

# ============================================================
# Helpers
# ============================================================

func _mk_label(text: String, color: Color, font_size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", color)
	l.add_theme_font_size_override("font_size", font_size)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l

func _draw_circle_outline(center: Vector2, radius: float, color: Color,
		width: float, segments: int) -> void:
	for i in range(segments):
		var a1: float = TAU * i / segments
		var a2: float = TAU * (i + 1) / segments
		var p1: Vector2 = center + Vector2(cos(a1), sin(a1)) * radius
		var p2: Vector2 = center + Vector2(cos(a2), sin(a2)) * radius
		draw_line(p1, p2, color, width, true)
