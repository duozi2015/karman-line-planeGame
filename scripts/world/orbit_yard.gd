# res://scripts/world/orbit_yard.gd
## 轨道设施(earth-migration 蒸馏 + 源码移植,MIT):同步轨道大圆环 + 6 座轮式枢纽站 + 卫星群 +
## 真实航天器(ISS / 哈勃)+ 3 部太空电梯 + 深空观测环。几何(位置 / 朝向 / 出生点)全在
## core/orbit_structures.gd,这里只负责画。真实比例:环离地约 35758km,环体截面半径约 96km,
## 枢纽轮直径约 2039km —— 所以默认 300km 的出生点只能远远看到一条线,要看清楚请 --space ring。
##
## 纪律:
##   · 每个设施的根节点 = master 坐标减 origin 偏移(浮动原点安全),缩放 = 一个 L0 单位的米数,
##     子节点全部用单位坐标(几十到几百的小数,float32 精度足够);原点一变(rebase)就整体重摆一次。
##   · 光照不走引擎:硬件着色器自己算地影和地照(sun_dir / planet_center / 光色由 space_rig 每帧喂)。
##   · 全是实体(solid_field.gd):画面上有的东西碰撞体里就有,能飞近、飞远、从轮辐和桁架之间穿过去;
##     撞实心的部分会被挡住、掉血、坠毁。会动的部件(居住轮 / 太阳翼 / 观测环 / 航天器 / 近处卫星)
##     的碰撞体是运动学体,每个物理帧跟着画面摆。KL_SOLIDS=0 关掉(对比 / 排查)。
##   · 动的东西按真实的量级动:居住轮轮缘 1 个 g,航天器和卫星走开普勒圆轨道(近地一圈约 85 分钟),
##     否则它们动辄几百 km/s,根本没法飞近。

extends Node

const Orb = preload("res://scripts/core/orbit_structures.gd")
const OrbitS = preload("res://scripts/core/orbit.gd")
const OrbitKit = preload("res://scripts/world/orbit_kit.gd")
const OrbitSolids = preload("res://scripts/core/orbit_solids.gd")
const SolidField = preload("res://scripts/world/solid_field.gd")
const OriginRigS = preload("res://scripts/world/origin_rig.gd")

const Kit := OrbitKit.Kit

const RING_SEG := 720                # 环体圆周分段(参考 low / medium = 720 / 1080)
const FINE_TILE_KM := 20.0           # 壳面细部:一张贴图铺多大(公里);一个像素 ≈ 20m
const RING_TUBE_SEGS := 10           # 环体截面的边数(正十边形)
const SAT_COUNT := 1000              # 卫星数(参考 medium)
const BIRD_COUNT := 10
const SHOW_ALT := 55000.0            # 离地 55km 以上才画(大气层内天空太亮,轨道上的东西本来就看不见)
const BAY := 4.0                     # 电梯桁架一跨的高度(单位)
const OBS_UNITS := 240.0             # 观测环离地心的距离(单位)
const OBS_OMEGA := 0.0008            # 观测环自转(rad/s):轮缘约 1.3km/s
const WING_PERIOD := 300.0           # 太阳翼追光:每这么久转 0.6rad(参考是 20s,翼尖会到 90km/s)
const SAT_SCAN_EVERY := 6            # 每 6 个物理帧重新挑一次"近处的卫星"
const SAT_MODEL_R := 24.0            # 离玩家这么近(单位,≈1530km)的卫星画真模型、带碰撞体;更远仍是亮点
const SAT_MODEL_N := 48              # 真模型卫星的实例数上限
const SAT_SOLID_N := 6               # 其中最近这么多个带碰撞体
const VOXEL_CELLS := 32              # 航天器碰撞体:网格按最长边分 32 格(ISS 一格 ≈ 11km)
const VOXEL_TRIS := 15000            # 每个物理帧体素化这么多三角形(ISS 17 万面 ≈ 12 帧)

## 材质槽位(色板取自参考 earth.js 的 M)
enum { M_HULL, M_DARK, M_WHITE, M_METAL, M_GOLD, M_PANEL, M_RAD, M_GLASS, M_TETHER,
	M_WIN, M_WIN_ADD, M_LAMP, M_LAMP_DIM, M_NAV, M_GLOW, M_WARM, M_RING, M_CRAFT, M_COUNT }

var _mats: Array[ShaderMaterial] = []
var _sh: Shader
var _root: Node3D
var _rng := RandomNumberGenerator.new()
var _placed: Array = []              # [节点, master 位置, master 朝向]
var _origin := Vector3.INF
var _t := 0.0
var _time_pin := -1.0
var _wheels: Array[Node3D] = []
var _wings: Array[Node3D] = []
var _sat_mat: ShaderMaterial
var _rail_mat: ShaderMaterial
var _sat_mi: MultiMeshInstance3D
var _mm_iss: MultiMesh = null
var _mm_hub: MultiMesh = null
var _birds: Array[Dictionary] = []
var _obs: Node3D
var _obs_spin: Node3D
## 参考坐标 → 本地理系:(x, y, z) → (-z, y, x)
const _C := Basis(Vector3(0.0, 0.0, 1.0), Vector3(0.0, 1.0, 0.0), Vector3(-1.0, 0.0, 0.0))

# —— 实体(碰撞体)——
var _field: RefCounted = null                # SolidField
var _decor: Dictionary = {}                  # 发光装饰材质:贴在别的实体表面上,不进碰撞体
var _geo: Node3D                             # GeoFrame:环 / 卫星 / 航天器的父节点
var _hub_roots: Array[Node3D] = []
var _hub_solids: Dictionary = {}             # body / wheel / wings 三套(6 座共用)
var _hub_wheel_bodies: Array = []
var _hub_wing_bodies: Array = []
var _elev_roots: Array[Node3D] = []
var _elev_solids: Array = []
var _ring_boxes: Array = []                 # 环的斜撑与太阳翼(单位变换;多实例盒)
var _bay_solids: Array = []
var _way_solids: Array = []
var _obs_solids: Array = []
var _obs_body: RID
var _static_units: Array = []                # [{ body, node }]:原点一变就重摆
var _solid_origin := Vector3.INF
var _shown := false
var _tick := 0
var _wheel_omega := 0.0
var _sat_params: Array = []                  # [轨道半径, 相位, 倾角, 升交点](单位 / 弧度)
var _sat_model_mm: MultiMesh = null          # 近处卫星的真模型
var _sat_near: PackedInt32Array = []
var _sat_poses: Array = []                  # 与 _sat_near 对应的位姿(GeoFrame 单位坐标,不带缩放)
var _sat_pool: Array = []                    # 近处卫星的碰撞体
var _sat_pool_on: Array = []                 # 池子里哪些在物理空间里
var _sat_scan_at := 0.0                      # 下一次重挑近处卫星的时刻
var _sat_solids: Array = []
var _bird_bodies: Array = []                 # 与 _birds 一一对应;体素没扫完的是 RID()
var _vox_jobs: Array = []                    # 待体素化的网格面
var _vox_solids: Dictionary = {}             # "iss" / "hub" → 体素长方体(模型坐标 × 缩放,米)
var _player: Node3D = null


func _ready() -> void:
	_rng.seed = 2096
	if OS.get_environment("KL_TIME") != "":
		_time_pin = float(OS.get_environment("KL_TIME"))
	_root = Node3D.new()
	_root.name = "YardRoot"
	add_child(_root)
	_wheel_omega = OrbitSolids.wheel_omega()
	for m in [M_WIN, M_WIN_ADD, M_LAMP, M_LAMP_DIM, M_NAV, M_GLOW, M_WARM]:
		_decor[m] = true
	_make_materials()
	_build_ring()
	_build_hubs()
	_build_elevators()
	_build_observatory()
	_build_satellites()
	_build_birds()
	_root.visible = false
	add_to_group("orbit_yard")
	if OS.get_environment("KL_SOLIDS") != "0":
		_build_solids()


func _exit_tree() -> void:
	if _field != null:
		_field.remove_all()


# ---------------------------------------------------------------- materials

func _lin(hex: String) -> Color:
	return Color.html(hex).srgb_to_linear()


func _make_materials() -> void:
	_sh = load("res://shaders/space_hardware.gdshader")
	var win_t := _window_tex(1024, 32, 2, 256, 0.62, 52)
	var plate := _plate_tex()
	var solar := _solar_tex()
	var rad := _radiator_tex()
	var plates := _fine_tex(false)
	var lamps := _fine_tex(true)
	_mats.resize(M_COUNT)
	_mats[M_HULL] = _fine(_hw(_lin("a4abb4"), 0.15, 0.5, plate, Vector2(1.0, 1.0), 0.45), plates, lamps)
	_mats[M_DARK] = _hw(_lin("4e5560"), 0.35, 0.55, null, Vector2.ONE, 0.0)
	_mats[M_WHITE] = _fine(_hw(_lin("b4bac2"), 0.05, 0.62, plate, Vector2(1.6, 1.6), 0.35), plates, lamps)
	_mats[M_METAL] = _fine(_hw(_lin("9aa2ab"), 0.9, 0.38, plate, Vector2(1.2, 1.2), 0.5), plates, lamps)
	_mats[M_GOLD] = _hw(_lin("d9a84e"), 1.0, 0.32, null, Vector2.ONE, 0.0)
	# 太阳翼:电池片贴图直接当反照率,加一点深夜蓝的自发光底
	var panel := _hw(Color.WHITE, 0.2, 0.26, solar, Vector2.ONE, 1.0)
	panel.set_shader_parameter("map_direct", 1.0)
	panel.set_shader_parameter("emissive_add", Color.html("081226").srgb_to_linear() * 0.25)
	_mats[M_PANEL] = panel
	var radiator := _hw(Color.WHITE, 0.05, 0.42, rad, Vector2(1.0, 1.0), 1.0)
	radiator.set_shader_parameter("map_direct", 1.0)
	_mats[M_RAD] = radiator
	_mats[M_GLASS] = _hw(_lin("0c1a2c"), 0.0, 0.05, null, Vector2.ONE, 0.0)
	_mats[M_GLASS].set_shader_parameter("emissive_add", Color.html("0a2040").srgb_to_linear() * 0.3)
	_mats[M_TETHER] = _hw(_lin("6f7883"), 0.85, 0.4, null, Vector2.ONE, 0.0)
	_mats[M_WIN] = _emit(Color(1.2, 1.0, 0.8), win_t, Vector2(2.0, 1.0), false)
	_mats[M_WIN_ADD] = _emit(Color(1.6, 1.35, 1.05), win_t, Vector2(2.0, 1.0), true)
	_mats[M_LAMP] = _emit(Color(2.4, 2.3, 2.1), null, Vector2.ONE, false)
	_mats[M_LAMP_DIM] = _emit(Color(1.4, 1.25, 1.0), null, Vector2.ONE, false)
	_mats[M_NAV] = _emit(Color.WHITE, null, Vector2.ONE, false)
	_mats[M_NAV].set_shader_parameter("mode", 2.0)
	_mats[M_GLOW] = _emit(Color(0.3, 0.68, 1.7), null, Vector2.ONE, false)
	_mats[M_WARM] = _emit(Color(2.2, 0.9, 0.35), null, Vector2.ONE, false)
	# 同步轨道环体:浅灰板壳 + 沿环一圈 60 重复的窗带(发光强度 1.4)
	var ring := _hw(_lin("c6ccd4"), 0.15, 0.5, plate, Vector2(220.0, 1.0), 0.6)
	ring.set_shader_parameter("win_tex", _window_tex(1024, 64, 8, 256, 0.42, 21))
	ring.set_shader_parameter("win_repeat", Vector2(60.0, 1.0))
	ring.set_shader_parameter("win_gain", 1.4)
	# 近处细部按 UV 铺:沿环 264300km / 绕管 600.6km = 440,取绕管 30 张、沿环 30 × 440 张 → 一张 20km 见方
	ring.set_shader_parameter("fine_tex", plates)
	ring.set_shader_parameter("fine_lights", lamps)
	ring.set_shader_parameter("fine_repeat", Vector2(30.0 * TAU * Orb.GEO / (TAU * Orb.RING_TUBE), 30.0))
	ring.set_shader_parameter("fine_gain", 0.55)
	ring.set_shader_parameter("fine_light_gain", 3.0)
	_mats[M_RING] = ring
	# ISS / 哈勃:NASA 模型的 19 种材质被压成一种(参考 flattenModel:冷灰)
	_mats[M_CRAFT] = _hw(Color(0.387, 0.4, 0.4208), 0.35, 0.5, null, Vector2.ONE, 0.0)
	_sat_mat = ShaderMaterial.new()
	_sat_mat.shader = load("res://shaders/space_satellites.gdshader")
	# 参考是 0.5 × uSunI 再靠 bloom 提亮;这里没有那层 bloom,原值会过曝成白点,叠在亮色的地球昼面上
	# 被后处理的色差拆成红蓝脏点。压到一半:暗天空里仍是看得见的移动点,昼面上不显眼。
	_sat_mat.set_shader_parameter("sun_i", 0.5)
	_rail_mat = ShaderMaterial.new()
	_rail_mat.shader = load("res://shaders/space_rail.gdshader")


## 给一个受光材质开近处细部(按本地坐标三向投射:一张贴图 = FINE_TILE_KM 公里)。环体另按 UV 铺,见 _make_materials。
## 共用材质的零件大小差几百倍、UV 尺度不一,三向投射不依赖 UV,细部在哪个零件上都是同一个真实尺寸
func _fine(m: ShaderMaterial, plates: ImageTexture, lamps: ImageTexture) -> ShaderMaterial:
	m.set_shader_parameter("fine_tex", plates)
	m.set_shader_parameter("fine_lights", lamps)
	m.set_shader_parameter("fine_tri", Orb.UNIT / (FINE_TILE_KM * 1000.0))
	m.set_shader_parameter("fine_gain", 0.5)
	m.set_shader_parameter("fine_light_gain", 2.5)
	return m


## 壳面近处的细部(两张,同一套坐标):分板缝 / 灯点。一张贴图铺 20km × 20km,一个像素 ≈ 20m:
##   板:16 像素(313m)一格的板面明暗 + 1 像素宽的板缝;每 8 格(2.5km)一道粗缝
##   灯:同样的格子里约 1/7 亮一个 2×2 像素(40m)的灯点,暖白为主、少量冷蓝
## 没有它们时壳面是一整片平滑的渐变:3km/s 贴着壳飞也看不出在动。带 mipmap,离远了自动糊成平均色;
## 着色器另外按距离淡出,所以远处看起来和加细部之前一样
static func _fine_tex(lights: bool) -> ImageTexture:
	var rng := RandomNumberGenerator.new()
	rng.seed = 11 if lights else 10
	var w := 1024
	var cell := 16
	var img := Image.create(w, w, false, Image.FORMAT_RGB8)
	img.fill(Color.BLACK if lights else Color(0.80, 0.82, 0.85))
	for cy in w / cell:
		for cx in w / cell:
			var x := cx * cell
			var y := cy * cell
			if lights:
				if rng.randf() < 0.14:
					var warm := rng.randf() < 0.75
					var col := (Color(1.0, 0.82, 0.55) if warm else Color(0.62, 0.82, 1.0)) * (0.45 + rng.randf() * 0.55)
					img.fill_rect(Rect2i(x + 5, y + 5, 2, 2), col)
					if rng.randf() < 0.3:
						img.fill_rect(Rect2i(x + 9, y + 6, 2, 2), col * 0.7)
			else:
				var g := 0.72 + rng.randf() * 0.2
				img.fill_rect(Rect2i(x, y, cell, cell), Color(g, g + 0.01, g + 0.03))
	if not lights:
		var seam := Color(0.42, 0.44, 0.47)
		for k in w / cell:
			img.fill_rect(Rect2i(k * cell, 0, 1, w), seam)
			img.fill_rect(Rect2i(0, k * cell, w, 1), seam)
		var seam_big := Color(0.28, 0.30, 0.33)
		for k in 8:
			img.fill_rect(Rect2i(k * 128, 0, 3, w), seam_big)
			img.fill_rect(Rect2i(0, k * 128, w, 3), seam_big)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _hw(albedo: Color, metal: float, rough: float, tex: ImageTexture, rep: Vector2, tex_gain: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = _sh
	m.set_shader_parameter("albedo", albedo)
	m.set_shader_parameter("metal", metal)
	m.set_shader_parameter("rough", rough)
	if tex != null:
		m.set_shader_parameter("panel_tex", tex)
		m.set_shader_parameter("panel_repeat", rep)
		m.set_shader_parameter("panel_gain", tex_gain)
	return m


## 自发光材质。add = 加性(叠在几何体上的窗带):同一份着色器代码换 render_mode
func _emit(col: Color, win_tex: ImageTexture, rep: Vector2, add: bool) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	if add:
		var sh := Shader.new()
		var code: String = (_sh as Shader).code
		var head := "render_mode unshaded, cull_disabled, fog_disabled;"
		if code.count(head) != 1:
			push_warning("orbit_yard: 硬件着色器的 render_mode 行变了,加性变体没换成")
		sh.code = code.replace(head, "render_mode unshaded, blend_add, cull_disabled, depth_draw_never, fog_disabled;")
		m.shader = sh
	else:
		m.shader = _sh
	m.set_shader_parameter("mode", 1.0)
	m.set_shader_parameter("emissive", col)
	if win_tex != null:
		m.set_shader_parameter("win_tex", win_tex)
		m.set_shader_parameter("win_repeat", rep)
		m.set_shader_parameter("win_gain", 1.0)
	return m


## 窗带贴图(移植 windowTex):rows × cols 格,按 fill 比例点亮;七成暖黄,三成冷蓝
static func _window_tex(w: int, h: int, rows: int, cols: int, fill: float, seed_v: int) -> ImageTexture:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color.BLACK)
	var cw := float(w) / float(cols)
	var ch := float(h) / float(rows)
	for r in rows:
		for c in cols:
			if rng.randf() > fill:
				continue
			var warm := rng.randf() < 0.7
			var k := 0.5 + rng.randf() * 0.5
			var col := Color(1.0, (190.0 + rng.randf() * 40.0) / 255.0, (120.0 + rng.randf() * 40.0) / 255.0) if warm \
					else Color(150.0 / 255.0, 210.0 / 255.0, 1.0)
			img.fill_rect(Rect2i(int(float(c) * cw + cw * 0.2), int(float(r) * ch + ch * 0.25),
					maxi(int(cw * 0.6), 1), maxi(int(ch * 0.5), 1)), col)
	return ImageTexture.create_from_image(img)


## 板材贴图(移植 panelTex):灰蓝底 + 340 块随机明度的板 + 8×8 板缝
static func _plate_tex() -> ImageTexture:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var w := 512
	var img := Image.create(w, w, false, Image.FORMAT_RGB8)
	img.fill(Color8(0x9a, 0xa1, 0xab))
	for i in 340:
		var g := int(120.0 + rng.randf() * 90.0)
		img.fill_rect(Rect2i(int(rng.randf() * w), int(rng.randf() * w), int(12.0 + rng.randf() * 80.0), int(8.0 + rng.randf() * 50.0)),
				Color8(g, g + 3, g + 8))
	var seam := Color8(30, 34, 40)
	for i in 9:
		img.fill_rect(Rect2i(int(float(i) * w / 8.0), 0, 2, w), seam)
		img.fill_rect(Rect2i(0, int(float(i) * w / 8.0), w, 2), seam)
	return ImageTexture.create_from_image(img)


## 太阳翼电池片(移植 M.panel 的贴图):浅灰框架,4×6 片从深蓝到藏青的电池片,带细栅线
static func _solar_tex() -> ImageTexture:
	var w := 256
	var h := 256
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color8(0xc8, 0xcc, 0xd2))
	var a := Color8(0x1d, 0x3a, 0x78)
	var b := Color8(0x0d, 0x1c, 0x3e)
	var line := Color(120.0 / 255.0, 150.0 / 255.0, 210.0 / 255.0)
	var cw := float(w) / 4.0
	var ch := float(h) / 6.0
	for j in 6:
		for i in 4:
			var x0 := int(float(i) * cw + 3.0)
			var y0 := int(float(j) * ch + 3.0)
			var ww := int(cw - 6.0)
			var hh := int(ch - 6.0)
			for y in hh:
				for x in ww:
					var t := (float(x) / float(ww) + float(y) / float(hh)) * 0.5
					img.set_pixel(x0 + x, y0 + y, a.lerp(b, t))
			for k in range(1, 4):
				var y := y0 + int(float(k) * ch / 24.0)
				for x in range(ww):
					img.set_pixel(x0 + x, y, img.get_pixel(x0 + x, y).lerp(line, 0.35))
	return ImageTexture.create_from_image(img)


## 散热板(移植 radT):白陶瓷板 + 每 4 像素一道流体回路肋线,每 64 像素一道竖筋
static func _radiator_tex() -> ImageTexture:
	var w := 256
	var h := 64
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color8(0xe8, 0xec, 0xf0))
	for y in range(0, h, 4):
		img.fill_rect(Rect2i(0, y, w, 1), Color8(120, 130, 145))
	for x in range(0, w, 64):
		img.fill_rect(Rect2i(x, 0, 2, h), Color8(90, 100, 115))
	return ImageTexture.create_from_image(img)


# ---------------------------------------------------------------- node helpers

## 一个"单位坐标系"的根节点:位置 = master_pos − origin,朝向 = basis,缩放 = 1 单位的米数。
## 子节点用单位坐标(1 单位 ≈ 63.71km)。
func _unit_node(name: String, master_pos: Vector3, basis: Basis) -> Node3D:
	var n := Node3D.new()
	n.name = name
	_root.add_child(n)
	_placed.append([n, master_pos, basis])
	return n


func _apply_origin(n: Node3D, master_pos: Vector3, basis: Basis) -> void:
	n.transform = Transform3D(basis.scaled(Vector3.ONE * Orb.UNIT), master_pos - _origin)


func _multimesh(mesh: Mesh, mat: Material, parent: Node3D, xfs: Array, extent: float = 800.0) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xfs.size()
	for i in xfs.size():
		mm.set_instance_transform(i, xfs[i])
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.custom_aabb = AABB(Vector3.ONE * -extent, Vector3.ONE * (extent * 2.0))
	parent.add_child(mi)
	return mi


# ---------------------------------------------------------------- geostationary ring

func _build_ring() -> void:
	var geo := _unit_node("GeoFrame", OrbitS.PLANET_C, Orb.geo_basis())
	_geo = geo
	# 环体:主环在 XY 平面的圆环网格,绕 X 转 90° 躺进赤道面
	var hoop := Kit._instance(Kit.torus_mesh(Orb.GEO, Orb.RING_TUBE, RING_SEG, RING_TUBE_SEGS), _mats[M_RING], geo)
	hoop.name = "RingHoop"
	hoop.rotation.x = PI / 2.0
	# 两侧的细轨(上下各 3.2 单位)
	for y in [-3.2, 3.2]:
		var rail := Kit._instance(Kit.torus_mesh(Orb.GEO, 0.45, RING_SEG, 6), _mats[M_DARK], geo)
		rail.rotation.x = PI / 2.0
		rail.position.y = y
	# 桁架斜撑(每 4 段一根,内外各一)与朝阳面的太阳翼
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	var n := RING_SEG / 4
	var struts: Array[Transform3D] = []
	for i in n:
		var a := float(i) / float(n) * TAU
		for k in 2:
			var off := 1.8 if k == 1 else -1.8
			struts.append(Transform3D(Basis.from_euler(Vector3(0.0, -a, 0.5 if k == 1 else -0.5), EULER_ORDER_XYZ).scaled_local(Vector3(0.22, 7.2, 0.22)),
					Vector3(cos(a) * (Orb.GEO + off), 0.0, sin(a) * (Orb.GEO + off))))
	_multimesh(box, _mats[M_DARK], geo, struts)
	var wings: Array[Transform3D] = []
	for i in n / 3:
		var a := (float(i) + 0.5) / float(n / 3) * TAU
		wings.append(Transform3D(Basis.from_euler(Vector3(0.0, -a, 0.0), EULER_ORDER_XYZ).scaled_local(Vector3(5.5, 0.08, 2.2)),
				Vector3(cos(a) * (Orb.GEO + 5.5), 0.6, sin(a) * (Orb.GEO + 5.5))))
	_multimesh(box, _mats[M_PANEL], geo, wings)
	_ring_boxes = struts + wings


# ---------------------------------------------------------------- hub stations

## 一座枢纽站(移植 hubKit):自旋居住轮(单独一层,会转)+ 固定轴杆(两端对接核)+ 追光太阳翼。
## 朝向:+X 径向向外,+Y 北极,+Z 环切线(轴杆沿环)。
func _hub_kits() -> Dictionary:
	var k := Kit.new()
	var wheel := Kit.new()
	var wings := Kit.new()
	var lights := Kit.new()
	var hp := PI / 2.0
	var v0 := Vector3.ZERO
	wheel.add_torus(M_WHITE, 16.0, 2.4, v0, v0, 120, 20)
	wheel.add_torus(M_WIN_ADD, 16.0, 2.44, v0, v0, 120, 6, Vector3(1.0, 1.0, 0.22))
	for s in 24:
		var a := float(s) / 24.0 * TAU
		# 轮缘上的 24 个吊舱环:贴在环面上,碰撞由环体自己管(每个环 28 节胶囊不值得)
		wheel.add_torus(M_DARK, 2.5, 0.16, Vector3(cos(a) * 16.0, sin(a) * 16.0, 0.0), Vector3(0.0, hp, a), 20, 6, Vector3.ONE, false)
	for s in 6:
		var a := float(s) / 6.0 * TAU
		var ca := cos(a)
		var sa := sin(a)
		wheel.add_beam(M_DARK, Vector3(ca * 3.2, sa * 3.2, 0.0), Vector3(ca * 13.8, sa * 13.8, 0.0), 0.7, 0.9)
		wheel.add_cyl(M_WHITE, 1.0, 1.0, 1.8, Vector3(ca * 9.0, sa * 9.0, 0.0), Vector3(0.0, 0.0, a + hp), 14)
	for i in 120:
		var a := _rng.randf() * TAU
		var b := _rng.randf() * TAU
		var r := 16.0 + cos(b) * 2.45
		wheel.add_box(M_DARK if _rng.randf() < 0.6 else M_METAL,
				Vector3(0.3 + _rng.randf() * 0.6, 0.15, 0.3 + _rng.randf() * 0.9),
				Vector3(cos(a) * r, sin(a) * r, sin(b) * 2.45), Vector3(0.0, 0.0, a), false)   # 环面上的小盒子
	k.add_cyl(M_WHITE, 3.0, 3.0, 26.0, v0, Vector3(hp, 0.0, 0.0), 24)
	for z in [-11.0, -6.0, 6.0, 11.0]:
		k.add_cyl(M_DARK, 3.25, 3.25, 0.6, Vector3(0.0, 0.0, z), Vector3(hp, 0.0, 0.0), 24)
	k.add_cyl(M_WIN, 3.05, 3.05, 1.2, Vector3(0.0, 0.0, 3.0), Vector3(hp, 0.0, 0.0), 24, true)
	k.add_torus(M_DARK, 9.0, 1.0, Vector3(0.0, 0.0, -8.0), v0, 64, 12)
	for s in [-1.0, 1.0]:
		k.add_cyl(M_DARK, 1.7, 2.3, 3.0, Vector3(0.0, 0.0, s * 14.5), Vector3(hp, 0.0, 0.0), 18)
		k.add_torus(M_GLOW, 1.8, 0.12, Vector3(0.0, 0.0, s * 16.1), v0, 28, 6)
		for i in 4:
			var a := float(i) / 4.0 * TAU + PI / 4.0
			var ca := cos(a)
			var sa := sin(a)
			k.add_beam(M_METAL, Vector3(ca * 3.0, sa * 3.0, s * 10.0), Vector3(ca * 7.0, sa * 7.0, s * 12.5), 0.25)
			k.add_cyl(M_WHITE, 0.9, 0.9, 3.2, Vector3(ca * 7.6, sa * 7.6, s * 13.0), Vector3(hp, 0.0, 0.0), 12)
			lights.add_sphere(M_NAV, 0.25, Vector3(ca * 7.6, sa * 7.6, s * 14.7), 6)
		k.add_beam(M_METAL, Vector3(0.0, s * 3.0, 0.0), Vector3(0.0, s * 25.0, 0.0), 0.4)
		for j in 3:
			var y: float = s * (9.0 + j * 5.2)
			wings.add_box(M_PANEL, Vector3(5.8, 4.9, 0.08), Vector3(-3.4, y, 0.0))
			wings.add_box(M_PANEL, Vector3(5.8, 4.9, 0.08), Vector3(3.4, y, 0.0))
		wings.add_box(M_DARK, Vector3(12.4, 0.18, 0.18), Vector3(0.0, s * 16.3, 0.0))
		for j in 3:
			k.add_box(M_RAD, Vector3(3.3, 0.06, 6.0), Vector3(s * (5.0 + j * 3.6), 0.0, -8.0))
	for i in 70:
		var a := _rng.randf() * TAU
		var z := (_rng.randf() - 0.5) * 22.0
		k.add_box(M_DARK if _rng.randf() < 0.5 else M_METAL, Vector3(0.2, 0.3 + _rng.randf() * 0.5, 0.4 + _rng.randf() * 1.6),
				Vector3(cos(a) * 3.05, sin(a) * 3.05, z), Vector3(0.0, 0.0, a), false)   # 轴杆上的小盒子
	return { "body": k.bake(_mats) + lights.bake(_mats), "wheel": wheel.bake(_mats), "wings": wings.bake(_mats),
			"s_body": k.solids(_decor), "s_wheel": wheel.solids(_decor), "s_wings": wings.solids(_decor) }


func _build_hubs() -> void:
	var kits := _hub_kits()
	_hub_solids = kits
	for i in Orb.HUB_COUNT:
		var hub := _unit_node("Hub%d" % i, Orb.hub_master(i), Orb.hub_basis_master(i))
		_hub_roots.append(hub)
		Kit.spawn(kits["body"], hub)
		var wheel := Node3D.new()
		wheel.name = "Wheel"
		hub.add_child(wheel)
		Kit.spawn(kits["wheel"], wheel)
		var wings := Node3D.new()
		wings.name = "Wings"
		hub.add_child(wings)
		Kit.spawn(kits["wings"], wings)
		_wheels.append(wheel)
		_wings.append(wings)


# ---------------------------------------------------------------- space elevators

## 电梯桁架的一跨(移植 trussBayKit):缆索在半径 1.25 的三角形顶点上,一圈子桁架 + 一根斜撑
func _truss_bay() -> Array[Dictionary]:
	var k := Kit.new()
	for c in 3:
		var a0 := float(c) / 3.0 * TAU
		var a1 := float((c + 1) % 3) / 3.0 * TAU
		var pa := Vector3(cos(a0) * 1.25, 0.0, sin(a0) * 1.25)
		var pb := Vector3(cos(a1) * 1.25, 0.0, sin(a1) * 1.25)
		k.add_beam(M_DARK, pa, pb, 0.07, 0.12)
		k.add_beam(M_METAL, Vector3(pa.x, 0.08, pa.z), Vector3(pb.x, BAY - 0.08, pb.z), 0.035)
		k.add_cyl(M_DARK, 0.17, 0.17, 0.3, pa, Vector3.ZERO, 8)
	_bay_solids = k.solids(_decor)
	return k.bake(_mats)


## 途中站(移植 waystationKit):中轴筒 + 带窗带的居住环 + 6 根辐条 + 两侧太阳翼
func _waystation() -> Array[Dictionary]:
	var k := Kit.new()
	var lights := Kit.new()
	var hp := PI / 2.0
	var v0 := Vector3.ZERO
	k.add_cyl(M_WHITE, 2.2, 2.2, 3.4, v0, v0, 24)
	k.add_cyl(M_WIN, 2.25, 2.25, 0.5, Vector3(0.0, 0.6, 0.0), v0, 24, true)
	k.add_cyl(M_DARK, 1.6, 2.2, 1.0, Vector3(0.0, 2.2, 0.0), v0, 24)
	k.add_cyl(M_DARK, 2.2, 1.6, 1.0, Vector3(0.0, -2.2, 0.0), v0, 24)
	k.add_torus(M_WHITE, 6.2, 0.75, v0, Vector3(hp, 0.0, 0.0), 64, 14)
	k.add_torus(M_WIN_ADD, 6.2, 0.77, v0, Vector3(hp, 0.0, 0.0), 64, 6, Vector3(1.0, 1.0, 0.25))
	for i in 6:
		var a := float(i) / 6.0 * TAU
		var ca := cos(a)
		var sa := sin(a)
		k.add_beam(M_DARK, Vector3(ca * 2.2, 0.0, sa * 2.2), Vector3(ca * 5.5, 0.0, sa * 5.5), 0.32)
		k.add_box(M_DARK, Vector3(0.5, 1.9, 0.9), Vector3(ca * 6.2, 0.0, sa * 6.2), Vector3(0.0, -a, 0.0))
		lights.add_sphere(M_NAV, 0.12, Vector3(ca * 7.05, 0.0, sa * 7.05), 6)
	for s in [-1.0, 1.0]:
		k.add_beam(M_METAL, Vector3(s * 6.9, 0.0, 0.0), Vector3(s * 15.0, 0.0, 0.0), 0.18)
		for j in 4:
			k.add_box(M_PANEL, Vector3(1.75, 0.05, 3.4), Vector3(s * (8.2 + j * 1.9), 0.0, 0.0))
	for i in 40:
		var a := _rng.randf() * TAU
		var y := (_rng.randf() - 0.5) * 3.0
		k.add_box(M_DARK if _rng.randf() < 0.5 else M_METAL, Vector3(0.15, 0.2 + _rng.randf() * 0.5, 0.2 + _rng.randf() * 0.5),
				Vector3(cos(a) * 2.25, y, sin(a) * 2.25), Vector3(0.0, -a, 0.0), false)   # 中轴筒上的小盒子
	_way_solids = k.solids(_decor)
	return k.bake(_mats) + lights.bake(_mats)


func _build_elevators() -> void:
	var bay := _truss_bay()
	var way := _waystation()
	var span: float = Orb.TOP - Orb.R
	var hp := PI / 2.0
	for e in Orb.ELEV_COUNT:
		var root := _unit_node("Elevator%d" % e, Orb.elevator_master(e), Orb.geo_basis() * Orb.elevator_basis_geo(e))
		_elev_roots.append(root)
		var anchor := Kit.new()
		# 三股缆索(半径 1.25 的圆上)+ 地面锚:车削尖塔、四圈灯环、六根斜撑
		for c in 3:
			var a := float(c) / 3.0 * TAU
			anchor.add_cyl(M_TETHER, 0.1, 0.1, span, Vector3(cos(a) * 1.25, span * 0.5, sin(a) * 1.25), Vector3.ZERO, 8, true)
		var profile := PackedVector2Array([Vector2(0.0, 0.0), Vector2(7.5, 0.0), Vector2(7.2, 0.8), Vector2(5.2, 1.0),
				Vector2(4.8, 2.2), Vector2(3.0, 2.6), Vector2(2.0, 6.0), Vector2(1.4, 11.0), Vector2(1.6, 11.6), Vector2(0.0, 11.8)])
		anchor.add_lathe(M_HULL, profile, Vector3(0.0, -0.2, 0.0), 24)
		for ring in [[1.0, 5.25, M_WARM], [2.4, 3.1, M_WARM], [6.0, 2.05, M_GLOW], [9.5, 1.55, M_GLOW]]:
			anchor.add_torus(ring[2], ring[1], 0.07, Vector3(0.0, ring[0], 0.0), Vector3(hp, 0.0, 0.0), 48, 4)
		for i in 6:
			var a := float(i) / 6.0 * TAU
			anchor.add_box(M_DARK, Vector3(0.5, 9.0, 0.5), Vector3(cos(a) * 2.6, 4.5, sin(a) * 2.6),
					Vector3(sin(a) * 0.18, 0.0, -cos(a) * 0.18))
		# 配重:一颗抓来的小行星
		anchor.add_sphere(M_TETHER, 9.0, Vector3(0.0, span + 6.0, 0.0), 20)
		Kit.spawn(anchor.bake(_mats), root)
		if e == 0:
			# 电梯的实体:锚定塔那套 + 中间的磁轨筒 + 每一跨桁架 + 途中站,全在缆索坐标系里
			_elev_solids = anchor.solids(_decor)
			_elev_solids.append_array(OrbitSolids.rod_chain(0.07 * Orb.UNIT, span * Orb.UNIT,
					Transform3D(Basis.IDENTITY, Vector3(0.0, span * Orb.UNIT * 0.5, 0.0))))
			var y := 14.0
			while y < span - 4.0:
				_elev_solids.append_array(OrbitSolids.xform(_bay_solids, Transform3D(Basis.IDENTITY, Vector3(0.0, y * Orb.UNIT, 0.0))))
				y += BAY
			for f in [0.33, 0.66]:
				var st := Transform3D(Basis.from_euler(Vector3(0.0, e * 0.7, 0.0), EULER_ORDER_YXZ), Vector3(0.0, (Orb.GEO - Orb.R) * f, 0.0))
				_elev_solids.append_array(OrbitSolids.xform(_way_solids, OrbitSolids.rigid_to_metres(st)))
		# 磁轨:奔跑的光脉冲(实体筒 + 一根 1 像素的引导线,远处也读得出一条发亮的丝)
		var rail := CylinderMesh.new()
		rail.top_radius = 0.07
		rail.bottom_radius = 0.07
		rail.height = span
		rail.radial_segments = 6
		rail.cap_top = false
		rail.cap_bottom = false
		var rail_mi := MeshInstance3D.new()
		rail_mi.mesh = rail
		rail_mi.material_override = _rail_mat
		rail_mi.position = Vector3(0.0, span * 0.5, 0.0)
		rail_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(rail_mi)
		var line := ArrayMesh.new()
		var larrays := []
		larrays.resize(Mesh.ARRAY_MAX)
		larrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(0.0, 0.0, 0.0), Vector3(0.0, span, 0.0)])
		line.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, larrays)
		var line_mi := MeshInstance3D.new()
		line_mi.mesh = line
		line_mi.material_override = _rail_mat
		line_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		line_mi.custom_aabb = AABB(Vector3(-1.0, 0.0, -1.0), Vector3(2.0, span, 2.0))
		root.add_child(line_mi)
		# 桁架:每 4 单位一跨
		var bays: Array[Transform3D] = []
		var y := 14.0
		while y < span - 4.0:
			bays.append(Transform3D(Basis.IDENTITY, Vector3(0.0, y, 0.0)))
			y += BAY
		for part in bay:
			_multimesh(part["mesh"], part["mat"], root, bays, 800.0)
		# 途中站:全程 1/3 和 2/3 处
		for f in [0.33, 0.66]:
			var st := Node3D.new()
			st.position = Vector3(0.0, (Orb.GEO - Orb.R) * f, 0.0)
			st.rotation.y = e * 0.7
			root.add_child(st)
			Kit.spawn(way, st)


# ---------------------------------------------------------------- deep-space observatory

## 深空观测环(移植 earth.js 的 observatory):外环 + 金环 + 6 根辐条 + 口径 14 单位的碟形天线 + 两侧太阳翼
func _build_observatory() -> void:
	var k := Kit.new()
	var lights := Kit.new()
	var hp := PI / 2.0
	k.add_torus(M_RING, 26.0, 1.6, Vector3.ZERO, Vector3.ZERO, 128, 12)
	k.add_torus(M_GOLD, 19.0, 0.5, Vector3.ZERO, Vector3.ZERO, 96, 8)
	for i in 6:
		k.add_box(M_DARK, Vector3(0.6, 50.0, 0.6), Vector3.ZERO, Vector3(0.0, 0.0, float(i) * PI / 6.0))
	# 碟形天线:球冠剖面车削成一个碗(缘在 y=0、底在 y=-3.6,开口朝 +Y),绕 X 转 90° 后开口朝 +Z 对着馈源
	var dish := PackedVector2Array()
	for i in 13:
		var t := 0.75 * (1.0 - float(i) / 12.0)
		dish.append(Vector2(14.0 * sin(t), -14.0 * (cos(t) - cos(0.75))))
	k.add_lathe(M_WHITE, dish, Vector3(0.0, 0.0, 6.0), 48, Vector3(hp, 0.0, 0.0), true, true)
	k.add_cyl(M_DARK, 0.3, 0.3, 14.0, Vector3(0.0, 0.0, 4.0), Vector3(hp, 0.0, 0.0), 8)
	k.add_cyl(M_HULL, 4.0, 4.0, 12.0, Vector3(0.0, 0.0, -4.0), Vector3(hp, 0.0, 0.0), 24)
	for s in [-1.0, 1.0]:
		k.add_box(M_PANEL, Vector3(60.0, 0.3, 10.0), Vector3(0.0, s * 30.0, -4.0), Vector3(0.0, 0.0, hp))
	lights.add_sphere(M_WARM, 0.8, Vector3(0.0, 27.6, 0.0), 10)
	_obs = _unit_node("Observatory", Orb.geo_to_master(Orb.geo_dir(deg_to_rad(30.0), deg_to_rad(120.0)) * OBS_UNITS),
			Orb.geo_basis() * Basis.from_euler(Vector3(0.0, deg_to_rad(-40.0), 0.0), EULER_ORDER_XYZ))
	_obs_spin = Node3D.new()
	_obs.add_child(_obs_spin)
	_obs_solids = k.solids(_decor)
	Kit.spawn(k.bake(_mats) + lights.bake(_mats), _obs_spin)


# ---------------------------------------------------------------- satellites + real spacecraft

## 卫星群:远处是着色器里的亮点(每个实例一张正对镜头的小方块,轨道在顶点着色器里算,见
## shaders/space_satellites.gdshader);离玩家近的换成真模型 + 碰撞体(见"实体"一节)。两边的轨道公式是同一套。
func _build_satellites() -> void:
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = quad
	mm.instance_count = SAT_COUNT
	for i in SAT_COUNT:
		# (轨道半径, 相位, 倾角, 升交点);半径平方分布 → 多数挤在近地,少数很高
		var r := 103.0 + pow(_rng.randf(), 2.0) * 60.0
		var phase := _rng.randf() * 6.28
		var inc := (_rng.randf() - 0.5) * 2.2
		var node := _rng.randf() * 6.28
		mm.set_instance_transform(i, Transform3D.IDENTITY)
		mm.set_instance_custom_data(i, Color(r, phase, inc, node))
		_sat_params.append([r, phase, inc, node])
	_sat_mat.set_shader_parameter("omega_100", OrbitSolids.orbit_omega(100.0 * Orb.UNIT))
	_sat_mat.set_shader_parameter("near0", SAT_MODEL_R * 0.9)
	_sat_mat.set_shader_parameter("near1", SAT_MODEL_R * 1.25)
	var mi := MultiMeshInstance3D.new()
	mi.name = "Satellites"
	mi.multimesh = mm
	mi.material_override = _sat_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.custom_aabb = AABB(Vector3.ONE * -200.0, Vector3.ONE * 400.0)
	_geo.add_child(mi)
	_sat_mi = mi
	# 近处的卫星:真模型的多实例网格,画出来几个由离玩家近的卫星数决定
	var kit := _sat_kit()
	_sat_solids = kit.solids(_decor)
	_sat_model_mm = MultiMesh.new()
	_sat_model_mm.transform_format = MultiMesh.TRANSFORM_3D
	_sat_model_mm.mesh = kit.bake_mesh(_mats)
	_sat_model_mm.instance_count = SAT_MODEL_N
	_sat_model_mm.visible_instance_count = 0
	var smi := MultiMeshInstance3D.new()
	smi.name = "SatModels"
	smi.multimesh = _sat_model_mm
	smi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	smi.custom_aabb = AABB(Vector3.ONE * -200.0, Vector3.ONE * 400.0)
	_geo.add_child(smi)


## 一颗通讯卫星(单位坐标):金色隔热层的本体、对地仪器舱、两片太阳翼、朝天的碟形天线。
## 跨度约 20km —— 在这个世界里 ISS 有 350km 长,这是与它同一比例尺的"小东西"。
## 约定:+Z 沿轨道前进方向,+Y 背向地球,+X 展开太阳翼。
func _sat_kit() -> Kit:
	var km := 1000.0 / Orb.UNIT          # UNIT 是米:1km = 1000 / UNIT 个单位(曾经写成 1 / UNIT,整颗卫星小了一千倍)
	var k := Kit.new()
	k.add_box(M_GOLD, Vector3(2.4, 2.4, 3.6) * km, Vector3.ZERO)
	k.add_box(M_DARK, Vector3(1.2, 1.2, 1.2) * km, Vector3(0.0, -1.8, 0.0) * km)
	k.add_beam(M_METAL, Vector3(-1.2, 0.0, 0.0) * km, Vector3(-3.3, 0.0, 0.0) * km, 0.18 * km)
	k.add_beam(M_METAL, Vector3(1.2, 0.0, 0.0) * km, Vector3(3.3, 0.0, 0.0) * km, 0.18 * km)
	for s in [-1.0, 1.0]:
		k.add_box(M_PANEL, Vector3(7.0, 0.08, 3.0) * km, Vector3(s * 6.8, 0.0, 0.0) * km)
	k.add_beam(M_METAL, Vector3(0.0, 1.2, 0.6) * km, Vector3(0.0, 2.4, 0.6) * km, 0.12 * km)
	k.add_cyl(M_WHITE, 1.4 * km, 1.4 * km, 0.14 * km, Vector3(0.0, 2.5, 0.6) * km, Vector3.ZERO, 16)
	return k


## 真实航天器:NASA 的 ISS / 哈勃(资产已按"最长边 = 1 单位"归一化),各自一个多实例网格
func _build_birds() -> void:
	_mm_iss = _bird_mm(load("res://assets/models/iss.obj"), 1 + (BIRD_COUNT - 1) / 3, _geo, "BirdsISS")
	_mm_hub = _bird_mm(load("res://assets/models/hubble.obj"), BIRD_COUNT - 1 - (BIRD_COUNT - 1) / 3, _geo, "BirdsHubble")
	for i in BIRD_COUNT:
		_birds.append({
			"iss": i % 3 == 0, "r": 112.0 + _rng.randf() * 45.0, "inc": (_rng.randf() - 0.5) * 1.6,
			"node": _rng.randf() * 6.28, "ph": _rng.randf() * 6.28,
		})
		_bird_bodies.append(RID())


func _bird_mm(mesh: Mesh, count: int, parent: Node3D, name: String) -> MultiMesh:
	if mesh == null or count <= 0:
		push_warning("orbit_yard: 航天器模型 %s 没导入(assets/models/*.obj 需要先 --import)" % name)
		return null
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = count
	var mi := MultiMeshInstance3D.new()
	mi.name = name
	mi.multimesh = mm
	mi.material_override = _mats[M_CRAFT]
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.custom_aabb = AABB(Vector3.ONE * -200.0, Vector3.ONE * 400.0)
	parent.add_child(mi)
	return mm


## 航天器的开普勒角速度:离地心 7000~10000km,约 6~7.5km/s(参考里是 0.05rad/s ≈ 400km/s,根本追不上)
func _bird_omega(b: Dictionary) -> float:
	return OrbitSolids.orbit_omega(float(b["r"]) * Orb.UNIT)


## 第 i 个航天器此刻在 GeoFrame 里的位姿(单位;含 5.5 / 2.4 的缩放)—— 画面和碰撞体共用同一个
func _bird_pose(b: Dictionary) -> Transform3D:
	var a: float = b["ph"] + _t * _bird_omega(b)
	var p := Vector3(cos(a) * b["r"], 0.0, sin(a) * b["r"]).rotated(Vector3.RIGHT, b["inc"]).rotated(Vector3.UP, b["node"])
	# 参考的欧拉角是 three.js 顺序 XYZ,坐标也要从参考系换到本地理系
	var rot: Basis = _C * Basis.from_euler(Vector3(b["inc"], -a + b["node"], 0.3), EULER_ORDER_XYZ) * _C.inverse()
	return Transform3D(rot.scaled(Vector3.ONE * (5.5 if b["iss"] else 2.4)), Vector3(-p.z, p.y, p.x))


## 第 i 个航天器此刻的 master 位置(排查 / 截图取景用)
func bird_master(i: int) -> Vector3:
	return _geo_master(_bird_pose(_birds[i]).origin)


## 第 i 颗卫星此刻的 master 位置(排查 / 截图取景用)
func sat_master(i: int) -> Vector3:
	return _geo_master(_sat_pose(i).origin)


## GeoFrame 里的单位坐标 → master 世界坐标(不走节点:截图 / 冒烟里可能节点还没摆好)
func _geo_master(p_unit: Vector3) -> Vector3:
	return OrbitS.PLANET_C + Orb.geo_basis() * (p_unit * Orb.UNIT)


## 设施的 master 位置一览(排查 / 截图取景用):枢纽 / 电梯途中站 / 观测环 / 电梯顶端
func debug_points() -> Dictionary:
	var out := {}
	var q := Orb.geo_basis()
	for i in Orb.HUB_COUNT:
		out["hub%d" % i] = Orb.hub_master(i)
	for k in Orb.ELEV_COUNT:
		var up: Vector3 = q * Orb.elevator_geo(k)
		for f in [0.33, 0.66]:
			out["way%d_%d" % [k, int(f * 100.0)]] = Orb.elevator_master(k) + up * ((Orb.GEO - Orb.R) * f * Orb.UNIT)
		out["top%d" % k] = Orb.elevator_master(k) + up * ((Orb.TOP - Orb.R) * Orb.UNIT)
	out["obs"] = Orb.geo_to_master(Orb.geo_dir(deg_to_rad(30.0), deg_to_rad(120.0)) * OBS_UNITS)
	return out


func _update_birds() -> void:
	var slot := {"iss": 0, "hub": 0}
	for b in _birds:
		var mm: MultiMesh = _mm_iss if b["iss"] else _mm_hub
		var key := "iss" if b["iss"] else "hub"
		if mm != null:
			mm.set_instance_transform(slot[key], _bird_pose(b))
		slot[key] += 1


# ---------------------------------------------------------------- 实体(碰撞体)

## 环 / 枢纽 / 电梯 / 观测环各建刚体;卫星的碰撞体是一个小池子,航天器的要等网格体素化完(分帧)
func _build_solids() -> void:
	var t0 := Time.get_ticks_msec()
	_field = SolidField.new()
	_field.setup(get_viewport().world_3d.space)
	var u := Orb.UNIT
	# 同步轨道环(原点 = 地心,与 GeoFrame 同):环体和两侧细轨各一圈胶囊,斜撑 / 太阳翼是盒
	# 已知限制:环体的碰撞面是外接圆(胶囊链),可见截面是正十边形 —— 贴着板面正中飞会悬空 4.7km,棱线处才是贴着的。
	# 试过按可见面板铺薄板(分支 wip/space-facet-colliders):板放得准,但 Jolt 对"几十公里长的薄板 vs 十几米的盒子"
	# 的形状扫掠会成片漏检(穿进壳里 20m 也不报),所以退回了胶囊链。要做面板碰撞得自己写一道盒子扫掠兜底(OBB–OBB)
	var flat := Transform3D(Basis(Vector3.RIGHT, PI / 2.0), Vector3.ZERO)      # 与画面节点同一个 rotation.x = 90°
	var ring: Array = []
	ring.append_array(OrbitSolids.torus_chain(Orb.GEO * u, Orb.RING_TUBE * u, flat))
	for y in [-3.2, 3.2]:
		ring.append_array(OrbitSolids.torus_chain(Orb.GEO * u, 0.45 * u, Transform3D(flat.basis, Vector3(0.0, y * u, 0.0)),
				OrbitSolids.SAG_COARSE))
	for xf in _ring_boxes:
		ring.append(OrbitSolids.prim_box(OrbitSolids.to_metres(xf)))
	_add_static("Ring", _geo, ring)
	for i in Orb.HUB_COUNT:
		_add_static("Hub%d" % i, _hub_roots[i], _hub_solids["s_body"])
		_hub_wheel_bodies.append(_field.add_body("Hub%d.wheel" % i, _hub_solids["s_wheel"], true))
		_hub_wing_bodies.append(_field.add_body("Hub%d.wings" % i, _hub_solids["s_wings"], true))
	for e in Orb.ELEV_COUNT:
		_add_static("Elevator%d" % e, _elev_roots[e], _elev_solids)
	_obs_body = _field.add_body("Observatory", _obs_solids, true)
	for k in SAT_SOLID_N:
		_sat_pool.append(_field.add_body("Satellite", _sat_solids, true))
		_sat_pool_on.append(false)
	_vox_queue("iss", load("res://assets/models/iss.obj"), 5.5)
	_vox_queue("hub", load("res://assets/models/hubble.obj"), 2.4)
	print("ORBIT SOLIDS: %d bodies, %d shapes, %d ms" % [_field.body_count(), _field.shape_count(), Time.get_ticks_msec() - t0])


func _add_static(body_name: String, node: Node3D, solids: Array) -> void:
	_static_units.append({"body": _field.add_body(body_name, solids), "node": node})


## 航天器的网格 → 体素长方体。每个面一个任务,分帧扫(VOXEL_TRIS 个三角形 / 物理帧)
func _vox_queue(key: String, mesh: Mesh, model_units: float) -> void:
	if mesh == null:
		push_warning("orbit_yard: 航天器模型 %s 没导入,它不会有碰撞体" % key)
		return
	for si in mesh.get_surface_count():
		var arrays: Array = (mesh as ArrayMesh).surface_get_arrays(si)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		if idx.is_empty():
			idx = PackedInt32Array()
			idx.resize(verts.size())
			for i in verts.size():
				idx[i] = i
		_vox_jobs.append({
			"key": key, "k": model_units * Orb.UNIT,
			"job": OrbitSolids.voxel_begin(verts, idx, VOXEL_CELLS, mesh.get_aabb()),
			"solids": [],
		})
	_vox_solids[key] = []


func _run_voxel_jobs() -> void:
	if _vox_jobs.is_empty():
		return
	var job: Dictionary = _vox_jobs[0]
	if OrbitSolids.voxel_step(job["job"], VOXEL_TRIS):
		var key: String = job["key"]
		(_vox_solids[key] as Array).append_array(OrbitSolids.voxel_finish(job["job"], float(job["k"])))
		_vox_jobs.remove_at(0)
		if _vox_jobs.is_empty():
			_build_bird_bodies()


## 两种航天器的体素都扫完了:每个航天器一个运动学体(同一种共用形状)
func _build_bird_bodies() -> void:
	for i in _birds.size():
		var solids: Array = _vox_solids["iss" if _birds[i]["iss"] else "hub"]
		if solids.is_empty():
			_bird_bodies[i] = RID()
			continue
		_bird_bodies[i] = _field.add_body("ISS" if _birds[i]["iss"] else "Hubble", solids, true)
		if _shown:
			_field.set_active(_bird_bodies[i], true)      # 体素化是在设施已经画出来之后才做完的
	print("ORBIT SOLIDS: birds voxelized  iss=%d boxes  hubble=%d boxes" % [(_vox_solids["iss"] as Array).size(), (_vox_solids["hub"] as Array).size()])


## 设施根(单位节点)+ 可选的子节点 → 碰撞体刚体在场景里的位姿(米,不带缩放)
func _unit_tf(root: Node3D, child: Node3D = null) -> Transform3D:
	var rb := root.global_transform
	if child == null:
		return Transform3D(rb.basis.orthonormalized(), rb.origin)
	return Transform3D(rb.basis.orthonormalized() * child.transform.basis.orthonormalized(),
			rb.origin + rb.basis * child.position)


func _physics_process(delta: float) -> void:
	_run_voxel_jobs()
	if _field == null:
		return
	var show := _root.visible
	if show != _shown:
		_shown = show
		for b in _static_units:
			_field.set_active(b["body"], show)
		for bodies in [_hub_wheel_bodies, _hub_wing_bodies]:
			for body in bodies:
				_field.set_active(body, show)
		_field.set_active(_obs_body, show)
		_solid_origin = Vector3.INF          # 进场时全部按当前节点重摆一遍
	if not show:
		return
	_tick += 1
	if _player == null or not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player") as Node3D
	# 静止的设施:原点一变(浮动原点 rebase)就跟着节点重摆
	var origin: Vector3 = OriginRigS.instance.origin_offset if OriginRigS.instance != null else Vector3.ZERO
	if origin != _solid_origin:
		_solid_origin = origin
		for b in _static_units:
			_field.place(b["body"], _unit_tf(b["node"]))
	# 会动的部件:碰撞体 = 画面节点的位姿
	# 居住轮绕自己的 +Z 自转(角速度 = 轮缘 1g);太阳翼一步一步地追光,慢到可以当静止
	for i in _hub_roots.size():
		var wtf := _unit_tf(_hub_roots[i], _wheels[i])
		_field.move(_hub_wheel_bodies[i], wtf, Vector3.ZERO, wtf.basis.z * _wheel_omega)
		_field.move(_hub_wing_bodies[i], _unit_tf(_hub_roots[i], _wings[i]))
	var otf := _unit_tf(_obs, _obs_spin)
	_field.move(_obs_body, otf, Vector3.ZERO, otf.basis.z * OBS_OMEGA)
	# 近处的卫星:碰撞体摆在真模型实例的位姿上(GeoFrame 的旋转 × 实例朝向)
	var gb := _geo.global_transform
	var rot := gb.basis.orthonormalized()
	var n := _sat_near.size()
	for k in SAT_SOLID_N:
		if k < n:
			if not _sat_pool_on[k]:
				_field.set_active(_sat_pool[k], true)
				_sat_pool_on[k] = true
			var it: Transform3D = _sat_poses[k]       # 不从 MultiMesh 读回:无头渲染器里读回来是单位矩阵
			_field.move(_sat_pool[k], Transform3D(rot * it.basis, gb * it.origin), rot * _sat_vel(int(_sat_near[k])))
		elif _sat_pool_on[k]:
			_field.set_active(_sat_pool[k], false)
			_sat_pool_on[k] = false
	# 航天器
	for i in _birds.size():
		var body: RID = _bird_bodies[i]
		if body.is_valid():
			var it := _bird_pose(_birds[i])
			_field.move(body, Transform3D(rot * it.basis.orthonormalized(), gb * it.origin), rot * _bird_vel(_birds[i]))


## 卫星的开普勒角速度(轨道半径单位 → 米)
func _sat_omega(r: float) -> float:
	return OrbitSolids.orbit_omega(r * Orb.UNIT)


## 第 i 颗卫星此刻在 GeoFrame 里的位姿(单位):+Z 沿轨道前进方向,+Y 背向地球(对地仪器朝下)
func _sat_pose(i: int) -> Transform3D:
	var p: Array = _sat_params[i]
	var a: float = p[1] + _t * _sat_omega(p[0])
	var y := OrbitSolids.orbit_pos(p[0], a, p[2], p[3]).normalized()
	var z := OrbitSolids.orbit_tangent(p[0], a, p[2], p[3]).normalized()
	return Transform3D(Basis(y.cross(z).normalized(), y, z), y * float(p[0]))


## 第 i 颗卫星此刻的速度(GeoFrame 单位坐标 / 秒):沿轨道切线,大小 = 角速度 × 半径
func _sat_vel(i: int) -> Vector3:
	var p: Array = _sat_params[i]
	var a: float = p[1] + _t * _sat_omega(p[0])
	return OrbitSolids.orbit_tangent(p[0], a, p[2], p[3]).normalized() * (_sat_omega(p[0]) * float(p[0]))


## 航天器此刻的速度(GeoFrame 单位坐标 / 秒)
func _bird_vel(b: Dictionary) -> Vector3:
	var a: float = b["ph"] + _t * _bird_omega(b)
	var v := Vector3(-sin(a), 0.0, cos(a)).rotated(Vector3.RIGHT, b["inc"]).rotated(Vector3.UP, b["node"]) * (_bird_omega(b) * float(b["r"]))
	return Vector3(-v.z, v.y, v.x)


## 每 0.1s 重新挑一次离玩家近的卫星(1000 颗各算一次轨道位置,不贵但也不必每帧做)
func _scan_satellites() -> void:
	if _player == null or not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player") as Node3D
	if _player == null:
		return
	var pts := PackedVector3Array()
	pts.resize(SAT_COUNT)
	for i in SAT_COUNT:
		var p: Array = _sat_params[i]
		pts[i] = OrbitSolids.orbit_pos(p[0], p[1] + _t * _sat_omega(p[0]), p[2], p[3])
	_sat_near = OrbitSolids.nearest(pts, _geo.to_local(_player.global_position), SAT_MODEL_N, SAT_MODEL_R)
	_sat_poses.resize(_sat_near.size())


func _update_sat_models() -> void:
	if _sat_model_mm == null:
		return
	if _t >= _sat_scan_at:
		_scan_satellites()
		_sat_scan_at = _t + 0.1
	_sat_model_mm.visible_instance_count = _sat_near.size()
	for k in _sat_near.size():
		var pose := _sat_pose(_sat_near[k])
		_sat_poses[k] = pose
		_sat_model_mm.set_instance_transform(k, pose)


## 玩家这一步的位移交给碰撞体裁决(由 flight_controller 在 _integrate_forces 里调用)。
## 设施没在画(离地 55km 以下)或 KL_SOLIDS=0 时返回空字典 = 不拦。
## 只对设施生效:敌机 / 靶机 / 地形不在这个判定里(撞它们算不算坠毁是另一件事)
func resolve_player(from: Transform3D, motion: Vector3, vel: Vector3, player: RID) -> Dictionary:
	if _field == null or not _shown:
		return {}
	return _field.resolve(from, motion, vel, player)


## 碰撞体一览(冒烟 / 排查用)
func solid_stats() -> Dictionary:
	var out := {"enabled": _field != null, "shown": _shown, "bodies": 0, "shapes": 0,
			"sat_models": _sat_near.size(), "vox_jobs": _vox_jobs.size(),
			"iss_boxes": (_vox_solids.get("iss", []) as Array).size(), "hubble_boxes": (_vox_solids.get("hub", []) as Array).size()}
	if _field != null:
		out["bodies"] = _field.body_count()
		out["shapes"] = _field.shape_count()
	return out


## 第 i 个航天器的碰撞体刚体(没有 = 无效 RID)
func bird_body(i: int) -> RID:
	return _bird_bodies[i]


## 第 i 颗近处卫星的碰撞体刚体(没有 = 无效 RID)
func sat_body(k: int) -> RID:
	return _sat_pool[k]


func wheel_body(i: int) -> RID:
	return _hub_wheel_bodies[i]


func wing_body(i: int) -> RID:
	return _hub_wing_bodies[i]


func ring_body() -> RID:
	return _static_units[0]["body"]


# ---------------------------------------------------------------- per-frame

## 由 space_rig 每帧调用:太阳方向 / 光色 / 地心(节点坐标)/ 原点偏移 / 离地高度 / 帧间隔
func set_state(sun_dir: Vector3, sun_col: Color, earth_c: Vector3, origin: Vector3, alt: float, d: float) -> void:
	var show := alt >= SHOW_ALT
	if _root.visible != show:
		_root.visible = show
	if not show:
		return
	_t += d
	if _time_pin >= 0.0:
		_t = _time_pin   # KL_TIME:钉住时钟,截图可复现
	if origin != _origin:
		_origin = origin
		for p in _placed:
			_apply_origin(p[0], p[1], p[2])
	for m in _mats:
		m.set_shader_parameter("sun_dir", sun_dir)
		m.set_shader_parameter("sun_col", sun_col)
		m.set_shader_parameter("planet_center", earth_c)
	_sat_mat.set_shader_parameter("sun_dir", sun_dir)
	_sat_mat.set_shader_parameter("planet_center", earth_c)
	_sat_mat.set_shader_parameter("time", _t)
	var vp := get_viewport().get_visible_rect().size
	_sat_mat.set_shader_parameter("pxr", clampf(vp.y / 1080.0, 0.5, 2.0) if vp.y > 0.0 else 1.0)
	_rail_mat.set_shader_parameter("time", _t)
	# 居住轮自转(轮缘 1 个 g,约 35 分钟一圈);太阳翼一步一步地追光(停 — 缓动 — 停),
	# 翼面上的光泽因此会扫过去。碰撞体每个物理帧按这些节点的位姿摆,所以转得慢不只是好看:
	# 轮缘速度与同步轨道速度同量级,才可能跟在轮辐后面从两根辐条之间穿过去。
	for k in _wheels.size():
		_wheels[k].rotation.z = _t * _wheel_omega + float(k)
		var u := _t / WING_PERIOD + float(k) * 0.37
		var step := floorf(u)
		var f := u - step
		_wings[k].rotation.y = (step + f * f * (3.0 - 2.0 * f)) * 0.6 + float(k)
	_obs_spin.rotation.z = _t * OBS_OMEGA   # 观测环绕自己的轴慢慢转
	_update_birds()
	_update_sat_models()
