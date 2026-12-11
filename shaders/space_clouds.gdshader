shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_back;

// 云壳 —— 移植自 earth-migration (js/beyond/earth.js) 的 clouds fragmentShader(MIT),去掉发动机照明的项。
// cloud_gain 是卡门线专用:相机低时整张 4k 云图糊成一片奶白(1 纹素 ≈ 10km),随高度淡入。

uniform sampler2D cloud_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 sun_dir = vec3(0.0, 0.707, 0.707);
uniform float sun_i = 1.0;
uniform vec3 key_col = vec3(0.72, 0.84, 1.0);    // 与地球同一冷白主光
uniform vec3 amb = vec3(0.014, 0.016, 0.022);
uniform float freeze : hint_range(0.0, 1.4) = 0.98;
uniform float cloud_off = 0.0;
uniform float cloud_gain : hint_range(0.0, 1.0) = 1.0;

varying vec2 v_uv;
varying vec3 v_n;
varying vec3 v_wp;

void vertex() {
	v_uv = UV;
	v_n = normalize(mat3(MODEL_MATRIX) * NORMAL);
	v_wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float d = texture(cloud_tex, v_uv + vec2(cloud_off, 0.0)).r;
	d = smoothstep(0.05, 0.85, d) * (1.0 - 0.25 * freeze);
	vec3 N = normalize(v_n), L = normalize(sun_dir), V = normalize(CAMERA_POSITION_WORLD - v_wp);
	float ndl = dot(N, L), lit = smoothstep(-0.1, 0.25, ndl);
	vec3 sun_col = mix(vec3(1.0, 0.42, 0.2), vec3(1.0, 0.98, 0.95), smoothstep(-0.02, 0.3, ndl));
	// only the sunlit cloud edges at the terminator glow
	float silver = pow(max(dot(-V, L), 0.0), 8.0) * (1.0 - d) * 0.6 * smoothstep(-0.12, 0.02, ndl) * (1.0 - smoothstep(0.02, 0.35, ndl));
	// the same isotropic starlight fill as the ground below, at cloud albedo — otherwise night-side clouds
	// are darker than the ice they cover and read as black swirls
	vec3 col = sun_col * key_col * (lit * 1.05 + silver) * sun_i + 0.9 * amb * 0.45;
	ALBEDO = col;
	ALPHA = d * mix(0.35, 0.95, smoothstep(0.0, 0.3, max(dot(N, V), 0.0))) * cloud_gain;
}
