extends Sprite3D
class_name FlipbookSprite
# Sprite3D that walks through its hframes×vframes grid at a fixed fps. Set
# `looping = true` for continuous play (e.g. leak gas). Set `looping = false`
# and the node queue_frees itself after the last frame (e.g. one-shot gore).
#
# Configure via:
#   sprite.texture = <sprite_sheet_texture>
#   sprite.hframes = <columns>
#   sprite.vframes = <rows>
#   sprite.fps     = 30.0
#   sprite.looping = true
#   sprite.frame_start = 0    # optional offset into the sheet
#   sprite.frame_count = -1   # -1 = use hframes*vframes
#
# Plus the Sprite3D properties:
#   billboard = BaseMaterial3D.BILLBOARD_ENABLED
#   transparent = true
#   shaded = false
#   pixel_size — controls real-world size

@export var fps: float = 30.0
@export var looping: bool = true
@export var frame_start: int = 0
@export var frame_count: int = -1   # -1 means hframes*vframes - frame_start
# Offset into the cycle this instance starts at. Used for staggering
# multiple sprites so they overlap (continuous coverage from a flipbook
# that ramps up and fades down within a single cycle).
@export var initial_offset_seconds: float = 0.0

var _elapsed: float = 0.0
var _total: int = 0

func _ready() -> void:
	_total = frame_count if frame_count > 0 else (hframes * vframes - frame_start)
	_elapsed = initial_offset_seconds
	var idx: int = int(_elapsed * fps)
	if looping: idx = idx % _total
	frame = frame_start + clamp(idx, 0, _total - 1)

func _process(delta: float) -> void:
	_elapsed += delta
	var idx: int = int(_elapsed * fps)
	if looping:
		idx = idx % _total
	elif idx >= _total:
		queue_free()
		return
	frame = frame_start + idx
