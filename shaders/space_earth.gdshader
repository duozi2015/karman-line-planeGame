shader_type spatial;
render_mode unshaded, cull_back;

// 地球着色 —— 移植自 earth-migration (js/beyond/earth.js) 的 earth fragmentShader(MIT)。
// 与参考一致:昼夜贴图混合 / 云与云影 / 海面高光 / 城市灯光 / 临边蓝光;保留"冰封"项
// (陆地盖雪、海洋结淡蓝海冰,并保留卫星图的明暗结构),去掉剧情专属的发动机项(点火波前 / 等离子光 / 热霾)。
// 贴图通道:surf R=高程 G=粗糙度(陆地=1 海洋=0) B=云;cloud / surf 按原始数值采样(不加 source_color),与参考一致。

uniform sampler2D day_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D night_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D surf_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D cloud_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 sun_dir = vec3(0.0, 0.707, 0.707);
uniform float sun_i = 0.6;                       // 参考的 uSunI = 1,再乘它自己的曝光适配;这里的值按引擎 ACES 定曝光(见 space_rig EARTH_SUN_I)
uniform vec3 key_col = vec3(0.72, 0.84, 1.0);    // 主光颜色:参考的主光随剧情变冷 setRGB(1-0.24c, 1-0.13c, 1) —— 蓝白的光落在冰面上才是"淡蓝"
uniform vec3 amb = vec3(0.014, 0.016, 0.022);    // 各向同性星光补光(与相机无关 → 晨昏线是真的)
uniform float freeze : hint_range(0.0, 1.4) = 0.98;   // 冰封程度:0.5 = 今日地球(只有极冠),1.0 = 全球淡蓝冰面
uniform float cloud_off = 0.0;                   // 云图缓慢漂移
uniform float night_gain = 1.0;                  // 夜面城市灯增益
uniform vec2 texel = vec2(0.000244140625, 0.00048828125);   // 1 / 4096, 1 / 2048(贴图分辨率)

varying vec2 v_uv;
varying vec3 v_n;
varying vec3 v_wp;
varying vec3 v_l;   // 地理坐标系里的单位方向(球体网格自身坐标):v_l.y = sin(纬度)

float hash13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

float vnoise(vec3 p) {
	vec3 i = floor(p), f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
			mix(mix(hash13(i), hash13(i + vec3(1.0, 0.0, 0.0)), f.x), mix(hash13(i + vec3(0.0, 1.0, 0.0)), hash13(i + vec3(1.0, 1.0, 0.0)), f.x), f.y),
			mix(mix(hash13(i + vec3(0.0, 0.0, 1.0)), hash13(i + vec3(1.0, 0.0, 1.0)), f.x), mix(hash13(i + vec3(0.0, 1.0, 1.0)), hash13(i + vec3(1.0, 1.0, 1.0)), f.x), f.y), f.z);
}

float fbm(vec3 p) {
	float s = 0.0, a = 0.5;
	for (int i = 0; i < 5; i++) {
		s += a * vnoise(p);
		p = p * 2.03 + 17.1;
		a *= 0.5;
	}
	return s;
}

void vertex() {
	v_uv = UV;
	v_l = VERTEX;
	v_n = normalize(mat3(MODEL_MATRIX) * NORMAL);
	v_wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec4 surf = texture(surf_tex, v_uv);
	float land = smoothstep(0.08, 0.3, surf.g), ocean = 1.0 - land;
	vec3 N0 = normalize(v_n), L = normalize(sun_dir), V = normalize(CAMERA_POSITION_WORLD - v_wp);
	// relief from the elevation channel (mountains catch the low sun)
	vec3 Tg = normalize(cross(vec3(0.0, 1.0, 0.0), N0) + vec3(1e-5));
	vec3 Bt = cross(N0, Tg);
	float hx = (texture(surf_tex, v_uv + vec2(texel.x * 2.0, 0.0)).r - texture(surf_tex, v_uv - vec2(texel.x * 2.0, 0.0)).r) * 0.25;
	float hy = (texture(surf_tex, v_uv + vec2(0.0, texel.y * 2.0)).r - texture(surf_tex, v_uv - vec2(0.0, texel.y * 2.0)).r) * 0.25;
	vec3 N = normalize(N0 - (Tg * hx - Bt * hy) * 3.0 * land);
	float ndl0 = dot(N0, L), ndl = max(dot(N, L), 0.0);
	vec3 albedo = texture(day_tex, v_uv).rgb;
	albedo = mix(albedo, albedo * vec3(0.55, 0.75, 1.0), ocean * 0.35);
	// the long winter creeps from the poles: snow on land keeps the relief, sea ice keeps the coastlines
	float lat = abs(v_l.y), n1 = fbm(v_l * 9.0);
	float fz = smoothstep(0.0, 1.0, freeze * 1.15 - 0.62 + pow(lat, 1.3) * 0.95 + (n1 - 0.5) * 0.3 + land * 0.12);
	// Ice and snow keep the real imagery's structure — brightened and desaturated, never replaced by procedural
	// colour or patterns: mountain ranges still read under the snow, bathymetry faintly under the sea ice.
	float lum = dot(albedo, vec3(0.3, 0.59, 0.11));
	vec3 snow = mix(vec3(0.8, 0.84, 0.9), vec3(0.95, 0.97, 1.0), smoothstep(0.08, 0.45, lum)) * (0.88 + 0.5 * (lum - 0.25));
	vec3 sea_ice = mix(vec3(0.62, 0.72, 0.84), vec3(0.86, 0.9, 0.95), smoothstep(0.0, 0.6, fz)) * (0.9 + 0.9 * (lum - 0.08));   // thin blue ice at the front, white pack behind it
	albedo = mix(albedo, mix(sea_ice, snow, land), fz);
	ocean *= 1.0 - fz;
	// clouds, and their shadows a little sunward
	vec2 cuv = v_uv + vec2(cloud_off, 0.0);
	float cs = texture(cloud_tex, cuv).r * (1.0 - 0.25 * freeze);
	vec2 sh = vec2(dot(L, Tg), -dot(L, Bt)) * 0.0012;
	float cshadow = texture(cloud_tex, cuv + sh).r * (1.0 - 0.25 * freeze);
	vec3 sun_col = mix(vec3(1.0, 0.6, 0.38), vec3(1.0, 0.97, 0.92), smoothstep(-0.02, 0.22, ndl0)) * key_col * 1.55 * sun_i;
	vec3 col = albedo * sun_col * ndl * smoothstep(-0.05, 0.05, ndl0) * (1.0 - 0.6 * cshadow);
	col += albedo * amb * 0.45;
	vec3 H = normalize(L + V + vec3(1e-5));
	float nh = max(dot(N0, H), 0.0);
	float Fv = 0.02 + 0.98 * pow(1.0 - max(dot(V, H), 0.0), 5.0);
	col += sun_col * (pow(nh, 140.0) * 1.3 + pow(nh, 24.0) * 0.12) * Fv * ocean * (1.0 - cs) * smoothstep(0.0, 0.1, ndl0);   // a wind-roughened glint: broad and soft, never a pinpoint that sparkles
	col += sun_col * (pow(nh, 70.0) * 0.3 + pow(nh, 12.0) * 0.04) * (0.3 + 0.7 * Fv) * fz * smoothstep(0.0, 0.1, ndl0);   // ice sheen: a soft glint, stronger at grazing angles
	// dark is dark: a faint far Sun does not make a 'day' side
	float night = 1.0 - smoothstep(-0.12, 0.06, ndl0) * clamp(sun_i * 5.0, 0.0, 1.0);
	vec3 city = texture(night_tex, v_uv).rgb;
	vec3 c2 = max(city - vec3(0.03), 0.0);
	col += c2 * c2 * vec3(1.0, 0.7, 0.42) * 1.1 * night_gain * night * (1.0 - 0.7 * cs) * (1.0 - 0.45 * fz);   // city lights: warm, small, sparse, dimmed under the ice
	float mu = max(dot(N0, V), 0.0), rim = pow(1.0 - mu, 4.0);
	float lit_a = smoothstep(-0.2, 0.4, ndl0);
	vec3 dusk = vec3(1.0, 0.38, 0.12) * smoothstep(-0.2, 0.04, ndl0) * (1.0 - smoothstep(0.04, 0.3, ndl0));
	col = mix(col, (vec3(0.16, 0.4, 1.0) * 1.1 * lit_a + dusk * 0.45) * sun_i, rim * 0.18 * smoothstep(-0.3, 0.1, ndl0));
	ALBEDO = col;
}
