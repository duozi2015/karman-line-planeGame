# res://tests/test_orbit_structures.gd
## 轨道设施几何(纯逻辑):单位 / 地理系旋转 / 环上半径 / 枢纽站右手系 / 电梯 / 环边出生点。

extends RefCounted

const Harness = preload("res://tests/test_harness.gd")
const Orbit = preload("res://scripts/core/orbit.gd")
const OS_ = preload("res://scripts/core/orbit_structures.gd")


func test_unit_is_hundredth_of_earth_radius() -> void:
	Harness.assert_almost_eq(OS_.UNIT, 63710.0, 0.5, "L0 单位 ≈ 63.71km")
	Harness.assert_almost_eq(OS_.GEO * OS_.UNIT / 1000.0, 42048.6, 1.0, "同步轨道环离地心 ≈42049km(真实同步轨道 42164km)")


func test_geo_basis_puts_the_terrain_patch_on_world_up() -> void:
	var b: Basis = OS_.geo_basis()
	var lat := deg_to_rad(OS_.EARTH_LAT_DEG)
	var lon := deg_to_rad(OS_.EARTH_LON_DEG)
	var d: Vector3 = b * OS_.geo_dir(lat, lon)
	Harness.assert_true((d - Vector3.UP).length() < 1e-5, "地形坪的地理方向转到世界 +Y")
	Harness.assert_true(b.is_orthonormal(), "地理系旋转正交归一")
	Harness.assert_almost_eq(b.determinant(), 1.0, 1e-5, "地理系旋转是右手系(不镜像)")
	# 地形坪在球面上 → 换成 master 坐标正好是原点(地表 y≈0 的出生点)
	var surface: Vector3 = OS_.geo_to_master(OS_.geo_dir(lat, lon) * OS_.R)
	Harness.assert_true(surface.length() < 1.0, "地形坪的球面点落在 master 原点(实际 %s)" % surface)
	# 北极在地形坪正上方偏北:世界 +Y 是"上",+Z 是"南" → 北极的 y 分量为正、z 分量为负
	var north: Vector3 = b * Vector3.UP
	Harness.assert_true(north.y > 0.6 and north.z < -0.6, "北极在地形坪的北边天上(实际 %s)" % north)


func test_hubs_sit_on_the_ring_in_the_equatorial_plane() -> void:
	for i in OS_.HUB_COUNT:
		var g: Vector3 = OS_.hub_geo(i)
		Harness.assert_almost_eq(g.length(), 1.0, 1e-6, "枢纽 %d 在单位球方向上" % i)
		Harness.assert_almost_eq(g.y, 0.0, 1e-6, "枢纽 %d 在赤道面" % i)
		var m: Vector3 = OS_.hub_master(i) - Orbit.PLANET_C
		Harness.assert_almost_eq(m.length(), OS_.GEO * OS_.UNIT, 1.0, "枢纽 %d 离地心 = GEO" % i)
		var b: Basis = OS_.hub_basis_master(i)
		Harness.assert_true(b.is_orthonormal(), "枢纽 %d 朝向正交归一" % i)
		Harness.assert_almost_eq(b.determinant(), 1.0, 1e-5, "枢纽 %d 是右手系(镜像会把模型里外翻)" % i)
		Harness.assert_true((b.x.cross(b.y) - b.z).length() < 1e-5, "枢纽 %d: X×Y=Z" % i)
		# +X = 径向向外:从地心指向枢纽
		var radial: Vector3 = (OS_.hub_master(i) - Orbit.PLANET_C).normalized()
		Harness.assert_true(b.x.dot(radial) > 0.9999, "枢纽 %d 的 +X 背对地球" % i)
		# +Y = 北极 = 环的法线:切线必须躺在赤道面里
		Harness.assert_almost_eq((OS_.geo_basis().inverse() * b.z).y, 0.0, 1e-5, "枢纽 %d 的轴杆沿环切线(在赤道面)" % i)
	# 前 3 个在电梯顶上,后 3 个各差 60°
	for k in OS_.ELEV_COUNT:
		Harness.assert_true(OS_.hub_geo(k).distance_to(OS_.elevator_geo(k)) < 1e-6, "枢纽 %d 在电梯 %d 顶端" % [k, k])
	Harness.assert_almost_eq(wrapf(OS_.hub_lon(3) - OS_.hub_lon(0), -PI, PI), PI / 3.0, 1e-5, "枢纽 3 在枢纽 0 之东 60°")
	# 电梯之间 120°:枢纽 0↔1 的弦 = 2R·sin60°;夹在中间的枢纽 3 与枢纽 0 相隔 60°:弦 = R
	var geo_r: float = OS_.GEO * OS_.UNIT
	Harness.assert_almost_eq(OS_.hub_master(0).distance_to(OS_.hub_master(3)), geo_r, 5.0, "枢纽 0↔3 相隔 60°,弦长 = 环半径")
	Harness.assert_almost_eq(OS_.hub_master(0).distance_to(OS_.hub_master(1)), 2.0 * geo_r * sin(2.1 / 2.0), 5.0, "枢纽 0↔1 相隔 2.1rad")


func test_ring_speed_is_geostationary() -> void:
	Harness.assert_true(OS_.ring_speed() > 3050.0 and OS_.ring_speed() < 3100.0, "同步轨道速度 ≈3.07km/s(实际 %.0f)" % OS_.ring_speed())
	# 圆轨道条件:离心加速度 = 引力
	var a: float = OS_.ring_speed() * OS_.ring_speed() / (OS_.GEO * OS_.UNIT)
	var g: float = (-Orbit.gravity_at(OS_.hub_master(0))).length()
	Harness.assert_almost_eq(a, g, 0.002, "环上速度满足圆轨道(v²/r = GM/r²)")


func test_elevators_stand_on_the_equator_pointing_outward() -> void:
	for k in OS_.ELEV_COUNT:
		var base: Vector3 = OS_.elevator_master(k)
		Harness.assert_almost_eq(Orbit.altitude(base), 0.0, 1.0, "电梯 %d 锚在地表" % k)
		var b: Basis = OS_.geo_basis() * OS_.elevator_basis_geo(k)
		Harness.assert_almost_eq(b.determinant(), 1.0, 1e-5, "电梯 %d 是右手系" % k)
		var out: Vector3 = (base - Orbit.PLANET_C).normalized()
		Harness.assert_true(b.y.dot(out) > 0.9999, "电梯 %d 的 +Y 沿缆索向外" % k)
		Harness.assert_almost_eq(OS_.elevator_geo(k).y, 0.0, 1e-6, "电梯 %d 在赤道上" % k)


func test_ring_spawn_looks_at_hub_zero_with_earth_at_the_left_edge() -> void:
	var tf: Transform3D = OS_.ring_spawn_master()
	var hub: Vector3 = OS_.hub_master(0)
	var to_hub: Vector3 = (hub - tf.origin).normalized()
	Harness.assert_true(tf.basis.z.dot(to_hub) > 0.99999, "出生时机头(+Z)正对 0 号枢纽中心")
	Harness.assert_almost_eq(tf.basis.determinant(), 1.0, 1e-5, "出生朝向是右手系")
	Harness.assert_true(tf.basis.is_orthonormal(), "出生朝向正交归一")
	var want: float = sqrt(OS_.RING_SPAWN_OUT * OS_.RING_SPAWN_OUT + OS_.RING_SPAWN_ALONG * OS_.RING_SPAWN_ALONG) * OS_.UNIT
	Harness.assert_almost_eq(tf.origin.distance_to(hub), want, 2.0, "离枢纽 = 环外 40 单位 + 沿环 46 单位")
	# 机体是平的(追尾相机的滚转基准是世界 UP)
	# 枢纽在环的内侧 40 单位 → 机头压低约 33° 看它;"上"仍是世界 UP 的投影,所以滚转是平的
	Harness.assert_true(tf.basis.y.dot(Vector3.UP) > 0.8, "出生时 +Y ≈ 世界 UP(实际点积 %.3f)" % tf.basis.y.dot(Vector3.UP))
	Harness.assert_almost_eq(tf.basis.y.dot(tf.basis.z), 0.0, 1e-5, "上 ⟂ 机头")
	# 地心在机头左侧 40°~56°:追尾相机水平半视场约 56°,地球(角直径 17°)正好压在画面左缘
	var to_earth: Vector3 = (Orbit.PLANET_C - tf.origin).normalized()
	var off: float = acos(clampf(tf.basis.z.dot(to_earth), -1.0, 1.0))
	Harness.assert_true(off > deg_to_rad(40.0) and off < deg_to_rad(56.0), "地心离机头 %.0f°" % rad_to_deg(off))
	Harness.assert_true(tf.basis.x.dot(to_earth) < 0.0 and tf.basis.y.dot(to_earth) < 0.15, "地心在左侧而不是头顶/脚底")
	# 出生点在环外:离地心大于 GEO,且高于环面不多
	var r: Vector3 = tf.origin - Orbit.PLANET_C
	Harness.assert_true(r.length() > OS_.GEO * OS_.UNIT + 0.5 * OS_.RING_SPAWN_OUT * OS_.UNIT, "出生点在环的外侧")
	# 速度沿机头、大小 = 同步轨道速度(机头与速度不一致时,太空里的惯性阻尼会当场吃掉垂直分量)
	var v: Vector3 = OS_.ring_spawn_velocity()
	Harness.assert_almost_eq(v.length(), OS_.ring_speed(), 0.5, "出生速度 = 同步轨道速度")
	Harness.assert_true(v.normalized().dot(tf.basis.z) > 0.99999, "出生速度沿机头")


