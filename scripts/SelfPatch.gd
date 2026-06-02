extends "res://scripts/Interactable.gd"
# SelfPatch — incremental. Each tick costs 1 medbay and restores 0.25
# crew_hp. From fully wounded → full takes 4 ticks (4 medbay, ~4s).
# Reaches Combat through ShipState.combat (set by Combat._ready).

const TICK_S := 1.0
const HP_PER_TICK := 0.25
const MEDBAY_PER_TICK := 1

func _combat() -> Node:
	return ShipState.combat

func can_interact(_actor: Node3D) -> bool:
	var c: Node = _combat()
	if c == null: return false
	if not "crew_hp" in c: return false
	if "_is_dead" in c and c._is_dead: return false
	return float(c.crew_hp) < 1.0

func get_label(_actor: Node3D) -> String:
	return "patch up"

func get_tick_seconds(_actor: Node3D) -> float:
	return TICK_S

func get_cost_resource(_actor: Node3D) -> String:
	return "medbay"

func get_cost_amount(_actor: Node3D) -> int:
	return MEDBAY_PER_TICK

func on_tick(_actor: Node3D) -> void:
	var c: Node = _combat()
	if c == null: return
	if c.has_method("heal_crew"):
		c.heal_crew(HP_PER_TICK)
