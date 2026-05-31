extends Node
# PowerManager — central power budget. Addons register with a cost; the
# manager tracks the running demand and emits signals when the ship is
# strained (close to capacity) or critical (over capacity).
#
# State thresholds:
#   stable:    demand <= 0.85 * generation
#   strained:  0.85 * gen < demand <= generation
#   critical:  demand > generation
#
# Subsystems listen for malfunction_tick to roll their own flicker/dropout.

signal demand_changed()
signal state_changed(state: String)        # "stable" / "strained" / "critical"
signal malfunction_tick(addon_id: String)  # fired periodically on overdraw

var generation: float = 10.0
var addons: Dictionary = {}  # id -> { name, cost, active, critical }
var _state: String = "stable"
var _malfunction_timer: float = 0.0

func register_addon(id: String, addon_name: String, cost: float,
		active: bool = false, critical: bool = false) -> void:
	addons[id] = {
		"name": addon_name,
		"cost": cost,
		"active": active,
		"critical": critical,
	}
	_update()

func set_active(id: String, active: bool) -> void:
	if not addons.has(id): return
	addons[id]["active"] = active
	_update()

func is_active(id: String) -> bool:
	if not addons.has(id): return false
	return addons[id]["active"]

func current_demand() -> float:
	var sum := 0.0
	for a in addons.values():
		if a["active"]: sum += float(a["cost"])
	return sum

func headroom() -> float:
	return generation - current_demand()

func state() -> String:
	return _state

func _update() -> void:
	var demand := current_demand()
	var new_state := "stable"
	if demand > generation:
		new_state = "critical"
	elif demand > generation * 0.85:
		new_state = "strained"
	demand_changed.emit()
	if new_state != _state:
		_state = new_state
		state_changed.emit(_state)

func chaos_level() -> float:
	# Continuous chaos signal — Ship.gd consumes this per-frame to drive
	# crackling flicker on lights and screens. 0=stable, increases sharply
	# beyond stable.
	match _state:
		"stable":   return 0.0
		"strained": return 0.65
		"critical": return 2.2
	return 0.0

func _process(_delta: float) -> void:
	pass
