shader_type spatial;
render_mode unshaded, blend_add, cull_front, depth_draw_never, depth_test_disabled, fog_disabled;

// 大气 —— 移植自 earth-migration 的 js/fx/atmosphere.js(MIT):单次散射 Rayleigh + Mie,逐段积分
// (Nishita / O'Neil / Hillaire)。把沿视线向相机散射的光加到画面上:
//   · 从外面看:蓝色临边、晨昏线橙红带、星面薄霾、太阳周围的前向辉光
//   · 从里面看(相机在壳内,低于 ~382km):整个天穹 + 地表/机体上的空气透视
// 去掉参考里行星发动机照亮夜半球大气的项。
//
// 单位:着色器内部沿用参考的 L0 单位(地球半径 R = 100,1 单位 ≈ 63.71km)。标高按参考原值夸张处理
// (Rayleigh 0.55、Mie 0.16 单位),系数相应缩小,使垂直光学厚度保持真实值(Rayleigh ≈ 0.05/0.11/0.27,Mie ≈ 0.03)。
//
// 壳不是真几何,而是**套在相机上的代理球**(每帧移到相机位置、半径 = 0.9·far):着色器按解析求交算光线,
// 壳只负责给每个像素一个方向。原先壳是行星上的真球(R + 382km),被相机远裁剪面切掉——45km 高度
// far = 871km,而视线越平打到壳越远(水平方向约 2100km),低于 ~19° 仰角的天空整段没有散射,
// 只剩压暗的程序化天空,地平线上方横着一道深蓝灰的"墙"。2km 时 far = 60km,物理大气更是整层没画。
// 因此这里关闭硬件深度测试,改读场景深度:视线在最近的不透明表面(地形 / 机体 / 地球)处截止。

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform vec3 sun_dir = vec3(0.0, 0.707, 0.707);
uniform vec3 planet_center = vec3(0.0, -6371000.0, 0.0);
uniform float planet_r = 6371000.0;      // 米
uniform float sun_i = 16.0;              // 参考的 uSunI
uniform float light_i = 1.0;             // 参考的 uLight(主光强度)
uniform float vis : hint_range(0.0, 1.0) = 1.0;   // 随高度淡入:低空由程序化天空 + 引擎雾负责
uniform float use_depth = 1.0;           // 0:不读场景深度(排查 / 低端机;近物会被整层空气盖住)
uniform float debug_mode = 0.0;          // 排查:1 = 读深度前就输出纯色,2 = 读深度后输出纯色

varying vec3 v_wp;

const int STEPS = 20;
const int LSTEPS = 6;
const float R = 100.0;
const float RA = 106.0;                  // R + 厚度 6
const float HR = 0.55;
const float HM = 0.16;
const vec3 BETA_R = vec3(0.0464, 0.108, 0.265) / HR;
const float BETA_M = 0.03 / HM;
const float G = 0.76;

vec2 sphere(vec3 ro, vec3 rd, float r) {
	float b = dot(ro, rd), c = dot(ro, ro) - r * r, d = b * b - c;
	if (d < 0.0) {
		return vec2(1e9, -1e9);
	}
	d = sqrt(d);
	return vec2(-b - d, -b + d);
}

void vertex() {
	v_wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	// 排查:纯品红 = 代理球覆盖到的全部像素(Godot 的 fragment() 里不能 return,只能把正常路径包进 else)
	if (debug_mode > 0.5 && debug_mode < 1.5) {
		ALBEDO = vec3(1.0, 0.0, 1.0);
		ALPHA = 1.0;
	} else {
	float k = 100.0 / planet_r;
	vec3 ro = (CAMERA_POSITION_WORLD - planet_center) * k;
	vec3 rd = normalize(v_wp - CAMERA_POSITION_WORLD);
	vec3 L = normalize(sun_dir);
	vec2 ta = sphere(ro, rd, RA);
	if (ta.y < 0.0) {
		discard;
	}
	vec2 tg = sphere(ro, rd, R);
	bool inside_cam = ta.x < 0.0;
	float t0 = max(ta.x, 0.0), t1 = ta.y;
	if (tg.x > 0.0 && tg.x < t1) {
		t1 = tg.x;   // the ray stops at the ground
	}
	// …或停在最近的不透明表面(Forward+ 反向 Z:远面深度为 0)。
	// 代理片元到相机的距离 × (表面视深 / 片元视深) = 表面沿该视线的距离。
	float depth = texture(depth_tex, SCREEN_UV).x;
	if (use_depth > 0.5 && depth > 0.0) {
		vec4 sv = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
		float zs = sv.z / sv.w;
		if (zs < -1e-6 && VERTEX.z < -1e-6) {
			t1 = min(t1, length(v_wp - CAMERA_POSITION_WORLD) * (zs / VERTEX.z) * k);
		}
	}
	if (t1 <= t0 + 1e-5) {
		discard;
	}
	if (debug_mode > 1.5) {
		ALBEDO = vec3(0.0, 1.0, 0.0);   // 纯绿 = 通过了深度截止、确实会积分的像素
		ALPHA = 1.0;
	} else {
	// 相机在壳内时空气集中在视线起点附近(指数标高):按幂曲线把采样点挤向相机,
	// 否则均匀 20 步在水平视线上只有头一两步落在稠密区,低空天穹算出来又暗又脏。
	float q = inside_cam ? 2.5 : 1.0;
	float span = t1 - t0;
	vec3 sum_r = vec3(0.0), sum_m = vec3(0.0);
	float od_r = 0.0, od_m = 0.0;
	for (int i = 0; i < STEPS; i++) {
		float u = pow((float(i) + 0.5) / float(STEPS), q);
		float dt = span * q * pow((float(i) + 0.5) / float(STEPS), q - 1.0) / float(STEPS);
		vec3 p = ro + rd * (t0 + span * u);
		float h = length(p) - R;
		float dr = exp(-h / HR) * dt, dm = exp(-h / HM) * dt;
		od_r += dr;
		od_m += dm;
		// optical depth towards the Sun (zero light if the planet is in the way)
		vec2 tl = sphere(p, L, RA);
		vec2 tgl = sphere(p, L, R * 0.998);
		bool shadow = tgl.y > tgl.x && tgl.x > 0.0;   // a miss returns (1e9, -1e9)
		if (!shadow) {
			// 同样挤向采样点自己:朝太阳那一路的空气也集中在这头
			float ll = tl.y;
			float lr = 0.0, lm = 0.0;
			for (int j = 0; j < LSTEPS; j++) {
				float w = pow((float(j) + 0.5) / float(LSTEPS), 1.6);
				float ldt = ll * 1.6 * pow((float(j) + 0.5) / float(LSTEPS), 0.6) / float(LSTEPS);
				float hl = length(p + L * (ll * w)) - R;
				lr += exp(-hl / HR) * ldt;
				lm += exp(-hl / HM) * ldt;
			}
			vec3 tau = BETA_R * (od_r + lr) + BETA_M * 1.1 * (od_m + lm);
			vec3 att = exp(-tau);
			sum_r += att * dr;
			sum_m += att * dm;
		}
	}
	float mu = dot(rd, L);
	float ph_r = 3.0 / (16.0 * PI) * (1.0 + mu * mu);
	float ph_m = 3.0 / (8.0 * PI) * ((1.0 - G * G) * (1.0 + mu * mu)) / ((2.0 + G * G) * pow(1.0 + G * G - 2.0 * G * mu, 1.5));
	// 从外面看(太空里的临边):路径最长的那一圈在 sun_i = 16 下整条过曝成白带,蓝色只剩边上一圈;压到 0.6 倍留住蓝
	float si = inside_cam ? sun_i : sun_i * 0.6;
	ALBEDO = si * light_i * vis * (sum_r * BETA_R * ph_r + sum_m * BETA_M * ph_m);
	ALPHA = 1.0;
	}
	}
}
