extends Control
# Minimal-horror HUD root. Empty negative space everywhere; tiny etched
# readouts in the corners; warning slot blooms red only on real peril; deck
# name flashes on switch then vanishes. No bracket frames around vitals.
# Crew HP is purely diegetic (backpack LED on the actor itself).
#
# Public API (kept stable so Combat.gd's existing wiring doesn't change):
#   bind_ship(s), bind_combat(c), _refresh(), set_paused(p),
#   _on_state_changed(state), flash_deck(name), show_warning(text, dur)

const HudBracketClass = preload("res://scripts/HudBracket.gd")

# --- Color discipline (matches STYLE_GUIDE.md §2) ---
const COL_STENCIL   := Color(0.78, 0.55, 0.22, 0.62)   # dim phosphor amber — primary readout
const COL_STENCIL_DIM := Color(0.62, 0.45, 0.20, 0.40) # even dimmer labels
const COL_OK        := Color(0.55, 0.62, 0.50, 0.55)   # neutral when nominal
const COL_STRAIN    := Color(0.85, 0.62, 0.18, 0.80)   # amber-hot at strain
const COL_CRITICAL  := Color(0.98, 0.18, 0.16, 0.95)   # RESERVED red — peril only
const COL_LOG_DIM   := Color(0.48, 0.55, 0.58, 0.70)
const COL_MENU_BG   := Color(0.02, 0.03, 0.04, 0.65)

# Quick menu still exists (real PowerManager toggles) but restyled.
const COL_CYAN  := Color(0.40, 0.85, 1.0)
const COL_AMBER := Color(0.95, 0.72, 0.30)
const COL_LABEL := Color(0.78, 0.88, 0.92)
const COL_DIM   := Color(0.45, 0.55, 0.60)

var ship: Node3D = null
var combat: Node = null

# Vitals readout (top-right)
var v_hull: Label = null
var v_pwr: Label = null
var v_time: Label = null
# Top-left ship mark
var ship_mark: Label = null
var _weapon_label: Label = null
# Bottom-left stockpile readout — one Label per tracked resource.
var stockpile_labels: Dictionary = {}  # id -> Label
const STOCKPILE_ORDER := ["scrap", "parts", "fuel", "medbay"]
const STOCKPILE_LABELS := {
	"scrap": "scrap", "parts": "parts", "fuel": "fuel", "medbay": "meds"
}
# Deck-change flash (center-low)
var deck_flash: Label = null
var _deck_flash_time_left: float = 0.0
# Quick menu (pause)
var quick_menu_root: Control = null
var quick_buttons: Dictionary = {}

# Menu music — plays when paused. Looped. Fades out on resume.
var _menu_music_player: AudioStreamPlayer = null
var _menu_music_tween: Tween = null
const MENU_MUSIC_PEAK_DB := -8.0
const MENU_MUSIC_FADE_S := 1.8   # generous trail-off; perceptual fade dominates the first ~60%

# Ambient music — baseline in-game bed. Its volume_db is recomputed every
# frame as AMBIENT_PEAK_DB + sum of three "duck" contributions:
#   _gun_duck_db    — transient sidechain on gunfire (tweened)
#   _leak_duck_db   — continuous, scales with perceived leak loudness
#   _pause_duck_db  — fade-out on pause / fade-in on resume
# This unifies what used to be three competing tweens on volume_db.
var _ambient_music_player: AudioStreamPlayer = null
var _gun_duck_tween: Tween = null
var _pause_duck_tween: Tween = null
var _gun_duck_db: float = 0.0
var _leak_duck_db: float = 0.0
var _leak_duck_target_db: float = 0.0
var _pause_duck_db: float = 0.0
const LEAK_DUCK_RESPONSE := 4.0   # how fast _leak_duck_db approaches target (per second)
const LEAK_FULL_DUCK_DB := -22.0  # ambient drops this far at full leak intensity (was -36; too silencing)
const AMBIENT_PEAK_DB := -4.0  # nudged down further per ear test
const AMBIENT_FADE_IN_S := 0.8     # gentle return after unpause
const AMBIENT_FADE_OUT_S := 0.15   # fast drop on pause so menu hit isn't muddied
# Gunfire sidechain — each shot ducks ambient sharply, holds briefly, then
# fades back in slowly. Re-armed by every shot.
const AMBIENT_DUCK_DB := -36.0     # near-silent during fire
const AMBIENT_DUCK_ATTACK_S := 0.2 # how fast the duck hits
const AMBIENT_DUCK_HOLD_S := 2.0   # held low after a shot (per-shot re-arm)
const AMBIENT_DUCK_RELEASE_S := 3.0 # slow recovery back to peak

var _session_start_ms: int = 0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	anchor_left = 0; anchor_top = 0
	anchor_right = 1; anchor_bottom = 1
	offset_left = 0; offset_top = 0; offset_right = 0; offset_bottom = 0
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	for c in get_children(): c.queue_free()
	_session_start_ms = Time.get_ticks_msec()
	_build_vitals()
	_build_ship_mark()
	_build_stockpile()
	_build_deck_flash()
	_build_quick_menu()
	_build_menu_music()
	_build_ambient_music()
	PowerManager.demand_changed.connect(_refresh)
	PowerManager.state_changed.connect(_on_state_changed)
	Resources.changed.connect(_on_resource_changed)
	set_process(true)

func bind_ship(s: Node3D) -> void:
	ship = s
	_refresh()

func bind_combat(c: Node) -> void:
	combat = c
	_refresh()

# ---- Helpers ----

func _mk_label(text: String, color: Color, size_px: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", color)
	l.add_theme_font_size_override("font_size", size_px)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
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

# ---- Per-frame state ----

func _process(delta: float) -> void:
	# T+ elapsed time
	if v_time:
		var elapsed_ms: int = Time.get_ticks_msec() - _session_start_ms
		var s: int = elapsed_ms / 1000
		var hh: int = s / 3600
		var mm: int = (s / 60) % 60
		var ss: int = s % 60
		v_time.text = "t+  %02d : %02d : %02d" % [hh, mm, ss]
	# Smoothly approach the leak-duck target so the music response is
	# continuous (proximity-based) rather than a binary switch.
	_leak_duck_db = lerpf(_leak_duck_db, _leak_duck_target_db, delta * LEAK_DUCK_RESPONSE)
	# Live ambient volume from the three duck contributions.
	if _ambient_music_player:
		_ambient_music_player.volume_db = AMBIENT_PEAK_DB \
			+ _gun_duck_db + _leak_duck_db + _pause_duck_db
	# Pulse live readouts every frame so hull damage from bullets shows
	# immediately (PowerManager signals aren't enough — they only fire on
	# subsystem toggles).
	_update_hull()
	_update_pwr()
	# Deck flash fade
	if _deck_flash_time_left > 0.0 and deck_flash:
		_deck_flash_time_left -= delta
		if _deck_flash_time_left <= 0.0:
			deck_flash.text = ""
			deck_flash.modulate.a = 0.0
		else:
			var t2: float = 2.0 - _deck_flash_time_left
			var a2: float = 1.0
			if t2 < 0.2:
				a2 = t2 / 0.2
			elif _deck_flash_time_left < 0.8:
				a2 = _deck_flash_time_left / 0.8
			deck_flash.modulate.a = clampf(a2, 0.0, 1.0)

# ---- 1. Vitals readout (top-right) ----

func _build_vitals() -> void:
	# Stacked at the top-right but each readout has a slightly different
	# right-edge offset — reads as a hand-scribbled jury-rigged terminal
	# rather than a perfectly aligned UI strip.
	# Lowercase: a tired hauler doesn't shout labels in all-caps.
	v_hull = _mk_label("hull  ██████████", COL_STENCIL, 12)
	v_hull.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	v_hull.anchor_left = 1.0; v_hull.anchor_right = 1.0
	v_hull.anchor_top = 0.0; v_hull.anchor_bottom = 0.0
	v_hull.offset_left = -210; v_hull.offset_right = -16
	v_hull.offset_top = 12; v_hull.offset_bottom = 30
	add_child(v_hull)

	v_pwr = _mk_label("pwr   ——", COL_STENCIL, 12)
	v_pwr.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	v_pwr.anchor_left = 1.0; v_pwr.anchor_right = 1.0
	v_pwr.anchor_top = 0.0; v_pwr.anchor_bottom = 0.0
	v_pwr.offset_left = -210; v_pwr.offset_right = -22  # 6px in from hull — asymmetric
	v_pwr.offset_top = 30; v_pwr.offset_bottom = 48
	add_child(v_pwr)

	# Single faint amber rule below the vitals — only structural mark.
	# Offset slightly off-center for asymmetry.
	var rule := ColorRect.new()
	rule.color = Color(0.78, 0.55, 0.22, 0.32)
	rule.anchor_left = 1.0; rule.anchor_right = 1.0
	rule.anchor_top = 0.0; rule.anchor_bottom = 0.0
	rule.offset_left = -180; rule.offset_right = -18
	rule.offset_top = 52; rule.offset_bottom = 53
	add_child(rule)

	v_time = _mk_label("t+  00 : 00 : 00", COL_STENCIL_DIM, 10)
	v_time.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	v_time.anchor_left = 1.0; v_time.anchor_right = 1.0
	v_time.anchor_top = 0.0; v_time.anchor_bottom = 0.0
	v_time.offset_left = -210; v_time.offset_right = -14  # back out further — asymmetric
	v_time.offset_top = 58; v_time.offset_bottom = 76
	add_child(v_time)

# ---- 2. Ship mark (top-left) ----

func _build_ship_mark() -> void:
	# Two lines, top-left. Dim. Reads as a designation stamp scratched
	# into the corner of the screen.
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", -2)
	box.anchor_left = 0.0; box.anchor_right = 0.0
	box.anchor_top = 0.0; box.anchor_bottom = 0.0
	box.offset_left = 16; box.offset_right = 200
	box.offset_top = 12; box.offset_bottom = 60
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(box)
	box.add_child(_mk_label("cradle-7", COL_STENCIL_DIM, 11))
	ship_mark = _mk_label("—", COL_STENCIL_DIM, 10)
	box.add_child(ship_mark)
	_weapon_label = _mk_label("wpn  [1] pistol", COL_STENCIL_DIM, 10)
	box.add_child(_weapon_label)

# Warning slot deliberately removed — a top-center "POWER CRITICAL" pop-up
# would spoil events the player should *discover*. State degradation
# instead surfaces through the world: lights flicker, sounds change, the
# dude reacts via voice lines. Players check the readout themselves.

# ---- 2b. Stockpile readout (bottom-left) ----

func _build_stockpile() -> void:
	# Four lowercase-stencil lines — the dude's pockets. No frame, no
	# backdrop. Matches the asymmetric "hand-scribbled" stamp of the
	# top-right vitals.
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 0)
	box.anchor_left = 0.0; box.anchor_right = 0.0
	box.anchor_top = 1.0; box.anchor_bottom = 1.0
	box.offset_left = 18; box.offset_right = 200
	box.offset_top = -78; box.offset_bottom = -10
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(box)
	for id in STOCKPILE_ORDER:
		var l: Label = _mk_label(_stockpile_text(id), COL_STENCIL_DIM, 11)
		stockpile_labels[id] = l
		box.add_child(l)

func _stockpile_text(id: String) -> String:
	# Slight asymmetric padding so the column doesn't read as a perfect
	# data table — same trick as the vitals.
	var label_s: String = STOCKPILE_LABELS.get(id, id)
	return "%-5s %3d" % [label_s, Resources.get_count(id)]

func _on_resource_changed(id: String, _value: int, _delta: int) -> void:
	if not stockpile_labels.has(id): return
	var l: Label = stockpile_labels[id]
	l.text = _stockpile_text(id)
	# Brief brighten — the flash IS the pickup feedback. No popup needed.
	var tw := create_tween()
	tw.tween_property(l, "modulate",
		Color(1.6, 1.4, 1.1), 0.08)
	tw.tween_property(l, "modulate", Color(1, 1, 1), 0.55)

# ---- 3. Deck flash (center-low) ----

func _build_deck_flash() -> void:
	deck_flash = _mk_label("", COL_STENCIL, 24)
	deck_flash.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	deck_flash.anchor_left = 0.5; deck_flash.anchor_right = 0.5
	deck_flash.anchor_top = 0.5; deck_flash.anchor_bottom = 0.5
	deck_flash.offset_left = -200; deck_flash.offset_right = 200
	deck_flash.offset_top = 120; deck_flash.offset_bottom = 160
	deck_flash.modulate.a = 0.0
	add_child(deck_flash)

func flash_deck(deck_name: String) -> void:
	if not deck_flash: return
	deck_flash.text = "—  %s  —" % deck_name.to_lower()
	_deck_flash_time_left = 2.0

# ---- 5. Quick menu (centered, on pause) ----

func _build_quick_menu() -> void:
	# Restyled: no bracket frame, just a translucent dark backdrop and
	# spare monospace labels. The pause menu reads as an emergency
	# system console, not a videogame menu.
	quick_menu_root = Control.new()
	quick_menu_root.visible = false
	quick_menu_root.process_mode = Node.PROCESS_MODE_ALWAYS
	quick_menu_root.anchor_left = 0.5; quick_menu_root.anchor_right = 0.5
	quick_menu_root.anchor_top = 0.5; quick_menu_root.anchor_bottom = 0.5
	quick_menu_root.offset_left = -240; quick_menu_root.offset_top = -300
	quick_menu_root.offset_right = 240; quick_menu_root.offset_bottom = 300
	quick_menu_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(quick_menu_root)
	# Backdrop
	var bg := ColorRect.new()
	bg.color = COL_MENU_BG
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	quick_menu_root.add_child(bg)
	# Thin amber rule top/bottom (the only "frame")
	var rt := ColorRect.new()
	rt.color = Color(0.78, 0.55, 0.22, 0.55)
	rt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rt.anchor_left = 0.0; rt.anchor_right = 1.0
	rt.anchor_top = 0.0; rt.anchor_bottom = 0.0
	rt.offset_top = 0.0; rt.offset_bottom = 1.0
	quick_menu_root.add_child(rt)
	var rb := ColorRect.new()
	rb.color = Color(0.78, 0.55, 0.22, 0.55)
	rb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rb.anchor_left = 0.0; rb.anchor_right = 1.0
	rb.anchor_top = 1.0; rb.anchor_bottom = 1.0
	rb.offset_top = -1.0; rb.offset_bottom = 0.0
	quick_menu_root.add_child(rb)
	# Content — wrapped in a ScrollContainer so long diagnostic lists
	# scroll rather than overflowing the menu off the bottom of the screen.
	var scroll := ScrollContainer.new()
	scroll.anchor_left = 0.0; scroll.anchor_right = 1.0
	scroll.anchor_top = 0.0; scroll.anchor_bottom = 1.0
	scroll.offset_left = 22; scroll.offset_right = -22
	scroll.offset_top = 18; scroll.offset_bottom = -18
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	scroll.process_mode = Node.PROCESS_MODE_ALWAYS
	quick_menu_root.add_child(scroll)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scroll.add_child(v)
	v.add_child(_mk_label("— PAUSED —", COL_STENCIL, 13))
	v.add_child(_mk_label("", COL_STENCIL, 6))  # spacer
	v.add_child(_mk_label("SYSTEMS", COL_STENCIL_DIM, 10))
	var b1 := _mk_button("shields")
	b1.custom_minimum_size = Vector2(260, 22)
	b1.pressed.connect(func(): _toggle_addon("shields"))
	v.add_child(b1); quick_buttons["shields"] = b1
	var b2 := _mk_button("o2 recycler")
	b2.custom_minimum_size = Vector2(260, 22)
	b2.pressed.connect(func(): _toggle_addon("o2_recycler"))
	v.add_child(b2); quick_buttons["o2_recycler"] = b2
	v.add_child(_mk_label("", COL_STENCIL, 6))  # spacer
	v.add_child(_mk_label("DIAGNOSTICS", COL_STENCIL_DIM, 10))
	for spec in [
		{"text": "damage random door", "fn": _damage_random_door},
		{"text": "repair all doors",    "fn": _repair_all_doors},
		{"text": "damage random subsystem", "fn": _damage_random_subsystem},
		{"text": "drain random room o2", "fn": _drain_random_o2},
		{"text": "+5 scrap",            "fn": func(): Resources.add("scrap", 5)},
		{"text": "+5 parts",            "fn": func(): Resources.add("parts", 5)},
		{"text": "+5 fuel",             "fn": func(): Resources.add("fuel", 5)},
		{"text": "+5 meds",             "fn": func(): Resources.add("medbay", 5)},
		{"text": "damage crew",         "fn": _damage_crew},
		{"text": "heal crew",           "fn": _heal_crew},
		{"text": "RESURRECT CREW",      "fn": _resurrect_crew},
		{"text": "hit shield (legacy)", "fn": _hit_shield},
		{"text": "shield hit  ↑ FWD",   "fn": func(): _shield_hit_dir(0)},
		{"text": "shield hit  → STBD",  "fn": func(): _shield_hit_dir(PI * 0.5)},
		{"text": "shield hit  ↓ AFT",   "fn": func(): _shield_hit_dir(PI)},
		{"text": "shield hit  ← PORT",  "fn": func(): _shield_hit_dir(PI * 1.5)},
		{"text": "shield: unlock next tier", "fn": func(): ShipState.unlock_shields_tier()},
		{"text": "shield: reset state", "fn": _shield_reset},
	]:
		var b := _mk_button(spec["text"])
		b.custom_minimum_size = Vector2(260, 22)
		b.pressed.connect(spec["fn"])
		v.add_child(b)
	v.add_child(_mk_label("", COL_STENCIL, 6))
	v.add_child(_mk_label("[SPACE] resume", COL_STENCIL_DIM, 9))

func set_paused(paused: bool) -> void:
	if quick_menu_root: quick_menu_root.visible = paused
	_set_menu_music_active(paused)
	# Pause-duck: tween _pause_duck_db down to -80 on pause, back to 0 on
	# resume. The per-frame compositor handles the rest.
	if _pause_duck_tween and _pause_duck_tween.is_running():
		_pause_duck_tween.kill()
	_pause_duck_tween = create_tween()
	var target: float = -80.0 if paused else 0.0
	var dur: float = AMBIENT_FADE_OUT_S if paused else AMBIENT_FADE_IN_S
	_pause_duck_tween.tween_property(self, "_pause_duck_db", target, dur)

func set_leak_intensity(intensity: float) -> void:
	# Continuous: 0 = no duck, 1 = music fully suppressed by the hiss.
	# Combat computes this from the loudest leak's effective dB.
	intensity = clampf(intensity, 0.0, 1.0)
	_leak_duck_target_db = lerpf(0.0, LEAK_FULL_DUCK_DB, intensity)

# ---- Menu music ----

func _build_menu_music() -> void:
	if not FileAccess.file_exists("audio/menu_music.wav"): return
	var stream := _load_loop_wav("audio/menu_music.wav")
	if stream == null: return
	_menu_music_player = AudioStreamPlayer.new()
	_menu_music_player.stream = stream
	_menu_music_player.bus = "Master"  # bypasses tinnitus duck — menu is meta
	_menu_music_player.volume_db = -80.0  # silent until paused
	_menu_music_player.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_menu_music_player)

func _build_ambient_music() -> void:
	if not FileAccess.file_exists("audio/ambient_music.wav"): return
	var stream := _load_loop_wav("audio/ambient_music.wav")
	if stream == null: return
	_ambient_music_player = AudioStreamPlayer.new()
	_ambient_music_player.stream = stream
	_ambient_music_player.bus = "Master"
	_ambient_music_player.volume_db = AMBIENT_PEAK_DB
	_ambient_music_player.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_ambient_music_player)
	_ambient_music_player.play()

# Gunfire sidechain — modifies _gun_duck_db (not volume_db) so it composes
# cleanly with the per-frame leak duck. Attack → hold → release.
func on_gun_fire() -> void:
	if _ambient_music_player == null: return
	if _gun_duck_tween and _gun_duck_tween.is_running():
		_gun_duck_tween.kill()
	_gun_duck_tween = create_tween()
	# Target duck offset = AMBIENT_DUCK_DB - AMBIENT_PEAK_DB (negative)
	var duck_offset: float = AMBIENT_DUCK_DB - AMBIENT_PEAK_DB
	_gun_duck_tween.tween_property(self, "_gun_duck_db",
		duck_offset, AMBIENT_DUCK_ATTACK_S)
	_gun_duck_tween.tween_interval(AMBIENT_DUCK_HOLD_S)
	_gun_duck_tween.tween_property(self, "_gun_duck_db",
		0.0, AMBIENT_DUCK_RELEASE_S)

func _set_menu_music_active(active: bool) -> void:
	if _menu_music_player == null: return
	if _menu_music_tween and _menu_music_tween.is_running():
		_menu_music_tween.kill()
	if active:
		# No fade-in — the first hit of the track is the point.
		_menu_music_player.volume_db = MENU_MUSIC_PEAK_DB
		if not _menu_music_player.playing:
			_menu_music_player.play()
	else:
		# Fade in AMPLITUDE space (not dB) so the perceptual taper is even.
		# A linear dB fade collapses the audible portion to the first 15%
		# of the duration; this spreads it across the whole window.
		_menu_music_tween = create_tween()
		_menu_music_tween.tween_method(_apply_menu_music_amp, 1.0, 0.0, MENU_MUSIC_FADE_S)
		_menu_music_tween.tween_callback(func():
			if _menu_music_player: _menu_music_player.stop())

func _apply_menu_music_amp(amp: float) -> void:
	if _menu_music_player == null: return
	if amp <= 0.0001:
		_menu_music_player.volume_db = -80.0
	else:
		_menu_music_player.volume_db = MENU_MUSIC_PEAK_DB + linear_to_db(amp)

func _load_loop_wav(path: String) -> AudioStreamWAV:
	# Minimal RIFF/WAVE parser — keeps these music streams independent of
	# Combat.gd's loader. Forces loop_mode so the track plays back
	# continuously while the bus is active.
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null: return null
	if f.get_buffer(4).get_string_from_ascii() != "RIFF":
		f.close(); return null
	f.get_32()
	if f.get_buffer(4).get_string_from_ascii() != "WAVE":
		f.close(); return null
	var bits := 16
	var channels := 1
	var rate := 44100
	var data_bytes := PackedByteArray()
	var audio_format := 0
	var fmt_found := false
	while f.get_position() < f.get_length():
		var chunk_id_bytes := f.get_buffer(4)
		if chunk_id_bytes.size() < 4: break
		var chunk_id := chunk_id_bytes.get_string_from_ascii()
		var chunk_size := f.get_32()
		if chunk_id == "fmt ":
			audio_format = f.get_16()
			channels = f.get_16()
			rate = f.get_32()
			f.get_32(); f.get_16()
			bits = f.get_16()
			if chunk_size > 16: f.get_buffer(chunk_size - 16)
			fmt_found = true
		elif chunk_id == "data":
			data_bytes = f.get_buffer(chunk_size)
		else:
			f.get_buffer(chunk_size)
	f.close()
	if not fmt_found or data_bytes.is_empty() or audio_format != 1: return null
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS if bits == 16 else AudioStreamWAV.FORMAT_8_BITS
	stream.mix_rate = rate
	stream.stereo = (channels == 2)
	stream.data = data_bytes
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_begin = 0
	var bytes_per_sample: int = 1 if bits == 8 else 2
	stream.loop_end = data_bytes.size() / (bytes_per_sample * channels)
	return stream

# ---- Callbacks ----

func _toggle_addon(id: String) -> void:
	PowerManager.set_active(id, not PowerManager.is_active(id))
	_refresh()

func _damage_random_door() -> void:
	if not ship or ship.doors.is_empty(): return
	var idx: int = randi() % int(ship.doors.size())
	ship.damage_door(idx, 0.20)

func _repair_all_doors() -> void:
	if not ship: return
	for i in range(ship.doors.size()):
		ship.update_door_hp(i, 1.0)

func _damage_random_subsystem() -> void:
	var ids: Array = ShipState.subsystem_hp.keys()
	if ids.is_empty(): return
	var id: String = ids[randi() % ids.size()]
	ShipState.set_subsystem_hp(id, randf_range(0.2, 0.7))
	GameState.log_message.emit("subsystem damaged: %s" % id)

func _drain_random_o2() -> void:
	var ids: Array = ShipState.room_o2.keys()
	if ids.is_empty(): return
	var id: String = ids[randi() % ids.size()]
	ShipState.set_room_o2(id, 0.1)
	GameState.log_message.emit("o2 drained: %s" % id)

func _damage_crew() -> void:
	if combat and combat.has_method("damage_crew"):
		combat.damage_crew(0.18)
		_refresh()

func _heal_crew() -> void:
	if combat and combat.has_method("heal_crew"):
		combat.heal_crew(1.0)
		_refresh()

func _resurrect_crew() -> void:
	if combat and combat.has_method("resurrect_crew"):
		combat.resurrect_crew()

func set_weapon_name(name: String) -> void:
	if _weapon_label == null: return
	var hot: String = "1" if name == "pistol" else ("2" if name == "flamethrower" else "?")
	_weapon_label.text = "wpn  [%s] %s" % [hot, name]

func _hit_shield() -> void:
	if not ship or not ship.has_method("shield_impact"): return
	var angle: float = randf() * TAU
	var dir := Vector2(cos(angle), sin(angle))
	var pos: Vector3 = ship.shield_point_at_dir(dir)
	ship.shield_impact(pos)

func _shield_hit_dir(world_angle_rad: float) -> void:
	# Run the gameplay-side hit (charge-drop / quadrant decision) AND
	# the existing visual impact arc so the in-world particle still plays.
	var absorbed: bool = ShipState.shields_take_hit(world_angle_rad)
	if ship and ship.has_method("shield_impact"):
		var dir := Vector2(sin(world_angle_rad), -cos(world_angle_rad))
		var pos: Vector3 = ship.shield_point_at_dir(dir)
		ship.shield_impact(pos)
	GameState.log_message.emit("shield hit %s — %s" % [
		"@%d°" % int(rad_to_deg(world_angle_rad)),
		"ABSORBED" if absorbed else "PASS-THROUGH"])

func _shield_reset() -> void:
	# Reset to fresh starting state: LOW unlocked, all quadrants on,
	# full LOW-tier charge.
	ShipState.shields_power_level = 1
	ShipState.shields_power_level_unlocked = 1
	ShipState.shields_rotation_rad = 0.0
	ShipState.shields_quadrant_on = [true, true, true, true]
	var mx: int = ShipState.shields_max_charge()
	ShipState.shields_quadrant_charge = [mx, mx, mx, mx]
	ShipState.shields_changed.emit()

# ---- Live update helpers (called per-frame from _process) ----

func _update_hull() -> void:
	if not v_hull or not combat: return
	var hull_hp: float = 1.0
	if "_hull_damage_total" in combat:
		hull_hp = max(0.0, 1.0 - (combat._hull_damage_total / 100.0))
	v_hull.text = "hull  %s" % _bar_str(hull_hp, 10)
	if hull_hp <= 0.2:
		v_hull.add_theme_color_override("font_color", COL_CRITICAL)
	elif hull_hp <= 0.5:
		v_hull.add_theme_color_override("font_color", COL_STRAIN)
	else:
		v_hull.add_theme_color_override("font_color", COL_STENCIL)

func _update_pwr() -> void:
	if not v_pwr: return
	# Power readout as a STATE WORD, not numbers. The exact number doesn't
	# matter for gameplay — only "is it holding, straining, failing." The
	# vague word forces the player to act on feel rather than a clean stat.
	var state: String = PowerManager.state()
	var word: String = "holding"
	var color: Color = COL_STENCIL
	if state == "critical":
		word = "failing"
		color = COL_CRITICAL
	elif state == "strained":
		word = "strained"
		color = COL_STRAIN
	v_pwr.text = "pwr   %s" % word
	v_pwr.add_theme_color_override("font_color", color)

# Public refresh — still called by Combat when toggling lights / addons.
# Now just delegates to the live updaters (and the quick-menu state).
func _refresh() -> void:
	if not ship: return
	for id in quick_buttons:
		var b: Button = quick_buttons[id]
		var on: bool = PowerManager.is_active(id)
		var label_prefix: String = b.text.split("  [")[0]
		b.text = "%s  [%s]" % [label_prefix, "on" if on else "off"]
		b.add_theme_color_override("font_color",
			COL_STENCIL if on else COL_STENCIL_DIM)
	if ship_mark and ship.has_method("current_deck_name"):
		ship_mark.text = "— %s —" % ship.current_deck_name().to_lower()
	_update_hull()
	_update_pwr()

func _bar_str(value: float, cells: int) -> String:
	# Block-character bar — full blocks fill, then partial, then shade for empties
	var filled: int = int(round(value * cells))
	filled = clampi(filled, 0, cells)
	var s := ""
	for i in range(cells):
		if i < filled:
			s += "█"
		else:
			s += "░"
	return s

func _on_state_changed(_state: String) -> void:
	_refresh()
