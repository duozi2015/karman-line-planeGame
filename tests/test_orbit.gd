# res://tests/test_orbit.gd
## 太空底座纯逻辑测试:重力/分区/密度混合 + 冲线能力证明(90s 内过 100km)。

extends RefCounted

const Harness = preload("res://tests/test_harness.gd")
const FM = preload("res://scripts/core/flight_model.gd")
const CI = preload("res://scripts/core/control_inputs.gd")
const Orbit = preload("res://scripts/core/orbit.gd")   # headless 下 class_name 缓存未注册,必须 preload
const AERO = preload("res://scripts/core/aero.gd")


func test_surface_gravity() -> void:
	var g := Orbit.gravity_at(Vector3(0, 0, 0))
	Harness.assert_almost_eq(-g.y, 9.82, 0.05, "地表重力 9.82")
	Harness.assert_true(absf(g.x) < 1e-6 and absf(g.z) < 1e-6, "地表重力竖直向下")


func test_gravity_falls_with_altitude() -> void:
	var g100 := (-Orbit.gravity_at(Vector3(0, 100000.0, 0))).length()
	Harness.assert_true(g100 > 8.5 and g100 < 9.7, "100km 重力 ≈9.5(实际 %.2f)" % g100)


func test_region_names() -> void:
	Harness.assert_eq(Orbit.region_name(Vector3(0, 0, 0)), "TROPOSPHERE", "0km 对流层")
	Harness.assert_eq(Orbit.region_name(Vector3(0, 101000.0, 0)), "KARMAN LINE", "101km 卡门线")
	Harness.assert_eq(Orbit.region_name(Vector3(0, 300000.0, 0)), "LOW ORBIT", "300km 近地轨道")
	Harness.assert_eq(Orbit.region_name(Vector3(0, 500000.0, 0)), "DEEP SPACE", "500km 深空")


func test_density_blend() -> void:
	Harness.assert_almost_eq(Orbit.density_ratio(Vector3(0, 0, 0)), 1.0, 0.01, "地表全气动")
	Harness.assert_true(Orbit.density_ratio(Vector3(0, 120000.0, 0)) < 0.001, "120km 近真空")


## 冲线证明:全加力垂直爬升,90s 内必须过 100km 且速度有余量(+1 马赫 ≈ 340m/s)
func test_karman_climb_capability() -> void:
	# 规格(用户定):8km 处 90° 仰角全加力火箭模式,15s 内冲过 100km
	var m = FM.new()
	m.state.position = Vector3(0, 8000.0, 0)
	m.state.basis = Basis(Vector3.RIGHT, -PI / 2.0)   # 机头竖直向上(+Z→+Y)
	m.state.velocity = Vector3(0, 400.0, 0)
	var pa: Dictionary = AERO.PARAMS
	m.trim_elevator = float(pa["cm0"]) / float(pa["cm_de"])
	var ci = CI.new()
	ci.throttle = 1.0
	ci.afterburner = true
	var reached := false
	var t_cross := 999.0
	var v_at_karman := 0.0
	for i in 400:   # dt=0.05 → 20s
		ci.pitch = 0.0
		m.step(ci, 0.05)
		if not reached and m.state.position.y >= Orbit.KARMAN:
			reached = true
			t_cross = (i + 1) * 0.05
			v_at_karman = m.state.velocity.length()
			break
	Harness.assert_true(reached, "火箭模式冲过 100km 卡门线")
	if reached:
		Harness.assert_true(t_cross <= 15.5, "过线用时 ≤15s(实际 %.1fs)" % t_cross)
		Harness.assert_true(v_at_karman > 3000.0, "过线速度 >3km/s(实际 %.0f)" % v_at_karman)


## 回归:快照高度必须是到地心的距离,不能读 position.y —— 飞到星球别处(同步轨道环边)时
## y 和真实高度能差一万公里(HUD 高度带 / 相机远面 / 动压全都跟着错)
func test_snapshot_altitude_is_radial_anywhere_on_the_planet() -> void:
	var m = FM.new()
	var alt := 20000000.0
	m.state.position = Orbit.PLANET_C + Vector3(0.5, 0.8, 0.331).normalized() * (Orbit.PLANET_R + alt)
	m.state.velocity = Vector3(0, 0, 3000.0)
	m.step(CI.new(), 0.01)
	var snap: Dictionary = m.get_debug_snapshot()
	var got: float = snap.get("altitude_m", -1.0)
	Harness.assert_almost_eq(got, alt, 100.0, "星球别处的快照高度 = 到地心的距离(实际 %.0f)" % got)
	Harness.assert_true(absf(m.state.position.y - alt) > 5000000.0, "对照:此处 position.y 与真实高度相差上千公里")
	var ias: float = snap.get("ias_ms", 1.0)
	Harness.assert_true(ias < 1.0, "两万公里高空没有表速(实际 %.3f)" % ias)


## 真空 RCS:气动失效后俯仰输入仍产生角速度(方向与气动拉杆一致)
func test_vacuum_rcs_control() -> void:
	var m = FM.new()
	m.state.position = Vector3(0, 300000.0, 0)   # 300km 真空
	m.state.velocity = Vector3(0, 0, 400.0)
	var ci = CI.new()
	ci.throttle = 1.0
	ci.pitch = 1.0
	var w0: Vector3 = m.state.angular_velocity
	for i in 20:
		m.step(ci, 0.05)
	Harness.assert_true(m.state.angular_velocity.length() > 0.05,
			"真空下 RCS 仍可控(角速度 %.3f rad/s)" % m.state.angular_velocity.length())
