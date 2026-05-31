extends Node3D
# Combat — 3D scene controller. Handles camera, click-to-move crew, idle drift.
# v0.5 vertical-slice scope: ONE ship interior, ONE crew, atmospheric demo.

@onready var camera: Camera3D = $Camera
@onready var ship: Node3D = $Ship
@onready var crew: Node3D = $Crew
@onready var crew_anchor_y: float = 0.0
@onready var help_label: Label = $UI/HelpLabel
@onready var bottom_panel: Control = $UI/BottomPanel

var crew_target: Vector3
var crew_speed: float = 2.2
var crew_waypoints: Array = []  # path of Vector3 the crew is following
var crew_hp: float = 1.0  # 0=dead, 1=full health
const CAMERA_HEIGHT := 22.0

func _ready() -> void:
	# Must process during pause to receive spacebar to unpause.
	process_mode = Node.PROCESS_MODE_ALWAYS
	crew_anchor_y = crew.position.y
	crew_target = crew.position
	# Strict top-down: camera straight overhead, ship "forward" (-Z) is up on screen.
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 22.0
	camera.near = 0.5
	camera.far = 60.0
	camera.position = Vector3(0, CAMERA_HEIGHT, 0)
	camera.look_at(Vector3.ZERO, Vector3(0, 0, -1))
	# Tell ship which actor to track for door proximity
	ship.set("watched_actor", crew)
	# Hook bottom panel up to the ship + combat (for crew test buttons)
	if bottom_panel and bottom_panel.has_method("bind_ship"):
		bottom_panel.bind_ship(ship)
	if bottom_panel and bottom_panel.has_method("bind_combat"):
		bottom_panel.bind_combat(self)
	_update_crew_led()
	# Screenshot mode: --screenshot in user args strips fx, captures, quits.
	if "screenshot" in OS.get_cmdline_user_args():
		_take_preview_screenshot()

func _process(delta: float) -> void:
	if get_tree().paused: return
	_move_crew(delta)

func _move_crew(delta: float) -> void:
	# If at current target, advance to next waypoint (if any).
	var diff: Vector3 = crew_target - crew.position
	diff.y = 0
	var dist: float = diff.length()
	if dist <= 0.04:
		if not crew_waypoints.is_empty():
			crew_target = crew_waypoints.pop_front()
			crew_target.y = crew_anchor_y
		return
	var step: float = crew_speed * delta
	if step >= dist:
		crew.position.x = crew_target.x
		crew.position.z = crew_target.z
	else:
		var dir: Vector3 = diff / dist
		crew.position.x += dir.x * step
		crew.position.z += dir.z * step
		var look_target: Vector3 = crew.position + dir
		look_target.y = crew.position.y
		crew.look_at(look_target, Vector3.UP)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_SPACE:
				_toggle_pause()
				return
			KEY_I:
				ship.set_interior_lights(not ship.interior_lights_on)
				if bottom_panel: bottom_panel._refresh()
				return
			KEY_E:
				ship.set_exterior_lights(not ship.exterior_lights_on)
				if bottom_panel: bottom_panel._refresh()
				return
			KEY_T:
				if ship.has_method("player_at_lift") and ship.player_at_lift():
					if ship.has_method("cycle_deck"):
						ship.cycle_deck()
						if bottom_panel: bottom_panel._refresh()
				else:
					GameState.log_message.emit("Stand on the lift to change decks.")
				return
	# When paused, ignore non-UI clicks so paused-state clicking through quick
	# menu doesn't reposition crew.
	if get_tree().paused: return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var hit = _floor_pick(event.position)
		if hit == null:
			return
		var target_room: Dictionary = ship.room_at_world_pos(hit)
		if target_room.is_empty():
			return
		var current_room: Dictionary = ship.room_at_world_pos(crew.position)
		var start_id: String = current_room.get("id", "")
		if start_id == "":
			# Fallback: nearest room
			start_id = target_room["id"]
		var path: Array = ship.path_between(start_id, target_room["id"])
		if path.is_empty():
			return
		# Set up waypoint sequence
		crew_waypoints = []
		for wp in path:
			crew_waypoints.append(Vector3(wp.x, crew_anchor_y, wp.z))
		# Pop first as current target
		crew_target = crew_waypoints.pop_front()
		GameState.log_message.emit("Moving to %s..." % target_room["id"])

func _floor_pick(screen_pos: Vector2):
	# Ray-plane intersection with the floor (y=0)
	var origin: Vector3 = camera.project_ray_origin(screen_pos)
	var direction: Vector3 = camera.project_ray_normal(screen_pos)
	if abs(direction.y) < 0.0001:
		return null
	var t: float = -origin.y / direction.y
	if t < 0:
		return null
	return origin + direction * t

func damage_crew(amount: float = 0.15) -> void:
	crew_hp = clamp(crew_hp - amount, 0.0, 1.0)
	_update_crew_led()

func heal_crew(amount: float = 1.0) -> void:
	crew_hp = clamp(crew_hp + amount, 0.0, 1.0)
	_update_crew_led()

func _update_crew_led() -> void:
	# Matches the door HP color ramp exactly: HSV ramp red→green with full
	# saturation (no white dilution under bloom).
	var led: Node = crew.get_node_or_null("BackpackLED")
	if led == null: return
	var mat: StandardMaterial3D = led.material_override
	if mat == null: return
	if crew_hp <= 0.0:
		mat.emission_enabled = false
		return
	mat.emission_enabled = true
	var hue: float = lerpf(0.0, 0.33, crew_hp)
	mat.emission = Color.from_hsv(hue, 1.0, 1.0)
	var energy: float = 4.0
	if crew_hp < 0.15:
		energy = lerpf(0.0, 4.0, crew_hp / 0.15)
	mat.emission_energy_multiplier = energy

func _toggle_pause() -> void:
	var paused := get_tree().paused
	get_tree().paused = not paused
	if bottom_panel and bottom_panel.has_method("set_paused"):
		bottom_panel.set_paused(get_tree().paused)

func _take_preview_screenshot() -> void:
	# Strip every post-process effect so the user sees the raw geometry/colors.
	var env_node := $WorldEnvironment as WorldEnvironment
	if env_node and env_node.environment:
		var e := env_node.environment
		e.fog_enabled = false
		e.volumetric_fog_enabled = false
		e.glow_enabled = false
		e.ssao_enabled = false
		e.ssil_enabled = false
		e.adjustment_enabled = false
		e.background_mode = Environment.BG_COLOR
		e.background_color = Color(0.020, 0.030, 0.040)
		e.ambient_light_energy = 0.45   # bump so raw shapes are visible without fancy lighting
	# Hide help label
	if help_label: help_label.visible = false
	# Wait a few frames for everything to render
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	var path := ProjectSettings.globalize_path("res://art/preview_raw.png")
	img.save_png(path)
	print("Wrote screenshot: ", path)
	get_tree().quit()
