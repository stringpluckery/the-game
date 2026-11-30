extends Sprite3D
# FlameStream — sprite emitter spawned at the flamethrower muzzle while
# the player holds fire. Plays the fire_blast loop with a one-shot intro
# (frames 0..INTRO_END_FRAME) followed by a continuous loop of the
# steady portion (INTRO_END_FRAME+1..end). Releasing fire frees the node;
# re-pressing fire spawns a fresh instance so the intro plays again.

const SHEET_HFRAMES := 12
const SHEET_VFRAMES := 8
const SHEET_FRAME_COUNT := 86
const INTRO_END_FRAME := 11      # frames 0..11 = intro flare-up (one-shot)
const FPS := 30.0

# Texture-art correction. The artist drew each flame frame leaning from the
# lower-left of its 192x192 cell (base ~ pixel (77, 180)) up toward the
# upper-right (tip ~ pixel (119, 42)). With only the X-tilt applied, that
# puts the visible flame base offset from the sprite anchor by a noticeable
# amount along world +X and +Z. We:
#   1. Yaw the sprite around world Y so the flame's slanted axis lands on -Z.
#   2. Shift the sprite so the (post-rotation) base coincides with the
#      anchor point of the parent (the muzzle we're attached to).
# These values are derived from measuring the atlas; if the art is repainted
# they must be re-measured.
const YAW_CORRECTION_RAD := 0.385      # ~22 deg, removes diagonal lean
const BASE_OFFSET_PX_X := 6.45         # world +X offset of base after rotation
const BASE_OFFSET_PX_Z := 85.87        # world +Z offset of base after rotation

var _elapsed: float = 0.0
# Recorded at unit scale so set_length() can scale relative to it without
# accumulating error from repeated calls.
var _base_position: Vector3 = Vector3.ZERO
# Canonical full flame length in world meters. Derived from the pixel
# distance between base (y=180) and tip (y=42) in a 192px cell, times
# pixel_size. Used to convert a requested meter length into a uniform
# scale factor for the sprite.
const FULL_LENGTH_PX := 138.0   # (180 - 42)

func _ready() -> void:
	hframes = SHEET_HFRAMES
	vframes = SHEET_VFRAMES
	frame = 0
	billboard = BaseMaterial3D.BILLBOARD_DISABLED
	transparent = true
	shaded = false
	# X-tilt lays the sprite flat for top-down view; Y-yaw straightens the
	# diagonal artwork so the flame axis aligns with world -Z (forward).
	rotation = Vector3(-PI / 2.0, YAW_CORRECTION_RAD, 0.0)
	# Place sprite so the visible flame BASE coincides with the parent
	# anchor — same scaling as pixel_size so this stays correct if the
	# caller adjusts it.
	position = Vector3(-BASE_OFFSET_PX_X * pixel_size, 0.0,
		-BASE_OFFSET_PX_Z * pixel_size)
	_base_position = position
	set_process(true)

func set_length(meters: float) -> void:
	# Uniformly scale the sprite so its visible length matches `meters`.
	# Because both the BASE offset (from sprite center) and the position
	# (which compensates for that offset) scale linearly with the sprite
	# size, multiplying position by the same factor keeps the BASE locked
	# to the parent node's origin while the TIP retracts.
	var full_length: float = FULL_LENGTH_PX * pixel_size
	if full_length <= 0.0: return
	var s: float = clampf(meters / full_length, 0.10, 1.0)
	scale = Vector3(s, s, s)
	position = _base_position * s

func _process(delta: float) -> void:
	_elapsed += delta
	var idx_total: int = int(_elapsed * FPS)
	if idx_total <= INTRO_END_FRAME:
		# Intro: walk 0 → INTRO_END_FRAME exactly once
		frame = idx_total
	else:
		# Steady loop after intro: cycle through the remaining frames.
		var loop_len: int = SHEET_FRAME_COUNT - INTRO_END_FRAME - 1
		if loop_len <= 0:
			frame = SHEET_FRAME_COUNT - 1
		else:
			var loop_idx: int = (idx_total - INTRO_END_FRAME - 1) % loop_len
			frame = INTRO_END_FRAME + 1 + loop_idx
