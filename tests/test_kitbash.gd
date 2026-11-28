# res://tests/test_kitbash.gd
## T6 Kitbash 机体测试:三款真机轮廓的尺寸护栏(总长/翼展/结构数)。

extends RefCounted

const Harness = preload("res://tests/test_harness.gd")


## 深度遍历累计局部 AABB(节点未入树,用本地 transform 逐层合成)
static func _bounds(node: Node3D, xform: Transform3D, lo: Vector3, hi: Vector3) -> Array:
	var t := xform * node.transform
	var mi := node as MeshInstance3D
	if mi != null and mi.mesh != null:
		var ab: AABB = mi.mesh.get_aabb()
		for i in 8:
			var corner := t * Vector3(
					[ab.position.x, ab.end.x][i & 1],
					[ab.position.y, ab.end.y][(i >> 1) & 1],
					[ab.position.z, ab.end.z][(i >> 2) & 1])
			lo = lo.min(corner)
			hi = hi.max(corner)
	var res := [lo, hi]
	for c in node.get_children():
		if c is Node3D:
			res = _bounds(c, t, res[0], res[1])
	return res


static func _aabb_size(kind: String) -> Vector3:
	var root: Node3D = KitbashFighter.build(kind)
	var lo := Vector3(INF, INF, INF)
	var hi := Vector3(-INF, -INF, -INF)
	var r := _bounds(root, Transform3D.IDENTITY, lo, hi)
	return r[1] - r[0]


func test_f16_dimensions() -> void:
	Harness.assert_almost_eq(_aabb_size("f16").z, 15.0, 3.0, "F-16 总长≈15m±3")
	Harness.assert_almost_eq(_aabb_size("f16").x, 9.4, 3.0, "F-16 翼展≈9.4m±3")


func test_f22_dimensions() -> void:
	Harness.assert_almost_eq(_aabb_size("f22").z, 19.0, 3.5, "F-22 总长≈19m±3.5")
	Harness.assert_almost_eq(_aabb_size("f22").x, 13.6, 3.5, "F-22 翼展≈13.6m±3.5")


func test_mig25_dimensions() -> void:
	Harness.assert_almost_eq(_aabb_size("mig25").z, 19.8, 3.5, "MiG-25 总长≈19.8m±3.5")
	Harness.assert_almost_eq(_aabb_size("mig25").x, 14.0, 3.5, "MiG-25 翼展≈14m±3.5")


func test_structure_counts() -> void:
	for kind in ["f16", "f22", "mig25"]:
		var n: Node3D = KitbashFighter.build(kind)
		Harness.assert_true(n.get_child_count() >= 10, "%s 部件数≥10(实际 %d)" % [kind, n.get_child_count()])
		Harness.assert_true(n.has_node("F16") or n.name != "", "%s 命名正常" % kind)


func test_wing_mesh_valid() -> void:
	var n: Node3D = KitbashFighter.build("f16")
	var wing: MeshInstance3D = null
	for c in n.get_children():
		if c is MeshInstance3D and c.mesh is ArrayMesh:
			wing = c
			break
	Harness.assert_true(wing != null, "能找到翼面 ArrayMesh")
	if wing != null:
		var ab := wing.mesh.get_aabb()
		Harness.assert_true(ab.size.x > 3.0, "翼展方向尺寸>3m(实际 %.2f)" % ab.size.x)
		Harness.assert_true(wing.mesh.get_surface_count() >= 1, "翼面至少一个 surface")


func test_unknown_kind_returns_null() -> void:
	Harness.assert_true(KitbashFighter.build("nope") == null, "未知机型返回 null")
	Harness.assert_true(KitbashFighter.has_model("f22"), "has_model 命中 f22")
	Harness.assert_true(not KitbashFighter.has_model("racer"), "racer 走文件分支不走 kitbash")
