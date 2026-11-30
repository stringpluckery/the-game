extends Node3D
# Ship — procedurally builds the 3D ship interior in _ready.
# Floor + walls (with door gaps) + ceiling + per-room OmniLight + props +
# emissive accents. Single ship at origin.

# Emitted on the 0→1 transition of any current-deck door's target_openness.
# Listeners use it to react to player proximity events (voice monologue,
# threat-audio cues, etc.).
signal door_started_opening

const ROOM := Data.ROOM_SIZE     # 5m
const WALL_T := Data.WALL_THICKNESS  # 0.3m
const WALL_H := Data.WALL_HEIGHT     # 3m
const DOOR_W := 1.6              # door width

# Half-extent of the whole ship (2x2 rooms → 10m on a side)
const HALF := ROOM

const HULL_PLATING_TEX := preload("res://art/processed/hulls/hull_plating.png")
const HULL_PLATING_NORMAL_TEX := preload("res://art/processed/hulls/hull_plating_normal.png")
const SHIELD_SHADER := preload("res://shaders/shield.gdshader")
const LootCacheScript := preload("res://scripts/LootCache.gd")
const DoorRepairScript := preload("res://scripts/DoorRepair.gd")
const SubsystemRepairScript := preload("res://scripts/SubsystemRepair.gd")
const EquipmentRepairScript := preload("res://scripts/EquipmentRepair.gd")
const SelfPatchScript := preload("res://scripts/SelfPatch.gd")
const ShieldBubbleScript := preload("res://scripts/ShieldBubble.gd")

# Imported GLTF assets — used to replace key procedural meshes with real
# PBR-textured props. Loaded lazily (preload) so a missing asset just
# fails the constant declaration cleanly.
const ScifiCrateScene := preload("res://art/models/scifi_crate/scene.gltf")
const MachineryDeviceScene := preload("res://art/models/machinery_device/scene.gltf")
const MachinePartsScene := preload("res://art/models/machine_parts/scene.glb")

# All 8 distinct part-spare meshes inside machine_parts.glb. Used to give
# scattered floor-loot caches visual variety.
const MACHINE_PART_NAMES := [
	"SM_machine_spare_1", "SM_machine_spare_2", "SM_machine_spare_3",
	"SM_machine_spare_4", "SM_machine_spare_5", "SM_machine_spare_6",
	"SM_machine_spare_7", "T_machine_spare_8",
]

# Interior + exterior PBR materials (evillair eU pack, CC-BY-SA 4.0).
# Loaded once at startup via raw Image so we don't depend on Godot's
# import pipeline. Triplanar so same material drops onto any box.
#
# Inner / outer walls intentionally NOT textured — only their thin top
# strip is visible from strict top-down, so the PBR cost isn't worth it.
# They stay on flat colored materials.
var _mat_floor: StandardMaterial3D = null
var _mat_door: StandardMaterial3D = null
var _mat_hull_ext: StandardMaterial3D = null

# (Old per-subsystem screen PNGs removed — subsystem consoles now use
# the scifi_kiosk GLB with the live ConsoleScreens texture overlay.)

const SHIELD_RADIUS := 9.5
const SHIELD_CENTER := Vector3(0, 0.5, 0.5)
const INTERIOR_NOMINAL_ENERGY := 3.5
const EXTERIOR_NOMINAL_ENERGY := 1.6

# Per-deck data. Each entry: { info, root, ambient_lights, rooms_built,
# doors, room_graph, flicker_light, flicker_base_energy }
var _decks: Array = []
var current_deck_idx: int = 0

# Where build calls currently parent their nodes. Switched by the build
# loop in _ready(); defaults to self for shared geometry.
var _build_target: Node3D = null

var flicker_phase: float = 0.0  # visual phase, shared across decks

# Property aliases pointing at the current deck so existing code that
# reads `doors`, `rooms_built`, `ambient_lights`, etc. keeps working.
var ambient_lights: Array:
	get:
		if _decks.size() > current_deck_idx:
			return _decks[current_deck_idx]["ambient_lights"]
		return []
var rooms_built: Array:
	get:
		if _decks.size() > current_deck_idx:
			return _decks[current_deck_idx]["rooms_built"]
		return []
var doors: Array:
	get:
		if _decks.size() > current_deck_idx:
			return _decks[current_deck_idx]["doors"]
		return []
var room_graph: Dictionary:
	get:
		if _decks.size() > current_deck_idx:
			return _decks[current_deck_idx]["room_graph"]
		return {}
var flicker_light: OmniLight3D:
	get:
		if _decks.size() > current_deck_idx:
			return _decks[current_deck_idx]["flicker_light"]
		return null
	set(value):
		if _decks.size() > current_deck_idx:
			_decks[current_deck_idx]["flicker_light"] = value
var flicker_base_energy: float:
	get:
		if _decks.size() > current_deck_idx:
			return _decks[current_deck_idx]["flicker_base_energy"]
		return 4.0
	set(value):
		if _decks.size() > current_deck_idx:
			_decks[current_deck_idx]["flicker_base_energy"] = value

# Reference to the player/crew node for door proximity checks (set by Combat.gd)
var watched_actor: Node3D = null

# Power-controlled systems
var interior_lights_on: bool = true
var exterior_lights_on: bool = false
var edge_omnis: Array[OmniLight3D] = []  # one per edge_light dot — the actual sources

# Lift pad (always visible across decks; player uses to switch)
var lift_pad: MeshInstance3D = null

func _ready() -> void:
	_build_target = self
	# --- Load interior PBR textures once ---
	_load_interior_materials()
	_load_screen_textures()
	# --- Shared exterior geometry ---
	_build_hull_exterior()
	_build_outer_walls()
	# --- Per-deck build loop ---
	for i in range(Data.DECKS.size()):
		var deck_info: Dictionary = Data.DECKS[i]
		var deck_dict: Dictionary = {
			"info": deck_info,
			"root": null,
			"ambient_lights": [],
			"rooms_built": [],
			"doors": [],
			"room_graph": {},
			"flicker_light": null,
			"flicker_base_energy": 4.0,
		}
		var deck_root: Node3D = Node3D.new()
		add_child(deck_root)
		deck_dict["root"] = deck_root
		_decks.append(deck_dict)
		current_deck_idx = i  # property getters dispatch to this deck
		_build_target = deck_root
		# Snapshot child count so we can catch anything that lands on self
		# instead of deck_root (e.g. props that call add_child directly).
		var pre_count: int = get_child_count()
		_build_floor()
		_build_inner_walls(deck_info["doors"])
		_build_rooms_and_lights(deck_info["rooms"])
		_build_props()
		_pick_flicker_light()
		# Reparent any stray children into the deck root
		var strays: Array = []
		for ci in range(pre_count, get_child_count()):
			strays.append(get_child(ci))
		for s in strays:
			s.reparent(deck_root)
	# Default to first deck visible only. Also toggle collision so the
	# inactive deck's walls/doors don't block the crew through the floor.
	current_deck_idx = 0
	for i in range(_decks.size()):
		_decks[i]["root"].visible = (i == 0)
		_apply_deck_collision(i, i == 0)
	# --- Shared post-build elements ---
	_build_target = self
	_build_exterior_light()
	_build_shield_bubble()
	_build_lift_pad()
	# Register ship subsystems with PowerManager.
	# Costs are tuned so default-on subsystems are within generation but adding
	# exterior lights pushes the ship to "strained".
	PowerManager.generation = 10.0
	PowerManager.register_addon("life_support", "Life Support", 2.0, true, true)
	PowerManager.register_addon("interior_lights", "Interior Lights", 1.5, true)
	PowerManager.register_addon("exterior_lights", "Exterior Lights", 3.5, false)
	PowerManager.register_addon("shields", "Shields", 3.5, true, true)
	# O2 recycler starts INACTIVE so smoke-testing isn't continuously
	# scrubbed mid-test. Still registered as critical; flip it on via the
	# life_support console popup when you actually want air filtration.
	PowerManager.register_addon("o2_recycler", "O2 Recycler", 1.0, false, true)
	# total active default = 8.0 of 10.0 (stable). Turning on exterior pushes
	# to 11.5 = critical, demonstrating the system.
	PowerManager.state_changed.connect(_on_power_state_changed)
	# In-world shield visualization. Spawned AFTER PowerManager has been
	# populated so its _ready's visibility check sees the active shields.
	var sb: Node3D = ShieldBubbleScript.new()
	add_child(sb)
	# Seed ShipState with per-room O2/temp and per-addon HP. Union across all
	# decks so the autoload tracks every room the player can reach.
	var all_room_ids: Array = []
	for deck in Data.DECKS:
		for r in deck["rooms"]:
			if not all_room_ids.has(r["id"]):
				all_room_ids.append(r["id"])
	ShipState.init_rooms(all_room_ids)
	ShipState.init_addons(PowerManager.addons.keys())
	ShipState.ship = self

# ---- Materials ----

func _hull_material(albedo: Color, rough: float = 0.7, metallic: float = 0.35) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = albedo
	mat.roughness = rough
	mat.metallic = metallic
	return mat

# ---- Interior PBR loader ----

func _load_interior_materials() -> void:
	# Cache PBR materials at startup. Triplanar-mapped so they drop onto
	# any box dimension. Half-res (1024) on load for memory.
	# Walls (inner + outer) intentionally skipped — only their top strip
	# is visible from top-down, not worth the GPU cost.
	_mat_floor    = _pbr_material("eU_floortile6", 0.40, 0.65, 0.10)
	_mat_door     = _pbr_material("eU_wallpanel2", 0.55, 0.50, 0.30)
	_mat_hull_ext = _pbr_material("eU_wallpanel6", 0.22, 0.55, 0.45)  # exterior hull plating

func _pbr_material(set_name: String, uv_scale: float,
		rough: float, metallic: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.roughness = rough
	mat.metallic = metallic
	mat.uv1_triplanar = true
	mat.uv1_world_triplanar = true
	mat.uv1_scale = Vector3(uv_scale, uv_scale, uv_scale)
	var albedo := _load_png_texture("art/textures/%s_BaseColor.png" % set_name, true)
	var normal := _load_png_texture("art/textures/%s_Normal.png" % set_name, true)
	var rough_tex := _load_png_texture("art/textures/%s_Roughness.png" % set_name, true)
	if albedo: mat.albedo_texture = albedo
	if normal:
		mat.normal_enabled = true
		mat.normal_texture = normal
		mat.normal_scale = 1.0
	if rough_tex:
		mat.roughness_texture = rough_tex
	return mat

func _load_png_texture(path: String, downscale_half: bool) -> Texture2D:
	if not FileAccess.file_exists(path): return null
	var img := Image.new()
	var err: int = img.load(path)
	if err != OK: return null
	if downscale_half:
		img.resize(img.get_width() / 2, img.get_height() / 2, Image.INTERPOLATE_LANCZOS)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func _hull_emissive_material(albedo: Color, emission: Color, emission_energy: float,
		rough: float = 0.7, metallic: float = 0.35) -> StandardMaterial3D:
	# Hull material with subtle self-emission so it's visible against space.
	var mat := StandardMaterial3D.new()
	mat.albedo_color = albedo
	mat.roughness = rough
	mat.metallic = metallic
	mat.emission_enabled = true
	mat.emission = emission
	mat.emission_energy_multiplier = emission_energy
	return mat

func _hull_plating_material() -> StandardMaterial3D:
	# Exterior hull plating. Prefers the eU_wallpanel6 PBR material loaded
	# at startup; falls back to the original generated hex texture if the
	# pack isn't present.
	if _mat_hull_ext != null:
		# Duplicate so per-instance tweaks (emission for visibility against
		# space) don't pollute the cached shared material.
		var mat := _mat_hull_ext.duplicate() as StandardMaterial3D
		mat.albedo_color = Color(0.78, 0.82, 0.86)
		mat.emission_enabled = true
		mat.emission = Color(0.20, 0.28, 0.34)
		mat.emission_energy_multiplier = 0.04
		return mat
	# Fallback: original hex plating.
	var fallback := StandardMaterial3D.new()
	fallback.albedo_texture = HULL_PLATING_TEX
	fallback.albedo_color = Color(0.78, 0.82, 0.86)
	fallback.normal_enabled = true
	fallback.normal_texture = HULL_PLATING_NORMAL_TEX
	fallback.normal_scale = 1.4
	fallback.roughness = 0.60
	fallback.metallic = 0.55
	fallback.emission_enabled = true
	fallback.emission = Color(0.20, 0.28, 0.34)
	fallback.emission_energy_multiplier = 0.04
	fallback.uv1_triplanar = true
	fallback.uv1_world_triplanar = true
	fallback.uv1_scale = Vector3(0.18, 0.18, 0.18)
	return fallback

func _emissive_material(base: Color, emission: Color, energy: float = 2.0) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = base
	mat.emission_enabled = true
	mat.emission = emission
	mat.emission_energy_multiplier = energy
	mat.roughness = 0.4
	mat.metallic = 0.2
	return mat

# ---- Helpers ----

func _load_screen_textures() -> void:
	# Subsystem consoles now use the scifi_kiosk GLB with a live
	# ConsoleScreens texture overlay — no per-subsystem image atlases
	# need loading here. Kept as a no-op so existing callers in _ready()
	# don't need a separate edit.
	pass

func _spawn_scifi_crate(parent: Node3D, variant: int, scale: float = 1.0) -> Node3D:
	# Instantiate the scifi_crate asset and parent it under `parent`.
	# variant 0 = "crate", variant 1 = "crate_2". Frees the ground plane
	# and the OTHER variant so only the desired crate renders.
	var inst: Node = ScifiCrateScene.instantiate()
	parent.add_child(inst)
	if inst is Node3D:
		(inst as Node3D).scale = Vector3(scale, scale, scale)
	var to_free: Array = ["ground", "crate_2" if variant == 0 else "crate"]
	for n_name in to_free:
		var n: Node = inst.find_child(n_name, true, false)
		if n: n.queue_free()
	return inst as Node3D

func _spawn_machine_part(parent: Node3D, variant: int, scale: float = 1.0) -> Node3D:
	# Instantiate machine_parts.glb and keep only the named variant. The
	# 8 spares share one texture so all variants render with the same
	# PBR material — just different silhouettes.
	var inst: Node = MachinePartsScene.instantiate()
	parent.add_child(inst)
	if inst is Node3D:
		(inst as Node3D).scale = Vector3(scale, scale, scale)
	var keep_name: String = MACHINE_PART_NAMES[variant % MACHINE_PART_NAMES.size()]
	for n_name in MACHINE_PART_NAMES:
		if n_name == keep_name: continue
		var n: Node = inst.find_child(n_name, true, false)
		if n: n.queue_free()
	return inst as Node3D

func _spawn_machinery_device(parent: Node3D, rusted: bool = true,
		scale: float = 1.0) -> Node3D:
	# Instantiate the machinery_device asset. Two variants — clean and
	# rusted. Frees whichever the caller didn't want so we keep one
	# mesh per call.
	var inst: Node = MachineryDeviceScene.instantiate()
	parent.add_child(inst)
	if inst is Node3D:
		(inst as Node3D).scale = Vector3(scale, scale, scale)
	# Names from the gltf inventory: "device97" (clean) and
	# "device97 rusted" (with a space) plus its underscore variant.
	var to_free_name: String = "device97" if rusted else "device97 rusted"
	var n: Node = inst.find_child(to_free_name, true, false)
	if n: n.queue_free()
	return inst as Node3D

func _place_equipment_panel(pos: Vector3, addon_id: String,
		addon_label: String, accent: Color) -> Area3D:
	# Physical service panel — hold E to repair the subsystem. Distinct
	# from the console (which opens the popup). Visually: small wall
	# panel with a "service" amber LED + warning chevron.
	var rep: Area3D = EquipmentRepairScript.new()
	(rep as Object).set("addon_id", addon_id)
	(rep as Object).set("addon_label", addon_label)
	rep.sensor_radius = 0.14
	rep.position = pos
	_build_target.add_child(rep)
	var body_mat := _hull_material(Color(0.10, 0.09, 0.08), 0.75, 0.30)
	_box(Vector3(0, 0.50, 0), Vector3(0.45, 0.60, 0.18), body_mat, rep)
	# Status chevron — small triangle painted in accent (off=accent,
	# damaged=red). Just an emissive stripe for now.
	var chev_mat := _emissive_material(Color(0.18, 0.12, 0.06),
		Color(0.95, 0.62, 0.22), 1.4)
	_box(Vector3(0, 0.70, 0.10), Vector3(0.30, 0.04, 0.02),
		chev_mat, rep, false)
	_box(Vector3(0, 0.30, 0.10), Vector3(0.30, 0.04, 0.02),
		chev_mat, rep, false)
	return rep

func _place_subsystem_console(pos: Vector3, addon_id: String,
		addon_label: String, accent: Color) -> Area3D:
	# scifi_kiosk GLB as the physical console body. A small UNSHADED
	# overlay quad sits in front of the kiosk's screen face, bound to
	# the live ConsoleScreens texture so the per-subsystem readout
	# (gauges, ECG, REC blink) shows on the model. Accent rail across
	# the front preserves per-subsystem color from overhead.
	#
	# `pos` is the floor-level placement point; body sits on it.
	var rep: Area3D = SubsystemRepairScript.new()
	(rep as Object).set("addon_id", addon_id)
	(rep as Object).set("addon_label", addon_label)
	(rep as Object).set("accent", accent)
	rep.sensor_radius = 0.16
	rep.position = pos
	_build_target.add_child(rep)
	_build_kiosk_visual(rep, addon_id, accent)
	return rep

const KIOSK_GLB_PATH := "art/models/scifi_kiosk/scifi_kiosk.glb"
# Kiosk mesh bounds in its local space: width ~0.36m, height ~1.21m,
# depth ~0.31m. Screen face sits high on the front of the model. The
# overlay quad is positioned at the typical screen location; tweak if
# the GLB's screen ends up offset.
const KIOSK_SCREEN_OFFSET := Vector3(0.0, 0.95, 0.16)
const KIOSK_SCREEN_SIZE := Vector2(0.32, 0.22)
const KIOSK_SCREEN_TILT_DEG := -10.0

# Cached kiosk prototype — loaded once via GLTFDocument so the project
# doesn't need a .glb.import sidecar. We duplicate(true) per use; mesh
# and material resources are shared across duplicates so this is cheap.
static var _kiosk_prototype: Node3D = null

static func _load_kiosk_prototype() -> Node3D:
	if _kiosk_prototype != null: return _kiosk_prototype
	if not FileAccess.file_exists(KIOSK_GLB_PATH):
		push_error("[kiosk] missing GLB: %s" % KIOSK_GLB_PATH)
		return null
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err: int = doc.append_from_file(KIOSK_GLB_PATH, state)
	if err != OK:
		push_error("[kiosk] GLTFDocument load failed err=%d" % err)
		return null
	var root: Node = doc.generate_scene(state)
	if root == null or not (root is Node3D):
		push_error("[kiosk] generate_scene returned %s" % root)
		return null
	_kiosk_prototype = root as Node3D
	return _kiosk_prototype

static func instantiate_kiosk() -> Node3D:
	var proto: Node3D = _load_kiosk_prototype()
	if proto == null: return null
	return proto.duplicate(0) as Node3D

func _build_kiosk_visual(parent: Node3D, addon_id: String, accent: Color) -> void:
	# Instance the kiosk GLB as the console body.
	var kiosk: Node3D = instantiate_kiosk()
	if kiosk != null:
		parent.add_child(kiosk)
	# Live screen overlay — UNSHADED so it reads cleanly under the
	# top-down ortho camera, just like the old procedural setup did.
	var screen_tex: Texture2D = ConsoleScreens.get_texture(addon_id)
	var screen_mat := StandardMaterial3D.new()
	screen_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	screen_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	if screen_tex != null:
		screen_mat.albedo_texture = screen_tex
		screen_mat.albedo_color = Color(1.0, 1.0, 1.0)
		screen_mat.emission_enabled = true
		screen_mat.emission_texture = screen_tex
		screen_mat.emission = Color(1.0, 1.0, 1.0)
		screen_mat.emission_energy_multiplier = 0.45
	else:
		screen_mat.albedo_color = Color(0.05, 0.08, 0.10)
		screen_mat.emission_enabled = true
		screen_mat.emission = accent
		screen_mat.emission_energy_multiplier = 0.6
	var screen_mi := MeshInstance3D.new()
	var pmesh := PlaneMesh.new()
	pmesh.size = KIOSK_SCREEN_SIZE
	screen_mi.mesh = pmesh
	screen_mi.material_override = screen_mat
	screen_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Plane normal points +Y by default. Rotate +90° on X so the plane
	# faces +Z (forward) with texture-top at world-up and texture-right
	# at world +X (no mirror, no upside-down — pure axis swap).
	# Small additional tilt makes the face lean slightly toward player.
	screen_mi.position = KIOSK_SCREEN_OFFSET
	screen_mi.rotation = Vector3(
		deg_to_rad(90.0 + KIOSK_SCREEN_TILT_DEG), 0.0, 0.0)
	parent.add_child(screen_mi)
	# (No accent rail — the kiosk GLB has its own design language; an
	# extra glowing bar across the post looked tacked on. Per-system
	# color identity is still carried by the popup chrome + the screen
	# content's accent tint.)

func _scatter_part(pos: Vector3, variant: int, rot_y: float = 0.0,
		scale: float = 0.35) -> void:
	# Floor-scattered machine part — small loot cache giving 1 part. Eight
	# silhouette variants for visual texture; placement uses random ground
	# spots in the room.
	var cache: Area3D = _make_loot_cache(pos, {"parts": 1}, "grab part", 0.10, 0.6)
	var part_node: Node3D = _spawn_machine_part(cache, variant, scale)
	if part_node:
		(part_node as Node3D).rotation = Vector3(0, rot_y, 0)
	# Faint amber dot on the floor next to the part — tiny "ready to pick
	# up" cue. Dims to dark on loot (existing LootCache.emissive_to_dim).
	var dot := _emissive_material(Color(0.16, 0.13, 0.08),
		Color(0.95, 0.62, 0.22), 1.6)
	_box(Vector3(0.18, 0.02, 0.18), Vector3(0.06, 0.01, 0.06),
		dot, cache, false)
	(cache as Object).set("emissive_to_dim", dot)

func _make_loot_cache(pos: Vector3, contents: Dictionary, verb: String,
		sensor_r: float = 0.125, hold_s: float = 1.0) -> Area3D:
	# Spawn a LootCache Area3D parented to the current deck root. Callers
	# add the visible mesh as a child of the returned cache and assign
	# `cache.emissive_to_dim` to whichever StandardMaterial3D should fade.
	var cache := LootCacheScript.new()
	cache.contents = contents
	cache.verb = verb
	cache.label = verb
	cache.hold_seconds = hold_s
	cache.sensor_radius = sensor_r
	cache.position = pos
	_build_target.add_child(cache)
	return cache

func _box(pos: Vector3, size: Vector3, mat: Material, parent = null,
		cast_shadow: bool = true) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.material_override = mat
	mi.cast_shadow = (
		GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadow
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	)
	var p: Node3D = parent if parent != null else _build_target
	p.add_child(mi)
	return mi

func _solid_box(pos: Vector3, size: Vector3, mat: Material, parent = null,
		cast_shadow: bool = true) -> StaticBody3D:
	# Same as _box but wraps the mesh in a StaticBody3D with a matching
	# BoxShape3D collider. Use for walls, hull, and anything the crew should
	# bump into. (Plain _box stays for decoration.)
	var body := StaticBody3D.new()
	body.position = pos
	var col := CollisionShape3D.new()
	var bshape := BoxShape3D.new()
	bshape.size = size
	col.shape = bshape
	body.add_child(col)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.cast_shadow = (
		GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadow
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	)
	body.add_child(mi)
	var p: Node3D = parent if parent != null else _build_target
	p.add_child(body)
	return body

func _omni(pos: Vector3, color: Color, energy: float, range_m: float,
		shadow: bool = true) -> OmniLight3D:
	var l := OmniLight3D.new()
	l.position = pos
	l.light_color = color
	l.light_energy = energy
	l.omni_range = range_m
	l.shadow_enabled = shadow
	_build_target.add_child(l)
	return l

# ---- Build ----

func _build_hull_exterior() -> void:
	# Hull baseplate slightly under the floor, extending beyond the room area.
	# Materials are dark but with slight self-emission so the silhouette
	# reads against pure-black space without competing with lit interiors.
	# Textured hull material — hex panel plating with bolts/weathering.
	var hull_mat := _hull_plating_material()
	# Smaller equipment / non-baseplate elements use plain hull material
	# (texture would tile too tight on small parts).
	var bay_mat := _hull_emissive_material(
		Color(0.10, 0.14, 0.18), Color(0.18, 0.25, 0.30), 0.04, 0.65, 0.40)
	var trim_mat := _hull_emissive_material(
		Color(0.22, 0.27, 0.32), Color(0.35, 0.45, 0.52), 0.06, 0.50, 0.55)

	# Main hull silhouette — a single extruded polygon with smooth flowing
	# curves rather than stacked rectangles. Hand-tuned 24-vertex outline:
	# bow taper forward, side bulges, rear engine bay with twin pod notches.
	# Widened side belt: hull extends X>5 from Z=-3.5 through Z=4.5 so
	# exterior edge lights have room outside the room footprint along the
	# full beam (was only Z=-1 to 3.5 before — leaving dark zones).
	# Polygon comes from Data.HULL_OUTLINE — single source of truth so
	# the shields popup can draw the same silhouette.
	var hull_poly := CSGPolygon3D.new()
	hull_poly.polygon = Data.HULL_OUTLINE
	hull_poly.mode = CSGPolygon3D.MODE_DEPTH
	hull_poly.depth = 0.18
	hull_poly.material = hull_mat
	# Rotate so the polygon (defined in XY) lies on the XZ plane.
	hull_poly.rotation.x = -PI / 2.0
	hull_poly.position = Vector3(0, -0.02, 0)
	hull_poly.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(hull_poly)

	# Subtle raised hull spine — a narrow elongated shape down the centerline
	# (suggests reinforced beam structure). Multi-layer detail per style guide.
	var spine_outline := PackedVector2Array([
		Vector2(0.0,  -6.5),
		Vector2(0.5,  -5.5),
		Vector2(0.6,  -2.0),
		Vector2(0.5,   2.0),
		Vector2(0.4,   5.5),
		Vector2(0.0,   6.5),
		Vector2(-0.4,  5.5),
		Vector2(-0.5,  2.0),
		Vector2(-0.6, -2.0),
		Vector2(-0.5, -5.5),
	])
	var spine := CSGPolygon3D.new()
	spine.polygon = spine_outline
	spine.mode = CSGPolygon3D.MODE_DEPTH
	spine.depth = 0.06
	spine.material = trim_mat
	spine.rotation.x = -PI / 2.0
	spine.position = Vector3(0, 0.03, 0)
	spine.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(spine)

	# Engine exhaust housings — cylindrical pods (round from above, not boxes)
	for px in [-3.4, 3.4]:
		var pod := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.85
		cm.bottom_radius = 0.85
		cm.height = 1.6
		cm.rings = 4
		pod.mesh = cm
		pod.material_override = trim_mat
		pod.position = Vector3(px, 0.03, 8.6)
		add_child(pod)
		# Inner darker ring (suggests cylindrical depth from above)
		var inner_ring := MeshInstance3D.new()
		var rm := CylinderMesh.new()
		rm.top_radius = 0.55
		rm.bottom_radius = 0.55
		rm.height = 1.65
		rm.rings = 4
		inner_ring.mesh = rm
		inner_ring.material_override = bay_mat
		inner_ring.position = Vector3(px, 0.04, 8.6)
		add_child(inner_ring)

	# Engine exhaust glow — emissive disks at the CENTER of each engine pod
	# (visible from above as a hot core, not floating exhaust past the hull).
	var glow_mat := _emissive_material(Color(0.08, 0.04, 0.02),
		Color(1.0, 0.55, 0.18), 5.0)
	var glow_inner := _emissive_material(Color(0.10, 0.05, 0.02),
		Color(1.0, 0.88, 0.55), 7.5)
	for px in [-3.4, 3.4]:
		# Outer glow ring sitting on top of the pod (top of cylinder at y=0.83)
		var ring := MeshInstance3D.new()
		var rcm := CylinderMesh.new()
		rcm.top_radius = 0.45
		rcm.bottom_radius = 0.45
		rcm.height = 0.06
		rcm.rings = 2
		ring.mesh = rcm
		ring.material_override = glow_mat
		ring.position = Vector3(px, 0.86, 8.6)
		add_child(ring)
		# Bright inner core (smaller, hotter)
		var core := MeshInstance3D.new()
		var ccm := CylinderMesh.new()
		ccm.top_radius = 0.22
		ccm.bottom_radius = 0.22
		ccm.height = 0.08
		ccm.rings = 2
		core.mesh = ccm
		core.material_override = glow_inner
		core.position = Vector3(px, 0.87, 8.6)
		add_child(core)
		# Subtle point light just above the core to cast warm tint on pod + hull
		var elight := OmniLight3D.new()
		elight.position = Vector3(px, 1.1, 8.6)
		elight.light_color = Color(1.0, 0.55, 0.20)
		elight.light_energy = 1.4
		elight.omni_range = 2.6
		elight.shadow_enabled = false
		add_child(elight)

	# Side weapon mounts (small boxes on either side of the bow area)
	_box(Vector3(-6.4, -0.10, -2.0), Vector3(1.4, 0.30, 2.0), hull_mat, self, false)
	_box(Vector3( 6.4, -0.10, -2.0), Vector3(1.4, 0.30, 2.0), hull_mat, self, false)
	# Tiny gun barrels (mostly visible from above as small darker rectangles)
	_box(Vector3(-7.2, -0.06, -2.0), Vector3(0.20, 0.10, 1.6), trim_mat, self, false)
	_box(Vector3( 7.2, -0.06, -2.0), Vector3(0.20, 0.10, 1.6), trim_mat, self, false)

	# Hull edge running lights — small emissive pinpricks along the silhouette.
	# Following the curved outline rather than a stiff rectangular frame.
	var edge_mat := _emissive_material(Color(0.10, 0.10, 0.12),
		Color(0.80, 0.88, 1.0), 1.5)
	# Edge running lights — positioned for even perimeter coverage so no
	# large dark patches remain when exterior lighting is on. All entries
	# sit WELL inside the hull silhouette (not on the very edge) so they
	# never appear to be floating in space.
	var edge_lights := [
		# Bow nose forward (z < -5) — bow tip pulled in from -8.5 to -7.8
		Vector2( 0.0, -7.8),
		Vector2( 1.8, -7.0), Vector2(-1.8, -7.0),
		Vector2( 3.0, -6.2), Vector2(-3.0, -6.2),
		Vector2( 3.6, -5.2), Vector2(-3.6, -5.2),
		# Side belt (|x| > 5, hull widened above to enclose these)
		Vector2( 5.3, -2.8), Vector2(-5.3, -2.8),
		Vector2( 5.4, -1.0), Vector2(-5.4, -1.0),
		Vector2( 5.5,  0.6), Vector2(-5.5,  0.6),
		Vector2( 5.4,  2.3), Vector2(-5.4,  2.3),
		Vector2( 5.1,  3.9), Vector2(-5.1,  3.9),
		# Aft / engine bay (z > 5) — pulled in: rear lights now well inside
		# the notch, no more floating beyond Z=8.3.
		Vector2( 3.6,  5.2), Vector2(-3.6,  5.2),
		Vector2( 4.3,  6.6), Vector2(-4.3,  6.6),
		Vector2( 3.8,  8.0), Vector2(-3.8,  8.0),
		Vector2( 1.4,  7.6), Vector2(-1.4,  7.6),
		Vector2( 0.0,  7.4),
	]
	for el in edge_lights:
		# Round emissive disk (cylinder viewed from above = circle)
		var dot := MeshInstance3D.new()
		var dm := CylinderMesh.new()
		dm.top_radius = 0.10
		dm.bottom_radius = 0.10
		dm.height = 0.04
		dm.rings = 1
		dm.radial_segments = 14
		dot.mesh = dm
		dot.material_override = edge_mat
		dot.position = Vector3(el.x, 0.06, el.y)
		dot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(dot)
		# Attach a small OmniLight to each dot so they actually emit when the
		# exterior lighting subsystem is on. Walls cast shadows so these
		# can't reach the room interiors.
		var omni := OmniLight3D.new()
		omni.position = Vector3(el.x, 0.45, el.y)
		omni.light_color = Color(0.92, 0.96, 1.0)
		omni.light_energy = 0.0   # off by default
		omni.omni_range = 3.6
		omni.omni_attenuation = 1.6  # steep falloff so they stay local
		omni.shadow_enabled = true
		omni.shadow_bias = 0.05
		add_child(omni)
		edge_omnis.append(omni)

	# ----- Hull surface detail (all positioned INSIDE the new silhouette) -----
	# Forward sensor dome — a small round dome on the bow plating
	var dome_mat := _hull_emissive_material(
		Color(0.32, 0.36, 0.40), Color(0.40, 0.48, 0.55), 0.05, 0.50, 0.55)
	var dome := MeshInstance3D.new()
	var dm := SphereMesh.new()
	dm.radius = 0.95
	dm.height = 0.7
	dm.radial_segments = 24
	dm.rings = 8
	dome.mesh = dm
	dome.material_override = dome_mat
	dome.position = Vector3(0, 0.10, -6.0)
	add_child(dome)
	# Glowing eye in the dome
	var eye_mat := _emissive_material(Color(0.04, 0.06, 0.10),
		Color(0.35, 0.65, 1.0), 3.0)
	var eye := MeshInstance3D.new()
	var em := SphereMesh.new()
	em.radius = 0.35
	em.height = 0.35
	em.radial_segments = 16
	em.rings = 6
	eye.mesh = em
	eye.material_override = eye_mat
	eye.position = Vector3(0, 0.25, -6.0)
	add_child(eye)

	# Twin side gun turrets — short cylinders, round from above
	var turret_mat := _hull_emissive_material(
		Color(0.28, 0.32, 0.36), Color(0.36, 0.42, 0.46), 0.05, 0.55, 0.55)
	for px in [-4.5, 4.5]:
		var turret := MeshInstance3D.new()
		var tm := CylinderMesh.new()
		tm.top_radius = 0.85
		tm.bottom_radius = 0.95
		tm.height = 0.55
		tm.rings = 4
		turret.mesh = tm
		turret.material_override = turret_mat
		turret.position = Vector3(px, 0.20, -1.5)
		add_child(turret)
		# Twin barrels pointing forward
		var barrel_mat := _hull_material(Color(0.08, 0.09, 0.11), 0.45, 0.55)
		for bx_off in [-0.20, 0.20]:
			var barrel := MeshInstance3D.new()
			var bm2 := CylinderMesh.new()
			bm2.top_radius = 0.08
			bm2.bottom_radius = 0.08
			bm2.height = 1.4
			bm2.rings = 2
			barrel.mesh = bm2
			barrel.material_override = barrel_mat
			# Rotate cylinder to lay along Z axis (forward)
			barrel.rotation.x = PI / 2.0
			barrel.position = Vector3(px + bx_off, 0.35, -2.2)
			add_child(barrel)

	# Hull-mounted fuel cells — vertical cylinders flanking the bridge area
	var tank_mat := _hull_emissive_material(
		Color(0.36, 0.40, 0.44), Color(0.45, 0.52, 0.58), 0.06, 0.40, 0.65)
	for px in [-3.7, 3.7]:
		var tank := MeshInstance3D.new()
		var tcm := CylinderMesh.new()
		tcm.top_radius = 0.50
		tcm.bottom_radius = 0.50
		tcm.height = 0.35
		tcm.rings = 4
		tank.mesh = tcm
		tank.material_override = tank_mat
		tank.position = Vector3(px, 0.15, -3.8)
		add_child(tank)

	# Asymmetric cargo container (only on left side — "salvaged" feel)
	var crate_mat := _hull_emissive_material(
		Color(0.32, 0.28, 0.20), Color(0.40, 0.36, 0.28), 0.04, 0.85, 0.15)
	var crate_strap := _emissive_material(Color(0.16, 0.14, 0.10),
		Color(0.85, 0.65, 0.30), 0.4)
	_box(Vector3(-3.8, 0.32, 5.5), Vector3(1.4, 0.50, 1.6),
		crate_mat, self, false)
	_box(Vector3(-3.8, 0.62, 5.5), Vector3(1.5, 0.04, 0.10),
		crate_strap, self, false)
	_box(Vector3(-3.8, 0.62, 5.0), Vector3(1.5, 0.04, 0.10),
		crate_strap, self, false)

	# Maintenance hatches — small round caps (cylinders viewed top-down = circles)
	var hatch_mat := _hull_emissive_material(
		Color(0.18, 0.21, 0.24), Color(0.30, 0.35, 0.40), 0.04, 0.65, 0.45)
	for hp in [Vector3(-3.5, 0.05, 1.0), Vector3(3.5, 0.05, 1.0),
			Vector3(-2.8, 0.05, 7.0), Vector3(3.0, 0.05, 7.0)]:
		var hatch := MeshInstance3D.new()
		var hcm := CylinderMesh.new()
		hcm.top_radius = 0.42
		hcm.bottom_radius = 0.42
		hcm.height = 0.10
		hcm.rings = 2
		hatch.mesh = hcm
		hatch.material_override = hatch_mat
		hatch.position = hp
		add_child(hatch)

	# Port/starboard nav lights — small emissive points along the silhouette
	var nav_r := _emissive_material(Color(0.10, 0.03, 0.03),
		Color(1.0, 0.20, 0.20), 6.0)
	var nav_g := _emissive_material(Color(0.03, 0.10, 0.05),
		Color(0.30, 1.0, 0.40), 6.0)
	_box(Vector3(-5.5, 0.10, -1.0), Vector3(0.18, 0.08, 0.18),
		nav_r, self, false)
	_box(Vector3( 5.5, 0.10, -1.0), Vector3(0.18, 0.08, 0.18),
		nav_g, self, false)

	# Antenna mast (single, asymmetric — only one for the salvaged feel)
	var mast_pole := _hull_emissive_material(
		Color(0.18, 0.20, 0.22), Color(0.25, 0.28, 0.32), 0.04, 0.50, 0.60)
	var mast_tip_r := _emissive_material(Color(0.10, 0.04, 0.04),
		Color(1.0, 0.30, 0.20), 5.0)
	# Pole as a thin vertical cylinder
	var mast := MeshInstance3D.new()
	var mcm := CylinderMesh.new()
	mcm.top_radius = 0.06
	mcm.bottom_radius = 0.06
	mcm.height = 1.6
	mcm.rings = 2
	mast.mesh = mcm
	mast.material_override = mast_pole
	mast.position = Vector3(2.2, 0.95, -4.8)
	add_child(mast)
	# Red tip
	_box(Vector3(2.2, 1.78, -4.8), Vector3(0.18, 0.10, 0.18),
		mast_tip_r, self, false)

	# ----- Extra hull detail (visible under any lighting) -----
	# Materials reused
	var deck_seam_mat := _hull_material(Color(0.06, 0.08, 0.10), 0.85, 0.30)
	var pipe_mat := _hull_emissive_material(
		Color(0.26, 0.20, 0.16), Color(0.36, 0.28, 0.22), 0.04, 0.80, 0.30)
	var rcs_mat := _hull_material(Color(0.16, 0.18, 0.20), 0.55, 0.55)
	var rcs_glow := _emissive_material(Color(0.05, 0.07, 0.10),
		Color(0.50, 0.75, 1.0), 1.8)
	var heat_plate_mat := _hull_emissive_material(
		Color(0.28, 0.32, 0.36), Color(0.40, 0.45, 0.50), 0.05, 0.60, 0.55)
	var heat_fin_mat := _hull_material(Color(0.14, 0.16, 0.18), 0.50, 0.60)
	var marking_mat := _hull_emissive_material(
		Color(0.42, 0.36, 0.28), Color(0.55, 0.45, 0.30), 0.04, 0.95, 0.10)
	var airlock_mat := _hull_emissive_material(
		Color(0.22, 0.25, 0.28), Color(0.35, 0.42, 0.48), 0.05, 0.55, 0.55)
	var airlock_ring := _emissive_material(Color(0.10, 0.10, 0.12),
		Color(0.70, 0.85, 1.0), 1.4)

	# Deck panel division seams (etched lines across the hull silhouette)
	for sx in [-3.0, 0.0, 3.0]:
		_box(Vector3(sx, 0.001, 0.0), Vector3(0.04, 0.005, 11.5),
			deck_seam_mat, self, false)
	for sz in [-3.5, 1.5, 4.5]:
		_box(Vector3(0, 0.001, sz), Vector3(9.5, 0.005, 0.04),
			deck_seam_mat, self, false)

	# RCS maneuvering thrusters — 6 small nozzles around the hull
	# Each is a tiny cylinder + emissive cap
	var rcs_positions := [
		Vector3(-5.0, 0.10, -3.0),
		Vector3( 5.0, 0.10, -3.0),
		Vector3(-5.0, 0.10,  3.5),
		Vector3( 5.0, 0.10,  3.5),
		Vector3(-2.0, 0.10, -7.5),
		Vector3( 2.0, 0.10, -7.5),
	]
	for pos in rcs_positions:
		var noz := MeshInstance3D.new()
		var nm := CylinderMesh.new()
		nm.top_radius = 0.13
		nm.bottom_radius = 0.18
		nm.height = 0.20
		nm.rings = 2
		noz.mesh = nm
		noz.material_override = rcs_mat
		noz.position = pos
		add_child(noz)
		# Inner cap with cold blue glow
		_box(pos + Vector3(0, 0.06, 0), Vector3(0.10, 0.04, 0.10),
			rcs_glow, self, false)

	# Heat exchanger panels — visible cooling vents with fin patterns
	for px in [-3.0, 3.0]:
		# Base plate
		_box(Vector3(px, 0.07, 4.4), Vector3(1.6, 0.04, 1.2),
			heat_plate_mat, self, false)
		# Fins running across
		for fy_idx in range(6):
			var fz: float = 4.0 + float(fy_idx) * 0.16
			_box(Vector3(px, 0.13, fz), Vector3(1.5, 0.04, 0.08),
				heat_fin_mat, self, false)

	# Forward docking port / airlock (round, with status ring)
	var airlock := MeshInstance3D.new()
	var acm := CylinderMesh.new()
	acm.top_radius = 0.70
	acm.bottom_radius = 0.70
	acm.height = 0.18
	acm.rings = 2
	airlock.mesh = acm
	airlock.material_override = airlock_mat
	airlock.position = Vector3(0, 0.09, -4.0)
	add_child(airlock)
	# Inner status ring (lit when functional)
	var ring := MeshInstance3D.new()
	var rcm := CylinderMesh.new()
	rcm.top_radius = 0.45
	rcm.bottom_radius = 0.45
	rcm.height = 0.20
	rcm.rings = 2
	ring.mesh = rcm
	ring.material_override = airlock_ring
	ring.position = Vector3(0, 0.10, -4.0)
	add_child(ring)
	# Inner darker center (the hatch itself)
	var hatch_center := MeshInstance3D.new()
	var hccm := CylinderMesh.new()
	hccm.top_radius = 0.32
	hccm.bottom_radius = 0.32
	hccm.height = 0.22
	hccm.rings = 2
	hatch_center.mesh = hccm
	hatch_center.material_override = airlock_mat
	hatch_center.position = Vector3(0, 0.11, -4.0)
	add_child(hatch_center)

	# Conduit pipes running along the hull (thin horizontal cylinders)
	for side_sign in [-1, 1]:
		for pz in [-2.5, 0.5, 3.0]:
			var pipe := MeshInstance3D.new()
			var pcm := CylinderMesh.new()
			pcm.top_radius = 0.06
			pcm.bottom_radius = 0.06
			pcm.height = 0.85
			pcm.rings = 2
			pipe.mesh = pcm
			pipe.material_override = pipe_mat
			pipe.rotation.z = PI / 2.0
			pipe.position = Vector3(side_sign * 4.6, 0.07, pz)
			add_child(pipe)

	# Hull registry markings — amber paint stripe near bow
	# (thin emissive strip suggesting painted-on numbering)
	_box(Vector3(0, 0.005, -7.4), Vector3(2.4, 0.01, 0.12),
		marking_mat, self, false)
	_box(Vector3(0, 0.005, -7.0), Vector3(1.6, 0.01, 0.08),
		marking_mat, self, false)

	# Small equipment crates scattered (asymmetric placement)
	var crate_mat_dark := _hull_emissive_material(
		Color(0.18, 0.18, 0.20), Color(0.28, 0.30, 0.34), 0.04, 0.80, 0.30)
	_box(Vector3(-1.5, 0.18, 7.4), Vector3(0.7, 0.30, 0.7),
		crate_mat_dark, self, false)
	_box(Vector3(1.5, 0.18, 7.5), Vector3(0.7, 0.30, 0.7),
		crate_mat_dark, self, false)
	_box(Vector3(2.5, 0.18, 7.0), Vector3(0.6, 0.25, 0.6),
		crate_mat_dark, self, false)

func _build_floor() -> void:
	# Real PBR hex-plate floor texture; fall back to flat color if missing.
	var floor_mat: Material = _mat_floor if _mat_floor != null \
		else _hull_material(Color(0.05, 0.07, 0.09), 0.6, 0.55)
	_box(Vector3(0, -0.05, 0), Vector3(HALF * 2 + 0.6, 0.1, HALF * 2 + 0.6),
		floor_mat, self, false)

func _build_ceiling() -> void:
	var mat := _hull_material(Color(0.03, 0.04, 0.05), 0.85, 0.1)
	_box(Vector3(0, WALL_H + 0.05, 0), Vector3(HALF * 2 + 0.6, 0.1, HALF * 2 + 0.6),
		mat, self, false)

func _build_outer_walls() -> void:
	# Plain colored material — only the thin top strip is visible from
	# top-down, so the PBR pass isn't worth its GPU cost here.
	var mat: Material = _hull_material(Color(0.085, 0.10, 0.12), 0.55, 0.45)
	# Outer-hull walls are tagged so bullet hits to them register as
	# breach-causing damage. Inner walls / doors stay un-tagged — shooting
	# them is just cosmetic, no air leak.
	# North (-Z)
	_solid_box(Vector3(0, WALL_H / 2.0, -HALF - WALL_T / 2.0),
		Vector3(HALF * 2.0 + WALL_T * 2.0, WALL_H, WALL_T), mat).set_meta("hull_exterior", true)
	# South (+Z)
	_solid_box(Vector3(0, WALL_H / 2.0,  HALF + WALL_T / 2.0),
		Vector3(HALF * 2.0 + WALL_T * 2.0, WALL_H, WALL_T), mat).set_meta("hull_exterior", true)
	# West (-X)
	_solid_box(Vector3(-HALF - WALL_T / 2.0, WALL_H / 2.0, 0),
		Vector3(WALL_T, WALL_H, HALF * 2.0), mat).set_meta("hull_exterior", true)
	# East (+X)
	_solid_box(Vector3( HALF + WALL_T / 2.0, WALL_H / 2.0, 0),
		Vector3(WALL_T, WALL_H, HALF * 2.0), mat).set_meta("hull_exterior", true)

func _build_inner_walls(door_specs: Array = []) -> void:
	# Two inner walls form a cross dividing 4 rooms.
	# Each has a door gap. Build as segments.
	if door_specs.is_empty():
		door_specs = Data.DECKS[current_deck_idx]["doors"]
	# Plain colored — only top strip visible from top-down (see outer walls).
	var mat: Material = _hull_material(Color(0.10, 0.115, 0.135), 0.55, 0.45)
	# The middle wall is split into two pieces around the lift atrium so the
	# crew can walk diagonally into the central pad from any corner room.
	var atrium: float = Data.LIFT_ATRIUM_HALF
	# Vertical inner wall (runs along Z axis at X=0). Door gaps at z=±2.5.
	# Atrium gap at z=[-atrium, +atrium] around the lift.
	var z_segments := [
		[-HALF, -2.5 - DOOR_W / 2.0],
		[-2.5 + DOOR_W / 2.0, -atrium],
		[ atrium, 2.5 - DOOR_W / 2.0],
		[ 2.5 + DOOR_W / 2.0,  HALF],
	]
	for seg in z_segments:
		var z_a: float = seg[0]
		var z_b: float = seg[1]
		var center_z: float = (z_a + z_b) / 2.0
		var length: float = z_b - z_a
		if length > 0.01:
			_solid_box(Vector3(0, WALL_H / 2.0, center_z),
				Vector3(WALL_T, WALL_H, length), mat)
	# Horizontal inner wall (runs along X axis at Z=0). Door gaps at x=±2.5.
	# Atrium gap at x=[-atrium, +atrium] around the lift.
	var x_segments := [
		[-HALF, -2.5 - DOOR_W / 2.0],
		[-2.5 + DOOR_W / 2.0, -atrium],
		[ atrium, 2.5 - DOOR_W / 2.0],
		[ 2.5 + DOOR_W / 2.0,  HALF],
	]
	for seg in x_segments:
		var x_a: float = seg[0]
		var x_b: float = seg[1]
		var center_x: float = (x_a + x_b) / 2.0
		var length: float = x_b - x_a
		if length > 0.01:
			_solid_box(Vector3(center_x, WALL_H / 2.0, 0),
				Vector3(length, WALL_H, WALL_T), mat)
	# Door floor sills only (thin amber threshold strips — don't cover the door
	# from top-down view because they're flush with the floor)
	var sill_mat := _emissive_material(Color(0.15, 0.18, 0.22),
		Color(0.95, 0.60, 0.25), 0.4)
	for door_z in [-2.5, 2.5]:
		_box(Vector3(0, 0.02, door_z),
			Vector3(WALL_T + 0.3, 0.04, DOOR_W + 0.1),
			sill_mat, self, false)
	for door_x in [-2.5, 2.5]:
		_box(Vector3(door_x, 0.02, 0),
			Vector3(DOOR_W + 0.1, 0.04, WALL_T + 0.3),
			sill_mat, self, false)

	# Build the actual sliding doors (gray slabs that open when crew approaches)
	_build_doors(door_specs)

func _build_rooms_and_lights(rooms: Array = []) -> void:
	if rooms.is_empty():
		rooms = Data.DECKS[current_deck_idx]["rooms"]
	for r in rooms:
		var center: Vector3 = r["center"]
		var accent: Color = r["accent"]
		# Light source only — no visible fixture mesh (it blocks the top-down view).
		# Lighting pass: dimmer + smaller range than before so each room reads as
		# a pool of light in a darker context (horror-appropriate). Accent color
		# retains more of its tint (lerp 0.20 toward white instead of 0.40), so
		# rooms stay visually distinct without being washed out.
		var light := _omni(
			Vector3(center.x, WALL_H - 0.4, center.z),
			accent.lerp(Color.WHITE, 0.30),
			3.6,    # close to original 3.5; volumetrics + AO carry the atmosphere
			6.8,
			true)
		# Boost interaction with the volumetric fog so light shafts read more
		# clearly from above. Subtle god-rays from each room light.
		light.light_volumetric_fog_energy = 1.4
		ambient_lights.append(light)
		# Materialize the per-system equipment offsets into absolute world
		# positions so combat code can resolve "nearest equipment in room"
		# without re-walking the props graph.
		var sys: String = r["system"]
		var eq_world: Array = []
		var offsets: Array = Data.EQUIPMENT_OFFSETS.get(sys, [])
		for off in offsets:
			eq_world.append(center + Vector3(off.x, 0.06, off.z))
		rooms_built.append({
			"id": r["id"],
			"center": center,
			"accent": accent,
			"system": r["system"],
			"light": light,
			"equipment": eq_world,
		})

func _build_props() -> void:
	for r in rooms_built:
		var c: Vector3 = r["center"]
		var accent: Color = r["accent"]
		match r["system"]:
			"pilot":
				# Console: housing + a real textured screen face. Uses the
				# planet-orbit screen texture if available — the bridge is
				# the only place "what's out there" reads diegetically.
				var case_mat := _hull_material(Color(0.06, 0.07, 0.09), 0.4, 0.5)
				_box(c + Vector3(0, 0.45, -1.6), Vector3(2.0, 0.9, 0.5), case_mat)
				var bridge_screen := StandardMaterial3D.new()
				bridge_screen.roughness = 0.15
				bridge_screen.metallic = 0.05
				bridge_screen.emission_enabled = true
				bridge_screen.albedo_color = Color(0.05, 0.08, 0.10)
				bridge_screen.emission = accent.lerp(Color(0.4, 0.85, 1.0), 0.3)
				bridge_screen.emission_energy_multiplier = 2.5
				# Flat-ish panel tilted slightly toward player on the console top.
				_box(c + Vector3(0, 0.85, -1.55), Vector3(1.8, 0.05, 0.4),
					bridge_screen, self, false)
				# Pilot chair (just a tall box)
				_box(c + Vector3(0, 0.5, 0.2), Vector3(0.6, 1.0, 0.6),
					_hull_material(Color(0.10, 0.10, 0.12), 0.65, 0.2))
			"engines":
				# Clean machinery_device variant — engineering's working
				# drive, not yet rusted out.
				var eng_drive := _spawn_machinery_device(_build_target, false, 0.6)
				eng_drive.position = c + Vector3(0, 0.0, 0)
				# Two scattered parts on the floor near the drive — looks
				# like someone was mid-repair when things went wrong.
				_scatter_part(c + Vector3(1.6, 0.0, 1.2), 0, 0.7)
				_scatter_part(c + Vector3(-1.4, 0.0, 1.6), 1, -1.2)
				# Hot amber glow point light — same volumetric anchor as before.
				var rlight := OmniLight3D.new()
				rlight.position = c + Vector3(0, 1.0, 0)
				rlight.light_color = Color(1.0, 0.55, 0.22)
				rlight.light_energy = 2.5
				rlight.omni_range = 3.5
				rlight.shadow_enabled = false
				add_child(rlight)
				# Tool rack along the wall — lootable, 2 parts.
				var rack_mat := _hull_material(Color(0.16, 0.14, 0.11), 0.78, 0.25)
				var rack_dot := _emissive_material(Color(0.16, 0.12, 0.06),
					Color(0.95, 0.62, 0.22), 2.4)
				var eng_rack: Area3D = _make_loot_cache(
					c + Vector3(-1.6, 0.85, -0.4),
					{"parts": 2}, "loot tool rack", 0.13)
				_box(Vector3.ZERO, Vector3(0.18, 1.4, 0.5), rack_mat, eng_rack, false)
				for ry in [-0.45, 0.0, 0.45]:
					_box(Vector3(-0.10, ry, 0), Vector3(0.04, 0.08, 0.4),
						rack_dot, eng_rack, false)
				(eng_rack as Object).set("emissive_to_dim", rack_dot)
				# Shields control podium — floor-standing, screen on top.
				_place_subsystem_console(
					c + Vector3(1.6, 0.0, -1.0),
					"shields", "Shields", Color(0.55, 0.85, 1.0))
				# Shields service panel — repair point (separate from console).
				_place_equipment_panel(
					c + Vector3(1.6, 0.0, -1.7),
					"shields", "Shields", Color(0.55, 0.85, 1.0))
			"medbay":
				# Bunk + cold teal monitor
				var bunk_mat := _hull_material(Color(0.10, 0.11, 0.13), 0.85, 0.05)
				_box(c + Vector3(0, 0.25, 1.6), Vector3(2.0, 0.5, 0.9), bunk_mat)
				var pad_mat := _emissive_material(Color(0.10, 0.16, 0.18),
					Color(0.40, 0.85, 0.90), 0.6)
				_box(c + Vector3(0, 0.51, 1.6), Vector3(1.9, 0.04, 0.8), pad_mat, self, false)
				# Vital monitor on wall — MonitorDisplay texture if loaded.
				var mon_mat := StandardMaterial3D.new()
				mon_mat.roughness = 0.18
				mon_mat.metallic = 0.05
				mon_mat.emission_enabled = true
				mon_mat.albedo_color = Color(0.05, 0.10, 0.12)
				mon_mat.emission = Color(0.40, 0.95, 0.85)
				mon_mat.emission_energy_multiplier = 2.4
				_box(c + Vector3(-1.6, 1.6, 1.6), Vector3(0.05, 0.6, 0.8), mon_mat, self, false)
				# Self-patch interactable hovering at the bunk — costs 1
				# medbay supply, fully restores crew_hp. Player must walk
				# back to medbay to heal (no in-field self-stim).
				var bunk_patch: Area3D = SelfPatchScript.new()
				bunk_patch.sensor_radius = 0.15
				bunk_patch.position = c + Vector3(0, 0.55, 1.6)
				_build_target.add_child(bunk_patch)
				# Medical cabinet on the wall — lootable, 2 medbay supplies.
				# Green_med tint per the medbay accent family.
				var med_cab_body := _hull_material(Color(0.10, 0.13, 0.12), 0.6, 0.30)
				var med_cab_strip := _emissive_material(Color(0.08, 0.16, 0.14),
					Color(0.55, 0.95, 0.85), 2.0)
				var med_cab: Area3D = _make_loot_cache(
					c + Vector3(1.6, 1.3, 1.4),
					{"medbay": 2}, "loot med cabinet", 0.11)
				_box(Vector3.ZERO, Vector3(0.10, 0.6, 0.5), med_cab_body, med_cab, false)
				_box(Vector3(-0.06, 0, 0), Vector3(0.02, 0.5, 0.4), med_cab_strip, med_cab, false)
				(med_cab as Object).set("emissive_to_dim", med_cab_strip)
			"weapons":
				# Workbench + scattered crate
				var bench_mat := _hull_material(Color(0.09, 0.09, 0.10), 0.65, 0.4)
				_box(c + Vector3(0, 0.5, -1.6), Vector3(2.0, 0.6, 0.7), bench_mat)
				# Toolbar with red status lights
				# (Style note: these are diegetic nav-style indicators on the
				# bench, not threat alarms — the workshop accent palette
				# already leans amber_hot / rust, which is the right read.)
				var led_mat := _emissive_material(Color(0.15, 0.05, 0.05),
					Color(1.0, 0.30, 0.20), 3.0)
				for ix in [-0.8, -0.4, 0.0, 0.4, 0.8]:
					_box(c + Vector3(ix, 0.85, -1.65),
						Vector3(0.08, 0.08, 0.04), led_mat, null, false)
				# Toolbox (lootable: 2 parts, 1 scrap) — sits on the bench.
				var tb_cache: Area3D = _make_loot_cache(
					c + Vector3(0.7, 0.92, -1.6),
					{"parts": 2, "scrap": 1}, "loot toolbox", 0.11)
				var tb_body_mat := _hull_material(Color(0.16, 0.12, 0.07), 0.7, 0.30)
				var tb_strip_mat := _emissive_material(Color(0.18, 0.12, 0.06),
					Color(0.95, 0.62, 0.22), 2.2)
				_box(Vector3.ZERO, Vector3(0.55, 0.18, 0.32), tb_body_mat, tb_cache, false)
				_box(Vector3(0, 0.10, 0), Vector3(0.50, 0.04, 0.28), tb_strip_mat, tb_cache, false)
				(tb_cache as Object).set("emissive_to_dim", tb_strip_mat)
				# Loose crate (lootable: 1 part).
				var crate_mat := _hull_material(Color(0.12, 0.10, 0.08), 0.85, 0.1)
				var w_crate_cache: Area3D = _make_loot_cache(
					c + Vector3(1.2, 0.4, 1.2),
					{"parts": 1}, "loot crate", 0.11)
				_box(Vector3.ZERO, Vector3(0.7, 0.8, 0.7), crate_mat, w_crate_cache)
				var w_crate_dot := _emissive_material(Color(0.12, 0.10, 0.08),
					Color(0.85, 0.55, 0.20), 1.5)
				_box(Vector3(0, 0.42, 0), Vector3(0.18, 0.04, 0.18), w_crate_dot, w_crate_cache, false)
				(w_crate_cache as Object).set("emissive_to_dim", w_crate_dot)
			"quarters":
				# Two side-by-side bunks (sleeping)
				var bunk_mat := _hull_material(Color(0.10, 0.11, 0.13), 0.85, 0.05)
				_box(c + Vector3(-0.7, 0.25, -1.5),
					Vector3(0.9, 0.5, 1.8), bunk_mat)
				_box(c + Vector3(0.7, 0.25, -1.5),
					Vector3(0.9, 0.5, 1.8), bunk_mat)
				var pad_mat := _emissive_material(Color(0.16, 0.12, 0.10),
					Color(0.95, 0.62, 0.32), 0.4)
				_box(c + Vector3(-0.7, 0.51, -1.5),
					Vector3(0.85, 0.04, 1.7), pad_mat, null, false)
				_box(c + Vector3(0.7, 0.51, -1.5),
					Vector3(0.85, 0.04, 1.7), pad_mat, null, false)
				# Personal lockers (two, lootable). Crew's pockets — small
				# scrap and a private medbay stash each.
				var locker_mat := _hull_material(Color(0.18, 0.14, 0.10), 0.75, 0.25)
				var locker_strip_a := _emissive_material(Color(0.18, 0.14, 0.10),
					Color(0.95, 0.62, 0.32), 1.8)
				var locker_strip_b := _emissive_material(Color(0.18, 0.14, 0.10),
					Color(0.95, 0.62, 0.32), 1.8)
				var locker_a: Area3D = _make_loot_cache(
					c + Vector3(-0.45, 0.7, 1.5),
					{"scrap": 1, "medbay": 1}, "loot locker", 0.11)
				_box(Vector3.ZERO, Vector3(0.9, 1.4, 0.3), locker_mat, locker_a)
				_box(Vector3(0, 0.55, 0.16), Vector3(0.78, 0.04, 0.04),
					locker_strip_a, locker_a, false)
				(locker_a as Object).set("emissive_to_dim", locker_strip_a)
				var locker_b: Area3D = _make_loot_cache(
					c + Vector3(0.45, 0.7, 1.5),
					{"scrap": 1, "medbay": 1}, "loot locker", 0.11)
				_box(Vector3.ZERO, Vector3(0.9, 1.4, 0.3), locker_mat, locker_b)
				_box(Vector3(0, 0.55, 0.16), Vector3(0.78, 0.04, 0.04),
					locker_strip_b, locker_b, false)
				(locker_b as Object).set("emissive_to_dim", locker_strip_b)
			"power":
				# Rusted machinery_device — bigger scale than engineering.
				# The dying hauler's main reactor reads as run-down per the
				# style guide's salvage/weathering family.
				var reactor_drive := _spawn_machinery_device(_build_target, true, 0.85)
				reactor_drive.position = c + Vector3(0, 0.0, 0)
				# Scattered parts — the reactor's been bleeding components.
				_scatter_part(c + Vector3(1.5, 0.0, -1.4), 2, 0.4)
				_scatter_part(c + Vector3(-1.6, 0.0, 1.4), 3, 2.1)
				# Hot point light — at reactor center.
				var rl := OmniLight3D.new()
				rl.position = c + Vector3(0, 1.2, 0)
				rl.light_color = Color(1.0, 0.40, 0.15)
				rl.light_energy = 3.0
				rl.omni_range = 4.0
				rl.shadow_enabled = false
				_build_target.add_child(rl)
				# Spare fuel canister — lootable, 1 fuel.
				var can_body := _hull_material(Color(0.12, 0.09, 0.07), 0.7, 0.35)
				var can_stripe := _emissive_material(Color(0.18, 0.10, 0.04),
					Color(0.95, 0.55, 0.18), 2.6)
				var fuel_cache: Area3D = _make_loot_cache(
					c + Vector3(1.5, 0.45, 1.5),
					{"fuel": 1}, "loot fuel can", 0.11)
				var can_mi := MeshInstance3D.new()
				var can_mesh := CylinderMesh.new()
				can_mesh.top_radius = 0.20
				can_mesh.bottom_radius = 0.20
				can_mesh.height = 0.85
				can_mi.mesh = can_mesh
				can_mi.material_override = can_body
				fuel_cache.add_child(can_mi)
				_box(Vector3(0, 0.10, 0.20), Vector3(0.34, 0.10, 0.02),
					can_stripe, fuel_cache, false)
				(fuel_cache as Object).set("emissive_to_dim", can_stripe)
				# Unified lighting podium — controls BOTH interior + exterior
				# circuits from one screen. Per-room INT toggles and EXT
				# nav segments live inside the popup.
				_place_subsystem_console(
					c + Vector3(-1.6, 0.0, 0.0),
					"lights", "Lighting",
					Color(0.92, 0.82, 0.50))
				_place_equipment_panel(
					c + Vector3(1.7, 0.0, 0.0),
					"lights", "Lighting",
					Color(0.92, 0.82, 0.50))
			"oxygen":
				# Filter cabinet wall-mounted, green_med tint. Lootable —
				# 1 medbay (a respirator kit) + 1 part (spare filter).
				var oxy_body := _hull_material(Color(0.10, 0.14, 0.12), 0.65, 0.30)
				var oxy_strip := _emissive_material(Color(0.08, 0.16, 0.14),
					Color(0.55, 0.95, 0.85), 2.0)
				var oxy_cab: Area3D = _make_loot_cache(
					c + Vector3(-1.6, 1.0, -0.6),
					{"medbay": 1, "parts": 1}, "loot filter cabinet", 0.13)
				_box(Vector3.ZERO, Vector3(0.10, 0.8, 0.6), oxy_body, oxy_cab, false)
				_box(Vector3(0.06, 0, 0), Vector3(0.02, 0.7, 0.5), oxy_strip, oxy_cab, false)
				(oxy_cab as Object).set("emissive_to_dim", oxy_strip)
				# Recycler housing on the floor — non-lootable visual anchor,
				# also where the SubsystemRepair node will live (Unit 6).
				var housing_mat := _hull_material(Color(0.12, 0.15, 0.14), 0.6, 0.35)
				_box(c + Vector3(0, 0.5, 1.5), Vector3(1.2, 1.0, 0.7), housing_mat)
				var vent_mat := _emissive_material(Color(0.06, 0.12, 0.10),
					Color(0.50, 0.90, 0.80), 0.8)
				_box(c + Vector3(0, 0.92, 1.5), Vector3(1.0, 0.04, 0.55),
					vent_mat, null, false)
				# Two podiums flanking the recycler housing — life_support
				# (heating, pressure) and o2_recycler (atmo scrub).
				_place_subsystem_console(
					c + Vector3(-1.5, 0.0, 0.6),
					"life_support", "life support",
					Color(0.55, 0.95, 0.85))
				_place_subsystem_console(
					c + Vector3(1.5, 0.0, 0.6),
					"o2_recycler", "o2 recycler",
					Color(0.55, 0.95, 0.85))
				# Service panels — back wall of the room.
				_place_equipment_panel(
					c + Vector3(-1.5, 0.0, -1.7),
					"life_support", "life support",
					Color(0.55, 0.95, 0.85))
				_place_equipment_panel(
					c + Vector3(1.5, 0.0, -1.7),
					"o2_recycler", "o2 recycler",
					Color(0.55, 0.95, 0.85))
			"cargo":
				# Scattered parts in the corner — overflow from spilled crates.
				_scatter_part(c + Vector3(1.7, 0.0, -1.7), 4, -0.5)
				_scatter_part(c + Vector3(-1.7, 0.0, -1.5), 5, 1.8)
				# 2x2 stack of lootable scifi crates (real PBR meshes).
				# Alternating between the crate / crate_2 variants from the
				# asset so the cargo bay isn't four identical boxes.
				var crate_contents := [
					{"scrap": 2},
					{"scrap": 1},
					{"parts": 1},
					{"fuel": 1},
				]
				const CRATE_SCALE := 0.55
				var ci: int = 0
				for cx_off in [-0.8, 0.8]:
					for cz_off in [-0.8, 0.8]:
						var cargo_cache: Area3D = _make_loot_cache(
							c + Vector3(cx_off, 0.0, cz_off),
							crate_contents[ci], "loot crate", 0.13)
						_spawn_scifi_crate(cargo_cache, ci % 2, CRATE_SCALE)
						# Small amber LED on top — diegetic "ready to loot"
						# indicator. Dims to dark on completion via the
						# LootCache.emissive_to_dim hook.
						var cdot := _emissive_material(Color(0.16, 0.13, 0.08),
							Color(0.95, 0.62, 0.22), 2.2)
						_box(Vector3(0, 0.85, 0), Vector3(0.12, 0.03, 0.12),
							cdot, cargo_cache, false)
						(cargo_cache as Object).set("emissive_to_dim", cdot)
						ci += 1

func _build_doors(door_specs: Array = []) -> void:
	# Each door is a Node3D containing two half-slabs that slide apart when
	# the crew approaches. Doors have HP — the status LED color fades
	# green→amber→red→off based on health (set via update_door_hp()).
	if door_specs.is_empty():
		door_specs = Data.DECKS[current_deck_idx]["doors"]
	for idx in range(door_specs.size()):
		var spec: Dictionary = door_specs[idx]
		var door_root := Node3D.new()
		door_root.position = spec["pos"]
		_build_target.add_child(door_root)
		# Two half-slabs that slide apart along the wall's length.
		# Uses the PBR wallpanel2 material if loaded; fallback emissive
		# hull material otherwise.
		var slab_door_mat: Material = _mat_door if _mat_door != null \
			else _hull_emissive_material(Color(0.42, 0.46, 0.50), Color(0.50, 0.58, 0.62), 0.06, 0.55, 0.45)
		# Status LED material — color encodes door hp.
		# Each door gets its OWN material instance so we can fade colors
		# independently.
		var trim_mat := _emissive_material(Color(0.18, 0.22, 0.18),
			Color(0.30, 1.0, 0.40), 0.8)
		var halves := []
		# Door size: 0.8m per half along wall axis, 2.4m tall, WALL_T+0.1 thick.
		# Each half is an AnimatableBody3D (kinematic body that interacts with
		# CharacterBody3D crew) containing both the visible slab mesh and its
		# matching BoxShape3D collider. Moves under script control via the
		# existing _apply_door_pose; physics engine sees the motion correctly.
		# Door index this iteration will append to. Tagged on each half so
		# raycasts (flamethrower, future weapons) can identify the door
		# they hit and damage it via Ship.damage_door(idx, amount).
		var this_door_idx: int = doors.size()
		for sign_dir in [-1.0, 1.0]:
			var half := AnimatableBody3D.new()
			half.set_meta("door_idx", this_door_idx)
			var slab_size: Vector3
			if spec["axis"] == "vert":
				# Wall runs along Z. Door spans Z, slides in Z.
				slab_size = Vector3(WALL_T + 0.05, 2.4, 0.8)
				half.position = Vector3(0, 1.2, sign_dir * 0.4)
			else:
				# Horizontal wall — door spans X, slides in X.
				slab_size = Vector3(0.8, 2.4, WALL_T + 0.05)
				half.position = Vector3(sign_dir * 0.4, 1.2, 0)
			# Visible slab
			var slab_mesh := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = slab_size
			slab_mesh.mesh = bm
			slab_mesh.material_override = slab_door_mat
			slab_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			half.add_child(slab_mesh)
			# Collision shape — matches the slab exactly.
			var col := CollisionShape3D.new()
			var bshape := BoxShape3D.new()
			bshape.size = slab_size
			col.shape = bshape
			half.add_child(col)
			door_root.add_child(half)
			halves.append(half)
			# Status LED on the TOP edge of the slab (visible from above as a
			# thin amber line right where the two halves meet when closed).
			var trim := MeshInstance3D.new()
			var tm := BoxMesh.new()
			if spec["axis"] == "vert":
				tm.size = Vector3(WALL_T + 0.06, 0.04, 0.05)
				trim.mesh = tm
				trim.position = Vector3(0, 2.42, sign_dir * 0.025)
			else:
				tm.size = Vector3(0.05, 0.04, WALL_T + 0.06)
				trim.mesh = tm
				trim.position = Vector3(sign_dir * 0.025, 2.42, 0)
			trim.material_override = trim_mat
			trim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			door_root.add_child(trim)
		doors.append({
			"root": door_root,
			"halves": halves,
			"axis": spec["axis"],
			"openness": 0.0,        # 0=closed, 1=open
			"target_openness": 0.0,
			"rooms": [spec["a"], spec["b"]],
			"world_pos": spec["pos"],
			"hp": 1.0,              # 0=broken, 1=full
			"trim_mat": trim_mat,   # so we can update the LED color
		})
		_update_door_health_visual(doors[doors.size() - 1])
		# DoorRepair Interactable — sits at the door, sensor reaches into
		# both adjacent rooms so the player can be on either side.
		var d_repair: Area3D = DoorRepairScript.new()
		d_repair.sensor_radius = 0.18
		(d_repair as Object).set("ship", self)
		(d_repair as Object).set("door_idx", idx)
		door_root.add_child(d_repair)
		# Update room graph
		if not room_graph.has(spec["a"]): room_graph[spec["a"]] = []
		if not room_graph.has(spec["b"]): room_graph[spec["b"]] = []
		room_graph[spec["a"]].append({ "to": spec["b"], "door": idx })
		room_graph[spec["b"]].append({ "to": spec["a"], "door": idx })

# ---- Path-finding ----

# Returns: array of Vector3 waypoints from start_room to end_room. Empty if
# no path or rooms not found.
func path_between(start_room: String, end_room: String) -> Array:
	if start_room == end_room:
		return [room_center(end_room)]
	# BFS
	var queue: Array = [[start_room]]
	var visited: Dictionary = {start_room: true}
	var found_path: Array = []
	while not queue.is_empty():
		var path: Array = queue.pop_front()
		var node: String = path[path.size() - 1]
		if node == end_room:
			found_path = path
			break
		for edge in room_graph.get(node, []):
			var nxt: String = edge["to"]
			if visited.has(nxt): continue
			visited[nxt] = true
			var new_path: Array = path.duplicate()
			new_path.append(nxt)
			queue.append(new_path)
	if found_path.is_empty():
		return []
	# Convert room sequence into waypoint sequence:
	# room_a → door_between(a,b) → room_b → door_between(b,c) → room_c → ...
	var waypoints: Array = []
	for i in range(found_path.size() - 1):
		var a: String = found_path[i]
		var b: String = found_path[i + 1]
		# Find door between a and b
		for edge in room_graph.get(a, []):
			if edge["to"] == b:
				var d: Dictionary = doors[edge["door"]]
				waypoints.append(d["world_pos"])
				break
	waypoints.append(room_center(end_room))
	return waypoints

# ---- Door interaction ----

func _process(delta: float) -> void:
	# Three lighting modes driven by power state:
	#   STABLE   — all lights at nominal
	#   STRAINED — mostly on, occasional brief dropouts (chaos < 1.5)
	#   CRITICAL — mostly DARK, brief startling flashes (chaos >= 1.5)
	# Critical is meant to feel like the lights are dead and something on
	# board is hot-wiring them for half-second glimpses.
	var chaos: float = PowerManager.chaos_level()
	if chaos >= 1.5:
		_apply_critical_lighting(delta)
	elif chaos > 0.0:
		_apply_strained_lighting(delta, chaos)
	else:
		_apply_stable_lighting(delta)
	# Door open/close based on watched actor proximity. Also detect the
	# 0→1 transition so listeners (voice monologue, threat audio) can react.
	if watched_actor != null:
		var actor_pos: Vector3 = watched_actor.position
		for d in doors:
			var dist: float = actor_pos.distance_to(d["world_pos"])
			var new_target: float = 1.0 if dist < 1.6 else 0.0
			var prev_target: float = d.get("target_openness", 0.0)
			if prev_target == 0.0 and new_target == 1.0:
				door_started_opening.emit()
			d["target_openness"] = new_target
	# Smoothly interpolate door openness
	for d in doors:
		var current: float = d["openness"]
		var target: float = d["target_openness"]
		var step: float = delta * 4.0  # ~0.25s open/close
		if current < target:
			d["openness"] = min(target, current + step)
		elif current > target:
			d["openness"] = max(target, current - step)
		_apply_door_pose(d)

func _apply_door_pose(d: Dictionary) -> void:
	var halves: Array = d["halves"]
	var openness: float = d["openness"]
	# Each half slides outward by up to 0.8m
	var slide: float = openness * 0.85
	for i in range(halves.size()):
		var half: Node3D = halves[i]
		var sign_dir: float = -1.0 if i == 0 else 1.0
		if d["axis"] == "vert":
			half.position.z = sign_dir * (0.4 + slide)
		else:
			half.position.x = sign_dir * (0.4 + slide)

# ---- Door health ----

func update_door_hp(door_idx: int, hp: float) -> void:
	if door_idx < 0 or door_idx >= doors.size(): return
	doors[door_idx]["hp"] = clamp(hp, 0.0, 1.0)
	_update_door_health_visual(doors[door_idx])

func damage_door(door_idx: int, amount: float = 0.15) -> void:
	if door_idx < 0 or door_idx >= doors.size(): return
	update_door_hp(door_idx, doors[door_idx]["hp"] - amount)
	_emit_spark_burst(doors[door_idx]["world_pos"] + Vector3(0, 1.2, 0))

# ---- Damage sparks (one-shot burst) ----

func _emit_spark_burst(pos: Vector3) -> void:
	var p := GPUParticles3D.new()
	p.amount = 24
	p.lifetime = 0.6
	p.one_shot = true
	p.explosiveness = 0.95
	p.position = pos
	p.process_material = _spark_process_material()
	p.draw_pass_1 = _spark_mesh()
	add_child(p)
	p.restart()
	# Self-destruct after the burst finishes
	get_tree().create_timer(1.2).timeout.connect(func():
		if is_instance_valid(p): p.queue_free())

func _spark_process_material() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 80.0
	m.initial_velocity_min = 1.8
	m.initial_velocity_max = 4.5
	m.gravity = Vector3(0, -3.5, 0)
	m.scale_min = 0.05
	m.scale_max = 0.12
	var g := Gradient.new()
	g.add_point(0.00, Color(1.0, 0.95, 0.55, 1.0))
	g.add_point(0.40, Color(1.0, 0.65, 0.18, 0.85))
	g.add_point(1.00, Color(0.6, 0.10, 0.05, 0.0))
	var gt := GradientTexture1D.new()
	gt.gradient = g
	m.color_ramp = gt
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	m.emission_sphere_radius = 0.12
	return m

func _spark_mesh() -> SphereMesh:
	var s := SphereMesh.new()
	s.radius = 0.06
	s.height = 0.12
	s.radial_segments = 6
	s.rings = 3
	var sm := StandardMaterial3D.new()
	sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	sm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	sm.vertex_color_use_as_albedo = true
	sm.albedo_color = Color(1.0, 0.8, 0.4)
	s.material = sm
	return s

func _update_door_health_visual(d: Dictionary) -> void:
	# Smooth fade green → amber → red → off via HSV.
	# hp=1.0 -> hue 0.33 (green), hp=0.0 -> hue 0.0 (red), then emission off.
	# Saturation 1.0 so the color stays pure under bloom (no white dilution).
	var hp: float = d["hp"]
	var mat: StandardMaterial3D = d["trim_mat"]
	if hp <= 0.0:
		mat.emission_enabled = false
		return
	mat.emission_enabled = true
	var hue: float = lerpf(0.0, 0.33, hp)  # red at 0, green at 1
	mat.emission = Color.from_hsv(hue, 1.0, 1.0)
	# Energy dims as hp goes very low (last 15% fades to flicker).
	var energy: float = 0.8
	if hp < 0.15:
		energy = lerpf(0.0, 0.8, hp / 0.15)
	mat.emission_energy_multiplier = energy

# ---- Exterior light ----

func _build_exterior_light() -> void:
	# Exterior light is now a fleet of OmniLight3Ds attached to each edge dot
	# in _build_hull_exterior(). No central DirectionalLight.
	pass

# ---- Lift pad + deck switching ----

func _build_lift_pad() -> void:
	lift_pad = MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.65
	cm.bottom_radius = 0.65
	cm.height = 0.05
	cm.rings = 1
	cm.radial_segments = 24
	lift_pad.mesh = cm
	var mat := _emissive_material(Color(0.05, 0.10, 0.15),
		Color(0.30, 0.80, 1.0), 1.6)
	lift_pad.material_override = mat
	lift_pad.position = Data.LIFT_POS + Vector3(0, 0.035, 0)
	lift_pad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(lift_pad)

func switch_deck(idx: int) -> bool:
	if idx < 0 or idx >= _decks.size(): return false
	if idx == current_deck_idx: return false
	_decks[current_deck_idx]["root"].visible = false
	_apply_deck_collision(current_deck_idx, false)
	current_deck_idx = idx
	_decks[current_deck_idx]["root"].visible = true
	_apply_deck_collision(current_deck_idx, true)
	GameState.log_message.emit("Lift → %s" % _decks[idx]["info"]["name"])
	return true

func _apply_deck_collision(deck_idx: int, active: bool) -> void:
	# Walk the deck root subtree and enable/disable collision on every
	# CollisionObject3D. Hiding a deck (visible=false) doesn't disable physics
	# — without this, inactive deck walls/doors still block the crew.
	if deck_idx < 0 or deck_idx >= _decks.size(): return
	_set_collision_recursive(_decks[deck_idx]["root"], active)

func _set_collision_recursive(node: Node, active: bool) -> void:
	if node is Area3D:
		# Sensor area (e.g. Interactable). Don't touch its configured
		# collision_layer / mask — that would break the InteractableScript
		# layer assignment. Just gate detectability via monitorable so a
		# hidden deck's caches don't drive the prompt.
		(node as Area3D).monitorable = active
	elif node is CollisionObject3D:
		# Physical blockers (walls, door slabs) — toggle them so an inactive
		# deck doesn't keep blocking the crew through the floor.
		var co: CollisionObject3D = node
		co.collision_layer = 1 if active else 0
		co.collision_mask = 1 if active else 0
	for child in node.get_children():
		_set_collision_recursive(child, active)

func cycle_deck() -> bool:
	if _decks.size() < 2: return false
	var next_idx: int = (current_deck_idx + 1) % _decks.size()
	return switch_deck(next_idx)

func current_deck_name() -> String:
	if _decks.size() > current_deck_idx:
		return _decks[current_deck_idx]["info"]["name"]
	return ""

func player_at_lift() -> bool:
	if watched_actor == null: return true
	var p: Vector3 = watched_actor.position
	var diff := Vector2(p.x - Data.LIFT_POS.x, p.z - Data.LIFT_POS.z)
	return diff.length() <= Data.LIFT_RADIUS

# ---- Shield bubble ----

func _build_shield_bubble() -> void:
	# Shields exist as a power-system entity but have no always-on visual.
	# When the shield is hit, shield_impact(world_pos) spawns a one-shot
	# arc burst at the impact location.
	pass

# ---- Shield impact (called on every hit landing on the shield) ----

func shield_impact(world_pos: Vector3) -> void:
	# Power-state gate: no shield = no arc.
	if not PowerManager.is_active("shields"): return

	# Two one-shot emitters at the same point: a flash + radiating streaks.
	# Both self-destruct after their effect plays out.

	# Central flash — expanding bright sphere that fades quickly.
	var flash := GPUParticles3D.new()
	flash.amount = 5
	flash.lifetime = 0.25
	flash.one_shot = true
	flash.explosiveness = 1.0
	flash.position = world_pos
	flash.process_material = _shield_flash_material()
	flash.draw_pass_1 = _shield_flash_mesh()
	add_child(flash)
	flash.restart()

	# Radiating streaks — elongated capsules flying outward in all directions.
	var streaks := GPUParticles3D.new()
	streaks.amount = 18
	streaks.lifetime = 0.45
	streaks.one_shot = true
	streaks.explosiveness = 1.0
	streaks.position = world_pos
	streaks.process_material = _shield_streak_material()
	streaks.draw_pass_1 = _shield_streak_mesh()
	add_child(streaks)
	streaks.restart()

	# Cleanup
	get_tree().create_timer(1.2).timeout.connect(func():
		if is_instance_valid(flash): flash.queue_free()
		if is_instance_valid(streaks): streaks.queue_free())

# Helper: convert a 2D direction (XZ) on the shield perimeter into a world
# position on the shield sphere — useful when projectiles hit at top-down.
func shield_point_at_dir(dir_xz: Vector2) -> Vector3:
	var d := dir_xz.normalized()
	return SHIELD_CENTER + Vector3(d.x, 0.0, d.y) * SHIELD_RADIUS

func _shield_flash_material() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 0, 0)
	m.spread = 0.0
	m.initial_velocity_min = 0.0
	m.initial_velocity_max = 0.0
	m.gravity = Vector3.ZERO
	m.scale_min = 0.6
	m.scale_max = 1.4
	# Scale curve: peak fast, decay
	var sc := Curve.new()
	sc.add_point(Vector2(0.0, 0.4))
	sc.add_point(Vector2(0.2, 1.0))
	sc.add_point(Vector2(1.0, 0.0))
	var sct := CurveTexture.new()
	sct.curve = sc
	m.scale_curve = sct
	# Hot white → cyan → fade
	var g := Gradient.new()
	g.add_point(0.00, Color(1.0, 1.0, 1.0, 1.0))
	g.add_point(0.30, Color(0.65, 0.95, 1.0, 0.85))
	g.add_point(1.00, Color(0.15, 0.40, 0.95, 0.0))
	var gt := GradientTexture1D.new()
	gt.gradient = g
	m.color_ramp = gt
	return m

func _shield_flash_mesh() -> SphereMesh:
	var s := SphereMesh.new()
	s.radius = 0.6
	s.height = 1.2
	s.radial_segments = 12
	s.rings = 6
	var sm := StandardMaterial3D.new()
	sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	sm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	sm.vertex_color_use_as_albedo = true
	sm.albedo_color = Color(0.85, 1.0, 1.0)
	s.material = sm
	return s

func _shield_streak_material() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	# Spherical spread so streaks shoot in random directions outward
	m.direction = Vector3(0, 1, 0)
	m.spread = 180.0
	m.flatness = 0.0
	m.initial_velocity_min = 9.0
	m.initial_velocity_max = 16.0
	m.gravity = Vector3.ZERO
	m.scale_min = 0.45
	m.scale_max = 1.1
	# Quick scale-down for the lash effect
	var sc := Curve.new()
	sc.add_point(Vector2(0.0, 1.0))
	sc.add_point(Vector2(0.7, 0.6))
	sc.add_point(Vector2(1.0, 0.0))
	var sct := CurveTexture.new()
	sct.curve = sc
	m.scale_curve = sct
	# Bright white-blue lightning → fade
	var g := Gradient.new()
	g.add_point(0.00, Color(1.0, 1.0, 1.0, 1.0))
	g.add_point(0.25, Color(0.75, 0.95, 1.0, 0.95))
	g.add_point(0.65, Color(0.30, 0.70, 1.0, 0.5))
	g.add_point(1.00, Color(0.10, 0.30, 0.90, 0.0))
	var gt := GradientTexture1D.new()
	gt.gradient = g
	m.color_ramp = gt
	return m

func _shield_streak_mesh() -> CapsuleMesh:
	# Long thin capsule = streak. Particle gets rotated by its velocity vector
	# in GPUParticles3D, so the long axis points in flight direction → reads
	# as a forking energy arc.
	var c := CapsuleMesh.new()
	c.radius = 0.06
	c.height = 1.4
	c.radial_segments = 6
	c.rings = 1
	var sm := StandardMaterial3D.new()
	sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	sm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	sm.vertex_color_use_as_albedo = true
	sm.albedo_color = Color(0.9, 1.0, 1.0)
	c.material = sm
	return c

# ---- Public API for lighting toggles ----

func set_interior_lights(on: bool) -> void:
	interior_lights_on = on
	for l in ambient_lights:
		l.visible = on
	PowerManager.set_active("interior_lights", on)

func set_exterior_lights(on: bool) -> void:
	exterior_lights_on = on
	for omni in edge_omnis:
		omni.light_energy = EXTERIOR_NOMINAL_ENERGY if on else 0.0
	PowerManager.set_active("exterior_lights", on)

# ---- Power malfunction handler ----

func _on_power_state_changed(new_state: String) -> void:
	# Doors keep their own HP-based color. Power state surfaces via
	# light flicker, not door dimming, to keep cues distinct.
	GameState.log_message.emit("Power: %s (%.1f / %.1f)" %
		[new_state, PowerManager.current_demand(), PowerManager.generation])

# ---- Lighting mode handlers ----

func _door_hp_energy(d: Dictionary) -> float:
	var hp: float = d["hp"]
	if hp < 0.15: return lerpf(0.0, 0.8, hp / 0.15)
	return 0.8

func _apply_stable_lighting(delta: float) -> void:
	if interior_lights_on:
		# Per-room target scaled by that room's O2 + per-room enable flag
		# (toggled from the interior_lights console popup).
		for r in rooms_built:
			var o2: float = float(ShipState.room_o2.get(r["id"], 1.0))
			var dim: float = lerpf(0.35, 1.0, o2)
			var on: bool = ShipState.is_room_light_enabled(r["id"])
			var target: float = INTERIOR_NOMINAL_ENERGY * dim if on else 0.0
			r["light"].light_energy = lerp(r["light"].light_energy,
				target, delta * 6.0)
	if exterior_lights_on:
		for omni in edge_omnis:
			omni.light_energy = lerp(omni.light_energy,
				EXTERIOR_NOMINAL_ENERGY, delta * 6.0)
	for d in doors:
		var mat: StandardMaterial3D = d["trim_mat"]
		if not mat.emission_enabled: continue
		mat.emission_energy_multiplier = lerp(
			mat.emission_energy_multiplier, _door_hp_energy(d), delta * 6.0)

func _apply_strained_lighting(delta: float, chaos: float) -> void:
	# Mostly on with brief dropouts.
	var per_sec: float = chaos * chaos * 5.0
	if interior_lights_on:
		for r in rooms_built:
			var l: OmniLight3D = r["light"]
			var on: bool = ShipState.is_room_light_enabled(r["id"])
			if not on:
				l.light_energy = lerp(l.light_energy, 0.0, delta * 12.0)
			elif randf() < per_sec * delta:
				l.light_energy = randf_range(0.0, 0.6)
			else:
				var o2: float = float(ShipState.room_o2.get(r["id"], 1.0))
				var dim: float = lerpf(0.35, 1.0, o2)
				l.light_energy = lerp(l.light_energy,
					INTERIOR_NOMINAL_ENERGY * dim, delta * 12.0)
	if exterior_lights_on:
		var ext_per_sec: float = chaos * chaos * 6.5
		for omni in edge_omnis:
			if randf() < ext_per_sec * delta:
				omni.light_energy = randf_range(0.0, 0.25)
			else:
				omni.light_energy = lerp(omni.light_energy,
					EXTERIOR_NOMINAL_ENERGY, delta * 12.0)
	for d in doors:
		var mat: StandardMaterial3D = d["trim_mat"]
		if not mat.emission_enabled: continue
		if randf() < per_sec * delta * 0.4:
			mat.emission_energy_multiplier = randf_range(0.0, 0.3)
		else:
			mat.emission_energy_multiplier = lerp(
				mat.emission_energy_multiplier,
				_door_hp_energy(d), delta * 8.0)

func _apply_critical_lighting(delta: float) -> void:
	# Mostly DARK. Each light independently rolls for a brief startling
	# burst (~0.5/sec for interior, ~0.18/sec for exterior, ~0.4/sec for
	# door LEDs). After each burst, the light decays hard back to 0.
	# Players should see only fleeting glimpses of the ship + its contents.
	if interior_lights_on:
		for r in rooms_built:
			var l: OmniLight3D = r["light"]
			var o2: float = float(ShipState.room_o2.get(r["id"], 1.0))
			var dim: float = lerpf(0.35, 1.0, o2)
			if randf() < 0.5 * delta * 60.0 / max(60.0, 1.0):  # ~0.5/sec
				l.light_energy = randf_range(2.5, 5.0) * dim
			else:
				l.light_energy = max(0.0, l.light_energy - delta * 28.0)
	if exterior_lights_on:
		for omni in edge_omnis:
			if randf() < 0.18 * delta * 60.0 / max(60.0, 1.0):
				omni.light_energy = randf_range(1.5, 3.0)
			else:
				omni.light_energy = max(0.0, omni.light_energy - delta * 32.0)
	for d in doors:
		var mat: StandardMaterial3D = d["trim_mat"]
		if not mat.emission_enabled: continue
		if randf() < 0.4 * delta * 60.0 / max(60.0, 1.0):
			mat.emission_energy_multiplier = randf_range(0.6, 1.2)
		else:
			mat.emission_energy_multiplier = max(0.0,
				mat.emission_energy_multiplier - delta * 18.0)

func _pick_flicker_light() -> void:
	if ambient_lights.is_empty(): return
	# Pick the workshop (last) room — narratively "the busted one"
	flicker_light = ambient_lights[ambient_lights.size() - 1]
	flicker_base_energy = flicker_light.light_energy

# ---- Room lookup (for click-to-move) ----

func room_at_world_pos(p: Vector3) -> Dictionary:
	for r in rooms_built:
		var c: Vector3 = r["center"]
		if abs(p.x - c.x) <= ROOM / 2.0 and abs(p.z - c.z) <= ROOM / 2.0:
			return r
	return {}

func room_center(id: String) -> Vector3:
	for r in rooms_built:
		if r["id"] == id: return r["center"]
	return Vector3.ZERO

func nearest_equipment(room_id: String, world_pos: Vector3) -> Vector3:
	# Returns the equipment position in `room_id` closest to `world_pos`
	# in the horizontal (XZ) plane — top-down view, Y doesn't matter for
	# proximity. Falls back to the room center if the room has no
	# equipment entries.
	for r in rooms_built:
		if r["id"] != room_id: continue
		var eq: Array = r.get("equipment", [])
		if eq.is_empty(): return r["center"]
		var best: Vector3 = eq[0]
		var best_d: float = Vector2(best.x - world_pos.x, best.z - world_pos.z).length_squared()
		for i in range(1, eq.size()):
			var p: Vector3 = eq[i]
			var d: float = Vector2(p.x - world_pos.x, p.z - world_pos.z).length_squared()
			if d < best_d:
				best_d = d
				best = p
		return best
	return Vector3.ZERO

func door_world_pos(door_idx: int) -> Vector3:
	if door_idx < 0 or door_idx >= doors.size(): return Vector3.ZERO
	return doors[door_idx].get("world_pos", Vector3.ZERO)

func deck_root_for_room(room_id: String) -> Node3D:
	# Returns the deck root node that owns the given room (so callers
	# can parent per-room VFX under it — VFX then inherits the deck's
	# visibility, so smoke and fire don't show through to other decks).
	for d in _decks:
		for r in d.get("rooms_built", []):
			if r["id"] == room_id:
				return d["root"]
	return null
