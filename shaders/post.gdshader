// Full-screen post-process. Always on: vignette + scanlines + grain +
// faint chromatic aberration. Damage-driven uniforms layered on top.

shader_type canvas_item;

uniform sampler2D SCREEN_TEX : hint_screen_texture, repeat_disable, filter_linear;

// Baseline (default near-zero — set by PostFX during events, not always on)
uniform float vignette_strength : hint_range(0.0, 2.0) = 0.30;
uniform float scanline_intensity : hint_range(0.0, 1.0) = 0.0;
uniform float scanline_density = 480.0;
uniform float grain_intensity : hint_range(0.0, 0.4) = 0.0;
uniform float chromatic_aberration : hint_range(0.0, 0.01) = 0.0;
// Pulsed during damage; PostFX raises them and decays back to 0.
uniform float pulse_scanline : hint_range(0.0, 1.0) = 0.0;
uniform float pulse_grain : hint_range(0.0, 0.4) = 0.0;
uniform float pulse_chromatic : hint_range(0.0, 0.01) = 0.0;

// Damage-driven (set from PostFX.gd at runtime)
uniform vec3 flash_color = vec3(1.0, 0.25, 0.18);
uniform float flash_intensity : hint_range(0.0, 1.0) = 0.0;
uniform vec2 shake_offset = vec2(0.0);
uniform float darken_edges : hint_range(0.0, 1.5) = 0.0;   // breach
uniform float static_intensity : hint_range(0.0, 1.0) = 0.0; // ion
uniform float warp_intensity : hint_range(0.0, 0.1) = 0.0;   // fire
uniform float crack_intensity : hint_range(0.0, 1.0) = 0.0;  // missile

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float crack_field(vec2 uv) {
	// Faux hairline cracks: thin bright lines on a hash field
	vec2 p = uv * 12.0;
	vec2 i = floor(p);
	vec2 f = fract(p) - 0.5;
	float angle = hash(i) * 6.2831;
	vec2 dir = vec2(cos(angle), sin(angle));
	float d = abs(dot(f, dir));
	return smoothstep(0.025, 0.0, d) * step(0.5, hash(i + 1.7));
}

void fragment() {
	vec2 uv = SCREEN_UV + shake_offset;

	// Fire-warp: subtle vertical wobble
	if (warp_intensity > 0.0) {
		float w = sin(uv.y * 80.0 + TIME * 8.0) * warp_intensity;
		uv.x += w;
	}

	// Chromatic aberration (event-driven only)
	float ca = chromatic_aberration + pulse_chromatic + flash_intensity * 0.004;
	vec3 col;
	col.r = texture(SCREEN_TEX, uv + vec2(ca, 0.0)).r;
	col.g = texture(SCREEN_TEX, uv).g;
	col.b = texture(SCREEN_TEX, uv - vec2(ca, 0.0)).b;

	// Ion static
	if (static_intensity > 0.0) {
		float n = hash(uv * 1024.0 + TIME * 60.0);
		vec3 sc = vec3(n * 0.55, n * 0.85, n * 1.1);
		col = mix(col, sc, static_intensity * 0.55);
		// vertical glitch bands
		float band = step(0.985, hash(vec2(floor(uv.y * 60.0), floor(TIME * 12.0))));
		col = mix(col, vec3(0.4, 0.8, 1.0), band * static_intensity * 0.6);
	}

	// Damage flash tint
	col = mix(col, flash_color, flash_intensity * 0.45);

	// Crack overlay (missile)
	if (crack_intensity > 0.0) {
		float c = crack_field(uv);
		col = mix(col, vec3(1.0, 0.9, 0.85), c * crack_intensity);
	}

	// Scanlines — only when pulsed
	float total_scan = scanline_intensity + pulse_scanline;
	if (total_scan > 0.001) {
		float scan = 0.5 + 0.5 * sin(uv.y * scanline_density * 3.14159);
		col *= 1.0 - (1.0 - scan) * total_scan;
	}

	// Vignette + breach edge-darkening
	vec2 vuv = uv - 0.5;
	float vd = dot(vuv, vuv);
	float vig = 1.0 - vd * (vignette_strength + darken_edges * 2.5);
	vig = clamp(vig, 0.0, 1.0);
	col *= vig;

	// Film grain — only when pulsed
	float total_grain = grain_intensity + pulse_grain;
	if (total_grain > 0.001) {
		float g = hash(uv * 999.0 + fract(TIME) * 17.0) - 0.5;
		col += g * total_grain;
	}

	COLOR = vec4(col, 1.0);
}
