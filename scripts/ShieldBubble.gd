extends Node3D
# ShieldBubble — 3D bubble shield rendered as a sphere centered on the
# ship, with a fresnel-driven rim glow and vertex-displaced surface
# (FBM noise). Replaces the older flat-halo + hex sheet implementation.
# Bubble color, glow intensity, and pulse rate are driven by overall
# shield charge state.

const SHADER := preload("res://shaders/shield_bubble.gdshader")

# Uniform sphere ENCAPSULATING the ship. Ship hull max-extent is ~9m
# in XZ; sphere radius 11m gives a clear margin past the hull from all
# sides. Center sits at ship origin so the bubble surrounds the ship
# in all directions — the floor occludes the bottom hemisphere from
# the top-down camera, which is fine.
const BUBBLE_CENTER_Y := 0.0
const BUBBLE_RADIUS := 11.0
const SPHERE_RINGS := 48
const SPHERE_RADIAL := 64

# Color stops by charge level.
const COL_FULL := Color(0.30, 1.00, 1.00)   # cyan full health
const COL_DEAD := Color(1.00, 0.30, 0.20)   # red depleted
const COL_GRAY := Color(0.35, 0.40, 0.45)   # OFF tier
# Pulse color is a slightly lighter / shifted version of base; mixed
# into the base on each pulse so the bubble has visible "breathing".
const PULSE_LIGHT_MIX := 0.40

var _mesh_instance: MeshInstance3D = null
var _shader_mat: ShaderMaterial = null
# Hit / disable / regen animation state.
# _hit_flash_t (1.0 → 0.0): seconds remaining in the red-flash fade.
# _disable_t  (1.0 → 0.0): seconds remaining in the disable-fade.
# _regen_t    (1.0 → 0.0): seconds remaining in the regen-from-zero
# animation — scale 0 → full AND color red → cyan simultaneously.
var _hit_flash_t: float = 0.0
const HIT_FLASH_DURATION := 4.0
# Drain shrinks the bubble fast (quick disappear). When charge restores,
# the regen plays ALL the visual transitions together — scale 0→full
# AND shield_power 2→0 AND color red→cyan over REGEN_DURATION.
var _disable_t: float = 0.0
const DISABLE_DURATION := 0.75   # 0.75 sec shrink to 0 on drain (cut from 1.5)
var _regen_t: float = 0.0
const REGEN_DURATION := 1.5   # match SHIELDS_RECHARGE_S so anim ends as charge restores
var _was_drained: bool = false
# Latch set on drain, consumed when the shrink completes. Decouples the
# regen kick-off from the sim's _was_drained state — without this, the
# sim's recharge tick can fire on the same frame the shrink completes,
# flip _was_drained to false, and the regen never starts (the bubble just
# pops back to full size). With pause this didn't show because ShipState
# is frozen, so _was_drained stayed true the whole time.
var _pending_regen: bool = false
# Debug tuner UI — toggled with \ (backslash). Lets the user adjust
# shader uniforms live; press P to dump current values to the log so
# they can be baked back into the defaults.
var _tuner_root: Control = null
var _tuner_sliders: Dictionary = {}

func _ready() -> void:
	var mesh := SphereMesh.new()
	mesh.radius = 1.0
	mesh.height = 2.0
	mesh.rings = SPHERE_RINGS
	mesh.radial_segments = SPHERE_RADIAL
	_shader_mat = ShaderMaterial.new()
	_shader_mat.shader = SHADER
	_shader_mat.set_shader_parameter("base_color", Color(COL_FULL.r, COL_FULL.g, COL_FULL.b, 1.0))
	_shader_mat.set_shader_parameter("pulse_color",
		Color(COL_FULL.lerp(Color(1, 1, 1), PULSE_LIGHT_MIX).r,
			COL_FULL.lerp(Color(1, 1, 1), PULSE_LIGHT_MIX).g,
			COL_FULL.lerp(Color(1, 1, 1), PULSE_LIGHT_MIX).b, 1.0))
	# Steady-state shader defaults (user-tuned via the in-game sliders).
	_shader_mat.set_shader_parameter("speed", 0.00)
	_shader_mat.set_shader_parameter("scale", 2.02)
	_shader_mat.set_shader_parameter("distortion", 0.10)
	_shader_mat.set_shader_parameter("shield_power", 0.0)
	_shader_mat.set_shader_parameter("rim_power", 6.49)
	_shader_mat.set_shader_parameter("pulse_frequency", 2.19)
	_shader_mat.set_shader_parameter("opacity", 0.01)
	# Hull-mask: send Data.HULL_OUTLINE into the shader so the bubble
	# discards fragments inside the ship's silhouette. Pad the unused
	# slots so the GLSL array uniform always has full length.
	var hull: PackedVector2Array = PackedVector2Array()
	hull.resize(32)
	for i in range(32):
		if i < Data.HULL_OUTLINE.size():
			hull[i] = Data.HULL_OUTLINE[i]
		else:
			hull[i] = Vector2.ZERO
	_shader_mat.set_shader_parameter("hull_outline", hull)
	_shader_mat.set_shader_parameter("hull_outline_count", Data.HULL_OUTLINE.size())
	_mesh_instance = MeshInstance3D.new()
	_mesh_instance.mesh = mesh
	_mesh_instance.material_override = _shader_mat
	_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mesh_instance.position = Vector3(0, BUBBLE_CENTER_Y, 0)
	_mesh_instance.scale = Vector3(BUBBLE_RADIUS, BUBBLE_RADIUS, BUBBLE_RADIUS)
	add_child(_mesh_instance)
	if PowerManager.has_signal("state_changed"):
		PowerManager.state_changed.connect(_on_power_state)
	if ShipState.has_signal("shields_changed"):
		ShipState.shields_changed.connect(_on_shields_changed)
	if ShipState.has_signal("shields_hit"):
		ShipState.shields_hit.connect(_on_shields_hit)
	_was_drained = _all_charges_zero()
	_build_tuner()
	_refresh()
	set_process(true)

func _process(delta: float) -> void:
	if _hit_flash_t <= 0.0 and _disable_t <= 0.0 and _regen_t <= 0.0: return
	if _hit_flash_t > 0.0:
		_hit_flash_t = max(0.0, _hit_flash_t - delta / HIT_FLASH_DURATION)
	if _disable_t > 0.0:
		_disable_t = max(0.0, _disable_t - delta / DISABLE_DURATION)
		# When the shrink completes, kick off the regen so it plays
		# AFTER the disable (not in parallel — otherwise the regen
		# expires while the bubble is still shrinking). Use the latch
		# instead of _was_drained, because the sim's recharge tick can
		# already have flipped _was_drained back to false this frame.
		if _disable_t <= 0.0 and _pending_regen:
			_regen_t = 1.0
			_pending_regen = false
	if _regen_t > 0.0:
		_regen_t = max(0.0, _regen_t - delta / REGEN_DURATION)
	_apply_state()

func _on_shields_hit(_quadrant: int, absorbed: bool) -> void:
	if not absorbed: return
	# Trigger red flash. Recharge timer will lerp it back to charge-tint.
	_hit_flash_t = 1.0

func _on_shields_changed() -> void:
	# Drain → kick off BOTH the quick disable shrink AND the regen
	# at the same moment. _apply_state prefers _disable_t while it's
	# active (the fast 1→0 shrink) and then naturally hands off to
	# _regen_t (the slow 0→1 grow + shield_power flare + color fade)
	# — no gap waiting for the simulation's recharge tick.
	var now_drained: bool = _all_charges_zero()
	if now_drained and not _was_drained:
		# Only kick off the SHRINK here. _process starts the regen
		# automatically once the shrink completes, so the two phases
		# happen in sequence (shrink → grow back) rather than parallel.
		_disable_t = 1.0
		_regen_t = 0.0
		_hit_flash_t = 0.0
		_pending_regen = true
	# Charge restore (drain → has charge) is no longer a separate
	# anim trigger; the regen kicked off on drain handles it. Just
	# update the cached drained state.
	_was_drained = now_drained
	_apply_state()

func _all_charges_zero() -> bool:
	# Single-shield model: drained iff shields_charge is 0.
	if ShipState == null: return true
	return int(ShipState.shields_charge) <= 0

# Debug tuner --------------------------------------------------------------

func _build_tuner() -> void:
	var canvas := CanvasLayer.new()
	canvas.layer = 100
	add_child(canvas)
	_tuner_root = PanelContainer.new()
	_tuner_root.position = Vector2(20, 80)
	_tuner_root.visible = false
	canvas.add_child(_tuner_root)
	var vbox := VBoxContainer.new()
	_tuner_root.add_child(vbox)
	var title := Label.new()
	title.text = "SHIELD TUNER — \\ to hide, P to print"
	title.add_theme_font_size_override("font_size", 12)
	vbox.add_child(title)
	# (name, min, max, default) — wide ranges so you can push parameters
	# beyond the godotshaders.com defaults. Defaults match current shader.
	_add_tuner_slider(vbox, "speed", 0.0, 20.0, 0.10)
	_add_tuner_slider(vbox, "scale", 0.0, 30.0, 0.10)
	_add_tuner_slider(vbox, "distortion", 0.0, 10.0, 0.10)
	_add_tuner_slider(vbox, "shield_power", 0.0, 2.0, 0.0)
	_add_tuner_slider(vbox, "rim_power", 0.0, 20.0, 5.68)
	_add_tuner_slider(vbox, "pulse_frequency", 0.0, 20.0, 0.78)
	_add_tuner_slider(vbox, "opacity", 0.0, 3.0, 1.0)
	# --- Simulate hit button ---
	var hit_btn := Button.new()
	hit_btn.text = "SIMULATE HIT"
	hit_btn.pressed.connect(func():
		if ShipState and ShipState.has_method("shields_take_hit"):
			ShipState.shields_take_hit())
	vbox.add_child(hit_btn)

func _add_tuner_slider(parent: Node, param_name: String,
		lo: float, hi: float, default_val: float) -> void:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var label := Label.new()
	label.text = param_name
	label.custom_minimum_size = Vector2(120, 0)
	row.add_child(label)
	var slider := HSlider.new()
	slider.min_value = lo
	slider.max_value = hi
	slider.step = 0.01
	slider.value = default_val
	slider.custom_minimum_size = Vector2(180, 18)
	row.add_child(slider)
	var val_label := Label.new()
	val_label.text = "%.2f" % default_val
	val_label.custom_minimum_size = Vector2(56, 0)
	row.add_child(val_label)
	slider.value_changed.connect(func(v):
		val_label.text = "%.2f" % v
		if _shader_mat:
			_shader_mat.set_shader_parameter(param_name, v))
	_tuner_sliders[param_name] = slider

func _print_tuner_values() -> void:
	var lines: Array = ["[shield tuner] current values:"]
	for name in _tuner_sliders.keys():
		lines.append("  %s = %.3f" % [name, float(_tuner_sliders[name].value)])
	print("\n".join(lines))

func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var ek := event as InputEventKey
		if ek.keycode == KEY_BACKSLASH:
			if _tuner_root != null:
				_tuner_root.visible = not _tuner_root.visible
		elif ek.keycode == KEY_P and _tuner_root != null and _tuner_root.visible:
			_print_tuner_values()

func _on_power_state(_s: String) -> void:
	_refresh()

func _refresh() -> void:
	# Mesh visibility is decided inside _apply_state (handles disable-fade
	# AND power-on/off in one place). Parent Node3D stays visible always.
	_apply_state()

func _apply_state() -> void:
	if _shader_mat == null: return
	var avg: float = _avg_charge_fraction()
	var charge_tint: Color = COL_DEAD.lerp(COL_FULL, avg) if avg > 0.0 else COL_GRAY
	# During regen the sim still says charge=0 so charge_tint is GRAY.
	# Visually we want the fade to land on cyan, so force the target
	# during regen.
	var target_tint: Color = charge_tint
	if _regen_t > 0.0:
		target_tint = COL_FULL
	# Color flash strength. pow(0.7) keeps red visible deeper into the
	# scale-back than linear, but unlike sqrt it doesn't bunch the final
	# fade into the last 10% (no "snap" to cyan).
	var color_flash: float = max(_hit_flash_t, pow(_regen_t, 0.7))
	# Solid red the entire time the bubble is shrinking — color fade
	# belongs to regen, not to the shrink phase.
	if _disable_t > 0.0:
		color_flash = 1.0
	var t_fade: float = 1.0 - color_flash
	# Lerp RED → MAGENTA-MID → target. Avoids the peachy / whitish
	# midtones a direct RED→CYAN lerp produces, going instead through a
	# saturated purple-magenta — reads as a real energy-shield transition.
	const MAGENTA_MID := Color(0.55, 0.05, 0.80)
	var tint: Color
	if t_fade < 0.5:
		tint = Color(1.0, 0.0, 0.0).lerp(MAGENTA_MID, t_fade * 2.0)
	else:
		tint = MAGENTA_MID.lerp(target_tint, (t_fade - 0.5) * 2.0)
	var pulse_tint: Color = tint.lerp(Color(1, 1, 1), PULSE_LIGHT_MIX)
	_shader_mat.set_shader_parameter("base_color",
		Color(tint.r, tint.g, tint.b, 1.0))
	_shader_mat.set_shader_parameter("pulse_color",
		Color(pulse_tint.r, pulse_tint.g, pulse_tint.b, 1.0))
	# shield_power flare lives ENTIRELY in the regen — starts at 2.0
	# when the bubble pops back in at scale 0, decays to 0 as the
	# bubble reaches full size. They share the SAME timer so they're
	# perfectly simultaneous (no gap, no double phase).
	_shader_mat.set_shader_parameter("shield_power", 2.0 * _regen_t)
	# Scale: 1 → 0 during disable shrink, 0 → 1 during regen grow.
	var scale_factor: float = 1.0
	if _disable_t > 0.0:
		scale_factor = _disable_t           # 1.0 → 0.0 over DISABLE_DURATION
	elif _regen_t > 0.0:
		scale_factor = 1.0 - _regen_t       # 0.0 → 1.0 over REGEN_DURATION
	scale_factor = max(scale_factor, 0.0001)
	if _mesh_instance:
		_mesh_instance.scale = Vector3.ONE * (BUBBLE_RADIUS * scale_factor)
	# Visibility purely tracks shields power state. The mesh's SCALE
	# handles the "drained → invisible" appearance (scale shrinks to
	# ~0 during disable). Tying visibility to _was_drained directly
	# was causing a frame-or-two flicker right at the end of regen
	# where _regen_t hit 0 before the sim's charge tick fired.
	var shields_on: bool = PowerManager.is_active("shields") if PowerManager else false
	if _mesh_instance:
		_mesh_instance.visible = shields_on

func _is_recharging() -> bool:
	var mx: int = ShipState.shields_max_charge()
	if mx <= 0: return false
	return int(ShipState.shields_charge) < mx

func _avg_charge_fraction() -> float:
	var mx: int = ShipState.shields_max_charge()
	if mx <= 0: return 0.0
	return float(ShipState.shields_charge) / float(mx)
