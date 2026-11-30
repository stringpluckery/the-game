extends Node3D
# HudConsole — standalone 3D console used in ConsolePopup. Same
# scifi_kiosk GLB the player walks up to in-world, with a live
# ConsoleScreens texture overlay on the screen face. Lives inside a
# SubViewport with its own World3D so the popup renders it without
# polluting the main game scene.
#
# Call build(addon_id, accent) after creating to populate. Safe to
# rebuild via clear()+build() if the popup is reused for a different
# subsystem.

const ShipScript = preload("res://scripts/Ship.gd")
# Must match Ship's constants — keep these in sync.
const KIOSK_SCREEN_OFFSET := Vector3(0.0, 0.95, 0.16)
const KIOSK_SCREEN_SIZE := Vector2(0.32, 0.22)
const KIOSK_SCREEN_TILT_DEG := -10.0

var addon_id: String = ""
var accent: Color = Color.WHITE

func build(p_addon_id: String, p_accent: Color) -> void:
	addon_id = p_addon_id
	accent = p_accent
	_clear()
	# Kiosk body — duplicate the cached prototype loaded from the GLB.
	var kiosk: Node3D = ShipScript.instantiate_kiosk()
	if kiosk != null:
		add_child(kiosk)
	# Live screen overlay — UNSHADED so the screen reads cleanly under
	# the popup's own DirectionalLight.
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
	screen_mi.position = KIOSK_SCREEN_OFFSET
	screen_mi.rotation = Vector3(
		deg_to_rad(90.0 + KIOSK_SCREEN_TILT_DEG), 0.0, 0.0)
	add_child(screen_mi)
	# Accent rail.
	var rail_mat := StandardMaterial3D.new()
	rail_mat.albedo_color = Color(0.03, 0.05, 0.07)
	rail_mat.emission_enabled = true
	rail_mat.emission = accent
	rail_mat.emission_energy_multiplier = 1.4
	var rail := MeshInstance3D.new()
	var rbox := BoxMesh.new()
	rbox.size = Vector3(0.36, 0.012, 0.04)
	rail.mesh = rbox
	rail.material_override = rail_mat
	rail.position = Vector3(0, 0.50, 0.16)
	rail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(rail)

func _clear() -> void:
	for c in get_children():
		c.queue_free()
