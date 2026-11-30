extends Sprite3D
# FireSurface — 48-frame fireball flipbook used as the burning-room decal,
# plus a live-flickering point light so the fire actually casts warm
# orange illumination into the room.
#
# Lifecycle has three phases:
#   1. INTRO (frames 0..7)  — one-shot flare-up when fire catches.
#   2. LOOP  (frames 8..19) — peak burn cycled while the room still has fire.
#   3. OUTRO (frames 20..47) — one-shot die-down when ShipState clears the
#      room's fire; the node free's itself after the last frame.
#
# Intensity is driven externally via set_intensity(0..1) — both the sprite
# scale and the firelight energy track it, so a small smoldering room
# glows dimly while a fully engulfed one floods the walls.

const SHEET_PATH := "art/textures/vfx/fire_surface.png"
const SHEET_HFRAMES := 8
const SHEET_VFRAMES := 6
const SHEET_FRAME_COUNT := 48
const INTRO_END := 7
const LOOP_END := 19
const FPS_INTRO := 20.0
const FPS_LOOP := 12.0
const FPS_OUTRO := 20.0

# Firelight tuning. Energy = base * intensity * flicker, where flicker is
# a fast noise-summed signal that gives the light its "living" quiver.
const LIGHT_RANGE := 6.0
const LIGHT_ENERGY_BASE := 4.5      # max energy at intensity=1, flicker=1
const LIGHT_COLOR := Color(1.00, 0.55, 0.18)
const FLICKER_AMPLITUDE := 0.35      # how deep the dips go (1 - amp .. 1)
const FLICKER_RATE_A := 11.7         # primary jitter (Hz)
const FLICKER_RATE_B := 4.3          # slower secondary breath
const FLICKER_RATE_C := 23.1         # micro-shimmer

enum Phase { INTRO, LOOP, OUTRO, DONE }

var _phase: int = Phase.INTRO
var _phase_t: float = 0.0
var _intensity: float = 0.10
var _flicker_t: float = 0.0
var _light: OmniLight3D = null
static var _shared_texture: ImageTexture = null

func _ready() -> void:
	billboard = BaseMaterial3D.BILLBOARD_DISABLED
	transparent = true
	shaded = false
	rotation = Vector3(-PI / 2.0, randf() * TAU, 0.0)
	if _shared_texture == null:
		var img := Image.new()
		if img.load(SHEET_PATH) == OK:
			img.generate_mipmaps()
			_shared_texture = ImageTexture.create_from_image(img)
	texture = _shared_texture
	hframes = SHEET_HFRAMES
	vframes = SHEET_VFRAMES
	frame = 0
	# Warm firelight that flickers. Sits a bit above the sprite so the cone
	# spills onto walls and the ceiling.
	_light = OmniLight3D.new()
	_light.light_color = LIGHT_COLOR
	_light.omni_range = LIGHT_RANGE
	_light.omni_attenuation = 1.6
	_light.light_energy = 0.0
	_light.position = Vector3(0, 0.0, 0.6)   # in sprite-local; the X-tilt
	                                          # rotates this to ~0.6m above floor
	# Volumetric energy boost so the light interacts with the room fog —
	# helps the glow read in haze and smoke.
	_light.light_volumetric_fog_energy = 2.5
	_light.shadow_enabled = false
	add_child(_light)
	# Random per-instance phase offset so multiple fires don't flicker in sync.
	_flicker_t = randf() * 100.0
	set_process(true)

func set_intensity(value: float) -> void:
	_intensity = clampf(value, 0.0, 1.0)

func start_outro() -> void:
	if _phase == Phase.OUTRO or _phase == Phase.DONE: return
	_phase = Phase.OUTRO
	_phase_t = 0.0

func _process(delta: float) -> void:
	_phase_t += delta
	_flicker_t += delta
	# Flicker = sum of three sinusoids at different rates, normalized to
	# [1 - amp, 1]. Gives a quiver that never goes fully dark but reads as
	# alive rather than a static spotlight.
	var n: float = (sin(_flicker_t * FLICKER_RATE_A)
		+ 0.55 * sin(_flicker_t * FLICKER_RATE_B + 1.7)
		+ 0.35 * sin(_flicker_t * FLICKER_RATE_C + 4.1))
	n = (n / 1.90) * 0.5 + 0.5   # map to ~[0..1]
	var flicker: float = 1.0 - FLICKER_AMPLITUDE * (1.0 - n)
	if _light:
		# Light fades down with fire intensity. In OUTRO, taper to zero
		# across the die-down so the room slowly returns to its base lit.
		var phase_mul: float = 1.0
		if _phase == Phase.OUTRO:
			var outro_len_s: float = float(SHEET_FRAME_COUNT - LOOP_END - 1) / FPS_OUTRO
			phase_mul = clampf(1.0 - (_phase_t / outro_len_s), 0.0, 1.0)
		_light.light_energy = LIGHT_ENERGY_BASE * _intensity * flicker * phase_mul
	match _phase:
		Phase.INTRO:
			var idx: int = int(_phase_t * FPS_INTRO)
			if idx >= INTRO_END + 1:
				_phase = Phase.LOOP
				_phase_t = 0.0
				frame = INTRO_END + 1
			else:
				frame = idx
		Phase.LOOP:
			var loop_len: int = LOOP_END - INTRO_END
			var idx: int = int(_phase_t * FPS_LOOP) % loop_len
			frame = INTRO_END + 1 + idx
		Phase.OUTRO:
			var outro_len: int = SHEET_FRAME_COUNT - LOOP_END - 1
			var idx: int = int(_phase_t * FPS_OUTRO)
			if idx >= outro_len:
				_phase = Phase.DONE
				queue_free()
			else:
				frame = LOOP_END + 1 + idx
		Phase.DONE:
			pass
