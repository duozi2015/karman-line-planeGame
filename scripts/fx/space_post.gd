# res://scripts/fx/space_post.gd
## 太空镜头后处理(earth-migration 蒸馏的"镜头语言"):只作用于 3D 画面,位于 HUD 之下。
##   · 太阳体积光柱:屏幕空间径向模糊,只让高光发束(太阳圆盘 / 被临边切割的亮环)
##   · 径向色差:越靠画幅边缘越明显
##   · 暗角
##   · 中调 dither:防深空暗部渐变出现色带
## 由 space_rig 每帧喂太阳屏幕坐标 / 遮挡 / 整体强度。

extends CanvasLayer

var _mat: ShaderMaterial


func _ready() -> void:
	layer = 0   # HUD 的 CanvasLayer 默认在 1,镜头效果不得盖住仪表
	var rect := ColorRect.new()
	rect.anchor_right = 1.0
	rect.anchor_bottom = 1.0
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mat = ShaderMaterial.new()
	_mat.shader = _shader()
	rect.material = _mat
	add_child(rect)


func set_state(sun_uv: Vector2, sun_amt: float, fx_amt: float) -> void:
	if _mat == null:
		return
	_mat.set_shader_parameter("sun_uv", sun_uv)
	_mat.set_shader_parameter("sun_amt", sun_amt)
	_mat.set_shader_parameter("fx_amt", fx_amt)


func _shader() -> Shader:
	var sh := Shader.new()
	sh.code = """
shader_type canvas_item;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear;
uniform vec2 sun_uv = vec2(0.5, 0.5);
uniform float sun_amt : hint_range(0.0, 1.0) = 0.0;
uniform float fx_amt : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 c = uv - 0.5;
	float r2 = dot(c, c);
	// 径向色差
	vec2 dir = c * (0.0018 * fx_amt * (0.3 + r2 * 3.0));
	vec3 col;
	col.r = texture(screen_tex, uv + dir).r;
	col.g = texture(screen_tex, uv).g;
	col.b = texture(screen_tex, uv - dir).b;
	// 太阳体积光柱:沿 像素→太阳 方向采样,亮度高于阈值的部分按衰减发束
	if (sun_amt > 0.001) {
		vec2 delta = (sun_uv - uv) / 32.0;
		vec2 p = uv;
		float illum = 1.0;
		float rays = 0.0;
		for (int i = 0; i < 32; i++) {
			p += delta;
			vec3 s = texture(screen_tex, p).rgb;
			float l = clamp((max(max(s.r, s.g), s.b) - 0.8) / 0.2, 0.0, 1.0);
			rays += l * illum;
			illum *= 0.95;
		}
		col += vec3(1.0, 0.86, 0.62) * (rays / 32.0) * 1.8 * sun_amt;
	}
	// 暗角
	col *= 1.0 - 0.26 * fx_amt * smoothstep(0.22, 0.95, r2 * 2.2);
	// 中调 dither
	float dith = fract(sin(dot(uv * vec2(1736.0, 2179.0), vec2(12.9898, 78.233))) * 43758.5453) - 0.5;
	col += dith * (1.5 / 255.0);
	COLOR = vec4(col, 1.0);
}
"""
	return sh
