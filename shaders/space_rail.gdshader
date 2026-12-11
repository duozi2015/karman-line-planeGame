shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, fog_disabled;

// 太空电梯的磁轨 —— 移植自 earth-migration(MIT)的 railMat / tetherLineMat:
// 一缕沿轨道向上奔跑的光脉冲;离得远时淡出(免得几千公里外一条线糊成一片亮)。
// 网格本地 Y = 沿缆索的高度(米),0 在地表。

uniform float time = 0.0;
uniform float unit_m = 63710.0;
uniform float gain = 1.0;
uniform float vis : hint_range(0.0, 1.0) = 1.0;

varying float v_h;   // 高度(单位)
varying float v_d;   // 视距(单位)

void vertex() {
	v_h = VERTEX.y / unit_m;
	v_d = -(MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).z / unit_m;
}

void fragment() {
	float pulse = pow(fract(v_h / 46.0 - time * 0.9), 14.0) * 1.6
			+ pow(fract(v_h / 9.0 - time * 2.3), 30.0) * 0.35;
	ALBEDO = vec3(0.35, 0.7, 1.6) * (0.08 + pulse) * gain * vis
			* smoothstep(3.0, 25.0, v_d) * (1.0 - 0.8 * smoothstep(300.0, 1500.0, v_d));
	ALPHA = 1.0;
}
