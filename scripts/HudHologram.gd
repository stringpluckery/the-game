extends Node3D
# HudHologram — instantiates the sci_fi_hud_quillvr asset, tints every
# material by the subsystem accent (replacing the baked rainbow look),
# continuously rotates ring elements, and exposes setters so callers
# can drive gauge needles / arrow direction from live state.
#
# Built once per subsystem and parented inside a SubViewport for the
# ConsolePopup. Always animates — "screens that are already on."

const HudScene := preload("res://art/models/hud/scene.glb")

# Mesh-name patterns we identify in the asset and treat specially.
const RING_PATTERNS := [
	"Circlespeed01", "CircleSpeed02", "Circles-up01",
	"Circles-Up02", "Circles-Up03",
]
const YOYO_PATTERN := "Yoyo"
const GAUGE_NODE := "Gauge_37"
const ARROW_NODE := "Arrow_38"

var accent: Color = Color.WHITE
var addon_id: String = ""    # When set, gauge auto-tracks subsystem hp.
var _root: Node3D = null
# Mesh-instance bookkeeping for animated parts.
var _rings: Array = []           # { node, axis, speed }
var _yoyos: Array = []           # { node, base_rot, axis, freq, amp }
var _gauge_needle: Node3D = null
var _arrow_root: Node3D = null
# Live state targets (driven by setters; smoothly approached per frame).
var _gauge_value: float = 1.0    # 0..1 → maps to needle angle
var _gauge_value_smoothed: float = 1.0
var _arrow_angle: float = 0.0
var _arrow_angle_smoothed: float = 0.0
var _time: float = 0.0

func _ready() -> void:
	print("[HudHologram] _ready called")
	_root = HudScene.instantiate()
	if _root == null:
		printerr("[HudHologram] HudScene.instantiate() returned NULL")
		return
	add_child(_root)
	print("[HudHologram] _root added, type=", _root.get_class(), " children=", _root.get_child_count())
	_strip_cameras(_root)
	var mesh_count := _count_meshes(_root)
	print("[HudHologram] mesh count after camera strip = ", mesh_count)
	_classify_and_override(_root)
	set_process(true)

func _count_meshes(node: Node) -> int:
	var n: int = 1 if node is MeshInstance3D else 0
	for c in node.get_children():
		n += _count_meshes(c)
	return n

func _strip_cameras(node: Node) -> void:
	if node is Camera3D:
		node.queue_free()
		return
	for c in node.get_children():
		_strip_cameras(c)

func _classify_and_override(node: Node) -> void:
	# Walk the asset's node tree. Apply per-mesh material override and
	# bucket nodes into animation groups by name. Names are inspected
	# on the ANCESTOR named groups (not the raw "Object_N" leaves).
	var name_chain: Array = _ancestor_chain_name(node)
	if node is MeshInstance3D:
		_apply_material_override(node)
	# Identify rings — any ancestor name matches RING_PATTERNS.
	for pat in RING_PATTERNS:
		if _chain_contains(name_chain, pat):
			if node is Node3D and not _rings.any(func(r): return r["node"] == node):
				var axis: Vector3 = Vector3.UP
				# Different speed per pattern, slow for the bigger rings.
				var speed: float = 0.6
				if pat == "Circlespeed01": speed = 1.4
				elif pat == "CircleSpeed02": speed = -0.9
				elif pat.begins_with("Circles-Up"): speed = 0.35
				else: speed = 0.5
				_rings.append({"node": node, "axis": axis, "speed": speed})
			break
	# Yoyo — pulsing rotation back-and-forth on Y.
	if _chain_contains(name_chain, YOYO_PATTERN):
		if node is Node3D and not _yoyos.any(func(y): return y["node"] == node):
			var base_rot: Vector3 = (node as Node3D).rotation
			_yoyos.append({
				"node": node,
				"base_rot": base_rot,
				"axis": Vector3.UP,
				"freq": randf_range(0.4, 1.2),
				"amp": randf_range(0.15, 0.45),
			})
	# Gauge — find the second child of GAUGE_NODE (needle); the first is the
	# frame. The asset's mesh structure has Gauge_37 → 2 children → mesh leaves.
	if node.name == GAUGE_NODE and node is Node3D:
		var children: Array = node.get_children()
		# Pick the SMALLER of the two children visually (needle is typically
		# smaller than frame). For now: take the second child as needle.
		if children.size() >= 2:
			_gauge_needle = children[1] as Node3D
	# Arrow — use the Arrow_38 group root for rotation (children are baked).
	if node.name == ARROW_NODE and node is Node3D:
		_arrow_root = node as Node3D
	for c in node.get_children():
		_classify_and_override(c)

func _ancestor_chain_name(node: Node) -> Array:
	var out: Array = []
	var cur: Node = node
	while cur != null:
		out.append(cur.name)
		cur = cur.get_parent()
	return out

func _chain_contains(chain: Array, pat: String) -> bool:
	for n in chain:
		if String(n).contains(pat): return true
	return false

func _apply_material_override(mi: MeshInstance3D) -> void:
	# Replace baked materials with a single unshaded emissive material
	# tinted by accent. Higher emission so the rings actually glow + feed
	# bloom — was reading flat before.
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = accent
	mat.emission_enabled = true
	mat.emission = accent
	mat.emission_energy_multiplier = 4.0
	mat.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = mat

# ---- public api ----

func set_accent(col: Color) -> void:
	accent = col
	# Re-walk and update existing material overrides if already built.
	if _root != null:
		_retint_recursive(_root)

func _retint_recursive(node: Node) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		var mat: StandardMaterial3D = mi.material_override as StandardMaterial3D
		if mat != null:
			mat.albedo_color = accent
			mat.emission = accent
	for c in node.get_children():
		_retint_recursive(c)

# 0..1 → gauge needle position. 0 = swing left ~-60°, 1 = swing right ~+60°.
func set_gauge(value: float) -> void:
	_gauge_value = clampf(value, 0.0, 1.0)

# Arrow points in this direction (radians, world Y).
func set_arrow_angle(rad: float) -> void:
	_arrow_angle = rad

# ---- per-frame animation ----

func _process(delta: float) -> void:
	_time += delta
	# Pull live subsystem HP so the gauge tracks state automatically.
	if addon_id != "":
		var hp: float = ShipState.composite_hp(addon_id) \
			if ShipState.is_composite(addon_id) \
			else ShipState.get_subsystem_hp(addon_id)
		_gauge_value = hp
		# Arrow rotates slowly when nominal, points "down" (toward critical)
		# when damaged. Maps hp 0..1 → angle PI..0 around Y.
		_arrow_angle = lerpf(PI, 0.0, hp)
	# Continuous ring rotation.
	for ring in _rings:
		var n: Node3D = ring["node"] as Node3D
		if n == null: continue
		var axis: Vector3 = ring["axis"]
		var spd: float = ring["speed"]
		n.rotate(axis, spd * delta)
	# Yoyo back-and-forth.
	for y in _yoyos:
		var node: Node3D = y["node"] as Node3D
		if node == null: continue
		var base_rot: Vector3 = y["base_rot"]
		var amp: float = y["amp"]
		var freq: float = y["freq"]
		var offset: float = sin(_time * freq * TAU * 0.3) * amp
		node.rotation = base_rot + Vector3(0, offset, 0)
	# Smooth-follow gauge needle.
	_gauge_value_smoothed = lerpf(_gauge_value_smoothed, _gauge_value,
		delta * 4.0)
	if _gauge_needle != null:
		# Map 0..1 → -PI/3 .. +PI/3 around the Y axis (top-down dial).
		var target_angle: float = lerpf(-PI / 3.0, PI / 3.0,
			_gauge_value_smoothed)
		_gauge_needle.rotation.y = target_angle
	# Smooth-follow arrow.
	_arrow_angle_smoothed = lerp_angle(_arrow_angle_smoothed,
		_arrow_angle, delta * 3.0)
	if _arrow_root != null:
		_arrow_root.rotation.y = _arrow_angle_smoothed
