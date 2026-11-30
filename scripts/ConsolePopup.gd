extends Control
# ConsolePopup — full-screen overlay shown when the player taps E on a
# subsystem console. Pauses the world. INFO + CONTROL only (per the
# new architecture). Repair lives on the service-panel EquipmentRepair
# Interactable in the same room.
#
# Per-system control mapping:
#   interior_lights: per-room ON/OFF toggles arranged like the ship layout
#   shields:        per-quadrant readout (read-only for now)
#   o2_recycler:    per-room O2 readout (read-only)
#   life_support:   bio telemetry (read-only)
#   exterior_lights: nav segment readout (read-only)

const COL_BACKDROP   := Color(0.0, 0.0, 0.0, 0.78)
const COL_PANEL_BG   := Color(0.025, 0.04, 0.035, 0.96)  # slightly sickly green-black
const COL_PANEL_LINE := Color(0.78, 0.55, 0.22, 0.85)
const COL_STENCIL    := Color(0.78, 0.55, 0.22, 0.95)
const COL_STENCIL_DIM := Color(0.62, 0.45, 0.20, 0.65)
const COL_TEXT       := Color(0.85, 0.92, 0.95, 0.95)
const COL_TEXT_DIM   := Color(0.62, 0.72, 0.78, 0.75)
const COL_CRITICAL   := Color(0.98, 0.30, 0.18, 0.95)
const COL_OK         := Color(0.45, 0.95, 0.55, 0.90)

# Per-subsystem accent palette — desaturated, identity-matched (user-locked).
const ACCENTS := {
	"shields":      Color(0.20, 0.85, 1.00),   # saturated cyan — match reference glow
	"life_support": Color(0.50, 0.85, 0.72),
	"o2_recycler":  Color(0.50, 0.78, 0.85),
	"lights":       Color(1.00, 0.55, 0.18),   # warm amber-orange (reference)
}

# The popup is now a thin bottom-anchored strip — the main camera
# zooms to the in-world kiosk, so the popup is just controls + status,
# not a giant fake screen. Player sees through to the live ship behind.
const PANEL_SIZE := Vector2(1240, 220)
# Vertical strip near the bottom of the popup for per-subsystem controls.
const CONTROLS_STRIP_HEIGHT := 120.0

# Emitted when the popup closes (Esc or close button). Combat listens
# and tweens the main camera back to top-down.
signal closed

var addon_id: String = ""
var addon_label: String = ""
var accent: Color = Color.WHITE

var _backdrop: ColorRect = null
var _panel: Control = null
var _title: Label = null
var _accent_rule: ColorRect = null
var _control_panel: Control = null        # per-system custom controls live here
var _status_label: Label = null
var _power_label: Label = null
var _power_button: Button = null
var _power_button_b: Button = null  # second power button — composites only
var _close_button: Button = null

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_build()
	# (No state-listener connections — the popup no longer renders
	# per-subsystem readouts. Camera zoom + screen content do that work.)

func _build() -> void:
	# Transparent backdrop — clicks are absorbed (so the game world
	# doesn't take input through it) but the camera-zoomed view of the
	# real in-world kiosk shows through. No more dark wash.
	_backdrop = ColorRect.new()
	_backdrop.color = Color(0, 0, 0, 0)
	_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_backdrop)
	# Tiny hint at the bottom-left telling the player how to exit.
	# No other chrome — the camera-zoomed view of the real kiosk IS
	# the screen; controls will live on the screen / service panel.
	_panel = Control.new()
	_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_panel)
	var hint := _mk_label("[ESC] back", COL_STENCIL_DIM, 12, false)
	hint.position = Vector2(24, -28)
	hint.anchor_top = 1.0; hint.anchor_bottom = 1.0
	hint.size = Vector2(200, 18)
	_panel.add_child(hint)

func _mk_label(text: String, color: Color, font_size: int,
		center: bool) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", color)
	l.add_theme_font_size_override("font_size", font_size)
	if center:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l

func _mk_button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.flat = false
	b.process_mode = Node.PROCESS_MODE_ALWAYS
	b.add_theme_color_override("font_color", COL_STENCIL)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_color_override("font_pressed_color", Color.WHITE)
	b.add_theme_color_override("font_disabled_color", COL_STENCIL_DIM)
	b.add_theme_font_size_override("font_size", 13)
	return b

# ---- public api ----

func open(id: String, label: String, _legacy_accent: Color) -> void:
	addon_id = id
	addon_label = label
	accent = ACCENTS.get(id, _legacy_accent)
	# No popup UI to populate — the main camera zoom handles visuals,
	# Esc handler handles input. (Per-system controls will reappear
	# either on the screen itself or on a separate service panel.)
	visible = true
	get_tree().paused = true

func close() -> void:
	if not visible: return
	visible = false
	get_tree().paused = false
	closed.emit()

# ---- per-system control panel population ----

func _build_control_panel() -> void:
	# Clear existing
	for c in _control_panel.get_children():
		c.queue_free()
	# Header
	var hdr := _mk_label("CONTROL", COL_TEXT_DIM, 12, false)
	hdr.position = Vector2(0, 0)
	hdr.size = Vector2(_control_panel.size.x, 18)
	_control_panel.add_child(hdr)
	match addon_id:
		"lights": _build_lights_control()  # composite — INT toggles
		"shields": _build_quadrant_readout()
		"o2_recycler": _build_rooms_o2_readout()
		"life_support": _build_life_readout()
		_: _build_default()

func _build_lights_control() -> void:
	# Single-row 8-cell strip across the full popup width — one button
	# per room. Click any room to toggle its light independent of the
	# master power.
	const ROOM_ORDER := ["bridge", "medbay", "quarters", "workshop",
		"engineering", "reactor", "cargo", "life_support"]
	var label_for := {
		"bridge": "BRDG", "medbay": "MED", "quarters": "QTRS", "workshop": "WKSP",
		"engineering": "ENGN", "reactor": "RCTR", "cargo": "CRGO", "life_support": "LIFE",
	}
	var header := _mk_label("ROOM LIGHTS", COL_TEXT_DIM, 11, false)
	header.position = Vector2(0, 0)
	header.size = Vector2(_control_panel.size.x, 16)
	_control_panel.add_child(header)
	var cell_w: float = (_control_panel.size.x - 14) / 8.0
	var cell_h: float = 80.0
	for col_idx in range(8):
		var rid: String = ROOM_ORDER[col_idx]
		var btn := Button.new()
		btn.text = label_for.get(rid, rid.left(4)).to_upper()
		btn.position = Vector2(col_idx * (cell_w + 2), 20)
		btn.size = Vector2(cell_w - 2, cell_h)
		btn.process_mode = Node.PROCESS_MODE_ALWAYS
		btn.add_theme_font_size_override("font_size", 12)
		btn.tooltip_text = "toggle %s lights" % rid
		btn.pressed.connect(_on_room_light_toggle.bind(rid))
		btn.set_meta("rid", rid)
		_control_panel.add_child(btn)
	_refresh_lights_buttons()

func _on_room_light_toggle(rid: String) -> void:
	var cur: bool = ShipState.is_room_light_enabled(rid)
	ShipState.set_room_light(rid, not cur)

func _refresh_lights_buttons() -> void:
	for child in _control_panel.get_children():
		if not (child is Button): continue
		if not child.has_meta("rid"): continue
		var rid: String = child.get_meta("rid")
		var on: bool = ShipState.is_room_light_enabled(rid)
		(child as Button).add_theme_color_override("font_color",
			accent if on else COL_TEXT_DIM)
		(child as Button).add_theme_color_override("font_hover_color",
			Color.WHITE)
		(child as Button).modulate = Color.WHITE if on else Color(0.6, 0.6, 0.6)

func _build_quadrant_readout() -> void:
	# Single-shield model now — show overall shield HP percentage.
	var hp: float = ShipState.get_subsystem_hp("shields")
	var lbl := _mk_label("SHIELD INTEGRITY", accent, 13, true)
	lbl.position = Vector2(0, 16)
	lbl.size = Vector2(_control_panel.size.x, 18)
	_control_panel.add_child(lbl)
	var pct := _mk_label("%d%%" % int(hp * 100), COL_TEXT, 32, true)
	pct.position = Vector2(0, 38)
	pct.size = Vector2(_control_panel.size.x, 44)
	_control_panel.add_child(pct)

func _build_rooms_o2_readout() -> void:
	# Per-room O2 in a horizontal strip — 8 cells in one row, matching
	# the lights layout.
	const ROOM_ORDER := ["bridge", "medbay", "quarters", "workshop",
		"engineering", "reactor", "cargo", "life_support"]
	var label_for := {
		"bridge": "BRDG", "medbay": "MED", "quarters": "QTRS", "workshop": "WKSP",
		"engineering": "ENGN", "reactor": "RCTR", "cargo": "CRGO", "life_support": "LIFE",
	}
	var header := _mk_label("ROOM O2", COL_TEXT_DIM, 11, false)
	header.position = Vector2(0, 0)
	header.size = Vector2(_control_panel.size.x, 16)
	_control_panel.add_child(header)
	var cell_w: float = (_control_panel.size.x - 14) / 8.0
	for col_idx in range(8):
		var rid: String = ROOM_ORDER[col_idx]
		var o2: float = float(ShipState.room_o2.get(rid, 1.0))
		var pct: int = int(o2 * 100)
		var col: Color = accent if o2 > 0.6 else (Color(1.0, 0.55, 0.18)
			if o2 > 0.25 else COL_CRITICAL)
		var name_lbl := _mk_label(label_for.get(rid, rid.left(4)).to_upper(),
			COL_TEXT_DIM, 11, true)
		name_lbl.position = Vector2(col_idx * (cell_w + 2), 22)
		name_lbl.size = Vector2(cell_w - 2, 16)
		_control_panel.add_child(name_lbl)
		var val_lbl := _mk_label("%d%%" % pct, col, 24, true)
		val_lbl.position = Vector2(col_idx * (cell_w + 2), 42)
		val_lbl.size = Vector2(cell_w - 2, 32)
		_control_panel.add_child(val_lbl)

func _build_life_readout() -> void:
	# Horizontal stat strip — 4 cells across the popup width.
	var hp: float = ShipState.get_subsystem_hp("life_support")
	var heat: float = ShipState.ship_heat
	var cells := [
		["HP UNIT", "%d%%" % int(hp * 100), accent],
		["SHIP HEAT", "%d%%" % int(heat * 100),
			COL_CRITICAL if heat > 0.7 else accent],
		["PRESS", "OK" if PowerManager.is_active("life_support") else "FAIL",
			COL_CRITICAL if not PowerManager.is_active("life_support") else accent],
		["RHYTHM", "SINUS" if hp > 0.5 else "ARRHY",
			COL_CRITICAL if hp <= 0.5 else accent],
	]
	var cell_w: float = _control_panel.size.x / 4.0
	for col_idx in range(cells.size()):
		var cell: Array = cells[col_idx]
		var name_lbl := _mk_label(cell[0], COL_TEXT_DIM, 12, true)
		name_lbl.position = Vector2(col_idx * cell_w, 8)
		name_lbl.size = Vector2(cell_w, 18)
		_control_panel.add_child(name_lbl)
		var val_lbl := _mk_label(cell[1], cell[2], 28, true)
		val_lbl.position = Vector2(col_idx * cell_w, 30)
		val_lbl.size = Vector2(cell_w, 40)
		_control_panel.add_child(val_lbl)

func _build_nav_segments() -> void:
	var hp: float = ShipState.get_subsystem_hp("exterior_lights")
	var active: bool = PowerManager.is_active("exterior_lights")
	var segs := ["BOW PORT", "BOW STBD", "DORSAL", "VENTRAL",
		"AFT PORT", "AFT STBD"]
	var y: float = 28.0
	for s in segs:
		var on: bool = active and hp > 0.3 and randf() > 0.15  # rough flicker
		var col: Color = accent if on else COL_TEXT_DIM
		var l := _mk_label("●  %s   %s" % [s, "LIT" if on else "—"],
			col, 12, false)
		l.position = Vector2(0, y)
		l.size = Vector2(_control_panel.size.x, 16)
		_control_panel.add_child(l)
		y += 18

func _build_default() -> void:
	var l := _mk_label("(no control mapped)", COL_TEXT_DIM, 12, true)
	l.position = Vector2(0, 80)
	l.size = Vector2(_control_panel.size.x, 18)
	_control_panel.add_child(l)

# ---- callbacks ----

func _on_state_dirty(id: String, _v: float) -> void:
	if id == addon_id and visible: _refresh()

func _on_state_dirty_str(_s: String) -> void:
	if visible: _refresh()

func _on_room_light_changed(_rid: String, _on: bool) -> void:
	if visible and addon_id == "interior_lights":
		_refresh_lights_buttons()

func _on_power_pressed_a() -> void:
	if PowerManager == null: return
	# Composites: toggle the FIRST resolved addon (e.g. interior_lights).
	# Singles: toggle that addon.
	var ids: Array = ShipState.resolve_composite(addon_id)
	var id: String = ids[0]
	PowerManager.set_active(id, not PowerManager.is_active(id))
	_refresh()

func _on_power_pressed_b() -> void:
	if PowerManager == null: return
	var ids: Array = ShipState.resolve_composite(addon_id)
	if ids.size() < 2: return
	var id: String = ids[1]
	PowerManager.set_active(id, not PowerManager.is_active(id))
	_refresh()

# ---- display refresh ----

func _refresh() -> void:
	var ids: Array = ShipState.resolve_composite(addon_id)
	var is_comp: bool = ids.size() > 1
	var hp: float = ShipState.composite_hp(addon_id) if is_comp \
		else ShipState.get_subsystem_hp(addon_id)
	var pct: int = int(round(hp * 100))
	var status: String
	var status_col: Color
	if hp >= 0.995:
		status = "STATUS:  NOMINAL"
		status_col = COL_OK
	elif hp >= 0.5:
		status = "STATUS:  DAMAGED  (%d%%)   →  service panel" % pct
		status_col = Color(1.0, 0.65, 0.20, 0.95)
	elif hp > 0.0:
		status = "STATUS:  CRITICAL  (%d%%)   →  service panel" % pct
		status_col = COL_CRITICAL
	else:
		status = "STATUS:  OFFLINE   →  service panel"
		status_col = COL_CRITICAL
	_status_label.text = status
	_status_label.add_theme_color_override("font_color", status_col)
	# Power line — sums kW across composite circuits.
	var total_kw: float = 0.0
	var any_active: bool = false
	for id in ids:
		if PowerManager.is_active(id):
			total_kw += float(PowerManager.addons.get(id, {}).get("cost", 0.0))
			any_active = true
	_power_label.text = "POWER:  %s    DRAW:  %.1f kW" % [
		"ACTIVE" if any_active else "DOWN", total_kw]
	# Two power buttons for composites; one for singles.
	if is_comp:
		var a_active: bool = PowerManager.is_active(ids[0])
		var b_active: bool = PowerManager.is_active(ids[1])
		_power_button.text = "%s  %s" % [
			_pretty_id(ids[0]), "OFF" if a_active else "ON"]
		_power_button_b.text = "%s  %s" % [
			_pretty_id(ids[1]), "OFF" if b_active else "ON"]
		_power_button_b.visible = true
	else:
		var active: bool = PowerManager.is_active(addon_id)
		_power_button.text = "POWER  %s" % ("OFF" if active else "ON")
		_power_button_b.visible = false

func _pretty_id(id: String) -> String:
	# "interior_lights" -> "INT", "exterior_lights" -> "EXT", etc.
	if id.begins_with("interior_"): return "INT"
	if id.begins_with("exterior_"): return "EXT"
	return id.to_upper().substr(0, 6)

# ---- input ----

func _unhandled_input(event: InputEvent) -> void:
	if not visible: return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE:
			close()
			get_viewport().set_input_as_handled()
