extends Control
# ConsoleScreenRenderer — per-frame procedural screen content per
# subsystem. Anti-aliased lines + animation. The SubViewport that owns
# this Control uses UPDATE_ALWAYS so animations play continuously.
#
# Visual density goals (user feedback): not "too basic / too clean."
# Each screen has:
#   - frame chrome (corner brackets, scanline)
#   - primary readout (gauge / waveform / icon array)
#   - secondary telemetry (tick text, numeric counters)
#   - per-frame animation tracking real state from ShipState/PowerManager

const SIZE := Vector2(640, 368)  # ~1.74:1 to match the 0.95×0.55 screen face

# Dying-tech palette. The background is a sickly green-black so even
# clean screens feel old. Damage escalates toward amber → red.
const COL_BG := Color(0.022, 0.034, 0.028)
const COL_BG_SCANLINE := Color(0.0, 0.0, 0.0, 0.18)
const COL_GRID := Color(0.10, 0.14, 0.13, 0.45)
const COL_SCAN := Color(1.0, 1.0, 1.0, 0.05)
const COL_DAMAGED := Color(1.0, 0.55, 0.18)
const COL_CRITICAL := Color(0.98, 0.20, 0.18)
const COL_OK_TEXT := Color(0.78, 0.92, 0.85)

# Per-frame static/flicker state. Damaged screens roll glitches more often.
var _next_static_at: float = 3.0
var _static_until: float = -1.0
var _flicker_alpha: float = 0.0

var addon_id: String = ""
var accent: Color = Color.WHITE

var _font: Font = null
var _time: float = 0.0
var _tick_count: int = 0       # increments each frame for blink rhythms
# ECG waveform sample ring buffer for life_support.
var _ecg: PackedFloat32Array = PackedFloat32Array()
const ECG_SAMPLES := 220
# O2 wave samples for o2_recycler scroll.
var _o2_wave: PackedFloat32Array = PackedFloat32Array()
const O2_WAVE_SAMPLES := 160

func _ready() -> void:
	custom_minimum_size = SIZE
	size = SIZE
	_font = ThemeDB.fallback_font
	_ecg.resize(ECG_SAMPLES)
	_o2_wave.resize(O2_WAVE_SAMPLES)
	set_process(true)

func _process(delta: float) -> void:
	_time += delta
	_tick_count += 1
	# Advance signal buffers BEFORE redraw so the wave moves left each frame.
	_advance_ecg(delta)
	_advance_o2_wave(delta)
	# Static glitch scheduler — more frequent when damaged.
	var hp: float = ShipState.get_subsystem_hp(addon_id)
	var glitch_interval: float = lerpf(8.0, 1.2, 1.0 - hp)
	if _time > _next_static_at:
		_static_until = _time + randf_range(0.05, 0.18)
		_next_static_at = _time + randf_range(glitch_interval * 0.6,
			glitch_interval * 1.6)
	# Flicker baseline — sin modulation, amplitude scales with damage.
	_flicker_alpha = (1.0 - hp) * 0.10 * (
		0.5 + 0.5 * sin(_time * 18.0 + randf() * 0.3))
	queue_redraw()

func _live_color() -> Color:
	var hp: float = ShipState.composite_hp(addon_id) if \
		ShipState.is_composite(addon_id) else ShipState.get_subsystem_hp(addon_id)
	if hp <= 0.25: return COL_CRITICAL
	if hp <= 0.55: return COL_DAMAGED
	return accent

func _draw() -> void:
	# Background + grid + chrome — shared across all screens.
	draw_rect(Rect2(Vector2.ZERO, SIZE), COL_BG)
	_draw_grid()
	_draw_crt_scanlines()
	_draw_scanline()
	_draw_chrome(_live_color())
	# Per-subsystem primary content
	match addon_id:
		"shields": _draw_shields()
		"o2_recycler": _draw_o2()
		"life_support": _draw_life()
		"lights": _draw_lights_combined()
		_: _centered_text(addon_id.to_upper(), 28, accent, SIZE.y * 0.5 - 14)
	_draw_tick_strip()
	# Dying-tech overlays — applied LAST so they wash everything.
	_draw_flicker()
	_draw_static()

# ============================================================
# Chrome (shared)
# ============================================================

func _draw_grid() -> void:
	# Faint grid overlay — 8 columns × 5 rows. Sells "data screen."
	var cols: int = 8
	var rows: int = 5
	for c in range(1, cols):
		var x: float = SIZE.x * c / cols
		draw_line(Vector2(x, 0), Vector2(x, SIZE.y), COL_GRID, 1.0)
	for r in range(1, rows):
		var y: float = SIZE.y * r / rows
		draw_line(Vector2(0, y), Vector2(SIZE.x, y), COL_GRID, 1.0)

func _draw_scanline() -> void:
	# Single brighter band crawling top→bottom — sells "scanning."
	var y: float = fmod(_time * 90.0, SIZE.y + 30.0) - 15.0
	draw_rect(Rect2(0, y - 6, SIZE.x, 12), COL_SCAN)
	draw_line(Vector2(0, y), Vector2(SIZE.x, y),
		Color(1.0, 1.0, 1.0, 0.10), 1.0)

func _draw_crt_scanlines() -> void:
	# Repeating dark horizontal scanlines every 3px — analog-CRT feel.
	# Always present; intensifies on damage.
	var hp: float = ShipState.get_subsystem_hp(addon_id)
	var alpha: float = lerpf(0.12, 0.30, 1.0 - hp)
	var col: Color = Color(0.0, 0.0, 0.0, alpha)
	var y: int = 0
	while y < int(SIZE.y):
		draw_rect(Rect2(0, y, SIZE.x, 1), col)
		y += 3

func _draw_flicker() -> void:
	if _flicker_alpha <= 0.001: return
	draw_rect(Rect2(Vector2.ZERO, SIZE),
		Color(0.0, 0.0, 0.0, _flicker_alpha))

func _draw_static() -> void:
	# Brief frame-long static during the glitch window — random rectangles
	# of noise across the screen.
	if _time > _static_until: return
	for i in range(40):
		var x: float = randf() * SIZE.x
		var y: float = randf() * SIZE.y
		var w: float = randf_range(20.0, 120.0)
		var h: float = randf_range(2.0, 6.0)
		var bright: float = randf()
		var col: Color = Color(bright, bright, bright, randf_range(0.2, 0.55))
		draw_rect(Rect2(x, y, w, h), col)
	# Color-shifted tear bar
	var tear_y: float = randf() * SIZE.y
	draw_rect(Rect2(0, tear_y, SIZE.x, randf_range(2.0, 5.0)),
		Color(1.0, 0.4, 0.4, 0.35))

func _draw_chrome(col: Color) -> void:
	# Corner brackets — match the BottomPanel/HUD bracket idiom.
	var L: float = 22.0
	var t: float = 2.0
	# Top-left
	draw_line(Vector2(2, 2), Vector2(2 + L, 2), col, t)
	draw_line(Vector2(2, 2), Vector2(2, 2 + L), col, t)
	# Top-right
	draw_line(Vector2(SIZE.x - 2, 2), Vector2(SIZE.x - 2 - L, 2), col, t)
	draw_line(Vector2(SIZE.x - 2, 2), Vector2(SIZE.x - 2, 2 + L), col, t)
	# Bottom-left
	draw_line(Vector2(2, SIZE.y - 2), Vector2(2 + L, SIZE.y - 2), col, t)
	draw_line(Vector2(2, SIZE.y - 2), Vector2(2, SIZE.y - 2 - L), col, t)
	# Bottom-right
	draw_line(Vector2(SIZE.x - 2, SIZE.y - 2),
		Vector2(SIZE.x - 2 - L, SIZE.y - 2), col, t)
	draw_line(Vector2(SIZE.x - 2, SIZE.y - 2),
		Vector2(SIZE.x - 2, SIZE.y - 2 - L), col, t)
	# Title strip top — colored band with subsystem id
	draw_rect(Rect2(38, 8, SIZE.x - 76, 22), col.darkened(0.55))
	draw_string(_font, Vector2(48, 24), _title_for(addon_id),
		HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color.BLACK)
	# REC blink dot top-right of the title strip
	var rec_on: bool = (int(_time * 2.0)) % 2 == 0
	if rec_on:
		draw_circle(Vector2(SIZE.x - 56, 19), 4.0, COL_CRITICAL)
	draw_string(_font, Vector2(SIZE.x - 48, 24), "REC",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 12, col)

func _draw_tick_strip() -> void:
	# Bottom-edge telemetry — small numeric clock that always changes so
	# the screen never reads as a frozen still image.
	var col: Color = accent.darkened(0.2)
	var s: String = "T+%07.2f   FR %05d" % [_time, _tick_count % 100000]
	draw_string(_font, Vector2(48, SIZE.y - 10), s,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 11, col)
	var pm_state: String = PowerManager.state().to_upper() if PowerManager else "?"
	var sright: String = "PWR %s" % pm_state
	draw_string(_font, Vector2(SIZE.x - 110, SIZE.y - 10), sright,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 11, col)

func _title_for(id: String) -> String:
	match id:
		"shields": return "DEFLECTOR ARRAY 07-A"
		"o2_recycler": return "ATMOSPHERIC RECYCLER"
		"life_support": return "LIFE SUPPORT MAIN"
		"interior_lights": return "INTERIOR LIGHTING GRID"
		"exterior_lights": return "EXTERIOR LIGHTING / NAV"
	return id.to_upper()

# ============================================================
# SHIELDS
# ============================================================

func _draw_shields() -> void:
	var col := _live_color()
	var hp: float = ShipState.get_subsystem_hp("shields")
	var active: bool = PowerManager.is_active("shields")
	var center := Vector2(SIZE.x * 0.36, SIZE.y * 0.55)
	# Concentric ring per shield charge — outer ring is tier 1, each
	# inner ring is one additional unlocked tier. Active rings (still
	# charged) draw bright; depleted rings draw dim until they regen.
	var rot: float = _time * 0.25
	var max_charges: int = ShipState.shields_max_charge() if ShipState else 1
	var cur_charges: int = int(ShipState.shields_charge) if ShipState else 0
	max_charges = max(1, max_charges)
	# Outer-most radius. Each inner tier shrinks by RING_STEP px.
	const RING_STEP := 14.0
	var outer_r: float = 110.0
	for ring_idx in range(max_charges):
		var r: float = outer_r - float(ring_idx) * RING_STEP
		if r <= 12.0: break
		var ring_active: bool = ring_idx < cur_charges
		var ring_col: Color = col if ring_active else col.darkened(0.65)
		var ring_w: float = 3.5 if ring_active else 1.6
		# Alternate spin direction per ring so concentric rings counter-
		# rotate visibly.
		var ring_rot: float = rot if ring_idx % 2 == 0 else -rot
		_draw_hex_at(center, r, ring_rot, ring_col, ring_w)
		# Pulsing vertex dots only on the outermost ACTIVE ring.
		if ring_idx == 0 and ring_active:
			for i in range(6):
				var a: float = -PI / 2.0 + (TAU / 6.0) * i + ring_rot
				var p: Vector2 = center + Vector2(cos(a), sin(a)) * r
				var pulse: float = 0.5 + 0.5 * sin(_time * 4.0 + i * 1.05)
				draw_circle(p, 4.0 + pulse * 2.5,
					col.lerp(Color.WHITE, pulse * 0.35))
	# Innermost HP-driven hex — sized off the smallest tier ring.
	var inner_r: float = lerpf(14.0, 70.0, hp)
	var smallest_tier_r: float = outer_r - float(max_charges - 1) * RING_STEP
	inner_r = min(inner_r, smallest_tier_r - 8.0)
	if inner_r > 8.0:
		_draw_hex_at(center, inner_r, -rot * 1.6, col.darkened(0.35), 2.0)
	# Cross-hatch (damage striations) — more visible as hp drops.
	var hatch_n: int = int((1.0 - hp) * 12.0)
	for i in range(hatch_n):
		var a: float = -PI / 2.0 + (TAU / 12.0) * i + rot * 0.4
		var p1: Vector2 = center + Vector2(cos(a), sin(a)) * (outer_r - 4)
		var p2: Vector2 = center - Vector2(cos(a), sin(a)) * (outer_r - 4)
		draw_line(p1, p2, COL_DAMAGED.darkened(0.4), 1.0)
	# Big numeric HP
	var pct: int = int(round(hp * 100))
	draw_string(_font, Vector2(center.x - 48, center.y + 14), "%d%%" % pct,
		HORIZONTAL_ALIGNMENT_CENTER, 96, 48, col)
	# Right column: per-quadrant integrity readout
	var col_x: float = SIZE.x * 0.70
	var col_y: float = 70.0
	draw_string(_font, Vector2(col_x, col_y), "QUADRANTS",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 12, col.darkened(0.2))
	for i in range(4):
		var qname: String = ["FWD", "AFT", "PORT", "STBD"][i]
		var qhp: float = clampf(hp + sin(_time * 0.6 + i) * 0.04, 0.0, 1.0)
		var ty: float = col_y + 22 + i * 38
		draw_string(_font, Vector2(col_x, ty), qname,
			HORIZONTAL_ALIGNMENT_LEFT, -1, 13, COL_OK_TEXT)
		# bar
		_horiz_bar(Vector2(col_x + 50, ty - 10), Vector2(120, 8), qhp, col)
		draw_string(_font, Vector2(col_x + 180, ty), "%d" % int(qhp * 100),
			HORIZONTAL_ALIGNMENT_LEFT, -1, 12, col)
	# Status text bottom-center
	var status: String
	if not active: status = "OFFLINE"
	elif hp < 0.25: status = "ARRAY  CRITICAL"
	elif hp < 0.6: status = "ARRAY  DAMAGED"
	else: status = "ARRAY  NOMINAL"
	_centered_text(status, 18, col if active and hp > 0.55 else COL_CRITICAL,
		SIZE.y - 38)

# ============================================================
# O2 RECYCLER
# ============================================================

func _draw_o2() -> void:
	var col := _live_color()
	var hp: float = ShipState.get_subsystem_hp("o2_recycler")
	var active: bool = PowerManager.is_active("o2_recycler")
	var avg_o2: float = _avg_room_o2()
	# Left: vertical bar with animated "bubble" fill (sine ripple)
	var bar_x: float = 60.0
	var bar_y: float = 60.0
	var bar_w: float = 100.0
	var bar_h: float = 240.0
	# Outline
	draw_rect(Rect2(bar_x, bar_y, bar_w, bar_h),
		col.darkened(0.6), false, 2.5)
	# Fill — body
	var fill_h: float = bar_h * avg_o2
	var fill_top: float = bar_y + bar_h - fill_h
	draw_rect(Rect2(bar_x + 4, fill_top + 6, bar_w - 8, fill_h - 6), col)
	# Wavy surface ON TOP of the fill — sin ripple animated
	if avg_o2 > 0.02:
		var prev := Vector2(bar_x + 4, fill_top + 4)
		for i in range(0, int(bar_w - 8) + 1, 3):
			var fx: float = bar_x + 4 + i
			var fy: float = fill_top + 4 + sin(_time * 3.0 + i * 0.18) * 3.0
			var cur := Vector2(fx, fy)
			draw_line(prev, cur, col.lerp(Color.WHITE, 0.3), 2.0, true)
			prev = cur
	# Tick marks
	for t in range(1, 5):
		var ty: float = bar_y + bar_h * (1.0 - t * 0.20)
		draw_line(Vector2(bar_x - 6, ty), Vector2(bar_x, ty),
			col.darkened(0.4), 1.5)
		draw_string(_font, Vector2(bar_x - 32, ty + 4),
			"%d" % (t * 20), HORIZONTAL_ALIGNMENT_LEFT, -1, 10,
			col.darkened(0.2))
	# Label
	draw_string(_font, Vector2(bar_x - 6, bar_y - 12), "O2 %",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 13, col)
	# Right column: scrolling wave + unit health + per-room dots
	var wave_x: float = 210.0
	var wave_y: float = 90.0
	var wave_w: float = SIZE.x - wave_x - 40.0
	var wave_h: float = 80.0
	# Wave frame
	draw_rect(Rect2(wave_x, wave_y, wave_w, wave_h),
		col.darkened(0.6), false, 1.5)
	if active and hp > 0.0:
		# Scrolling waveform from the buffer
		for i in range(O2_WAVE_SAMPLES - 1):
			var fx: float = wave_x + wave_w * (float(i) / (O2_WAVE_SAMPLES - 1))
			var nx: float = wave_x + wave_w * (float(i + 1) / (O2_WAVE_SAMPLES - 1))
			var fy: float = wave_y + wave_h * 0.5 - _o2_wave[i] * wave_h * 0.42
			var ny: float = wave_y + wave_h * 0.5 - _o2_wave[i + 1] * wave_h * 0.42
			draw_line(Vector2(fx, fy), Vector2(nx, ny), col, 1.5, true)
	else:
		draw_line(Vector2(wave_x, wave_y + wave_h * 0.5),
			Vector2(wave_x + wave_w, wave_y + wave_h * 0.5),
			COL_CRITICAL, 2.0)
	draw_string(_font, Vector2(wave_x, wave_y - 8), "SCRUBBER OUTPUT",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 11, col.darkened(0.2))
	# Per-room O2 grid: one dot per room
	var dot_x: float = wave_x
	var dot_y: float = wave_y + wave_h + 30.0
	draw_string(_font, Vector2(dot_x, dot_y - 6), "ROOMS",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 11, col.darkened(0.2))
	var i: int = 0
	for room_id in ShipState.room_o2.keys():
		var ro: float = float(ShipState.room_o2[room_id])
		var rc: Color = col if ro > 0.6 else (COL_DAMAGED if ro > 0.25 else COL_CRITICAL)
		var dx: float = dot_x + (i % 4) * 38
		var dy: float = dot_y + 10 + int(i / 4) * 30
		draw_circle(Vector2(dx + 10, dy + 8), 7.0, rc)
		draw_string(_font, Vector2(dx, dy + 28), "%d" % int(ro * 100),
			HORIZONTAL_ALIGNMENT_LEFT, -1, 10, rc.darkened(0.1))
		i += 1
		if i >= 8: break
	# Unit HP readout
	draw_string(_font, Vector2(wave_x, SIZE.y - 50),
		"UNIT  %d%%" % int(hp * 100),
		HORIZONTAL_ALIGNMENT_LEFT, -1, 13, col)
	draw_string(_font, Vector2(wave_x + 110, SIZE.y - 50),
		"AVG  %d%%" % int(avg_o2 * 100),
		HORIZONTAL_ALIGNMENT_LEFT, -1, 13, col)

# ============================================================
# LIFE SUPPORT
# ============================================================

func _draw_life() -> void:
	var col := _live_color()
	var hp: float = ShipState.get_subsystem_hp("life_support")
	var heat: float = ShipState.ship_heat
	var active: bool = PowerManager.is_active("life_support")
	# Big ECG scrolling waveform across full width
	var ecg_x: float = 40.0
	var ecg_y: float = 70.0
	var ecg_w: float = SIZE.x - 80.0
	var ecg_h: float = 150.0
	draw_rect(Rect2(ecg_x, ecg_y, ecg_w, ecg_h),
		col.darkened(0.6), false, 1.5)
	# Plot the ring buffer
	for i in range(ECG_SAMPLES - 1):
		var fx: float = ecg_x + ecg_w * (float(i) / (ECG_SAMPLES - 1))
		var nx: float = ecg_x + ecg_w * (float(i + 1) / (ECG_SAMPLES - 1))
		var fy: float = ecg_y + ecg_h * 0.5 - _ecg[i] * ecg_h * 0.45
		var ny: float = ecg_y + ecg_h * 0.5 - _ecg[i + 1] * ecg_h * 0.45
		draw_line(Vector2(fx, fy), Vector2(nx, ny),
			col if active and hp > 0.0 else COL_CRITICAL, 2.0, true)
	# BPM corner
	var bpm: int = 0
	if active and hp > 0.0:
		bpm = int(60 + sin(_time * 0.4) * 4 + (1.0 - hp) * 35)
	draw_string(_font, Vector2(ecg_x + 8, ecg_y + 18), "BPM",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 11, col.darkened(0.2))
	draw_string(_font, Vector2(ecg_x + 8, ecg_y + 46), "%d" % bpm,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 28, col)
	# Heat + pressure bars bottom
	var bar_y: float = ecg_y + ecg_h + 28
	_named_bar("HEAT", 40, bar_y, 220, heat, col)
	_named_bar("PRESS", 290, bar_y, 220, 0.95 if active else 0.40, col)
	# Numeric pulse rate flashes alongside the ECG when a beat is happening
	var beat_phase: float = fmod(_time, 1.0)
	var beat_now: bool = beat_phase < 0.10
	if active and beat_now:
		draw_circle(Vector2(SIZE.x - 60, ecg_y + 30), 8.0,
			col.lerp(Color.WHITE, 0.4))
	# Status
	var status: String
	if not active: status = "OFFLINE"
	elif hp < 0.25: status = "CRITICAL  %d%%" % int(hp * 100)
	elif hp < 0.6: status = "DAMAGED  %d%%" % int(hp * 100)
	else: status = "NOMINAL  %d%%" % int(hp * 100)
	_centered_text(status, 16,
		col if (active and hp > 0.55) else COL_CRITICAL, SIZE.y - 38)

# ============================================================
# LIGHTS
# ============================================================

func _draw_lights_combined() -> void:
	# Unified screen — INTERIOR on the left half, EXTERIOR NAV on the
	# right. Each shows its grid + status text + power-draw readout.
	var col_int: Color = accent
	var col_ext: Color = accent.darkened(0.05)
	var int_hp: float = ShipState.get_subsystem_hp("interior_lights")
	var ext_hp: float = ShipState.get_subsystem_hp("exterior_lights")
	var int_active: bool = PowerManager.is_active("interior_lights")
	var ext_active: bool = PowerManager.is_active("exterior_lights")
	# Vertical divider in the middle
	var mid_x: float = SIZE.x * 0.5
	draw_line(Vector2(mid_x, 50), Vector2(mid_x, SIZE.y - 50),
		accent.darkened(0.5), 1.0, true)
	# ---- LEFT: INTERIOR — 4×2 grid mapped to deck layout ----
	_centered_text_in_box("INTERIOR  CIRCUIT", 14, col_int.darkened(0.1),
		0, mid_x, 60)
	var rooms_grid := [
		["BRDG", "MED", "QTRS", "WKSP"],   # CMD top
		["ENGN", "RCTR", "CRGO", "LIFE"],  # ENG bottom
	]
	var rid_grid := [
		["bridge", "medbay", "quarters", "workshop"],
		["engineering", "reactor", "cargo", "life_support"],
	]
	var pad: float = 30.0
	var int_w: float = mid_x - pad * 2.0
	var cell_w: float = int_w / 4.0
	var origin_y: float = 92.0
	var row_h: float = 78.0
	var int_lit: bool = int_active and int_hp > 0.3
	for r in range(2):
		for c in range(4):
			var cx: float = pad + cell_w * (c + 0.5)
			var cy: float = origin_y + row_h * r
			var rid: String = rid_grid[r][c]
			var room_on: bool = ShipState.is_room_light_enabled(rid)
			var bright: float = 0.0
			if int_lit and room_on:
				bright = 0.75 + 0.25 * sin(_time * 3.0 + c + r * 0.5)
				if int_hp < 0.7 and fmod(_time * 2.2 + c + r * 3.0, 8.0) < 0.15:
					bright = 0.3
			var bulb_col: Color = col_int.lerp(Color.BLACK, 1.0 - bright)
			_draw_circle_outline(Vector2(cx, cy), 18.0,
				col_int if int_lit and room_on else col_int.darkened(0.65),
				2.0, 20)
			draw_circle(Vector2(cx, cy), 11.0, bulb_col)
			# Room label below bulb
			draw_string(_font, Vector2(cx - 18, cy + 30), rooms_grid[r][c],
				HORIZONTAL_ALIGNMENT_LEFT, -1, 9, col_int.darkened(0.25))
	# INT status line
	var int_status: String
	if not int_active: int_status = "INT  OFFLINE"
	elif int_hp < 0.3: int_status = "INT  FAULT %d%%" % int(int_hp * 100)
	else: int_status = "INT  %d%%   %.1f kW" % [int(int_hp * 100),
		float(PowerManager.addons.get("interior_lights", {}).get("cost", 0.0))]
	_centered_text_in_box(int_status, 12,
		col_int if (int_active and int_hp > 0.3) else COL_CRITICAL,
		0, mid_x, SIZE.y - 38)
	# ---- RIGHT: EXTERIOR NAV — 6 segments around a small ship icon ----
	_centered_text_in_box("EXTERIOR  NAV", 14, col_ext.darkened(0.1),
		mid_x, SIZE.x - mid_x, 60)
	var ship_cx: float = mid_x + (SIZE.x - mid_x) * 0.5
	var ship_cy: float = origin_y + row_h * 0.5
	# Tiny ship silhouette (top-down) — diamond shape
	var hull_col: Color = col_ext.darkened(0.5)
	var hull_pts: PackedVector2Array = PackedVector2Array([
		Vector2(ship_cx, ship_cy - 36),       # bow
		Vector2(ship_cx + 16, ship_cy - 6),   # bow-stbd
		Vector2(ship_cx + 16, ship_cy + 26),  # aft-stbd
		Vector2(ship_cx - 16, ship_cy + 26),  # aft-port
		Vector2(ship_cx - 16, ship_cy - 6),   # bow-port
	])
	for i in range(hull_pts.size()):
		var a: Vector2 = hull_pts[i]
		var b: Vector2 = hull_pts[(i + 1) % hull_pts.size()]
		draw_line(a, b, hull_col, 1.5, true)
	# 6 nav beacons positioned around the ship
	var ext_lit: bool = ext_active and ext_hp > 0.3
	var beacons := [
		["BOW",      Vector2(ship_cx,      ship_cy - 50)],
		["P-BOW",    Vector2(ship_cx - 30, ship_cy - 16)],
		["S-BOW",    Vector2(ship_cx + 30, ship_cy - 16)],
		["P-AFT",    Vector2(ship_cx - 30, ship_cy + 36)],
		["S-AFT",    Vector2(ship_cx + 30, ship_cy + 36)],
		["AFT",      Vector2(ship_cx,      ship_cy + 56)],
	]
	for i in range(beacons.size()):
		var pname: String = beacons[i][0]
		var p: Vector2 = beacons[i][1]
		var blink: bool = ext_lit and (int(_time * 2.0 + i) % 3 != 0)
		var bcol: Color = col_ext if blink else col_ext.darkened(0.7)
		draw_circle(p, 4.5, bcol)
		_draw_circle_outline(p, 7.0, col_ext.darkened(0.4), 1.0, 16)
		draw_string(_font, Vector2(p.x - 16, p.y + 18), pname,
			HORIZONTAL_ALIGNMENT_LEFT, -1, 8, col_ext.darkened(0.3))
	# EXT status line
	var ext_status: String
	if not ext_active: ext_status = "EXT  OFFLINE"
	elif ext_hp < 0.3: ext_status = "EXT  FAULT %d%%" % int(ext_hp * 100)
	else: ext_status = "EXT  %d%%   %.1f kW" % [int(ext_hp * 100),
		float(PowerManager.addons.get("exterior_lights", {}).get("cost", 0.0))]
	_centered_text_in_box(ext_status, 12,
		col_ext if (ext_active and ext_hp > 0.3) else COL_CRITICAL,
		mid_x, SIZE.x - mid_x, SIZE.y - 38)

func _centered_text_in_box(s: String, font_size: int, color: Color,
		x: float, w: float, y: float) -> void:
	draw_string(_font, Vector2(x, y), s, HORIZONTAL_ALIGNMENT_CENTER,
		w, font_size, color)

func _draw_lights(label: String) -> void:
	var col := _live_color()
	var hp: float = ShipState.get_subsystem_hp(addon_id)
	var active: bool = PowerManager.is_active(addon_id)
	var lit: bool = active and hp > 0.3
	# 4x3 grid of bulbs (12 total — denser than v1)
	var cols: int = 4
	var rows: int = 3
	var pad_x: float = 80.0
	var pad_y: float = 70.0
	var col_w: float = (SIZE.x - pad_x * 2.0) / cols
	var row_h: float = 70.0
	for r in range(rows):
		for c in range(cols):
			var idx: int = r * cols + c
			var cx: float = pad_x + col_w * (c + 0.5)
			var cy: float = pad_y + row_h * (r + 0.5)
			# Flicker: each bulb has own phase; on-bulbs pulse subtly
			var brightness: float = 1.0
			if lit:
				brightness = 0.75 + 0.25 * sin(_time * 3.0 + idx * 0.7)
				# Occasional micro-flicker
				if hp < 0.7 and fmod(_time * 2.2 + idx, 8.0) < 0.15:
					brightness = 0.3
			else:
				brightness = 0.15
			var bulb_col: Color = col.lerp(Color.BLACK, 1.0 - brightness)
			# Ring
			_draw_circle_outline(Vector2(cx, cy), 22.0,
				col if lit else col.darkened(0.6), 2.0, 22)
			# Inner glow
			draw_circle(Vector2(cx, cy), 14.0, bulb_col)
			# Tiny number underneath each bulb (room id 1..12)
			draw_string(_font, Vector2(cx - 8, cy + 32),
				"%02d" % (idx + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 9,
				col.darkened(0.3))
	# Right side: total power draw + flicker count
	var rx: float = SIZE.x - 130
	draw_string(_font, Vector2(rx, 80), "CIRCUIT", HORIZONTAL_ALIGNMENT_LEFT,
		-1, 11, col.darkened(0.2))
	var draw_w: float = (PowerManager.addons.get(addon_id, {}).get("cost", 0.0)
		if PowerManager else 0.0)
	draw_string(_font, Vector2(rx, 110), "%.1f kW" % draw_w,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 18, col)
	var flick: int = int((1.0 - hp) * 60.0 + sin(_time * 5.0) * 2.0)
	draw_string(_font, Vector2(rx, 150), "FLK %d/m" % flick,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 12, col.darkened(0.1))
	# Status at bottom
	var status: String
	var status_col: Color = col
	if not active:
		status = "MASTER  OFFLINE"
		status_col = col.darkened(0.4)
	elif hp < 0.3:
		status = "FAULT  %d%%" % int(hp * 100)
		status_col = COL_CRITICAL
	else:
		status = "%s  GRID  ACTIVE" % label
	_centered_text(status, 16, status_col, SIZE.y - 38)

# ============================================================
# Helpers
# ============================================================

func _draw_hex_at(center: Vector2, radius: float, rot: float,
		color: Color, width: float) -> void:
	var pts: Array = []
	for i in range(6):
		var a: float = rot + (TAU / 6.0) * i
		pts.append(center + Vector2(cos(a), sin(a)) * radius)
	for i in range(6):
		draw_line(pts[i], pts[(i + 1) % 6], color, width, true)

func _draw_circle_outline(center: Vector2, radius: float, color: Color,
		width: float, segments: int) -> void:
	for i in range(segments):
		var a1: float = TAU * i / segments
		var a2: float = TAU * (i + 1) / segments
		var p1: Vector2 = center + Vector2(cos(a1), sin(a1)) * radius
		var p2: Vector2 = center + Vector2(cos(a2), sin(a2)) * radius
		draw_line(p1, p2, color, width, true)

func _horiz_bar(pos: Vector2, sz: Vector2, fill: float, color: Color) -> void:
	draw_rect(Rect2(pos, sz), color.darkened(0.65), false, 1.2)
	draw_rect(Rect2(pos + Vector2(2, 2),
		Vector2((sz.x - 4) * clampf(fill, 0.0, 1.0), sz.y - 4)), color)

func _named_bar(label: String, x: float, y: float, w: float, fill: float,
		color: Color) -> void:
	draw_string(_font, Vector2(x, y - 4), label,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 11, color.darkened(0.2))
	_horiz_bar(Vector2(x + 60, y - 14), Vector2(w - 60, 12), fill, color)
	draw_string(_font, Vector2(x + w - 36, y), "%d" % int(fill * 100),
		HORIZONTAL_ALIGNMENT_LEFT, -1, 11, color)

func _centered_text(s: String, font_size: int, color: Color, y: float) -> void:
	draw_string(_font, Vector2(0, y), s, HORIZONTAL_ALIGNMENT_CENTER,
		SIZE.x, font_size, color)

func _avg_room_o2() -> float:
	if ShipState.room_o2.is_empty(): return 1.0
	var sum: float = 0.0
	for v in ShipState.room_o2.values():
		sum += float(v)
	return sum / ShipState.room_o2.size()

# ---- waveform advancers ----

func _advance_ecg(delta: float) -> void:
	# Scroll left by SCROLL_PER_SEC samples/sec. Shift then add 1 sample
	# to the end. Heart-beat shape generated from current time.
	var per_sec: float = 100.0
	var shift: int = int(per_sec * delta + randf() * 0.2)
	if shift <= 0: return
	for i in range(_ecg.size() - shift):
		_ecg[i] = _ecg[i + shift]
	var hp: float = ShipState.get_subsystem_hp(addon_id) if addon_id == "life_support" else 1.0
	var active: bool = PowerManager.is_active("life_support") if addon_id == "life_support" else true
	for s in range(shift):
		_ecg[_ecg.size() - shift + s] = _ecg_sample(_time + s / per_sec, hp, active)

func _ecg_sample(t: float, hp: float, active: bool) -> float:
	if not active or hp <= 0.0: return 0.0
	# Heartbeat at 1 Hz base — characteristic QRS spike
	var beat_period: float = lerpf(1.4, 0.6, 1.0 - hp)  # damaged = faster
	var phase: float = fmod(t, beat_period) / beat_period
	if phase < 0.05:
		return -0.15 * sin(phase * PI / 0.05)
	elif phase < 0.10:
		return 1.0 * sin((phase - 0.05) * PI / 0.05)
	elif phase < 0.18:
		return -0.30 * sin((phase - 0.10) * PI / 0.08)
	elif phase < 0.32:
		return 0.18 * sin((phase - 0.18) * PI / 0.14)
	return 0.0

func _advance_o2_wave(delta: float) -> void:
	var per_sec: float = 60.0
	var shift: int = int(per_sec * delta + 0.5)
	if shift <= 0: return
	for i in range(_o2_wave.size() - shift):
		_o2_wave[i] = _o2_wave[i + shift]
	var hp: float = ShipState.get_subsystem_hp("o2_recycler") if addon_id == "o2_recycler" else 1.0
	var active: bool = PowerManager.is_active("o2_recycler") if addon_id == "o2_recycler" else true
	for s in range(shift):
		var t: float = _time + s / per_sec
		var amp: float = 1.0 if (active and hp > 0.0) else 0.0
		_o2_wave[_o2_wave.size() - shift + s] = amp * (
			0.6 * sin(t * 3.5) + 0.25 * sin(t * 7.1) + 0.15 * sin(t * 11.0))
