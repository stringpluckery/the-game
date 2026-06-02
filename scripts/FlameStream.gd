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

var _elapsed: float = 0.0

func _ready() -> void:
	hframes = SHEET_HFRAMES
	vframes = SHEET_VFRAMES
	frame = 0
	billboard = BaseMaterial3D.BILLBOARD_DISABLED
	transparent = true
	shaded = false
	# Lay flat in XZ so top-down camera sees the full flare.
	rotation = Vector3(-PI / 2.0, 0.0, 0.0)
	set_process(true)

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
