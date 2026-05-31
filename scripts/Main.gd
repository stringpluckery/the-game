extends Node

const CombatScene := preload("res://scenes/Combat.tscn")

func _ready() -> void:
	add_child(CombatScene.instantiate())
