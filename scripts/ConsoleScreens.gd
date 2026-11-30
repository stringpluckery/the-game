extends Node
# ConsoleScreens — autoload. Owns one SubViewport+Renderer per subsystem.
# Each viewport renders procedural smooth-style content (anti-aliased
# lines, gauges, icons) that the 3D console screens use as their albedo
# +emission texture, and that ConsolePopup also presents at full size.
#
# Re-renders the affected viewport when ShipState fires hp/o2 changes or
# when PowerManager toggles a subsystem.

const RendererScript = preload("res://scripts/ConsoleScreenRenderer.gd")
const VP_SIZE := Vector2i(640, 368)  # matches the 0.95×0.55 screen face (1.74:1)

const ADDON_IDS := [
	"shields", "o2_recycler", "life_support", "lights",
]
const ACCENTS := {
	# Locked desaturated per-system palette. Each one identifiable but
	# none arcade-bright — DRIFT's "decaying tech" feel.
	# "lights" is a composite virtual id covering interior_lights +
	# exterior_lights in PowerManager.
	"shields":      Color(0.55, 0.70, 0.90),  # electric blue
	"life_support": Color(0.50, 0.85, 0.72),  # medical teal
	"o2_recycler":  Color(0.50, 0.78, 0.85),  # atmospheric cyan
	"lights":       Color(0.92, 0.82, 0.50),  # warm yellow
}

var _viewports: Dictionary = {}  # addon_id -> SubViewport
var _renderers: Dictionary = {}  # addon_id -> Control (renderer)

func _ready() -> void:
	# Run while the tree is paused — the ConsolePopup pauses the world,
	# but the in-world screen content shown in the popup needs to keep
	# animating (ECG sweep, scrolling waveforms, scanlines, REC blink).
	# ALWAYS on this autoload propagates to every child viewport and
	# renderer Control beneath it.
	process_mode = Node.PROCESS_MODE_ALWAYS
	for id in ADDON_IDS:
		_build_viewport(id)
	# Listen for state changes so the textures stay live.
	if ShipState.has_signal("subsystem_hp_changed"):
		ShipState.subsystem_hp_changed.connect(_on_subsystem_hp_changed)
	if ShipState.has_signal("room_o2_changed"):
		ShipState.room_o2_changed.connect(_on_room_o2_changed)
	if PowerManager.has_signal("state_changed"):
		PowerManager.state_changed.connect(_on_power_state_changed)
	if PowerManager.has_signal("demand_changed"):
		PowerManager.demand_changed.connect(_on_power_demand_changed)

func _build_viewport(addon_id: String) -> void:
	var vp := SubViewport.new()
	vp.size = VP_SIZE
	vp.transparent_bg = false
	vp.disable_3d = true
	vp.handle_input_locally = false
	vp.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	# Animated screens — must redraw every frame to show ECG, scrolling
	# waveform, scanline, BPM, etc.
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(vp)
	var renderer: Control = RendererScript.new()
	renderer.addon_id = addon_id
	renderer.accent = ACCENTS.get(addon_id, Color.WHITE)
	vp.add_child(renderer)
	_viewports[addon_id] = vp
	_renderers[addon_id] = renderer

func get_texture(addon_id: String) -> Texture2D:
	var vp: SubViewport = _viewports.get(addon_id, null)
	if vp == null: return null
	return vp.get_texture()

func _request_redraw(addon_id: String) -> void:
	# UPDATE_ALWAYS is already set, so the renderer's per-frame _process
	# will pick up state changes automatically. This is a no-op kept for
	# external callers.
	if not _renderers.has(addon_id): return

func _redraw_all() -> void:
	for id in ADDON_IDS:
		_request_redraw(id)

func _on_subsystem_hp_changed(addon_id: String, _value: float) -> void:
	_request_redraw(addon_id)
	# Composite redraw: changes to interior_lights / exterior_lights also
	# refresh the unified "lights" screen.
	if addon_id == "interior_lights" or addon_id == "exterior_lights":
		_request_redraw("lights")

func _on_room_o2_changed(_room_id: String, _value: float) -> void:
	# O2 average is shown on the recycler screen.
	_request_redraw("o2_recycler")
	_request_redraw("life_support")

func _on_power_state_changed(_state: String) -> void:
	_redraw_all()

func _on_power_demand_changed() -> void:
	_redraw_all()
