extends Control
# HUD root — slim FTL-style strips, not big square frames.
#
# Layout (per STYLE_GUIDE §10):
#   ┌──────────── VITALS STRIP (top, full width, h=50) ────────────┐
#   │ HULL [=========]  SHIELDS ●●●  SCRAP 42  FUEL 8  REACTOR 8/10 │
#   ├──────────────────────────────────────────────────────────────┤
#   │ CREW │                                                       │
#   │ ●VEX │                  GAME WORLD                           │
#   │ ●MIRA│                                                       │
#   │ ─    │                                                       │
#   ├──────────────────────────────────────────────────────────────┤
#   │ PWR │ WEAPONS │  INT  EXT  │  CMD HINTS                      │
#   └──────────────────────────────────────────────────────────────┘
#
# Quick menu is centered on pause.

const HudBracketClass = preload("res://scripts/HudBracket.gd")

# Palette
const COL_CYAN  := Color(0.40, 0.85, 1.0)
const COL_AMBER := Color(0.95, 0.72, 0.30)
const COL_GREEN := Color(0.45, 1.0, 0.55)
const COL_RED   := Color(0.95, 0.40, 0.30)
const COL_LABEL := Color(0.78, 0.88, 0.92)
const COL_DIM   := Color(0.45, 0.55, 0.60)

var ship: Node3D = null
var combat: Node = null

# Frame refs
var f_vitals
var f_crew
var f_bottom
var quick_menu_root

# Widgets
var power_meter: Control
var power_label: Label
var btn_interior: Button
var btn_exterior: Button
var hull_bar: Control
var shields_label: Label
var scrap_label: Label
var fuel_label: Label
var reactor_label: Label
var deck_label: Label
var weapon_slot_labels: Array = []
var crew_rows: Array = []
var quick_buttons: Dictionary = {}
var state_label: Label  # legacy

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	anchor_left = 0; anchor_top = 0
	anchor_right = 1; anchor_bottom = 1
	offset_left = 0; offset_top = 0; offset_right = 0; offset_bottom = 0
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	for c in get_children(): c.queue_free()
	_build_vitals_strip()
	_build_crew_column()
	_build_bottom_strip()
	_build_quick_menu()
	PowerManager.demand_changed.connect(_refresh)
	PowerManager.state_changed.connect(_on_state_changed)

func bind_ship(s: Node3D) -> void:
	ship = s
	_refresh()

func bind_combat(c: Node) -> void:
	combat = c
	_populate_crew_rows()
	_refresh()

# ---- Helpers ----

func _mk_label(text: String, color: Color = COL_LABEL, size_px: int = 10) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", color)
	l.add_theme_font_size_override("font_size", size_px)
	return l

func _mk_button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.flat = true
	b.add_theme_color_override("font_color", COL_LABEL)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_color_override("font_pressed_color", Color.WHITE)
	b.add_theme_font_size_override("font_size", 10)
	b.process_mode = Node.PROCESS_MODE_ALWAYS
	return b

func _mk_frame(title: String, accent: Color):
	var f = HudBracketClass.new()
	f.accent_color = accent
	f.title_text = title
	f.bracket_size = 14.0
	f.title_band_height = 14.0
	f.mouse_filter = Control.MOUSE_FILTER_PASS
	f.add_theme_constant_override("margin_left", 10)
	f.add_theme_constant_override("margin_right", 10)
	f.add_theme_constant_override("margin_top", 18)
	f.add_theme_constant_override("margin_bottom", 6)
	return f

# ---- 1. VITALS strip (top) ----

func _build_vitals_strip() -> void:
	f_vitals = _mk_frame("VITALS", COL_CYAN)
	f_vitals.anchor_left = 0; f_vitals.anchor_right = 1
	f_vitals.anchor_top = 0; f_vitals.anchor_bottom = 0
	f_vitals.offset_left = 12; f_vitals.offset_right = -12
	f_vitals.offset_top = 8; f_vitals.offset_bottom = 60
	add_child(f_vitals)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 18)
	row.alignment = BoxContainer.ALIGNMENT_BEGIN
	f_vitals.add_child(row)
	# HULL section
	var hull_box := HBoxContainer.new()
	hull_box.add_theme_constant_override("separation", 6)
	row.add_child(hull_box)
	hull_box.add_child(_mk_label("HULL", COL_AMBER, 10))
	hull_bar = Control.new()
	hull_bar.custom_minimum_size = Vector2(180, 14)
	hull_bar.set_script(load("res://scripts/HudHpBar.gd"))
	hull_bar.set_meta("hp", 1.0)
	hull_box.add_child(hull_bar)
	# SHIELDS section
	row.add_child(_mk_label("│", COL_DIM, 14))
	row.add_child(_mk_label("SHIELDS", COL_AMBER, 10))
	shields_label = _mk_label("●●●", COL_CYAN, 14)
	row.add_child(shields_label)
	# Resources
	row.add_child(_mk_label("│", COL_DIM, 14))
	row.add_child(_mk_label("SCRAP", COL_AMBER, 10))
	scrap_label = _mk_label("42", COL_LABEL, 13)
	row.add_child(scrap_label)
	row.add_child(_mk_label("FUEL", COL_AMBER, 10))
	fuel_label = _mk_label("8", COL_LABEL, 13)
	row.add_child(fuel_label)
	row.add_child(_mk_label("REACTOR", COL_AMBER, 10))
	reactor_label = _mk_label("10", COL_LABEL, 13)
	row.add_child(reactor_label)
	# Spacer + ship name + deck indicator (right-aligned)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	row.add_child(_mk_label("CRADLE-7", COL_DIM, 11))
	row.add_child(_mk_label("│", COL_DIM, 14))
	row.add_child(_mk_label("DECK", COL_AMBER, 10))
	deck_label = _mk_label("—", COL_CYAN, 12)
	row.add_child(deck_label)
	row.add_child(_mk_label("[T]", COL_DIM, 9))

# ---- 2. CREW column (left) ----

func _build_crew_column() -> void:
	f_crew = _mk_frame("CREW", COL_GREEN)
	f_crew.anchor_left = 0; f_crew.anchor_right = 0
	f_crew.anchor_top = 0; f_crew.anchor_bottom = 0
	f_crew.offset_left = 12; f_crew.offset_right = 184
	f_crew.offset_top = 70; f_crew.offset_bottom = 240
	add_child(f_crew)
	var v := VBoxContainer.new()
	v.name = "CrewRows"
	v.add_theme_constant_override("separation", 4)
	f_crew.add_child(v)

func _populate_crew_rows() -> void:
	if not f_crew: return
	var v: Node = f_crew.get_node_or_null("CrewRows")
	if v == null: return
	for c in v.get_children(): c.queue_free()
	crew_rows.clear()
	var crews := [
		{ "name": "VEX",  "role": "PILOT", "has_hp": true,  "room": "BRIDGE"  },
		{ "name": null,   "role": "—",     "has_hp": false, "room": "—"       },
		{ "name": null,   "role": "—",     "has_hp": false, "room": "—"       },
		{ "name": null,   "role": "—",     "has_hp": false, "room": "—"       },
	]
	for cd in crews:
		v.add_child(_make_crew_row(cd))

func _make_crew_row(cd: Dictionary) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	row.custom_minimum_size = Vector2(0, 20)
	# Status dot
	var dot := ColorRect.new()
	dot.custom_minimum_size = Vector2(8, 8)
	dot.color = COL_GREEN if cd["name"] else COL_DIM.darkened(0.5)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(dot)
	# Name
	var name_text: String = cd["name"] if cd["name"] else "—"
	var name_lbl := _mk_label(name_text, COL_LABEL if cd["name"] else COL_DIM, 11)
	name_lbl.custom_minimum_size = Vector2(42, 0)
	row.add_child(name_lbl)
	# HP bar
	var bar: Control
	if cd["has_hp"]:
		bar = Control.new()
		bar.custom_minimum_size = Vector2(48, 6)
		bar.set_script(load("res://scripts/HudHpBar.gd"))
		bar.set_meta("hp", 1.0)
		bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	else:
		bar = _mk_label("────", COL_DIM, 10)
	row.add_child(bar)
	# Room label
	var room_lbl := _mk_label(cd["room"], COL_DIM, 9)
	room_lbl.custom_minimum_size = Vector2(48, 0)
	row.add_child(room_lbl)
	if cd["has_hp"]:
		crew_rows.append({ "name": cd["name"], "hp_bar": bar, "room_label": room_lbl })
	return row

# ---- 3. Bottom strip — POWER + WEAPONS + TOGGLES + HINTS ----

func _build_bottom_strip() -> void:
	f_bottom = _mk_frame("CONTROL", COL_CYAN)
	f_bottom.anchor_left = 0; f_bottom.anchor_right = 1
	f_bottom.anchor_top = 1; f_bottom.anchor_bottom = 1
	f_bottom.offset_left = 12; f_bottom.offset_right = -12
	f_bottom.offset_top = -100; f_bottom.offset_bottom = -8
	add_child(f_bottom)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 18)
	f_bottom.add_child(row)

	# --- POWER section (left) ---
	var pow_sec := HBoxContainer.new()
	pow_sec.add_theme_constant_override("separation", 6)
	row.add_child(pow_sec)
	var mbox := VBoxContainer.new()
	mbox.add_theme_constant_override("separation", 1)
	pow_sec.add_child(mbox)
	mbox.add_child(_mk_label("AVAIL", COL_AMBER, 9))
	power_meter = Control.new()
	power_meter.custom_minimum_size = Vector2(22, 56)
	power_meter.set_script(load("res://scripts/PowerMeter.gd"))
	mbox.add_child(power_meter)
	var nbox := VBoxContainer.new()
	nbox.add_theme_constant_override("separation", 1)
	pow_sec.add_child(nbox)
	nbox.add_child(_mk_label("POWER", COL_AMBER, 9))
	power_label = _mk_label("0.0/0.0", COL_LABEL, 12)
	nbox.add_child(power_label)
	nbox.add_child(_mk_label("free", COL_DIM, 9))

	# --- WEAPONS section (middle) ---
	row.add_child(_mk_label("│", COL_DIM, 30))
	var wsec := VBoxContainer.new()
	wsec.add_theme_constant_override("separation", 2)
	row.add_child(wsec)
	wsec.add_child(_mk_label("WEAPONS", COL_AMBER, 9))
	var wrow := HBoxContainer.new()
	wrow.add_theme_constant_override("separation", 4)
	wsec.add_child(wrow)
	weapon_slot_labels.clear()
	for i in range(4):
		var slot := _make_weapon_slot(i + 1)
		wrow.add_child(slot)

	# --- TOGGLES section ---
	row.add_child(_mk_label("│", COL_DIM, 30))
	var tsec := VBoxContainer.new()
	tsec.add_theme_constant_override("separation", 2)
	row.add_child(tsec)
	tsec.add_child(_mk_label("SYSTEMS", COL_AMBER, 9))
	btn_interior = _mk_button("INT  [I]")
	btn_interior.custom_minimum_size = Vector2(120, 18)
	btn_interior.pressed.connect(_toggle_interior)
	tsec.add_child(btn_interior)
	btn_exterior = _mk_button("EXT  [E]")
	btn_exterior.custom_minimum_size = Vector2(120, 18)
	btn_exterior.pressed.connect(_toggle_exterior)
	tsec.add_child(btn_exterior)
	# Mobile-friendly DECK button (so T key isn't required on touch)
	var btn_deck := _mk_button("DECK  [T]")
	btn_deck.custom_minimum_size = Vector2(120, 18)
	btn_deck.pressed.connect(_press_deck)
	tsec.add_child(btn_deck)

	# --- HINTS section ---
	row.add_child(_mk_label("│", COL_DIM, 30))
	var hsec := VBoxContainer.new()
	hsec.add_theme_constant_override("separation", 1)
	row.add_child(hsec)
	hsec.add_child(_mk_label("CMD", COL_AMBER, 9))
	hsec.add_child(_mk_label("[SPACE] pause + menu", COL_LABEL, 10))
	hsec.add_child(_mk_label("click room → move", COL_DIM, 9))

	# Spacer
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	state_label = Label.new(); state_label.visible = false
	row.add_child(state_label)

func _make_weapon_slot(hotkey: int) -> Control:
	# Tiny mini-bracket for each slot
	var slot: HBoxContainer = HBoxContainer.new()
	slot.add_theme_constant_override("separation", 3)
	slot.custom_minimum_size = Vector2(96, 36)
	# Hotkey label
	var hk := _mk_label("[%d]" % hotkey, COL_AMBER, 10)
	hk.custom_minimum_size = Vector2(18, 0)
	slot.add_child(hk)
	# Slot detail (currently empty)
	var detail := VBoxContainer.new()
	detail.add_theme_constant_override("separation", 1)
	slot.add_child(detail)
	var name_lbl := _mk_label("— MOUNT", COL_DIM, 10)
	detail.add_child(name_lbl)
	var bar := Control.new()
	bar.custom_minimum_size = Vector2(70, 4)
	bar.set_script(load("res://scripts/HudHpBar.gd"))
	bar.set_meta("hp", 0.0)
	detail.add_child(bar)
	weapon_slot_labels.append({ "name": name_lbl, "bar": bar })
	return slot

# ---- 4. Quick menu (centered, on pause) ----

func _build_quick_menu() -> void:
	quick_menu_root = HudBracketClass.new()
	quick_menu_root.accent_color = COL_CYAN
	quick_menu_root.title_text = "COMMAND  QUICK ACCESS"
	quick_menu_root.bracket_size = 22.0
	quick_menu_root.inner_alpha = 0.10
	quick_menu_root.custom_minimum_size = Vector2(440, 420)
	quick_menu_root.visible = false
	quick_menu_root.process_mode = Node.PROCESS_MODE_ALWAYS
	quick_menu_root.anchor_left = 0.5; quick_menu_root.anchor_right = 0.5
	quick_menu_root.anchor_top = 0.5; quick_menu_root.anchor_bottom = 0.5
	quick_menu_root.offset_left = -220; quick_menu_root.offset_top = -210
	quick_menu_root.offset_right = 220; quick_menu_root.offset_bottom = 210
	quick_menu_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(quick_menu_root)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	quick_menu_root.add_child(v)
	v.add_child(_mk_label("◢ DEFENSE", COL_AMBER, 10))
	var b1 := _mk_button("Toggle Shields")
	b1.custom_minimum_size = Vector2(260, 22)
	b1.pressed.connect(func(): _toggle_addon("shields"))
	v.add_child(b1); quick_buttons["shields"] = b1
	v.add_child(_mk_label("◢ LIFE SUPPORT", COL_AMBER, 10))
	var b2 := _mk_button("Toggle O2 Recycler")
	b2.custom_minimum_size = Vector2(260, 22)
	b2.pressed.connect(func(): _toggle_addon("o2_recycler"))
	v.add_child(b2); quick_buttons["o2_recycler"] = b2
	v.add_child(_mk_label("◢ DIAGNOSTICS", COL_AMBER, 10))
	for spec in [
		{"text": "Damage random door (TEST)", "fn": _damage_random_door},
		{"text": "Repair all doors (TEST)",   "fn": _repair_all_doors},
		{"text": "Damage crew (TEST)",        "fn": _damage_crew},
		{"text": "Heal crew (TEST)",          "fn": _heal_crew},
		{"text": "Hit shield (TEST)",         "fn": _hit_shield},
	]:
		var b := _mk_button(spec["text"])
		b.custom_minimum_size = Vector2(260, 22)
		b.pressed.connect(spec["fn"])
		v.add_child(b)
	v.add_child(_mk_label("press [SPACE] to resume", COL_DIM, 9))

func set_paused(paused: bool) -> void:
	if quick_menu_root: quick_menu_root.visible = paused

# ---- Callbacks ----

func _toggle_interior() -> void:
	if not ship: return
	ship.set_interior_lights(not ship.interior_lights_on)
	_refresh()

func _toggle_exterior() -> void:
	if not ship: return
	ship.set_exterior_lights(not ship.exterior_lights_on)
	_refresh()

func _toggle_addon(id: String) -> void:
	PowerManager.set_active(id, not PowerManager.is_active(id))
	_refresh()

func _press_deck() -> void:
	if not ship: return
	if ship.has_method("player_at_lift") and ship.player_at_lift():
		if ship.has_method("cycle_deck"):
			ship.cycle_deck()
			_refresh()
	else:
		GameState.log_message.emit("Stand on the lift to change decks.")

func _damage_random_door() -> void:
	if not ship or ship.doors.is_empty(): return
	var idx: int = randi() % int(ship.doors.size())
	ship.damage_door(idx, 0.20)

func _repair_all_doors() -> void:
	if not ship: return
	for i in range(ship.doors.size()):
		ship.update_door_hp(i, 1.0)

func _damage_crew() -> void:
	if combat and combat.has_method("damage_crew"):
		combat.damage_crew(0.18)
		_refresh()

func _heal_crew() -> void:
	if combat and combat.has_method("heal_crew"):
		combat.heal_crew(1.0)
		_refresh()

func _hit_shield() -> void:
	if not ship or not ship.has_method("shield_impact"): return
	# Pick a random point on the shield perimeter (XZ plane = the visible
	# slice from top-down camera).
	var angle: float = randf() * TAU
	var dir := Vector2(cos(angle), sin(angle))
	var pos: Vector3 = ship.shield_point_at_dir(dir)
	ship.shield_impact(pos)

func _refresh() -> void:
	if power_meter: power_meter.queue_redraw()
	if hull_bar: hull_bar.queue_redraw()
	if not ship: return
	# Light toggle button text + color
	var on_col := Color(0.70, 1.0, 0.85)
	btn_interior.text = "INT  [I]  %s" % ("ON" if ship.interior_lights_on else "OFF")
	btn_interior.add_theme_color_override("font_color",
		on_col if ship.interior_lights_on else COL_LABEL)
	btn_exterior.text = "EXT  [E]  %s" % ("ON" if ship.exterior_lights_on else "OFF")
	btn_exterior.add_theme_color_override("font_color",
		on_col if ship.exterior_lights_on else COL_LABEL)
	# Quick-menu addon button states
	for id in quick_buttons:
		var b: Button = quick_buttons[id]
		var on: bool = PowerManager.is_active(id)
		var label_prefix: String = b.text.split("  (")[0]
		b.text = "%s  (%s)" % [label_prefix, "ON" if on else "OFF"]
		b.add_theme_color_override("font_color",
			on_col if on else COL_LABEL)
	# Power readout
	var d: float = PowerManager.current_demand()
	var g: float = PowerManager.generation
	var avail: float = max(0.0, g - d)
	power_label.text = "%.1f/%.1f" % [avail, g]
	var state: String = PowerManager.state()
	var c := COL_LABEL
	if state == "strained": c = COL_AMBER
	elif state == "critical": c = COL_RED
	power_label.add_theme_color_override("font_color", c)
	# Reactor label
	if reactor_label:
		reactor_label.text = "%.0f/%.0f" % [avail, g]
		reactor_label.add_theme_color_override("font_color", c)
	# Deck label
	if deck_label and ship.has_method("current_deck_name"):
		deck_label.text = ship.current_deck_name()
	# Crew HP rows
	for row in crew_rows:
		var bar: Control = row["hp_bar"]
		if bar and combat and "crew_hp" in combat:
			bar.set_meta("hp", combat.crew_hp)
			bar.queue_redraw()
		# Mark frame critical if crew dying
		f_crew.critical = combat and "crew_hp" in combat and combat.crew_hp < 0.3

func _on_state_changed(_state: String) -> void:
	_refresh()
