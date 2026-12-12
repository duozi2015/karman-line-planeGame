# res://scripts/world/space_rig.gd
## 太空视觉层(earth-migration 蒸馏 + 源码移植,MIT):
##   地球(真贴图:昼夜混合 / 城市灯光 / 海面高光 / 云层云影)· 临边大气辉光(昼蓝/昏线橙)·
##   月球 · 太阳光斑 · 银河全景天空 + 点星场;天空/雾/环境光随 master 高度 crossfade。
## 纪律:所有天体按 master 坐标定位再减 origin 偏移(浮动原点安全);
##       高度一律取 master 高度(ORB.altitude),绝不读节点 y —— rebase 后节点 y≈0。

extends Node

const OrbitS = preload("res://scripts/core/orbit.gd")
const OriginRigS = preload("res://scripts/world/origin_rig.gd")
const OrbitStruct = preload("res://scripts/core/orbit_structures.gd")

const EARTH_R := 6371000.0
const CLOUD_ALT := 16000.0          # 云顶壳(半径增量)
const ATMO_ALT := 220000.0          # 旧版解析近似大气壳(半径增量),KL_ATMO=analytic 时仍可用
const ATMO_THICK := 382260.0        # 参考大气壳厚度 6 单位(1 单位 = R/100)
const EARTH_FREEZE := 0.98          # 参考 uFreeze:0.5 = 今日地球(只有极冠),1.0 = 全球淡蓝冰面
## 地球主光颜色:参考 S.keyCol = setRGB(1 - 0.24·cold, 1 - 0.13·cold, 1) —— 太阳在剧情里逐渐变冷,成了蓝白星。
## 白光下海冰那点蓝(0.86 / 0.90 / 0.95)会被暖色抵消成暖灰;冷白主光落在冰面和云上才出"淡蓝"。
const EARTH_KEY_COL := Color(0.72, 0.84, 1.0)
## 太空里的平行光颜色:与地球同一个冷白主光(机体 / 月球 / 轨道设施同受一颗蓝白星照射)
const SPACE_SUN_COL := Color(0.78, 0.87, 1.0)
## 地球曝光:参考的 uSunI = 1,再乘它自己的眼适应曝光。冰面反照率 ~0.9 × 参考的 1.55 倍主光 ≈ 1.4 线性,
## 引擎的 ACES 下整颗星球过曝成纯白、海冰的淡蓝被冲掉(Godot 的自动曝光只会提亮暗画面,压不暗亮画面)。
## 0.6 时冰面 ≈ 0.75 线性:比机体的灰更亮,但颜色还看得出来。
const EARTH_SUN_I := 0.6
## 低空冰封程度(0.5 = 参考的初始值:今日地球,只有极冠),随高度升到 EARTH_FREEZE:地形坪的草坡岩壁不结冰,
## 不能让人在 2km 就看到"草坡旁边是冰原";雾散开的平流层以上才是那颗淡蓝冰封的星球。
const FREEZE_LO := 0.5
const FREEZE_ALT0 := 6000.0
const FREEZE_ALT1 := 40000.0
const MOON_R := 1737400.0           # 真实比例 0.273 R⊕
const MOON_DIST := 36000000.0       # 艺术距离:真实 384400km 时月面仅 0.5°(一个点);此距离约 5.5°
const SUN_DIST := 5000000.0          # 太阳 quad 挂在相机下、正前方 5000km(深度仍由地球/月球正常遮挡)
## 眼适应曝光(参考实现:GPU 直方图 + 慢滤波 + 死区;近地锁定,夜面自动增益)。
## 实测标定(Godot 4.7):该"灵敏度"数值越大越暗,≥400 时与不开曝光完全一致(即 ×1.0),
## 320≈×1.25,200≈×2,100≈×4。故取 [340, 400]:亮画面不变,暗面/夜面最多提亮约 1.18 倍。
## 只在太空开(大气层内曝光锁定)。SPACE_AUTOEXP="min,max" 可覆盖,=0 关闭。
const AUTOEXP_MIN := 340.0
const AUTOEXP_MAX := 400.0
const SPACE_SKY_YAW := 125.0        # 银河全景朝向(度):让银河带落进默认视野
const SUN_HALF_DEG := 4.0           # 太阳 quad 半宽对应视角(核心 ~0.55° + 光晕)
const SPACE_ALT0 := 60000.0         # 天空开始压暗
const SPACE_ALT1 := 96000.0         # 完全深空(卡门线 100km 之前已收黑 → 过线即太空)
const EARTH_LAT_DEG := OrbitStruct.EARTH_LAT_DEG   # 地形坪(世界原点)对应的地球贴图坐标:阿尔卑斯
const EARTH_LON_DEG := OrbitStruct.EARTH_LON_DEG
const SPACE_SKY_ENERGY := 0.11      # 参考实现里银河全景乘 0.08;原图暗部自带 ~0.06 线性底,开满会把深空冲成灰蓝
## 大气随高度变稀(真实标高约 8.4km,这里 7.5km 略陡):距离雾密度 = 场景海平面密度 × e^(-高度/标高)。
## 引擎的距离雾与相机高度无关 —— 12km 俯视正下方就有 70% 雾、30km 一片白茫茫,冲卡门线途中什么都看不见。
const FOG_SCALE_H := 7500.0
const STRATO_ALT0 := 18000.0      # 平流层:天空开始压暗
const STRATO_ALT1 := 62000.0      # 到此已接近夜色深蓝,再往上交给太空 crossfade
const STRATO_DIM := 0.96          # 压暗幅度(1 - 该值 = 最低剩余亮度比)
## 物理大气接管后的近地天空:程序化天空只留底光、雾减半 —— 天穹的颜色和地平线霾由 Rayleigh/Mie 积分给出
## (否则程序化天空的灰白盖在物理天穹上,还是"雾蒙蒙")。KL_SKYDIM / KL_FOGK 可覆盖。
const SKY_DIM := 0.35
const FOG_K := 0.5
## 物理大气随高度淡入:低空(< VIS0)天穹仍由程序化天空 + 引擎雾负责(参考的大气是按行星尺度夸张的标高,
## 贴着地面看并不比现成的低空天空更好),VIS1 以上整片天穹只认 Rayleigh/Mie 积分。KL_VIS0/KL_VIS1 可覆盖。
const ATMO_VIS0 := 34000.0
const ATMO_VIS1 := 45000.0
## 大气代理球半径(米):只给每个像素一个方向,越小坐标越精确。挂 在相机节点下,永远罩住整个视锥
## (near ≤ 8m ≪ 1km ≪ far ≥ 60km)。试过按 0.9·far 缩放的 4500 万米大球:时画时不画,地平线上还缺一块多边形。
const ATMO_PROXY_R := 1000.0
const DAY_AMBIENT := Color(0.50, 0.58, 0.68)   # 环境光从"采样天空"改为固定色:程序化天空压暗后机体背光面不变黑
const MOON_DIR := Vector3(0.4368, 0.1219, 0.8918)          # 视觉方位:默认机头(+Z)右 26°、仰 7°
const SPACE_SUN_DIR := Vector3(-0.5320, 0.3090, 0.7880)    # 太空太阳:左 34°、仰 18°(地平线上,默认视野可见)

var _earth: MeshInstance3D
var _clouds: MeshInstance3D
var _atmo: MeshInstance3D
var _moon: MeshInstance3D
var _sun: MeshInstance3D
var _stars: Node3D
var _star_mat: StandardMaterial3D
var _env: Environment
var _day_sky: Sky
var _space_sky: Sky
var _player: Node
var _sun_light: Node3D
var _sun_basis_day := Basis.IDENTITY
var _sun_basis_space := Basis.IDENTITY
var _sun_color_day := Color(1, 1, 1)
var _fog_d0 := 0.0001
var _fog_h0 := 0.0
var _fog_col0 := Color(0.62, 0.72, 0.88)
var _using_space_sky := false
var _scatter: Node3D
var _terrain_vis: Node3D
var _atmo_is_physical := true
var _cloud_off := 0.0
var _sky_dim := 1.0
var _fog_k := 1.0
var _freeze_now := -1.0
var _post: CanvasLayer
var _env_node: WorldEnvironment
var _cam_attrs: CameraAttributesPractical
var _autoexp_min := AUTOEXP_MIN
var _autoexp_max := AUTOEXP_MAX
var _vis0 := ATMO_VIS0
var _vis1 := ATMO_VIS1
var _yard: Node = null
var _last_d := 0.0


func _ready() -> void:
	_player = get_tree().get_first_node_in_group("player")
	_find_world_nodes()
	var sphere := _unit_sphere(192, 96)
	var earth_rot := _earth_rotation()
	_earth = _shell(sphere, EARTH_R, earth_rot, _earth_material())
	# —— 云层(壳;从内部看到的是背面 → 被剔除,地面看不见) ——
	_clouds = _shell(sphere, EARTH_R + CLOUD_ALT, earth_rot, _cloud_material())
	# —— 大气:参考 atmosphere.js 的壳(Rayleigh + Mie 逐段积分;相机在壳内时画背面) ——
	_atmo_is_physical = OS.get_environment("KL_ATMO") != "analytic"
	if _atmo_is_physical:
		# 代理球:单位球,_apply_space 里挂到相机节点下并缩放到 ATMO_PROXY_R(见着色器头注释)
		_atmo = MeshInstance3D.new()
		_atmo.mesh = _unit_sphere(32, 16)
		_atmo.material_override = _atmo_material()
		_atmo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_atmo)
		var over := {"KL_VIS0": "_vis0", "KL_VIS1": "_vis1"}
		for e in over:
			if OS.get_environment(e) != "":
				set(over[e], float(OS.get_environment(e)))
		(_atmo.material_override as ShaderMaterial).set_shader_parameter("use_depth", 0.0 if OS.get_environment("KL_ATMO_DEPTH") == "0" else 1.0)
		(_atmo.material_override as ShaderMaterial).set_shader_parameter("debug_mode", float(OS.get_environment("KL_ATMO_DEBUG")) if OS.get_environment("KL_ATMO_DEBUG") != "" else 0.0)
		_sky_dim = float(OS.get_environment("KL_SKYDIM")) if OS.get_environment("KL_SKYDIM") != "" else SKY_DIM
		_fog_k = float(OS.get_environment("KL_FOGK")) if OS.get_environment("KL_FOGK") != "" else FOG_K
		if _env != null:   # 环境光改固定色:程序化天空只留底光,不能再当环境光采样
			_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
			_env.ambient_light_color = DAY_AMBIENT
			_env.ambient_light_sky_contribution = 0.0
	else:
		_atmo = _shell(sphere, EARTH_R + ATMO_ALT, Basis.IDENTITY, _atmo_shader_analytic())
	(_atmo.material_override as ShaderMaterial).render_priority = 1   # 比云晚画(加性叠在云上)
	if not _atmo_is_physical:
		_atmo.global_position = OrbitS.PLANET_C
	_build_moon()
	_build_sun()
	_build_stars()
	_build_space_sky()
	if OS.get_environment("SPACE_POST") != "0":
		_post = preload("res://scripts/fx/space_post.gd").new()
		add_child(_post)
	# 轨道设施(同步轨道环 / 枢纽站 / 卫星群 / 太空电梯 / 观测环):KL_YARD=0 关闭(低端机或对比)
	if OS.get_environment("KL_YARD") != "0":
		_yard = preload("res://scripts/world/orbit_yard.gd").new()
		_yard.name = "OrbitYard"
		add_child(_yard)
	if is_instance_valid(_env_node):
		_cam_attrs = CameraAttributesPractical.new()
		_env_node.camera_attributes = _cam_attrs
	_apply_space(Vector3(0, 2000, 0), 0.0)   # 首帧定好近地基态


## 找环境与太阳光:它们是场景根的子孙。旧版只搜 root 的直接子节点 → 永远找不到,
## 天空变暗/雾归零的 crossfade 一次都没执行过(只有真渲染才看得出)。
func _find_world_nodes() -> void:
	# 只在自己所属的场景里找(不是整棵树):两个场景短暂并存时(回主菜单再出击 / 测试里连开两局),
	# 从 root 找到的第一个可能是别人家的节点,下一帧它就被释放了。
	var scene: Node = get_parent()
	var envs := scene.find_children("*", "WorldEnvironment", true, false)
	if envs.size() > 0:
		_env_node = envs[0] as WorldEnvironment
		_env = _env_node.environment
	var ae := OS.get_environment("SPACE_AUTOEXP").split(",")
	if ae.size() == 1 and ae[0] == "0":
		_autoexp_min = 0.0
		_autoexp_max = 0.0
	elif ae.size() == 2:
		_autoexp_min = float(ae[0])
		_autoexp_max = float(ae[1])
	if _env != null:
		_day_sky = _env.sky
		_fog_d0 = _env.fog_density
		_fog_h0 = _env.fog_height_density
		_fog_col0 = _env.fog_light_color
	_grab_sun_light(scene.find_children("*", "DirectionalLight3D", true, false))
	# 平行光沿自身 -Z 照射 → basis.z 指向太阳
	_sun_basis_space = Basis.looking_at(-SPACE_SUN_DIR, Vector3.UP)


func _grab_sun_light(lights: Array) -> void:
	if lights.size() > 0:
		_sun_light = lights[0]
		_sun_basis_day = _sun_light.global_transform.basis
		if _sun_light is DirectionalLight3D:
			_sun_color_day = (_sun_light as DirectionalLight3D).light_color


## 太阳光引用失效(所在场景已被释放)时,到玩家所属的场景里重新找。不校验的话,每帧 `is DirectionalLight3D`
## 都会作用在已释放的对象上报错,并在喂轨道设施之前中断。
func _refresh_sun_light() -> void:
	if _sun_light != null and is_instance_valid(_sun_light) and _sun_light.is_inside_tree():
		return
	_sun_light = null
	if _player == null or not is_instance_valid(_player) or not _player.is_inside_tree():
		return
	var scene: Node = _player.get_parent()
	if scene != null:
		_grab_sun_light(scene.find_children("*", "DirectionalLight3D", true, false))


func _shell(mesh: Mesh, radius: float, rot: Basis, mat: ShaderMaterial) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.transform = Transform3D(rot.scaled(Vector3(radius, radius, radius)), Vector3.ZERO)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi


## 把贴图坐标 (lat, lon) 转到世界 +Y:地形坪在球顶,周围地貌 = 阿尔卑斯一带(欧洲/地中海/撒哈拉)。
## 不能让地形坪落在贴图极点(uv 奇点 → 周围地貌会绕着它呈放射状捏皱)。
## 坐标系定义在 core/orbit_structures.gd(轨道设施也按它摆),这里只是别名。
func _earth_rotation() -> Basis:
	return OrbitStruct.geo_basis()


## 单位球(自定义 UV:u=经度,v=极角 0..1 北极..南极),三壳共用
func _unit_sphere(segs: int, rings: int) -> ArrayMesh:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	for j in rings + 1:
		var v := float(j) / float(rings)
		var theta := v * PI
		for i in segs + 1:
			var u := float(i) / float(segs)
			var phi := (u - 0.5) * TAU
			var n := Vector3(sin(theta) * sin(phi), cos(theta), sin(theta) * cos(phi))
			verts.append(n)
			norms.append(n)
			uvs.append(Vector2(u, v))
	for j in rings:
		for i in segs:
			var a := j * (segs + 1) + i
			var b := a + 1
			var c := a + segs + 1
			var d := c + 1
			idx.append_array([a, b, d, a, d, c])   # WINDING_A
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return am


## 地球 / 云 / 大气的着色器是独立文件(shaders/),逐段移植自 earth-migration(MIT);这里只装配并喂参数。
func _earth_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/space_earth.gdshader")
	mat.set_shader_parameter("day_tex", load("res://assets/textures/earth_day_4k.jpg"))
	mat.set_shader_parameter("night_tex", load("res://assets/textures/earth_night_4k.jpg"))
	mat.set_shader_parameter("surf_tex", load("res://assets/textures/earth_surf_4k.jpg"))
	mat.set_shader_parameter("cloud_tex", load("res://assets/textures/earth_clouds_4k.jpg"))
	mat.set_shader_parameter("freeze", EARTH_FREEZE)
	mat.set_shader_parameter("key_col", EARTH_KEY_COL)
	mat.set_shader_parameter("sun_i", EARTH_SUN_I)
	return mat


func _cloud_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/space_clouds.gdshader")
	mat.set_shader_parameter("cloud_tex", load("res://assets/textures/earth_clouds_4k.jpg"))
	mat.set_shader_parameter("freeze", EARTH_FREEZE)
	mat.set_shader_parameter("key_col", EARTH_KEY_COL)
	mat.set_shader_parameter("sun_i", EARTH_SUN_I)
	return mat


## 旧版解析近似的大气壳(按视线到行星心的撞参数 b 求气柱),开销极低;KL_ATMO=analytic 时使用(低端机或对比)
func _atmo_shader_analytic() -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never;
uniform vec3 sun_dir = vec3(0.0, 0.707, 0.707);
uniform vec3 planet_center = vec3(0.0, -6371000.0, 0.0);
uniform float planet_r = 6371000.0;
uniform float scale_h = 8000.0;
uniform float visibility : hint_range(0.0, 1.0) = 1.0;
varying vec3 v_wp;
void vertex() { v_wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec3 ro = CAMERA_POSITION_WORLD;
	vec3 rd = normalize(v_wp - ro);
	vec3 oc = ro - planet_center;
	float tca = dot(oc, rd);
	vec3 qp = oc + rd * tca;                 // 视线最近点(相对行星心)
	float b = length(qp);                    // 撞参数
	vec3 nq = qp / max(b, 1.0);
	float ndl = dot(nq, normalize(sun_dir));
	float day = smoothstep(-0.12, 0.2, ndl);
	float dusk = smoothstep(-0.25, -0.02, ndl) * (1.0 - smoothstep(-0.02, 0.2, ndl));
	vec3 col = vec3(0.25, 0.55, 1.0) * day + vec3(1.0, 0.42, 0.15) * dusk * 0.8 + vec3(0.03, 0.05, 0.12) * (1.0 - day);
	float I;
	if (b >= planet_r) {
		float x = (b - planet_r) / scale_h;
		I = exp(-x) + 0.03 * exp(-x * 0.3);
	} else {
		float rho = b / planet_r;
		float cos_t = sqrt(max(1.0 - rho * rho, 0.0));
		float airmass = min(1.0 / max(cos_t, 1e-3), 38.0);
		I = (1.0 - exp(-0.12 * airmass)) * 0.22;
	}
	ALBEDO = col * 1.1 * visibility;
	ALPHA = clamp(I, 0.0, 1.0) * visibility;
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = sh
	return mat


func _atmo_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/space_atmosphere.gdshader")
	return mat


func _build_moon() -> void:
	_moon = MeshInstance3D.new()
	var mm := SphereMesh.new()
	mm.radius = MOON_R
	mm.height = MOON_R * 2.0
	mm.radial_segments = 64
	mm.rings = 32
	var mmat := StandardMaterial3D.new()
	var mtex: Texture2D = load("res://assets/textures/moon_2k.jpg")
	if mtex != null:
		mmat.albedo_texture = mtex
	mmat.metallic_specular = 0.0
	mmat.roughness = 1.0
	_moon.mesh = mm
	_moon.material_override = mmat
	_moon.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_moon)


## 太阳光斑(移植参考 newSun:白热核心 + 指数光晕 + 六向光芒),HDR 核心交给 glow 泛光
func _build_sun() -> void:
	_sun = MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(2.0, 2.0)
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled;
uniform float core_r = 0.14;
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float a = atan(p.y, p.x);
	float core = exp(-pow(r / core_r, 2.0) * 1.6);
	float halo = exp(-r * 7.0) * 0.5 + exp(-r * 2.4) * 0.08;
	float rays = 0.55 + 0.45 * pow(abs(sin(a * 6.0)), 8.0);
	halo *= mix(1.0, rays, smoothstep(0.15, 0.5, r) * 0.5);
	halo *= 1.0 - smoothstep(0.55, 1.0, r);   // 边缘归零,否则深空里看得出一个淡淡的方框
	vec3 c = mix(vec3(1.0, 0.5, 0.18), vec3(1.0, 0.95, 0.82), clamp(core, 0.0, 1.0));
	ALBEDO = c * (core * 30.0 + halo);
	ALPHA = 1.0;
}
"""
	_sun.mesh = qm
	var mat := ShaderMaterial.new()
	mat.shader = sh
	_sun.material_override = mat
	_sun.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# 不 add_child:由 _apply_space 挂到当前相机下(Godot 4 shader 无 billboard render_mode)


## 点星场:银河细节由全景天空提供,这里只负责会闪的亮星(亮度幂律分布)
func _build_stars() -> void:
	_stars = Node3D.new()
	add_child(_stars)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261129
	var count := 6000
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_POINTS)
	for i in count:
		var dir := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized()
		im.surface_add_vertex(dir * 2000000.0)
		var t := rng.randf()
		var col := Color(1, 1, 1)
		if t < 0.12:
			col = Color(0.72, 0.82, 1.0)
		elif t < 0.24:
			col = Color(1.0, 0.85, 0.62)
		elif t < 0.30:
			col = Color(1.0, 0.62, 0.5)
		im.surface_set_color(col * (pow(rng.randf(), 2.5) * 0.8 + 0.2))
	im.surface_end()
	var mi := MeshInstance3D.new()
	mi.mesh = im
	_star_mat = StandardMaterial3D.new()
	_star_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_star_mat.vertex_color_use_as_albedo = true
	_star_mat.point_size = 2.0
	_star_mat.use_point_size = true
	# 不用 no_depth_test —— 它的语义是"写最近深度、永远画在最上面",会让星星盖住地球;
	# 改为正常深度测试 + 不写深度:被更近的几何体遮挡,且绝不遮挡任何东西。
	_star_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_star_mat.albedo_color = Color(0, 0, 0)
	mi.material_override = _star_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_stars.add_child(mi)


func _build_space_sky() -> void:
	if _env == null:
		return
	var pano := PanoramaSkyMaterial.new()
	var tex: Texture2D = load("res://assets/textures/milkyway_4k.jpg")
	if tex != null:
		pano.panorama = tex
	_space_sky = Sky.new()
	_space_sky.sky_material = pano


func _process(delta: float) -> void:
	_last_d = delta
	if _player == null or not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player")
	if _player == null or not _player.has_method("get_master_position"):
		return
	var mp: Vector3 = _player.get_master_position()
	_refresh_sun_light()
	_cloud_off = wrapf(_cloud_off + delta * 0.0008, 0.0, 1.0)   # 云图缓慢漂移(约 21 分钟绕一圈)
	var alt := OrbitS.altitude(mp)
	# 冰封程度随高度(见 FREEZE_LO);只在变化时写 uniform
	var fz: float = lerpf(FREEZE_LO, EARTH_FREEZE, smoothstep(FREEZE_ALT0, FREEZE_ALT1, alt))
	if absf(fz - _freeze_now) > 0.002:
		_freeze_now = fz
		(_earth.material_override as ShaderMaterial).set_shader_parameter("freeze", fz)
		(_clouds.material_override as ShaderMaterial).set_shader_parameter("freeze", fz)
	_apply_space(mp, smoothstep(SPACE_ALT0, SPACE_ALT1, alt))


## 高度 → 天体定位 + 环境 crossfade(alt/k 均来自 master 高度)
func _apply_space(mp: Vector3, k: float) -> void:
	var alt: float = OrbitS.altitude(mp)
	var origin: Vector3 = OriginRigS.instance.origin_offset if OriginRigS.instance != null else Vector3.ZERO
	# —— 太阳方向:太空里压到地平线上方(默认视野可见),与大气内方向 slerp ——
	if _sun_light != null:
		_sun_light.global_transform.basis = _sun_basis_day.slerp(_sun_basis_space, k)
		# 光色:大气内的暖阳(场景设的 1/0.72/0.5)进太空后转白 —— 没有大气散射,月球不该是棕的
		if _sun_light is DirectionalLight3D:
			(_sun_light as DirectionalLight3D).light_color = _sun_color_day.lerp(SPACE_SUN_COL, k)
	var sun_dir: Vector3 = _sun_light.global_transform.basis.z if _sun_light != null else SPACE_SUN_DIR
	# —— 天体定位(master → 节点) ——
	var earth_c: Vector3 = OrbitS.PLANET_C - origin
	_earth.global_position = earth_c
	_clouds.global_position = earth_c
	var moon_ref: Vector3 = OrbitS.PLANET_C + Vector3(0, OrbitS.PLANET_R + 300000.0, 0)
	_moon.global_position = moon_ref + MOON_DIR * MOON_DIST - origin
	var cam := get_viewport().get_camera_3d()
	if cam != null:
		# 太阳 quad 挂在相机下(始终正对镜头,不受 3e8 级坐标精度影响),但位置按真实太阳方向
		# 换算到相机局部坐标 —— 它是"天空里的一个方向",不是画面中心的一个贴片。
		if _sun.get_parent() != cam:
			if _sun.get_parent() == null:
				cam.add_child(_sun)
			else:
				_sun.reparent(cam)
			_sun.transform = Transform3D(Basis().scaled(Vector3.ONE * (SUN_DIST * tan(deg_to_rad(SUN_HALF_DEG)))),
					Vector3(0.0, 0.0, -SUN_DIST))
		_sun.position = cam.global_basis.transposed() * (sun_dir * SUN_DIST)
		# 星场球心跟相机,半径 = 0.98·far(在远面之内、月球 5e7 之外;far 越小越贴近,过临边也不穿帮)
		_stars.global_position = cam.global_position
		_stars.scale = Vector3.ONE * (cam.far * 0.98 / 2000000.0)
	var emat := _earth.material_override as ShaderMaterial
	var cmat := _clouds.material_override as ShaderMaterial
	var amat := _atmo.material_override as ShaderMaterial
	emat.set_shader_parameter("sun_dir", sun_dir)
	emat.set_shader_parameter("cloud_off", _cloud_off)
	cmat.set_shader_parameter("sun_dir", sun_dir)
	cmat.set_shader_parameter("cloud_off", _cloud_off)
	cmat.set_shader_parameter("cloud_gain", smoothstep(40000.0, 120000.0, alt))
	amat.set_shader_parameter("sun_dir", sun_dir)
	amat.set_shader_parameter("planet_center", earth_c)
	if _atmo_is_physical:
		# 代理球挂在相机节点下(球心 = 相机,不随帧内先后差半拍),与相机一起走;没有相机就先藏起来
		if cam != null:
			if _atmo.get_parent() != cam:
				if _atmo.get_parent() == null:
					cam.add_child(_atmo)
				else:
					_atmo.reparent(cam)
				_atmo.transform = Transform3D(Basis().scaled(Vector3.ONE * ATMO_PROXY_R), Vector3.ZERO)
			_atmo.visible = true
		else:
			_atmo.visible = false
		amat.set_shader_parameter("vis", smoothstep(_vis0, _vis1, alt))
	else:
		_atmo.global_position = earth_c
		amat.set_shader_parameter("visibility", smoothstep(40000.0, 75000.0, alt))
	var bodies := k > 0.35
	_moon.visible = bodies
	_sun.visible = bodies
	# 树木/石子高空必是亚像素闪点(300km 俯视时地形坪糊成一块彩色噪点),离地 12km 以上不画
	if _scatter == null or not is_instance_valid(_scatter):
		_scatter = get_tree().get_first_node_in_group("terrain_scatter") as Node3D
	if _scatter != null:
		_scatter.visible = alt < 12000.0
	# 地形坪画面:45km 以上交给地球球体贴图接替(T3D 在数百公里外只剩噪点;碰撞/高度查询不受影响);
	# 且只有原点钉在地形坪上时才显示 —— T3D 不可移动,原点一旦跟了玩家它就会错位到玩家身边。
	if _terrain_vis == null or not is_instance_valid(_terrain_vis):
		var anchor := _world_anchor()
		if anchor != null and anchor.get_child_count() > 0:
			_terrain_vis = anchor.get_child(0) as Node3D
	if _terrain_vis != null:
		_terrain_vis.visible = alt < 45000.0 and OriginRigS.is_terrain_anchored()
	# 星场只在太空画:反照率乘成黑色并不够 —— 58km 外的片元被距离雾 100% 染成雾色,
	# 反而比只受 10% 雾的天空更亮,白天满天白点。
	_stars.visible = k > 0.3
	_star_mat.albedo_color = Color(1, 1, 1) * smoothstep(0.3, 0.95, k)
	# —— 环境:雾/能量随高度连续变化,每帧写(同值 set 是空操作);天空切换只在跨界时做 ——
	var hf: float = clampf(1.0 - (alt - 4000.0) / 8000.0, 0.0, 1.0)
	var thin: float = exp(-alt / FOG_SCALE_H)
	var strato: float = smoothstep(STRATO_ALT0, STRATO_ALT1, alt)
	var kfade: float = smoothstep(0.0, 0.55, k)
	if _env != null:
		var want_space_sky := k >= 0.5
		if want_space_sky != _using_space_sky:
			_using_space_sky = want_space_sky
			if _using_space_sky and _space_sky != null:
				_env.sky = _space_sky
				_env.sky_rotation = Vector3(0.0, deg_to_rad(SPACE_SKY_YAW), 0.0)
				_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR   # 地照补光,否则背光面死黑
				_env.ambient_light_color = Color(0.14, 0.19, 0.28)   # 地照:背光面不死黑
				_env.ambient_light_sky_contribution = 0.0
			else:
				_using_space_sky = false
				_env.sky = _day_sky
				_env.sky_rotation = Vector3.ZERO
				_env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
				_env.ambient_light_sky_contribution = 1.0
			var want_ae := _using_space_sky and _autoexp_max > _autoexp_min
			if _cam_attrs != null and is_instance_valid(_env_node):
				if _cam_attrs.auto_exposure_enabled != want_ae:
					_cam_attrs.auto_exposure_enabled = want_ae
					if want_ae:
						_cam_attrs.auto_exposure_min_sensitivity = _autoexp_min
						_cam_attrs.auto_exposure_max_sensitivity = _autoexp_max
						_cam_attrs.auto_exposure_scale = 0.4
						_cam_attrs.auto_exposure_speed = 0.6
			_env.glow_enabled = _using_space_sky
		if _using_space_sky:
			_env.background_energy_multiplier = SPACE_SKY_ENERGY * smoothstep(0.5, 1.0, k)
		else:
			# 近地白天天空 → 平流层压暗 → (k 接手)压到黑,再切太空天空
			_env.background_energy_multiplier = (1.0 - kfade) * (1.0 - STRATO_DIM * strato) * _sky_dim
		_env.ambient_light_energy = 1.0
		_env.fog_density = _fog_d0 * thin * _fog_k * (1.0 - k)
		# 谷底雾(fog_height 以下的白湖)只许在近地生效:它按节点 y 计算,rebase 后相机节点 y≈0 → 不关会吞掉机体
		_env.fog_height_density = _fog_h0 * hf
		# 雾色随天空一起变深:否则压暗的天空下面挂着一条亮白的地平线
		_env.fog_light_color = _fog_col0.lerp(Color(0.07, 0.11, 0.22), maxf(strato, kfade))
	# 轨道设施:喂太阳方向 / 光色 / 地心(节点坐标)/ 原点偏移。它们自己算地影和地照,不走引擎光照
	if _yard != null:
		var sun_col := Color.WHITE
		if _sun_light is DirectionalLight3D:
			var dl := _sun_light as DirectionalLight3D
			sun_col = dl.light_color.srgb_to_linear() * dl.light_energy
		_yard.set_state(sun_dir, sun_col, earth_c, origin, alt, _last_d)
	_update_post(mp, k, sun_dir, earth_c)


## 场景里 Terrain3D 的父节点(仅作查找句柄)
func _world_anchor() -> Node3D:
	var pl := _player as Node3D
	if pl != null:
		var t := pl.get_node_or_null(pl.terrain_path) as Node3D
		if t != null:
			return t.get_parent() as Node3D
	return null


## 镜头后处理:太阳屏幕坐标 / 是否被地球或月球遮挡 / 整体强度,以及光柱闸门要用的相机几何
func _update_post(mp: Vector3, k: float, sun_dir: Vector3, earth_c: Vector3) -> void:
	if _post == null:
		return
	var fx := smoothstep(0.5, 1.0, k)
	var sun_uv := Vector2(0.5, 0.5)
	var sun_amt := 0.0
	var tan_half := Vector2(1.7778, 1.0)
	var earth_cam := Vector3(0.0, -1000000000.0, 0.0)
	var moon_cam := Vector3(0.0, 1000000000.0, 0.0)
	var cam := get_viewport().get_camera_3d()
	if cam != null:
		# 光柱闸门:地心 / 月心换到相机坐标系(米)。在相机系里算,不受几万公里外的 float32 节点坐标影响
		var cam_inv := cam.global_transform.affine_inverse()
		earth_cam = cam_inv * earth_c
		moon_cam = cam_inv * _moon.global_position
		var vs: Vector2 = get_viewport().get_visible_rect().size
		var th: float = tan(deg_to_rad(cam.fov) * 0.5)
		tan_half = Vector2(th * vs.x / maxf(vs.y, 1.0), th)
	if fx > 0.0 and _sun.visible and cam != null:
		var off: Vector3 = OriginRigS.instance.origin_offset if OriginRigS.instance != null else Vector3.ZERO   # 节点 + off = master
		var ro: Vector3 = cam.global_position + off   # 相机 master 位置
		if not _ray_hits_sphere(ro, sun_dir, OrbitS.PLANET_C, EARTH_R) \
				and not _ray_hits_sphere(ro, sun_dir, _moon.global_position + off, MOON_R):
			var sp: Vector3 = cam.global_position + sun_dir * 1000.0
			if not cam.is_position_behind(sp):
				var uv := cam.unproject_position(sp) / get_viewport().get_visible_rect().size
				sun_uv = uv
				# 太阳出画后平滑淡出(留 1/6 画幅的余量)
				sun_amt = fx * clampf(1.0 - maxf(absf(uv.x - 0.5) - 0.58, absf(uv.y - 0.5) - 0.58) * 6.0, 0.0, 1.0)
	_post.set_state(sun_uv, sun_amt, fx, tan_half, earth_cam, moon_cam)


static func _ray_hits_sphere(ro: Vector3, rd: Vector3, c: Vector3, r: float) -> bool:
	var oc := ro - c
	var t := -oc.dot(rd)
	if t < 0.0:
		return false
	return (oc + rd * t).length_squared() < r * r
