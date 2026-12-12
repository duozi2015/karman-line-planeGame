# res://scripts/fx/space_post.gd
## 太空镜头后处理(earth-migration 蒸馏的"镜头语言"):只作用于 3D 画面,位于 HUD 之下。
##   · 太阳体积光柱:屏幕空间径向模糊,只让高光发束(太阳圆盘 / 被临边切割的亮环)
##   · 径向色差:越靠画幅边缘越明显
##   · 暗角
##   · 中调 dither:防深空暗部渐变出现色带
## 由 space_rig 每帧喂太阳屏幕坐标 / 遮挡 / 整体强度。
##
## 光柱的"光源"必须过一道行星盘面闸门。屏幕贴图在这里已经是色调映射后的 8 位画面,参考实现里
## "只让比白更亮的发束"(HDR 阈值 1.5 / 曝光)没法照搬:地球昼面在 8 位画面上同样是 0.8 以上,
## 只按亮度取阈值的话,近地轨道上一整片白亮的冰原云层都会朝太阳方向"发光",叠上最多 1.8 倍的
## 暖白 → 下半幅 48% 削成纯白,"淡蓝地球"变成白块。所以每个采样点按相机参数还原成视线,
## 落在地球 / 月球盘面上的不算光源;出画的采样点里也没有太阳(只是边缘拉伸),同样不算。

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


## tan_half = (tan(半视场) × 宽高比, tan(半视场));earth_cam / moon_cam = 球心在相机坐标系下的位置(米)
func set_state(sun_uv: Vector2, sun_amt: float, fx_amt: float, tan_half: Vector2, earth_cam: Vector3, moon_cam: Vector3) -> void:
	if _mat == null:
		return
	_mat.set_shader_parameter("sun_uv", sun_uv)
	_mat.set_shader_parameter("sun_amt", sun_amt)
	_mat.set_shader_parameter("fx_amt", fx_amt)
	_mat.set_shader_parameter("tan_half", tan_half)
	_mat.set_shader_parameter("earth_cam", earth_cam)
	_mat.set_shader_parameter("moon_cam", moon_cam)


func _shader() -> Shader:
	var sh := Shader.new()
	sh.code = """
shader_type canvas_item;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear;
uniform vec2 sun_uv = vec2(0.5, 0.5);
uniform float sun_amt : hint_range(0.0, 1.0) = 0.0;
uniform float fx_amt : hint_range(0.0, 1.0) = 0.0;
uniform vec2 tan_half = vec2(1.7778, 1.0);
uniform vec3 earth_cam = vec3(0.0, -1000000000.0, 0.0);
uniform vec3 moon_cam = vec3(0.0, 1000000000.0, 0.0);

const float EARTH_R = 6371000.0;
const float MOON_R = 1737400.0;

// 屏幕采样点 → 相机坐标系下的视线方向(相机朝 -Z;SCREEN_UV 的 y 向下)
vec3 view_dir(vec2 uv) {
	vec2 sc = uv * 2.0 - 1.0;
	return normalize(vec3(sc.x * tan_half.x, -sc.y * tan_half.y, -1.0));
}

// 视线是否落在球体盘面上
float on_disc(vec3 d, vec3 c, float r) {
	float b = dot(c, d);
	return (b > 0.0 && dot(c, c) - b * b < r * r) ? 1.0 : 0.0;
}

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
				vec3 d = view_dir(p);
				float sky = 1.0 - max(on_disc(d, earth_cam, EARTH_R), on_disc(d, moon_cam, MOON_R));
				sky *= step(0.0, p.x) * step(p.x, 1.0) * step(0.0, p.y) * step(p.y, 1.0);
				vec3 s = texture(screen_tex, p).rgb;
				float l = clamp((max(max(s.r, s.g), s.b) - 0.8) / 0.2, 0.0, 1.0) * sky;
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
