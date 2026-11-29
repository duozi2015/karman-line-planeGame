# res://scripts/world/cloud_deck.gd
## T15 高空云甲板:大平面 + 程序 fbm 云洞 shader,跟随玩家水平位置形成无限云层。
## 高度 3200m(出生 2000m 之上,低空飞行不遮挡;爬升穿云是氛围时刻)。

extends Node3D

const DECK_Y := 3200.0
const OriginRigS = preload("res://scripts/world/origin_rig.gd")

var _player: Node3D
var _mi: MeshInstance3D


func _ready() -> void:
	_player = get_tree().get_first_node_in_group("player")
	_mi = MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(60000, 60000)
	pm.subdivide_width = 1
	pm.subdivide_depth = 1
	_mi.mesh = pm
	_mi.material_override = _cloud_material()
	_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_mi)
	position = Vector3(0, DECK_Y, 0)


func _cloud_material() -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded;
uniform float global_alpha : hint_range(0.0, 1.0) = 1.0;

float vhash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(vhash(i), vhash(i + vec2(1, 0)), f.x),
			mix(vhash(i + vec2(0, 1)), vhash(i + vec2(1, 1)), f.x), f.y);
}
float fbm(vec2 p) {
	float a = 0.5, v = 0.0;
	for (int i = 0; i < 4; i++) { v += a * vnoise(p); p = p * 2.13 + 17.7; a *= 0.5; }
	return v;
}

void fragment() {
	vec2 uv = UV * 220.0;
	float n = fbm(uv + vec2(TIME * 0.008, TIME * 0.004));
	float n2 = fbm(uv * 2.7 - vec2(TIME * 0.012, 0.0));
	float c = smoothstep(0.52, 0.82, n * 0.66 + n2 * 0.40);
	// 平面边缘淡出,消掉硬四边形边界
	float edge = 1.0 - smoothstep(0.42, 0.5, max(abs(UV.x - 0.5), abs(UV.y - 0.5)));
	float alpha = c * 0.5 * edge * global_alpha;
	vec3 sun_tint = vec3(1.0, 0.94, 0.88);
	ALBEDO = mix(vec3(0.86, 0.90, 0.98), sun_tint, 0.35) ;
	ALPHA = alpha;
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = sh
	mat.set_shader_parameter("global_alpha", 1.0)
	mat.render_priority = -2
	return mat


func _process(_d: float) -> void:
	if _player != null and is_instance_valid(_player) and _player.has_method("get_master_position"):
		var mp: Vector3 = _player.get_master_position()
		global_position = OriginRigS.to_local(Vector3(mp.x, DECK_Y, mp.z))
		# 高度淡出:40-60km 以上云层隐去(太空看到的是行星,不是平面)
		var alt := mp.y
		var fade := 1.0 - clampf((alt - 40000.0) / 20000.0, 0.0, 1.0)
		visible = fade > 0.02
		if _mi != null:
			(_mi.material_override as ShaderMaterial).set_shader_parameter("global_alpha", fade)
