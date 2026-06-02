extends Sprite3D
# FireSurface — looping fire decal placed on the floor where something
# ignited. One of 4 visual variants chosen randomly per ignition for
# variety. Plays continuously while the owning room still has fire;
# Combat.gd frees the node when the room extinguishes.

const VARIANTS := [
	{"path": "art/textures/vfx/fire_surface_a.png", "h": 16, "v": 16, "n": 240},
	{"path": "art/textures/vfx/fire_surface_b.png", "h": 16, "v": 13, "n": 197},
	{"path": "art/textures/vfx/fire_surface_c.png", "h": 16, "v": 13, "n": 197},
	{"path": "art/textures/vfx/fire_surface_d.png", "h": 16, "v": 14, "n": 210},
]
const FPS := 30.0

var _elapsed: float = 0.0
var _frame_count: int = 1

func _ready() -> void:
	billboard = BaseMaterial3D.BILLBOARD_DISABLED
	transparent = true
	shaded = false
	# Lay flat on floor — top-down view sees the burning patch from above.
	rotation = Vector3(-PI / 2.0, randf() * TAU, 0.0)
	# Random offset start so multiple ignitions don't sync.
	_elapsed = randf() * 3.0
	# Pick a variant and load its sheet.
	var v: Dictionary = VARIANTS[randi() % VARIANTS.size()]
	var img := Image.new()
	if img.load(v["path"]) == OK:
		img.generate_mipmaps()
		texture = ImageTexture.create_from_image(img)
		hframes = int(v["h"])
		vframes = int(v["v"])
		_frame_count = int(v["n"])
	frame = 0
	set_process(true)

func _process(delta: float) -> void:
	if _frame_count <= 1: return
	_elapsed += delta
	frame = int(_elapsed * FPS) % _frame_count
