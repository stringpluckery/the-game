extends Control
# ShieldModeHud — center-screen floating widgets shown while the player
# is in "shield mode" (after tapping E at the shields console). Provides
# the controls that the in-world shield bubble doesn't carry directly:
# power-level knob and per-quadrant on/off toggles.
#
# Layout is compact and mostly transparent so the actual ship + shield
# bubble underneath stay visible (the bubble IS the visualization).

const COL_CYAN_HOT  := Color(0.30, 0.95, 1.00)
const COL_CYAN_DIM  := Color(0.20, 0.55, 0.75)
const COL_GRAY      := Color(0.30, 0.35, 0.42)
const COL_TEXT      := Color(0.85, 0.95, 0.98, 0.95)
const COL_TEXT_DIM  := Color(0.55, 0.78, 0.92, 0.70)
const COL_LOCKED    := Color(0.30, 0.32, 0.36, 0.60)
const COL_BG_FRAME  := Color(0.02, 0.06, 0.08, 0.55)

const KNOB_RADIUS := 44.0
const KNOB_ANGLES := [
	-3.0 * PI / 4.0,
	-1.0 * PI / 4.0,
	 1.0 * PI / 4.0,
	 3.0 * PI / 4.0,
]
const Q_NAMES := ["FWD", "STBD", "AFT", "PORT"]

var _font: Font = null
var _quadrant_buttons: Array = []
var _knob_center: Vector2 = Vector2.ZERO
var _dragging_knob: bool = false
const HUD_W := 460.0
const HUD_H := 230.0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_PASS
	# Anchor to screen center.
	anchor_left = 0.5; anchor_right = 0.5
	anchor_top = 0.5; anchor_bottom = 0.5
	offset_left = -HUD_W / 2.0; offset_right = HUD_W / 2.0
	offset_top = -HUD_H / 2.0; offset_bottom = HUD_H / 2.0
	_font = ThemeDB.fallback_font
	_build_buttons()
	if ShipState.has_signal("shields_changed"):
		ShipState.shields_changed.connect(_refresh)
	set_process(true)
	visible = false

func _process(_delta: float) -> void:
	queue_redraw()

# ---- public api ----

func show_hud() -> void:
	visible = true
	_refresh()

func hide_hud() -> void:
	visible = false
	_dragging_knob = false

# ---- build ----

func _build_buttons() -> void:
	# Quadrant buttons stack along the right side of the HUD.
	var bw: float = 100.0
	var bh: float = 36.0
	var x: float = HUD_W - bw - 16
	var y: float = 16
	for i in range(4):
		var b := Button.new()
		b.process_mode = Node.PROCESS_MODE_ALWAYS
		b.text = Q_NAMES[i]
		b.position = Vector2(x, y + i * (bh + 4))
		b.size = Vector2(bw, bh)
		b.add_theme_font_size_override("font_size", 13)
		b.pressed.connect(_on_quadrant_pressed.bind(i))
		add_child(b)
		_quadrant_buttons.append(b)
	_refresh()

func _refresh() -> void:
	for i in range(_quadrant_buttons.size()):
		var b: Button = _quadrant_buttons[i]
		var on: bool = ShipState.shields_quadrant_on[i]
		b.text = "%s  %s" % [Q_NAMES[i], "ON " if on else "OFF"]
		b.add_theme_color_override("font_color",
			COL_CYAN_HOT if on else COL_TEXT_DIM)

func _on_quadrant_pressed(idx: int) -> void:
	ShipState.toggle_shields_quadrant(idx)

# ---- drawing ----

func _draw() -> void:
	# Subtle frame around the HUD region — semi-transparent so the
	# ship/bubble underneath stay visible.
	draw_rect(Rect2(0, 0, HUD_W, HUD_H), COL_BG_FRAME)
	# Cyan corner brackets (matches popup chrome family)
	var L: float = 16.0
	var t: float = 2.0
	draw_line(Vector2(0, 0), Vector2(L, 0), COL_CYAN_DIM, t)
	draw_line(Vector2(0, 0), Vector2(0, L), COL_CYAN_DIM, t)
	draw_line(Vector2(HUD_W, 0), Vector2(HUD_W - L, 0), COL_CYAN_DIM, t)
	draw_line(Vector2(HUD_W, 0), Vector2(HUD_W, L), COL_CYAN_DIM, t)
	draw_line(Vector2(0, HUD_H), Vector2(L, HUD_H), COL_CYAN_DIM, t)
	draw_line(Vector2(0, HUD_H), Vector2(0, HUD_H - L), COL_CYAN_DIM, t)
	draw_line(Vector2(HUD_W, HUD_H), Vector2(HUD_W - L, HUD_H), COL_CYAN_DIM, t)
	draw_line(Vector2(HUD_W, HUD_H), Vector2(HUD_W, HUD_H - L), COL_CYAN_DIM, t)
	# Title strip
	draw_string(_font, Vector2(16, 22), "SHIELDS  /  POWER",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 14, COL_CYAN_HOT)
	# Power knob on the left side
	_knob_center = Vector2(120, HUD_H * 0.55)
	_draw_power_knob()
	# Hint text
	draw_string(_font, Vector2(0, HUD_H - 14),
		"drag shield in world to rotate   ·   esc or move to exit",
		HORIZONTAL_ALIGNMENT_CENTER, HUD_W, 11, COL_TEXT_DIM)

func _draw_power_knob() -> void:
	# Outer ring + body
	_draw_circle_outline(_knob_center, KNOB_RADIUS, COL_CYAN_DIM, 1.8, 56)
	draw_circle(_knob_center, KNOB_RADIUS - 5.0,
		Color(0.04, 0.10, 0.14, 0.85))
	# Ticks + labels
	for i in range(ShipState.SHIELDS_LEVEL_NAMES.size()):
		var ang: float = KNOB_ANGLES[i]
		var locked: bool = i > ShipState.shields_power_level_unlocked
		var current: bool = i == ShipState.shields_power_level
		var col: Color
		if locked: col = COL_LOCKED
		elif current: col = COL_CYAN_HOT
		else: col = COL_TEXT_DIM
		var p_out: Vector2 = _knob_center + Vector2(cos(ang), sin(ang)) * (KNOB_RADIUS + 3)
		var p_in: Vector2 = _knob_center + Vector2(cos(ang), sin(ang)) * (KNOB_RADIUS - 8)
		draw_line(p_out, p_in, col, 2.2, true)
		var lbl: String = ShipState.SHIELDS_LEVEL_NAMES[i]
		var lp: Vector2 = _knob_center + Vector2(cos(ang), sin(ang)) * (KNOB_RADIUS + 20) \
			- Vector2(14, 5)
		draw_string(_font, lp, lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, col)
	# Needle
	var cur_ang: float = KNOB_ANGLES[ShipState.shields_power_level]
	var needle_col: Color = COL_CYAN_HOT if ShipState.shields_power_level > 0 else COL_GRAY
	var needle_end: Vector2 = _knob_center + Vector2(cos(cur_ang), sin(cur_ang)) * (KNOB_RADIUS - 10)
	draw_line(_knob_center, needle_end, needle_col, 3.0, true)
	draw_circle(_knob_center, 4.0, needle_col)
	# Caption
	draw_string(_font, Vector2(_knob_center.x - 60, _knob_center.y + KNOB_RADIUS + 28),
		"%s   %d HIT CAP" % [
			ShipState.SHIELDS_LEVEL_NAMES[ShipState.shields_power_level],
			ShipState.shields_max_charge()],
		HORIZONTAL_ALIGNMENT_CENTER, 120, 11, needle_col)

# ---- input ----

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT: return
		var to_knob: Vector2 = mb.position - _knob_center
		if mb.pressed and to_knob.length() <= KNOB_RADIUS + 6:
			_dragging_knob = true
			ShipState.set_shields_power_level(
				_level_from_angle(to_knob.angle()))
			accept_event()
		elif not mb.pressed:
			_dragging_knob = false
	elif event is InputEventMouseMotion and _dragging_knob:
		var mm := event as InputEventMouseMotion
		var to_knob: Vector2 = mm.position - _knob_center
		ShipState.set_shields_power_level(
			_level_from_angle(to_knob.angle()))
		accept_event()

func _level_from_angle(screen_angle: float) -> int:
	var best: int = 0
	var best_d: float = INF
	for i in range(KNOB_ANGLES.size()):
		var d: float = absf(wrapf(screen_angle - KNOB_ANGLES[i] + PI, 0, TAU) - PI)
		if d < best_d:
			best_d = d
			best = i
	return mini(best, ShipState.shields_power_level_unlocked)

func _draw_circle_outline(center: Vector2, radius: float, color: Color,
		width: float, segments: int) -> void:
	for i in range(segments):
		var a1: float = TAU * i / segments
		var a2: float = TAU * (i + 1) / segments
		var p1: Vector2 = center + Vector2(cos(a1), sin(a1)) * radius
		var p2: Vector2 = center + Vector2(cos(a2), sin(a2)) * radius
		draw_line(p1, p2, color, width, true)
