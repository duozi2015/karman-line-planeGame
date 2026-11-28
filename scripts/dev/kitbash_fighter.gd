# res://scripts/dev/kitbash_fighter.gd
## T6:程序化 Kitbash 真机轮廓(F-16/F-22/MiG-25)。
## 设计铁律(design.md §13):占位模型也要讲究——比例忠实、材质三色分离、发光航灯。
## 约定:机头朝 +Z,真实尺度(米),原点在机身中心。授权:全部程序生成,无外部资产。
## 三机定位(design.md §6):F-16 机动型 · F-22 均衡型 · MiG-25 高速型。

class_name KitbashFighter
extends RefCounted

const HULL_COLOR := Color(0.72, 0.75, 0.79)
const DARK_COLOR := Color(0.28, 0.30, 0.34)
const METAL_COLOR := Color(0.15, 0.16, 0.19)
const GLASS_COLOR := Color(0.06, 0.09, 0.13)


static func has_model(kind: String) -> bool:
	return kind in ["f16", "f22", "mig25"]


static func build(kind: String) -> Node3D:
	match kind:
		"f16":
			return _build_f16()
		"f22":
			return _build_f22()
		"mig25":
			return _build_mig25()
	push_warning("未知机体: " + kind)
	return null


# ---------- 材质 ----------

static var _mats: Dictionary = {}


static func _mat(kind: String) -> StandardMaterial3D:
	if _mats.has(kind):
		return _mats[kind]
	var m := StandardMaterial3D.new()
	m.roughness = 0.55
	m.metallic = 0.1
	m.uv1_triplanar = true
	match kind:
		"hull":
			m.albedo_color = HULL_COLOR
		"dark":
			m.albedo_color = DARK_COLOR
			m.roughness = 0.5
		"metal":
			m.albedo_color = METAL_COLOR
			m.metallic = 0.85
			m.roughness = 0.35
		"glass":
			m.albedo_color = GLASS_COLOR
			m.metallic = 0.4
			m.roughness = 0.12
		"wing":
			m.albedo_color = HULL_COLOR
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
		"nav_red":
			m.albedo_color = Color(0.5, 0, 0)
			m.emission_enabled = true
			m.emission = Color(3.0, 0.25, 0.15)
		"nav_green":
			m.albedo_color = Color(0, 0.5, 0)
			m.emission_enabled = true
			m.emission = Color(0.25, 3.0, 0.7)
		"nav_white":
			m.albedo_color = Color(0.5, 0.5, 0.5)
			m.emission_enabled = true
			m.emission = Color(2.6, 2.7, 3.0)
	_mats[kind] = m
	return m


# ---------- 基元助手 ----------

static func _mi(mesh: Mesh, mat: String, pos: Vector3, rot: Vector3 = Vector3.ZERO,
		scale: Vector3 = Vector3.ONE, parent: Node3D = null, name := "") -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _mat(mat)
	mi.position = pos
	mi.rotation = rot
	mi.scale = scale
	if name != "":
		mi.name = name
	if parent != null:
		parent.add_child(mi)
	return mi


static func _box(size: Vector3, mat: String, pos: Vector3, rot: Vector3 = Vector3.ZERO,
		parent: Node3D = null) -> MeshInstance3D:
	var m := BoxMesh.new()
	m.size = size
	return _mi(m, mat, pos, rot, Vector3.ONE, parent)


static func _cyl_z(r_top: float, r_bot: float, h: float, mat: String, pos: Vector3,
		parent: Node3D = null) -> MeshInstance3D:
	# 沿 Z 轴的锥柱:r_top 朝 +Z(机头方向)
	var m := CylinderMesh.new()
	m.top_radius = r_top
	m.bottom_radius = r_bot
	m.height = h
	m.radial_segments = 24
	return _mi(m, mat, pos, Vector3(PI / 2, 0, 0), Vector3.ONE, parent)


static func _sphere(scale: Vector3, mat: String, pos: Vector3, parent: Node3D = null) -> MeshInstance3D:
	var m := SphereMesh.new()
	m.radius = 0.5
	m.height = 1.0
	m.radial_segments = 24
	m.rings = 12
	return _mi(m, mat, pos, Vector3.ZERO, scale, parent)


## 半翼(沿 +X 展开):根弦 chord_root 在 x=0,尖弦 chord_tip 在 x=span,
## 后掠 sweep(米),厚度 thickness。SurfaceTool 双面(翼面用 CULL_DISABLED 材质也安全)。
static func _wing(chord_root: float, chord_tip: float, span: float, sweep: float,
		thickness: float, mat: String, pos: Vector3, parent: Node3D,
		rot: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var cr := chord_root / 2.0
	var le_tip := -cr - sweep + chord_tip   # 尖部前缘 z
	var te_tip := -cr - sweep               # 尖部后缘 z
	var top := thickness / 2.0
	var bot := -thickness * 0.4
	# 平面点:(x, z)
	var a := Vector2(0, cr)          # 根前缘
	var b := Vector2(0, -cr)         # 根后缘
	var c := Vector2(span, te_tip)   # 尖后缘
	var d := Vector2(span, le_tip)   # 尖前缘
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# 顶面(法线 +Y):a→d→c→b 环绕
	for tri in [[a, d, c], [a, c, b]]:
		for p in tri:
			st.set_normal(Vector3.UP)
			st.add_vertex(Vector3(p.x, top, p.y))
	# 底面(法线 -Y):反绕
	for tri in [[a, c, d], [a, b, c]]:
		for p in tri:
			st.set_normal(Vector3.DOWN)
			st.add_vertex(Vector3(p.x, bot, p.y))
	# 尖部缘面(法线 +X)+ 根部缘面(法线 -X);翼面材质双面渲染,绕序无关光照
	for e in [[d, c, Vector3(1, 0, 0)], [b, a, Vector3(-1, 0, 0)]]:
		var p1: Vector2 = e[0]
		var p2: Vector2 = e[1]
		var n: Vector3 = e[2]
		var quad := [Vector3(p1.x, top, p1.y), Vector3(p1.x, bot, p1.y),
				Vector3(p2.x, bot, p2.y), Vector3(p2.x, top, p2.y)]
		st.set_normal(n)
		st.add_vertex(quad[0])
		st.add_vertex(quad[1])
		st.add_vertex(quad[2])
		st.set_normal(n)
		st.add_vertex(quad[0])
		st.add_vertex(quad[2])
		st.add_vertex(quad[3])
	var mesh := st.commit()
	return _mi(mesh, "wing", pos, rot, Vector3.ONE, parent)


static func _nav_light(parent: Node3D, pos: Vector3, mat: String) -> void:
	_sphere(Vector3(0.22, 0.22, 0.22), mat, pos, parent)


# ---------- 三款机体 ----------

## F-16 战隼:长 15m · 翼展 9.4m · 切角三角翼 · 单垂尾 · 腹进气 —— 机动型
static func _build_f16() -> Node3D:
	var n := Node3D.new()
	n.name = "F16"
	_cyl_z(0.8, 0.8, 7.3, "hull", Vector3(0, 0, 0.05), n)                  # 主机身
	_cyl_z(0.12, 0.8, 4.0, "hull", Vector3(0, 0.05, 5.7), n)               # 雷达罩
	_sphere(Vector3(1.5, 1.1, 3.2), "glass", Vector3(0, 0.62, 2.2), n)     # 气泡座舱
	_wing(4.6, 1.3, 4.7, 2.1, 0.26, "hull", Vector3(0, 0, -0.8), n)        # 右翼(切角三角)
	_wing(4.6, 1.3, -4.7, 2.1, 0.26, "hull", Vector3(0, 0, -0.8), n)       # 左翼
	_wing(1.7, 0.75, 2.9, 1.0, 0.16, "hull", Vector3(0, 0, -5.4), n)       # 右平尾
	_wing(1.7, 0.75, -2.9, 1.0, 0.16, "hull", Vector3(0, 0, -5.4), n)      # 左平尾
	_wing(2.3, 0.85, 2.3, 1.3, 0.14, "hull", Vector3(0, 0.6, -5.6), n,
			Vector3(0, 0, PI / 2))                                          # 垂尾(竖置)
	_cyl_z(0.62, 0.8, 3.6, "hull", Vector3(0, 0, -5.4), n)                 # 尾锥
	_box(Vector3(0.75, 0.55, 3.4), "dark", Vector3(0, -0.72, 1.2), Vector3.ZERO, n)      # 腹进气道
	_cyl_z(0.42, 0.55, 0.8, "metal", Vector3(0, 0, -7.0), n)               # 喷管
	_box(Vector3(0.22, 0.3, 1.6), "dark", Vector3(2.6, -0.18, -1.4), Vector3.ZERO, n)    # 翼下挂架
	_box(Vector3(0.22, 0.3, 1.6), "dark", Vector3(-2.6, -0.18, -1.4), Vector3.ZERO, n)
	_nav_light(n, Vector3(4.65, 0, -2.4), "nav_green")
	_nav_light(n, Vector3(-4.65, 0, -2.4), "nav_red")
	_nav_light(n, Vector3(0, 2.8, -7.0), "nav_white")
	return n


## F-22 猛禽:长 19m · 翼展 13.6m · 菱面隐身 · 外倾双垂尾 —— 均衡型
static func _build_f22() -> Node3D:
	var n := Node3D.new()
	n.name = "F22"
	_cyl_z(1.1, 1.1, 13.0, "hull", Vector3(0, 0, 0.25), n)                 # 主机身
	_cyl_z(0.15, 1.1, 4.6, "hull", Vector3(0, 0.08, 9.05), n)              # 尖鼻锥
	_box(Vector3(3.4, 1.0, 12.0), "hull", Vector3(0, -0.15, -1.8), Vector3.ZERO, n)      # 升力体宽身
	_sphere(Vector3(1.5, 1.0, 3.0), "glass", Vector3(0, 0.78, 3.4), n)     # 座舱
	_wing(6.4, 1.7, 6.8, 3.5, 0.3, "hull", Vector3(0, 0, -1.8), n)         # 梯形翼
	_wing(6.4, 1.7, -6.8, 3.5, 0.3, "hull", Vector3(0, 0, -1.8), n)
	_wing(3.0, 1.0, 3.4, 1.6, 0.2, "hull", Vector3(0, 0, -6.6), n)         # 菱形平尾
	_wing(3.0, 1.0, -3.4, 1.6, 0.2, "hull", Vector3(0, 0, -6.6), n)
	_wing(2.7, 0.9, 2.8, 1.4, 0.14, "hull", Vector3(1.25, 0.7, -7.0), n,
			Vector3(0, 0, PI / 2 - 0.47))                                   # 右外倾垂尾
	_wing(2.7, 0.9, -2.8, 1.4, 0.14, "hull", Vector3(-1.25, 0.7, -7.0), n,
			Vector3(0, 0, PI / 2 + 0.47))
	_box(Vector3(1.0, 0.9, 4.2), "dark", Vector3(1.55, -0.3, 0.4), Vector3.ZERO, n)      # 进气道
	_box(Vector3(1.0, 0.9, 4.2), "dark", Vector3(-1.55, -0.3, 0.4), Vector3.ZERO, n)
	_cyl_z(0.5, 0.62, 1.4, "metal", Vector3(0.65, 0, -8.0), n)             # 双喷管
	_cyl_z(0.5, 0.62, 1.4, "metal", Vector3(-0.65, 0, -8.0), n)
	_box(Vector3(3.5, 0.12, 5.0), "dark", Vector3(0, -0.68, -1.4), Vector3.ZERO, n)      # 弹舱线
	_nav_light(n, Vector3(6.7, 0, -4.2), "nav_green")
	_nav_light(n, Vector3(-6.7, 0, -4.2), "nav_red")
	_nav_light(n, Vector3(0, 2.6, -7.8), "nav_white")
	return n


## MiG-25 狐蝠:长 19.8m · 翼展 14m · 方形大进气道 · 双垂尾 —— 高速型
static func _build_mig25() -> Node3D:
	var n := Node3D.new()
	n.name = "MiG25"
	_cyl_z(1.0, 1.0, 12.0, "hull", Vector3(0, 0, 0.5), n)                  # 主机身
	_cyl_z(0.12, 1.0, 5.6, "hull", Vector3(0, 0.1, 9.0), n)                # 长尖锥鼻
	_sphere(Vector3(1.3, 1.0, 2.4), "glass", Vector3(0, 0.75, 4.2), n)     # 小座舱
	_wing(4.6, 1.4, 7.0, 1.3, 0.32, "hull", Vector3(0, 0.1, -1.0), n)      # 大展弦比翼
	_wing(4.6, 1.4, -7.0, 1.3, 0.32, "hull", Vector3(0, 0.1, -1.0), n)
	_wing(2.6, 1.0, 3.2, 0.9, 0.18, "hull", Vector3(0, 0, -7.6), n)        # 平尾
	_wing(2.6, 1.0, -3.2, 0.9, 0.18, "hull", Vector3(0, 0, -7.6), n)
	_wing(3.0, 1.0, 3.0, 1.2, 0.16, "hull", Vector3(1.3, 0.8, -8.0), n,
			Vector3(0, 0, PI / 2 - 0.12))                                   # 双垂尾
	_wing(3.0, 1.0, -3.0, 1.2, 0.16, "hull", Vector3(-1.3, 0.8, -8.0), n,
			Vector3(0, 0, PI / 2 + 0.12))
	_box(Vector3(1.4, 1.15, 5.0), "dark", Vector3(1.55, -0.35, 0.8), Vector3.ZERO, n)    # 方形进气道
	_box(Vector3(1.4, 1.15, 5.0), "dark", Vector3(-1.55, -0.35, 0.8), Vector3.ZERO, n)
	_cyl_z(0.68, 0.78, 2.0, "metal", Vector3(1.05, 0, -7.8), n)            # 双发
	_cyl_z(0.68, 0.78, 2.0, "metal", Vector3(-1.05, 0, -7.8), n)
	_nav_light(n, Vector3(6.95, 0.1, -2.6), "nav_green")
	_nav_light(n, Vector3(-6.95, 0.1, -2.6), "nav_red")
	_nav_light(n, Vector3(0, 2.9, -8.6), "nav_white")
	return n
