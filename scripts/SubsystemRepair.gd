extends "res://scripts/Interactable.gd"
# SubsystemRepair — despite the legacy filename, this is now a console
# interactable. Tapping E (instant complete-mode trigger) opens the
# ConsolePopup for this subsystem. The actual repair action lives
# inside the popup so the player can read state before paying parts.

var addon_id: String = ""
var addon_label: String = ""
var accent: Color = Color.WHITE

func can_interact(_actor: Node3D) -> bool:
	# Always interactable — even nominal subsystems are worth opening
	# (status read, power toggle).
	return addon_id != ""

func get_label(_actor: Node3D) -> String:
	if addon_label != "":
		return "open %s" % addon_label.to_lower()
	return "open console"

func get_hold_seconds(_actor: Node3D) -> float:
	# 0 → Interactor completes on first frame of hold = instant tap.
	return 0.0

func get_tick_seconds(_actor: Node3D) -> float:
	return 0.0

func get_cost_resource(_actor: Node3D) -> String:
	return ""

func get_cost_amount(_actor: Node3D) -> int:
	return 0

func on_complete(_actor: Node3D) -> void:
	var combat: Node = ShipState.combat
	if combat == null: return
	if combat.has_method("open_subsystem_console"):
		# Pass the whole Area3D so Combat can use its global_transform
		# (forward direction + position) to frame the screen face
		# correctly even if the console gets rotated later.
		combat.open_subsystem_console(addon_id, addon_label, accent, self)
