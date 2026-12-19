shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, world_vertex_coords, fog_disabled;

// 卫星群 —— 移植自 earth-migration(MIT)的 Points 着色器:几千颗卫星的轨道全在顶点着色器里算,
// CPU 每帧不动一个数。每个实例是一张正对镜头的小方块,INSTANCE_CUSTOM = (轨道半径, 相位, 倾角, 升交点)。
//   · 位置:赤道圆轨道 → 按倾角倾斜 → 绕北极转升交点(地理系,L0 单位;节点矩阵再换到世界)
//   · 地影:被地球挡住的部分只剩航行灯(与硬件着色器同一条本影 / 半影)
//   · 姿态反光:缓慢滚转,每圈一次太阳翼扫到太阳 —— 一道扫过卫星群的亮闪
//   · 状态频闪:短促的红色脉冲,不是慢吞吞的眨眼
//   · 角速度是开普勒的(近地一圈约 85 分钟),与 core/orbit_solids.gd 的 orbit_omega 同一个公式:
//     飞到近处的卫星由 orbit_yard 换成真模型 + 碰撞体,两边的轨道必须对得上
//   · 离镜头近于 near0 的卫星不再画亮点(真模型接手),near0~near1 之间缩小淡出
// Godot 的 POINT_SIZE 各后端支持不一,这里用方块代替点,尺寸按屏幕像素反推世界大小。

uniform float time = 0.0;
uniform vec3 sun_dir = vec3(0.0, 0.707, 0.707);
uniform float sun_i = 1.0;
uniform float light_i = 1.0;
uniform vec3 planet_center = vec3(0.0, -6371000.0, 0.0);
uniform float planet_r = 6371000.0;
uniform float unit_m = 63710.0;
uniform float pxr = 1.0;               // 像素比(视口高 / 1080)
uniform float vis : hint_range(0.0, 1.0) = 1.0;
uniform float omega_100 = 0.0012415;     // 轨道半径 100 单位处的角速度(rad/s)
uniform float near0 = 21.6;              // 单位
uniform float near1 = 30.0;

varying vec3 v_c;

vec3 rot_y(vec3 p, float a) {
	float c = cos(a), s = sin(a);
	return vec3(c * p.x + s * p.z, p.y, -s * p.x + c * p.z);
}

vec3 rot_x(vec3 p, float a) {
	float c = cos(a), s = sin(a);
	return vec3(p.x, c * p.y - s * p.z, s * p.y + c * p.z);
}

void vertex() {
	float r = INSTANCE_CUSTOM.x;
	// 角速度随半径衰减(开普勒):近地的快,高的慢
	float w = omega_100 * pow(100.0 / r, 1.5);
	vec3 p = rot_y(rot_x(rot_y(vec3(r, 0.0, 0.0), INSTANCE_CUSTOM.y + time * w), INSTANCE_CUSTOM.z), INSTANCE_CUSTOM.w);
	vec3 wp = (MODEL_MATRIX * vec4(p, 1.0)).xyz;
	vec3 L = normalize(sun_dir);
	vec3 oc = wp - planet_center;
	float b = dot(oc, L);
	float d = length(oc - L * b);
	float lit = b > 0.0 ? 1.0 : smoothstep(planet_r * 0.985, planet_r * 1.035, d);
	float roll = time * (0.12 + 0.25 * fract(INSTANCE_CUSTOM.y * 7.13)) + INSTANCE_CUSTOM.w * 5.0;
	float glint = pow(max(sin(roll), 0.0), 80.0) * 3.0 * lit;
	float led = step(0.955, fract(time * 0.7 + INSTANCE_CUSTOM.y * 3.1));
	float dist_u = max(length(wp - CAMERA_POSITION_WORLD) / unit_m, 1e-4);
	float px = clamp(180.0 / dist_u, 1.0, 3.0) * (1.0 + 0.6 * min(glint, 1.0)) * pxr * smoothstep(near0, near1, dist_u);
	// 像素 → 世界大小:该视深处一像素对应的世界长度
	float size = px * (2.0 / PROJECTION_MATRIX[1][1]) / VIEWPORT_SIZE.y * dist_u * unit_m;
	VERTEX = wp + (INV_VIEW_MATRIX[0].xyz * VERTEX.x + INV_VIEW_MATRIX[1].xyz * VERTEX.y) * size;
	v_c = (vec3(1.0, 0.95, 0.85) * lit * sun_i * 0.5 * (1.0 + glint) + vec3(1.0, 0.25, 0.15) * 0.22 * led)
			* clamp(90.0 / dist_u, 0.0, 1.0) * light_i * vis;
}

void fragment() {
	float d = length(UV - 0.5) * 2.0;
	if (d > 1.0) {
		discard;
	}
	ALBEDO = v_c * exp(-d * d * 2.5);
	ALPHA = 1.0;
}
