// Selection glow, the way Roblox Highlight reads: a thin saturated rim right on the
// silhouette plus a faint tint over the whole body, so the object is unmistakably
// "the one" without turning into a flat coloured blob.
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_back, shadows_disabled, fog_disabled;

uniform vec4 glow_color : source_color = vec4(1.0, 0.74, 0.24, 1.0);
uniform float amount : hint_range(0.0, 1.0) = 0.0;
uniform float rim_power : hint_range(0.5, 6.0) = 4.2;
uniform float fill : hint_range(0.0, 0.6) = 0.09;

void fragment() {
	float facing = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float rim = pow(1.0 - facing, rim_power);
	ALBEDO = glow_color.rgb;
	ALPHA = amount * clamp(fill + 1.15 * rim, 0.0, 1.0);
}
