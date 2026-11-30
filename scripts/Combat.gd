extends Node3D
# Combat — 3D scene controller. WASD-driven crew with mouse aim + LMB fire.
# v0.5 vertical-slice scope: ONE ship interior, ONE crew, atmospheric demo.

@onready var camera: Camera3D = $Camera
@onready var ship: Node3D = $Ship
@onready var crew: CharacterBody3D = $Crew
@onready var crew_anchor_y: float = 0.0
@onready var help_label: Label = null  # removed from scene — keep field as null for screenshot path
@onready var bottom_panel: Control = $UI/BottomPanel

var crew_speed: float = 3.4
var crew_hp: float = 1.0  # 0=dead, 1=full health
const CAMERA_HEIGHT := 22.0

# Gun + firing
var gun_muzzle: Node3D = null            # marker node at the barrel tip (child of crew)
var muzzle_light: OmniLight3D = null     # bright transient lamp for the flash
var muzzle_flash: Node3D = null  # multi-spike flash assembly at the barrel tip

# ---- Weapons ----
enum Weapon { PISTOL = 0, FLAMETHROWER = 1 }
const WEAPON_NAMES := ["pistol", "flamethrower"]
var _current_weapon: int = Weapon.PISTOL
var _pistol_root: Node3D = null
var _flamethrower_root: Node3D = null
var _flame_muzzle: Node3D = null
var _flame_stream: Sprite3D = null  # active while LMB held with flamethrower
var _flame_firing: bool = false
const FlameStreamScript = preload("res://scripts/FlameStream.gd")
const FireSurfaceScript = preload("res://scripts/FireSurface.gd")
const FLAMETHROWER_RANGE := 3.5
const FLAME_TICK_S := 0.10
var _flame_tick_t: float = 0.0
# Per-room burning surface sprite (auto-spawned on ignite, freed on extinguish)
var _fire_surfaces: Dictionary = {}  # DEPRECATED — kept until all callers migrate. Use _fires.
# Per-fire instance list. Many fires per room. Combat owns intensity
# (not ShipState). Each entry is a Dictionary with:
#   id          - unique int (monotonic)
#   pos         - Vector3 world position of the fire
#   room_id     - cached room id at spawn time
#   fs          - Sprite3D (FireSurface)
#   intensity   - 0..1 (Combat-driven)
#   alive_t     - seconds since spawn
#   spread_cd_t - seconds remaining before this fire can spawn a child
#   cell_key    - Vector3i quantized torch grid (so spread can avoid re-igniting same cell)
var _fires: Array = []
var _next_fire_id: int = 1
# Torch accumulator — Vector3i grid -> seconds the cell has been
# under continuous flame. Crosses TORCH_TO_IGNITE_S → spawn fire.
var _torch_charge: Dictionary = {}
# Cells torched this frame — decay pass skips these so a held trigger
# on a single cell keeps accumulating.
var _torch_touched_this_frame: Dictionary = {}
const TORCH_GRID_SIZE := 0.5
const TORCH_TO_IGNITE_S := 2.0
const TORCH_DECAY_PER_S := 0.4     # cells without torch decay at this rate
# Cached cell key the flame is currently torching (sampled on the last
# flame tick). We re-mark it as "touched this frame" between flame
# ticks so the per-frame decay pass doesn't cancel out the accumulator.
var _last_torch_cell_key: Vector3i = Vector3i.ZERO
var _has_last_torch_cell: bool = false
# Per-fire intensity model — moved out of ShipState.
const FIRE_GROW_RATE := 0.35       # per second, scaled by room O2
const FIRE_STARVE_O2 := 0.45       # below this fires shrink and die
const FIRE_STARVE_RATE := 0.4      # per second when O2 < starve
const FIRE_SPREAD_INTENSITY := 0.85    # fire must be this big before it spreads
const FIRE_SPREAD_COOLDOWN := 4.0      # seconds between spread attempts
const FIRE_SPREAD_CELL_RADIUS := 1     # neighboring quantized cells to consider (1 = 3x3 around)
const FIRES_PER_ROOM_CAP := 12         # safety cap so a single room can't bloat
var _smoke_volumes: Dictionary = {}  # room_id -> FogVolume
# Cached "last known" source position per room. Survives a door closing
# — without this, when the door shuts mid-flow, _compute_smoke_source
# can't see the neighbor anymore and snaps to room center, which
# visually re-centers the cloud (it appears to darken/expand). With the
# cache the cloud stays anchored to the doorway it entered through.
var _smoke_source_cache: Dictionary = {}
# Per-room set of door indices that have ever delivered smoke into the
# room. Each entry: room_id → { door_idx: true, ... }. When a door has
# delivered (active inflow happened on a past frame), it keeps a residual
# plume in the room's source list even after the door closes — that
# anchors the trapped smoke visually to the doorway it came in through
# instead of vanishing or floating to room center.
var _door_delivery_cache: Dictionary = {}
# Most recent ignition impact point per room. Stamped by the flamethrower
# before calling ShipState.ignite_room so the room_fire_changed handler
# can place the fire on the equipment nearest the impact. Cleared after
# the fire surface is built.
var _pending_fire_impact: Dictionary = {}
var _muzzle_flash_time: float = 0.0
var _gunshot_player: AudioStreamPlayer = null
var _tinnitus_player: AudioStreamPlayer = null
var _tinnitus_level: float = 0.0   # 0 = silent, 1 = deafening ring
var _projectiles: Array = []   # array of { node, velocity, life }
var _hull_damage_total: float = 0.0   # accumulates every bullet that hits the ship

# Per-room first-entry tracking for the "breach" voice line — fires once
# per room per descent below O2 < 0.5, resets when O2 climbs back above.
var _o2_voiced_rooms: Dictionary = {}

# Per-spot hull damage. Hits within HULL_SPOT_RADIUS of an existing spot
# accumulate to that spot. When a spot exceeds the leak threshold an air
# leak spawns (looped hiss + wispy particle puff) at that location.
var _hull_spots: Array = []   # [{ pos, normal, hits, leak, audio, room_id }]
const HULL_SPOT_RADIUS := 0.6
const HULL_SPOT_LEAK_THRESHOLD := 3
var _leak_audio_stream: AudioStreamWAV = null
# Leak audio: base loudness at the source. Per-frame attenuation from
# closed-door occlusion is added on top of Godot's 3D distance falloff.
const LEAK_BASE_VOLUME_DB := 6.0
const LEAK_DOOR_CLOSED_ATTEN_DB := -14.0   # full attenuation through a closed door
const LEAK_DOOR_OPEN_ATTEN_DB := -2.0      # tiny attenuation through an open one
const LEAK_NO_PATH_ATTEN_DB := -40.0       # disconnected rooms (shouldn't happen in v0)
# Loudest leak's effective dB at the player position maps to ambient duck
# intensity. Below MIN: no duck. Above MAX: full duck. Linear between.
# Raised onset (was -30) so distant / through-closed-door leaks don't dim
# the music — only the leak that's actually dominating the soundscape ducks.
const LEAK_DUCK_MIN_DB := -2.0   # below this perceived dB the music is unaffected
const LEAK_DUCK_MAX_DB := 5.0

# Fire burn audio — shared loop stream (Large_Fire_10.wav). Mirrors the
# leak audio architecture: one AudioStreamPlayer3D per active fire,
# parented to the FireSurface so it auto-disposes, per-frame door
# attenuation toward the player room, quick fade-in on ignite and
# fade-out on extinguish (the source has soft attack/decay edges so
# raw start/stop pops a bit). Volume base is conservative — multiple
# concurrent fires should sum without clipping.
var _fire_audio_stream: AudioStreamWAV = null
const FIRE_BASE_VOLUME_DB := 2.0
const FIRE_FADE_IN_S := 0.35
const FIRE_FADE_OUT_S := 0.6
const FIRE_FADE_FLOOR_DB := -40.0

# Flamethrower audio — looped while trigger held, fade-out on release.
# The source WAV has a natural pressure drop-off at the tail; trim the
# loop range so the wrap point lands in steady-state burn (no pop).
var _flame_audio_stream: AudioStreamWAV = null
var _flame_audio_player: AudioStreamPlayer = null  # persistent, fades in/out
const FLAME_BASE_VOLUME_DB := 0.0
const FLAME_FADE_IN_S := 0.10
const FLAME_FADE_OUT_S := 0.35       # quick "pressure release" feel
const FLAME_FADE_FLOOR_DB := -40.0
# Loop region inside the WAV. loop_begin past the initial ignition
# transient so subsequent wraps stay in steady burn; loop_end well
# before the natural drop-off so the wrap point isn't mid-decay.
const FLAME_LOOP_BEGIN_FRAC := 0.06
const FLAME_LOOP_END_FRAC := 0.88
var _flame_fade_tween: Tween = null
# Door attenuation reuses the leak constants (LEAK_DOOR_CLOSED_ATTEN_DB
# etc) — same physics, no point duplicating.
# Trim the loop region in-script: source has tiny silence/transient at
# both edges that pops on wrap. Loop covers middle (1 - 2*TRIM) of file.
const FIRE_LOOP_EDGE_TRIM := 0.06

# Death state — when crew_hp hits 0, the dude gets pink-misted.
# Movement/fire input is gated off and the gore SFX + particles play once.
var _is_dead: bool = false
var _gore_player: AudioStreamPlayer = null
var _splatter_textures: Array = []  # cached ImageTextures, picked at random
var _gas_texture: ImageTexture = null   # soft white radial blob (fallback)
var _smoke_texture: ImageTexture = null  # very soft falloff for smoke particles
var _cloud_texture: ImageTexture = null  # noise-textured cloud billboard for room smoke
var _leak_flipbook_texture: ImageTexture = null   # 8x9 fog-burst sprite sheet
var _blood_impact_texture: ImageTexture = null    # 8x8 BloodyMessyImpact2
var _blood_explode_texture: ImageTexture = null   # 5x4 BloodExplosion (smaller, faster)
const LEAK_FLIPBOOK_H_FRAMES := 8
const LEAK_FLIPBOOK_V_FRAMES := 9
const FlipbookSpriteScript = preload("res://scripts/FlipbookSprite.gd")
var _scorch_textures: Array = []     # dark bullet-impact marks, picked at random
var _shake_amp: float = 0.0
var _shake_time_left: float = 0.0
var _screen_flash: ColorRect = null
const SHAKE_INITIAL_AMP := 0.18
const SHAKE_DURATION := 0.45

# Internal-monologue voice system (child node, instantiated in _ready).
var voice: Node = null
const VoiceMonologueScript = preload("res://scripts/VoiceMonologue.gd")
const InteractorScript = preload("res://scripts/Interactor.gd")
const InteractPromptScript = preload("res://scripts/InteractPrompt.gd")
const BreachRepairScript = preload("res://scripts/BreachRepair.gd")
const ConsolePopupScript = preload("res://scripts/ConsolePopup.gd")
const AudioMixerPanelScript = preload("res://scripts/AudioMixerPanel.gd")
const ShieldModeHudScript = preload("res://scripts/ShieldModeHud.gd")
var interactor: Node3D = null
var interact_prompt: Control = null
var console_popup: Control = null
var shield_mode_hud: Control = null
var _shield_mode_active: bool = false
var _shield_dragging: bool = false
var _shield_drag_start_angle: float = 0.0
var _shield_drag_start_rotation: float = 0.0
var _fire_cooldown: float = 0.0
const FIRE_RATE := 0.14         # seconds between auto-fire shots while LMB held
const PROJECTILE_SPEED := 60.0
const PROJECTILE_LIFE := 0.30
const MUZZLE_FLASH_DURATION := 0.06
const MUZZLE_LIGHT_ENERGY := 14.0
const MUZZLE_LIGHT_RANGE := 5.5
const TINNITUS_PER_SHOT := 0.09   # how much one shot adds to _tinnitus_level
const TINNITUS_DECAY := 0.18      # per-second cooldown
const TINNITUS_MAX := 1.5         # cap (level > 1 just keeps the ring saturated longer)
const TINNITUS_DB_FLOOR := -50.0
const TINNITUS_DB_PEAK := -16.0
const SHOT_BUS_NAME := "Shot"
const WORLD_BUS_NAME := "World"              # everything that should get ducked
const TINNITUS_BUS_NAME := "Tinnitus"        # never gets ducked
const HELMET_BUS_NAME := "HelmetRadio"       # suit comms — placeholder
const BRAIN_BUS_NAME := "BrainVoices"        # intrusive psychic — placeholder
# Dedicated SFX buses so the in-game mixer panel (F9) can level each
# class independently. Each routes to Master (Fire/Leak go through World
# for the duck-when-loud behaviour).
const MUSIC_BUS_NAME := "Music"
const FIRE_BUS_NAME := "FireSFX"
const LEAK_BUS_NAME := "LeakSFX"
const GORE_BUS_NAME := "GoreSFX"
const FLAME_BUS_NAME := "FlameSFX"

# Tinnitus → world ducking. Composes with the per-environment baseline.
const WORLD_DUCK_DB := -22.0
const WORLD_LPF_FULL_HZ := 250.0   # at full ring, crack is gone but sub-bass thump passes

# Per-environment baselines for the World bus.
# Interior: ship pressurized, normal hearing.
# Vacuum:   in a suit. Almost nothing reaches the ear except structure-borne
#           vibration through the helmet — heavy low-pass + heavy ducking.
const WORLD_BASE_DB_INTERIOR := 0.0
const WORLD_BASE_DB_VACUUM := -10.0       # quieter than interior but still punchy
const WORLD_LPF_INTERIOR_HZ := 20000.0
const WORLD_LPF_VACUUM_HZ := 1600.0       # heavily muffled but lets bass through
const SHOT_REVERB_WET_INTERIOR := 0.26
const SHOT_REVERB_WET_VACUUM := 0.0       # vacuum doesn't propagate sound

var _world_lpf: AudioEffectLowPassFilter = null
var _shot_reverb: AudioEffectReverb = null
var _shot_eq: AudioEffectEQ10 = null
var _environment: String = "interior"   # "interior" | "vacuum"
# Environment override mode. "auto" follows _detect_environment each frame.
# "interior" / "vacuum" lock the value (debug toggle via [O]).
var _env_mode: String = "auto"

func _ready() -> void:
	# Must process during pause to receive spacebar to unpause.
	process_mode = Node.PROCESS_MODE_ALWAYS
	crew_anchor_y = crew.position.y
	_build_gun()
	_build_flamethrower()
	# Listen for room fire transitions so we can free spent burning VFX.
	if ShipState.has_signal("room_fire_changed"):
		ShipState.room_fire_changed.connect(_on_room_fire_changed)
	if ShipState.has_signal("room_smoke_changed"):
		ShipState.room_smoke_changed.connect(_on_room_smoke_changed)
	# Strict top-down: camera straight overhead, ship "forward" (-Z) is up on screen.
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 22.0
	camera.near = 0.5
	camera.far = 60.0
	_cam_base_pos = Vector3(0, CAMERA_HEIGHT, 0)
	camera.position = _cam_base_pos
	camera.look_at(Vector3.ZERO, Vector3(0, 0, -1))
	# Tell ship which actor to track for door proximity
	ship.set("watched_actor", crew)
	# Hook bottom panel up to the ship + combat (for crew test buttons)
	if bottom_panel and bottom_panel.has_method("bind_ship"):
		bottom_panel.bind_ship(ship)
	if bottom_panel and bottom_panel.has_method("bind_combat"):
		bottom_panel.bind_combat(self)
	# SmokeGrid takes over smoke rendering + flow from the old per-room
	# FogVolume shader. Init after ship is built so it can read the
	# room layout. ShipState's combat ref is set further down; that's
	# what SmokeGrid polls for active leaks.
	SmokeGrid.init_for_ship(ship)
	_update_crew_led()
	# Pre-generate a small set of procedural blood splatter textures.
	# Each death picks randomly from these so stains aren't identical.
	_generate_splatter_textures()
	# Soft white radial blob for leak gas wisps. Without a texture the
	# stretched quads read as hard cards; with this they read as gas.
	_gas_texture = _make_gas_texture(64)
	_smoke_texture = _make_smoke_texture(128)
	_cloud_texture = _make_cloud_texture(256)
	# Optional flipbook sprite sheets from FootageCrate. Replace the
	# procedural particle bursts with real animated VFX when present.
	_leak_flipbook_texture = _load_image_texture("art/textures/vfx/leak_fog_burst.png")
	_blood_impact_texture = _load_image_texture("art/textures/vfx/blood_messy_impact.png")
	_blood_explode_texture = _load_image_texture("art/textures/vfx/blood_explosion.png")
	# Spawn one stationary test enemy in the workshop for VFX testing.
	_spawn_test_enemy(Vector3(2.5, 0.65, 2.5))
	# Dark scorch textures for bullet-impact decals. Reuse the splatter
	# generator with a black recolor pass so impacts have varied shape.
	_generate_scorch_textures()
	# Hidden floor collider so RigidBody3D debris (helmet/backpack on
	# death) actually lands on the deck instead of falling forever.
	_ensure_floor_collider()
	# Red screen flash overlay — sits in the UI layer, fades 0.45→0 on death.
	_screen_flash = ColorRect.new()
	_screen_flash.color = Color(0.55, 0.02, 0.04, 0.0)
	_screen_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_screen_flash.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	$UI.add_child(_screen_flash)
	# CRT vignette/scanline overlay — eased way down so it reads as a
	# slight CRT vignette by default. The dense scanlines / strong band
	# are reserved for triggerable "jamming" states later.
	var crt = preload("res://scripts/CrtOverlay.gd").new()
	$UI.add_child(crt)
	# System log overlay is gone — by design, system messages are NOT a
	# HUD spam. They'll surface diegetically through a console you walk
	# to (planned). For now, GameState.log_message emits go silent.
	# Voice lines stay audio-only.
	# Internal monologue — stub-tier "worn" for now so the system is audible
	# under test; the real sanity model will drive set_tier() once it ships.
	voice = VoiceMonologueScript.new()
	add_child(voice)
	if ship.has_signal("door_started_opening"):
		ship.door_started_opening.connect(_on_door_started_opening)
	# Hand ShipState a reference to self so its O2 sim can poll active leaks.
	ShipState.combat = self
	# --- Interaction system ---
	# Player-attached sensor + screen-space prompt. Wired so completion of any
	# repair-flavored Interactable can hit the existing "repair_complete"
	# voice trigger.
	interact_prompt = InteractPromptScript.new()
	interact_prompt.camera = camera
	$UI.add_child(interact_prompt)
	interactor = InteractorScript.new()
	interactor.actor = crew
	interactor.prompt = interact_prompt
	interactor.progress_changed.connect(interact_prompt.set_progress)
	crew.add_child(interactor)
	# Subsystem console popup overlay — opened by SubsystemRepair on E tap.
	console_popup = ConsolePopupScript.new()
	$UI.add_child(console_popup)
	# When the popup closes (Esc / close button), zoom the camera back
	# to top-down. The zoom-IN happens in open_subsystem_console.
	console_popup.closed.connect(_zoom_camera_to_topdown)
	console_popup.closed.connect(_free_zoom_target_marker)
	console_popup.closed.connect(_show_crew_after_zoom)
	# Audio mixer panel — F9 toggle. Lets the user level every bus
	# (music, voice, per-SFX) while playing, then P to dump current
	# dB values so they can be baked into the code defaults later.
	var audio_mixer: Control = AudioMixerPanelScript.new()
	$UI.add_child(audio_mixer)
	# Shield-mode HUD overlay — shown only when shield_mode is active.
	shield_mode_hud = ShieldModeHudScript.new()
	$UI.add_child(shield_mode_hud)

func open_subsystem_console(addon_id: String, addon_label: String,
		accent: Color, console_node: Node3D = null) -> void:
	# Popup is invisible chrome now — it only exists to absorb input
	# and listen for Esc. All the visuals come from the main camera
	# zooming to the actual in-world kiosk; per-system controls are
	# TODO (will move onto the screen itself or service panels).
	if console_popup and console_popup.has_method("open"):
		console_popup.open(addon_id, addon_label, accent)
	# Cinematic zoom toward the console. Prefer hardcoded marker XZ
	# (from F11 click-mark workflow) when one exists for this addon;
	# falls back to the SubsystemRepair's own transform.
	if console_node != null:
		_zoom_camera_to_console_node(console_node, addon_id)
	# Hide the crew so they don't block the kiosk screen during the
	# close-up. Restored on popup close.
	if crew != null:
		crew.visible = false
	# Enable depth-of-field blur on the world environment so anything
	# behind the kiosk softens out.
	_set_zoom_dof(true)

# ---- Camera zoom on console interact ----

const CAM_ZOOM_TIME := 0.35
# Top-down baseline — restored when the popup closes.
const CAM_TOPDOWN_ORTHO_SIZE := 22.0
const CAM_TOPDOWN_HEIGHT := 16.0  # set in inspector; kept here for restore reference
# Close-up over the kiosk — uses the kiosk's own forward axis (its
# local +Z) so the camera always lands in front of the screen face,
# never inside or behind it. Tuned for the scifi_kiosk GLB:
# screen sits at y≈0.95m, faces local +Z.
const CAM_CLOSEUP_ORTHO_SIZE := 0.6       # ~0.6m vertical view — screen fills frame
const CAM_SCREEN_HEIGHT := 0.95           # kiosk's screen center Y
const CAM_FORWARD_DIST := 0.40            # close — kiosk almost at camera's nose
const CAM_RISE := 0.40                    # equal to FORWARD_DIST → 45° downward look angle
# DOF blur applied while zoomed in — narrow sharp band centered on the
# kiosk screen plane so ONLY the screen reads in focus. Everything
# else (kiosk body, walls, props) blurs.
# Camera is at ~0.57m from the screen (0.4m forward + 0.4m above);
# the sharp band sits in a ~5cm slice around that distance.
const ZOOM_DOF_FAR_DISTANCE := 0.65       # blur beyond this distance from camera
const ZOOM_DOF_FAR_TRANSITION := 0.05     # short ramp = sharp cutoff
const ZOOM_DOF_FAR_AMOUNT := 1.0          # max blur strength
const ZOOM_DOF_NEAR_DISTANCE := 0.52      # blur closer than this distance
const ZOOM_DOF_NEAR_TRANSITION := 0.05
const ZOOM_DOF_NEAR_AMOUNT := 1.0

# (No per-kiosk marker overrides — every console uses its own
# SubsystemRepair global position + CAM_SCREEN_HEIGHT + the 45°
# offset, which works for all subsystems uniformly.)
var _cam_zoom_tween: Tween = null
var _cam_topdown_pos: Vector3 = Vector3(0.0, 16.0, 0.0)
var _cam_topdown_look_dir: Vector3 = Vector3(0.0, 0.0, -1.0)
var _cam_topdown_size: float = 22.0
var _cam_topdown_captured: bool = false

func _capture_topdown_baseline() -> void:
	# Cache the camera's current top-down state once, the first time we
	# zoom. Used as the restore target on popup close.
	if _cam_topdown_captured: return
	_cam_topdown_captured = true
	if camera == null: return
	_cam_topdown_pos = _cam_base_pos
	_cam_topdown_look_dir = -camera.global_transform.basis.z
	_cam_topdown_size = camera.size

func _zoom_camera_to_console_node(console_node: Node3D, addon_id: String = "") -> void:
	if camera == null or console_node == null: return
	_capture_topdown_baseline()
	if _cam_zoom_tween != null and _cam_zoom_tween.is_running():
		_cam_zoom_tween.kill()
	# Switch to PERSPECTIVE during zoom — orthographic + DOF blur don't
	# play nicely in Godot 4 (depth math goes flat). Perspective with
	# narrow FOV gives the same "tight close-up" feel AND lets the
	# narrow-band DOF blur actually do its job.
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	camera.fov = 35.0
	# All consoles use the same math. The kiosk's screen face actually
	# sits at the SubsystemRepair origin + the GLB overlay's local
	# offset (0, 0.95, 0.16) — forward 16cm of the kiosk base. If we
	# look at just the SubsystemRepair origin we end up aiming PAST
	# the screen by 16cm, putting the screen in the DOF near-blur zone.
	var t: Transform3D = console_node.global_transform
	var fwd: Vector3 = t.basis.z.normalized()  # kiosk's local +Z in world
	const KIOSK_SCREEN_FORWARD := 0.16   # must match Ship.KIOSK_SCREEN_OFFSET.z
	var screen_world: Vector3 = t.origin + Vector3(0.0, CAM_SCREEN_HEIGHT, 0.0) \
		+ fwd * KIOSK_SCREEN_FORWARD
	var target_pos: Vector3 = screen_world + fwd * CAM_FORWARD_DIST + \
		Vector3(0.0, CAM_RISE, 0.0)
	var look_at_target: Vector3 = screen_world
	print("[cam-zoom] addon=%s origin=%s fwd=%s screen_world=%s cam_target=%s" % [
		addon_id, t.origin, fwd, screen_world, target_pos])
	_cam_zoom_tween = create_tween().set_parallel(true)
	_cam_zoom_tween.tween_property(self, "_cam_base_pos",
		target_pos, CAM_ZOOM_TIME).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_cam_zoom_tween.tween_property(camera, "size",
		CAM_CLOSEUP_ORTHO_SIZE, CAM_ZOOM_TIME).set_trans(
			Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	# Aim — look_at() can't be tween_property'd. Re-aim each step using
	# whatever position the parallel tween has lerped the camera to.
	_cam_zoom_tween.tween_method(func(_t: float):
		if camera != null:
			camera.look_at(look_at_target, Vector3.UP),
		0.0, 1.0, CAM_ZOOM_TIME)

var _zoom_target_marker: MeshInstance3D = null

# Base camera position — what zoom tween / top-down setup writes to.
# Each frame, camera.position = _cam_base_pos + shake_offset. This way
# the screen-shake handler can wiggle the camera without obliterating
# wherever the zoom tween moved it to.
var _cam_base_pos: Vector3 = Vector3.ZERO
var _cam_shake_offset_xz: Vector2 = Vector2.ZERO

# ---- Click-to-mark debug mode ----
# F11 toggles. While active, LEFT CLICK does a raycast from the top-down
# camera and drops a numbered magenta sphere at the world point under
# the cursor. F10 prints every marker's world position (and which kiosk
# you tell me each one is for). F12 clears all markers and exits.
var _markmode_active: bool = false
var _markers: Array = []   # [Vector3, ...] in placement order

func _spawn_zoom_target_marker(world_pos: Vector3) -> void:
	if _zoom_target_marker != null and is_instance_valid(_zoom_target_marker):
		_zoom_target_marker.queue_free()
	# Big sphere + tall post + horizontal cross so it's visible at any
	# camera angle / through any nearby geometry.
	var root := Node3D.new()
	root.position = world_pos
	root.name = "ZoomTargetMarker"
	add_child(root)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.0, 1.0)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.0, 1.0)
	mat.emission_energy_multiplier = 6.0
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	# Don't get hidden behind geometry — render with no depth test.
	mat.no_depth_test = true
	var sphere := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.20
	sm.height = 0.40
	sphere.mesh = sm
	sphere.material_override = mat
	root.add_child(sphere)
	var post := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.05, 4.0, 0.05)
	post.mesh = bm
	post.material_override = mat
	root.add_child(post)
	_zoom_target_marker = root as MeshInstance3D  # stored as Node3D; type is loose

func _free_zoom_target_marker() -> void:
	if _zoom_target_marker != null and is_instance_valid(_zoom_target_marker):
		_zoom_target_marker.queue_free()
		_zoom_target_marker = null

func _show_crew_after_zoom() -> void:
	if crew != null:
		crew.visible = true
	_set_zoom_dof(false)

func _set_zoom_dof(enabled: bool) -> void:
	# Toggle BOTH near + far DOF blur so the sharp band is narrow
	# enough that only the screen face reads in focus. The kiosk body,
	# walls, props all blur.
	var env_node := get_node_or_null("WorldEnvironment") as WorldEnvironment
	if env_node == null or env_node.environment == null: return
	var e: Environment = env_node.environment
	e.dof_blur_far_enabled = enabled
	e.dof_blur_near_enabled = enabled
	if enabled:
		e.dof_blur_far_distance = ZOOM_DOF_FAR_DISTANCE
		e.dof_blur_far_transition = ZOOM_DOF_FAR_TRANSITION
		e.dof_blur_far_amount = ZOOM_DOF_FAR_AMOUNT
		e.dof_blur_near_distance = ZOOM_DOF_NEAR_DISTANCE
		e.dof_blur_near_transition = ZOOM_DOF_NEAR_TRANSITION
		e.dof_blur_near_amount = ZOOM_DOF_NEAR_AMOUNT

func _zoom_camera_to_topdown() -> void:
	if camera == null: return
	if not _cam_topdown_captured: return
	if _cam_zoom_tween != null and _cam_zoom_tween.is_running():
		_cam_zoom_tween.kill()
	# Restore orthographic projection now that we're heading back to
	# top-down (perspective was only used for the DOF-blur close-up).
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_cam_zoom_tween = create_tween().set_parallel(true)
	_cam_zoom_tween.tween_property(self, "_cam_base_pos",
		_cam_topdown_pos, CAM_ZOOM_TIME).set_trans(
			Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_cam_zoom_tween.tween_property(camera, "size",
		_cam_topdown_size, CAM_ZOOM_TIME).set_trans(
			Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	# Restore look-at — gradually point straight down. Target the world
	# origin (ship center); at the end of the tween the camera is at
	# (0, height, 0), making look_at point straight down with -Z up.
	_cam_zoom_tween.tween_method(func(_t: float):
		if camera != null:
			camera.look_at(Vector3.ZERO, Vector3(0, 0, -1)),
		0.0, 1.0, CAM_ZOOM_TIME)

# ---------------- Shield mode ----------------

func enter_shield_mode() -> void:
	if _shield_mode_active: return
	_shield_mode_active = true
	if shield_mode_hud and shield_mode_hud.has_method("show_hud"):
		shield_mode_hud.show_hud()
	GameState.log_message.emit("shield mode — drag shield to rotate, ESC/move to exit")

func exit_shield_mode() -> void:
	if not _shield_mode_active: return
	_shield_mode_active = false
	_shield_dragging = false
	if shield_mode_hud and shield_mode_hud.has_method("hide_hud"):
		shield_mode_hud.hide_hud()
	# Screenshot mode: --screenshot in user args strips fx, captures, quits.
	if "screenshot" in OS.get_cmdline_user_args():
		_take_preview_screenshot()

func _process(delta: float) -> void:
	_update_projectiles(delta)
	_update_muzzle_flash(delta)
	_update_tinnitus(delta)
	_update_shake(delta)
	_update_screen_flash(delta)
	# Cooldown decays even when paused — harmless and avoids a stuck timer.
	_fire_cooldown = max(0.0, _fire_cooldown - delta)
	if get_tree().paused: return
	if not _is_dead:
		_face_mouse()
	_detect_environment()
	_update_leak_room_state()
	_update_fire_audio()
	_update_player_o2(delta)
	_tick_flame(delta)
	_update_flame_visual_length()
	_tick_smoke_damage(delta)
	_tick_fires(delta)
	_tick_torch_decay(delta)

func _drop_marker_at_mouse(screen_pos: Vector2) -> void:
	if camera == null: return
	# Project from camera through the mouse point. Use camera.project_*
	# helpers — works for both ortho and perspective.
	var origin: Vector3 = camera.project_ray_origin(screen_pos)
	var dir: Vector3 = camera.project_ray_normal(screen_pos)
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(origin, origin + dir * 100.0)
	q.collide_with_areas = false
	q.collide_with_bodies = true
	q.hit_from_inside = false
	var hit: Dictionary = space.intersect_ray(q)
	var hit_pos: Vector3
	if hit.is_empty():
		# No collider hit — drop the marker on the floor plane y=0 instead.
		if abs(dir.y) < 0.001: return
		var t: float = -origin.y / dir.y
		hit_pos = origin + dir * t
	else:
		hit_pos = hit["position"]
	_markers.append(hit_pos)
	_spawn_marker_visual(hit_pos, _markers.size())

func _spawn_marker_visual(world_pos: Vector3, idx: int) -> void:
	# Magenta sphere + thin vertical post so it's visible at any camera
	# angle. Lifetime tied to markmode — _clear_markers frees them.
	var root := Node3D.new()
	root.position = world_pos
	root.name = "Marker_%d" % idx
	add_child(root)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.0, 1.0)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.0, 1.0)
	mat.emission_energy_multiplier = 5.0
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var sphere := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.18
	sm.height = 0.36
	sphere.mesh = sm
	sphere.material_override = mat
	root.add_child(sphere)
	# Tall thin post so the marker is visible from above too.
	var post := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.04, 3.0, 0.04)
	post.mesh = bm
	post.material_override = mat
	post.position = Vector3(0, 1.5, 0)
	root.add_child(post)

func _print_markers() -> void:
	if _markers.is_empty():
		print("[markmode] no markers placed")
		return
	var lines: Array = ["[markmode] markers (in click order):"]
	for i in range(_markers.size()):
		var p: Vector3 = _markers[i]
		lines.append("  #%d  (%.3f, %.3f, %.3f)" % [i + 1, p.x, p.y, p.z])
	print("\n".join(lines))

func _clear_markers() -> void:
	_markers.clear()
	# Free any spawned visuals.
	for c in get_children():
		if c is Node3D and c.name.begins_with("Marker_"):
			c.queue_free()

func _update_leak_room_state() -> void:
	# Per-frame: walk each active leak, compute door-occlusion attenuation
	# along the shortest room-graph path to the player, apply to the leak's
	# audio volume_db. Also figure out the loudest perceived leak so the
	# ambient music can duck when one is dominating the soundscape.
	if not ship: return
	var player_room: Dictionary = ship.room_at_world_pos(crew.position)
	var player_room_id: String = player_room.get("id", "")
	var loudest_eff_db: float = -200.0
	for s in _hull_spots:
		if s["leak"] == null: continue
		var audio: AudioStreamPlayer3D = s.get("audio", null)
		if audio == null: continue
		var door_atten: float = _leak_door_attenuation(s.get("room_id", ""), player_room_id)
		audio.volume_db = LEAK_BASE_VOLUME_DB + door_atten
		# Rough effective loudness for ambient-duck decision: source dB
		# plus door atten minus inverse-distance falloff (matches the
		# AudioStreamPlayer3D's INVERSE_DISTANCE attenuation curve).
		var dist: float = max(0.5, (s["pos"] as Vector3).distance_to(crew.global_position))
		var dist_db: float = 0.0
		if dist > audio.unit_size:
			dist_db = -20.0 * log(dist / audio.unit_size) / log(10.0)
		var eff: float = LEAK_BASE_VOLUME_DB + door_atten + dist_db
		if eff > loudest_eff_db: loudest_eff_db = eff
	# Convert loudest perceived leak dB into a continuous 0..1 duck
	# intensity. Music ducks proportionally to how prominent the leak is.
	var intensity: float = 0.0
	if loudest_eff_db > LEAK_DUCK_MIN_DB:
		var range_db: float = LEAK_DUCK_MAX_DB - LEAK_DUCK_MIN_DB
		intensity = clampf((loudest_eff_db - LEAK_DUCK_MIN_DB) / range_db, 0.0, 1.0)
	if bottom_panel and bottom_panel.has_method("set_leak_intensity"):
		bottom_panel.set_leak_intensity(intensity)

func _update_fire_audio() -> void:
	# Per-frame fire-audio attenuation. Mirrors _update_leak_room_state:
	# walk every active FireSurface, compute door-occlusion dB along the
	# shortest room-graph path to the player, apply on top of the 3D
	# distance falloff. We DO NOT touch volume_db while a fade tween is
	# running on the player — checking get_signal_connection_list isn't
	# straightforward, so we just skip if the current volume is still in
	# the fade-floor band (means the tween is mid-fade-in/out).
	if not ship: return
	var player_room: Dictionary = ship.room_at_world_pos(crew.position)
	var player_room_id: String = player_room.get("id", "")
	for fire in _fires:
		var fs = fire.get("fs", null)
		if fs == null or not is_instance_valid(fs): continue
		var audio = fs.get_meta("burn_audio", null)
		if audio == null or not is_instance_valid(audio): continue
		# Skip while a fade tween owns the volume (in either direction).
		# The tween clears the meta when it finishes.
		if audio.get_meta("fading", false): continue
		var door_atten: float = _leak_door_attenuation(fire["room_id"], player_room_id)
		audio.volume_db = FIRE_BASE_VOLUME_DB + door_atten

func _leak_door_attenuation(leak_room_id: String, player_room_id: String) -> float:
	# Same room → no door attenuation (distance handles it).
	if leak_room_id == "" or player_room_id == "":
		return LEAK_NO_PATH_ATTEN_DB
	if leak_room_id == player_room_id:
		return 0.0
	var doors_traversed: Array = _doors_between(leak_room_id, player_room_id)
	if doors_traversed.is_empty():
		return LEAK_NO_PATH_ATTEN_DB
	var atten: float = 0.0
	for door_idx in doors_traversed:
		if door_idx < 0 or door_idx >= ship.doors.size(): continue
		var d: Dictionary = ship.doors[door_idx]
		var openness: float = d.get("openness", 0.0)
		# Closed (openness 0) → full LEAK_DOOR_CLOSED_ATTEN_DB.
		# Open (openness 1)  → LEAK_DOOR_OPEN_ATTEN_DB (small).
		atten += lerpf(LEAK_DOOR_CLOSED_ATTEN_DB, LEAK_DOOR_OPEN_ATTEN_DB, openness)
	return atten

func _doors_between(start_room_id: String, end_room_id: String) -> Array:
	# BFS the ship.room_graph for the shortest sequence of door indices
	# from start to end. Returns [] when unreachable or same-room.
	if start_room_id == end_room_id: return []
	if not "room_graph" in ship: return []
	var graph: Dictionary = ship.room_graph
	if not graph.has(start_room_id): return []
	var queue: Array = [[start_room_id, []]]   # [room_id, doors_so_far]
	var visited: Dictionary = {start_room_id: true}
	while not queue.is_empty():
		var entry: Array = queue.pop_front()
		var room_id: String = entry[0]
		var path: Array = entry[1]
		for edge in graph.get(room_id, []):
			var next_room: String = edge.get("to", "")
			if visited.has(next_room): continue
			var new_path: Array = path.duplicate()
			new_path.append(edge.get("door", -1))
			if next_room == end_room_id:
				return new_path
			visited[next_room] = true
			queue.append([next_room, new_path])
	return []

func _update_shake(delta: float) -> void:
	# Compute the shake offset in XZ. Applied each frame as
	# camera.position = _cam_base_pos + (shake.x, 0, shake.y) so the
	# shake stacks ON TOP of whatever the zoom tween / top-down code
	# wrote to the base — instead of overwriting it.
	if _shake_time_left <= 0.0:
		_cam_shake_offset_xz = Vector2.ZERO
	else:
		_shake_time_left -= delta
		if _shake_time_left <= 0.0:
			_cam_shake_offset_xz = Vector2.ZERO
		else:
			var t: float = _shake_time_left / SHAKE_DURATION
			var amp: float = SHAKE_INITIAL_AMP * t * t
			_cam_shake_offset_xz = Vector2(
				randf_range(-amp, amp), randf_range(-amp, amp))
	# Apply base + shake every frame so the camera lands wherever the
	# zoom tween or top-down setup intended, plus the shake wobble.
	if camera != null:
		camera.position = _cam_base_pos + Vector3(
			_cam_shake_offset_xz.x, 0.0, _cam_shake_offset_xz.y)

func _update_screen_flash(delta: float) -> void:
	if _screen_flash == null: return
	if _screen_flash.color.a <= 0.0: return
	# Linear fade-out; ~0.5s from 0.45 to 0.
	_screen_flash.color.a = max(0.0, _screen_flash.color.a - delta * 0.9)

func _physics_process(_delta: float) -> void:
	# Movement runs on the physics tick so move_and_slide behaves consistently
	# across frame rates and wall-sliding doesn't jitter at high FPS.
	if get_tree().paused: return
	_apply_wasd()

func _detect_environment() -> void:
	if _env_mode != "auto": return
	var room: Dictionary = ship.room_at_world_pos(crew.position)
	var inferred: String = "interior" if not room.is_empty() else "vacuum"
	if inferred != _environment:
		_set_environment(inferred)

func _update_tinnitus(delta: float) -> void:
	_tinnitus_level = max(0.0, _tinnitus_level - TINNITUS_DECAY * delta)
	if _tinnitus_player == null: return
	var level: float = clampf(_tinnitus_level, 0.0, 1.0)
	# Different response curves so the ring becomes loud FIRST, and only then
	# does the world fade — matches real "your ears are ringing so you can't
	# hear shit anymore" rather than "world quietly disappears."
	#   tinnitus volume   → sqrt(level)  → rises fast at low levels
	#   world duck (dB)   → level^2      → stays near 0 until level is high
	#   world LPF cutoff  → level^3      → kicks in latest (muffling is final)
	var ring_curve: float = sqrt(level)
	var duck_curve: float = level * level
	var muffle_curve: float = level * level * level
	if level <= 0.001:
		_tinnitus_player.volume_db = -80.0
	else:
		_tinnitus_player.volume_db = lerpf(TINNITUS_DB_FLOOR, TINNITUS_DB_PEAK, ring_curve)
	# World bus volume + LPF — environment baseline, then tinnitus ducks.
	var base_db: float = WORLD_BASE_DB_VACUUM if _environment == "vacuum" else WORLD_BASE_DB_INTERIOR
	var base_lpf: float = WORLD_LPF_VACUUM_HZ if _environment == "vacuum" else WORLD_LPF_INTERIOR_HZ
	var world_idx: int = AudioServer.get_bus_index(WORLD_BUS_NAME)
	if world_idx != -1:
		AudioServer.set_bus_volume_db(world_idx, base_db + lerpf(0.0, WORLD_DUCK_DB, duck_curve))
	if _world_lpf:
		var ring_target: float = min(base_lpf, WORLD_LPF_FULL_HZ)
		_world_lpf.cutoff_hz = lerpf(base_lpf, ring_target, muffle_curve)

func _apply_wasd() -> void:
	if _is_dead:
		crew.velocity = Vector3.ZERO
		return
	var dir := Vector3.ZERO
	if Input.is_key_pressed(KEY_W): dir.z -= 1.0
	if Input.is_key_pressed(KEY_S): dir.z += 1.0
	if Input.is_key_pressed(KEY_A): dir.x -= 1.0
	if Input.is_key_pressed(KEY_D): dir.x += 1.0
	# Any movement key in shield mode exits shield mode immediately —
	# prevents accidental click-fire and matches design intent.
	if _shield_mode_active and dir.length_squared() > 0.0001:
		exit_shield_mode()
	if dir.length_squared() > 0.0001:
		dir = dir.normalized()
	crew.velocity = Vector3(dir.x * crew_speed, 0.0, dir.z * crew_speed)
	crew.move_and_slide()
	# No gravity in this top-down view — pin Y to floor anchor.
	crew.position.y = crew_anchor_y

func _face_mouse() -> void:
	var mouse_world = _floor_pick(get_viewport().get_mouse_position())
	if mouse_world == null: return
	var to_mouse: Vector3 = mouse_world - crew.position
	to_mouse.y = 0.0
	if to_mouse.length_squared() < 0.01: return
	var look_target: Vector3 = crew.position + to_mouse.normalized()
	look_target.y = crew.position.y
	crew.look_at(look_target, Vector3.UP)

func _input(event: InputEvent) -> void:
	# High-priority handler for the debug mark-mode so LMB clicks aren't
	# eaten by the player's shoot handler before we see them.
	if event is InputEventKey and event.pressed and not event.echo:
		var ek := event as InputEventKey
		if ek.keycode == KEY_F11:
			_markmode_active = not _markmode_active
			if _markmode_active:
				print("[markmode] ON — LEFT CLICK on a kiosk to drop a numbered marker, F10 to print list, F12 to clear+exit")
			else:
				_clear_markers()
				print("[markmode] OFF")
			get_viewport().set_input_as_handled()
			return
		if _markmode_active and ek.keycode == KEY_F10:
			_print_markers()
			get_viewport().set_input_as_handled()
			return
		if _markmode_active and ek.keycode == KEY_F12:
			_clear_markers()
			_markmode_active = false
			print("[markmode] cleared + exited")
			get_viewport().set_input_as_handled()
			return
	if _markmode_active and event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			_drop_marker_at_mouse(mb.position)
			get_viewport().set_input_as_handled()
			return

func _unhandled_input(event: InputEvent) -> void:
	# Shield mode — ESC exits, LMB drags the bubble (does NOT fire).
	if _shield_mode_active:
		if event is InputEventKey and event.pressed and not event.echo \
				and event.keycode == KEY_ESCAPE:
			exit_shield_mode()
			get_viewport().set_input_as_handled()
			return
		if event is InputEventMouseButton \
				and event.button_index == MOUSE_BUTTON_LEFT:
			_handle_shield_mouse_button(event as InputEventMouseButton)
			get_viewport().set_input_as_handled()
			return
		if event is InputEventMouseMotion and _shield_dragging:
			_handle_shield_mouse_motion(event as InputEventMouseMotion)
			get_viewport().set_input_as_handled()
			return
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_SPACE:
				_toggle_pause()
				return
			KEY_I:
				ship.set_interior_lights(not ship.interior_lights_on)
				if bottom_panel: bottom_panel._refresh()
				return
			KEY_L:
				ship.set_exterior_lights(not ship.exterior_lights_on)
				if bottom_panel: bottom_panel._refresh()
				return
			KEY_1:
				_set_weapon(Weapon.PISTOL)
				return
			KEY_2:
				_set_weapon(Weapon.FLAMETHROWER)
				return
			KEY_T:
				if ship.has_method("player_at_lift") and ship.player_at_lift():
					if ship.has_method("cycle_deck"):
						ship.cycle_deck()
						if bottom_panel:
							bottom_panel._refresh()
							if bottom_panel.has_method("flash_deck") and ship.has_method("current_deck_name"):
								bottom_panel.flash_deck(ship.current_deck_name())
				else:
					GameState.log_message.emit("Stand on the lift to change decks.")
				return
			KEY_V:
				# Debug: cycle voice/sanity tier so the monologue system is
				# audibly testable before the real sanity model lands.
				if voice:
					var tiers := ["clean", "worn", "cracking", "broken"]
					var i: int = tiers.find(voice.get_tier())
					var next_tier: String = tiers[(i + 1) % tiers.size()]
					voice.set_tier(next_tier)
					GameState.log_message.emit("Voice tier: %s" % next_tier.to_upper())
				return
			KEY_O:
				# Cycle audio-env override mode:
				#   auto      → follows _detect_environment (default)
				#   interior  → locked interior (regardless of crew position)
				#   vacuum    → locked vacuum
				var modes := ["auto", "interior", "vacuum"]
				_env_mode = modes[(modes.find(_env_mode) + 1) % modes.size()]
				if _env_mode != "auto":
					_set_environment(_env_mode)
				GameState.log_message.emit("Env mode: %s" % _env_mode.to_upper())
				return
	# LMB — behavior depends on current weapon.
	# Pistol: single shot per press. Flamethrower: held-stream while LMB
	# is down.
	if event is InputEventMouseButton \
			and event.button_index == MOUSE_BUTTON_LEFT \
			and not get_tree().paused \
			and not _is_dead \
			and not _shield_mode_active:
		if event.pressed:
			if _current_weapon == Weapon.PISTOL and _fire_cooldown <= 0.0:
				_fire_projectile()
				_fire_cooldown = FIRE_RATE
			elif _current_weapon == Weapon.FLAMETHROWER:
				_start_flame_stream()
		else:
			# LMB release stops the flame stream.
			if _current_weapon == Weapon.FLAMETHROWER:
				_stop_flame_stream()
		return

# ---- Shield mode mouse handlers ----

func _shield_world_angle_from_screen(screen_pos: Vector2) -> float:
	# Pick a point on the shield plane (y = ShieldBubble.Y_HEIGHT) under
	# the mouse cursor; compute world angle from ship origin. Convention
	# matches ShipState.shields_rotation_rad (-Z = FWD = angle 0).
	var origin: Vector3 = camera.project_ray_origin(screen_pos)
	var direction: Vector3 = camera.project_ray_normal(screen_pos)
	# Solve for y = 1.6 (matches ShieldBubble.Y_HEIGHT)
	const SHIELD_Y := 1.6
	if abs(direction.y) < 0.0001:
		return ShipState.shields_rotation_rad
	var t: float = (SHIELD_Y - origin.y) / direction.y
	if t < 0:
		return ShipState.shields_rotation_rad
	var p: Vector3 = origin + direction * t
	# atan2(x, -z) → 0 at -Z (FWD), +PI/2 at +X (STBD)
	return atan2(p.x, -p.z)

func _handle_shield_mouse_button(mb: InputEventMouseButton) -> void:
	if mb.pressed:
		_shield_dragging = true
		_shield_drag_start_angle = _shield_world_angle_from_screen(mb.position)
		_shield_drag_start_rotation = ShipState.shields_rotation_rad
	else:
		_shield_dragging = false

func _handle_shield_mouse_motion(mm: InputEventMouseMotion) -> void:
	var cur_angle: float = _shield_world_angle_from_screen(mm.position)
	var delta: float = cur_angle - _shield_drag_start_angle
	ShipState.set_shields_rotation(_shield_drag_start_rotation + delta)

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

const PAIN_CRITICAL_HP := 0.25  # below this, "pain_critical" yells
const PAIN_BIG_HIT := 0.10      # damage delta above this counts as "pain_hit"

func damage_crew(amount: float = 0.15, kind: String = "hit") -> void:
	if _is_dead: return
	crew_hp = clamp(crew_hp - amount, 0.0, 1.0)
	_update_crew_led()
	if crew_hp <= 0.0:
		_trigger_death()
		return
	# Voice reactions to taking damage. "burn" (smoke/fire — slow,
	# continuous damage) gets a chokier line; everything else is sharp
	# pain. A separate "pain_critical" fires once HP is critically low.
	if voice:
		if crew_hp < PAIN_CRITICAL_HP:
			voice.trigger("pain_critical")
		elif kind == "burn":
			voice.trigger("pain_burn")
		elif amount >= PAIN_BIG_HIT:
			voice.trigger("pain_hit")

func heal_crew(amount: float = 1.0) -> void:
	if _is_dead: return  # no rezzes once misted
	crew_hp = clamp(crew_hp + amount, 0.0, 1.0)
	_update_crew_led()

func _trigger_death() -> void:
	if _is_dead: return
	_is_dead = true
	var death_pos: Vector3 = crew.global_position
	if _gore_player:
		_gore_player.pitch_scale = randf_range(0.94, 1.06)
		_gore_player.play()
	# Camera shake — modest amplitude, quick decay.
	_shake_time_left = SHAKE_DURATION
	# Brief dark-red screen flash.
	if _screen_flash:
		_screen_flash.color.a = 0.45
	# Particle burst + persistent floor splatter, both using procedural
	# blood-shape textures (no more sphere/ellipse primitives).
	_spawn_gore_burst(death_pos)
	_spawn_blood_splatter(death_pos)
	# Wall splatter — raycast outward from death point, drop a Decal
	# onto every wall within range. Persistent, like the floor stains.
	_spawn_wall_blood_decals(death_pos)
	# Persistent suit debris — helmet + backpack become RigidBody3D and
	# physics-fall onto the deck. The room keeps the body's pieces.
	_spawn_suit_debris(death_pos)
	# Hide the (now-empty) crew rig, disable its collision.
	crew.visible = false
	var col_shape: CollisionShape3D = crew.get_node_or_null("Collision")
	if col_shape: col_shape.disabled = true
	# Hard-kill the voice on the same frame so any in-flight line cuts
	# off — no half-finished mutter trailing past death.
	if voice and voice.has_method("silence_immediately"):
		voice.silence_immediately()
	elif voice and voice.has_method("set_suppressed"):
		voice.set_suppressed(true)
	GameState.log_message.emit("— pink mist —")

# Resurrect the crew — for testing only. Reverses the lethal effects of
# _trigger_death so we can keep iterating without restarting the game.
# Doesn't clean up persistent debris (blood stains, suit pieces) — those
# stay as run history.
func resurrect_crew() -> void:
	if not _is_dead: return
	_is_dead = false
	crew_hp = 1.0
	crew.visible = true
	var col_shape: CollisionShape3D = crew.get_node_or_null("Collision")
	if col_shape: col_shape.disabled = false
	if voice and voice.has_method("set_suppressed"):
		voice.set_suppressed(false)
	_update_crew_led()
	GameState.log_message.emit("— resurrected —")

func _spawn_gore_burst(pos: Vector3) -> void:
	# One-shot blood flipbook(s) at the death point. Falls back to the old
	# procedural particle burst only if no flipbook texture is loaded.
	if _blood_impact_texture != null:
		_spawn_blood_flipbook(pos + Vector3(0, 0.55, 0),
			_blood_impact_texture, 8, 8, 64, 30.0, 0.020, 0.0)
		# Quick explosion layer underneath — punchy initial burst
		if _blood_explode_texture != null:
			_spawn_blood_flipbook(pos + Vector3(0, 0.45, 0),
				_blood_explode_texture, 5, 4, 20, 30.0, 0.018, 0.20)
		return
	# Fallback: procedural particle layers
	_spawn_gore_layer(pos, 280, 0.25, 0.45, 5.0, 11.0, 2.2, -8.0)
	_spawn_gore_layer(pos, 180, 0.10, 0.20, 1.8,  4.5, 1.5, -2.5)

func _spawn_test_enemy(pos: Vector3) -> void:
	var enemy: StaticBody3D = preload("res://scripts/Enemy.gd").new()
	enemy.position = pos
	# Visual: dark humanoid silhouette (capsule body + sphere head)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.18, 0.10, 0.10)
	mat.metallic = 0.10
	mat.roughness = 0.65
	var body := MeshInstance3D.new()
	var bm := CapsuleMesh.new()
	bm.radius = 0.30
	bm.height = 1.25
	body.mesh = bm
	body.material_override = mat
	enemy.add_child(body)
	var head := MeshInstance3D.new()
	var hm := SphereMesh.new()
	hm.radius = 0.22
	hm.height = 0.44
	head.mesh = hm
	head.position = Vector3(0, 0.78, 0)
	head.material_override = mat
	enemy.add_child(head)
	# Collision (capsule)
	var col := CollisionShape3D.new()
	var cs := CapsuleShape3D.new()
	cs.radius = 0.30
	cs.height = 1.40
	col.shape = cs
	enemy.add_child(col)
	# Hit / death routing
	enemy.hit.connect(_on_enemy_hit)
	enemy.died.connect(_on_enemy_died)
	add_child(enemy)

func _on_enemy_hit(_damage: int, hit_pos: Vector3, _hit_normal: Vector3) -> void:
	# BloodyMessyImpact2 at the impact point — billboarded one-shot.
	if _blood_impact_texture == null: return
	_spawn_blood_flipbook(hit_pos, _blood_impact_texture, 8, 8, 64, 30.0, 0.0030, 0.0)

func _on_enemy_died(pos: Vector3) -> void:
	# BloodExplosion lying FLAT on the floor at the enemy's position.
	if _blood_explode_texture == null: return
	_spawn_floor_blood_explosion(Vector3(pos.x, 0.04, pos.z))

func _spawn_floor_blood_explosion(pos: Vector3) -> void:
	var sprite: Sprite3D = FlipbookSpriteScript.new()
	sprite.texture = _blood_explode_texture
	sprite.hframes = 5
	sprite.vframes = 4
	sprite.frame_count = 20
	sprite.fps = 30.0
	sprite.looping = false
	sprite.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	sprite.transparent = true
	sprite.shaded = false
	sprite.pixel_size = 0.0055   # ~1.4m wide pool
	sprite.position = pos
	# Lay flat on the floor — rotate so the sprite's XY plane becomes XZ.
	sprite.rotation = Vector3(-PI / 2.0, randf_range(0.0, TAU), 0.0)
	var deck_parent: Node3D = _deck_root_for_world_pos(pos)
	if deck_parent != null:
		deck_parent.add_child(sprite)
	else:
		add_child(sprite)

func _spawn_blood_flipbook(pos: Vector3, tex: ImageTexture,
		h: int, v: int, frames: int, fps: float, pixel_size: float,
		x_jitter: float) -> void:
	# One-shot Sprite3D playing the blood flipbook once at the death point.
	# Random in-plane roll so repeat deaths don't look stamped.
	var sprite := FlipbookSpriteScript.new()
	sprite.texture = tex
	sprite.hframes = h
	sprite.vframes = v
	sprite.frame_count = frames
	sprite.fps = fps
	sprite.looping = false   # self-destructs after last frame
	sprite.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	sprite.transparent = true
	sprite.shaded = false
	sprite.pixel_size = pixel_size
	sprite.modulate = Color(1.0, 1.0, 1.0, 1.0)
	# Tiny random offset so layered flipbooks don't perfectly overlap.
	var off := Vector3(randf_range(-x_jitter, x_jitter), 0, randf_range(-x_jitter, x_jitter))
	sprite.position = pos + off
	var deck_parent: Node3D = _deck_root_for_world_pos(pos)
	if deck_parent != null:
		deck_parent.add_child(sprite)
	else:
		add_child(sprite)

func _spawn_gore_layer(pos: Vector3, count: int, size_min: float, size_max: float,
		vel_min: float, vel_max: float, lifetime: float, gravity_y: float) -> void:
	var burst := GPUParticles3D.new()
	burst.position = pos + Vector3(0, 0.55, 0)
	burst.amount = count
	burst.lifetime = lifetime
	burst.one_shot = true
	burst.explosiveness = 1.0
	burst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Quad billboarded to camera, textured with a blood-splatter shape.
	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	burst.draw_pass_1 = quad
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED  # particles light themselves
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.albedo_color = Color(0.85, 0.85, 0.85)   # texture provides color
	if not _splatter_textures.is_empty():
		mat.albedo_texture = _splatter_textures[randi() % _splatter_textures.size()]
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	quad.material = mat
	# Particle motion — sphere emission, broad spread, layered velocity.
	var pmat := ParticleProcessMaterial.new()
	pmat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pmat.emission_sphere_radius = 0.30
	pmat.direction = Vector3(0, 0.4, 0)
	pmat.spread = 180.0
	pmat.initial_velocity_min = vel_min
	pmat.initial_velocity_max = vel_max
	pmat.gravity = Vector3(0, gravity_y, 0)
	pmat.damping_min = 0.6
	pmat.damping_max = 1.8
	pmat.angle_min = -180.0
	pmat.angle_max = 180.0
	pmat.angular_velocity_min = -180.0
	pmat.angular_velocity_max = 180.0
	pmat.scale_min = size_min
	pmat.scale_max = size_max
	# Color modulation — start full opacity, drift to slight darken, fade to 0
	var grad := Gradient.new()
	grad.add_point(0.0, Color(1.0, 1.0, 1.0, 1.0))
	grad.add_point(0.70, Color(0.85, 0.85, 0.85, 0.95))
	grad.add_point(1.0, Color(0.6, 0.55, 0.55, 0.0))
	var gtex := GradientTexture1D.new()
	gtex.gradient = grad
	pmat.color_ramp = gtex
	burst.process_material = pmat
	var deck_parent: Node3D = _deck_root_for_world_pos(pos)
	if deck_parent != null:
		deck_parent.add_child(burst)
	else:
		add_child(burst)
	var timer := Timer.new()
	timer.wait_time = lifetime + 1.0
	timer.one_shot = true
	timer.timeout.connect(burst.queue_free)
	burst.add_child(timer)
	timer.start()

func _spawn_blood_splatter(pos: Vector3) -> void:
	# Persistent floor stains using the procedural blood-shape textures.
	# Cluster of overlapping splatter quads — central body of fluid plus
	# satellite spatters at various sizes and rotations. Per-stain hue
	# variation (fresh bright crimson → older oxidized brown-red) so
	# the pool reads as real blood with depth, not a flat dark stain.
	var splatter_root := Node3D.new()
	splatter_root.name = "GoreStain"
	# Parent into the deck root for the room the death happened in, so
	# the stains inherit the deck's visibility and don't show through
	# the floor on the other deck. Falls back to self if unresolved
	# (e.g. death outside hull / vacuum) so the stains still render.
	var deck_parent: Node3D = _deck_root_for_world_pos(pos)
	if deck_parent != null:
		deck_parent.add_child(splatter_root)
	else:
		add_child(splatter_root)
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	# If the death happened INSIDE the hull, any spatter that would land
	# outside the hull is rejected — blood doesn't appear in vacuum
	# space. If the death was outside (vacuum), no filtering (blood can
	# go anywhere). Airlock case (open ext door allowing through-flow)
	# isn't modeled yet; for now hull membership is the gate.
	var hull: PackedVector2Array = Data.HULL_OUTLINE
	var death_inside_hull: bool = Geometry2D.is_point_in_polygon(
		Vector2(pos.x, pos.z), hull)
	# Central pool — at death position, always allowed.
	splatter_root.add_child(_make_stain(
		Vector3(pos.x, 0.012, pos.z),
		rng.randf_range(2.0, 2.8),
		rng.randf_range(2.0, 2.8),
		rng.randf_range(0.0, TAU),
		_blood_color_variation(rng, 0.95), 0.08))
	# Surrounding spatter cluster — random rotations + sizes + tints.
	var n: int = rng.randi_range(34, 44)
	for i in range(n):
		var ang: float = rng.randf_range(0.0, TAU)
		var dist: float = pow(rng.randf(), 0.55) * 3.0
		var sx: float = pos.x + cos(ang) * dist
		var sz: float = pos.z + sin(ang) * dist
		# Hull containment check.
		if death_inside_hull and not Geometry2D.is_point_in_polygon(
				Vector2(sx, sz), hull):
			continue
		var size: float = rng.randf_range(0.20, 0.85)
		var rot_y: float = rng.randf_range(0.0, TAU)
		var col: Color = _blood_color_variation(rng, 0.85)
		# Outer spatters are slightly less wet than the central pool —
		# more roughness, less specular. Reads as drying drops.
		splatter_root.add_child(_make_stain(
			Vector3(sx, 0.011 + rng.randf() * 0.005, sz),
			size, size * rng.randf_range(0.75, 1.30), rot_y, col,
			rng.randf_range(0.12, 0.22)))

func _blood_color_variation(rng: RandomNumberGenerator, lightness: float) -> Color:
	# Real blood palette: a base crimson (R high, G/B low) with random
	# walks toward darker oxidized brown-red (lower R, hint more G) or
	# fresher bright arterial red (higher R). Final color is tinted with
	# `lightness` so caller can keep deep central pools while letting the
	# satellite drops be brighter / fresher.
	# Hue picks: 0 = oxidized dark, 1 = fresh bright.
	var freshness: float = rng.randf()
	# Oxidized dark crimson → bright crimson palette.
	var r: float = lerp(0.30, 0.85, freshness)
	var g: float = lerp(0.02, 0.08, freshness)
	var b: float = lerp(0.03, 0.10, freshness)
	# Add tiny per-stain jitter so no two are identical.
	r += rng.randf_range(-0.04, 0.04)
	g += rng.randf_range(-0.01, 0.02)
	b += rng.randf_range(-0.01, 0.02)
	return Color(clampf(r * lightness, 0.0, 1.0),
		clampf(g * lightness, 0.0, 1.0),
		clampf(b * lightness, 0.0, 1.0))

func _make_stain(pos: Vector3, size_x: float, size_z: float,
		rot_y: float, color: Color, roughness: float = 0.12) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(size_x, size_z)
	mi.mesh = pm
	var mat := StandardMaterial3D.new()
	# Albedo color tints the stain (per-quad variation in red shade);
	# the texture provides shape via its alpha + base red. Keeping the
	# albedo_color in the visible-red range (not 0.04-ish) avoids the
	# double-darkening that made stains read as near-black/gray before.
	mat.albedo_color = color
	# Wet blood is a near-mirror at glancing angles. Low roughness
	# + slight metallic gives the characteristic shine on the surface.
	mat.metallic = 0.15
	mat.metallic_specular = 0.6
	mat.roughness = roughness
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if not _splatter_textures.is_empty():
		mat.albedo_texture = _splatter_textures[randi() % _splatter_textures.size()]
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = pos
	mi.rotation = Vector3(0, rot_y, 0)
	return mi

# ---- Procedural blood-splatter textures ----

func _generate_splatter_textures() -> void:
	_splatter_textures.clear()
	for i in range(5):
		_splatter_textures.append(_make_splatter_texture(96, hash(str(i, "seed"))))

func _make_splatter_texture(size: int, seed_val: int) -> ImageTexture:
	# Procedural splatter shape: 1 large central blob + 5-10 medium
	# satellites + 12-25 small droplets. Each blob has noise-displaced
	# edge so they're not perfect circles. Alpha + color vary so the
	# stain looks irregular and wet.
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	# Central blob
	_paint_blob(img, Vector2(size / 2.0, size / 2.0),
		size * rng.randf_range(0.28, 0.36), rng, 1.0)
	# Medium satellites
	var med_n: int = rng.randi_range(5, 10)
	for i in range(med_n):
		var ang: float = rng.randf() * TAU
		var dist: float = rng.randf_range(size * 0.18, size * 0.42)
		var p := Vector2(size / 2.0 + cos(ang) * dist, size / 2.0 + sin(ang) * dist)
		_paint_blob(img, p, size * rng.randf_range(0.06, 0.14), rng, 0.85)
	# Tiny droplets
	var drop_n: int = rng.randi_range(12, 25)
	for i in range(drop_n):
		var ang2: float = rng.randf() * TAU
		var dist2: float = rng.randf_range(size * 0.20, size * 0.49)
		var p2 := Vector2(size / 2.0 + cos(ang2) * dist2, size / 2.0 + sin(ang2) * dist2)
		_paint_blob(img, p2, size * rng.randf_range(0.012, 0.045), rng, 0.78)
	return ImageTexture.create_from_image(img)

func _paint_blob(img: Image, center: Vector2, radius: float,
		rng: RandomNumberGenerator, alpha_mult: float) -> void:
	# Stamp a single irregular blob into the image. Edges are deformed
	# via sin-of-angle noise so the silhouette is non-circular.
	var w: int = img.get_width()
	var h: int = img.get_height()
	var hash_a: float = rng.randf_range(0.5, 2.5)
	var hash_b: float = rng.randf_range(0.5, 2.5)
	var hash_c: float = rng.randf_range(0.0, TAU)
	var x0: int = max(0, int(center.x - radius - 3))
	var y0: int = max(0, int(center.y - radius - 3))
	var x1: int = min(w, int(center.x + radius + 3))
	var y1: int = min(h, int(center.y + radius + 3))
	for y in range(y0, y1):
		for x in range(x0, x1):
			var dx: float = x - center.x
			var dy: float = y - center.y
			var d: float = sqrt(dx * dx + dy * dy)
			if d > radius * 1.6: continue
			# Deform the radius by an angle-dependent noise term.
			var ang: float = atan2(dy, dx)
			var deform: float = sin(ang * hash_a + hash_c) * 0.25 + cos(ang * hash_b) * 0.15
			var effective_r: float = radius * (0.78 + deform * 0.45)
			if d > effective_r * 1.05: continue
			var a: float = 1.0
			if d > effective_r * 0.78:
				a = 1.0 - (d - effective_r * 0.78) / (effective_r * 0.27)
			a = clamp(a, 0.0, 1.0) * alpha_mult
			if a <= 0.0: continue
			# Texture pixel = near-white red (modulated later by the
			# material's albedo_color tint per-stain). Slight per-pixel
			# variation keeps the surface from reading as flat.
			var v: float = rng.randf_range(0.85, 1.0)
			var add := Color(v, v * 0.10, v * 0.12, a)
			var existing: Color = img.get_pixel(x, y)
			# Composite: max alpha, blend RGB weighted toward whoever is more opaque.
			var new_a: float = max(existing.a, a)
			var w_new: float = a / max(0.001, existing.a + a)
			var blended := existing.lerp(add, w_new)
			blended.a = new_a
			img.set_pixel(x, y, blended)

# ---- Persistent suit debris ----

func _spawn_suit_debris(death_pos: Vector3) -> void:
	# Helmet + backpack become RigidBody3D physics objects. They keep
	# their visual mesh + child meshes (visor on helmet, LED on backpack)
	# and physics-fall onto the floor where they remain.
	_spawn_debris_piece("Helmet", SphereShape3D.new(), 0.22, 0.0,
		Vector3(randf_range(-1.5, 1.5), 4.0, randf_range(-1.5, 1.5)))
	_spawn_debris_piece("Backpack", BoxShape3D.new(), 0.0,
		Vector3(0.46, 0.50, 0.26).length() * 0.5,  # unused for box; placeholder
		Vector3(randf_range(-1.5, 1.5), 4.0, randf_range(-1.5, 1.5)))

func _spawn_debris_piece(node_name: String, shape: Shape3D,
		sphere_radius: float, _unused: float, impulse: Vector3) -> void:
	var src: Node3D = crew.get_node_or_null(node_name) as Node3D
	if src == null: return
	var src_mesh: MeshInstance3D = src as MeshInstance3D
	if src_mesh == null: return
	var world_xform: Transform3D = src.global_transform
	# Build a RigidBody3D with the same mesh + a matching collision shape
	var body := RigidBody3D.new()
	body.mass = 1.5
	body.gravity_scale = 1.0
	body.linear_damp = 1.2
	body.angular_damp = 1.4
	body.continuous_cd = true
	# Visual mesh — duplicate so the original (now invisible inside the
	# hidden crew) is left alone.
	var dup := MeshInstance3D.new()
	dup.mesh = src_mesh.mesh
	dup.material_override = src_mesh.material_override
	dup.cast_shadow = src_mesh.cast_shadow
	body.add_child(dup)
	# Children of the source (visor, LED) preserved by duplicating them.
	for c in src.get_children():
		if c is MeshInstance3D:
			var c_dup := MeshInstance3D.new()
			c_dup.mesh = (c as MeshInstance3D).mesh
			c_dup.material_override = (c as MeshInstance3D).material_override
			c_dup.transform = (c as Node3D).transform
			body.add_child(c_dup)
	# Collision shape — size estimated from mesh AABB.
	var col := CollisionShape3D.new()
	if shape is SphereShape3D:
		(shape as SphereShape3D).radius = sphere_radius
	elif shape is BoxShape3D:
		var aabb: AABB = src_mesh.get_aabb()
		(shape as BoxShape3D).size = aabb.size * 0.95
	col.shape = shape
	body.add_child(col)
	# Place at the source's world transform and add to scene.
	add_child(body)
	body.global_transform = world_xform
	# Initial impulse to fling it.
	body.apply_central_impulse(impulse * body.mass)
	body.angular_velocity = Vector3(randf_range(-6, 6), randf_range(-6, 6), randf_range(-6, 6))

func _ensure_floor_collider() -> void:
	# Hidden flat StaticBody3D at y=0 so RigidBody3D debris has something
	# to settle on. Larger than the hull so debris doesn't fall through
	# at edges.
	var sb := StaticBody3D.new()
	sb.name = "DebrisFloor"
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(40.0, 0.1, 40.0)
	col.shape = box
	sb.add_child(col)
	sb.position = Vector3(0, -0.05, 0)
	add_child(sb)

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

# ---- Gun + projectiles ----

func _build_gun() -> void:
	# Small pistol held in the right hand. Crew faces -Z, so the pistol's
	# barrel extends along -Z (forward). Sized to read as a sidearm from the
	# top-down camera, not a rifle.
	var gun_root := Node3D.new()
	gun_root.name = "Gun"
	gun_root.position = Vector3(0.20, 0.30, -0.18)
	crew.add_child(gun_root)
	_pistol_root = gun_root

	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = Color(0.05, 0.06, 0.08)
	body_mat.metallic = 0.7
	body_mat.roughness = 0.35

	# Slide — short stubby box (the bulk of the pistol when seen top-down).
	var slide := MeshInstance3D.new()
	var smesh := BoxMesh.new()
	smesh.size = Vector3(0.06, 0.06, 0.18)
	slide.mesh = smesh
	slide.material_override = body_mat
	gun_root.add_child(slide)

	# Barrel — tiny cylinder peeking past the slide.
	var barrel := MeshInstance3D.new()
	var bmesh := CylinderMesh.new()
	bmesh.top_radius = 0.022
	bmesh.bottom_radius = 0.022
	bmesh.height = 0.08
	bmesh.radial_segments = 8
	barrel.mesh = bmesh
	barrel.material_override = body_mat
	barrel.rotation = Vector3(PI / 2.0, 0, 0)
	barrel.position = Vector3(0, 0, -0.13)
	gun_root.add_child(barrel)

	# Muzzle marker — projectiles spawn here.
	gun_muzzle = Node3D.new()
	gun_muzzle.position = Vector3(0, 0, -0.18)
	gun_root.add_child(gun_muzzle)

	# Muzzle-flash lamp — bright omni light that flares on each shot, lighting
	# the room briefly. Sits at the barrel tip, normally off.
	muzzle_light = OmniLight3D.new()
	muzzle_light.light_color = Color(1.0, 0.92, 0.72)
	muzzle_light.light_energy = 0.0
	muzzle_light.omni_range = MUZZLE_LIGHT_RANGE
	muzzle_light.omni_attenuation = 1.4
	muzzle_light.shadow_enabled = false
	gun_muzzle.add_child(muzzle_light)

	# Visible flash — a star-burst assembly of cones radiating from the muzzle.
	# Long forward spike (firing direction), shorter perpendicular spikes,
	# small back spike, plus a bright center bulb. All additive + unshaded so
	# they read as light, not geometry.
	muzzle_flash = Node3D.new()
	var fmat := StandardMaterial3D.new()
	fmat.albedo_color = Color(1.0, 0.95, 0.78)
	fmat.emission_enabled = true
	fmat.emission = Color(1.0, 0.95, 0.78)
	fmat.emission_energy_multiplier = 18.0
	fmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fmat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	fmat.cull_mode = BaseMaterial3D.CULL_DISABLED
	# Forward spike (firing direction, -Z) — longest. Cone tip points -Z, base at muzzle.
	_add_flash_spike(muzzle_flash, fmat, 0.07, 0.34, Vector3(-PI / 2.0, 0, 0), Vector3(0, 0, -0.17))
	# Right spike (+X) — medium
	_add_flash_spike(muzzle_flash, fmat, 0.04, 0.16, Vector3(0, 0, -PI / 2.0), Vector3(0.08, 0, 0))
	# Left spike (-X) — medium
	_add_flash_spike(muzzle_flash, fmat, 0.04, 0.16, Vector3(0, 0, PI / 2.0), Vector3(-0.08, 0, 0))
	# Back spike (+Z) — small, asymmetric kick
	_add_flash_spike(muzzle_flash, fmat, 0.035, 0.10, Vector3(PI / 2.0, 0, 0), Vector3(0, 0, 0.05))
	# Central bulb — bright core sphere at the muzzle origin
	var bulb := MeshInstance3D.new()
	var bulb_mesh := SphereMesh.new()
	bulb_mesh.radius = 0.055
	bulb_mesh.height = 0.11
	bulb_mesh.radial_segments = 12
	bulb_mesh.rings = 6
	bulb.mesh = bulb_mesh
	bulb.material_override = fmat
	bulb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	muzzle_flash.add_child(bulb)
	muzzle_flash.visible = false
	gun_muzzle.add_child(muzzle_flash)

	# Set up the audio bus tree: Tinnitus → Master (never ducked), Shot → World
	# (reverb), and World → Master (gets ducked + low-passed by tinnitus level).
	_ensure_audio_buses()

	# Audio — preferred: ElevenLabs gunshot WAV (raw-loaded so it works on
	# first launch without an .import sidecar). Falls back to the CC0 .357
	# OGG, then the .22 WAV, then synth.
	_gunshot_player = AudioStreamPlayer.new()
	var stream: AudioStream = null
	if FileAccess.file_exists("audio/pistol_eleven.wav"):
		stream = _load_wav_raw("audio/pistol_eleven.wav")
		if stream is AudioStreamWAV:
			# Gunshots are one-shot — override the loop_mode the raw loader
			# sets by default (which is right for tinnitus, wrong here).
			(stream as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_DISABLED
	if stream == null:
		for path in ["res://audio/pistol_357.ogg", "res://audio/pistol.wav"]:
			if ResourceLoader.exists(path):
				stream = load(path) as AudioStream
				if stream != null:
					break
	if stream == null:
		stream = _make_gunshot_stream()
	_gunshot_player.stream = stream
	_gunshot_player.max_polyphony = 6
	_gunshot_player.volume_db = -6.0
	_gunshot_player.bus = SHOT_BUS_NAME
	add_child(_gunshot_player)

	# Tinnitus — a sustained looped sine cluster, started silent. _tinnitus_level
	# ramps up per shot and decays over time; volume_db tracks the level.
	_tinnitus_player = AudioStreamPlayer.new()
	_tinnitus_player.stream = _load_tinnitus_stream()
	_tinnitus_player.volume_db = -80.0
	_tinnitus_player.bus = TINNITUS_BUS_NAME  # bypasses the world-ducking bus
	add_child(_tinnitus_player)
	_tinnitus_player.play()

	# Gore death sample — one-shot on the player's pink-mist death.
	if FileAccess.file_exists("audio/gore_death.wav"):
		var gore_stream := _load_wav_raw("audio/gore_death.wav")
		if gore_stream is AudioStreamWAV:
			(gore_stream as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_DISABLED
			_gore_player = AudioStreamPlayer.new()
			_gore_player.stream = gore_stream
			_gore_player.bus = GORE_BUS_NAME
			_gore_player.volume_db = 0.0
			add_child(_gore_player)

	# Leak hiss — pre-load once, instantiated per-leak via AudioStreamPlayer3D
	# nodes that share this stream. Loop already enabled by _load_wav_raw.
	if FileAccess.file_exists("audio/leak_hiss.wav"):
		_leak_audio_stream = _load_wav_raw("audio/leak_hiss.wav")
	# Fire burn loop — same pattern as the leak hiss. Edge-trim the loop
	# region so the wrap point lands in the middle of the steady burn,
	# skipping any silence / transient at the WAV's head and tail.
	if FileAccess.file_exists("audio/fire_loop.wav"):
		_fire_audio_stream = _load_wav_raw("audio/fire_loop.wav")
		if _fire_audio_stream != null:
			var total: int = _wav_sample_count(_fire_audio_stream)
			var trim: int = int(float(total) * FIRE_LOOP_EDGE_TRIM)
			_fire_audio_stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
			_fire_audio_stream.loop_begin = trim
			_fire_audio_stream.loop_end = max(trim + 1, total - trim)
	# Flamethrower loop — looped while trigger held. Loop trimmed to
	# skip the WAV's natural drop-off at the end; first play starts
	# from sample 0 so the initial "WHOOSH" ignition is audible, then
	# loops in the trimmed steady-burn region.
	if FileAccess.file_exists("audio/flamethrower_loop.wav"):
		_flame_audio_stream = _load_wav_raw("audio/flamethrower_loop.wav")
		if _flame_audio_stream != null:
			var total_f: int = _wav_sample_count(_flame_audio_stream)
			_flame_audio_stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
			_flame_audio_stream.loop_begin = int(float(total_f) * FLAME_LOOP_BEGIN_FRAC)
			_flame_audio_stream.loop_end = int(float(total_f) * FLAME_LOOP_END_FRAC)
		# Build persistent player — reused across every trigger so we
		# can fade-out across releases without tearing down the node.
		_flame_audio_player = AudioStreamPlayer.new()
		_flame_audio_player.stream = _flame_audio_stream
		_flame_audio_player.bus = FLAME_BUS_NAME
		_flame_audio_player.volume_db = FLAME_FADE_FLOOR_DB
		add_child(_flame_audio_player)

func _build_flamethrower() -> void:
	# Cylinder backpack on the crew's back + short metal rod extending
	# forward (toward -Z). Swap-visible with the pistol via weapon hotkeys.
	var root := Node3D.new()
	root.name = "Flamethrower"
	root.position = Vector3(0, 0.0, 0)
	crew.add_child(root)
	_flamethrower_root = root
	var metal := StandardMaterial3D.new()
	metal.albedo_color = Color(0.18, 0.18, 0.20)
	metal.metallic = 0.80
	metal.roughness = 0.40
	# Backpack — vertical cylinder behind the crew.
	var back := MeshInstance3D.new()
	var bm := CylinderMesh.new()
	bm.top_radius = 0.16
	bm.bottom_radius = 0.16
	bm.height = 0.55
	bm.radial_segments = 14
	back.mesh = bm
	back.material_override = metal
	back.position = Vector3(0, 0.35, 0.20)  # +Z = behind the crew (faces -Z)
	root.add_child(back)
	# Small pressure-valve emissive dot on the tank top
	var valve_mat := _emissive_material(Color(0.85, 0.40, 0.20))
	var valve := MeshInstance3D.new()
	var vm := SphereMesh.new()
	vm.radius = 0.04
	vm.height = 0.08
	valve.mesh = vm
	valve.material_override = valve_mat
	valve.position = Vector3(0, 0.62, 0.20)
	root.add_child(valve)
	# Short rod (the actual "flamethrower nozzle") — in the right hand,
	# extending forward.
	var rod := MeshInstance3D.new()
	var rm := CylinderMesh.new()
	rm.top_radius = 0.035
	rm.bottom_radius = 0.045
	rm.height = 0.45
	rm.radial_segments = 12
	rod.mesh = rm
	rod.material_override = metal
	rod.rotation = Vector3(PI / 2.0, 0, 0)
	rod.position = Vector3(0.20, 0.30, -0.18)
	root.add_child(rod)
	# Muzzle marker — at the rod tip in the crew's right hand. The flame's
	# base anchors here so the cone visually leaves the nozzle.
	_flame_muzzle = Node3D.new()
	_flame_muzzle.position = Vector3(0.20, 0.30, -0.50)
	root.add_child(_flame_muzzle)
	root.visible = false   # hidden until weapon switch

func _emissive_material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = 1.8
	return mat

func _set_weapon(w: int) -> void:
	if w < 0 or w >= WEAPON_NAMES.size(): return
	if w == _current_weapon: return
	_stop_flame_stream()
	_current_weapon = w
	if _pistol_root: _pistol_root.visible = (w == Weapon.PISTOL)
	if _flamethrower_root: _flamethrower_root.visible = (w == Weapon.FLAMETHROWER)
	GameState.log_message.emit("weapon: %s" % WEAPON_NAMES[w])
	if bottom_panel and bottom_panel.has_method("set_weapon_name"):
		bottom_panel.set_weapon_name(WEAPON_NAMES[w])

func _start_flame_stream() -> void:
	if _flame_stream != null or _flame_muzzle == null: return
	var img := Image.new()
	if img.load("art/textures/vfx/fire_blast.png") != OK: return
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_flame_stream = FlameStreamScript.new()
	_flame_stream.texture = tex
	_flame_stream.pixel_size = 0.014
	# FlameStream._ready positions itself so the flame BASE coincides with
	# the muzzle's origin — no manual offset needed here.
	_flame_muzzle.add_child(_flame_stream)
	_flame_firing = true
	_flame_tick_t = 0.0
	# Clip length on the very first frame so no flash of full-length flame
	# is visible before the per-process update runs.
	_update_flame_visual_length()
	# Audio: fade in from floor → base. Play from sample 0 each trigger
	# pull so the initial "WHOOSH" attack is audible (loop_begin only
	# kicks in on wrap, not first play). If a previous fade-out tween
	# is mid-flight, kill it first so the fade-in takes over cleanly.
	if _flame_audio_player != null:
		if _flame_fade_tween != null and _flame_fade_tween.is_running():
			_flame_fade_tween.kill()
		_flame_audio_player.volume_db = FLAME_FADE_FLOOR_DB
		_flame_audio_player.play()
		_flame_fade_tween = create_tween()
		_flame_fade_tween.tween_property(_flame_audio_player,
			"volume_db", FLAME_BASE_VOLUME_DB, FLAME_FADE_IN_S)

func _stop_flame_stream() -> void:
	_flame_firing = false
	if _flame_stream != null:
		_flame_stream.queue_free()
		_flame_stream = null
	# Audio: fade out from current → floor, then stop the player. Don't
	# tear down the player itself — it's reused on next trigger pull.
	if _flame_audio_player != null and _flame_audio_player.playing:
		if _flame_fade_tween != null and _flame_fade_tween.is_running():
			_flame_fade_tween.kill()
		_flame_fade_tween = create_tween()
		_flame_fade_tween.tween_property(_flame_audio_player,
			"volume_db", FLAME_FADE_FLOOR_DB, FLAME_FADE_OUT_S)
		var player_ref := _flame_audio_player
		_flame_fade_tween.tween_callback(func():
			if is_instance_valid(player_ref):
				player_ref.stop())

const DOOR_FLAME_DMG_PER_SEC := 0.08   # flamethrower destroys a closed door in ~12s

func _update_flame_visual_length() -> void:
	# Per-frame raycast so the visible flame is clipped at walls/doors
	# from frame one. Ray starts at CREW CENTER (always in valid open
	# space) so the cast detects walls even when the player is flush
	# against them and the muzzle is inside the wall geometry.
	if not _flame_firing: return
	if _flame_muzzle == null or _flame_stream == null: return
	if not _flame_stream.has_method("set_length"): return
	var muzzle: Vector3 = _flame_muzzle.global_position
	var fwd: Vector3 = -_flame_muzzle.global_transform.basis.z
	var ray_from: Vector3 = crew.global_position + Vector3(0, 0.30, 0)
	var ray_to: Vector3 = muzzle + fwd * FLAMETHROWER_RANGE
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(ray_from, ray_to)
	q.exclude = [crew.get_rid()]
	q.collide_with_areas = false
	q.collide_with_bodies = true
	q.hit_from_inside = true
	var hit: Dictionary = space.intersect_ray(q)
	var dist: float = FLAMETHROWER_RANGE
	if not hit.is_empty():
		# Project the hit onto the flame's FORWARD axis from the muzzle.
		# If the projection is non-positive the wall is at or behind the
		# muzzle (player pressed against it) — the flame can't extend at
		# all, so hide it entirely. This was the source of the leftover
		# muzzle-nub clipping through walls.
		var proj: float = (hit["position"] - muzzle).dot(fwd)
		if proj <= 0.02:
			_flame_stream.visible = false
			return
		dist = proj
	_flame_stream.visible = true
	_flame_stream.set_length(dist)

func _tick_flame(delta: float) -> void:
	if not _flame_firing:
		_has_last_torch_cell = false
		return
	if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_stop_flame_stream()
		_has_last_torch_cell = false
		return
	# Between flame ticks, re-mark the cell from the most recent tick
	# as "touched this frame" so the per-frame decay pass doesn't undo
	# the accumulator while we wait for the next tick.
	if _has_last_torch_cell:
		_torch_touched_this_frame[_last_torch_cell_key] = true
	_flame_tick_t += delta
	if _flame_tick_t < FLAME_TICK_S: return
	_flame_tick_t = 0.0
	if _flame_muzzle == null: return
	# Cast a ray forward from the muzzle. Walls and closed doors block the
	# flame; we ignite the room the flame is BURNING IN, not anything past
	# the blockage. If the ray hits a door we also damage it (the flame
	# torches the slab).
	var origin: Vector3 = _flame_muzzle.global_position
	var fwd: Vector3 = -_flame_muzzle.global_transform.basis.z
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	# Start the ray at the CREW (always in open space) to avoid
	# intersect_ray's "no hit if origin is inside a body" behavior when
	# the player is flush against a wall.
	var ray_from: Vector3 = crew.global_position + Vector3(0, 0.30, 0)
	var ray_to: Vector3 = origin + fwd * FLAMETHROWER_RANGE
	var q := PhysicsRayQueryParameters3D.create(ray_from, ray_to)
	q.exclude = [crew.get_rid()]
	q.collide_with_areas = false
	q.collide_with_bodies = true
	q.hit_from_inside = true
	var hit: Dictionary = space.intersect_ray(q)
	var endpoint: Vector3
	var blocked: bool = false
	if hit.is_empty():
		endpoint = origin + fwd * FLAMETHROWER_RANGE
	else:
		endpoint = hit["position"]
		blocked = true
		var collider = hit.get("collider", null)
		if collider != null and collider.has_meta("door_idx"):
			# Hit a door slab — torch it. The flame still ignites the room
			# on the player's side; the door takes damage.
			var didx: int = int(collider.get_meta("door_idx"))
			ship.damage_door(didx, DOOR_FLAME_DMG_PER_SEC * FLAME_TICK_S)
	# Ignite the room the flame is *burning in*. If blocked, step back a
	# touch from the impact point so room_at_world_pos lands solidly on
	# the player's side of the wall/door.
	var ignite_pos: Vector3 = endpoint
	if blocked:
		ignite_pos = endpoint - fwd * 0.20
	ignite_pos.y = 0.05
	var room: Dictionary = ship.room_at_world_pos(ignite_pos)
	var rid: String = room.get("id", "")
	if rid == "": return
	# Torch accumulator. Quantize the impact point to a TORCH_GRID_SIZE
	# cell and add this tick's dt. When the cell's accumulated torch
	# time crosses TORCH_TO_IGNITE_S (~2s), spawn a fresh fire at the
	# cell's center. Many cells in the same room can accumulate in
	# parallel → many fires per room.
	var key: Vector3i = _torch_cell_key(ignite_pos)
	# Skip cells that already have a live fire (don't burn through the
	# threshold repeatedly while the fire's still burning there).
	if not _cell_has_fire(key):
		var prev: float = float(_torch_charge.get(key, 0.0))
		var now: float = prev + FLAME_TICK_S
		_torch_charge[key] = now
		if prev < TORCH_TO_IGNITE_S and now >= TORCH_TO_IGNITE_S:
			_torch_charge.erase(key)
			var spawn_pos: Vector3 = _torch_cell_world(key)
			_spawn_fire(spawn_pos, rid, 0.18, true)
	# Mark cell as "touched this frame" so the decay pass skips it.
	# Also cache the key so frames BETWEEN flame ticks keep marking it
	# (otherwise decay eats the accumulator faster than ticks add).
	_torch_touched_this_frame[key] = true
	_last_torch_cell_key = key
	_has_last_torch_cell = true
	# Beam damage — anything in the path between the crew and the
	# stop point (wall/door endpoint) takes per-tick flame damage.
	# Future intruders/destructibles slot in here; crew is excluded.
	_apply_beam_damage(ray_from, endpoint)

const FLAME_BEAM_DAMAGE_PER_S := 0.45    # crew/intruder HP/sec while in beam
const FLAME_BEAM_RADIUS := 0.30          # beam capsule radius for the shape query

func _apply_beam_damage(beam_start: Vector3, beam_end: Vector3) -> void:
	# Find every body intersecting the flame's path (origin → stop
	# point), filter out crew (the shooter) and door/wall statics,
	# and damage anything that knows how to take fire damage.
	# Doors are damaged via the main raycast already — skip here.
	if crew == null: return
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	if space == null: return
	var midpoint: Vector3 = (beam_start + beam_end) * 0.5
	var beam_vec: Vector3 = beam_end - beam_start
	var beam_len: float = max(0.05, beam_vec.length())
	var beam_dir: Vector3 = beam_vec / beam_len
	var capsule := CapsuleShape3D.new()
	capsule.radius = FLAME_BEAM_RADIUS
	capsule.height = beam_len + capsule.radius * 2.0
	# CapsuleShape3D's height axis is +Y in local space — build a basis
	# whose +Y aligns with the beam direction.
	var up_ref: Vector3 = Vector3.UP if abs(beam_dir.dot(Vector3.UP)) < 0.95 \
		else Vector3.FORWARD
	var x: Vector3 = up_ref.cross(beam_dir).normalized()
	var z: Vector3 = beam_dir.cross(x).normalized()
	var basis := Basis(x, beam_dir, z)
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = capsule
	q.transform = Transform3D(basis, midpoint)
	q.collide_with_bodies = true
	q.collide_with_areas = false
	q.exclude = [crew.get_rid()]
	var hits: Array = space.intersect_shape(q, 16)
	for hit in hits:
		var collider = hit.get("collider", null)
		if collider == null: continue
		# Door slabs take damage through the main raycast path so they
		# erode predictably at the exact impact point — skip here so
		# we don't double-damage.
		if collider.has_meta("door_idx"): continue
		# Anything that knows how to take flame damage gets it. Future
		# intruders/destructibles implement this signature.
		if collider.has_method("take_flame_damage"):
			collider.take_flame_damage(FLAME_BEAM_DAMAGE_PER_S * FLAME_TICK_S)
		elif collider.is_in_group("burnable") and collider.has_method("take_damage"):
			collider.take_damage(FLAME_BEAM_DAMAGE_PER_S * FLAME_TICK_S, "burn")

func _tick_smoke_damage(delta: float) -> void:
	if _is_dead: return
	if ship == null: return
	var room: Dictionary = ship.room_at_world_pos(crew.position)
	var rid: String = room.get("id", "")
	if rid == "": return
	var smoke: float = ShipState.get_room_smoke(rid)
	# Below threshold: smoke fills the room with menace but won't kill — gives
	# the player time to react, close doors, or move before damage starts.
	if smoke <= ShipState.SMOKE_DAMAGE_THRESHOLD: return
	var excess: float = smoke - ShipState.SMOKE_DAMAGE_THRESHOLD
	damage_crew(ShipState.SMOKE_DAMAGE_RATE * excess * delta, "burn")

const FIRE_PIXEL_SIZE_MIN := 0.0008  # ignition flicker — ~0.2m patch
const FIRE_PIXEL_SIZE_MAX := 0.0034  # fully engulfed — ~0.9m patch (was ~4m)

const EQUIPMENT_HIT_RADIUS := 0.7   # m — direct hit must land within this of equipment

# ---- Multi-fire helpers ----

func _torch_cell_key(p: Vector3) -> Vector3i:
	return Vector3i(
		int(round(p.x / TORCH_GRID_SIZE)),
		0,
		int(round(p.z / TORCH_GRID_SIZE)))

func _torch_cell_world(k: Vector3i) -> Vector3:
	return Vector3(float(k.x) * TORCH_GRID_SIZE, 0.05,
		float(k.z) * TORCH_GRID_SIZE)

func _fires_in_room(rid: String) -> Array:
	var out: Array = []
	for f in _fires:
		if f["room_id"] == rid:
			out.append(f)
	return out

func _max_intensity_in_room(rid: String) -> float:
	var m: float = 0.0
	for f in _fires:
		if f["room_id"] == rid:
			m = max(m, float(f["intensity"]))
	return m

func _cell_has_fire(key: Vector3i) -> bool:
	for f in _fires:
		if f["cell_key"] == key: return true
	return false

func _sync_room_fire(rid: String) -> void:
	# Mirror room_fire scalar from per-fire max so existing listeners
	# (voice triggers, smoke avg display, damage code) keep seeing a
	# correct room-level intensity. Direct dict write — no emit, to
	# avoid feeding back into _on_room_fire_changed.
	if ShipState == null: return
	ShipState.room_fire[rid] = _max_intensity_in_room(rid)

func _tick_torch_decay(_delta: float) -> void:
	# Cells that weren't torched this frame leak their accumulated
	# charge so brief glancing hits don't permanently bank progress
	# toward ignition. Cells torched this frame retain their value.
	for key in _torch_charge.keys():
		if _torch_touched_this_frame.has(key): continue
		var cur: float = float(_torch_charge[key])
		var next: float = cur - TORCH_DECAY_PER_S * _delta
		if next <= 0.0:
			_torch_charge.erase(key)
		else:
			_torch_charge[key] = next
	_torch_touched_this_frame.clear()

func _spawn_fire(world_pos: Vector3, room_id_hint: String = "",
		initial_intensity: float = 0.15,
		snap_to_equipment: bool = false) -> Dictionary:
	# Spawn a NEW fire at world_pos. Many fires can exist in the same
	# room. Returns the fire dict (empty if spawn failed).
	if ship == null: return {}
	var rid: String = room_id_hint
	if rid == "":
		rid = ship.room_at_world_pos(world_pos).get("id", "")
	if rid == "": return {}
	# Cap per-room so a single area can't bloat with thousands of fires.
	if _fires_in_room(rid).size() >= FIRES_PER_ROOM_CAP: return {}
	# Snap onto nearby equipment ONLY for direct flame hits — spread
	# fires and torch-spawned fires stay at the impact point.
	var anchor: Vector3 = world_pos
	if snap_to_equipment:
		var eq: Vector3 = ship.nearest_equipment(rid, world_pos)
		if eq != Vector3.ZERO:
			var dx: float = eq.x - world_pos.x
			var dz: float = eq.z - world_pos.z
			if dx * dx + dz * dz <= EQUIPMENT_HIT_RADIUS * EQUIPMENT_HIT_RADIUS:
				anchor = eq
	var cell_key: Vector3i = _torch_cell_key(anchor)
	# Don't double-spawn in a cell that already has a fire.
	if _cell_has_fire(cell_key): return {}
	var fs: Sprite3D = FireSurfaceScript.new()
	fs.pixel_size = FIRE_PIXEL_SIZE_MIN
	fs.position = Vector3(anchor.x, 0.06, anchor.z)
	var deck_root: Node3D = ship.deck_root_for_room(rid) if ship else null
	if deck_root != null:
		deck_root.add_child(fs)
	else:
		add_child(fs)
	# Build the fire dict + audio child.
	var fire := {
		"id": _next_fire_id,
		"pos": Vector3(anchor.x, 0.06, anchor.z),
		"room_id": rid,
		"fs": fs,
		"intensity": clampf(initial_intensity, 0.05, 1.0),
		"alive_t": 0.0,
		"spread_cd_t": FIRE_SPREAD_COOLDOWN,
		"cell_key": cell_key,
	}
	_next_fire_id += 1
	_fires.append(fire)
	# Per-fire smoke source keyed by fire id, NOT room (multi-source).
	SmokeGrid.register_fire(fire["id"], fire["pos"], rid)
	# Looping 3D burn audio per fire — parented to fs so it auto-frees
	# when fs.queue_free's itself after the outro.
	if _fire_audio_stream != null:
		var audio := AudioStreamPlayer3D.new()
		audio.stream = _fire_audio_stream
		audio.unit_size = 3.5
		audio.max_distance = 30.0
		audio.volume_db = FIRE_FADE_FLOOR_DB
		audio.attenuation_filter_cutoff_hz = 20000.0
		audio.bus = FIRE_BUS_NAME
		fs.add_child(audio)
		audio.play()
		audio.set_meta("fading", true)
		var tween := create_tween()
		tween.tween_property(audio, "volume_db", FIRE_BASE_VOLUME_DB,
			FIRE_FADE_IN_S)
		tween.tween_callback(func():
			if is_instance_valid(audio):
				audio.set_meta("fading", false))
		fs.set_meta("burn_audio", audio)
	# Sync ShipState's per-room scalar.
	_sync_room_fire(rid)
	return fire

func _extinguish_fire(fire: Dictionary) -> void:
	# Trigger outro on the FireSurface (self-frees after die-down anim),
	# fade the burn audio, deregister from SmokeGrid, drop from the list.
	var fs = fire.get("fs", null)
	if fs != null and is_instance_valid(fs):
		if fs.has_method("start_outro"):
			fs.start_outro()
		var audio = fs.get_meta("burn_audio", null)
		if audio != null and is_instance_valid(audio):
			var tween := create_tween()
			tween.tween_property(audio, "volume_db",
				FIRE_FADE_FLOOR_DB, FIRE_FADE_OUT_S)
	SmokeGrid.unregister_fire(fire["id"])
	_fires.erase(fire)
	_sync_room_fire(fire["room_id"])

func _extinguish_all_in_room(rid: String) -> void:
	# Snapshot first — _extinguish_fire mutates _fires.
	var to_kill: Array = _fires_in_room(rid)
	for f in to_kill:
		_extinguish_fire(f)

func _spread_source_world_pos(room_id: String) -> Vector3:
	# For a room igniting via spread, return the world position of the
	# open doorway connecting it to its hottest burning neighbor. That's
	# the spot the heat poured in through, so equipment near that door
	# is what catches first. Falls back to room center if no qualifying
	# neighbor exists.
	if ship == null: return Vector3.ZERO
	var graph: Dictionary = ship.room_graph
	var doors: Array = ship.doors
	var best_door_pos: Vector3 = ship.room_center(room_id)
	var best_neighbor_fire: float = -1.0
	for edge in graph.get(room_id, []):
		var to_id: String = edge.get("to", "")
		var didx: int = edge.get("door", -1)
		if didx < 0 or didx >= doors.size(): continue
		if float(doors[didx].get("openness", 0.0)) < 0.10: continue
		var nf: float = ShipState.get_room_fire(to_id)
		if nf > best_neighbor_fire:
			best_neighbor_fire = nf
			best_door_pos = ship.door_world_pos(didx)
	return best_door_pos

func _refresh_smoke_source(room_id: String) -> void:
	if not _smoke_volumes.has(room_id): return
	var fv = _smoke_volumes[room_id]
	if not is_instance_valid(fv): return
	var sm: ShaderMaterial = (fv as FogVolume).material as ShaderMaterial
	if sm == null: return
	_apply_smoke_sources(sm, room_id)

func _apply_smoke_sources(sm: ShaderMaterial, room_id: String) -> void:
	# Pack the room's current sources into the shader's uniform arrays.
	# Each source is [entry_position, weight, path_offset]. Unused slots
	# zero out (weight 0 is skipped by the shader).
	var sources: Array = _compute_smoke_sources(room_id)
	var positions: PackedVector3Array = PackedVector3Array()
	var weights: PackedFloat32Array = PackedFloat32Array()
	var offsets: PackedFloat32Array = PackedFloat32Array()
	positions.resize(MAX_SMOKE_SOURCES)
	weights.resize(MAX_SMOKE_SOURCES)
	offsets.resize(MAX_SMOKE_SOURCES)
	for i in range(MAX_SMOKE_SOURCES):
		if i < sources.size():
			positions[i] = sources[i][0]
			weights[i] = sources[i][1]
			offsets[i] = float(sources[i][2])
		else:
			positions[i] = Vector3.ZERO
			weights[i] = 0.0
			offsets[i] = 0.0
	sm.set_shader_parameter("source_count", min(sources.size(), MAX_SMOKE_SOURCES))
	sm.set_shader_parameter("source_positions", positions)
	sm.set_shader_parameter("source_weights", weights)
	sm.set_shader_parameter("source_path_offsets", offsets)

const MAX_SMOKE_SOURCES := 4
# Source radius constants used both by the shader and by the spatial
# concentration estimate below. Must stay in sync with the shader.
const SMOKE_SOURCE_RADIUS_MIN := 1.2
const SMOKE_SOURCE_RADIUS_MAX := 7.5

func _bfs_fire_paths(fire_room_id: String, fire_pos: Vector3) -> Dictionary:
	# BFS from a single fire through OPEN doors only. Returns
	# room_id -> [entry_pos: Vector3, path_length: float] where
	# entry_pos is where smoke enters that room (the fire itself for
	# the fire's own room, otherwise the door it came through) and
	# path_length is total distance the smoke traveled from the fire
	# to reach that entry point. The shader uses path_length as a
	# distance offset so all rooms render as ONE radial cloud from
	# the original fire.
	var result: Dictionary = {}
	if ship == null: return result
	result[fire_room_id] = [fire_pos, 0.0]
	var graph: Dictionary = ship.room_graph
	var doors: Array = ship.doors
	var queue: Array = [fire_room_id]
	while not queue.is_empty():
		var cur: String = queue.pop_front()
		var cur_entry: Vector3 = result[cur][0]
		var cur_len: float = result[cur][1]
		for edge in graph.get(cur, []):
			var nb: String = edge.get("to", "")
			var didx: int = edge.get("door", -1)
			if nb == "" or didx < 0 or didx >= doors.size(): continue
			if float(doors[didx].get("openness", 0.0)) < 0.10: continue
			if result.has(nb): continue   # BFS — first reach is shortest
			var dp: Vector3 = ship.door_world_pos(didx)
			if dp == Vector3.ZERO: continue
			# Path leg through `cur`: from where smoke entered `cur` to
			# the door it exits through.
			var leg: float = (Vector2(cur_entry.x, cur_entry.z) - Vector2(dp.x, dp.z)).length()
			result[nb] = [Vector3(dp.x, 0.06, dp.z), cur_len + leg]
			queue.push_back(nb)
	return result

func _compute_smoke_sources(room_id: String) -> Array:
	# Returns [position, weight, path_offset] triples — ONE entry per
	# FIRE that currently reaches this room through open doors. If a
	# room has trapped smoke (no live fire path reaches it but its
	# simulated room_smoke > 0), falls back to the last-known entry
	# data so the cloud stays anchored to where it came in from.
	#
	# Visual identity: each fire is a single continuous radial cloud
	# from its world position; rooms render slices of that cloud where
	# the routed distance (path_offset + sample-to-entry) is within
	# the fire's reach. No new "sources" spawn at doors — the doorway
	# is just where the SAME cloud crosses into the next room.
	var sources: Array = []
	if ship == null: return sources
	# Walk every active fire and BFS its reachable rooms.
	for fire in _fires:
		var fs = fire.get("fs", null)
		if fs == null or not is_instance_valid(fs): continue
		var fire_room: String = fire["room_id"]
		var fire_pos: Vector3 = fire["pos"]
		var paths: Dictionary = _bfs_fire_paths(fire_room, fire_pos)
		if not paths.has(room_id): continue
		var entry_pos: Vector3 = paths[room_id][0]
		var path_len: float = paths[room_id][1]
		var intensity: float = float(fire["intensity"])
		if intensity <= 0.0: intensity = 0.6   # outro fade
		sources.append([entry_pos, intensity, path_len])
		# Remember this entry as the room's "last seen" anchor — used
		# below if all fire paths collapse and trapped smoke remains.
		_smoke_source_cache[room_id] = [entry_pos, path_len]
	# Trapped smoke (door closed, fires extinguished) is now rendered
	# as the uniform base_fill in the shader, driven by room_smoke. No
	# phantom radial source needed — the room's "container" simply
	# shows its accumulated smoke as a haze. When a new fire ignites
	# later, its source adds on top of the haze without a jump.
	# Cap to MAX, keep the strongest weights.
	if sources.size() > MAX_SMOKE_SOURCES:
		sources.sort_custom(func(a, b): return a[1] > b[1])
		sources = sources.slice(0, MAX_SMOKE_SOURCES)
	return sources

func _update_fire_visual(fire: Dictionary) -> void:
	var fs = fire.get("fs", null)
	if fs == null or not is_instance_valid(fs): return
	var t: float = clampf(fire["intensity"], 0.0, 1.0)
	fs.pixel_size = lerp(FIRE_PIXEL_SIZE_MIN, FIRE_PIXEL_SIZE_MAX, t)
	if fs.has_method("set_intensity"):
		fs.set_intensity(t)

func _tick_fires(delta: float) -> void:
	# Per-fire intensity tick — fires grow if their room has O2, shrink
	# (and eventually die) when starved. Once big enough they roll a
	# chance to spawn a child fire in an adjacent quantized cell of the
	# same room (intra-room spread). Inter-room spread still lives in
	# ShipState's heat-accumulator + room_fire_changed signal.
	if ShipState == null: return
	# Iterate over a snapshot so extinguish-during-loop is safe.
	var snapshot: Array = _fires.duplicate()
	for fire in snapshot:
		var rid: String = fire["room_id"]
		var o2: float = float(ShipState.room_o2.get(rid, 1.0))
		if o2 < FIRE_STARVE_O2:
			fire["intensity"] = max(0.0, fire["intensity"] - FIRE_STARVE_RATE * delta)
			if fire["intensity"] <= 0.0:
				_extinguish_fire(fire)
				continue
		else:
			fire["intensity"] = min(1.0,
				fire["intensity"] + FIRE_GROW_RATE * o2 * delta)
		fire["alive_t"] += delta
		fire["spread_cd_t"] = max(0.0, fire["spread_cd_t"] - delta)
		if fire["intensity"] >= FIRE_SPREAD_INTENSITY \
				and fire["spread_cd_t"] <= 0.0:
			_try_spread_fire(fire)
		_update_fire_visual(fire)
		_sync_room_fire(rid)

func _try_spread_fire(parent_fire: Dictionary) -> void:
	# Spawn a child fire in a random adjacent quantized cell within the
	# SAME room. Skip cells that already have a fire or fall outside the
	# room. Sets cooldown so this parent doesn't spam children.
	parent_fire["spread_cd_t"] = FIRE_SPREAD_COOLDOWN
	if ship == null: return
	var origin_key: Vector3i = parent_fire["cell_key"]
	# Build candidate offsets (3x3 ring excluding center).
	var candidates: Array = []
	for dx in range(-FIRE_SPREAD_CELL_RADIUS, FIRE_SPREAD_CELL_RADIUS + 1):
		for dz in range(-FIRE_SPREAD_CELL_RADIUS, FIRE_SPREAD_CELL_RADIUS + 1):
			if dx == 0 and dz == 0: continue
			candidates.append(Vector3i(dx, 0, dz))
	candidates.shuffle()
	for offset in candidates:
		var k: Vector3i = origin_key + offset
		if _cell_has_fire(k): continue
		var world := _torch_cell_world(k)
		var cell_room: String = ship.room_at_world_pos(world).get("id", "")
		if cell_room == "" or cell_room != parent_fire["room_id"]: continue
		var child := _spawn_fire(world, cell_room,
			parent_fire["intensity"] * 0.5, false)
		if not child.is_empty(): return  # one child per attempt

func _on_room_fire_changed(room_id: String, value: float) -> void:
	# VFX lifecycle is owned by Combat now (spawn_fire / extinguish_fire),
	# NOT by this signal. We still listen to handle the two external
	# cases:
	#   value == 0 with fires present  → external clear (ShipState O2
	#       starvation wipe, scripted extinguish). Kill all room fires.
	#   value  > 0 with NO fires here  → external ignition (ShipState's
	#       inter-room heat spread). Spawn at the doorway.
	# Combat's own writes via _sync_room_fire bypass this signal (they
	# write the dict directly without emit), so there's no feedback.
	if value <= 0.0:
		if not _fires_in_room(room_id).is_empty():
			_extinguish_all_in_room(room_id)
		return
	if _fires_in_room(room_id).is_empty():
		var ignite_pos: Vector3 = Vector3.ZERO
		var direct_hit: bool = false
		if _pending_fire_impact.has(room_id):
			ignite_pos = _pending_fire_impact[room_id]
			_pending_fire_impact.erase(room_id)
			direct_hit = true
		else:
			ignite_pos = _spread_source_world_pos(room_id)
		if ignite_pos != Vector3.ZERO:
			_spawn_fire(ignite_pos, room_id, value, direct_hit)

func _on_room_smoke_changed(_room_id: String, _value: float) -> void:
	# SmokeGrid owns smoke rendering. Handler kept only because the
	# connection in _ready() still expects a Callable.
	pass

const ROOM_SMOKE_SHADER = preload("res://shaders/room_smoke.gdshader")
const SMOKE_VOLUME_SIZE := Vector3(4.5, 2.5, 4.5)  # room footprint MINUS wall thickness on each side
const SMOKE_VOLUME_Y := 1.20                        # vertical center of room volume
const SMOKE_DENSITY_MAX := 8.0                      # density at room_smoke=1.0

func _ensure_smoke_volume(room_id: String) -> void:
	if _smoke_volumes.has(room_id) and is_instance_valid(_smoke_volumes[room_id]):
		return
	if ship == null: return
	var center: Vector3 = ship.room_center(room_id)
	if center == Vector3.ZERO: return
	# FogVolume sized to the room. Renders into Godot's volumetric-fog
	# pass — the room's firelight will illuminate the smoke from within,
	# and the SDF-based edge fade in the shader gives soft boundaries
	# instead of a hard cube edge.
	var fv := FogVolume.new()
	fv.shape = RenderingServer.FOG_VOLUME_SHAPE_BOX
	fv.size = SMOKE_VOLUME_SIZE
	fv.position = Vector3(center.x, SMOKE_VOLUME_Y, center.z)
	var sm := ShaderMaterial.new()
	sm.shader = ROOM_SMOKE_SHADER
	sm.set_shader_parameter("density_scale", 0.0)
	sm.set_shader_parameter("fill_amount", 0.0)
	_apply_smoke_sources(sm, room_id)
	sm.set_shader_parameter("albedo", Color(0.08, 0.08, 0.09, 1.0))
	sm.set_shader_parameter("edge_fade", 0.7)
	sm.set_shader_parameter("scroll_speed", 0.10)
	# Lower swirl_amount keeps more uniform density inside the volume so
	# you SEE smoke filling the room (noise just shapes the texture);
	# higher value would let the noise punch big holes through the cloud.
	sm.set_shader_parameter("swirl_amount", 0.45)
	fv.material = sm
	# Parent under the owning deck so smoke is hidden when the player
	# is on a different deck (FogVolume visibility follows ancestor
	# visible state).
	var deck_root: Node3D = ship.deck_root_for_room(room_id)
	if deck_root != null:
		deck_root.add_child(fv)
	else:
		add_child(fv)
	_smoke_volumes[room_id] = fv

func _update_smoke_volume(room_id: String, smoke: float) -> void:
	var sv = _smoke_volumes.get(room_id, null)
	if sv == null or not is_instance_valid(sv): return
	var fv: FogVolume = sv
	var sm: ShaderMaterial = fv.material as ShaderMaterial
	if sm == null: return
	# Drive density (overall visibility) AND fill_amount (how far the
	# cloud has spread from its source) from the simulated smoke value.
	# - density_scale uses pow(t, 0.4) for a strong early visibility ramp.
	# - fill_amount uses pow(t, 0.7) for a slower spatial growth so a
	#   small fire reads as a localized puff before flooding the room.
	var t: float = clampf(smoke, 0.0, 1.0)
	sm.set_shader_parameter("density_scale", SMOKE_DENSITY_MAX * pow(t, 0.4))
	sm.set_shader_parameter("fill_amount", pow(t, 0.7))
	# Refresh the active sources every tick — handles doors opening /
	# closing, fire spreading, neighbors becoming smokier or clearing.
	_apply_smoke_sources(sm, room_id)

func _ensure_audio_buses() -> void:
	# Tinnitus bus — straight to Master, no effects, never ducked.
	if AudioServer.get_bus_index(TINNITUS_BUS_NAME) == -1:
		var t_idx: int = AudioServer.bus_count
		AudioServer.add_bus(t_idx)
		AudioServer.set_bus_name(t_idx, TINNITUS_BUS_NAME)
		AudioServer.set_bus_send(t_idx, "Master")

	# Helmet radio — suit comms, dry. Bypasses World, always clear.
	if AudioServer.get_bus_index(HELMET_BUS_NAME) == -1:
		var h_idx: int = AudioServer.bus_count
		AudioServer.add_bus(h_idx)
		AudioServer.set_bus_name(h_idx, HELMET_BUS_NAME)
		AudioServer.set_bus_send(h_idx, "Master")

	# Brain voices — intrusive psychic. Bypasses World; tinnitus doesn't gate
	# what's already inside your head.
	if AudioServer.get_bus_index(BRAIN_BUS_NAME) == -1:
		var b_idx: int = AudioServer.bus_count
		AudioServer.add_bus(b_idx)
		AudioServer.set_bus_name(b_idx, BRAIN_BUS_NAME)
		AudioServer.set_bus_send(b_idx, "Master")

	# World bus — everything that should get ducked + muffled.
	if AudioServer.get_bus_index(WORLD_BUS_NAME) == -1:
		var w_idx: int = AudioServer.bus_count
		AudioServer.add_bus(w_idx)
		AudioServer.set_bus_name(w_idx, WORLD_BUS_NAME)
		AudioServer.set_bus_send(w_idx, "Master")
		_world_lpf = AudioEffectLowPassFilter.new()
		_world_lpf.cutoff_hz = WORLD_LPF_INTERIOR_HZ
		_world_lpf.resonance = 0.5
		AudioServer.add_bus_effect(w_idx, _world_lpf)
	else:
		var w_idx2: int = AudioServer.get_bus_index(WORLD_BUS_NAME)
		var existing: AudioEffect = AudioServer.get_bus_effect(w_idx2, 0)
		if existing is AudioEffectLowPassFilter:
			_world_lpf = existing

	# Shot bus — EQ (bass-heavy chaos shaping) → reverb → World.
	if AudioServer.get_bus_index(SHOT_BUS_NAME) == -1:
		var s_idx: int = AudioServer.bus_count
		AudioServer.add_bus(s_idx)
		AudioServer.set_bus_name(s_idx, SHOT_BUS_NAME)
		AudioServer.set_bus_send(s_idx, WORLD_BUS_NAME)
		# EQ10 — push the sub-bass hard (31 / 62 Hz) for the real thump that
		# you FEEL on monitors. Leave the 125 Hz region only lightly lifted —
		# that's where the previous "boxy" character lived. Mids and highs
		# stay neutral; the .22's natural crack provides its own top end.
		# EQ10 band centers (Godot): ~31 / 62 / 125 / 250 / 500 / 1k / 2k / 4k / 8k / 16k Hz.
		_shot_eq = AudioEffectEQ10.new()
		_shot_eq.set_band_gain_db(0, 14.0)   # 31 Hz   — deep sub, "felt" thump
		_shot_eq.set_band_gain_db(1, 10.0)   # 62 Hz   — kick punch
		_shot_eq.set_band_gain_db(2, 2.0)    # 125 Hz  — light body (no boxiness)
		_shot_eq.set_band_gain_db(3, 0.0)    # 250 Hz
		_shot_eq.set_band_gain_db(4, 0.0)    # 500 Hz
		_shot_eq.set_band_gain_db(5, 0.0)    # 1 kHz
		_shot_eq.set_band_gain_db(6, 0.0)    # 2 kHz
		_shot_eq.set_band_gain_db(7, 0.0)    # 4 kHz
		_shot_eq.set_band_gain_db(8, 0.0)    # 8 kHz
		_shot_eq.set_band_gain_db(9, 0.0)    # 16 kHz
		AudioServer.add_bus_effect(s_idx, _shot_eq)
		# Reverb after EQ so the boosted low-end gets reflected too.
		# Corridor / small bay — short tail, snappy reflections, lots of damping
		# so the high-frequency ring of the .22 doesn't read as a giant hall.
		_shot_reverb = AudioEffectReverb.new()
		_shot_reverb.room_size = 0.42
		_shot_reverb.damping = 0.72
		_shot_reverb.spread = 0.65
		_shot_reverb.hipass = 0.20
		_shot_reverb.predelay_msec = 8.0
		_shot_reverb.wet = SHOT_REVERB_WET_INTERIOR
		_shot_reverb.dry = 0.95
		AudioServer.add_bus_effect(s_idx, _shot_reverb)
	else:
		var s_idx2: int = AudioServer.get_bus_index(SHOT_BUS_NAME)
		var eff0: AudioEffect = AudioServer.get_bus_effect(s_idx2, 0)
		var eff1: AudioEffect = AudioServer.get_bus_effect(s_idx2, 1)
		if eff0 is AudioEffectEQ10: _shot_eq = eff0
		if eff1 is AudioEffectReverb: _shot_reverb = eff1
		elif eff0 is AudioEffectReverb: _shot_reverb = eff0

	# Music bus — routes straight to Master (no World ducking; music is
	# meta and shouldn't dip from in-world events).
	if AudioServer.get_bus_index(MUSIC_BUS_NAME) == -1:
		var m_idx: int = AudioServer.bus_count
		AudioServer.add_bus(m_idx)
		AudioServer.set_bus_name(m_idx, MUSIC_BUS_NAME)
		AudioServer.set_bus_send(m_idx, "Master")
	# Fire SFX — routes through World so fires duck along with everything
	# else when a louder source dominates.
	if AudioServer.get_bus_index(FIRE_BUS_NAME) == -1:
		var f_idx: int = AudioServer.bus_count
		AudioServer.add_bus(f_idx)
		AudioServer.set_bus_name(f_idx, FIRE_BUS_NAME)
		AudioServer.set_bus_send(f_idx, WORLD_BUS_NAME)
	# Leak SFX — same routing.
	if AudioServer.get_bus_index(LEAK_BUS_NAME) == -1:
		var l_idx: int = AudioServer.bus_count
		AudioServer.add_bus(l_idx)
		AudioServer.set_bus_name(l_idx, LEAK_BUS_NAME)
		AudioServer.set_bus_send(l_idx, WORLD_BUS_NAME)
	# Gore SFX — straight to Master (bypass duck so the death hit lands).
	if AudioServer.get_bus_index(GORE_BUS_NAME) == -1:
		var g_idx: int = AudioServer.bus_count
		AudioServer.add_bus(g_idx)
		AudioServer.set_bus_name(g_idx, GORE_BUS_NAME)
		AudioServer.set_bus_send(g_idx, "Master")
	# Flame SFX — player's flamethrower loop. Routes through World so
	# the loud burning sound ducks alongside everything else.
	if AudioServer.get_bus_index(FLAME_BUS_NAME) == -1:
		var fl_idx: int = AudioServer.bus_count
		AudioServer.add_bus(fl_idx)
		AudioServer.set_bus_name(fl_idx, FLAME_BUS_NAME)
		AudioServer.set_bus_send(fl_idx, WORLD_BUS_NAME)

	# User-tuned default bus volumes (F9 mixer → P print, 2026-06-03).
	# Buses not listed default to 0 dB. These are baked-in starting
	# values — re-tune live with F9 and re-bake from the next print.
	const BAKED_VOLUMES := {
		BRAIN_BUS_NAME: 6.5,
		SHOT_BUS_NAME: -3.0,
		FIRE_BUS_NAME: 20.0,
		FLAME_BUS_NAME: -3.0,
		HELMET_BUS_NAME: 6.0,
	}
	for bus_name in BAKED_VOLUMES.keys():
		var b_idx: int = AudioServer.get_bus_index(bus_name)
		if b_idx != -1:
			AudioServer.set_bus_volume_db(b_idx, BAKED_VOLUMES[bus_name])

func _set_environment(env: String) -> void:
	if env != "interior" and env != "vacuum": return
	if env == _environment: return
	_environment = env
	if _shot_reverb:
		_shot_reverb.wet = SHOT_REVERB_WET_VACUUM if env == "vacuum" else SHOT_REVERB_WET_INTERIOR
	GameState.log_message.emit("Environment → %s" % env.to_upper())

func _add_flash_spike(parent: Node3D, mat: StandardMaterial3D, base_radius: float, length: float, rot: Vector3, pos: Vector3) -> void:
	# Cone (CylinderMesh with top_radius=0) — tip is at +Y in local space.
	# Rotation+position place the base at the muzzle origin and the tip
	# extending outward along the given axis.
	var spike := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.0
	mesh.bottom_radius = base_radius
	mesh.height = length
	mesh.radial_segments = 8
	spike.mesh = mesh
	spike.material_override = mat
	spike.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	spike.rotation = rot
	spike.position = pos
	parent.add_child(spike)

func _load_tinnitus_stream() -> AudioStream:
	# Prefer the real WAV asset (audio/tinnitus.wav). Falls back to the
	# synthesized cluster if the asset isn't there or fails to load.
	var path := "audio/tinnitus.wav"
	if FileAccess.file_exists(path):
		var stream := _load_wav_raw(path)
		if stream != null:
			print("[tinnitus] loaded %s — %d Hz, %s, %d bytes, %d samples" % [
				path, stream.mix_rate,
				"stereo" if stream.stereo else "mono",
				stream.data.size(),
				_wav_sample_count(stream)])
			return stream
	print("[tinnitus] falling back to synth")
	return _make_synth_tinnitus_stream()

func _wav_sample_count(stream: AudioStreamWAV) -> int:
	var bytes_per_sample: int = 1 if stream.format == AudioStreamWAV.FORMAT_8_BITS else 2
	var ch: int = 2 if stream.stereo else 1
	return stream.data.size() / (bytes_per_sample * ch)

func _load_wav_raw(path: String) -> AudioStreamWAV:
	# Minimal RIFF/WAVE parser. Reads the fmt + data chunks so the WAV
	# can be played without depending on Godot's importer (no .import
	# sidecar required for first launch).
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null: return null
	if f.get_buffer(4).get_string_from_ascii() != "RIFF":
		f.close(); return null
	f.get_32()  # RIFF size
	if f.get_buffer(4).get_string_from_ascii() != "WAVE":
		f.close(); return null
	var fmt_found := false
	var audio_format := 0
	var bits := 16
	var channels := 1
	var rate := 44100
	var data_bytes := PackedByteArray()
	while f.get_position() < f.get_length():
		var chunk_id_bytes := f.get_buffer(4)
		if chunk_id_bytes.size() < 4: break
		var chunk_id := chunk_id_bytes.get_string_from_ascii()
		var chunk_size := f.get_32()
		if chunk_id == "fmt ":
			audio_format = f.get_16()
			channels = f.get_16()
			rate = f.get_32()
			f.get_32()  # byte rate
			f.get_16()  # block align
			bits = f.get_16()
			if chunk_size > 16:
				f.get_buffer(chunk_size - 16)
			fmt_found = true
		elif chunk_id == "data":
			data_bytes = f.get_buffer(chunk_size)
		else:
			f.get_buffer(chunk_size)
	f.close()
	if not fmt_found or data_bytes.is_empty():
		print("[tinnitus] WAV parse failed: fmt_found=%s data_size=%d" % [fmt_found, data_bytes.size()])
		return null
	if audio_format != 1:
		print("[tinnitus] WAV audio_format=%d (expected 1 PCM), aborting raw load" % audio_format)
		return null
	# Godot's AudioStreamWAV only supports 8 and 16-bit PCM. Downconvert
	# 24-bit (drop the low byte of each 3-byte sample) and 32-bit (take
	# the upper 16 bits of each 4-byte sample) into 16-bit on load.
	if bits == 24:
		var src_count: int = data_bytes.size() / 3
		var converted := PackedByteArray()
		converted.resize(src_count * 2)
		for i in range(src_count):
			converted[i * 2] = data_bytes[i * 3 + 1]
			converted[i * 2 + 1] = data_bytes[i * 3 + 2]
		data_bytes = converted
		bits = 16
	elif bits == 32:
		var src_count: int = data_bytes.size() / 4
		var converted := PackedByteArray()
		converted.resize(src_count * 2)
		for i in range(src_count):
			converted[i * 2] = data_bytes[i * 4 + 2]
			converted[i * 2 + 1] = data_bytes[i * 4 + 3]
		data_bytes = converted
		bits = 16
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS if bits == 16 else AudioStreamWAV.FORMAT_8_BITS
	stream.mix_rate = rate
	stream.stereo = (channels == 2)
	stream.data = data_bytes
	# Loop the entire file end-to-start. loop_end MUST be the actual sample
	# count, not 0 — Godot interprets 0 as "stop at frame 0".
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_begin = 0
	stream.loop_end = _wav_sample_count(stream)
	return stream

func _make_synth_tinnitus_stream() -> AudioStreamWAV:
	# Fallback if the WAV asset is unavailable — high-frequency sine cluster.
	var sample_rate: int = 22050
	var duration: float = 1.0
	var n_samples: int = int(sample_rate * duration)
	var data := PackedByteArray()
	data.resize(n_samples * 2)
	for i in range(n_samples):
		var t: float = float(i) / float(sample_rate)
		var s: float = 0.0
		s += sin(t * TAU * 6200.0) * 0.55
		s += sin(t * TAU * 7400.0) * 0.30
		s += sin(t * TAU * 4800.0) * 0.20
		s *= 0.55
		var pcm: int = int(clampf(s, -1.0, 1.0) * 32700.0)
		data.encode_s16(i * 2, pcm)
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = sample_rate
	stream.stereo = false
	stream.data = data
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_begin = 0
	stream.loop_end = n_samples
	return stream

func _make_gunshot_stream() -> AudioStreamWAV:
	# Short noise burst (the "crack") layered with a low decaying sine (the
	# "boom"), under an exponential envelope. ~0.16s mono 22kHz.
	var sample_rate: int = 22050
	var duration: float = 0.16
	var n_samples: int = int(sample_rate * duration)
	var data := PackedByteArray()
	data.resize(n_samples * 2)  # 16-bit mono
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	for i in range(n_samples):
		var t: float = float(i) / float(sample_rate)
		var envelope: float = exp(-t * 26.0)
		var noise: float = rng.randf_range(-1.0, 1.0) * 0.75
		var boom: float = sin(t * TAU * 92.0) * 0.50 * exp(-t * 13.0)
		var sample: float = clampf((noise + boom) * envelope, -1.0, 1.0)
		var pcm: int = int(sample * 32700.0)
		data.encode_s16(i * 2, pcm)
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = sample_rate
	stream.stereo = false
	stream.data = data
	return stream

func _fire_projectile() -> void:
	if gun_muzzle == null: return
	var origin: Vector3 = gun_muzzle.global_position
	# Aim direction from muzzle toward the mouse cursor world position.
	var mouse_world = _floor_pick(get_viewport().get_mouse_position())
	var dir: Vector3
	if mouse_world == null:
		dir = -crew.global_transform.basis.z  # fallback: facing direction
	else:
		dir = (mouse_world - origin)
		dir.y = 0.0
		if dir.length_squared() < 0.001:
			dir = -crew.global_transform.basis.z
		else:
			dir = dir.normalized()

	# Carrier node so the bullet sphere + halo + point light move together.
	var p := Node3D.new()
	p.position = Vector3(origin.x, crew_anchor_y + 0.30, origin.z)
	add_child(p)

	# Hot core — tiny unshaded sphere, blown out to white-yellow.
	var core := MeshInstance3D.new()
	var core_mesh := SphereMesh.new()
	core_mesh.radius = 0.02
	core_mesh.height = 0.04
	core_mesh.radial_segments = 8
	core_mesh.rings = 4
	core.mesh = core_mesh
	var core_mat := StandardMaterial3D.new()
	core_mat.albedo_color = Color(1.0, 0.95, 0.78)
	core_mat.emission_enabled = true
	core_mat.emission = Color(1.0, 0.95, 0.78)
	core_mat.emission_energy_multiplier = 18.0
	core_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	core.material_override = core_mat
	core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.add_child(core)

	# Soft halo — small additive sphere so bloom catches the tracer.
	var halo := MeshInstance3D.new()
	var halo_mesh := SphereMesh.new()
	halo_mesh.radius = 0.06
	halo_mesh.height = 0.12
	halo_mesh.radial_segments = 10
	halo_mesh.rings = 5
	halo.mesh = halo_mesh
	var halo_mat := StandardMaterial3D.new()
	halo_mat.albedo_color = Color(1.0, 0.95, 0.78, 0.30)
	halo_mat.emission_enabled = true
	halo_mat.emission = Color(1.0, 0.95, 0.78)
	halo_mat.emission_energy_multiplier = 6.0
	halo_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	halo_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	halo_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	halo_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	halo.material_override = halo_mat
	halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.add_child(halo)

	# Trailing lamp — small, lights the floor as the tracer streaks past.
	var lamp := OmniLight3D.new()
	lamp.light_color = Color(1.0, 0.92, 0.72)
	lamp.light_energy = 1.4
	lamp.omni_range = 1.4
	lamp.omni_attenuation = 1.8
	lamp.shadow_enabled = false
	p.add_child(lamp)

	_projectiles.append({ "node": p, "vel": dir * PROJECTILE_SPEED, "life": PROJECTILE_LIFE })

	# Muzzle flash + sound
	_muzzle_flash_time = MUZZLE_FLASH_DURATION
	if muzzle_light: muzzle_light.light_energy = MUZZLE_LIGHT_ENERGY
	if muzzle_flash:
		# Subtle random roll around the firing axis so the star doesn't look
		# stamped identically every shot.
		muzzle_flash.rotation = Vector3(0, 0, randf_range(-0.35, 0.35))
		muzzle_flash.visible = true
		muzzle_flash.scale = Vector3.ONE
	if _gunshot_player:
		_gunshot_player.pitch_scale = randf_range(0.92, 1.10)
		_gunshot_player.play()
	# Sidechain duck the ambient music — fast attack, held briefly, slow
	# recovery. Each shot re-arms the duck via bottom_panel.on_gun_fire().
	if bottom_panel and bottom_panel.has_method("on_gun_fire"):
		bottom_panel.on_gun_fire()
	# Vacuum: the muzzle blast can't reach the ear through no atmosphere, so
	# new hearing damage doesn't accumulate. Existing tinnitus still decays.
	if _environment != "vacuum":
		_tinnitus_level = min(TINNITUS_MAX, _tinnitus_level + TINNITUS_PER_SHOT)
	if voice: voice.trigger("gun_fire")

func _update_muzzle_flash(delta: float) -> void:
	if _muzzle_flash_time <= 0.0: return
	_muzzle_flash_time -= delta
	if _muzzle_flash_time <= 0.0:
		_muzzle_flash_time = 0.0
		if muzzle_light: muzzle_light.light_energy = 0.0
		if muzzle_flash: muzzle_flash.visible = false
		return
	var t: float = _muzzle_flash_time / MUZZLE_FLASH_DURATION  # 1 → 0
	if muzzle_light: muzzle_light.light_energy = MUZZLE_LIGHT_ENERGY * t
	if muzzle_flash:
		# Quick burst out then collapse: spikes spread early, fade fast.
		var s: float = 0.85 + 0.45 * (1.0 - t)
		muzzle_flash.scale = Vector3(s, s, s)

func _update_projectiles(delta: float) -> void:
	if _projectiles.is_empty(): return
	var space := get_world_3d().direct_space_state
	var crew_rid: RID = crew.get_rid() if crew else RID()
	var still_alive: Array = []
	for entry in _projectiles:
		var node: Node3D = entry["node"]
		if not is_instance_valid(node):
			continue
		entry["life"] -= delta
		if entry["life"] <= 0.0:
			node.queue_free()
			continue
		var v: Vector3 = entry["vel"]
		var prev_pos: Vector3 = node.position
		var new_pos: Vector3 = prev_pos + v * delta
		# Swept-test from previous to new position — fast bullets would tunnel
		# through walls if we only sampled the endpoint.
		var query := PhysicsRayQueryParameters3D.create(prev_pos, new_pos)
		query.collide_with_bodies = true
		query.collide_with_areas = false
		if crew_rid.is_valid():
			query.exclude = [crew_rid]
		var hit: Dictionary = space.intersect_ray(query)
		if not hit.is_empty():
			_on_bullet_hit(hit)
			node.queue_free()
			continue
		node.position = new_pos
		still_alive.append(entry)
	_projectiles = still_alive

func _on_bullet_hit(hit: Dictionary) -> void:
	var pos: Vector3 = hit.get("position", Vector3.ZERO)
	var normal: Vector3 = hit.get("normal", Vector3.UP)
	var collider = hit.get("collider", null)
	# 1. Enemy hit? Route to enemy.damage() and skip scorch + wall logic.
	if collider and collider.has_method("get_meta") and collider.get_meta("enemy", false):
		if collider.has_method("damage"):
			collider.damage(1, pos, normal)
		return
	# 2. Wall hit — scorch decal regardless of interior/exterior.
	_spawn_scorch_decal(pos, normal)
	# Only EXTERIOR-hull hits count as hull damage / can leak. Interior
	# walls and doors absorb the shot but aren't structurally compromising.
	var is_exterior: bool = false
	if collider and collider.has_method("get_meta"):
		is_exterior = collider.get_meta("hull_exterior", false)
	if not is_exterior:
		return
	_hull_damage_total += 1.0
	GameState.log_message.emit("Hull hit (%d total)" % int(_hull_damage_total))
	_register_hull_hit(pos, normal)
	if voice: voice.trigger("hull_hit")

func _register_hull_hit(pos: Vector3, normal: Vector3) -> void:
	# Cluster nearby hits into the same "spot". Once a spot reaches the
	# leak threshold, an air leak spawns there and persists forever.
	var spot: Dictionary
	var found := false
	for s in _hull_spots:
		if (s["pos"] as Vector3).distance_to(pos) <= HULL_SPOT_RADIUS:
			spot = s
			found = true
			break
	if not found:
		var room: Dictionary = ship.room_at_world_pos(pos)
		spot = {
			"pos": pos, "normal": normal, "hits": 1,
			"leak": null, "room_id": room.get("id", ""),
		}
		_hull_spots.append(spot)
	else:
		spot["hits"] += 1
	if spot["leak"] == null and spot["hits"] >= HULL_SPOT_LEAK_THRESHOLD:
		spot["leak"] = _spawn_leak(spot["pos"], spot["normal"])
		# Voice trigger: if the player is in the room the breach just
		# happened in, fire a "leak_started" line ("great"/"crap"/etc).
		if voice and ship and crew:
			var player_room: String = ship.room_at_world_pos(crew.position).get("id", "")
			if player_room != "" and player_room == spot.get("room_id", ""):
				voice.trigger("leak_started")

func _any_leak_in_room(room_id: String) -> bool:
	for s in _hull_spots:
		if s["leak"] != null and s.get("room_id", "") == room_id:
			return true
	return false

func get_active_leaks() -> Array:
	# Snapshot of leaks polled by ShipState (O2 drain) AND SmokeGrid
	# (vents smoke cells near the leak). Includes a `world_pos` key so
	# the smoke sim knows WHERE on the hull the breach is for cell-level
	# venting, not just which room.
	var out: Array = []
	for s in _hull_spots:
		if s["leak"] != null:
			var entry: Dictionary = {
				"room_id": s.get("room_id", ""),
				"world_pos": s.get("pos", Vector3.ZERO),
			}
			out.append(entry)
	return out

func _update_player_o2(delta: float) -> void:
	if _is_dead: return
	if ship == null: return
	var room: Dictionary = ship.room_at_world_pos(crew.position)
	var rid: String = room.get("id", "")
	# Outside any room (vacuum / between decks during a lift) — suit handles
	# it; no in-ship suffocation.
	if rid == "": return
	var o2: float = float(ShipState.room_o2.get(rid, 1.0))
	if o2 < ShipState.O2_CRITICAL:
		# Suffocation drains crew HP. Slow enough to react (1/0.10 ≈ 10s
		# from full to dead at zero O2). Voice fires the choking line —
		# this is the actively-dying-from-no-air state.
		damage_crew(0.10 * delta, "burn")
		if voice: voice.trigger("o2_choke")
	elif o2 < 0.5:
		# Below half O2 the dude starts gasping — uncomfortable but not
		# yet hypoxic damage. Throttled by the trigger cooldown so it
		# doesn't fire every frame.
		if voice: voice.trigger("o2_gasp")
	# Diegetic confusion on first dip below 0.5 in a room (kept separate
	# from the breath triggers — this is "what's wrong with the air?").
	if o2 < 0.5 and not _o2_voiced_rooms.has(rid):
		_o2_voiced_rooms[rid] = true
		if voice: voice.trigger("breach")
	elif o2 > 0.7 and _o2_voiced_rooms.has(rid):
		_o2_voiced_rooms.erase(rid)

func _deck_root_for_world_pos(pos: Vector3) -> Node3D:
	# Resolve the deck-root Node3D that owns the room at the given world
	# position. Returns null if no ship or no room match (outside hull /
	# vacuum). Callers should fall back to parenting on self in that case.
	if ship == null: return null
	var room_id: String = ship.room_at_world_pos(pos).get("id", "")
	if room_id == "": return null
	return ship.deck_root_for_room(room_id)

func _spawn_leak(pos: Vector3, normal: Vector3) -> Node3D:
	# Persistent leak: looping 3D-positional hiss + stretched wispy gas
	# particles being SUCKED OUT through the wall toward space.
	var root := Node3D.new()
	# Emit slightly inside the room (off the wall surface) so the spawn
	# sphere isn't half-buried in the wall.
	root.position = pos + normal * 0.20
	# Parent to the OWNING deck root so the leak visual is hidden when
	# the player is on the other deck (matches fires / smoke / decals).
	var leak_room_id: String = ""
	if ship:
		leak_room_id = ship.room_at_world_pos(pos).get("id", "")
	var deck_root: Node3D = ship.deck_root_for_room(leak_room_id) if (ship and leak_room_id != "") else null
	if deck_root != null:
		deck_root.add_child(root)
	else:
		add_child(root)
	# Audio — Master bus (bypass tinnitus duck). Small unit_size so
	# distance actually matters; max_distance keeps it reachable across
	# the ship. Per-frame `_update_leak_audio` adjusts volume_db with
	# closed-door occlusion on top of the built-in distance falloff.
	if _leak_audio_stream:
		var audio := AudioStreamPlayer3D.new()
		audio.stream = _leak_audio_stream
		audio.unit_size = 3.5
		audio.max_distance = 30.0
		audio.volume_db = LEAK_BASE_VOLUME_DB
		audio.attenuation_filter_cutoff_hz = 20000.0
		audio.bus = LEAK_BUS_NAME
		root.add_child(audio)
		audio.play()
		# Tag the audio onto the spot dict so _update_leak_audio finds it.
		for s in _hull_spots:
			if s["pos"].distance_to(pos) <= HULL_SPOT_RADIUS:
				s["audio"] = audio
				break
	# Visual — THREE staggered looping Sprite3D flipbooks at the breach.
	# Each plays the full 72-frame burst, offset in time so when one fog
	# burst is fading another is peaking → continuous gas stream that never
	# fully fades, until repair (no repair mechanic yet, so it's forever).
	# Oriented per-wall so gas flows in the wall's outward direction.
	if _leak_flipbook_texture != null:
		# Compute the wall-aligned rotation once, share across staggers.
		# Source footage flows from RIGHT side of frame OUT — meaning the
		# texture's +X axis points BACK toward the source. So we yaw such
		# that sprite +X aligns with the INWARD direction; the fog visually
		# flows out of the wall toward space.
		var outward: Vector3 = Vector3(-normal.x, 0.0, -normal.z)
		var yaw: float = 0.0
		if outward.length_squared() > 0.0001:
			outward = outward.normalized()
			yaw = -atan2(outward.z, outward.x) + PI  # +PI flips so source-flow direction aligns with outward
		var half_cell_px: float = float(_leak_flipbook_texture.get_width()) / float(LEAK_FLIPBOOK_H_FRAMES) * 0.5
		# Stagger offsets in seconds — full cycle is 72/30 = 2.4s; offsetting
		# by 0.8s gives 3 sprites covering the cycle evenly.
		for offset_s in [0.0, 0.8, 1.6]:
			var sprite := FlipbookSpriteScript.new()
			sprite.texture = _leak_flipbook_texture
			sprite.hframes = LEAK_FLIPBOOK_H_FRAMES
			sprite.vframes = LEAK_FLIPBOOK_V_FRAMES
			sprite.frame_count = 72
			sprite.fps = 30.0
			sprite.looping = true
			sprite.initial_offset_seconds = offset_s
			sprite.billboard = BaseMaterial3D.BILLBOARD_DISABLED
			sprite.transparent = true
			sprite.shaded = false
			sprite.pixel_size = 0.0055
			sprite.modulate = Color(1.0, 1.0, 1.0, 1.0)
			sprite.rotation = Vector3(PI / 2.0, yaw, 0.0)
			# Anchor sprite so its inward edge sits at the breach (plume
			# extends outward). offset shifts the texture origin within
			# the sprite's local space.
			sprite.offset = Vector2(-half_cell_px, 0.0)
			root.add_child(sprite)
	# BreachRepair Interactable — parented to the leak root so it inherits
	# position. The player walks up, holds E, consumes 1 part, leak gone.
	var repair: Area3D = BreachRepairScript.new()
	repair.hold_seconds = 4.0
	repair.cost_resource = "parts"
	repair.cost_amount = 1
	repair.sensor_radius = 0.14
	for s in _hull_spots:
		if s["pos"].distance_to(pos) <= HULL_SPOT_RADIUS:
			(repair as Object).set("spot", s)
			break
	(repair as Object).set("combat", self)
	root.add_child(repair)
	GameState.log_message.emit("— hull leak —")
	return root

func _complete_breach_repair(spot: Dictionary) -> void:
	# Tear down the leak: free the audio + sprites (and the BreachRepair
	# Interactable rides with the root since it's a child), mark the spot
	# patched so re-hits at the same location can re-leak only via the
	# normal hits-to-threshold path.
	var leak_root: Node3D = spot.get("leak", null) as Node3D
	if leak_root != null and is_instance_valid(leak_root):
		leak_root.queue_free()
	spot["leak"] = null
	spot["audio"] = null
	spot["patched"] = true
	# Reset hits below threshold so the same spot doesn't immediately
	# re-leak on the next hit — the patch *did* something.
	spot["hits"] = max(0, int(spot.get("hits", 0)) - HULL_SPOT_LEAK_THRESHOLD)
	_spawn_hull_patch(spot["pos"], spot["normal"])
	if voice: voice.trigger("repair_complete")

func _spawn_hull_patch(pos: Vector3, normal: Vector3) -> void:
	# Permanent visible scar — small darker plate riveted over the breach.
	# Uses the `patch` token from STYLE_GUIDE §2 (warm dim brown-gray),
	# rough + lightly metallic + no emission. Persistent for the run.
	var patch := MeshInstance3D.new()
	var pm := BoxMesh.new()
	pm.size = Vector3(0.55, 0.55, 0.05)
	patch.mesh = pm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.36, 0.30, 0.22)   # `patch` token midpoint
	mat.roughness = 0.78
	mat.metallic = 0.20
	patch.material_override = mat
	patch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Sit it 1cm proud of the wall surface so z-fighting can't show through.
	patch.position = pos + normal * 0.01
	patch.basis = _basis_aligned_to_y(normal)
	add_child(patch)
	# A few small rivet dots so the plate reads as "welded on", not painted.
	var rivet_mat := StandardMaterial3D.new()
	rivet_mat.albedo_color = Color(0.18, 0.16, 0.13)
	rivet_mat.roughness = 0.55
	rivet_mat.metallic = 0.55
	for off in [Vector2(-0.22, -0.22), Vector2(0.22, -0.22),
			Vector2(-0.22, 0.22), Vector2(0.22, 0.22)]:
		var rivet := MeshInstance3D.new()
		var rm := SphereMesh.new()
		rm.radius = 0.025
		rm.height = 0.05
		rm.radial_segments = 6
		rm.rings = 3
		rivet.mesh = rm
		rivet.material_override = rivet_mat
		rivet.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		# Position rivets in the patch's local frame (xy plane of the patch).
		var local := Vector3(off.x, off.y, 0.03)
		rivet.position = patch.global_position + (patch.basis * local)
		rivet.basis = patch.basis
		add_child(rivet)

func _generate_scorch_textures() -> void:
	# Reuse the splatter generator with a black-overwrite recolor so each
	# scorch silhouette is uniquely irregular but reads as charred / sooty.
	_scorch_textures.clear()
	for i in range(4):
		var splatter_img: Image = _make_splatter_image(80, hash(str(i, "scorch")))
		# Re-tint: keep alpha, force RGB toward black-with-warm-edge.
		for y in range(splatter_img.get_height()):
			for x in range(splatter_img.get_width()):
				var px: Color = splatter_img.get_pixel(x, y)
				if px.a <= 0.0: continue
				# Inner = pure black. Outer = slight warm rust tint.
				var t: float = clamp(px.a, 0.0, 1.0)
				var inner := Color(0.02, 0.015, 0.012, px.a)
				var outer := Color(0.18, 0.10, 0.06, px.a * 0.6)
				splatter_img.set_pixel(x, y, outer.lerp(inner, t))
		_scorch_textures.append(ImageTexture.create_from_image(splatter_img))

func _make_splatter_image(size: int, seed_val: int) -> Image:
	# Same logic as _make_splatter_texture but returns the raw Image so
	# the scorch generator can re-tint pixel-by-pixel.
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	_paint_blob(img, Vector2(size / 2.0, size / 2.0),
		size * rng.randf_range(0.28, 0.36), rng, 1.0)
	for i in range(rng.randi_range(5, 10)):
		var ang: float = rng.randf() * TAU
		var dist: float = rng.randf_range(size * 0.18, size * 0.42)
		_paint_blob(img,
			Vector2(size / 2.0 + cos(ang) * dist, size / 2.0 + sin(ang) * dist),
			size * rng.randf_range(0.06, 0.14), rng, 0.85)
	for i in range(rng.randi_range(12, 25)):
		var ang2: float = rng.randf() * TAU
		var dist2: float = rng.randf_range(size * 0.20, size * 0.49)
		_paint_blob(img,
			Vector2(size / 2.0 + cos(ang2) * dist2, size / 2.0 + sin(ang2) * dist2),
			size * rng.randf_range(0.012, 0.045), rng, 0.78)
	return img

func _spawn_scorch_decal(pos: Vector3, normal: Vector3) -> void:
	if _scorch_textures.is_empty(): return
	var decal := Decal.new()
	# Decal projects along its local -Y. Orient so -Y matches the wall
	# normal (i.e. decal "looks at" the wall from outside).
	decal.size = Vector3(0.18, 0.22, 0.18)  # x/z is the projection footprint, y is depth
	decal.texture_albedo = _scorch_textures[randi() % _scorch_textures.size()]
	decal.modulate = Color(1.0, 1.0, 1.0, 0.95)
	decal.albedo_mix = 1.0
	decal.cull_mask = 0xFFFFF
	decal.position = pos + normal * 0.04   # tiny offset so the decal box straddles the surface
	decal.basis = _basis_aligned_to_y(normal)
	# Random roll around the surface normal so identical hits don't stamp.
	decal.rotate_object_local(Vector3.UP, randf_range(0.0, TAU))
	# Slight per-decal scale jitter
	var s: float = randf_range(0.85, 1.15)
	decal.size = Vector3(decal.size.x * s, decal.size.y, decal.size.z * s)
	add_child(decal)

func _spawn_wall_blood_decals(death_pos: Vector3) -> void:
	# Raycast outward in a fan of directions; for each ray that hits a
	# wall within reach, spatter a blood Decal at the impact point.
	if _splatter_textures.is_empty(): return
	var space := get_world_3d().direct_space_state
	# Deck containment — all wall decals from this death go on the
	# deck the dude died on.
	var deck_parent: Node3D = _deck_root_for_world_pos(death_pos)
	var num_rays: int = 14
	var max_reach: float = 3.5
	for i in range(num_rays):
		var ang: float = TAU * float(i) / float(num_rays) + randf_range(-0.08, 0.08)
		var dir := Vector3(cos(ang), 0, sin(ang))
		# Slight vertical wobble so the spray doesn't read as a perfect ring.
		dir.y = randf_range(-0.25, 0.25)
		dir = dir.normalized()
		var from: Vector3 = death_pos + Vector3(0, 0.6, 0)
		var to: Vector3 = from + dir * max_reach
		var q := PhysicsRayQueryParameters3D.create(from, to)
		var hit: Dictionary = space.intersect_ray(q)
		if hit.is_empty(): continue
		var hpos: Vector3 = hit["position"]
		var hnorm: Vector3 = hit["normal"]
		var decal := Decal.new()
		var s: float = randf_range(0.45, 1.0)
		decal.size = Vector3(s, 0.25, s)
		decal.texture_albedo = _splatter_textures[randi() % _splatter_textures.size()]
		# Tint the splatter dark red (textures are already red-leaning but
		# we want them visibly fleshy here).
		decal.modulate = Color(0.42, 0.05, 0.07, randf_range(0.75, 1.0))
		decal.albedo_mix = 1.0
		decal.position = hpos + hnorm * 0.04
		decal.basis = _basis_aligned_to_y(hnorm)
		decal.rotate_object_local(Vector3.UP, randf_range(0.0, TAU))
		if deck_parent != null:
			deck_parent.add_child(decal)
		else:
			add_child(decal)

func _basis_aligned_to_y(target_up: Vector3) -> Basis:
	# Build a Basis whose +Y axis points along target_up. Used for orienting
	# Decals onto an arbitrary surface (the decal's -Y is the projection
	# direction, so +Y pointing along the surface normal projects into it).
	var up := target_up.normalized()
	# Pick any non-parallel reference axis for the tangent.
	var ref := Vector3.RIGHT if abs(up.dot(Vector3.RIGHT)) < 0.9 else Vector3.FORWARD
	var x := ref.cross(up).normalized()
	var z := up.cross(x).normalized()
	return Basis(x, up, z)

func _load_image_texture(path: String) -> ImageTexture:
	# Load a PNG via raw Image (no Godot import required). Returns null
	# if the file is missing or load fails.
	if not FileAccess.file_exists(path): return null
	var img := Image.new()
	var err: int = img.load(path)
	if err != OK: return null
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func _make_gas_texture(size: int) -> ImageTexture:
	# Soft white radial blob. White center, smooth alpha falloff to zero
	# at the edge. Used as the albedo for leak gas wisps so the
	# camera-facing quads read as smoke, not as flat cards.
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var center := Vector2(size / 2.0, size / 2.0)
	var max_r: float = size / 2.0
	for y in range(size):
		for x in range(size):
			var d: float = Vector2(x, y).distance_to(center)
			var t: float = 1.0 - clamp(d / max_r, 0.0, 1.0)
			# Pow curve makes the centre stay bright while edges fall off softly.
			var a: float = pow(t, 1.6) * 0.92
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
	return ImageTexture.create_from_image(img)

func _make_cloud_texture(size: int) -> ImageTexture:
	# Noise-textured cloud billboard. Each pixel's alpha = fractal Perlin
	# noise multiplied by a soft radial mask. The noise gives every
	# particle its own internal cloud structure (lumps, wisps, gaps)
	# instead of a uniform disc — so when multiple particles overlap with
	# random rotations, they composite into continuous smoke rather than
	# showing as discrete circles. The radial mask fades the edges to
	# zero so particles have no hard rectangular boundaries.
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_PERLIN
	n.frequency = 0.018
	n.fractal_octaves = 4
	n.fractal_lacunarity = 2.2
	n.fractal_gain = 0.55
	n.seed = 1337
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var center := Vector2(size / 2.0, size / 2.0)
	var max_r: float = size / 2.0
	for y in range(size):
		for x in range(size):
			var nv: float = (n.get_noise_2d(float(x), float(y)) + 1.0) * 0.5
			# NO floor — let the noise have real transparent regions so
			# particles have wispy holes, not solid alpha everywhere.
			var d: float = Vector2(x, y).distance_to(center)
			var t: float = 1.0 - clamp(d / max_r, 0.0, 1.0)
			# Soft falloff (power 2.4) — no hard edge.
			var mask: float = pow(t, 2.4)
			var a: float = nv * mask
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
	return ImageTexture.create_from_image(img)

func _make_smoke_texture(size: int) -> ImageTexture:
	# Same idea as _gas_texture but with a much gentler power-4 falloff so
	# the edge fades to invisible long before the actual texture boundary.
	# This is what kills the "discrete blob / mold circle" look — no
	# particle in the cloud has a visible edge, only a soft core that
	# blends into its neighbors.
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var center := Vector2(size / 2.0, size / 2.0)
	var max_r: float = size / 2.0
	for y in range(size):
		for x in range(size):
			var d: float = Vector2(x, y).distance_to(center)
			var t: float = 1.0 - clamp(d / max_r, 0.0, 1.0)
			# Power 4 = dramatic falloff. Only the inner ~30% of the disc
			# is meaningfully opaque; the rest fades to nothing.
			var a: float = pow(t, 4.0) * 0.85
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
	return ImageTexture.create_from_image(img)

func _on_door_started_opening() -> void:
	if voice: voice.trigger("door_open")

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
