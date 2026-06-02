extends Node3D
# ShieldBubble — animated power-core shield rendered as a flat mesh
# tracing the SHIP'S HULL SILHOUETTE (Data.HULL_OUTLINE) rather than a
# bubble. Reads like an energy skin painted on the ship's outer
# perimeter. Visible whenever shields master power is on; tinted by
# overall shield health (cyan full → red depleted).

const SHEET_PATH := "art/textures/vfx/shield_hex_sheet.png"
const SHADER := preload("res://shaders/shield_powercore.gdshader")

const SHIELD_Y := -0.3              # BELOW floor — ship's own hull/floor masks the interior
const SHIELD_RADIUS := 14.0         # halo extends past hull (~9.5m max extent)
const SHIELD_SEGMENTS := 96         # smooth circle
# Source loop: frames 1-7 are the flash-up; 8+ is the held / formed
# hex pattern. When NOT recharging we hold on a settled mid-loop frame
# so the shield reads as "already on, fully formed" instead of empty.
const SETTLED_FRAME := 80
const SHEET_HFRAMES := 15
const SHEET_VFRAMES := 10
const SHEET_FRAME_COUNT := 150
const SHEET_FPS := 30.0             # 5s loop

const COL_FULL := Color(0.30, 1.00, 1.00)   # cyan full health
const COL_DEAD := Color(1.00, 0.30, 0.20)   # red depleted
const COL_GRAY := Color(0.35, 0.40, 0.45)   # OFF tier

var _mesh_instance: MeshInstance3D = null
var _shader_mat: ShaderMaterial = null
var _elapsed: float = 0.0

func _ready() -> void:
	# Load the sprite sheet raw (no .import sidecar required at first run).
	var img := Image.new()
	if img.load(SHEET_PATH) != OK:
		push_warning("[ShieldBubble] couldn't load %s" % SHEET_PATH)
		return
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	# Build hull-shaped mesh
	var mesh := _build_hull_mesh()
	# Shader material
	_shader_mat = ShaderMaterial.new()
	_shader_mat.shader = SHADER
	_shader_mat.set_shader_parameter("source_texture", tex)
	_shader_mat.set_shader_parameter("hframes", float(SHEET_HFRAMES))
	_shader_mat.set_shader_parameter("vframes", float(SHEET_VFRAMES))
	_shader_mat.set_shader_parameter("tint", COL_FULL)
	_shader_mat.set_shader_parameter("current_frame", 0.0)
	# Mesh instance
	_mesh_instance = MeshInstance3D.new()
	_mesh_instance.mesh = mesh
	_mesh_instance.material_override = _shader_mat
	_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mesh_instance.position = Vector3(0, SHIELD_Y, 0)
	add_child(_mesh_instance)
	# Reactivity
	if PowerManager.has_signal("state_changed"):
		PowerManager.state_changed.connect(_on_power_state)
	if ShipState.has_signal("shields_changed"):
		ShipState.shields_changed.connect(_apply_state)
	set_process(true)
	_refresh()

func _process(delta: float) -> void:
	if _shader_mat == null: return
	# Only advance the hex animation while shields are actively
	# recharging. At full charge the field is steady — freeze on frame 0
	# (the settled state of the source loop) and reset the timer so the
	# next recharge starts the cycle from the beginning.
	if _is_recharging():
		_elapsed += delta
		var idx: int = int(_elapsed * SHEET_FPS) % SHEET_FRAME_COUNT
		_shader_mat.set_shader_parameter("current_frame", float(idx))
	else:
		# Not recharging — reset the timer so the next recharge starts
		# the flash-up from frame 0, and hold on the settled formed state.
		_elapsed = 0.0
		_shader_mat.set_shader_parameter("current_frame", float(SETTLED_FRAME))

func _on_power_state(_s: String) -> void:
	_refresh()

func _refresh() -> void:
	visible = PowerManager.is_active("shields") if PowerManager else false
	_apply_state()

func _apply_state() -> void:
	if _shader_mat == null: return
	var avg: float = _avg_charge_fraction()
	var tint: Color = COL_DEAD.lerp(COL_FULL, avg) if avg > 0.0 else COL_GRAY
	_shader_mat.set_shader_parameter("tint", tint)
	# Scale shader intensity by charge — depleted shields glow dimmer.
	_shader_mat.set_shader_parameter("intensity",
		1.8 * (0.4 + 0.6 * avg) if avg > 0.0 else 0.4)
	# Pulse only when at least one active quadrant is below its max
	# charge (actively recharging). At full charge the field is steady.
	_shader_mat.set_shader_parameter("pulse_amount",
		0.15 if _is_recharging() else 0.0)

func _is_recharging() -> bool:
	var mx: int = ShipState.shields_max_charge()
	if mx <= 0: return false
	for i in range(4):
		if ShipState.shields_quadrant_on[i] \
				and int(ShipState.shields_quadrant_charge[i]) < mx:
			return true
	return false

func _avg_charge_fraction() -> float:
	var mx: int = ShipState.shields_max_charge()
	if mx <= 0: return 0.0
	var sum: int = 0
	var n_on: int = 0
	for i in range(4):
		if ShipState.shields_quadrant_on[i]:
			sum += int(ShipState.shields_quadrant_charge[i])
			n_on += 1
	if n_on == 0: return 0.0
	return float(sum) / float(n_on * mx)

# ---- hull-shaped mesh ----

func _build_hull_mesh() -> ArrayMesh:
	# Simple disc mesh — no hull-shape needed because the ship's own
	# floor/hull plating is rendered ABOVE the shield (which sits at
	# y=-0.3) and depth-tests it out. The shield is only visible where
	# the ship isn't — i.e., the halo around the perimeter.
	# Fan-triangulated for clean alpha gradient if needed.
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	# Center vertex (alpha 1 — won't be seen, masked by ship)
	verts.append(Vector3.ZERO)
	uvs.append(Vector2(0.5, 0.5))
	normals.append(Vector3.UP)
	colors.append(Color(1, 1, 1, 1.0))
	# Perimeter vertices (alpha 0 — soft outer edge into space)
	for i in range(SHIELD_SEGMENTS):
		var a: float = TAU * float(i) / float(SHIELD_SEGMENTS)
		var cx: float = cos(a)
		var cz: float = sin(a)
		verts.append(Vector3(cx * SHIELD_RADIUS, 0.0, cz * SHIELD_RADIUS))
		uvs.append(Vector2(0.5 + 0.5 * cx, 0.5 + 0.5 * cz))
		normals.append(Vector3.UP)
		colors.append(Color(1, 1, 1, 0.0))
	# Fan triangulation from center
	var indices := PackedInt32Array()
	for i in range(SHIELD_SEGMENTS):
		indices.append(0)
		indices.append(1 + i)
		indices.append(1 + ((i + 1) % SHIELD_SEGMENTS))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return am
