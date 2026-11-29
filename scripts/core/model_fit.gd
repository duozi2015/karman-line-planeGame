# res://scripts/core/model_fit.gd
## 机模通用适配(移植 flygame aircraft.ts 思想):居中 → 竖直展开判机尾 →
## 长轴对齐 Godot 机头 +Z → 缩放到真实长度。结果按 cache_key 缓存(敌机复用零重复算)。
## 判据:机尾端竖直(y)展开更大(垂尾/平尾在尾部),机头端更尖。

class_name ModelFit

static var _cache: Dictionary = {}


static func fit_cached(model: Node3D, target_len: float, cache_key: String) -> Dictionary:
	if _cache.has(cache_key):
		var c: Dictionary = _cache[cache_key]
		model.position = c["pos"]
		model.rotation.y = c["yaw"]
		model.scale = c["scale"]
		return c
	var r := fit(model, target_len)
	_cache[cache_key] = r
	return r


static func fit(model: Node3D, target_len: float) -> Dictionary:
	var aabb := _merged_aabb(model)
	model.position = -aabb.get_center()
	var st := _vertex_stats(model)
	var size: Vector3 = st["size"]
	var long_x: bool = st["long_x"]
	var y_hi: float = st["hi_max"] - st["hi_min"]
	var y_lo: float = st["lo_max"] - st["lo_min"]
	# 机尾端展开大 → 机头在另一端
	var nose_hi := y_lo > y_hi
	var yaw := 0.0
	if long_x:
		yaw = -PI / 2.0 if nose_hi else PI / 2.0   # +X 机头 → -90° 转到 +Z
	else:
		yaw = 0.0 if nose_hi else PI               # +Z 机头 → 0
	model.rotation.y = yaw
	var long_len := maxf(size.x, size.z)
	var s := target_len / maxf(long_len, 0.001)
	model.scale = Vector3.ONE * s
	# 二次居中:position 先归零再测(R/S 已生效),否则会把旋转前的旧偏移原样放回
	model.position = Vector3.ZERO
	var aabb2 := _merged_aabb(model)
	model.position = -aabb2.get_center()
	return {"yaw": yaw, "scale": Vector3.ONE * s, "pos": model.position}


static func _merged_aabb(model: Node3D) -> AABB:
	# GDScript Vector3 按值传递:递归累积必须走引用容器
	var st := [Vector3(INF, INF, INF), Vector3(-INF, -INF, -INF)]
	_walk_aabb(model, Transform3D.IDENTITY, st)
	return AABB(st[0], (st[1] as Vector3) - (st[0] as Vector3))


static func _walk_aabb(node: Node3D, xform: Transform3D, st: Array) -> void:
	var t := xform * node.transform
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
			_walk_aabb(c, t, st)


static func _vertex_stats(model: Node3D) -> Dictionary:
	var aabb := _merged_aabb(model)
	var size := aabb.size
	var long_x := size.x >= size.z
	var mid := aabb.get_center().x if long_x else aabb.get_center().z
	var st := {"size": size, "long_x": long_x, "hi_max": -INF, "hi_min": INF, "lo_max": -INF, "lo_min": INF}
	_walk_verts(model, Transform3D.IDENTITY, long_x, mid, st)
	return st


static func _walk_verts(node: Node3D, xform: Transform3D, long_x: bool, mid: float, st: Dictionary) -> void:
	var t := xform * node.transform
	var mi := node as MeshInstance3D
	if mi != null and mi.mesh != null:
		var faces := mi.mesh.get_faces()
		for i in range(0, faces.size(), 3):
			for k in 3:
				var v := t * faces[i + k]
				var along: float = v.x if long_x else v.z
				if along > mid:
					st["hi_max"] = maxf(st["hi_max"], v.y)
					st["hi_min"] = minf(st["hi_min"], v.y)
				else:
					st["lo_max"] = maxf(st["lo_max"], v.y)
					st["lo_min"] = minf(st["lo_min"], v.y)
	for c in node.get_children():
		if c is Node3D:
			_walk_verts(c, t, long_x, mid, st)
