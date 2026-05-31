// Shield bubble — Fresnel-driven energy field with scrolling noise pattern.
// Mostly transparent at the center, glowing brighter at glancing angles.
// Additive blend so it lays over the scene without darkening it.

shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled;

uniform vec4 base_color : source_color = vec4(0.30, 0.80, 1.0, 1.0);
uniform float intensity : hint_range(0.0, 4.0) = 1.6;
uniform float pulse_speed = 1.3;
uniform float fresnel_power : hint_range(0.5, 6.0) = 2.5;
uniform float pattern_scale = 5.0;
uniform float pattern_speed = 0.15;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		v += a * vnoise(p);
		p *= 2.0;
		a *= 0.5;
	}
	return v;
}

void fragment() {
	// Fresnel — strong at glancing angles, weak head-on
	float fresnel = pow(1.0 - clamp(dot(VIEW, NORMAL), 0.0, 1.0), fresnel_power);

	// Animated noise pattern flowing across the sphere
	vec2 uv = UV * pattern_scale + vec2(TIME * pattern_speed, TIME * pattern_speed * 0.6);
	float n = fbm(uv);

	// Subtle pulse so the field feels powered
	float pulse = 0.75 + 0.25 * sin(TIME * pulse_speed);

	// Composition
	float alpha = fresnel * intensity * pulse * (0.6 + 0.5 * n);
	vec3 color = base_color.rgb * (0.8 + 0.4 * n);

	ALBEDO = color;
	ALPHA = alpha;
	EMISSION = color * fresnel * intensity * 1.6;
}
