extends Area3D
# Interactor — child of Crew. Watches for nearby Interactables, manages
# the hold-E timer, and drives the InteractPrompt UI.
#
# Supports two modes per target:
#   COMPLETE — get_hold_seconds() > 0, get_tick_seconds() == 0. Hold for
#   the full duration, single on_complete fires, single cost.
#   TICK — get_tick_seconds() > 0. Each tick consumes cost + fires
#   on_tick. Player releases at any time and keeps partial work. Used
#   for incremental repair.

const InteractableScript = preload("res://scripts/Interactable.gd")
const INTERACT_KEY := KEY_E
const SENSOR_RADIUS := 0.50   # crew capsule (0.30) + ~20cm reach
# Capsule height — must cover from FLOOR-LEVEL (y=0, where console Area3D
# spheres sit) to ABOVE crew height (y > 1.0, where wall cabinets sit).
# With crew origin at y=0.65 and this capsule centered there, total
# height 1.7 spans y=-0.2 to 1.5 — comfortably covers both ranges.
const SENSOR_HEIGHT := 1.7

signal target_changed(target: Node)
signal progress_changed(progress: float)

var actor: Node3D = null
var prompt: Node = null  # InteractPrompt (set by Combat.gd)
var _overlapping: Array = []
var _target: Area3D = null
var _hold_t: float = 0.0           # progress within the current tick / hold
var _held_prev: bool = false
var _last_actor_pos: Vector3 = Vector3.ZERO
var _was_engaged: bool = false      # whether we're mid-interaction

func _ready() -> void:
	collision_layer = 0
	collision_mask = InteractableScript.INTERACTABLE_LAYER
	monitoring = true
	monitorable = false
	# Capsule-shaped collider so the sensor reaches both floor-level
	# interactables (consoles, doors at y≈0) AND wall / waist height
	# ones (cabinets, monitors at y≈1+). A sphere centered at the crew's
	# origin (y=0.65) doesn't reach floor-level Area3Ds without an
	# unreasonably large radius.
	var col := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = SENSOR_RADIUS
	capsule.height = SENSOR_HEIGHT
	col.shape = capsule
	add_child(col)
	area_entered.connect(_on_area_entered)
	area_exited.connect(_on_area_exited)

func _on_area_entered(a: Area3D) -> void:
	if _is_interactable(a) and not _overlapping.has(a):
		_overlapping.append(a)

func _on_area_exited(a: Area3D) -> void:
	if _is_interactable(a) and _overlapping.has(a):
		_overlapping.erase(a)
		if _target == a:
			_cancel_hold()

func _is_interactable(a: Node) -> bool:
	return a != null and a.is_in_group("interactable")

func _process(delta: float) -> void:
	if actor == null: return
	if get_tree().paused: return
	# Cancel hold immediately on actor death.
	if "_is_dead" in actor and actor._is_dead:
		_cancel_hold()
		_set_target(null)
		return
	# Pick nearest viable target.
	var best: Area3D = null
	var best_d2: float = INF
	for it in _overlapping:
		if it == null or not is_instance_valid(it): continue
		if not it.can_interact(actor): continue
		var d2: float = (it.global_position - actor.global_position).length_squared()
		if d2 < best_d2:
			best_d2 = d2
			best = it
	if best != _target:
		_cancel_hold()
		_set_target(best)
	# Hold logic
	var held: bool = Input.is_key_pressed(INTERACT_KEY)
	if _target == null:
		_held_prev = held
		return
	# Cancel if actor moved meaningfully during the hold.
	if _was_engaged and (actor.global_position - _last_actor_pos).length() > 0.05:
		_cancel_hold()
		_held_prev = held
		return
	# Start engagement on press edge.
	if held and not _held_prev:
		_start_hold()
	# Tick the engagement if held.
	if held and _was_engaged:
		var tick_dur: float = _target.get_tick_seconds(actor)
		if tick_dur > 0.0:
			# TICK mode: bar fills, ticks fire, bar resets, repeat.
			_hold_t += delta
			progress_changed.emit(clampf(_hold_t / tick_dur, 0.0, 1.0))
			if _hold_t >= tick_dur:
				_hold_t -= tick_dur
				_apply_tick()
		else:
			# COMPLETE mode: bar fills once, completion fires.
			var hold_dur: float = _target.get_hold_seconds(actor)
			_hold_t += delta
			var prog: float = 1.0 if hold_dur <= 0.0 else clampf(_hold_t / hold_dur, 0.0, 1.0)
			progress_changed.emit(prog)
			if prog >= 1.0:
				_complete_hold()
	# Release edge.
	if not held and _was_engaged:
		_cancel_hold()
	_held_prev = held

func _set_target(t: Area3D) -> void:
	_target = t
	target_changed.emit(t)
	if prompt and prompt.has_method("set_target"):
		prompt.set_target(t, actor)

func _start_hold() -> void:
	if _target == null: return
	# Affordability gate — for COMPLETE mode block the start if short.
	# For TICK mode we let it start (each tick re-checks affordability) so
	# the prompt's red cost line is the only insufficient signal; release
	# happens naturally on the first tick if they can't pay.
	if _target.get_tick_seconds(actor) <= 0.0:
		var rid: String = _target.get_cost_resource(actor)
		var amt: int = _target.get_cost_amount(actor)
		if rid != "" and amt > 0 and not Resources.has(rid, amt):
			Resources.insufficient.emit(rid, amt, Resources.get_count(rid))
			return
	_hold_t = 0.0
	_was_engaged = true
	_last_actor_pos = actor.global_position
	_target.interact_started.emit(actor)
	progress_changed.emit(0.0)

func _cancel_hold() -> void:
	if _was_engaged and _target != null:
		_target.interact_cancelled.emit(actor)
	_hold_t = 0.0
	_was_engaged = false
	progress_changed.emit(0.0)

func _apply_tick() -> void:
	# One tick in TICK mode. Consume cost, fire on_tick. If can't pay or
	# target no longer interactable, end engagement.
	if _target == null:
		_cancel_hold()
		return
	var rid: String = _target.get_cost_resource(actor)
	var amt: int = _target.get_cost_amount(actor)
	if rid != "" and amt > 0:
		if not Resources.consume(rid, amt):
			_cancel_hold()
			return
	_target.on_tick(actor)
	# If the target is now "done" (full HP, etc.), end engagement so the
	# player isn't draining resources into a maxed-out repair.
	if not _target.can_interact(actor):
		_cancel_hold()
		_set_target(null)

func _complete_hold() -> void:
	if _target == null: return
	var t: Area3D = _target
	var rid: String = t.get_cost_resource(actor)
	var amt: int = t.get_cost_amount(actor)
	if rid != "" and amt > 0:
		if not Resources.consume(rid, amt):
			_cancel_hold()
			return
	_hold_t = 0.0
	_was_engaged = false
	progress_changed.emit(0.0)
	t.on_complete(actor)
	t.interact_completed.emit(actor)
	# Re-evaluate target after completion (cache might have been depleted).
	var still_valid: bool = is_instance_valid(t) and t.can_interact(actor)
	if not still_valid:
		_set_target(null)
