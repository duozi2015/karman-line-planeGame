# res://scripts/world/space_rig.gd
## 太空视觉层(earth-migration 蒸馏:crossfade 而非硬切):
##   地球球体 + 大气临边辉光(加性 Fresnel 壳)+ 星场 + 天空/雾/环境光随高度淡出。

extends Node

const OrbitS = preload("res://scripts/core/orbit.gd")
const OriginRigS = preload("res://scripts/world/origin_rig.gd")

const EARTH_R := 6371000.0

var _earth: MeshInstance3D
var _limb: MeshInstance3D
var _moon: MeshInstance3D
var _sun: MeshInstance3D
var _stars: Node3D
var _env: Environment
var _player: Node


func _ready() -> void:
	_player = get_tree().get_first_node_in_group("player")
	# —— 地球球体(半径 6371km) ——
	_earth = MeshInstance3D.new()
	var em := SphereMesh.new()
	em.radius = EARTH_R
	em.height = EARTH_R * 2.0
	em.radial_segments = 48
	em.rings = 24
	var emat := ShaderMaterial.new()
	emat.shader = _earth_shader()
	_earth.mesh = em
	_earth.material_override = emat
	add_child(_earth)
	# —— 大气临边辉光:BackSide 加性壳 ——
	_limb = MeshInstance3D.new()
	var lm := SphereMesh.new()
	lm.radius = EARTH_R + 130000.0
	lm.height = (EARTH_R + 130000.0) * 2.0
	lm.radial_segments = 48
	lm.rings = 24
	var lmat := ShaderMaterial.new()
	lmat.shader = _limb_shader()
	_limb.mesh = lm
	_limb.material_override = lmat
	add_child(_limb)
	# —— 月球(earth-migration 贴图,384400km 真实距离) ——
	_moon = MeshInstance3D.new()
	var mm := SphereMesh.new()
	mm.radius = 1737400.0
	mm.height = 1737400.0 * 2.0
	mm.radial_segments = 32
	mm.rings = 16
	var mmat := StandardMaterial3D.new()
	var mtex := load("res://assets/textures/moon_2k.jpg")
	if mtex != null:
		mmat.albedo_texture = mtex
	mmat.roughness = 1.0
	_moon.mesh = mm
	_moon.material_override = mmat
	_moon.global_position = OrbitS.PLANET_C + Vector3(0.55, 0.12, 0.83).normalized() * 384400000.0
	add_child(_moon)
	# —— 太阳光斑(天boxed后太阳仍有源头) ——
	_sun = MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 9000000.0
	sm.height = 18000000.0
	var smat := StandardMaterial3D.new()
	smat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	smat.albedo_color = Color(1.0, 0.93, 0.78)
	smat.emission_enabled = true
	smat.emission = Color(6.0, 5.2, 3.6)
	_sun.mesh = sm
	_sun.material_override = smat
	_sun.global_position = Vector3(0.45, 0.35, -0.82).normalized() * 400000000.0
	add_child(_sun)
	# —— 星场 ——
	_stars = Node3D.new()
	add_child(_stars)
	_build_stars()
	# —— 环境 ——
	var we: Node = null
	var stack := get_tree().root.get_children()
	for c in stack:
		if c is WorldEnvironment:
			we = c
			break
	_env = we.environment if we != null else null


func _earth_shader() -> Shader:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
float h11(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vn(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h11(i), h11(i + vec2(1, 0)), f.x),
			mix(h11(i + vec2(0, 1)), h11(i + vec2(1, 1)), f.x), f.y);
}
void fragment() {
	vec2 g = NORMAL.xy * 14.0 + NORMAL.z * 9.0;
	float n = vn(g) * 0.6 + vn(g * 3.1 + 7.0) * 0.4;
	vec3 ocean = vec3(0.05, 0.13, 0.32);
	vec3 land = vec3(0.16, 0.24, 0.13);
	vec3 ice = vec3(0.86, 0.91, 0.97);
	vec3 c = mix(ocean, land, smoothstep(0.58, 0.66, n));
	c = mix(c, ice, smoothstep(0.78, 0.95, abs(NORMAL.y)));
	ALBEDO = c;
	ROUGHNESS = 0.9;
}
"""
	return sh


func _limb_shader() -> Shader:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode blend_add, cull_front, unshaded;
void fragment() {
	float rim = pow(1.0 - abs(NORMAL.z), 3.0);
	ALBEDO = vec3(0.25, 0.55, 1.0) * rim * 1.5;
	ALPHA = clamp(rim, 0.0, 1.0);
}
"""
	return sh


func _build_stars() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261129
	var count := 3600
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_POINTS)
	for i in count:
		var dir := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized()
		im.surface_add_vertex(dir * 2000000.0)
		var t := rng.randf()
		var col := Color(1, 1, 1)
		if t < 0.12: col = Color(0.72, 0.82, 1.0)
		elif t < 0.24: col = Color(1.0, 0.85, 0.62)
		elif t < 0.30: col = Color(1.0, 0.62, 0.5)
		im.surface_set_color(col * rng.randf_range(0.4, 1.0))
	im.surface_end()
	var mi := MeshInstance3D.new()
	mi.mesh = im
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.point_size = 2.0
	mat.use_point_size = true
	mat.no_depth_test = true
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_stars.add_child(mi)


func _process(_d: float) -> void:
	if _player == null or not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player")
	if _player == null or not _player.has_method("get_master_position"):
		return
	var mp: Vector3 = _player.get_master_position()
	var origin: Vector3 = OriginRigS.instance.origin_offset if OriginRigS.instance != null else Vector3.ZERO
	_earth.global_position = OrbitS.PLANET_C - origin
	_moon.global_position = OrbitS.PLANET_C + Vector3(0.55, 0.12, 0.83).normalized() * 384400000.0 - origin
	_limb.global_position = _earth.global_position
	if _player is Node3D:
		_stars.global_position = (_player as Node3D).global_position
	var alt: float = (mp - OrbitS.PLANET_C).length() - OrbitS.PLANET_R
	var space := clampf((alt - 85000.0) / 15000.0, 0.0, 1.0)   # 过线(~100km)立即深空
	if _env != null:
		_env.background_energy_multiplier = clampf(1.0 - space, 0.02, 1.0)
		_env.fog_density = 0.0001 * clampf(1.0 - space * 1.4, 0.0, 1.0)
		_env.ambient_light_energy = clampf(0.4 + (1.0 - space) * 0.6, 0.4, 1.0)
