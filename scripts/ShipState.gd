extends Node
# ShipState — autoload. Per-room runtime state (oxygen, temperature) and
# per-addon subsystem HP. PowerManager owns whether an addon is *active*;
# ShipState owns whether the same addon is *broken* (hp < 1). An addon
# with hp = 0 produces no effect even when powered.
#
# The per-frame simulation in _process drains O2 from leaking rooms,
# equalizes O2 across open doors, and refills via the o2_recycler when it
# is both active and not broken. Initial implementation in Unit 1 is
# storage-only; Unit 2 wires the simulation.

signal room_o2_changed(room_id: String, value: float)
signal room_temp_changed(room_id: String, value: float)
signal subsystem_hp_changed(addon_id: String, value: float)
signal room_light_changed(room_id: String, enabled: bool)
signal shields_changed()                              # any shields state mutation
signal shields_hit(quadrant_idx: int, absorbed: bool) # for VFX hooks
signal room_fire_changed(room_id: String, value: float)
signal room_smoke_changed(room_id: String, value: float)

const O2_LEAK_DRAIN := 0.05       # per second per leak in room
const O2_DOOR_FLOW := 0.10        # per second per door-open O2 delta
const O2_RECYCLE_RATE := 0.025    # per second per room when recycler online
const O2_CRITICAL := 0.20
const HEAT_PASSIVE_DRAIN := 0.002

# Fire / smoke simulation tunables.
const FIRE_O2_DRAIN := 0.18       # per second per unit fire intensity
const SMOKE_GEN_RATE := 0.18      # per second smoke produced per fire unit
const SMOKE_DISSIPATE := 0.025    # per second smoke decay when no fire
const SMOKE_DAMAGE_RATE := 0.06   # crew hp per second per unit smoke
const FIRE_STARVE_O2 := 0.03      # fire goes out when room O2 drops below this

var room_o2: Dictionary = {}      # room_id -> 0..1
var room_temp: Dictionary = {}    # room_id -> 0..1 (1 = warm)
var ship_heat: float = 1.0
var subsystem_hp: Dictionary = {} # addon_id -> 0..1
# Per-room interior light enable state. Default true. When false, that
# room's ambient light reads as off even when the interior_lights addon
# is powered. Controlled via the interior_lights console popup.
var room_lights_enabled: Dictionary = {}
# Per-room fire intensity (0..1) and smoke level (0..1). Fire drains O2
# and generates smoke; smoke damages crew + dissipates when fire is out.
var room_fire: Dictionary = {}
var room_smoke: Dictionary = {}

# -- SHIELDS --
# 4 quadrants around the ship. Each can be independently on/off; the
# whole ring is rotatable so the player aligns coverage to threats.
# Each active quadrant has a charge bank — incoming hits decrement it.
# At charge=0 the quadrant is OFFLINE and further hits pass through to
# whatever is behind. Recharges over time when the quadrant has < max.
# Shields subsystem HP (in subsystem_hp["shields"]) is NOT damaged by
# depleted shields — that's separate (intruder fire at the equipment).
const SHIELDS_QUADRANT_COUNT := 4
# 4 tiers, lowest is OFF. OFF means no power draw, no protection at all
# (charges can't recharge above 0, hits never absorb). LOW/MED/HIGH
# unlock via upgrades; OFF is always available.
const SHIELDS_LEVEL_NAMES := ["OFF", "LOW", "MED", "HIGH"]
const SHIELDS_LEVEL_KW := [0.0, 1.5, 2.5, 3.5]    # per active quadrant
const SHIELDS_LEVEL_MAX_CHARGE := [0, 1, 2, 3]    # hits absorbed per quad
const SHIELDS_RECHARGE_S := 4.0                   # seconds per +1 charge

var shields_power_level: int = 0           # current index into SHIELDS_LEVEL_*
var shields_power_level_unlocked: int = 0  # highest tier the player has unlocked
var shields_rotation_rad: float = 0.0      # 0 = quadrant 0 centered at +Z (FWD)
var shields_quadrant_on: Array = [true, true, true, true]
var shields_quadrant_charge: Array = [1, 1, 1, 1]
var _shields_recharge_t: Array = [0.0, 0.0, 0.0, 0.0]

# Reference set by Combat.gd so the O2 sim can poll active leaks per-frame.
var combat: Node = null
# Reference set by Ship.gd so the O2 sim can read doors / room_graph.
var ship: Node3D = null

func init_rooms(room_ids: Array) -> void:
	room_o2.clear()
	room_temp.clear()
	room_lights_enabled.clear()
	room_fire.clear()
	room_smoke.clear()
	for id in room_ids:
		room_o2[id] = 1.0
		room_temp[id] = 1.0
		room_lights_enabled[id] = true
		room_fire[id] = 0.0
		room_smoke[id] = 0.0
	# Initialize: start with LOW (tier 1) unlocked. Tier 0 (OFF) is
	# always available. MED and HIGH need upgrades.
	shields_power_level = 1
	shields_power_level_unlocked = 1
	shields_rotation_rad = 0.0
	shields_quadrant_on = [true, true, true, true]
	var mx: int = shields_max_charge()
	shields_quadrant_charge = [mx, mx, mx, mx]
	_shields_recharge_t = [0.0, 0.0, 0.0, 0.0]
	shields_changed.emit()

func set_room_light(room_id: String, enabled: bool) -> void:
	if not room_lights_enabled.has(room_id): return
	if room_lights_enabled[room_id] == enabled: return
	room_lights_enabled[room_id] = enabled
	room_light_changed.emit(room_id, enabled)

func is_room_light_enabled(room_id: String) -> bool:
	return bool(room_lights_enabled.get(room_id, true))

# ---- Fire / smoke API ----

func ignite_room(room_id: String, amount: float = 0.5) -> void:
	if not room_fire.has(room_id): return
	var cur: float = float(room_fire[room_id])
	var new_val: float = clampf(cur + amount, 0.0, 1.0)
	if new_val == cur: return
	room_fire[room_id] = new_val
	room_fire_changed.emit(room_id, new_val)

func extinguish_room(room_id: String) -> void:
	if not room_fire.has(room_id): return
	if room_fire[room_id] == 0.0: return
	room_fire[room_id] = 0.0
	room_fire_changed.emit(room_id, 0.0)

func get_room_fire(room_id: String) -> float:
	return float(room_fire.get(room_id, 0.0))

func get_room_smoke(room_id: String) -> float:
	return float(room_smoke.get(room_id, 0.0))

# ---- Composite IDs ----
# "lights" is a virtual id mapping to both interior_lights and
# exterior_lights (single console + repair panel in the world).

const COMPOSITE_IDS := {
	"lights": ["interior_lights", "exterior_lights"],
}

func is_composite(addon_id: String) -> bool:
	return COMPOSITE_IDS.has(addon_id)

func resolve_composite(addon_id: String) -> Array:
	# Returns the list of real addon ids for a composite (or [addon_id]
	# for a real addon).
	if COMPOSITE_IDS.has(addon_id):
		return COMPOSITE_IDS[addon_id]
	return [addon_id]

func composite_hp(addon_id: String) -> float:
	# Worst-of for composites — surfaces the more damaged half so the
	# popup status / color escalates as soon as either circuit suffers.
	var ids: Array = resolve_composite(addon_id)
	var worst: float = 1.0
	for id in ids:
		var v: float = get_subsystem_hp(id)
		if v < worst: worst = v
	return worst

func composite_active(addon_id: String) -> bool:
	# Active iff at least one real addon is on (UI shows "OFF" only when
	# both circuits are down).
	var ids: Array = resolve_composite(addon_id)
	for id in ids:
		if PowerManager.is_active(id): return true
	return false

# ---- Shields API ----

func shields_max_charge() -> int:
	return SHIELDS_LEVEL_MAX_CHARGE[clampi(shields_power_level, 0,
		SHIELDS_LEVEL_MAX_CHARGE.size() - 1)]

func shields_active_count() -> int:
	var n: int = 0
	for on in shields_quadrant_on:
		if on: n += 1
	return n

func shields_total_kw() -> float:
	return float(SHIELDS_LEVEL_KW[clampi(shields_power_level, 0,
		SHIELDS_LEVEL_KW.size() - 1)]) * float(shields_active_count())

func set_shields_power_level(lvl: int) -> void:
	var l: int = clampi(lvl, 0, shields_power_level_unlocked)
	if l == shields_power_level: return
	shields_power_level = l
	# Clamp current charge to new max (don't refill — only the new ceiling).
	var mx: int = shields_max_charge()
	for i in range(SHIELDS_QUADRANT_COUNT):
		if shields_quadrant_charge[i] > mx:
			shields_quadrant_charge[i] = mx
	shields_changed.emit()

func unlock_shields_tier() -> void:
	if shields_power_level_unlocked < SHIELDS_LEVEL_NAMES.size() - 1:
		shields_power_level_unlocked += 1
		shields_changed.emit()

func set_shields_rotation(rad: float) -> void:
	shields_rotation_rad = wrapf(rad, 0.0, TAU)
	shields_changed.emit()

func toggle_shields_quadrant(idx: int) -> void:
	if idx < 0 or idx >= SHIELDS_QUADRANT_COUNT: return
	shields_quadrant_on[idx] = not shields_quadrant_on[idx]
	if shields_quadrant_on[idx]:
		# Re-arming brings the quadrant up to full charge of the current
		# power level — the system was already powered, just routed
		# elsewhere; now it's pointed here.
		shields_quadrant_charge[idx] = shields_max_charge()
		_shields_recharge_t[idx] = 0.0
	shields_changed.emit()

# Convert a world-space hit angle (radians, 0 = +Z FWD, sweeps clockwise
# looking down) into the quadrant index that currently covers it.
func shields_quadrant_for_angle(world_angle_rad: float) -> int:
	var local: float = wrapf(world_angle_rad - shields_rotation_rad, 0.0, TAU)
	# Each quadrant spans 90° (PI/2 radians). Quadrant 0 = FWD by default
	# centered on 0 — so its arc is from -PI/4 to +PI/4 in local frame.
	# Shift by +PI/4 so the arcs become [0..PI/2], [PI/2..PI], etc.
	var shifted: float = wrapf(local + PI / 4.0, 0.0, TAU)
	return int(shifted / (PI / 2.0)) % SHIELDS_QUADRANT_COUNT

# Returns true if the hit was absorbed by a shield quadrant.
func shields_take_hit(world_angle_rad: float) -> bool:
	if not PowerManager.is_active("shields"):
		shields_hit.emit(-1, false)
		return false
	var q: int = shields_quadrant_for_angle(world_angle_rad)
	if not shields_quadrant_on[q]:
		shields_hit.emit(q, false)
		return false
	if shields_quadrant_charge[q] <= 0:
		shields_hit.emit(q, false)
		return false
	shields_quadrant_charge[q] -= 1
	_shields_recharge_t[q] = 0.0  # reset progress toward next +1
	shields_hit.emit(q, true)
	shields_changed.emit()
	return true

func init_addons(addon_ids: Array) -> void:
	subsystem_hp.clear()
	for id in addon_ids:
		subsystem_hp[id] = 1.0

func set_room_o2(room_id: String, value: float) -> void:
	if not room_o2.has(room_id): return
	value = clampf(value, 0.0, 1.0)
	if room_o2[room_id] == value: return
	room_o2[room_id] = value
	room_o2_changed.emit(room_id, value)

func drain_o2(room_id: String, amount: float) -> void:
	set_room_o2(room_id, float(room_o2.get(room_id, 1.0)) - amount)

func refill_o2(room_id: String, amount: float) -> void:
	set_room_o2(room_id, float(room_o2.get(room_id, 1.0)) + amount)

func get_subsystem_hp(id: String) -> float:
	return float(subsystem_hp.get(id, 1.0))

func damage_subsystem(id: String, amount: float) -> void:
	if not subsystem_hp.has(id): return
	var v: float = clampf(float(subsystem_hp[id]) - amount, 0.0, 1.0)
	subsystem_hp[id] = v
	subsystem_hp_changed.emit(id, v)

func repair_subsystem(id: String, amount: float) -> void:
	if not subsystem_hp.has(id): return
	var v: float = clampf(float(subsystem_hp[id]) + amount, 0.0, 1.0)
	subsystem_hp[id] = v
	subsystem_hp_changed.emit(id, v)

func set_subsystem_hp(id: String, value: float) -> void:
	if not subsystem_hp.has(id): return
	var v: float = clampf(value, 0.0, 1.0)
	subsystem_hp[id] = v
	subsystem_hp_changed.emit(id, v)

# ---- Per-frame simulation ----

func _process(delta: float) -> void:
	if ship == null: return
	# 1. Drain O2 from rooms with active leaks. Combat owns the leak list;
	# polled each frame so this autoload doesn't need to subscribe to it.
	if combat != null and combat.has_method("get_active_leaks"):
		var leaks: Array = combat.get_active_leaks()
		for leak in leaks:
			var rid: String = leak.get("room_id", "")
			if rid == "" or not room_o2.has(rid): continue
			set_room_o2(rid, float(room_o2[rid]) - O2_LEAK_DRAIN * delta)
	# 2. Door equalization — current-deck only (room_graph is per-deck).
	# Skip pairs where we've already processed the reverse direction.
	var doors: Array = ship.doors
	var graph: Dictionary = ship.room_graph
	for room_id in graph.keys():
		if not room_o2.has(room_id): continue
		for edge in graph[room_id]:
			var to_id: String = edge.get("to", "")
			var door_idx: int = edge.get("door", -1)
			if not room_o2.has(to_id): continue
			if door_idx < 0 or door_idx >= doors.size(): continue
			# Process each pair once (lexically) to avoid double-flow.
			if room_id >= to_id: continue
			var openness: float = float(doors[door_idx].get("openness", 0.0))
			if openness < 0.05: continue
			var a: float = float(room_o2[room_id])
			var b: float = float(room_o2[to_id])
			var diff: float = a - b
			# Move half the delta toward equalization each tick scaled by
			# openness — fully open door = strong equalize, cracked = weak.
			var flow: float = O2_DOOR_FLOW * openness * delta * diff * 0.5
			set_room_o2(room_id, a - flow)
			set_room_o2(to_id, b + flow)
	# 3. Recycler refill — gated on power active AND subsystem hp.
	if PowerManager.is_active("o2_recycler"):
		var rec_hp: float = get_subsystem_hp("o2_recycler")
		if rec_hp > 0.0:
			var refill: float = O2_RECYCLE_RATE * rec_hp * delta
			for rid in room_o2.keys():
				set_room_o2(rid, float(room_o2[rid]) + refill)
	# 4. Heat — passive drain everywhere, slight refill from life_support.
	var heat_delta: float = -HEAT_PASSIVE_DRAIN * delta
	if PowerManager.is_active("life_support"):
		heat_delta += HEAT_PASSIVE_DRAIN * 1.5 * delta * get_subsystem_hp("life_support")
	ship_heat = clampf(ship_heat + heat_delta, 0.0, 1.0)
	# 4b. Fire + smoke per room.
	for room_id in room_fire.keys():
		var fire: float = float(room_fire.get(room_id, 0.0))
		var smoke: float = float(room_smoke.get(room_id, 0.0))
		var rfid: String = room_id
		if fire > 0.0:
			# Burns through O2 fast — drives the room toward suffocation
			# AND extinguishes the fire when O2 is gone.
			var current_o2: float = float(room_o2.get(rfid, 1.0))
			set_room_o2(rfid, current_o2 - FIRE_O2_DRAIN * fire * delta)
			# Generate smoke proportional to fire intensity.
			smoke = clampf(smoke + SMOKE_GEN_RATE * fire * delta, 0.0, 1.0)
			room_smoke[rfid] = smoke
			room_smoke_changed.emit(rfid, smoke)
			# Self-extinguish when O2 is starved.
			if float(room_o2.get(rfid, 1.0)) <= FIRE_STARVE_O2:
				room_fire[rfid] = 0.0
				room_fire_changed.emit(rfid, 0.0)
		else:
			# Without active fire, smoke dissipates gradually.
			if smoke > 0.0:
				smoke = max(0.0, smoke - SMOKE_DISSIPATE * delta)
				room_smoke[rfid] = smoke
				room_smoke_changed.emit(rfid, smoke)
	# 5. Shields — per-quadrant recharge. Each active quadrant with
	# charge < max accrues time; every SHIELDS_RECHARGE_S earns +1.
	if PowerManager.is_active("shields"):
		var mx: int = shields_max_charge()
		var dirty: bool = false
		for i in range(SHIELDS_QUADRANT_COUNT):
			if not shields_quadrant_on[i]: continue
			if shields_quadrant_charge[i] >= mx: continue
			_shields_recharge_t[i] += delta
			if _shields_recharge_t[i] >= SHIELDS_RECHARGE_S:
				_shields_recharge_t[i] -= SHIELDS_RECHARGE_S
				shields_quadrant_charge[i] = min(
					shields_quadrant_charge[i] + 1, mx)
				dirty = true
		if dirty: shields_changed.emit()
