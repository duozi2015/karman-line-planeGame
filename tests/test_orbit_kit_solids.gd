# res://tests/test_orbit_kit_solids.gd
## orbit_kit 的 Kit.solids():图元的尺寸 / 位置 / 朝向原样变成实体(米),变换一律是不带缩放的刚体变换。
## 曾经踩过的坑:把带 UNIT 缩放的变换交给链式生成器,缆索的局部坐标变成了 -1.4e12 米。

extends RefCounted

const Harness = preload("res://tests/test_harness.gd")
const OrbitKit = preload("res://scripts/world/orbit_kit.gd")
const Solids = preload("res://scripts/core/orbit_solids.gd")
const Orb = preload("res://scripts/core/orbit_structures.gd")

const U := Orb.UNIT


func _assert_rigid(s: Dictionary, what: String) -> void:
	var b: Basis = (s["xf"] as Transform3D).basis
	Harness.assert_true(b.is_orthonormal(), what + ":变换不带缩放")
	Harness.assert_almost_eq(b.determinant(), 1.0, 1e-5, what + ":右手系")


func test_cylinder_keeps_its_place_size_and_axis() -> void:
	var k: RefCounted = OrbitKit.Kit.new()
	k.add_cyl(0, 0.1, 0.1, 2.0, Vector3(0.0, 10.0, 0.0), Vector3(PI / 2.0, 0.0, 0.0), 8, true)
	var solids: Array = k.solids()
	Harness.assert_eq(solids.size(), 1, "短圆柱就一个实体")
	var s: Dictionary = solids[0]
	Harness.assert_eq(s["type"], Solids.T_CYLINDER, "短圆柱是圆柱")
	Harness.assert_almost_eq(s["r"], 0.1 * U, 0.01, "半径 × UNIT")
	Harness.assert_almost_eq(s["hh"], 1.0 * U, 0.01, "半高 = 高度的一半 × UNIT")
	Harness.assert_vec_almost_eq((s["xf"] as Transform3D).origin, Vector3(0.0, 10.0, 0.0) * U, 0.1, "位置 × UNIT(不是 × UNIT²)")
	_assert_rigid(s, "圆柱")
	var axis: Vector3 = (s["xf"] as Transform3D).basis.y
	Harness.assert_true(absf(axis.dot(Vector3(0, 0, 1))) > 0.9999, "绕 X 转 90° 后轴指向 +Z")


func test_long_cable_is_a_chain_inside_the_kit_bounds() -> void:
	var k: RefCounted = OrbitKit.Kit.new()
	var span := 690.0
	k.add_cyl(0, 0.1, 0.1, span, Vector3(1.25, span * 0.5, 0.0), Vector3.ZERO, 8, true)
	var solids: Array = k.solids()
	Harness.assert_eq(solids.size(), int(ceil(span * U / Solids.MAX_LEN)), "长缆切成 ceil(h / MAX_LEN) 节")
	var top := -1e30
	var bottom := 1e30
	var last := solids.size() - 1
	for i in solids.size():
		var s: Dictionary = solids[i]
		Harness.assert_eq(s["type"], Solids.T_CYLINDER if i == 0 or i == last else Solids.T_CAPSULE,
			"第 %d 节:首尾是圆柱(平端面),中间是胶囊" % i)
		_assert_rigid(s, "缆索")
		var xf: Transform3D = s["xf"]
		Harness.assert_almost_eq(xf.origin.x, 1.25 * U, 0.1, "缆索在半径 1.25 单位的圆上")
		Harness.assert_almost_eq(xf.origin.z, 0.0, 0.1, "缆索在 z = 0")
		bottom = minf(bottom, xf.origin.y - float(s["hh"]))
		top = maxf(top, xf.origin.y + float(s["hh"]))
	Harness.assert_true(bottom < 1.0 and bottom > -1.0, "缆索从 y=0 开始(%.1fm)" % bottom)
	Harness.assert_true(absf(top - span * U) < 1.0, "缆索到 y=690 单位结束(偏差 %.1fm)" % (top - span * U))
	# 整条缆索的中点在某一节里面
	var mid := Vector3(1.25, span * 0.5, 0.0) * U
	var inside := false
	for s in solids:
		inside = inside or float(Solids.signed_distance(s, s["xf"], mid)["d"]) < 0.0
	Harness.assert_true(inside, "缆索中点在缆索里面")


func test_torus_and_sphere_and_box_are_where_the_picture_is() -> void:
	var k: RefCounted = OrbitKit.Kit.new()
	k.add_torus(0, 6.2, 0.75, Vector3(0.0, 2.0, 0.0), Vector3(0.0, 0.0, PI / 2.0), 64, 14)
	k.add_sphere(0, 9.0, Vector3(0.0, 20.0, 0.0), 20)
	k.add_box(0, Vector3(5.8, 4.9, 0.08), Vector3(-3.4, 9.0, 0.0), Vector3(0.0, 0.7, 0.0))
	var solids: Array = k.solids()
	var boxes := 0
	var spheres := 0
	var capsules := 0
	var nearest := 1e30
	for s in solids:
		_assert_rigid(s, "实体")
		var xf: Transform3D = s["xf"]
		match int(s["type"]):
			Solids.T_BOX:
				boxes += 1
				Harness.assert_vec_almost_eq(xf.origin, Vector3(-3.4, 9.0, 0.0) * U, 0.1, "盒子位置 × UNIT")
				Harness.assert_vec_almost_eq(s["half"], Vector3(2.9, 2.45, 0.04) * U, 0.1, "盒子半长 = 尺寸的一半 × UNIT")
				Harness.assert_true(absf(xf.basis.y.dot(Vector3.UP)) > 0.9999 and absf(xf.basis.x.dot(Vector3.UP)) < 1e-4, "盒子的朝向保留(绕 Y 转 0.7rad)")
			Solids.T_SPHERE:
				spheres += 1
				Harness.assert_almost_eq(s["r"], 9.0 * U, 0.1, "球半径 × UNIT")
				Harness.assert_vec_almost_eq(xf.origin, Vector3(0.0, 20.0, 0.0) * U, 0.1, "球位置 × UNIT")
			Solids.T_CAPSULE:
				capsules += 1
				# 圆环绕 Z 转 90° 后躺在 YZ 平面,圆心 (0, 2, 0) 单位:所有胶囊离圆心都是 6.2 单位
				nearest = minf(nearest, absf((xf.origin - Vector3(0.0, 2.0, 0.0) * U).length() - 6.2 * U))
	Harness.assert_eq(boxes, 1, "一个盒子")
	Harness.assert_eq(spheres, 1, "一个球")
	Harness.assert_true(capsules == Solids.chain_count(6.2 * U), "圆环 → chain_count 节胶囊(实际 %d)" % capsules)
	Harness.assert_true(nearest < 20.0, "胶囊链的球心离圆环中心线 6.2 单位(最大偏差 %.1fm)" % nearest)


func test_decor_and_opted_out_primitives_are_not_solid() -> void:
	var k: RefCounted = OrbitKit.Kit.new()
	k.add_box(3, Vector3(1, 1, 1), Vector3.ZERO)
	k.add_box(2, Vector3(1, 1, 1), Vector3(5, 0, 0), Vector3.ZERO, false)
	k.add_sphere(4, 1.0, Vector3(10, 0, 0))
	var solids: Array = k.solids({3: true, 4: true})
	Harness.assert_eq(solids.size(), 0, "发光装饰材质和 solid = false 的图元都不进碰撞体")
	# solid = false 的盒子从一开始就不进实体清单;不排除装饰材质的话,盒子和球各算一个
	Harness.assert_eq(k.solids().size(), 2, "不排除的话盒子和球都算")
