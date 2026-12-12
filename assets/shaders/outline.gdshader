shader_type spatial;
render_mode unshaded, cull_front, depth_draw_never, shadows_disabled;

uniform vec4 line_color : source_color = vec4(0.16, 0.13, 0.20, 1.0);
uniform float width = 0.010;

void vertex() {
	VERTEX += normalize(NORMAL) * width;
}

void fragment() {
	ALBEDO = line_color.rgb;
	ALPHA = 1.0;
}
