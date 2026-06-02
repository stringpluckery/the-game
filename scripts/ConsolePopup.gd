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

const PANEL_SIZE := Vector2(1100, 760)
# Hi-def hologram region — 4:3 to match 1024×768 HudViewport.
const HUD_RECT_SIZE := Vector2(720, 540)
const HudViewportScript = preload("res://scripts/HudViewport.gd")
const HudOverlayScript = preload("res://scripts/HudOverlay.gd")
const ShieldsPanelScript = preload("res://scripts/ShieldsPanel.gd")

var addon_id: String = ""
var addon_label: String = ""
var accent: Color = Color.WHITE

var _backdrop: ColorRect = null
var _panel: Control = null
var _title: Label = null
var _accent_rule: ColorRect = null
var _hud_rect: TextureRect = null         # displays the HudViewport texture
var _hud_overlay: Control = null          # 2D sharp text on top of HUD
var _hud_viewports: Dictionary = {}       # addon_id -> HudViewport
var _shields_panel: Control = null        # dedicated shields control
var _control_panel: Control = null  # per-system custom controls live here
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
	if ShipState.has_signal("subsystem_hp_changed"):
		ShipState.subsystem_hp_changed.connect(_on_state_dirty)
	if PowerManager.has_signal("state_changed"):
		PowerManager.state_changed.connect(_on_state_dirty_str)
	if ShipState.has_signal("room_light_changed"):
		ShipState.room_light_changed.connect(_on_room_light_changed)

func _build() -> void:
	_backdrop = ColorRect.new()
	_backdrop.color = COL_BACKDROP
	_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_backdrop)
	_panel = Control.new()
	_panel.anchor_left = 0.5; _panel.anchor_right = 0.5
	_panel.anchor_top = 0.5; _panel.anchor_bottom = 0.5
	_panel.offset_left = -PANEL_SIZE.x / 2.0
	_panel.offset_right = PANEL_SIZE.x / 2.0
	_panel.offset_top = -PANEL_SIZE.y / 2.0
	_panel.offset_bottom = PANEL_SIZE.y / 2.0
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_panel)
	# Panel backdrop
	var pbg := ColorRect.new()
	pbg.color = COL_PANEL_BG
	pbg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pbg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_panel.add_child(pbg)
	# Top/bottom amber rules
	var top_rule := ColorRect.new()
	top_rule.color = COL_PANEL_LINE
	top_rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_rule.anchor_right = 1.0
	top_rule.offset_bottom = 1.0
	_panel.add_child(top_rule)
	var bot_rule := ColorRect.new()
	bot_rule.color = COL_PANEL_LINE
	bot_rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bot_rule.anchor_right = 1.0; bot_rule.anchor_top = 1.0; bot_rule.anchor_bottom = 1.0
	bot_rule.offset_top = -1.0
	_panel.add_child(bot_rule)
	# Title
	_title = _mk_label("", COL_STENCIL, 22, true)
	_title.position = Vector2(28, 16)
	_title.size = Vector2(PANEL_SIZE.x - 56, 30)
	_panel.add_child(_title)
	# Accent rule under title
	_accent_rule = ColorRect.new()
	_accent_rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_accent_rule.position = Vector2(28, 50)
	_accent_rule.size = Vector2(PANEL_SIZE.x - 56, 1.5)
	_panel.add_child(_accent_rule)
	# 3D HUD hologram (LEFT side) — TextureRect bound to HudViewport.
	_hud_rect = TextureRect.new()
	_hud_rect.position = Vector2(28, 64)
	_hud_rect.size = HUD_RECT_SIZE
	_hud_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_hud_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_hud_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(_hud_rect)
	# 2D sharp overlay on top of the hologram — same position + size,
	# transparent background, only drawn primitives render.
	_hud_overlay = HudOverlayScript.new()
	_hud_overlay.position = Vector2(28, 64)
	_hud_overlay.size = HUD_RECT_SIZE
	_hud_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(_hud_overlay)
	# Dedicated shields panel — uses its own 2D rendering. Shown for
	# addon_id="shields"; hidden otherwise.
	_shields_panel = ShieldsPanelScript.new()
	_shields_panel.position = Vector2(28, 64)
	_shields_panel.size = Vector2(PANEL_SIZE.x - 56, HUD_RECT_SIZE.y)
	_shields_panel.visible = false
	_panel.add_child(_shields_panel)
	# HudViewports — one per subsystem including shields. For shields,
	# the viewport renders as backdrop chrome with the ShieldsPanel
	# (ship + arcs + knob) layered on top.
	for id in ["shields", "o2_recycler", "life_support", "lights"]:
		var vp: SubViewport = HudViewportScript.new()
		add_child(vp)
		var hg: Node = vp.hologram
		# Call set_accent() — it retints existing materials. Setting the
		# accent var directly would no-op because the materials were
		# already overridden white during HudHologram._ready.
		(hg as Object).set("addon_id", id)
		if hg.has_method("set_accent"):
			hg.set_accent(ACCENTS.get(id, Color.WHITE))
		else:
			(hg as Object).set("accent", ACCENTS.get(id, Color.WHITE))
		_hud_viewports[id] = vp
	# Control panel (RIGHT side) — populated per-subsystem in open().
	_control_panel = Control.new()
	_control_panel.position = Vector2(28 + HUD_RECT_SIZE.x + 16, 64)
	_control_panel.size = Vector2(
		PANEL_SIZE.x - 28 - 16 - 28 - HUD_RECT_SIZE.x,
		HUD_RECT_SIZE.y)
	_control_panel.mouse_filter = Control.MOUSE_FILTER_PASS
	_panel.add_child(_control_panel)
	# Status row
	_status_label = _mk_label("", COL_TEXT, 16, false)
	_status_label.position = Vector2(28, 64 + HUD_RECT_SIZE.y + 18)
	_status_label.size = Vector2(PANEL_SIZE.x - 56, 22)
	_panel.add_child(_status_label)
	_power_label = _mk_label("", COL_TEXT_DIM, 14, false)
	_power_label.position = Vector2(28, 64 + HUD_RECT_SIZE.y + 46)
	_power_label.size = Vector2(PANEL_SIZE.x - 56, 20)
	_panel.add_child(_power_label)
	# Buttons
	_power_button = _mk_button("POWER")
	_power_button.position = Vector2(28, PANEL_SIZE.y - 50)
	_power_button.custom_minimum_size = Vector2(180, 32)
	_power_button.pressed.connect(_on_power_pressed_a)
	_panel.add_child(_power_button)
	# Second power button — shown only for composite subsystems
	# (lights = INT + EXT).
	_power_button_b = _mk_button("POWER B")
	_power_button_b.position = Vector2(220, PANEL_SIZE.y - 50)
	_power_button_b.custom_minimum_size = Vector2(180, 32)
	_power_button_b.pressed.connect(_on_power_pressed_b)
	_panel.add_child(_power_button_b)
	_close_button = _mk_button("CLOSE  [ESC]")
	_close_button.position = Vector2(PANEL_SIZE.x - 28 - 200, PANEL_SIZE.y - 50)
	_close_button.custom_minimum_size = Vector2(200, 32)
	_close_button.pressed.connect(close)
	_panel.add_child(_close_button)
	# Helper text — reminds player where repair lives
	var repair_hint := _mk_label(
		"repair @ service panel  →  hold E",
		COL_STENCIL_DIM, 12, true)
	repair_hint.position = Vector2(0, PANEL_SIZE.y - 18)
	repair_hint.size = Vector2(PANEL_SIZE.x, 14)
	_panel.add_child(repair_hint)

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
	_title.text = "[ %s ]" % label.to_upper()
	_accent_rule.color = accent
	# Shields: HUD viewport behind (chrome) + ShieldsPanel on top (data).
	# Other systems: HUD viewport + generic 2D overlay + right-side controls.
	var vp: SubViewport = _hud_viewports.get(id, null)
	if vp != null:
		_hud_rect.texture = vp.get_texture()
	else:
		_hud_rect.texture = ConsoleScreens.get_texture(id)
	_hud_rect.visible = true
	if id == "shields":
		_shields_panel.visible = true
		_hud_overlay.visible = false
		_control_panel.visible = false  # shields owns its own controls
	else:
		_shields_panel.visible = false
		_hud_overlay.visible = true
		_control_panel.visible = true
		(_hud_overlay as Object).set("addon_id", id)
		(_hud_overlay as Object).set("accent", accent)
		_hud_overlay.queue_redraw()
		_build_control_panel()
	_refresh()
	visible = true
	get_tree().paused = true

func close() -> void:
	if not visible: return
	visible = false
	get_tree().paused = false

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
	# Ship-layout 2x4 grid — top row = CMD deck, bottom row = ENG deck.
	# Click any room to toggle its light independent of the master.
	const CMD_ORDER := ["bridge", "medbay", "quarters", "workshop"]
	const ENG_ORDER := ["engineering", "reactor", "cargo", "life_support"]
	var label_for := {
		"bridge": "BRDG", "medbay": "MED", "quarters": "QTRS", "workshop": "WKSP",
		"engineering": "ENGN", "reactor": "RCTR", "cargo": "CRGO", "life_support": "LIFE",
	}
	var deck_lbl_cmd := _mk_label("CMD DECK", COL_TEXT_DIM, 11, false)
	deck_lbl_cmd.position = Vector2(0, 24)
	_control_panel.add_child(deck_lbl_cmd)
	var deck_lbl_eng := _mk_label("ENG DECK", COL_TEXT_DIM, 11, false)
	deck_lbl_eng.position = Vector2(0, 120)
	_control_panel.add_child(deck_lbl_eng)
	var cell_w: float = (_control_panel.size.x - 12) / 4.0
	var cell_h: float = 64.0
	for row_idx in range(2):
		var order: Array = CMD_ORDER if row_idx == 0 else ENG_ORDER
		var base_y: float = 42.0 + row_idx * 96
		for col_idx in range(4):
			var rid: String = order[col_idx]
			var btn := Button.new()
			btn.text = label_for.get(rid, rid.left(4)).to_upper()
			btn.position = Vector2(col_idx * cell_w, base_y)
			btn.size = Vector2(cell_w - 6, cell_h)
			btn.process_mode = Node.PROCESS_MODE_ALWAYS
			btn.add_theme_font_size_override("font_size", 11)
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
	# Shield quadrants — read-only for now. Mapped diagrammatically
	# (top=FWD, bottom=AFT, sides=PORT/STBD).
	var hp: float = ShipState.get_subsystem_hp("shields")
	var quads := [["FWD", 0.5, 0], ["AFT", 0.5, 2], ["PORT", 0.0, 1], ["STBD", 1.0, 1]]
	var cell := Vector2(_control_panel.size.x / 3.0, 70.0)
	for q in quads:
		var name: String = q[0]
		var col_pos: float = q[1]
		var row_pos: int = q[2]
		var lbl := _mk_label(name, accent, 13, true)
		lbl.position = Vector2(col_pos * (_control_panel.size.x - cell.x),
			28 + row_pos * cell.y)
		lbl.size = Vector2(cell.x, 18)
		_control_panel.add_child(lbl)
		var pct := _mk_label("%d%%" % int(hp * 100), COL_TEXT, 18, true)
		pct.position = Vector2(col_pos * (_control_panel.size.x - cell.x),
			46 + row_pos * cell.y)
		pct.size = Vector2(cell.x, 24)
		_control_panel.add_child(pct)

func _build_rooms_o2_readout() -> void:
	# Per-room O2 list — same data the small screen shows but labeled.
	var y: float = 28.0
	for rid in ShipState.room_o2.keys():
		var o2: float = float(ShipState.room_o2[rid])
		var pct: int = int(o2 * 100)
		var col: Color = accent if o2 > 0.6 else (Color(1.0, 0.55, 0.18)
			if o2 > 0.25 else COL_CRITICAL)
		var lbl := _mk_label("%s   %d%%" % [rid.to_upper(), pct], col, 13, false)
		lbl.position = Vector2(0, y)
		lbl.size = Vector2(_control_panel.size.x, 18)
		_control_panel.add_child(lbl)
		y += 22

func _build_life_readout() -> void:
	var hp: float = ShipState.get_subsystem_hp("life_support")
	var heat: float = ShipState.ship_heat
	var lines := [
		"VITALS",
		"  HP UNIT      %d%%" % int(hp * 100),
		"  SHIP HEAT    %d%%" % int(heat * 100),
		"  PRESS NOM    %s" % ("OK" if PowerManager.is_active("life_support") else "FAIL"),
		"",
		"PULSE",
		"  AVG BPM      %d" % int(60 + (1.0 - hp) * 40),
		"  RHYTHM       %s" % ("SINUS" if hp > 0.5 else "ARRHY"),
	]
	var y: float = 28.0
	for s in lines:
		var col: Color = accent if not s.begins_with("  ") else COL_TEXT
		var l := _mk_label(s, col, 12, false)
		l.position = Vector2(0, y)
		l.size = Vector2(_control_panel.size.x, 16)
		_control_panel.add_child(l)
		y += 18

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
