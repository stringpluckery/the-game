extends Area3D
# Interactable — base class for anything the player can hold-E on.
# Subclasses override can_interact, get_label, get_cost_resource,
# get_cost_amount, get_hold_seconds, and on_complete.
#
# Spatial detection: the Interactor (child of Crew) is an Area3D on
# collision_mask = 8. Interactables sit on collision_layer = 8 with
# collision_mask = 0 — they never query the world themselves, they're
# only visible to the player's sensor.

const INTERACTABLE_LAYER := 8

signal interact_started(actor: Node3D)
signal interact_completed(actor: Node3D)
signal interact_cancelled(actor: Node3D)

@export var label: String = "use"
# Two interaction modes:
#   COMPLETE — hold_seconds > 0, tick_seconds == 0. Hold until full,
#   single on_complete fires, single cost. Use for loot / breach seal.
#   TICK — tick_seconds > 0. Each tick consumes cost + fires on_tick.
#   Player releases at any time and keeps partial work. Use for repair.
@export var hold_seconds: float = 0.0
@export var tick_seconds: float = 0.0
@export var cost_resource: String = ""
@export var cost_amount: int = 0
@export var sensor_radius: float = 0.125

func _ready() -> void:
	collision_layer = INTERACTABLE_LAYER
	collision_mask = 0
	monitoring = false
	monitorable = true
	# Auto-add a sphere collider if a subclass didn't provide one.
	var has_shape: bool = false
	for c in get_children():
		if c is CollisionShape3D:
			has_shape = true
			break
	if not has_shape:
		var col := CollisionShape3D.new()
		var sphere := SphereShape3D.new()
		sphere.radius = sensor_radius
		col.shape = sphere
		add_child(col)
	add_to_group("interactable")

func can_interact(_actor: Node3D) -> bool:
	return true

func get_label(_actor: Node3D) -> String:
	return label

func get_cost_resource(_actor: Node3D) -> String:
	return cost_resource

func get_cost_amount(_actor: Node3D) -> int:
	return cost_amount

func get_hold_seconds(_actor: Node3D) -> float:
	return hold_seconds

func get_tick_seconds(_actor: Node3D) -> float:
	return tick_seconds

func on_complete(_actor: Node3D) -> void:
	pass

func on_tick(_actor: Node3D) -> void:
	pass
