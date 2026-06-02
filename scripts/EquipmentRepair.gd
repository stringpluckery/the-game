extends "res://scripts/Interactable.gd"
# EquipmentRepair — physical service panel. Hold E to repair the
# subsystem in tick mode (1 part per tick, +20% HP). This lives on
# actual equipment in the world; the console popup is for info/control
# only and does not pay parts for repair anymore.

const TICK_S := 2.0
const HP_PER_TICK := 0.20
const PARTS_PER_TICK := 1

var addon_id: String = ""
var addon_label: String = ""

func can_interact(_actor: Node3D) -> bool:
	if addon_id == "": return false
	if ShipState.is_composite(addon_id):
		return ShipState.composite_hp(addon_id) < 1.0
	return ShipState.get_subsystem_hp(addon_id) < 1.0

func get_label(_actor: Node3D) -> String:
	if addon_label != "":
		return "repair %s" % addon_label.to_lower()
	return "repair equipment"

func get_tick_seconds(_actor: Node3D) -> float:
	return TICK_S

func get_cost_amount(_actor: Node3D) -> int:
	return PARTS_PER_TICK

func get_cost_resource(_actor: Node3D) -> String:
	return "parts"

func on_tick(_actor: Node3D) -> void:
	if addon_id == "": return
	# Composite: repair the more damaged half so each tick goes where
	# it matters. Single addons repair directly.
	var targets: Array = ShipState.resolve_composite(addon_id)
	if targets.size() == 1:
		ShipState.repair_subsystem(targets[0], HP_PER_TICK)
	else:
		var worst_id: String = targets[0]
		var worst_hp: float = ShipState.get_subsystem_hp(worst_id)
		for id in targets:
			var v: float = ShipState.get_subsystem_hp(id)
			if v < worst_hp:
				worst_hp = v
				worst_id = id
		ShipState.repair_subsystem(worst_id, HP_PER_TICK)
