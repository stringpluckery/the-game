extends Control
# InteractPrompt — screen-space prompt anchored under the active
# Interactable. Two stencil-amber lines + a thin progress rule. No
# backdrop box. Honors STYLE_GUIDE §10 / §12 (transparent, accent-tinted).

const COL_STENCIL     := Color(0.78, 0.55, 0.22, 0.85)
const COL_STENCIL_DIM := Color(0.62, 0.45, 0.20, 0.62)
const COL_CRITICAL    := Color(0.98, 0.32, 0.18, 0.95)

var camera: Camera3D = null
var target: Area3D = null
var actor: Node3D = null
var _progress: float = 0.0

var _label: Label = null
var _cost_label: Label = null
var _rule_bg: ColorRect = null
var _rule_fill: ColorRect = null

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	custom_minimum_size = Vector2(220, 36)
	_label = _mk_label(COL_STENCIL, 11)
	_label.position = Vector2(0, 0)
	add_child(_label)
	_cost_label = _mk_label(COL_STENCIL_DIM, 10)
	_cost_label.position = Vector2(0, 14)
	add_child(_cost_label)
	_rule_bg = ColorRect.new()
	_rule_bg.color = Color(0.30, 0.22, 0.10, 0.35)
	_rule_bg.position = Vector2(0, 30)
	_rule_bg.size = Vector2(96, 2)
	_rule_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_rule_bg)
	_rule_fill = ColorRect.new()
	_rule_fill.color = COL_STENCIL
	_rule_fill.position = Vector2(0, 30)
	_rule_fill.size = Vector2(0, 2)
	_rule_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_rule_fill)
	visible = false

func _mk_label(color: Color, size_px: int) -> Label:
	var l := Label.new()
	l.add_theme_color_override("font_color", color)
	l.add_theme_font_size_override("font_size", size_px)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l

func set_target(t: Area3D, a: Node3D) -> void:
	target = t
	actor = a
	if t == null:
		visible = false
		return
	visible = true
	_refresh_text()

func set_progress(p: float) -> void:
	_progress = clampf(p, 0.0, 1.0)
	if _rule_fill and _rule_bg:
		_rule_fill.size.x = _rule_bg.size.x * _progress

func _refresh_text() -> void:
	if target == null or _label == null: return
	_label.text = "hold E — %s" % target.get_label(actor)
	var rid: String = target.get_cost_resource(actor)
	var amt: int = target.get_cost_amount(actor)
	var tick: float = target.get_tick_seconds(actor)
	var hold: float = target.get_hold_seconds(actor)
	var cost_s: String = "free"
	var can_afford: bool = true
	if rid != "" and amt > 0:
		cost_s = "%d %s" % [amt, rid]
		can_afford = Resources.has(rid, amt)
	# TICK mode reads as "/tick" so player knows holding longer = more work.
	# COMPLETE mode shows the full duration as a single up-front cost.
	if tick > 0.0:
		_cost_label.text = "%.1fs · %s /tick" % [tick, cost_s]
	elif hold > 0.0:
		_cost_label.text = "%.1fs · %s" % [hold, cost_s]
	else:
		_cost_label.text = cost_s
	_cost_label.add_theme_color_override("font_color",
		COL_CRITICAL if not can_afford else COL_STENCIL_DIM)

func _process(_delta: float) -> void:
	if target == null or camera == null or not is_instance_valid(target):
		visible = false
		return
	# Refresh text every frame so dynamic costs (door HP-scaled) stay current.
	_refresh_text()
	# Project world position to screen; place the prompt below it.
	var world_pos: Vector3 = target.global_position + Vector3(0, 0.4, 0)
	var screen: Vector2 = camera.unproject_position(world_pos)
	# Center horizontally on the target; offset down past the actor.
	position = Vector2(screen.x - custom_minimum_size.x * 0.5, screen.y + 18)
