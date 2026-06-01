extends StaticBody3D
class_name Enemy
# Stationary test enemy. Takes hits, emits signals, dies after max_hp damage.
# Doesn't move or attack — purely a target for VFX/combat iteration.

signal hit(damage: int, hit_pos: Vector3, hit_normal: Vector3)
signal died(pos: Vector3)

@export var max_hp: int = 4
var hp: int = 4
var _is_dead: bool = false

func _ready() -> void:
	hp = max_hp
	set_meta("enemy", true)   # for bullet hit dispatch

func damage(amount: int, hit_pos: Vector3, hit_normal: Vector3) -> void:
	if _is_dead: return
	hp -= amount
	hit.emit(amount, hit_pos, hit_normal)
	if hp <= 0:
		_is_dead = true
		died.emit(global_position)
		# Hide the body
		for c in get_children():
			if c is MeshInstance3D:
				(c as MeshInstance3D).visible = false
			if c is CollisionShape3D:
				(c as CollisionShape3D).disabled = true
		# Self-free after a delay so VFX has time to play.
		await get_tree().create_timer(2.5).timeout
		queue_free()
