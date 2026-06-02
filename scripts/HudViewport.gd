extends SubViewport
# HudViewport — SubViewport hosting a 3D scene of HUD meshes for one
# subsystem popup. Includes an ortho camera framing the hologram +
# lighting. Always updating so animations don't pause.

const HudHologramScript = preload("res://scripts/HudHologram.gd")
const VP_SIZE := Vector2i(1280, 960)

var hologram: Node = null

func _ready() -> void:
	size = VP_SIZE
	transparent_bg = false
	disable_3d = false
	handle_input_locally = false
	render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	# UPDATE_WHEN_VISIBLE so the SubViewport doesn't burn frames when the
	# popup is closed. Animations re-engage instantly when shown.
	render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	# CRITICAL: own_world_3d isolates the SubViewport's 3D scene from the
	# main game world. Without this, the HUD meshes get rendered into the
	# main world and the player sees them floating in space. Setting it
	# to true causes Godot to create a fresh World3D for this viewport.
	own_world_3d = true
	# Lighting + environment so the unshaded HUD reads cleanly with
	# subtle ambient.
	var env := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.020, 0.034, 0.028)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.4, 0.45, 0.4)
	environment.ambient_light_energy = 0.5
	environment.glow_enabled = true
	environment.glow_intensity = 2.4
	environment.glow_strength = 1.6
	environment.glow_bloom = 0.55
	environment.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = environment
	add_child(env)
	# Camera — ortho, looking down -Z at the origin. Do NOT set current —
	# inside a SubViewport, the only camera in that viewport is used
	# automatically. Setting current=true would steal the main game camera.
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 2.5
	add_child(cam)
	cam.look_at_from_position(Vector3(0, 0, 3.0), Vector3.ZERO, Vector3.UP)
	# Hologram instance
	hologram = HudHologramScript.new()
	add_child(hologram)
