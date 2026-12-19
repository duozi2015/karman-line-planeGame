shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;

// 轨道设施的"硬件"着色 —— 移植 earth-migration(MIT)给 MeshStandardMaterial 打的补丁(patchEarthShadow):
// 太阳是唯一的主光,地球挡在中间时设施就落进地影;再补一份地照(朝下的面被脚下那颗星球照亮)。
// 不走引擎的平行光照:Godot 的方向阴影图只盖相机附近几百米,盖不住一颗行星,地影只能在这里自己算。
//
//   mode 0  受光硬件:反照率 × (太阳 × N·L × 地影 + 地照) + 高光;可叠板材贴图与窗带(同步轨道环体)
//   mode 1  自发光:窗带 / 灯 / 对接环(窗贴图黑底;>1 的值交给 glow 泛光)
//   mode 2  航行灯闪烁:按位置哈希出颜色和相位
// 加性版本(窗带叠在轮缘上)由 orbit_yard 用同一份代码换 render_mode 生成。

uniform vec4 albedo = vec4(0.64, 0.67, 0.71, 1.0);      // 线性(sRGB 色板在 GDScript 里先 srgb_to_linear)
uniform vec3 emissive_add = vec3(0.0);            // mode 0 的自发光底色(玻璃舷窗 / 太阳翼)
uniform float metal : hint_range(0.0, 1.0) = 0.15;
uniform float rough : hint_range(0.0, 1.0) = 0.5;
uniform float mode = 0.0;
uniform vec3 emissive = vec3(1.0, 1.0, 1.0);      // mode 1 的亮度(线性,HDR)
uniform vec3 sun_dir = vec3(0.0, 0.707, 0.707);
uniform vec3 sun_col = vec3(1.0, 1.0, 1.0);        // 与场景平行光同色(线性;进太空后是冷白)
uniform vec3 planet_center = vec3(0.0, -6371000.0, 0.0);
uniform float planet_r = 6371000.0;
uniform float unit_m = 63710.0;                   // L0 单位(米):航行灯按它取位置哈希
uniform sampler2D win_tex : source_color, filter_linear, repeat_enable;
uniform vec2 win_repeat = vec2(1.0, 1.0);
uniform float win_gain = 0.0;          // mode 0:>0 时在受光表面上叠一条窗带
uniform sampler2D panel_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec2 panel_repeat = vec2(1.0, 1.0);
uniform float panel_gain = 0.0;        // 板材贴图调制反照率的程度
uniform float map_direct = 0.0;        // 1:贴图直接当反照率(太阳翼电池片 / 散热板肋条)
uniform float nav_scale = 1.0;         // mode 2:闪烁灯的亮度
uniform float vis : hint_range(0.0, 1.0) = 1.0;   // 随高度淡入

// 近处细部(飞机贴着壳飞时的动感来源;见 orbit_yard._fine_tex)。两种铺法:
//   fine_repeat > 0  按 UV 铺,尺度已知(同步轨道环体:u 沿环、v 绕管)
//   fine_tri > 0     按本地坐标(单位)三向投射铺,一张贴图 = fine_tri 个单位;给共用材质、UV 尺度不一的零件用
uniform sampler2D fine_tex : source_color, filter_linear_mipmap, repeat_enable;     // 分板缝 + 板面明暗(灰度,均值约 0.8)
uniform sampler2D fine_lights : source_color, filter_linear_mipmap, repeat_enable;  // 灯点(黑底)
uniform vec2 fine_repeat = vec2(0.0, 0.0);
uniform float fine_tri = 0.0;
uniform float fine_gain = 0.0;
uniform float fine_light_gain = 0.0;

varying vec3 v_n;
varying vec3 v_wp;
varying vec3 v_lo;   // 本地坐标(米)
varying vec3 v_ln;   // 本地法线(细部三向投射用)

// 地影:太阳被行星挡住 → 0。本影半径 0.985R,半影到 1.035R(与参考一致)
float earth_shadow(vec3 p, vec3 L) {
	vec3 oc = p - planet_center;
	float b = dot(oc, L);
	float d = length(oc - L * b);
	return b > 0.0 ? 1.0 : smoothstep(planet_r * 0.985, planet_r * 1.035, d);
}

float hash13(vec3 p) {
	return fract(sin(dot(p, vec3(12.9898, 78.233, 37.719))) * 43758.5453);
}

void vertex() {
	v_n = normalize(mat3(MODEL_MATRIX) * NORMAL);
	v_wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_lo = VERTEX;
	v_ln = NORMAL;
}

// 细部的两个因子:反照率乘多少、加多少灯。只在相机 200km 内全显,2000km 外淡没 —— 远处看起来和原来一样,
// 也不会闪成噪点;灯点才 40m 大,30km 外就不足一个像素,更早淡掉。
// cam_dist = 这一点到相机的距离(米):内建量 CAMERA_POSITION_WORLD 只能在 fragment() 里读,所以由调用方传进来
void fine_detail(vec3 n_lo, vec3 lo, float cam_dist, vec2 uv, out vec3 alb_mul, out vec3 lights_add) {
	alb_mul = vec3(1.0);
	lights_add = vec3(0.0);
	if (fine_gain <= 0.0) {
		return;
	}
	float d = cam_dist;
	float near_f = 1.0 - smoothstep(200000.0, 2000000.0, d);
	float near_l = 1.0 - smoothstep(30000.0, 300000.0, d);
	if (near_f <= 0.0 && near_l <= 0.0) {
		return;
	}
	vec3 plates;
	vec3 lamps;
	if (fine_repeat.x > 0.0) {
		vec2 fuv = uv * fine_repeat;
		plates = texture(fine_tex, fuv).rgb;
		lamps = texture(fine_lights, fuv).rgb;
	} else {
		vec3 p = lo * fine_tri;
		vec3 w = pow(abs(n_lo), vec3(3.0));
		w /= (w.x + w.y + w.z);
		plates = texture(fine_tex, p.yz).rgb * w.x + texture(fine_tex, p.xz).rgb * w.y + texture(fine_tex, p.xy).rgb * w.z;
		lamps = texture(fine_lights, p.yz).rgb * w.x + texture(fine_lights, p.xz).rgb * w.y + texture(fine_lights, p.xy).rgb * w.z;
	}
	// 贴图均值约 0.8:乘回去,平均反照率不变,只添纹理
	alb_mul = mix(vec3(1.0), plates * 1.22, fine_gain * near_f);
	lights_add = lamps * vec3(1.5, 1.3, 1.0) * fine_light_gain * near_l;
}

void fragment() {
	vec3 N = normalize(v_n);
	vec3 L = normalize(sun_dir);
	vec3 V = normalize(CAMERA_POSITION_WORLD - v_wp);
	vec3 oc = v_wp - planet_center;
	float dist = max(length(oc), 1.0);
	vec3 down = -oc / dist;                        // 指向地心
	float lit = earth_shadow(v_wp, L);
	vec3 col;
	if (mode < 0.5) {
		vec3 alb = albedo.rgb;
		if (map_direct > 0.5) {
			alb = albedo.rgb * texture(panel_tex, UV * panel_repeat).rgb;
		} else if (panel_gain > 0.0) {
			// 板材贴图(灰板 + 板缝)均值约 0.52:乘回去,平均反照率不变,只添纹理
			alb *= mix(vec3(1.0), texture(panel_tex, UV * panel_repeat).rgb * 1.9, panel_gain);
		}
		// 本地法线 = 世界法线乘模型矩阵的逆转置;节点只带均匀缩放时就是转置
		vec3 n_lo = normalize(transpose(mat3(MODEL_MATRIX)) * N);
		vec3 alb_mul;
		vec3 lights_add;
		fine_detail(n_lo, v_lo, length(CAMERA_POSITION_WORLD - v_wp), UV, alb_mul, lights_add);
		alb *= alb_mul;
		float ndl = max(dot(N, L), 0.0);
		vec3 H = normalize(L + V + vec3(1e-5));
		float shin = mix(8.0, 90.0, clamp(1.0 - rough, 0.0, 1.0));
		float spec = pow(max(dot(N, H), 0.0), shin) * mix(0.03, 0.7, metal) * (shin + 8.0) / 16.0;
		// 地照:地球占天空的立体角(近地轨道 ≈ 0.42,同步轨道 ≈ 0.007)× 脚下那片被晒亮的程度
		float rr = planet_r / dist;
		float cov = 0.6 * (1.0 - sqrt(max(1.0 - rr * rr, 0.0)));
		vec3 amb = vec3(0.016, 0.023, 0.040)
				+ vec3(0.34, 0.44, 0.60) * cov * max(dot(N, down), 0.0) * (0.25 + 0.75 * max(dot(down, L), 0.0));
		col = alb * (sun_col * ndl * lit + amb) + sun_col * spec * lit + emissive_add + lights_add;
		if (win_gain > 0.0) {
			col += texture(win_tex, UV * win_repeat).rgb * vec3(1.5, 1.3, 1.0) * win_gain * mix(1.0, 1.6, 1.0 - lit);
		}
	} else if (mode < 1.5) {
		col = emissive * (win_gain > 0.0 ? texture(win_tex, UV * win_repeat).rgb : vec3(1.0));
	} else {
		float h = hash13(floor(v_lo / unit_m * 3.0));
		float blink = step(0.86, fract(TIME * (0.6 + h * 0.5) + h * 7.0));
		vec3 c = h < 0.33 ? vec3(3.0, 0.25, 0.15) : (h < 0.55 ? vec3(0.25, 3.0, 0.7) : vec3(2.6, 2.7, 3.0));
		col = c * (0.3 + 1.2 * blink) * nav_scale;
	}
	ALBEDO = col * vis;
}
