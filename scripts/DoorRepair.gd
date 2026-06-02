extends "res://scripts/Interactable.gd"
# DoorRepair — incremental. Each tick costs 1 scrap and adds 0.25 HP.
# A fully broken door takes 4 ticks (4 scrap, ~6s). Release at any time
# and keep partial progress.

const TICK_S := 1.5
const HP_PER_TICK := 0.25
const SCRAP_PER_TICK := 1

var ship: Node = null
var door_idx: int = -1

func _door_hp() -> float:
	if ship == null or door_idx < 0: return 1.0
	if door_idx >= ship.doors.size(): return 1.0
	return float(ship.doors[door_idx].get("hp", 1.0))

func can_interact(_actor: Node3D) -> bool:
	return _door_hp() < 1.0

func get_label(_actor: Node3D) -> String:
	return "repair door"

func get_tick_seconds(_actor: Node3D) -> float:
	return TICK_S

func get_cost_amount(_actor: Node3D) -> int:
	return SCRAP_PER_TICK

func get_cost_resource(_actor: Node3D) -> String:
	return "scrap"

func on_tick(_actor: Node3D) -> void:
	if ship == null or door_idx < 0: return
	var new_hp: float = clampf(_door_hp() + HP_PER_TICK, 0.0, 1.0)
	if ship.has_method("update_door_hp"):
		ship.update_door_hp(door_idx, new_hp)
