shader_type spatial;
render_mode unshaded, cull_back, depth_draw_opaque, shadows_disabled;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform bool use_tex = true;
uniform vec4 albedo_color : source_color = vec4(1.0);

// 三渲二：不走 Godot 的物理光照，直接用一条“假光”做二值化，颜色可控、不过曝
uniform vec3 light_dir_world = vec3(-0.45, -0.55, -0.70); // 光“射向”的方向
uniform float shadow_step = 0.20;   // NdotL 分界
uniform float shadow_soft = 0.02;   // 0 = 完全硬边，略大一点可抗锯齿
uniform vec3 shadow_tint : source_color = vec3(0.56, 0.62, 0.84);
uniform vec3 rim_color : source_color = vec3(1.0, 0.96, 0.90);
uniform float rim_power = 3.0;
uniform float rim_strength = 0.13;

void fragment() {
	vec3 base = albedo_color.rgb;
	if (use_tex) {
		base *= texture(albedo_tex, UV).rgb;
	}
	// NORMAL / VIEW_MATRIX 在片元里都是视图空间，把世界方向转进来
	vec3 L = normalize((VIEW_MATRIX * vec4(normalize(light_dir_world), 0.0)).xyz);
	vec3 n = normalize(NORMAL);
	float ndl = clamp(dot(n, -L), 0.0, 1.0);
	float band = smoothstep(shadow_step - shadow_soft, shadow_step + shadow_soft, ndl);
	vec3 shade = mix(shadow_tint, vec3(1.0), band);
	float rim = pow(1.0 - clamp(dot(n, VIEW), 0.0, 1.0), rim_power);
	ALBEDO = base * shade + rim_color * rim * rim_strength;
}
