shader_type fog;

// Per-room volumetric smoke for top-down view. Renders into Godot's
// volumetric-fog pass so the firelight from the room's OmniLight3D
// genuinely illuminates the smoke from inside.
//
// Density build:
//   * inline animated simplex3d noise — internal swirl, no texture
//   * SDF-based edge fade — smooth boundary at the FogVolume edge
//     instead of a hard cube cutoff
//   * radial source falloff — densest at the fire source, thinning to
//     nothing at `source_radius`, giving the cloud a clear origin
//   * density_scale uniform driven from GDScript by the room's
//     simulated smoke value (0..1)
//
// Simplex3d implementation adapted from CBerry22's MIT-licensed
// Reactive-Smoke-in-Godot-4 project — high-quality 3D noise inline so
// we don't need a NoiseTexture3D resource.

uniform float density_scale : hint_range(0.0, 32.0) = 0.0;
// Up to MAX_SOURCES contributing source points — local fire and/or
// open doorways carrying smoke in from smoky neighbors. Each source
// has a world position (XZ used for falloff) and a weight (0..1
// indicating how much smoke is coming from it). Density at any sample
// point is the MAX across all active sources, so an open second door
// adds its own plume to the room without displacing the first.
// One source per FIRE that reaches this room. For a fire's own room the
// source is the fire itself with path_offset 0. For an adjacent (or
// further) room the source is the DOOR where the smoke enters this
// room — and path_offset is the distance the smoke has already traveled
// from the fire through previous open doors. Total fire→sample distance
// is (path_offset + distance from source to sample), so the cloud
// renders as ONE continuous radial cloud from the original fire,
// routed through whatever open doors connect them.
const int MAX_SOURCES = 4;
uniform int source_count : hint_range(0, 4) = 0;
uniform vec3 source_positions[MAX_SOURCES];
uniform float source_weights[MAX_SOURCES];
uniform float source_path_offsets[MAX_SOURCES];
// Smoke level 0..1 — drives how far from each source the cloud has
// spread. At 0 each source is a tiny puff; at 1 each source's
// contribution fills the room.
uniform float fill_amount : hint_range(0.0, 1.0) = 0.0;
uniform float source_radius_min = 1.2;   // radius at fill=0
uniform float source_radius_max = 7.5;   // radius at fill=1
uniform vec4 albedo : source_color = vec4(0.08, 0.08, 0.09, 1.0);
uniform float edge_fade = 0.6;
uniform float scroll_speed = 0.10;
uniform float swirl_amount : hint_range(0.0, 1.0) = 0.7;

// --- Simplex3D noise (CBerry22 / MIT) -----------------------------------

vec3 random3(vec3 c) {
	float j = 4096.0 * sin(dot(c, vec3(17.0, 59.4, 15.0)));
	vec3 r;
	r.z = fract(512.0 * j);
	j *= 0.125;
	r.x = fract(512.0 * j);
	j *= 0.125;
	r.y = fract(512.0 * j);
	return r - 0.5;
}

const float F3 = 0.3333333;
const float G3 = 0.1666667;

float simplex3d(vec3 p) {
	p = p * 5.0;
	vec3 s = floor(p + dot(p, vec3(F3)));
	vec3 x = p - s + dot(s, vec3(G3));
	vec3 e = step(vec3(0.0), x - x.yzx);
	vec3 i1 = e * (1.0 - e.zxy);
	vec3 i2 = 1.0 - e.zxy * (1.0 - e);
	vec3 x1 = x - i1 + G3;
	vec3 x2 = x - i2 + 2.0 * G3;
	vec3 x3 = x - 1.0 + 3.0 * G3;
	vec4 w, d;
	w.x = dot(x, x);
	w.y = dot(x1, x1);
	w.z = dot(x2, x2);
	w.w = dot(x3, x3);
	w = max(0.6 - w, 0.0);
	d.x = dot(random3(s), x);
	d.y = dot(random3(s + i1), x1);
	d.z = dot(random3(s + i2), x2);
	d.w = dot(random3(s + 1.0), x3);
	w *= w;
	w *= w;
	d *= w;
	return dot(d, vec4(52.0));
}

const mat3 rot1 = mat3(vec3(-0.37, 0.36, 0.85), vec3(-0.14, -0.93, 0.34), vec3(0.92, 0.01, 0.4));
const mat3 rot2 = mat3(vec3(-0.55, -0.39, 0.74), vec3(0.33, -0.91, -0.24), vec3(0.77, 0.12, 0.63));
const mat3 rot3 = mat3(vec3(-0.71, 0.52, -0.47), vec3(-0.08, -0.72, -0.68), vec3(-0.7, -0.45, 0.56));

float simplex3d_fractal(vec3 m) {
	return   0.5333333 * simplex3d(m * rot1)
		+ 0.2666667 * simplex3d(2.0 * m * rot2)
		+ 0.1333333 * simplex3d(4.0 * m * rot3)
		+ 0.0666667 * simplex3d(8.0 * m);
}

// ------------------------------------------------------------------------

void fog() {
	// Animated 3D noise scrolled by TIME for continuous flow.
	float n = simplex3d_fractal(vec3(UVW.x, UVW.y - TIME * scroll_speed, UVW.z));
	n = 0.5 + 0.5 * n;   // -> [0, 1]
	// SDF-based edge fade — soft boundary at the FogVolume edges so the
	// box doesn't read as a cube. SDF is negative inside, positive out;
	// near edge SDF is small, deep inside it's strongly negative.
	float edge_mask = pow(clamp(-2.0 * SDF / min(min(SIZE.x, SIZE.y), SIZE.z), 0.0, 1.0), edge_fade);
	// base_fill — uniform density representing the room's ACCUMULATED
	// smoke. This is the "container is filling up" visual: as the
	// room's simulated smoke level rises, the whole volume fills with
	// a corresponding haze, regardless of whether an active fire is
	// reaching it. Trapped smoke after doors close stays visible at
	// the room's level.
	//
	// active sources — radial clouds from each fire, routed through
	// open doors via path_offset. These add LOCAL emphasis where the
	// fire is or where its smoke is currently entering. They blend
	// with the base via max() so an active source can punch above
	// the haze near its emission point but can't take the room below
	// what its accumulated smoke says.
	float base_fill = fill_amount * 0.35;
	float fill_radius = mix(source_radius_min, source_radius_max, fill_amount);
	float src_radial = 0.0;
	for (int i = 0; i < source_count; i++) {
		float w = source_weights[i];
		if (w <= 0.001) continue;
		float dist_here = length(WORLD_POSITION.xz - source_positions[i].xz);
		float total = source_path_offsets[i] + dist_here;
		float f = (1.0 - smoothstep(0.0, fill_radius, total)) * w;
		src_radial = max(src_radial, f);
	}
	float src_falloff = max(base_fill, src_radial);
	// Compose density. The swirl_amount knob blends between a uniform
	// fill and a heavily noise-shaped cloud — useful for tuning later.
	float shaped = mix(1.0, n, swirl_amount);
	DENSITY = density_scale * shaped * edge_mask * src_falloff;
	ALBEDO = albedo.rgb;
}
