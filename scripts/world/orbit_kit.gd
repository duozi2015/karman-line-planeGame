# res://scripts/world/orbit_kit.gd
## 合批工具 —— 移植自 earth-migration 的 fx/kit.js(MIT):一堆图元按材质归并成一个网格,
## 一个几百个零件拼出来的空间站只占十几张 draw call,克隆 / 实例共享同一份顶点。
## 所有尺寸和位置用 L0 单位(1 单位 ≈ 63.71km);设施根节点按单位缩放,子节点坐标始终是几十到几百的小数。
## 欧拉角沿用参考的 three.js 默认顺序 XYZ(先 Z、再 Y、后 X);Godot 默认是 YXZ,必须显式指定,
## 否则 port 过来的每个 (rx, ry, rz) 朝向都是错的。


class Kit extends RefCounted:
	var _parts: Dictionary = {}     # 材质槽位 -> { v, n, uv, i }
	var _cache: Dictionary = {}     # 图元缓存(同一规格的圆柱 / 圆环只生成一次)


	func _prim(kind: String, a: Array) -> Mesh:
		var key := kind + str(a)
		if _cache.has(key):
			return _cache[key]
		var m: Mesh
		match kind:
			"box":
				var b := BoxMesh.new()
				b.size = Vector3.ONE
				m = b
			"cyl":
				var c := CylinderMesh.new()
				c.top_radius = a[0]
				c.bottom_radius = a[1]
				c.height = a[2]
				c.radial_segments = a[3]
				c.cap_top = not a[4]
				c.cap_bottom = not a[4]
				m = c
			"sphere":
				var s := SphereMesh.new()
				s.radius = a[0]
				s.height = a[0] * 2.0
				s.radial_segments = a[1]
				s.rings = a[2]
				m = s
			"torus":
				m = torus_mesh(a[0], a[1], a[2], a[3])
			"lathe":
				m = lathe_mesh(a[0], a[1])
		_cache[key] = m
		return m


	## 追加一个图元(位置 / 朝向 / 缩放,单位)
	func add(mesh: Mesh, mat: int, xf: Transform3D) -> void:
		# 图元有两类:PrimitiveMesh(Box / Cylinder / Sphere)走 get_mesh_arrays,自己生成的 ArrayMesh(圆环 / 车削)走 surface_get_arrays
		var arrays: Array = (mesh as ArrayMesh).surface_get_arrays(0) if mesh is ArrayMesh else (mesh as PrimitiveMesh).get_mesh_arrays()
		var src_v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var src_n: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var src_uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		var src_i: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		if src_i.is_empty():
			for k in src_v.size():
				src_i.append(k)
		if not _parts.has(mat):
			_parts[mat] = {
				"v": PackedVector3Array(), "n": PackedVector3Array(),
				"uv": PackedVector2Array(), "i": PackedInt32Array(),
			}
		var p: Dictionary = _parts[mat]
		# 显式"取出 → 修改 → 写回":对字典里取出的临时表达式直接 append / 改下标,改动不会落回字典
		var pv: PackedVector3Array = p["v"]
		var pn: PackedVector3Array = p["n"]
		var puv: PackedVector2Array = p["uv"]
		var pi: PackedInt32Array = p["i"]
		var base: int = pv.size()
		pv.append_array(src_v)
		pn.append_array(src_n)
		puv.append_array(src_uv)
		var nb: Basis = xf.basis.inverse().transposed()   # 法线用逆转置(非等比缩放下才正确)
		for k in src_v.size():
			pv[base + k] = xf * src_v[k]
			pn[base + k] = nb * src_n[k]
		for k in src_i.size():
			pi.append(src_i[k] + base)
		p["v"] = pv
		p["n"] = pn
		p["uv"] = puv
		p["i"] = pi


	func add_box(mat: int, size: Vector3, pos: Vector3, rot: Vector3 = Vector3.ZERO) -> void:
		add(_prim("box", []), mat, Transform3D(Basis.from_euler(rot, EULER_ORDER_XYZ).scaled(size), pos))


	## 圆柱 / 圆台(参考 CylinderGeometry:轴 = 本地 Y,原点在正中);open = 不带端盖(窗带 / 轨道发光筒)
	func add_cyl(mat: int, r_top: float, r_bot: float, h: float, pos: Vector3, rot: Vector3 = Vector3.ZERO,
			segs: int = 16, open: bool = false) -> void:
		add(_prim("cyl", [r_top, r_bot, h, segs, open]), mat, Transform3D(Basis.from_euler(rot, EULER_ORDER_XYZ), pos))


	func add_sphere(mat: int, radius: float, pos: Vector3, segs: int = 12) -> void:
		add(_prim("sphere", [radius, segs, maxi(segs / 2, 2)]), mat, Transform3D(Basis.IDENTITY, pos))   # segs 取偶数


	## 圆环(参考 TorusGeometry:主环在 XY 平面;u 沿主环,v 绕截面)
	func add_torus(mat: int, ring_r: float, tube_r: float, pos: Vector3, rot: Vector3 = Vector3.ZERO,
			ring_segs: int = 64, tube_segs: int = 12, scl: Vector3 = Vector3.ONE) -> void:
		add(_prim("torus", [ring_r, tube_r, ring_segs, tube_segs]), mat,
				Transform3D(Basis.from_euler(rot, EULER_ORDER_XYZ).scaled(scl), pos))


	## 车削件(profile = (半径, 高度) 折线,绕本地 Y 旋转;欧拉角顺序同 add_box)
	func add_lathe(mat: int, profile: PackedVector2Array, pos: Vector3, segs: int = 24, rot: Vector3 = Vector3.ZERO) -> void:
		add(_prim("lathe", [profile, segs]), mat, Transform3D(Basis.from_euler(rot, EULER_ORDER_XYZ), pos))


	## 两点之间的梁(矩形截面 w × d)
	func add_beam(mat: int, a: Vector3, b: Vector3, w: float, d: float = -1.0) -> void:
		var dir: Vector3 = b - a
		var len: float = dir.length()
		if len < 1e-6:
			return
		var q := Quaternion(Vector3.UP, dir / len)
		add(_prim("box", []), mat, Transform3D(Basis(q).scaled(Vector3(w, len, w if d < 0.0 else d)), (a + b) * 0.5))


	## 顶点总数(排查用)
	func vertex_count() -> int:
		var n := 0
		for m in _parts:
			n += (_parts[m]["v"] as PackedVector3Array).size()
		return n


	## 每个材质槽位烘成一个网格:[{ mesh, mat }]。坐标保持单位(设施根节点按单位缩放,子节点数值小、精度足)。
	func bake(mats: Array) -> Array[Dictionary]:
		var out: Array[Dictionary] = []
		for m in _parts:
			var p: Dictionary = _parts[m]
			var am := _mesh(p["v"], p["n"], p["uv"], p["i"])
			out.append({ "mesh": am, "mat": mats[m] })
		return out


	## 把烘好的网格挂到 parent 下(同一份网格可以 spawn 到多个节点:6 座枢纽站共享顶点)
	static func spawn(baked: Array[Dictionary], parent: Node3D) -> Array[MeshInstance3D]:
		var out: Array[MeshInstance3D] = []
		for b in baked:
			out.append(_instance(b["mesh"], b["mat"], parent))
		return out


	## 圆环网格:主环在 XY 平面。三角绕序按 Godot 的"正面 = 顺时针"推出来(与 space_rig 的单位球同一套)。
	static func torus_mesh(ring_r: float, tube_r: float, ring_segs: int, tube_segs: int) -> ArrayMesh:
		var v := PackedVector3Array()
		var n := PackedVector3Array()
		var uv := PackedVector2Array()
		var idx := PackedInt32Array()
		for j in ring_segs + 1:
			var u := float(j) / float(ring_segs)
			for i in tube_segs + 1:
				var t := float(i) / float(tube_segs)
				var cu := cos(u * TAU)
				var su := sin(u * TAU)
				var cv := cos(t * TAU)
				var sv := sin(t * TAU)
				v.append(Vector3((ring_r + tube_r * cv) * cu, (ring_r + tube_r * cv) * su, tube_r * sv))
				n.append(Vector3(cv * cu, cv * su, sv))
				uv.append(Vector2(u, t))
		for j in ring_segs:
			for i in tube_segs:
				var a := j * (tube_segs + 1) + i
				var b := a + 1
				var c := a + tube_segs + 1
				var d := c + 1
				idx.append_array([a, b, d, a, d, c])
		return _mesh(v, n, uv, idx)

	## 车削网格(profile = (半径, 高度),底朝上绕 Y;开口薄壳)
	static func lathe_mesh(profile: PackedVector2Array, segs: int) -> ArrayMesh:
		var v := PackedVector3Array()
		var n := PackedVector3Array()
		var uv := PackedVector2Array()
		var idx := PackedInt32Array()
		var rows := profile.size()
		for j in rows:
			for i in segs + 1:
				var a := float(i) / float(segs) * TAU
				v.append(Vector3(profile[j].x * cos(a), profile[j].y, profile[j].x * sin(a)))
				# 法线取折线段的垂线,指向轮廓外侧(半径增大 / 朝上);段首尾取相邻段的平均
				var j0 := maxi(j - 1, 0)
				var j1 := mini(j + 1, rows - 1)
				var t := (profile[j1] - profile[j0]).normalized()
				var nr := Vector2(t.y, -t.x)
				n.append(Vector3(nr.x * cos(a), nr.y, nr.x * sin(a)))
				uv.append(Vector2(float(i) / float(segs), float(j) / float(maxi(rows - 1, 1))))
		for j in rows - 1:
			for i in segs:
				var a := j * (segs + 1) + i
				var b := a + 1
				var c := a + segs + 1
				var d := c + 1
				idx.append_array([a, b, d, a, d, c])   # 与 torus_mesh 同一绕序:正面朝外
		return _mesh(v, n, uv, idx)

	static func _mesh(v: PackedVector3Array, n: PackedVector3Array, uv: PackedVector2Array, idx: PackedInt32Array) -> ArrayMesh:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = v
		arrays[Mesh.ARRAY_NORMAL] = n
		arrays[Mesh.ARRAY_TEX_UV] = uv
		arrays[Mesh.ARRAY_INDEX] = idx
		var am := ArrayMesh.new()
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		return am

	## 建一个网格实例(不投影:平行光的阴影图只盖相机附近几百米,对上千公里的设施没有意义)
	static func _instance(mesh: Mesh, mat: Material, parent: Node3D) -> MeshInstance3D:
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(mi)
		return mi
