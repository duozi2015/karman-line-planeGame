# res://tests/test_space_flight.gd
## 太空层(2026-12-26 为太空战重做):速度 = 轨道承载速度 + 机动速度;RCS 转向的快慢和方向。
## 以前整份速度跟随机头(轨道上 3 ~ 7.7km/s),一掉头就和迎面的敌机以十几 km/s 对穿;
## RCS 每一步都从零起算再插值,实际只有设计值的 8%(俯仰约 5°/s)。

extends RefCounted

const Harness = preload("res://tests/test_harness.gd")
const FlightModel = preload("res://scripts/core/flight_model.gd")
const ControlInputs = preload("res://scripts/core/control_inputs.gd")
const Orbit = preload("res://scripts/core/orbit.gd")
const DT := 1.0 / 60.0
const GEO_ALT := 35786000.0                 # 同步轨道
const V_GEO := 3070.0                       # 该高度的圆轨道速度约 3070m/s(精确值现算)


func _orbit(alt: float = GEO_ALT) -> RefCounted:
	var m = FlightModel.new()
	m.state.position = Vector3(0, alt, 0)
	m.state.velocity = Vector3(0, 0, sqrt(Orbit.GM / (Orbit.PLANET_R + alt)))
	return m


func _run(m: RefCounted, ci: RefCounted, seconds: float) -> void:
	for i in int(round(seconds / DT)):
		m.step(ci, DT)


func _nose(m: RefCounted) -> Vector3:
	return ((m.state.basis as Basis) * Vector3(0.0, 0.0, 1.0))


## ① 在轨道上手放开:高度、速度都保持;快照里太空 / 机动速度 / 轨道速度三项对得上
func test_hands_off_keeps_the_orbit() -> void:
	var m := _orbit()
	var v0: float = m.state.velocity.length()
	_run(m, ControlInputs.new(), 10.0)
	var alt: float = Orbit.altitude(m.state.position)
	Harness.assert_true(absf(alt - GEO_ALT) < 200.0, "10s 后高度不变(偏 %.0fm)" % (alt - GEO_ALT))
	# 一直飞下去会跟着轨道拐弯,不会沿切线飞离地球(直线飞 5 分钟高度会涨 900km)
	_run(m, ControlInputs.new(), 290.0)
	alt = Orbit.altitude(m.state.position)
	Harness.assert_true(absf(alt - GEO_ALT) < 30000.0, "5 分钟后还在轨道高度上(偏 %.0fkm;沿直线飞会偏 900km)" % ((alt - GEO_ALT) / 1000.0))
	Harness.assert_true(absf(m.state.velocity.length() - v0) < 2.0, "速度保持(%.1f → %.1f)" % [v0, m.state.velocity.length()])
	Harness.assert_true(m.state.velocity.normalized().dot(_nose(m)) > 0.99, "速度仍沿着机头(机头没动,轨道只转了 0.04°)")
	var s: Dictionary = m.get_debug_snapshot()
	Harness.assert_true(bool(s["space"]), "快照:在太空")
	Harness.assert_true(float(s["maneuver_speed_ms"]) < 1.0, "快照:机动速度为 0(%.2f)" % float(s["maneuver_speed_ms"]))
	Harness.assert_true(absf(float(s["orbital_speed_ms"]) - v0) < 2.0, "快照:轨道速度 = 圆轨道速度(%.0f)" % float(s["orbital_speed_ms"]))


## ② 掉头不会把整份轨道速度甩过去 —— 这是拆成"承载 + 机动"的全部理由
func test_flipping_the_nose_does_not_flip_the_orbit() -> void:
	var m := _orbit()
	var ci = ControlInputs.new()
	ci.throttle = 0.5                               # 目标机动速度 400m/s
	_run(m, ci, 6.0)
	var carrier: Vector3 = m.carrier_velocity()
	var cdir: Vector3 = carrier.normalized()
	Harness.assert_true(absf(m.state.velocity.length() - (V_GEO + 400.0)) < 25.0, "前提:满油门 6s 后比轨道快 400m/s(%.0f)" % m.state.velocity.length())
	ci.throttle = 0.0
	ci.pitch = 1.0
	var turned := 0.0
	var n_prev := _nose(m)
	for i in int(3.2 / DT):                         # 满杆拉翻:一路累计机头转过的角度
		m.step(ci, DT)
		turned += n_prev.angle_to(_nose(m))
		n_prev = _nose(m)
	Harness.assert_true(turned > deg_to_rad(250.0), "前提:机头已经掉头(累计转了 %.0f°)" % rad_to_deg(turned))
	Harness.assert_true(m.state.velocity.dot(cdir) > V_GEO - 450.0,
		"掉头后仍沿原轨道方向前进:轨道速度没被甩反(沿轨道分量 %.0fm/s,应 > %.0f)" % [m.state.velocity.dot(cdir), V_GEO - 450.0])
	Harness.assert_true(m.carrier_velocity().dot(cdir) > V_GEO - 20.0, "承载速度不随机头转(%.0f)" % m.carrier_velocity().dot(cdir))


## ③ 油门 = 目标机动速度:0 → 800 约 5.5s;降油门按减速度收回来
func test_throttle_sets_the_maneuver_speed() -> void:
	var m := _orbit()
	var ci = ControlInputs.new()
	ci.throttle = 1.0
	_run(m, ci, 3.0)
	var mid: float = m.maneuver_velocity().length()
	Harness.assert_true(mid > 350.0 and mid < 470.0, "满油门 3s:机动速度 %.0f(约 450)" % mid)
	_run(m, ci, 3.0)
	var full: float = m.maneuver_velocity().length()
	Harness.assert_true(full > 780.0 and full < 801.0, "满油门 6s:到上限附近 %.0f(上限 800)" % full)
	_run(m, ci, 5.0)
	Harness.assert_true(m.maneuver_velocity().length() <= 801.0, "一直满油门不会超过上限(%.0f)" % m.maneuver_velocity().length())
	ci.throttle = 0.25                             # 目标 200
	_run(m, ci, 3.5)
	var low: float = m.maneuver_velocity().length()
	Harness.assert_true(low > 185.0 and low < 215.0, "油门 1/4:机动速度收到 %.0f(目标 200)" % low)
	var s: Dictionary = m.get_debug_snapshot()
	Harness.assert_true(absf(float(s["maneuver_target_ms"]) - 200.0) < 1.0, "快照:目标机动速度 200")


## ④ 减速板:800 → 0 约 3s;松开后按油门目标回到目标值
func test_brake_stops_then_recovers() -> void:
	var m := _orbit()
	var ci = ControlInputs.new()
	ci.throttle = 1.0
	_run(m, ci, 6.0)
	ci.brake = true
	_run(m, ci, 3.6)
	Harness.assert_true(m.maneuver_velocity().length() < 20.0, "按住减速板 3.6s:机动速度 %.1f(接近 0)" % m.maneuver_velocity().length())
	ci.brake = false
	_run(m, ci, 6.0)
	Harness.assert_true(m.maneuver_velocity().length() > 780.0, "松开:回到油门目标(%.0f)" % m.maneuver_velocity().length())
	# 减速板减到 0 为止:不会把船推成倒退
	ci.brake = true
	_run(m, ci, 2.0)
	Harness.assert_true(m.maneuver_velocity().dot(_nose(m)) > -1.0, "继续按着也不会倒退(沿机头 %.1f)" % m.maneuver_velocity().dot(_nose(m)))


## ⑤ 机动速度跟随机头:转 57° 之后 2s 内机动速度基本转过来、大小不变
func test_maneuver_velocity_follows_the_nose() -> void:
	var m := _orbit()
	var ci = ControlInputs.new()
	ci.throttle = 0.75                             # 600
	_run(m, ci, 6.0)
	ci.yaw = 1.0
	_run(m, ci, 1.0)                               # 右偏航 57°(油门保持 3/4)
	ci.yaw = 0.0
	_run(m, ci, 2.0)
	var u: Vector3 = m.maneuver_velocity()
	Harness.assert_true(u.normalized().dot(_nose(m)) > 0.9, "机动速度沿着机头(余弦 %.2f)" % u.normalized().dot(_nose(m)))
	Harness.assert_true(absf(u.length() - 600.0) < 30.0, "大小不变(%.0f)" % u.length())


## ⑥ RCS 转向:俯仰约 86°/s、偏航 57°/s、滚转 160°/s(以前实际只有 8%);满杆掉头 3s 内
func test_rcs_turn_rates() -> void:
	for case in [["pitch", 1.5, 1.1], ["yaw", 1.0, 0.72], ["roll", 2.8, 2.1]]:
		var m := _orbit()
		var ci = ControlInputs.new()
		ci.set(case[0], 1.0)
		var n0 := _nose(m)
		var b0: Basis = m.state.basis
		for i in 60:
			m.step(ci, DT)
		var turned: float
		if case[0] == "roll":
			turned = b0.y.angle_to((m.state.basis as Basis).y)
		else:
			turned = n0.angle_to(_nose(m))
		var rate: float = turned / 1.0
		Harness.assert_true(rate > float(case[2]) and rate < float(case[1]) * 1.02,
			"%s 1s 平均 %.2f rad/s(设计 %.1f,应落在 %.1f ~ %.1f)" % [case[0], rate, float(case[1]), float(case[2]), float(case[1])])
	var m := _orbit()
	var ci = ControlInputs.new()
	ci.pitch = 1.0
	_run(m, ci, 3.0)
	Harness.assert_true(_nose(m).y < -0.85, "满杆拉 3s:机头朝下(掉头完成,y = %.2f)" % _nose(m).y)


## ⑦ 从大气层上来是连续的:每一步的速度变化都很小(没有"进太空猛地一拽"),之后自动入轨
func test_entry_from_the_climb_is_continuous() -> void:
	var m = FlightModel.new()
	m.state.position = Vector3(0, 110000.0, 0)     # 卡门线上方,火箭爬升的典型状态:斜着往上 2.1km/s
	m.state.velocity = Vector3(0, 1500.0, 1500.0)
	m.state.basis = Basis.IDENTITY
	var ci = ControlInputs.new()
	var prev: Vector3 = m.state.velocity
	var worst := 0.0
	for i in 1200:                                  # 20s
		m.step(ci, DT)
		worst = maxf(worst, prev.distance_to(m.state.velocity))
		prev = m.state.velocity
	Harness.assert_true(worst < 15.0, "20s 里单步速度变化最大 %.1fm/s(没有跳变)" % worst)
	Harness.assert_true(m.in_space(), "20s 后算在太空")
	# 在轨道上出生的(出生预设)不做自动入轨:同步轨道环的出生是"机头对着枢纽、3km/s 直线飞过去",
	# 承载速度带 2100m/s 朝向地球的分量,手放开多久都得原样保持,否则飞不到枢纽
	var Orb = load("res://scripts/core/orbit_structures.gd")
	var ring = FlightModel.new()
	ring.state.position = Orb.ring_spawn_master().origin
	ring.state.basis = Orb.ring_spawn_master().basis
	ring.state.velocity = Orb.ring_spawn_velocity()
	ring.reset_for_spawn()                        # 和游戏里的出生走同一个入口
	var v0: Vector3 = ring.state.velocity
	_run(ring, ControlInputs.new(), 60.0)
	Harness.assert_true(ring.state.velocity.distance_to(v0) < 2.0, "环边出生:60s 后速度和出生时一样(变了 %.1fm/s)" % ring.state.velocity.distance_to(v0))
	Harness.assert_true(ring.state.velocity.normalized().dot(_nose(ring)) > 0.999, "速度仍沿着机头(直线飞向枢纽)")
	var s: Dictionary = m.get_debug_snapshot()
	Harness.assert_true(float(s["orbital_speed_ms"]) > 3500.0, "承载速度在向圆轨道速度靠拢(自动入轨,2.1km/s → 现在 %.0fm/s)" % float(s["orbital_speed_ms"]))
	var c: Vector3 = m.carrier_velocity()
	Harness.assert_true(absf(c.y) < 1000.0, "承载速度的径向分量在消掉(爬升分量 %.0fm/s,起始 1500,按 40s 时间常数 20s 后约 900)" % c.y)


## ⑧ 撞上设施被撞停:速度归零后保持停住,不会被拉回轨道速度再扎进去
func test_collision_stop_is_kept() -> void:
	var m := _orbit()
	_run(m, ControlInputs.new(), 1.0)
	m.state.velocity = Vector3.ZERO                  # 轨道设施的解算结果:撞停
	var worst := 0.0
	for i in 120:
		m.step(ControlInputs.new(), DT)
		worst = maxf(worst, m.state.velocity.length())
	Harness.assert_true(worst < 5.0, "撞停后 2s 内速度最大 %.2fm/s(保持停住)" % worst)


## ⑨ 大气层里这一层不出手:不在太空、机动速度为 0,平飞和以前一样
func test_atmosphere_is_untouched() -> void:
	var m = FlightModel.new()
	m.state.position = Vector3(0, 2000.0, 0)
	m.state.velocity = Vector3(0, 0, 250.0)
	var ci = ControlInputs.new()
	ci.throttle = 0.42
	ci.brake = true                                 # 大气层里 X 是减速板(阻力),不是太空的反推
	_run(m, ci, 3.0)
	Harness.assert_true(not m.in_space(), "2km 不算太空")
	Harness.assert_true(m.maneuver_velocity().length() < 1.0, "机动速度为 0")
	Harness.assert_true(m.state.velocity.z < 250.0 and m.state.velocity.z > 200.0, "减速板在减速(%.0fm/s)" % m.state.velocity.z)
