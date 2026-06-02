extends "res://scripts/Interactable.gd"
# BreachRepair — sits at a hull leak. On completion, calls back into
# Combat to silence the leak audio, free the gas sprites, and spawn a
# permanent patch plate. Spot dict (a row of Combat._hull_spots) is kept
# as a reference so the callback can flip `leak` to null + tag patched.

var spot: Dictionary = {}                 # reference into Combat._hull_spots
var combat: Node = null                   # set by Combat._spawn_leak

func can_interact(_actor: Node3D) -> bool:
	return spot.has("leak") and spot["leak"] != null

func get_label(_actor: Node3D) -> String:
	return "patch breach"

func on_complete(_actor: Node3D) -> void:
	if combat == null or not spot.has("leak") or spot["leak"] == null: return
	if combat.has_method("_complete_breach_repair"):
		combat._complete_breach_repair(spot)
