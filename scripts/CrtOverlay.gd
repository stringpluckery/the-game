extends ColorRect
# Subtle post-process pass — does NOT sample the screen texture (that path
# requires a BackBufferCopy and can clobber the world view when set up
# wrong). Instead this just paints a translucent overlay carrying:
#   - Faint horizontal scanlines (CRT)
#   - Optional rolling brightness band (off by default; reserved for jam state)
#   - Radial vignette
#   - Animated film grain (additive noise)
#
# Chromatic aberration and screen-space color grading were dropped from
# this version because they need a proper screen sampler. They can come
# back later via a CompositorEffect (real 3D post-process pipeline)
# rather than a canvas overlay.

const SHADER_CODE := """
shader_type canvas_item;

uniform float scanline_alpha : hint_range(0.0, 1.0) = 0.04;
uniform float scanline_count = 360.0;
uniform float band_y = 1.5;
uniform float band_alpha : hint_range(0.0, 1.0) = 0.0;
uniform float band_width : hint_range(0.001, 0.2) = 0.05;
uniform float vignette_alpha : hint_range(0.0, 1.0) = 0.50;
uniform float vignette_radius : hint_range(0.0, 2.0) = 1.20;
uniform float grain_strength : hint_range(0.0, 0.2) = 0.020;

float rand(vec2 co) {
	return fract(sin(dot(co, vec2(12.9898, 78.233))) * 43758.5453);
}

void fragment() {
	// Scanlines — every other row gets a faint dark stripe.
	float scan_line = step(0.5, fract(SCREEN_UV.y * scanline_count));
	float a = scanline_alpha * scan_line;

	// Rolling band — soft luminance bump (negative = darker stripe).
	float band = smoothstep(band_width, 0.0, abs(SCREEN_UV.y - band_y));
	a += band * band_alpha;

	// Vignette — radial darkening from screen center.
	vec2 c = SCREEN_UV - vec2(0.5);
	float r = length(c) * vignette_radius;
	a += smoothstep(0.5, 0.95, r) * vignette_alpha;

	// Animated film grain — TIME-seeded noise on the alpha channel,
	// alternating dark/light so it reads as texture rather than just darkening.
	float n = rand(SCREEN_UV + vec2(TIME * 0.073, TIME * 0.131)) - 0.5;
	a += abs(n) * grain_strength;

	COLOR = vec4(0.0, 0.0, 0.0, clamp(a, 0.0, 1.0));
}
"""

const BAND_PERIOD := 38.0  # seconds for one full rolling band cycle

var _mat: ShaderMaterial = null
var _t: float = 0.0

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	color = Color.WHITE  # alpha-only output from the shader
	var sh := Shader.new()
	sh.code = SHADER_CODE
	_mat = ShaderMaterial.new()
	_mat.shader = sh
	material = _mat

func _process(delta: float) -> void:
	_t += delta
	var phase: float = fmod(_t, BAND_PERIOD) / BAND_PERIOD
	var y: float = -0.1 + phase * 2.2
	_mat.set_shader_parameter("band_y", y)
