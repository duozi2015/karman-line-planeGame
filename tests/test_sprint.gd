# res://tests/test_sprint.gd
## 太空冲刺(FlightModel):冲线以上按住加力 → 沿机头 SPRINT_ACCEL、有上限;松开后飞行计算机刹回冲刺前的速度;
## 卡门线以下没有冲刺(8~130km 的火箭爬升不受影响);重生 / 瞬移之后不回刹

extends RefCounted

const Harness = preload("res://tests/test_harness.gd")
const FlightModel = preload("res://scripts/core/flight_model.gd")
const ControlInputs = preload("res://scripts/core/control_inputs.gd")
const DT := 1.0 / 60.0
const BASE := 3079.0                 # 同步轨道速度(m/s)


func _space_model(alt: float, speed: float) -> RefCounted:
	var m = FlightModel.new()
	m.state.position = Vector3(0, alt, 0)        # 地形坪正上方:高度 = y
	m.state.velocity = Vector3(0, 0, speed)       # 沿机头(+Z)
	return m


func test_sprint_accelerates_along_the_nose_up_to_the_cap() -> void:
	var m = _space_model(36000000.0, BASE)
	var ci = ControlInputs.new()
	ci.afterburner = true
	ci.throttle = 0.0                            # 冲刺不看油门(太空出生时油门是 0)
	for i in 60:                                 # 1s
		m.step(ci, DT)
	var dv: float = m.state.velocity.z - BASE
	Harness.assert_true(absf(dv - FlightModel.SPRINT_ACCEL) < 60.0, "冲线以上按住加力 1s:速度涨约 2000m/s(实际 %+.0f)" % dv)
	Harness.assert_true(m.sprint and not m.sprint_brake, "正在冲刺、不在回刹")
	Harness.assert_true(m.get_debug_snapshot()["sprint"] == true, "快照里有 sprint")
	var capped = _space_model(36000000.0, FlightModel.SPRINT_VMAX - 500.0)
	for i in 60:
		capped.step(ci, DT)
	Harness.assert_true(capped.state.velocity.z <= FlightModel.SPRINT_VMAX + 1.0, "速度不超过上限(%.0f)" % capped.state.velocity.z)


func test_release_brakes_back_to_the_speed_before_the_sprint() -> void:
	var m = _space_model(36000000.0, BASE)
	var ci = ControlInputs.new()
	ci.afterburner = true
	for i in 60:                                 # 冲 1s:+2000m/s
		m.step(ci, DT)
	Harness.assert_true(absf(m.state.velocity.z - (BASE + 2000.0)) < 60.0, "冲了 1s(%.0f m/s)" % m.state.velocity.z)
	ci.afterburner = false
	m.step(ci, DT)
	Harness.assert_true(m.sprint_brake and not m.sprint, "松开加力:飞行计算机在往回刹")
	for i in 59:                                # 刹 1s:加速多久刹多久
		m.step(ci, DT)
	Harness.assert_true(absf(m.state.velocity.z - BASE) < 5.0, "刹回冲刺前的速度(%.1f)" % m.state.velocity.z)
	Harness.assert_true(not m.sprint and not m.sprint_brake, "刹完就停手")
	for i in 60:                                # 之后不再平白减速
		m.step(ci, DT)
	Harness.assert_true(absf(m.state.velocity.z - BASE) < 5.0, "没在冲刺时速度保持(%.1f)" % m.state.velocity.z)


func test_no_sprint_below_the_karman_climb() -> void:
	var m = _space_model(60000.0, 2000.0)       # 60km:火箭爬升段(8~130km)里、冲线之前
	var ci = ControlInputs.new()
	ci.afterburner = true
	ci.throttle = 1.0                           # 机头是平的,不会进火箭模式
	for i in 30:
		m.step(ci, DT)
	var dv: float = m.state.velocity.z - 2000.0
	Harness.assert_true(not m.sprint, "60km 高度没有冲刺")
	Harness.assert_true(dv < 30.0, "只有普通加力(半秒 +23m/s;实际 %+.1f)" % dv)


func test_cancel_sprint_stops_the_brake() -> void:
	var m = _space_model(36000000.0, BASE)
	var ci = ControlInputs.new()
	ci.afterburner = true
	for i in 60:
		m.step(ci, DT)
	ci.afterburner = false
	m.cancel_sprint()                            # 重生 / 瞬移:速度是被摆出来的
	for i in 30:
		m.step(ci, DT)
	Harness.assert_true(absf(m.state.velocity.z - (BASE + 2000.0)) < 60.0, "取消后不回刹,速度保持(%.1f)" % m.state.velocity.z)
