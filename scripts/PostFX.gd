extends CanvasLayer
# Owns the screen-space post-process. Damage events call `trigger()`;
# intensities decay each frame.

const POST_SHADER := preload("res://shaders/post.gdshader")

var flash_i := 0.0
var flash_color := Vector3(1.0, 0.3, 0.2)
var shake_a := 0.0
var crack_i := 0.0
var static_i := 0.0
var warp_i := 0.0
var darken_i := 0.0
# Pulsed-only effects: spike on damage, decay back to 0 (NOT persistent).
var pulse_scan := 0.0
var pulse_grain := 0.0
var pulse_chromatic := 0.0

var rect: ColorRect

func _ready() -> void:
	layer = 50
	rect = ColorRect.new()
	rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.material = ShaderMaterial.new()
	(rect.material as ShaderMaterial).shader = POST_SHADER
	add_child(rect)

func _process(delta: float) -> void:
	flash_i  = max(0.0, flash_i  - delta * 2.5)
	shake_a  = max(0.0, shake_a  - delta * 6.0)
	crack_i  = max(0.0, crack_i  - delta * 0.7)
	static_i = max(0.0, static_i - delta * 1.4)
	warp_i   = max(0.0, warp_i   - delta * 0.06)
	darken_i = max(0.0, darken_i - delta * 0.35)
	pulse_scan      = max(0.0, pulse_scan      - delta * 1.2)
	pulse_grain     = max(0.0, pulse_grain     - delta * 0.7)
	pulse_chromatic = max(0.0, pulse_chromatic - delta * 0.012)
	var shake := Vector2.ZERO
	if shake_a > 0.01:
		shake = Vector2(randf_range(-1, 1), randf_range(-1, 1)) * shake_a * 0.006
	var m := rect.material as ShaderMaterial
	m.set_shader_parameter("flash_intensity", flash_i)
	m.set_shader_parameter("flash_color", flash_color)
	m.set_shader_parameter("shake_offset", shake)
	m.set_shader_parameter("crack_intensity", crack_i)
	m.set_shader_parameter("static_intensity", static_i)
	m.set_shader_parameter("warp_intensity", warp_i)
	m.set_shader_parameter("darken_edges", darken_i)
	m.set_shader_parameter("pulse_scanline", pulse_scan)
	m.set_shader_parameter("pulse_grain", pulse_grain)
	m.set_shader_parameter("pulse_chromatic", pulse_chromatic)

func trigger(damage_type: String, magnitude: float = 1.0) -> void:
	# Common: small grain pulse on any hit — texture is an EVENT, not background.
	pulse_grain = clamp(pulse_grain + 0.10 * magnitude, 0.0, 0.25)
	match damage_type:
		"laser":
			flash_i = clamp(flash_i + 0.55 * magnitude, 0.0, 1.0)
			flash_color = Vector3(0.95, 0.30, 0.22)
			shake_a = clamp(shake_a + 0.6 * magnitude, 0.0, 3.0)
			pulse_chromatic = clamp(pulse_chromatic + 0.006 * magnitude, 0.0, 0.008)
		"missile":
			flash_i = clamp(flash_i + 0.40 * magnitude, 0.0, 1.0)
			flash_color = Vector3(0.95, 0.55, 0.20)
			shake_a = clamp(shake_a + 2.2 * magnitude, 0.0, 4.0)
			crack_i = clamp(crack_i + 0.85 * magnitude, 0.0, 1.0)
			pulse_scan = clamp(pulse_scan + 0.4 * magnitude, 0.0, 0.6)
		"ion":
			static_i = clamp(static_i + 0.7 * magnitude, 0.0, 1.0)
			flash_color = Vector3(0.40, 0.80, 1.00)
			flash_i = clamp(flash_i + 0.30 * magnitude, 0.0, 1.0)
			pulse_scan = clamp(pulse_scan + 0.55 * magnitude, 0.0, 0.7)
		"fire":
			warp_i = clamp(warp_i + 0.05 * magnitude, 0.0, 0.08)
			flash_color = Vector3(0.95, 0.45, 0.10)
			flash_i = clamp(flash_i + 0.35 * magnitude, 0.0, 1.0)
		"breach":
			darken_i = clamp(darken_i + 0.75 * magnitude, 0.0, 1.4)
			flash_color = Vector3(0.30, 0.40, 0.55)
			flash_i = clamp(flash_i + 0.25 * magnitude, 0.0, 1.0)
