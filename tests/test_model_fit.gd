# res://tests/test_model_fit.gd
## T-ref 机型适配器测试:机尾竖直展开判定 + 长轴对 +Z + 真实尺度 + 居中。

extends RefCounted

const Harness = preload("res://tests/test_harness.gd")


static func _make_stub() -> Node3D:
	var root := Node3D.new()
	var body := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(16, 1.6, 2)     # 机身沿 X
	body.mesh = bm
	body.position = Vector3(4, 2, 1)  # 内容明显偏心(真机 GLB 常态)
	root.add_child(body)
	var fin := MeshInstance3D.new()
	var fm := BoxMesh.new()
	fm.size = Vector3(0.8, 3.0, 0.2)  # 垂尾立在 +X 端 → 尾在 hi
	fin.mesh = fm
	fin.position = Vector3(7, 1.5, 0)
	root.add_child(fin)
	return root


static func _bounds(root: Node3D) -> AABB:
	var lo := Vector3(INF, INF, INF)
	var hi := Vector3(-INF, -INF, -INF)
	var st := [lo, hi]
	_bounds_impl(root, Transform3D.IDENTITY, st)
	return AABB(st[0], st[1] - st[0])


static func _bounds_impl(node: Node3D, xf: Transform3D, st: Array) -> void:
	var t := xf * node.transform
	var mi := node as MeshInstance3D
	if mi != null and mi.mesh != null:
		var ab: AABB = mi.mesh.get_aabb()
		for i in 8:
			var corner := t * Vector3(
					[ab.position.x, ab.end.x][i & 1],
					[ab.position.y, ab.end.y][(i >> 1) & 1],
					[ab.position.z, ab.end.z][(i >> 2) & 1])
			st[0] = (st[0] as Vector3).min(corner)
			st[1] = (st[1] as Vector3).max(corner)
	for c in node.get_children():
		if c is Node3D:
			_bounds_impl(c, t, st)


func test_fit_aligns_nose_to_z_and_scales() -> void:
	var root := _make_stub()
	ModelFit.fit(root, 16.0)
	var ab := _bounds(root)
	Harness.assert_almost_eq(ab.size.z, 16.0, 1.2, "适配后长轴在 Z 且 ≈16m(实际 %.2f)" % ab.size.z)
	Harness.assert_true(ab.size.x < 6.0, "短轴翻到 X(实际 %.2f)" % ab.size.x)
	var c := ab.get_center()
	Harness.assert_true(c.length() < 1.5, "居中于原点(偏移 %.2f)" % c.length())


func test_fit_cached_is_stable() -> void:
	var root := _make_stub()
	var r1 := ModelFit.fit_cached(root, 16.0, "stub16")
	var root2 := _make_stub()
	var r2 := ModelFit.fit_cached(root2, 16.0, "stub16")
	Harness.assert_almost_eq(r1["yaw"], r2["yaw"], 0.001, "缓存结果一致")
	Harness.assert_almost_eq(_bounds(root2).size.z, 16.0, 1.2, "缓存命中后结果仍正确")


func test_catalog_assets_exist() -> void:
	Harness.assert_true(AircraftCatalog.JETS.size() >= 7, "目录至少 7 项(6 机+导弹)")
	for id in AircraftCatalog.JETS:
		var cfg: Dictionary = AircraftCatalog.get_cfg(id)
		Harness.assert_true(FileAccess.file_exists(cfg["path"]), "%s 模型文件存在" % id)
		Harness.assert_true(float(cfg["len"]) > 2.0, "%s 长度合理" % id)
