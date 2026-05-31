extends Control
# Thin HUD HP bar that uses the same HSV color ramp as the door + crew LEDs.
# Driver code calls `set_meta("hp", value)` and queue_redraw().

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS

func _draw() -> void:
	var hp: float = float(get_meta("hp", 1.0))
	hp = clampf(hp, 0.0, 1.0)
	var w: float = size.x
	var h: float = size.y
	# Track
	draw_rect(Rect2(0, 0, w, h), Color(0.10, 0.14, 0.16))
	# Bar
	var hue: float = lerpf(0.0, 0.33, hp)
	var col: Color = Color.from_hsv(hue, 1.0, 1.0)
	if hp <= 0.0:
		col = Color(0.30, 0.10, 0.10)
	draw_rect(Rect2(0, 0, w * hp, h), col)
	# Thin border
	draw_rect(Rect2(0, 0, w, h), Color(0.30, 0.50, 0.55, 0.6), false, 1.0)
