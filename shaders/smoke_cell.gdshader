shader_type spatial;
// blend_mix + depth_draw_opaque is the standard combo for an
// alpha-blended decal that doesn't write to depth. unshaded keeps fog
// lights from washing the color; cull_disabled lets both faces draw
// (since some quads may end up viewed from below at glancing angles).
render_mode unshaded, blend_mix, depth_draw_opaque, cull_disabled;

uniform sampler2D cloud_texture: filter_linear, repeat_disable;
uniform vec3 smoke_color: source_color = vec3(0.08, 0.08, 0.09);
uniform float opacity_scale: hint_range(0.0, 4.0) = 1.4;

varying float v_density;

void vertex() {
	v_density = INSTANCE_CUSTOM.a;
}

void fragment() {
	float tex_a = texture(cloud_texture, UV).a;
	ALBEDO = smoke_color;
	ALPHA = tex_a * v_density * opacity_scale;
}
