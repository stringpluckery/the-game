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
#
# Grounded in the deck geometry: each room is 5m x 5m floor with a deck
# height of ~2.5m → ~62 m³ sealed volume holding ~13 m³ (≈17 kg) of O₂ at
# standard atmosphere. Real interior fires (paneling, fabrics, polymers)
# burn around 100–200 kW once involved and self-extinguish when absolute
# O₂ drops below ~14–16% — i.e. ~0.65 on our normalized 0..1 scale where
# 1.0 = standard atmosphere. With those numbers a fully engulfed sealed
# room burns itself out in roughly 3 minutes. Values below are scaled to
# that target — fast enough to play, slow enough that closing a door is a
# real survival decision.
const FIRE_O2_DRAIN := 0.002      # /s per unit fire — sealed room burns out in ~3 min at peak
const SMOKE_GEN_RATE := 0.025     # /s per unit fire — engulfed room fills with smoke in ~40 s
# Smoke leaves rooms ONLY through these three mechanisms — never via
# unconditional decay. A sealed room with no fire stays smoky until you
# vent it.
const SMOKE_LEAK_VENT := 0.18     # /s smoke pulled out per active leak (vacuum)
const SMOKE_RECYCLE_VENT := 0.020 # /s smoke filtered out per room when recycler runs
const SMOKE_DAMAGE_RATE := 0.020  # crew hp /s per unit smoke above threshold
const SMOKE_DAMAGE_THRESHOLD := 0.30  # below this, smoke is unpleasant but not lethal
const SMOKE_DOOR_FLOW := 0.25     # /s per door-open smoke delta (spreads room→room)
const FIRE_STARVE_O2 := 0.65      # fire dies at ~14% absolute O₂ — real combustion threshold
# How quickly a lit room ramps up by itself (catching nearby surfaces on
# fire, growing toward fully engulfed). Scaled by available O2 — once the
# room starts running out of air, growth stalls before extinguish.
const FIRE_GROW_RATE := 0.015     # /s — ignition seed grows to full burn in ~60 s
# Inter-room spread. Hot rooms project heat into neighbors through open
# doors; heat accumulates per neighbor and ignites at FIRE_SPREAD_HEAT.
# Tuned so a fully developed fire (1.0) jumps to a neighbor in ~2 minutes
# of open-door exposure; a half-burning fire takes much longer. Closed
# doors block transfer outright (no spread, no smoke, no O₂ flow).
const FIRE_SPREAD_MIN := 0.50      # source intensity required to project heat
const FIRE_SPREAD_HEAT := 6.0      # accumulated exposure that ignites neighbor
const FIRE_SPREAD_RATE := 0.10     # heat/sec at full source + fully-open door
const FIRE_SPREAD_DECAY := 0.30    # heat/sec decay when no qualifying source
const FIRE_SPREAD_SEED := 0.10     # initial intensity for a freshly-spread fire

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
# Per-room "heat exposure" from neighboring burning rooms. Accumulates each
# frame while an adjacent fire is hot AND the connecting door is open. When
# heat[id] crosses FIRE_SPREAD_HEAT, the room ignites and heat resets.
var _fire_spread_heat: Dictionary = {}

# -- SHIELDS --
# Single shield bubble (no quadrants). Tier determines how many hits it
# absorbs before going down. When it hits 0, the bubble drops; recharge
# brings it back +1 charge every SHIELDS_RECHARGE_S seconds up to tier max.
const SHIELDS_QUADRANT_COUNT := 4   # legacy const, kept for any external import
const SHIELDS_LEVEL_NAMES := ["OFF", "LOW", "MED", "HIGH"]
const SHIELDS_LEVEL_KW := [0.0, 1.5, 2.5, 3.5]    # total power draw at tier
const SHIELDS_LEVEL_MAX_CHARGE := [0, 1, 2, 3]    # hits absorbed before drop
const SHIELDS_RECHARGE_S := 1.5                   # seconds per +1 charge

var shields_power_level: int = 0           # current index into SHIELDS_LEVEL_*
var shields_power_level_unlocked: int = 0  # highest tier the player has unlocked
var shields_charge: int = 1                # current single-shield charge
var _shields_recharge_t: float = 0.0       # accumulator toward next +1
# Legacy quadrant-shaped views over shields_charge — kept so the older
# ShieldModeHud / ShieldsPanel / ShieldBubble code that reads
# shields_quadrant_on / shields_quadrant_charge continues to work
# without modification. _sync_legacy() rewrites them whenever the
# single charge changes.
var shields_rotation_rad: float = 0.0      # unused now (single shield, no rotation)
var shields_quadrant_on: Array = [true, true, true, true]
var shields_quadrant_charge: Array = [1, 1, 1, 1]

func _sync_legacy_quadrants() -> void:
	for i in range(4):
		shields_quadrant_charge[i] = shields_charge
		shields_quadrant_on[i] = true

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
		_fire_spread_heat[id] = 0.0
	# Initialize: start with LOW (tier 1) unlocked. Tier 0 (OFF) is
	# always available. MED and HIGH need upgrades.
	shields_power_level = 1
	shields_power_level_unlocked = 1
	shields_rotation_rad = 0.0
	shields_charge = shields_max_charge()
	_shields_recharge_t = 0.0
	_sync_legacy_quadrants()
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
	# Authoritative smoke value comes from SmokeGrid (cellular sim).
	# Falls back to the local dict if SmokeGrid hasn't built yet — that
	# only happens during very early init before init_for_ship() runs.
	var sg = get_node_or_null("/root/SmokeGrid")
	if sg != null and sg.has_method("room_smoke_avg"):
		return float(sg.room_smoke_avg(room_id))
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
	# Legacy — always 1 for the single-shield model.
	return 1

func shields_total_kw() -> float:
	return float(SHIELDS_LEVEL_KW[clampi(shields_power_level, 0,
		SHIELDS_LEVEL_KW.size() - 1)])

func set_shields_power_level(lvl: int) -> void:
	var l: int = clampi(lvl, 0, shields_power_level_unlocked)
	if l == shields_power_level: return
	shields_power_level = l
	# Clamp current charge to new max (don't refill — only the new ceiling).
	var mx: int = shields_max_charge()
	if shields_charge > mx:
		shields_charge = mx
	_sync_legacy_quadrants()
	shields_changed.emit()

func unlock_shields_tier() -> void:
	if shields_power_level_unlocked < SHIELDS_LEVEL_NAMES.size() - 1:
		shields_power_level_unlocked += 1
		shields_changed.emit()

# Single-shield hit. No angle / quadrant routing — any hit hits THE
# shield. Returns true iff the hit was absorbed.
func shields_take_hit() -> bool:
	if not PowerManager.is_active("shields"):
		shields_hit.emit(-1, false)
		return false
	if shields_charge <= 0:
		shields_hit.emit(0, false)
		return false
	shields_charge -= 1
	_shields_recharge_t = 0.0
	_sync_legacy_quadrants()
	shields_hit.emit(0, true)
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
			# Smoke venting via leaks is handled by SmokeGrid (cells
			# near the leak position are drained directly there).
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
			# Smoke flow between rooms is handled by SmokeGrid (cellular
			# diffusion that respects door open/closed state at the cell
			# level), not here.
	# 3. Recycler refill — gated on power active AND subsystem hp. Also
	# scrubs smoke from every room when running (ship-wide circulation).
	if PowerManager.is_active("o2_recycler"):
		var rec_hp: float = get_subsystem_hp("o2_recycler")
		if rec_hp > 0.0:
			var refill: float = O2_RECYCLE_RATE * rec_hp * delta
			for rid in room_o2.keys():
				set_room_o2(rid, float(room_o2[rid]) + refill)
			# Smoke scrubbing is handled by SmokeGrid (uniformly drains
			# every cell while the recycler is online).
	# 4. Heat — passive drain everywhere, slight refill from life_support.
	var heat_delta: float = -HEAT_PASSIVE_DRAIN * delta
	if PowerManager.is_active("life_support"):
		heat_delta += HEAT_PASSIVE_DRAIN * 1.5 * delta * get_subsystem_hp("life_support")
	ship_heat = clampf(ship_heat + heat_delta, 0.0, 1.0)
	# 4b. Fire per room — Combat owns per-fire intensity now (multi-fire
	# per room). ShipState's responsibilities here are reduced to:
	#   - Burning fires consume O2 in their room.
	#   - O2 starvation no longer wipes room_fire directly; Combat's
	#     _tick_fires kills individual fires when O2 < FIRE_STARVE_O2.
	# Self-growth and self-extinguish moved to Combat._tick_fires.
	for room_id in room_fire.keys():
		var fire: float = float(room_fire.get(room_id, 0.0))
		if fire > 0.0:
			var current_o2: float = float(room_o2.get(room_id, 1.0))
			set_room_o2(room_id, current_o2 - FIRE_O2_DRAIN * fire * delta)
		# No "else" branch — smoke in a room without active fire DOES NOT
		# decay on its own. It only leaves via leaks (vacuum), the recycler
		# (filter), or open-door flow into a less-smoky room. A sealed
		# compartment stays smoky until you actually vent it.
	# 4c. Inter-room fire spread through open doors. Hot rooms project heat
	# into neighbors; once a neighbor's accumulated heat exceeds the limit
	# it ignites at FIRE_SPREAD_SEED. Closed doors block transfer; heat
	# decays in unheated rooms so brief exposures don't propagate.
	var fresh_heat: Dictionary = {}
	for room_id in room_fire.keys():
		var src_fire: float = float(room_fire.get(room_id, 0.0))
		if src_fire < FIRE_SPREAD_MIN: continue
		for edge in graph.get(room_id, []):
			var nb: String = edge.get("to", "")
			if not room_fire.has(nb): continue
			if float(room_fire[nb]) > 0.0: continue   # already burning
			var didx: int = edge.get("door", -1)
			if didx < 0 or didx >= doors.size(): continue
			var opn: float = float(doors[didx].get("openness", 0.0))
			if opn < 0.10: continue                    # door effectively shut
			var gain: float = FIRE_SPREAD_RATE * opn * (src_fire - FIRE_SPREAD_MIN) * delta
			fresh_heat[nb] = float(fresh_heat.get(nb, 0.0)) + gain
	# Apply gains, decay any room with no fresh exposure, ignite when ready.
	for rid in _fire_spread_heat.keys():
		var h: float = float(_fire_spread_heat[rid])
		if fresh_heat.has(rid):
			h += float(fresh_heat[rid])
		else:
			h = max(0.0, h - FIRE_SPREAD_DECAY * delta)
		if h >= FIRE_SPREAD_HEAT and float(room_fire.get(rid, 0.0)) <= 0.0:
			room_fire[rid] = FIRE_SPREAD_SEED
			room_fire_changed.emit(rid, FIRE_SPREAD_SEED)
			h = 0.0
		_fire_spread_heat[rid] = h
	# 5. Shield recharge — single charge accumulator. Every
	# SHIELDS_RECHARGE_S adds +1 up to the tier max.
	if PowerManager.is_active("shields"):
		var mx: int = shields_max_charge()
		if shields_charge < mx:
			_shields_recharge_t += delta
			if _shields_recharge_t >= SHIELDS_RECHARGE_S:
				_shields_recharge_t -= SHIELDS_RECHARGE_S
				shields_charge = min(shields_charge + 1, mx)
				_sync_legacy_quadrants()
				shields_changed.emit()
