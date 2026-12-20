# res://tests/test_forces.gd
## M1 — FlightModel:航迹与能量。手放开航迹保持、低速撑不住、诱导阻力让持续转弯掉速、加力是按秒计的资源、减速板。
## 协调转弯与横滚见 test_maneuver.gd,太空冲刺见 test_sprint.gd。

extends RefCounted

const Harness = preload("res://tests/test_harness.gd")
const FlightModel = preload("res://scripts/core/flight_model.gd")
const ControlInputs = preload("res://scripts/core/control_inputs.gd")
const DT := 1.0 / 60.0


## 平飞起始:2km、给定空速和油门。返回 [模型, 输入]
func _cruise(speed: float, throttle: float) -> Array:
	var m = FlightModel.new()
	m.state.position = Vector3(0, 2000, 0)
	m.state.velocity = Vector3(0, 0, speed)
	var ci = ControlInputs.new()
	ci.throttle = throttle
	return [m, ci]


func _run(rig: Array, seconds: float) -> void:
	for i in int(round(seconds / DT)):
		(rig[0] as RefCounted).step(rig[1], DT)


func _alt(rig: Array) -> float:
	return ((rig[0] as RefCounted).state.position as Vector3).y


## ① 零输入 10 秒:无 NaN、速度有界、不发散
func test_zero_input_no_divergence() -> void:
	var rig := _cruise(150.0, 0.0)
	_run(rig, 10.0)
	var st = (rig[0] as RefCounted).state
	Harness.assert_true((st.velocity as Vector3).is_finite(), "速度有限(无 NaN)")
	Harness.assert_true((st.position as Vector3).is_finite(), "位置有限(无 NaN)")
	var spd: float = (st.velocity as Vector3).length()
	Harness.assert_true(spd < 400.0, "速度有界(不发散), got %.1f" % spd)


## ② 手放开 = 航迹保持:10 秒内速度、高度、过载都不动(以前漏了重力的垂直分量,会一路往上爬)
func test_hands_off_holds_the_path() -> void:
	var rig := _cruise(250.0, 0.42)
	_run(rig, 10.0)
	var m: RefCounted = rig[0]
	var snap: Dictionary = m.get_debug_snapshot()
	Harness.assert_true(absf(float(snap.speed_ms) - 250.0) < 10.0, "巡航速度保持(250 → %.1f)" % float(snap.speed_ms))
	var drift: float = _alt(rig) - 2000.0
	Harness.assert_true(absf(drift) < 30.0, "手放开高度保持(10s 漂 %.0fm)" % drift)
	Harness.assert_almost_eq(float(snap.load_factor), 1.0, 0.15, "平飞过载 ≈ 1G")
	Harness.assert_true(absf(float(snap.bank_deg)) < 1.0, "没有坡度(%.1f°)" % float(snap.bank_deg))


## ③ 低速撑不住:零油门、40m/s,升力不够抵消重力,必须往下掉(不是悬着也不是往上爬)
func test_too_slow_to_hold_altitude_sinks() -> void:
	var rig := _cruise(40.0, 0.0)
	_run(rig, 1.0)
	var vy: float = ((rig[0] as RefCounted).state.velocity as Vector3).y
	Harness.assert_true(vy < -3.0, "低速零油门 1s 后在往下掉(vy = %.1f)" % vy)
	Harness.assert_true(vy > -9.5, "但升力还托着一部分,没有全按 g 掉(vy = %.1f)" % vy)


## ④ 持续满杆转弯一定掉速:诱导阻力 ∝ 过载²(军用推力满)
func test_sustained_turn_bleeds_speed() -> void:
	var rig := _cruise(250.0, 1.0)
	(rig[1] as RefCounted).turn = 1.0
	_run(rig, 6.0)
	var spd: float = float((rig[0] as RefCounted).get_debug_snapshot().speed_ms)
	Harness.assert_true(spd < 215.0, "满杆转 6s 掉了 35m/s 以上(剩 %.0f)" % spd)


## ⑤ 加力是按秒计的资源:烧完熄火,要充到 1/4 才能再点
func test_afterburner_is_a_timed_resource() -> void:
	var rig := _cruise(250.0, 0.42)
	var m: RefCounted = rig[0]
	var ci: RefCounted = rig[1]
	ci.afterburner = true
	var t_out := -1.0
	var t_relit := -1.0
	for i in int(20.0 / DT):
		m.step(ci, DT)
		if t_out < 0.0 and not bool(m.ab_on):
			t_out = float(i) * DT
		if t_out >= 0.0 and t_relit < 0.0 and bool(m.ab_on):
			t_relit = float(i) * DT - t_out
	Harness.assert_true(t_out > 7.5 and t_out < 8.5, "一条加力烧约 8s(实际 %.1fs)" % t_out)
	Harness.assert_true(t_relit > 3.5 and t_relit < 4.5, "熄火后充 4s(到 1/4)才能再点(实际 %.1fs)" % t_relit)
	Harness.assert_true(absf(float(m.get_debug_snapshot().speed_ms) - 250.0) > 40.0, "加力真的在加速")
	# 松手回充:16s 回满
	ci.afterburner = false
	_run(rig, 17.0)
	Harness.assert_almost_eq(float(m.ab_fuel), 1.0, 0.02, "不开加力 16s 回满")


## ⑥ 减速板:掉速更快,转向率 +20%(参照 Metalstorm)
func test_brake_slows_and_sharpens_the_turn() -> void:
	var plain := _cruise(320.0, 0.42)
	var braked := _cruise(320.0, 0.42)
	(braked[1] as RefCounted).brake = true
	_run(plain, 3.0)
	_run(braked, 3.0)
	var v_plain: float = float((plain[0] as RefCounted).get_debug_snapshot().speed_ms)
	var v_brake: float = float((braked[0] as RefCounted).get_debug_snapshot().speed_ms)
	Harness.assert_true(v_plain - v_brake > 15.0, "3s 里刹车比不刹车多掉 15m/s 以上(%.0f 对 %.0f)" % [v_plain, v_brake])
	var rate := []
	for braking in [false, true]:
		var rig := _cruise(320.0, 1.0)
		(rig[1] as RefCounted).turn = 1.0
		(rig[1] as RefCounted).brake = braking
		var peak := 0.0
		for i in int(1.5 / DT):
			(rig[0] as RefCounted).step(rig[1], DT)
			if i > 30:
				peak = maxf(peak, rad_to_deg(float((rig[0] as RefCounted).turn_rate)))
		rate.append(peak)
	# 过载正好 +20%;转向率还会再高一点,因为刹车同时在掉速
	Harness.assert_true(float(rate[1]) > float(rate[0]) * 1.17 and float(rate[1]) < float(rate[0]) * 1.32,
		"刹车时转向率 +20%% 以上(%.1f → %.1f°/s)" % [float(rate[0]), float(rate[1])])


## ⑦ 高空空气稀,同样的速度转不动(可用过载随动压掉)
func test_thin_air_turns_less() -> void:
	var rate := []
	for alt in [2000.0, 11000.0]:
		var m = FlightModel.new()
		m.state.position = Vector3(0, alt, 0)
		m.state.velocity = Vector3(0, 0, 250.0)
		var ci = ControlInputs.new()
		ci.throttle = 1.0
		ci.turn = 1.0
		var peak := 0.0
		for i in int(1.5 / DT):
			m.step(ci, DT)
			if i > 30:
				peak = maxf(peak, rad_to_deg(float(m.turn_rate)))
		rate.append(peak)
	Harness.assert_true(float(rate[1]) < float(rate[0]) * 0.8, "11km 高度的转向率明显低于 2km(%.1f 对 %.1f°/s)" % [float(rate[1]), float(rate[0])])
