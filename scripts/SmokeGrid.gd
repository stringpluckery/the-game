extends Node
# SmokeGrid — Stam Stable Fluids smoke simulation.
#
# Per cell:
#   density — smoke amount (0..1+)
#   vx, vz  — velocity in world XZ (m/s, scaled by cell size internally)
#
# Per tick:
#   1. Inject density + velocity at fires (sources push outward).
#   2. Project velocity (pressure solve enforces ∇·v=0 so fluid is
#      incompressible — smoke pushes itself OUT of compressed regions).
#   3. Advect velocity through itself (self-transport).
#   4. Project velocity again (re-enforce incompressibility).
#   5. Advect density through the velocity field (smoke is carried
#      along the flow — curls, plumes, vortices).
#   6. Apply vents (recycler scrubs uniformly, leaks pull density toward
#      the breach and zero it out).
#
# Boundary conditions:
#   - "solid" cells (wall, hull exterior, closed-door slab) have v=0 and
#     density=0; transfer to/from them is blocked via a per-cell
#     connection mask (4 bits, one per neighbor direction).
#   - Closed doors: their connection bits are set to blocked each tick.
#   - Open doors: their bits are open.
#
# Output API (same as old):
#   SmokeGrid.register_fire(fire_id, world_pos, room_id)
#   SmokeGrid.unregister_fire(fire_id)
#   SmokeGrid.density_at(world_pos) -> float
#   SmokeGrid.room_smoke_avg(room_id) -> float

const CELL_SIZE := 0.5
const TICK_HZ := 20.0
const TICK_INTERVAL := 1.0 / TICK_HZ
const PRESSURE_ITER := 18                 # Gauss-Seidel iterations (unused while projection is disabled)
const DIFFUSION_RATE := 3.0               # per-pass diffusion coefficient
const DIFFUSION_PASSES := 4               # passes per tick — multiplies effective spread rate
const FIRE_DENSITY_RATE := 3.5            # density/sec injected at a fire's cell at intensity 1
const FIRE_VEL_OUTWARD := 1.6             # m/s outward kick at fire cell when injecting density
const RECYCLER_DRAIN := 0.07              # density/sec per cell when recycler is on
const LEAK_VENT_RATE := 1.8               # density/sec per cell at/near a leak
const RENDER_THRESHOLD := 0.002
const SIM_THRESHOLD := 0.0005
const MAX_DENSITY := 1.0
const QUAD_SCALE := 3.0
const Y_OFFSET := 0.40
# Velocity damping per tick — bleeds energy so the field eventually
# stills if no fire is feeding it.
const VEL_DAMPING := 0.985
# Velocity strength multiplier when advecting (converts m/s to
# cell-coords per tick). Computed: vel_m_s * (TICK_INTERVAL / CELL_SIZE)
const ADVECT_SCALE := TICK_INTERVAL / CELL_SIZE

const SMOKE_CELL_SHADER = preload("res://shaders/smoke_cell.gdshader")

# Connection mask bits — which neighbors a cell is allowed to transfer to.
const CONN_PX := 1   # +X open
const CONN_NX := 2   # -X open
const CONN_PZ := 4   # +Z open
const CONN_NZ := 8   # -Z open

class DeckSmoke:
	var deck_idx: int
	var deck_root: Node3D
	# Cell-space bounds (axis-aligned rectangle of cell indices).
	var cx_min: int
	var cz_min: int
	var w: int     # width in cells (X)
	var h: int     # height in cells (Z)
	# Dense fields, indexed by cy*w + cx (local 0..w*h).
	var density: PackedFloat32Array
	var vx: PackedFloat32Array
	var vz: PackedFloat32Array
	# Scratch buffers used for advection.
	var density_prev: PackedFloat32Array
	var vx_prev: PackedFloat32Array
	var vz_prev: PackedFloat32Array
	# Pressure solve scratch.
	var pressure: PackedFloat32Array
	var divergence: PackedFloat32Array
	# Static topology.
	var solid: PackedByteArray   # 1 = solid (wall/exterior/closed door)
	var room_id_of: Array        # per cell: room id string or ""
	# Dynamic per-tick: which neighbor edges are passable from each cell.
	var conn: PackedByteArray
	# Per-cell room slot info — sorted lists of cells per room for the
	# room_smoke_avg query.
	var cells_by_room: Dictionary = {}   # room_id -> Array[int local_idx]
	# Visualization.
	var multimesh_inst: MultiMeshInstance3D
	var multimesh: MultiMesh

# State -------------------------------------------------------------------

var _decks: Array = []
var _ship: Node3D = null
var _cloud_texture: ImageTexture = null
var _shader_material: ShaderMaterial = null
var _fires: Dictionary = {}        # fire_id (int) -> {room_id: String, pos: Vector3}
var _room_to_deck: Dictionary = {}
var _door_pair: Dictionary = {}    # "roomA|roomB" sorted -> {deck, door_idx}

var _tick_acc: float = 0.0
var _ready_for_sim: bool = false
var _debug_acc: float = 0.0

# Public ------------------------------------------------------------------

func init_for_ship(ship: Node3D) -> void:
	_ship = ship
	_build_cloud_texture()
	_build_shader_material()
	_build_door_pair_map()
	_build_decks()
	_ready_for_sim = true

func register_fire(fire_id: int, world_pos: Vector3, room_id: String) -> void:
	_fires[fire_id] = {"room_id": room_id, "pos": world_pos}

func unregister_fire(fire_id: int) -> void:
	_fires.erase(fire_id)

func density_at(world_pos: Vector3) -> float:
	if not _ready_for_sim or _ship == null: return 0.0
	var di: int = _ship.current_deck_idx
	if di < 0 or di >= _decks.size(): return 0.0
	var deck: DeckSmoke = _decks[di]
	var cx: int = int(floor(world_pos.x / CELL_SIZE))
	var cz: int = int(floor(world_pos.z / CELL_SIZE))
	if cx < deck.cx_min or cx >= deck.cx_min + deck.w: return 0.0
	if cz < deck.cz_min or cz >= deck.cz_min + deck.h: return 0.0
	var i: int = (cz - deck.cz_min) * deck.w + (cx - deck.cx_min)
	return float(deck.density[i])

func room_smoke_avg(room_id: String) -> float:
	if not _ready_for_sim: return 0.0
	var di: int = int(_room_to_deck.get(room_id, -1))
	if di < 0 or di >= _decks.size(): return 0.0
	var deck: DeckSmoke = _decks[di]
	var idxs: Array = deck.cells_by_room.get(room_id, [])
	if idxs.is_empty(): return 0.0
	var total: float = 0.0
	for i in idxs:
		total += float(deck.density[i])
	return total / float(idxs.size())

# Build -------------------------------------------------------------------

func _build_cloud_texture() -> void:
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_PERLIN
	n.frequency = 0.022
	n.fractal_octaves = 4
	n.fractal_lacunarity = 2.2
	n.fractal_gain = 0.55
	n.seed = 13371
	var size: int = 128
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var center := Vector2(size / 2.0, size / 2.0)
	var max_r: float = size / 2.0
	for y in range(size):
		for x in range(size):
			var nv: float = (n.get_noise_2d(float(x), float(y)) + 1.0) * 0.5
			# Noise floor — even thin regions of the texture have base
			# opacity so the visible patch isn't just a tiny dot.
			nv = 0.55 + nv * 0.45
			var d: float = Vector2(x, y).distance_to(center)
			var t: float = 1.0 - clamp(d / max_r, 0.0, 1.0)
			# Power 1.0 = linear radial falloff. Each quad has a broad
			# visible area instead of a sharp center. Heavy overlap
			# from adjacent cells then composites into smooth haze.
			var mask: float = pow(t, 1.0)
			var a: float = nv * mask
			img.set_pixel(x, y, Color(1, 1, 1, a))
	_cloud_texture = ImageTexture.create_from_image(img)

func _build_shader_material() -> void:
	_shader_material = ShaderMaterial.new()
	_shader_material.shader = SMOKE_CELL_SHADER
	_shader_material.set_shader_parameter("cloud_texture", _cloud_texture)
	# Lighter gray + lower opacity so the fire and room detail show
	# through. Engulfed rooms still read as choking smoke (heavy overlap
	# from QUAD_SCALE=3) but not as solid black obscuring everything.
	_shader_material.set_shader_parameter("smoke_color", Color(0.095, 0.095, 0.105))
	_shader_material.set_shader_parameter("opacity_scale", 1.0)

func _build_door_pair_map() -> void:
	if _ship == null: return
	var deck_count: int = _ship._decks.size()
	for d_idx in range(deck_count):
		var deck_info: Dictionary = _ship._decks[d_idx]
		var doors: Array = deck_info.get("doors", [])
		for door_idx in range(doors.size()):
			var rooms: Array = doors[door_idx].get("rooms", [])
			if rooms.size() < 2: continue
			var key: String = _door_key(rooms[0], rooms[1])
			_door_pair[key] = {"deck": d_idx, "door_idx": door_idx}

func _door_key(a: String, b: String) -> String:
	return a + "|" + b if a < b else b + "|" + a

func _build_decks() -> void:
	for i in range(_ship._decks.size()):
		var deck_info: Dictionary = _ship._decks[i]
		var ds := DeckSmoke.new()
		ds.deck_idx = i
		ds.deck_root = deck_info["root"]
		_build_deck_topology(ds, deck_info)
		_build_multimesh(ds)
		_decks.append(ds)

func _build_deck_topology(deck: DeckSmoke, deck_info: Dictionary) -> void:
	var rooms: Array = deck_info.get("rooms_built", [])
	if rooms.is_empty(): return
	var room_half: float = 5.0 / 2.0
	var inset: float = 0.30
	# Compute deck bbox from room footprints (with a small margin).
	var min_x: float = INF
	var max_x: float = -INF
	var min_z: float = INF
	var max_z: float = -INF
	for r in rooms:
		var c: Vector3 = r["center"]
		min_x = minf(min_x, c.x - room_half)
		max_x = maxf(max_x, c.x + room_half)
		min_z = minf(min_z, c.z - room_half)
		max_z = maxf(max_z, c.z + room_half)
	# Pad by 1 cell on each side so we have a "ghost" border for boundary
	# math (the outer cells stay solid, never reference out-of-bounds).
	deck.cx_min = int(floor(min_x / CELL_SIZE)) - 1
	deck.cz_min = int(floor(min_z / CELL_SIZE)) - 1
	var cx_max: int = int(ceil(max_x / CELL_SIZE)) + 1
	var cz_max: int = int(ceil(max_z / CELL_SIZE)) + 1
	deck.w = cx_max - deck.cx_min + 1
	deck.h = cz_max - deck.cz_min + 1
	var n: int = deck.w * deck.h
	deck.density = PackedFloat32Array()
	deck.density.resize(n)
	deck.vx = PackedFloat32Array()
	deck.vx.resize(n)
	deck.vz = PackedFloat32Array()
	deck.vz.resize(n)
	deck.density_prev = PackedFloat32Array()
	deck.density_prev.resize(n)
	deck.vx_prev = PackedFloat32Array()
	deck.vx_prev.resize(n)
	deck.vz_prev = PackedFloat32Array()
	deck.vz_prev.resize(n)
	deck.pressure = PackedFloat32Array()
	deck.pressure.resize(n)
	deck.divergence = PackedFloat32Array()
	deck.divergence.resize(n)
	deck.solid = PackedByteArray()
	deck.solid.resize(n)
	deck.conn = PackedByteArray()
	deck.conn.resize(n)
	deck.room_id_of = []
	deck.room_id_of.resize(n)
	# Initial fill: all solid (= no room), zero density / velocity.
	for i in range(n):
		deck.solid[i] = 1
		deck.room_id_of[i] = ""
		deck.density[i] = 0.0
		deck.vx[i] = 0.0
		deck.vz[i] = 0.0
	# Stamp each cell that's inside a room's interior. Inset of 0.30 m
	# keeps the wall thickness as solid cells.
	for r in rooms:
		var c: Vector3 = r["center"]
		var rid: String = r["id"]
		_room_to_deck[rid] = deck.deck_idx
		var local_idxs: Array = []
		var lo_x: int = int(floor((c.x - room_half + inset) / CELL_SIZE))
		var hi_x: int = int(floor((c.x + room_half - inset) / CELL_SIZE))
		var lo_z: int = int(floor((c.z - room_half + inset) / CELL_SIZE))
		var hi_z: int = int(floor((c.z + room_half - inset) / CELL_SIZE))
		for cz in range(lo_z, hi_z + 1):
			for cx in range(lo_x, hi_x + 1):
				if cx < deck.cx_min or cx >= deck.cx_min + deck.w: continue
				if cz < deck.cz_min or cz >= deck.cz_min + deck.h: continue
				var i: int = (cz - deck.cz_min) * deck.w + (cx - deck.cx_min)
				deck.solid[i] = 0
				deck.room_id_of[i] = rid
				local_idxs.append(i)
		deck.cells_by_room[rid] = local_idxs

func _build_multimesh(deck: DeckSmoke) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	var plane := PlaneMesh.new()
	plane.size = Vector2(CELL_SIZE * QUAD_SCALE, CELL_SIZE * QUAD_SCALE)
	# Set material on the mesh AND as material_override on the instance —
	# Godot's been picky about which one drives the multimesh material;
	# setting both removes the ambiguity.
	plane.material = _shader_material
	mm.mesh = plane
	mm.instance_count = 0
	# Custom AABB covers the deck's full footprint plus generous margin
	# so the visibility culler never tosses instances based on the base
	# mesh's tiny local AABB.
	var min_w := Vector3(float(deck.cx_min) * CELL_SIZE, 0.0, float(deck.cz_min) * CELL_SIZE)
	var size_w := Vector3(float(deck.w) * CELL_SIZE, 4.0, float(deck.h) * CELL_SIZE)
	mm.custom_aabb = AABB(min_w, size_w)
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.material_override = _shader_material
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Set the MultiMeshInstance3D's custom_aabb too — it culls based on
	# its own AABB independent of the MultiMesh's.
	mi.custom_aabb = AABB(min_w, size_w)
	deck.deck_root.add_child(mi)
	deck.multimesh_inst = mi
	deck.multimesh = mm

# Connection mask --------------------------------------------------------

func _refresh_conn(deck: DeckSmoke) -> void:
	# Build per-cell neighbor-edge mask based on solid + door state.
	# An edge to neighbor N is OPEN if:
	#   - this cell isn't solid
	#   - neighbor cell isn't solid
	#   - either same room, OR (different rooms AND door between is open)
	var doors: Array = _ship._decks[deck.deck_idx].get("doors", [])
	for cz in range(deck.cz_min, deck.cz_min + deck.h):
		for cx in range(deck.cx_min, deck.cx_min + deck.w):
			var i: int = (cz - deck.cz_min) * deck.w + (cx - deck.cx_min)
			var mask: int = 0
			if deck.solid[i] == 0:
				var my_rid: String = deck.room_id_of[i]
				# +X neighbor
				if cx + 1 < deck.cx_min + deck.w:
					var j: int = i + 1
					if deck.solid[j] == 0:
						var nb_rid: String = deck.room_id_of[j]
						if nb_rid == my_rid or _door_open_between(deck, my_rid, nb_rid, doors):
							mask |= CONN_PX
				# -X
				if cx - 1 >= deck.cx_min:
					var j: int = i - 1
					if deck.solid[j] == 0:
						var nb_rid: String = deck.room_id_of[j]
						if nb_rid == my_rid or _door_open_between(deck, my_rid, nb_rid, doors):
							mask |= CONN_NX
				# +Z
				if cz + 1 < deck.cz_min + deck.h:
					var j: int = i + deck.w
					if deck.solid[j] == 0:
						var nb_rid: String = deck.room_id_of[j]
						if nb_rid == my_rid or _door_open_between(deck, my_rid, nb_rid, doors):
							mask |= CONN_PZ
				# -Z
				if cz - 1 >= deck.cz_min:
					var j: int = i - deck.w
					if deck.solid[j] == 0:
						var nb_rid: String = deck.room_id_of[j]
						if nb_rid == my_rid or _door_open_between(deck, my_rid, nb_rid, doors):
							mask |= CONN_NZ
			deck.conn[i] = mask

func _door_open_between(deck: DeckSmoke, ra: String, rb: String, doors: Array) -> bool:
	if ra == "" or rb == "": return false
	if ra == rb: return true
	var entry: Dictionary = _door_pair.get(_door_key(ra, rb), {})
	if entry.is_empty(): return false
	if int(entry["deck"]) != deck.deck_idx: return false
	var didx: int = int(entry["door_idx"])
	if didx < 0 or didx >= doors.size(): return false
	return float(doors[didx].get("openness", 0.0)) >= 0.10

# Stable fluids steps -----------------------------------------------------

func _project(deck: DeckSmoke) -> void:
	# Compute divergence and reset pressure.
	for cz in range(deck.cz_min + 1, deck.cz_min + deck.h - 1):
		for cx in range(deck.cx_min + 1, deck.cx_min + deck.w - 1):
			var i: int = (cz - deck.cz_min) * deck.w + (cx - deck.cx_min)
			if deck.solid[i] != 0:
				deck.divergence[i] = 0.0
				deck.pressure[i] = 0.0
				continue
			# Use 0 for velocity contributions across blocked edges so
			# walls don't "see" flow on the other side.
			var vxp: float = deck.vx[i + 1] if (deck.conn[i] & CONN_PX) else 0.0
			var vxn: float = deck.vx[i - 1] if (deck.conn[i] & CONN_NX) else 0.0
			var vzp: float = deck.vz[i + deck.w] if (deck.conn[i] & CONN_PZ) else 0.0
			var vzn: float = deck.vz[i - deck.w] if (deck.conn[i] & CONN_NZ) else 0.0
			deck.divergence[i] = -0.5 * (vxp - vxn + vzp - vzn)
			deck.pressure[i] = 0.0
	# Gauss-Seidel solve.
	for _it in range(PRESSURE_ITER):
		for cz in range(deck.cz_min + 1, deck.cz_min + deck.h - 1):
			for cx in range(deck.cx_min + 1, deck.cx_min + deck.w - 1):
				var i: int = (cz - deck.cz_min) * deck.w + (cx - deck.cx_min)
				if deck.solid[i] != 0: continue
				var m: int = deck.conn[i]
				if m == 0:
					deck.pressure[i] = 0.0
					continue
				var sum: float = 0.0
				var n: int = 0
				if m & CONN_PX:
					sum += deck.pressure[i + 1]; n += 1
				if m & CONN_NX:
					sum += deck.pressure[i - 1]; n += 1
				if m & CONN_PZ:
					sum += deck.pressure[i + deck.w]; n += 1
				if m & CONN_NZ:
					sum += deck.pressure[i - deck.w]; n += 1
				if n > 0:
					deck.pressure[i] = (deck.divergence[i] + sum) / float(n)
	# Subtract pressure gradient from velocity.
	for cz in range(deck.cz_min + 1, deck.cz_min + deck.h - 1):
		for cx in range(deck.cx_min + 1, deck.cx_min + deck.w - 1):
			var i: int = (cz - deck.cz_min) * deck.w + (cx - deck.cx_min)
			if deck.solid[i] != 0:
				deck.vx[i] = 0.0
				deck.vz[i] = 0.0
				continue
			var m: int = deck.conn[i]
			var pxp: float = deck.pressure[i + 1] if (m & CONN_PX) else deck.pressure[i]
			var pxn: float = deck.pressure[i - 1] if (m & CONN_NX) else deck.pressure[i]
			var pzp: float = deck.pressure[i + deck.w] if (m & CONN_PZ) else deck.pressure[i]
			var pzn: float = deck.pressure[i - deck.w] if (m & CONN_NZ) else deck.pressure[i]
			deck.vx[i] -= 0.5 * (pxp - pxn)
			deck.vz[i] -= 0.5 * (pzp - pzn)

func _diffuse_density(deck: DeckSmoke, dt: float) -> void:
	# Cellular diffusion — each adjacent open edge transfers a fraction
	# of the density difference. Processed once per pair (only +X and
	# +Z directions) to avoid double-counting. Edges respect the same
	# conn mask as velocity (walls + closed doors block transfer).
	var k: float = DIFFUSION_RATE * dt
	# Snapshot density for the transfer loop so reads stay consistent.
	for i in range(deck.density.size()):
		deck.density_prev[i] = deck.density[i]
	for cz in range(deck.cz_min, deck.cz_min + deck.h - 1):
		for cx in range(deck.cx_min, deck.cx_min + deck.w - 1):
			var i: int = (cz - deck.cz_min) * deck.w + (cx - deck.cx_min)
			if deck.solid[i] != 0: continue
			var m: int = deck.conn[i]
			# +X
			if m & CONN_PX:
				var j: int = i + 1
				var d: float = float(deck.density_prev[i]) - float(deck.density_prev[j])
				var t: float = d * k * 0.25
				deck.density[i] -= t
				deck.density[j] += t
			# +Z
			if m & CONN_PZ:
				var j: int = i + deck.w
				var d: float = float(deck.density_prev[i]) - float(deck.density_prev[j])
				var t: float = d * k * 0.25
				deck.density[i] -= t
				deck.density[j] += t

func _advect_field(deck: DeckSmoke, dest: PackedFloat32Array, source: PackedFloat32Array,
		vx_use: PackedFloat32Array, vz_use: PackedFloat32Array) -> void:
	# Backtrace each cell along the supplied velocity field, sample
	# source with bilinear interpolation. dest is overwritten. The
	# velocity field used for backtrace MUST be passed explicitly so
	# advecting vx doesn't corrupt the velocity used to advect vz.
	for cz in range(deck.cz_min, deck.cz_min + deck.h):
		for cx in range(deck.cx_min, deck.cx_min + deck.w):
			var i: int = (cz - deck.cz_min) * deck.w + (cx - deck.cx_min)
			if deck.solid[i] != 0:
				dest[i] = 0.0
				continue
			# Backtrace using supplied velocity field
			var sx: float = float(cx) - vx_use[i] * ADVECT_SCALE
			var sz: float = float(cz) - vz_use[i] * ADVECT_SCALE
			sx = clampf(sx, float(deck.cx_min) + 0.5, float(deck.cx_min + deck.w - 1) - 0.5)
			sz = clampf(sz, float(deck.cz_min) + 0.5, float(deck.cz_min + deck.h - 1) - 0.5)
			# Bilinear sample
			var ix: int = int(floor(sx))
			var iz: int = int(floor(sz))
			var fx: float = sx - float(ix)
			var fz: float = sz - float(iz)
			var lx: int = ix - deck.cx_min
			var lz: int = iz - deck.cz_min
			# Clamp to bounds
			lx = clampi(lx, 0, deck.w - 2)
			lz = clampi(lz, 0, deck.h - 2)
			var i00: int = lz * deck.w + lx
			var i10: int = i00 + 1
			var i01: int = i00 + deck.w
			var i11: int = i01 + 1
			# Solid cells contribute 0 (smoke can't be sampled from a wall).
			var s00: float = 0.0 if deck.solid[i00] != 0 else float(source[i00])
			var s10: float = 0.0 if deck.solid[i10] != 0 else float(source[i10])
			var s01: float = 0.0 if deck.solid[i01] != 0 else float(source[i01])
			var s11: float = 0.0 if deck.solid[i11] != 0 else float(source[i11])
			var sx0: float = lerp(s00, s10, fx)
			var sx1: float = lerp(s01, s11, fx)
			dest[i] = lerp(sx0, sx1, fz)

# Tick --------------------------------------------------------------------

func _process(delta: float) -> void:
	if not _ready_for_sim: return
	if get_tree().paused: return
	_tick_acc += delta
	_debug_acc += delta
	var safety: int = 4
	while _tick_acc >= TICK_INTERVAL and safety > 0:
		_tick(TICK_INTERVAL)
		_tick_acc -= TICK_INTERVAL
		safety -= 1
	if _tick_acc > TICK_INTERVAL: _tick_acc = TICK_INTERVAL
	if _debug_acc >= 2.0:
		_debug_acc = 0.0
		var msg := "[smoke] fires=%d" % _fires.size()
		for d in _decks:
			var maxv := 0.0
			var nonzero := 0
			for i in range(d.density.size()):
				if d.density[i] > RENDER_THRESHOLD:
					nonzero += 1
				if d.density[i] > maxv:
					maxv = d.density[i]
			msg += " deck%d: live=%d max=%.2f" % [d.deck_idx, nonzero, maxv]
		print(msg)
	_update_visuals()

func _tick(dt: float) -> void:
	for deck in _decks:
		_tick_deck(deck, dt)

func _tick_deck(deck: DeckSmoke, dt: float) -> void:
	# Refresh connection mask each tick — door states may have changed.
	_refresh_conn(deck)
	# 1. Inject density + outward velocity at fires. One pass per fire
	# (multiple per room are summed naturally as separate cell injections).
	for fire_id in _fires.keys():
		var f: Dictionary = _fires[fire_id]
		var room_id: String = f["room_id"]
		if int(_room_to_deck.get(room_id, -1)) != deck.deck_idx: continue
		var pos: Vector3 = f["pos"]
		var cx: int = int(floor(pos.x / CELL_SIZE))
		var cz: int = int(floor(pos.z / CELL_SIZE))
		if cx < deck.cx_min or cx >= deck.cx_min + deck.w: continue
		if cz < deck.cz_min or cz >= deck.cz_min + deck.h: continue
		var i: int = (cz - deck.cz_min) * deck.w + (cx - deck.cx_min)
		if deck.solid[i] != 0: continue
		var intensity: float = ShipState.get_room_fire(room_id)
		if intensity <= 0.0: intensity = 0.5
		var add: float = FIRE_DENSITY_RATE * intensity * dt
		deck.density[i] = min(float(deck.density[i]) + add, MAX_DENSITY)
		# Inject a small outward kick in all available directions from
		# the fire cell so smoke pushes itself out rather than piling.
		var kick: float = FIRE_VEL_OUTWARD * intensity
		var m: int = deck.conn[i]
		if m & CONN_PX: deck.vx[i + 1] += kick * dt / TICK_INTERVAL
		if m & CONN_NX: deck.vx[i - 1] -= kick * dt / TICK_INTERVAL
		if m & CONN_PZ: deck.vz[i + deck.w] += kick * dt / TICK_INTERVAL
		if m & CONN_NZ: deck.vz[i - deck.w] -= kick * dt / TICK_INTERVAL
	# 2. Damping (energy bleed so the sim doesn't run away).
	for i in range(deck.vx.size()):
		deck.vx[i] *= VEL_DAMPING
		deck.vz[i] *= VEL_DAMPING
	# 3. Self-advect velocity (velocity carries itself along — gives
	# curls and vortices when the field is nontrivial). Both vx and vz
	# must use the SAME pre-advection velocity field for backtrace.
	for i in range(deck.vx.size()):
		deck.vx_prev[i] = deck.vx[i]
		deck.vz_prev[i] = deck.vz[i]
	_advect_field(deck, deck.vx, deck.vx_prev, deck.vx_prev, deck.vz_prev)
	_advect_field(deck, deck.vz, deck.vz_prev, deck.vx_prev, deck.vz_prev)
	# NOTE: pressure projection (∇·v=0 enforcement) is intentionally
	# omitted. With a point velocity source from each fire and no
	# buoyancy force to balance it, the projection mathematically
	# cancels the source's outward push and the smoke doesn't spread.
	# Without projection mass conservation is approximate, but visually
	# the smoke flows outward as the fire keeps adding kicks — which
	# is what we actually want.
	# 4. Diffuse density — equalize between connected neighbors. Multiple
	# passes per tick give the equivalent of much higher diffusion
	# (Stam-style implicit solver in cheap explicit form). Without this,
	# the wavefront stalls and far cells never become visible.
	for _p in range(DIFFUSION_PASSES):
		_diffuse_density(deck, dt)
	# 5. Advect density along the velocity field — THIS is where smoke
	# moves in curls / plumes / directional outflow (on top of diffusion).
	for i in range(deck.density.size()):
		deck.density_prev[i] = deck.density[i]
	_advect_field(deck, deck.density, deck.density_prev, deck.vx, deck.vz)
	# 7. Vents.
	if PowerManager.is_active("o2_recycler"):
		var rec_hp: float = ShipState.get_subsystem_hp("o2_recycler")
		if rec_hp > 0.0:
			var drain: float = RECYCLER_DRAIN * rec_hp * dt
			for i in range(deck.density.size()):
				if deck.solid[i] == 0:
					deck.density[i] = max(float(deck.density[i]) - drain, 0.0)
	var combat = ShipState.combat
	if combat != null and combat.has_method("get_active_leaks"):
		var leaks: Array = combat.get_active_leaks()
		for leak in leaks:
			var lp = leak.get("world_pos", null)
			if lp == null: continue
			var lcx: int = int(floor(lp.x / CELL_SIZE))
			var lcz: int = int(floor(lp.z / CELL_SIZE))
			# Vent leak cell + immediate neighbors.
			for dx in [-1, 0, 1]:
				for dz in [-1, 0, 1]:
					var tx: int = lcx + dx
					var tz: int = lcz + dz
					if tx < deck.cx_min or tx >= deck.cx_min + deck.w: continue
					if tz < deck.cz_min or tz >= deck.cz_min + deck.h: continue
					var li: int = (tz - deck.cz_min) * deck.w + (tx - deck.cx_min)
					if deck.solid[li] != 0: continue
					deck.density[li] = max(float(deck.density[li])
						- LEAK_VENT_RATE * dt, 0.0)
	# 8. Threshold tiny values to keep numbers clean.
	for i in range(deck.density.size()):
		if deck.density[i] < SIM_THRESHOLD:
			deck.density[i] = 0.0

# Visualization -----------------------------------------------------------

func _update_visuals() -> void:
	for deck in _decks:
		var active_idxs: Array = []
		for i in range(deck.density.size()):
			if deck.density[i] >= RENDER_THRESHOLD:
				active_idxs.append(i)
		var n: int = active_idxs.size()
		if deck.multimesh.instance_count != n:
			deck.multimesh.instance_count = n
		for k in range(n):
			var i: int = active_idxs[k]
			var cx: int = (i % deck.w) + deck.cx_min
			var cz: int = (i / deck.w) + deck.cz_min
			var wx: float = (float(cx) + 0.5) * CELL_SIZE
			var wz: float = (float(cz) + 0.5) * CELL_SIZE
			deck.multimesh.set_instance_transform(k,
				Transform3D(Basis(), Vector3(wx, Y_OFFSET, wz)))
			deck.multimesh.set_instance_custom_data(k,
				Color(1, 1, 1, float(deck.density[i])))
