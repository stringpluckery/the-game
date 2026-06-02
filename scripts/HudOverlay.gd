extends Control
# HudOverlay — 2D Control drawn ON TOP of the 3D HUD viewport in the
# popup. Provides sharp readable text that complements the 3D chrome.
# Per-subsystem layout: hp%, status, secondary readouts, system specifics.
#
# Background is transparent; only the drawn primitives render.

const COL_TEXT       := Color(0.92, 0.96, 0.95, 0.95)
const COL_TEXT_DIM   := Color(0.62, 0.72, 0.78, 0.80)
const COL_CRITICAL   := Color(0.98, 0.30, 0.18, 0.95)
const COL_DAMAGED    := Color(1.0, 0.55, 0.18, 0.95)
const COL_OK         := Color(0.55, 0.95, 0.60, 0.95)

var addon_id: String = ""
var accent: Color = Color.WHITE
var _font: Font = null
var _time: float = 0.0

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_font = ThemeDB.fallback_font
	set_process(true)

func _process(delta: float) -> void:
	_time += delta
	queue_redraw()

func _draw() -> void:
	if addon_id == "":
		return
	var ids: Array = ShipState.resolve_composite(addon_id)
	var is_comp: bool = ids.size() > 1
	var hp: float = ShipState.composite_hp(addon_id) if is_comp \
		else ShipState.get_subsystem_hp(addon_id)
	match addon_id:
		"shields": _draw_shields_overlay(hp)
		"o2_recycler": _draw_o2_overlay(hp)
		"life_support": _draw_life_overlay(hp)
		"lights": _draw_lights_overlay()
		_: _draw_generic_overlay(hp)

func _hp_color(hp: float) -> Color:
	if hp <= 0.25: return COL_CRITICAL
	if hp <= 0.55: return COL_DAMAGED
	if hp >= 0.99: return COL_OK
	return accent

# ============================================================
# SHIELDS overlay
# ============================================================

func _draw_shields_overlay(hp: float) -> void:
	var col := _hp_color(hp)
	# Top-left header
	draw_string(_font, Vector2(40, 50), "DEFLECTOR  ARRAY  07-A",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 22, accent)
	draw_string(_font, Vector2(40, 76), "PRIMARY  /  4-QUADRANT",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 14, COL_TEXT_DIM)
	# Center big HP number
	draw_string(_font, Vector2(0, size.y * 0.5 - 30),
		"%d" % int(hp * 100), HORIZONTAL_ALIGNMENT_CENTER, size.x, 110, col)
	draw_string(_font, Vector2(0, size.y * 0.5 + 60),
		"% INTEGRITY", HORIZONTAL_ALIGNMENT_CENTER, size.x, 20, col.darkened(0.2))
	# Quadrant readouts cardinal-positioned
	var qhp_sample := func(i: int) -> float:
		return clampf(hp + sin(_time * 0.7 + i * 1.3) * 0.04, 0.0, 1.0)
	# FWD top
	_qreadout("FWD", qhp_sample.call(0), Vector2(size.x * 0.5, 130), col)
	# AFT bottom
	_qreadout("AFT", qhp_sample.call(1), Vector2(size.x * 0.5, size.y - 110), col)
	# PORT left
	_qreadout("PORT", qhp_sample.call(2), Vector2(80, size.y * 0.5), col)
	# STBD right
	_qreadout("STBD", qhp_sample.call(3), Vector2(size.x - 80, size.y * 0.5), col)
	# Bottom telemetry
	_bottom_strip(col)

func _qreadout(label: String, hp: float, pos: Vector2, col: Color) -> void:
	draw_string(_font, Vector2(pos.x - 60, pos.y - 16), label,
		HORIZONTAL_ALIGNMENT_CENTER, 120, 16, accent)
	draw_string(_font, Vector2(pos.x - 60, pos.y + 12),
		"%d%%" % int(hp * 100), HORIZONTAL_ALIGNMENT_CENTER, 120, 26, col)

# ============================================================
# O2_RECYCLER overlay
# ============================================================

func _draw_o2_overlay(hp: float) -> void:
	var col := _hp_color(hp)
	var avg: float = _avg_o2()
	draw_string(_font, Vector2(40, 50), "ATMOSPHERIC  RECYCLER",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 22, accent)
	draw_string(_font, Vector2(40, 76), "CO2 SCRUB  /  O2 GENERATION",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 14, COL_TEXT_DIM)
	# Left big number — average ship O2
	draw_string(_font, Vector2(40, 240), "AVG O2", HORIZONTAL_ALIGNMENT_LEFT,
		-1, 16, COL_TEXT_DIM)
	draw_string(_font, Vector2(40, 320), "%d%%" % int(avg * 100),
		HORIZONTAL_ALIGNMENT_LEFT, -1, 80, _o2_color(avg))
	# Right big number — unit health
	draw_string(_font, Vector2(size.x - 260, 240), "UNIT HP",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 16, COL_TEXT_DIM)
	draw_string(_font, Vector2(size.x - 260, 320), "%d%%" % int(hp * 100),
		HORIZONTAL_ALIGNMENT_LEFT, -1, 80, col)
	# Per-room table bottom — show 8 rooms with O2 %
	var y: float = size.y - 200
	draw_string(_font, Vector2(40, y), "PER-ROOM O2",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 16, COL_TEXT_DIM)
	var i: int = 0
	for rid in ShipState.room_o2.keys():
		var ro: float = float(ShipState.room_o2[rid])
		var rc: Color = _o2_color(ro)
		var col_x: float = 40 + (i % 4) * 180
		var row_y: float = y + 28 + int(i / 4) * 32
		draw_string(_font, Vector2(col_x, row_y),
			"%s  %d%%" % [rid.to_upper(), int(ro * 100)],
			HORIZONTAL_ALIGNMENT_LEFT, 160, 14, rc)
		i += 1
		if i >= 8: break
	_bottom_strip(col)

func _o2_color(v: float) -> Color:
	if v <= 0.25: return COL_CRITICAL
	if v <= 0.55: return COL_DAMAGED
	return accent

func _avg_o2() -> float:
	if ShipState.room_o2.is_empty(): return 1.0
	var sum: float = 0.0
	for v in ShipState.room_o2.values(): sum += float(v)
	return sum / ShipState.room_o2.size()

# ============================================================
# LIFE_SUPPORT overlay
# ============================================================

func _draw_life_overlay(hp: float) -> void:
	var col := _hp_color(hp)
	var heat: float = ShipState.ship_heat
	var active: bool = PowerManager.is_active("life_support")
	draw_string(_font, Vector2(40, 50), "LIFE  SUPPORT  MAIN",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 22, accent)
	draw_string(_font, Vector2(40, 76), "ATMO  /  THERMAL  /  PRESSURE",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 14, COL_TEXT_DIM)
	# BPM in big text
	var bpm: int = 0 if (not active or hp <= 0) else int(60 + (1.0 - hp) * 40)
	draw_string(_font, Vector2(0, 200), "BPM", HORIZONTAL_ALIGNMENT_CENTER,
		size.x, 18, COL_TEXT_DIM)
	draw_string(_font, Vector2(0, 240), "%d" % bpm,
		HORIZONTAL_ALIGNMENT_CENTER, size.x, 100, col)
	# Bars row
	var y: float = size.y - 220
	_labeled_bar("HEAT", heat, Vector2(40, y), Vector2(280, 18), col)
	_labeled_bar("PRESSURE", 0.95 if active else 0.40,
		Vector2(360, y), Vector2(280, 18), col)
	_labeled_bar("UNIT HP", hp, Vector2(40, y + 60),
		Vector2(600, 18), col)
	_bottom_strip(col)

# ============================================================
# LIGHTS overlay
# ============================================================

func _draw_lights_overlay() -> void:
	var int_hp: float = ShipState.get_subsystem_hp("interior_lights")
	var ext_hp: float = ShipState.get_subsystem_hp("exterior_lights")
	var int_active: bool = PowerManager.is_active("interior_lights")
	var ext_active: bool = PowerManager.is_active("exterior_lights")
	draw_string(_font, Vector2(40, 50), "LIGHTING  GRID",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 22, accent)
	draw_string(_font, Vector2(40, 76), "INTERIOR  +  EXTERIOR  NAV",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 14, COL_TEXT_DIM)
	# Left half: INT
	draw_string(_font, Vector2(60, 180), "INT",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 22, accent)
	draw_string(_font, Vector2(60, 240), "%d%%" % int(int_hp * 100),
		HORIZONTAL_ALIGNMENT_LEFT, -1, 80, _hp_color(int_hp))
	draw_string(_font, Vector2(60, 340), "POWER  %s" % (
		"ACTIVE" if int_active else "DOWN"),
		HORIZONTAL_ALIGNMENT_LEFT, -1, 16, COL_TEXT_DIM)
	# Right half: EXT
	var mx: float = size.x * 0.5 + 60
	draw_string(_font, Vector2(mx, 180), "EXT",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 22, accent)
	draw_string(_font, Vector2(mx, 240), "%d%%" % int(ext_hp * 100),
		HORIZONTAL_ALIGNMENT_LEFT, -1, 80, _hp_color(ext_hp))
	draw_string(_font, Vector2(mx, 340), "POWER  %s" % (
		"ACTIVE" if ext_active else "DOWN"),
		HORIZONTAL_ALIGNMENT_LEFT, -1, 16, COL_TEXT_DIM)
	# Rooms lit list bottom
	var y: float = size.y - 220
	draw_string(_font, Vector2(40, y), "ROOM  STATUS",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 16, COL_TEXT_DIM)
	var i: int = 0
	for rid in ShipState.room_lights_enabled.keys():
		var on: bool = ShipState.is_room_light_enabled(rid)
		var col_x: float = 40 + (i % 4) * 180
		var row_y: float = y + 28 + int(i / 4) * 32
		var lc: Color = accent if on else COL_TEXT_DIM
		draw_string(_font, Vector2(col_x, row_y),
			"%s  %s" % [rid.to_upper(), "ON " if on else "OFF"],
			HORIZONTAL_ALIGNMENT_LEFT, 160, 14, lc)
		i += 1
		if i >= 8: break
	_bottom_strip(_hp_color(min(int_hp, ext_hp)))

# ============================================================
# Generic + helpers
# ============================================================

func _draw_generic_overlay(hp: float) -> void:
	var col := _hp_color(hp)
	draw_string(_font, Vector2(0, size.y * 0.5 - 30),
		"%d" % int(hp * 100), HORIZONTAL_ALIGNMENT_CENTER, size.x, 110, col)

func _bottom_strip(col: Color) -> void:
	# T+ timer + tick text along the bottom — sells "alive screen"
	var s: String = "T+%07.2f   FRAME %05d" % [_time, int(_time * 60) % 100000]
	draw_string(_font, Vector2(40, size.y - 28), s,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 14, col.darkened(0.2))
	var pm_state: String = PowerManager.state().to_upper() if PowerManager else "?"
	draw_string(_font, Vector2(size.x - 240, size.y - 28),
		"PWR  %s" % pm_state, HORIZONTAL_ALIGNMENT_LEFT, -1, 14,
		col.darkened(0.2))

func _labeled_bar(label: String, fill: float, pos: Vector2, sz: Vector2,
		col: Color) -> void:
	draw_string(_font, Vector2(pos.x, pos.y - 6), label,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 14, COL_TEXT_DIM)
	var bar_pos := Vector2(pos.x, pos.y + 14)
	draw_rect(Rect2(bar_pos, sz), col.darkened(0.65), false, 1.5)
	draw_rect(Rect2(bar_pos + Vector2(2, 2),
		Vector2((sz.x - 4) * clampf(fill, 0.0, 1.0), sz.y - 4)), col)
	draw_string(_font, Vector2(pos.x + sz.x + 8, pos.y + sz.y / 2.0 + 16),
		"%d%%" % int(fill * 100), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, col)
