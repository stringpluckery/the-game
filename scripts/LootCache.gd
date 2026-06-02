extends "res://scripts/Interactable.gd"
# LootCache — one-shot resource grant. Contents (e.g. {"scrap": 2}) dump
# into the Resources autoload on first interaction. The visible mesh
# remains in place so the player can see what's been stripped; emissive
# accents are killed and an optional "open" mesh is revealed.

@export var contents: Dictionary = {}
@export var verb: String = "loot"

# Optional emissive material that dims to dark when looted. Set by the
# room's prop builder in Ship.gd.
var emissive_to_dim: StandardMaterial3D = null

# Optional "open state" callback — Ship.gd may set this to reveal an open
# door mesh, tilt a lid, etc.
var open_state_cb: Callable = Callable()

var _looted: bool = false

func can_interact(_actor: Node3D) -> bool:
	return not _looted

func get_label(_actor: Node3D) -> String:
	return verb

func get_hold_seconds(_actor: Node3D) -> float:
	# Even cheap loot takes a beat — diegetic time, not bureaucracy.
	return hold_seconds if hold_seconds > 0.0 else 1.0

func on_complete(_actor: Node3D) -> void:
	if _looted: return
	_looted = true
	for k in contents.keys():
		Resources.add(k, int(contents[k]))
	if emissive_to_dim != null:
		emissive_to_dim.emission_energy_multiplier = 0.0
	if open_state_cb.is_valid():
		open_state_cb.call()
