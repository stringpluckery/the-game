shader_type spatial;
// Additive blend — the shield ADDS energy light to the scene rather than
// flatly overlaying a translucent color. Depth test stays enabled
// (default) so the ship's opaque hull/floor occludes the shield where
// the ship sits; depth_draw_disabled so the shield doesn't write its
// own depth and block other transparent draws.
render_mode unshaded, blend_add, depth_draw_never, cull_disabled;

uniform sampler2D source_texture : source_color, filter_linear_mipmap;
uniform vec4 tint : source_color = vec4(0.20, 0.95, 1.00, 1.0);  // cyan
uniform float hframes = 10.0;
uniform float vframes = 9.0;
uniform float current_frame = 0.0;
uniform float intensity : hint_range(0.0, 4.0) = 1.8;   // bloom-feed multiplier
uniform float rim_boost : hint_range(0.0, 3.0) = 1.4;   // outer-edge glow
// Pulse magnitude — 0 = steady (no animation), >0 = recharging breath.
// Script sets this only when at least one quadrant is below its max
// charge cap (i.e. actively recharging).
uniform float pulse_amount : hint_range(0.0, 0.5) = 0.0;

void fragment() {
    // Sprite-sheet cell offset for the current animation frame.
    float col = mod(current_frame, hframes);
    float row = floor(current_frame / hframes);
    vec2 cell_origin = vec2(col / hframes, row / vframes);
    vec2 cell_size = vec2(1.0 / hframes, 1.0 / vframes);
    vec2 sheet_uv = cell_origin + UV * cell_size;
    vec4 src = texture(source_texture, sheet_uv);
    // Luminance carries the hex-grid detail; we recolor to cyan.
    float lum = dot(src.rgb, vec3(0.299, 0.587, 0.114));
    // Breathing pulse — only animates when pulse_amount > 0 (set by
    // script while shields are actively recharging). At full charge
    // pulse_amount = 0 and this resolves to a steady 1.0.
    float pulse = 1.0 + pulse_amount * sin(TIME * 1.4 * 6.2831853);
    // Rim glow: brighter where COLOR.a is dropping (outward — the disc's
    // perimeter), giving a clear bright halo edge.
    float rim = pow(1.0 - COLOR.a, 2.0) * rim_boost;
    vec3 col_rgb = tint.rgb * (lum * intensity + rim) * pulse;
    // Additive output: brightness × vertex alpha fade × source mask.
    ALBEDO = col_rgb * COLOR.a * src.a;
    // ALPHA must be > 0 so Godot's transparent culling doesn't drop the
    // fragment; for additive blend the value itself doesn't matter.
    ALPHA = max(0.001, COLOR.a * src.a);
}
