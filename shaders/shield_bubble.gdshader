// 3D bubble shield shader. Vertex-displaced sphere with fresnel-driven
// rim glow and pulsing color. Adapted from godotshaders.com
// (3d-bubble-spatial-shield-shader, CC0). Uniforms exposed so the
// charge-state logic in ShieldBubble.gd can drive color and intensity.

shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, unshaded;

uniform vec4 base_color : source_color = vec4(0.0, 0.5, 1.0, 1.0);
uniform vec4 pulse_color : source_color = vec4(0.5, 0.7, 1.0, 1.0);
uniform float speed : hint_range(0.1, 5.0) = 1.0;
uniform float scale : hint_range(0.1, 10.0) = 1.0;
uniform float distortion : hint_range(0.0, 5.0) = 1.0;
uniform float shield_power : hint_range(0.0, 1.0) = 0.8;
uniform float rim_power : hint_range(0.0, 5.0) = 2.0;
uniform float pulse_frequency : hint_range(0.0, 10.0) = 2.0;
uniform float opacity : hint_range(0.0, 3.0) = 1.0;

// Hull-mask uniforms. The shield discards fragments whose world-XZ
// position falls INSIDE the ship's hull outline polygon so the bubble
// never covers the gameplay area. GDScript pushes Data.HULL_OUTLINE
// into hull_outline[] at startup; hull_outline_count is the live count
// so the polygon loop only iterates real vertices.
const int HULL_MAX = 32;
uniform vec2 hull_outline[HULL_MAX];
uniform int hull_outline_count = 0;

float noise(vec3 p) {
	return fract(sin(dot(p, vec3(12.9898, 78.233, 45.5432))) * 43758.5453);
}

float fbm(vec3 p) {
	float value = 0.0;
	float amplitude = 0.5;
	float frequency = 1.0;
	for (int i = 0; i < 5; i++) {
		value += amplitude * noise(p * frequency);
		amplitude *= 0.5;
		frequency *= 2.0;
	}
	return value;
}

varying vec2 v_world_xz;

void vertex() {
	float displacement = fbm(VERTEX * scale + vec3(0.0, 0.0, TIME * speed)) * distortion;
	VERTEX += NORMAL * displacement * 0.1;
	// World XZ of this vertex — needed in fragment for the hull mask.
	vec4 world = MODEL_MATRIX * vec4(VERTEX, 1.0);
	v_world_xz = world.xz;
}

bool point_in_hull(vec2 p) {
	// Standard ray-casting point-in-polygon. Iterates each edge,
	// flipping the inside flag whenever a horizontal ray from p crosses.
	bool inside = false;
	int j = hull_outline_count - 1;
	for (int i = 0; i < hull_outline_count; i++) {
		vec2 a = hull_outline[i];
		vec2 b = hull_outline[j];
		if ((a.y > p.y) != (b.y > p.y)) {
			float x_cross = a.x + (p.y - a.y) / (b.y - a.y) * (b.x - a.x);
			if (p.x < x_cross) {
				inside = !inside;
			}
		}
		j = i;
	}
	return inside;
}

void fragment() {
	// Hull mask — gameplay area stays unobstructed.
	if (hull_outline_count >= 3 && point_in_hull(v_world_xz)) {
		discard;
	}
	vec3 view_dir = normalize(VIEW);
	vec3 normal = normalize(NORMAL);
	float fresnel = pow(1.0 - dot(normal, view_dir), rim_power);

	vec3 noise_pos = VERTEX * scale + vec3(0.0, 0.0, TIME * speed);
	float noise_val = fbm(noise_pos);

	float pulse = (sin(TIME * pulse_frequency) + 1.0) * 0.5;

	float shield_intensity = mix(shield_power, 1.0, fresnel);
	shield_intensity *= mix(0.8, 1.2, noise_val);
	shield_intensity *= mix(0.9, 1.1, pulse);

	vec4 final_color = mix(base_color, pulse_color, pulse * 0.5);
	final_color.rgb *= shield_intensity;

	ALBEDO = final_color.rgb;
	EMISSION = final_color.rgb * shield_intensity * 2.0;
	ALPHA = clamp(shield_intensity * 1.5 * opacity, 0.0, 1.0);
}
