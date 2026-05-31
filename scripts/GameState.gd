extends Node
# Lean state holder for v0.5 — 3D scene controls its own state mostly.

signal log_message(text: String)

var crew_definitions: Array

func _ready() -> void:
	crew_definitions = [
		{ "name": "VEX",  "role": "pilot", "color": Color(0.90, 0.85, 0.65) },
	]
