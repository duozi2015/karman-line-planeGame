# res://tests/test_g_effects.gd
## M1 — G 效应:黑视要"持续"大过载才累积、松杆会退、负过载出红视、真空里没有。
## 这里只锁模型输出的强度(0..1);暗角 / 染色画面在 HUD 重做时接(M3),相机抖动已经接了。

extends RefCounted
const Harness = preload("res://tests/test_harness.gd")
const FlightModel = preload("res://scripts/core/flight_model.gd")
const ControlInputs = preload("res://scripts/core/control_inputs.gd")
const DT := 1.0 / 60.0


func _cruise(speed: float = 250.0, throttle: float = 1.0) -> Array:
	var m = FlightModel.new()
	m.state.position = Vector3(0, 2000, 0)
	m.state.velocity = Vector3(0, 0, speed)
	var ci = ControlInputs.new()
	ci.throttle = throttle
	return [m, ci]


## 跑 seconds 秒,返回 [黑视峰值, 黑视终值, 最大过载]
func _run(rig: Array, seconds: float) -> Array:
	var peak := 0.0
	var load := 0.0
	for i in int(round(seconds / DT)):
		(rig[0] as RefCounted).step(rig[1], DT)
		var snap: Dictionary = (rig[0] as RefCounted).get_debug_snapshot()
		peak = maxf(peak, float(snap.blackout_intensity))
		load = maxf(load, float(snap.load_factor))
	return [peak, float((rig[0] as RefCounted).get_debug_snapshot().blackout_intensity), load]


func _black(rig: Array) -> float:
	return float((rig[0] as RefCounted).get_debug_snapshot().blackout_intensity)


func _red(rig: Array) -> float:
	return float((rig[0] as RefCounted).get_debug_snapshot().redout_intensity)


## ① 平飞永远不黑
func test_hands_off_never_blacks_out() -> void:
	var r := _run(_cruise(250.0, 0.42), 10.0)
	Harness.assert_true(float(r[0]) < 0.01, "手放开 10s 黑视峰值 %.2f" % float(r[0]))


## ② 半杆(约 6.8G)转 8 秒:在起累点(8.1G)以下,不累积
func test_half_stick_for_8s_does_not_black_out() -> void:
	var rig := _cruise()
	(rig[1] as RefCounted).turn = 0.5
	var r := _run(rig, 8.0)
	Harness.assert_true(float(r[0]) < 0.05, "半杆转 8s 黑视峰值 %.2f(最大 %.1fG)" % [float(r[0]), float(r[2])])


## ③ 持续满过载(加力 + 满杆,过载一直在 10G 以上):两三秒到一半,五秒左右接近全黑
func test_sustained_max_g_blacks_out() -> void:
	var rig := _cruise(260.0)
	(rig[1] as RefCounted).turn = 1.0
	(rig[1] as RefCounted).afterburner = true
	var t_half := -1.0
	var t_full := -1.0
	for i in int(7.0 / DT):
		(rig[0] as RefCounted).step(rig[1], DT)
		var b := _black(rig)
		if t_half < 0.0 and b >= 0.5:
			t_half = float(i) * DT
		if t_full < 0.0 and b >= 0.95:
			t_full = float(i) * DT
	Harness.assert_true(t_half > 1.5 and t_half < 4.0, "加力满杆:黑视到一半用时 %.2fs(应在 1.5~4s)" % t_half)
	Harness.assert_true(t_full > 3.5 and t_full < 7.0, "加力满杆:接近全黑用时 %.2fs(应在 3.5~7s)" % t_full)


## ④ 短促拉一下不会黑:满拉杆 0.5s 就松(黑视明显低于一半)
func test_a_short_pull_does_not_black_out() -> void:
	var rig := _cruise()
	(rig[1] as RefCounted).pitch = 1.0
	var peak := 0.0
	for i in 30:
		(rig[0] as RefCounted).step(rig[1], DT)
		peak = maxf(peak, _black(rig))
	Harness.assert_true(peak < 0.35, "满拉杆 0.5s 黑视峰值 %.2f(应明显低于一半)" % peak)


## ⑤ 松杆会退:黑视之后全部松开,2 秒内退干净
func test_blackout_clears_after_easing_off() -> void:
	var rig := _cruise(260.0)
	(rig[1] as RefCounted).turn = 1.0
	(rig[1] as RefCounted).afterburner = true
	for i in int(6.0 / DT):
		(rig[0] as RefCounted).step(rig[1], DT)
	var before := _black(rig)
	(rig[1] as RefCounted).turn = 0.0
	(rig[1] as RefCounted).afterburner = false
	for i in int(2.0 / DT):
		(rig[0] as RefCounted).step(rig[1], DT)
	Harness.assert_true(before > 0.9, "前提:已经黑视(%.2f)" % before)
	Harness.assert_true(_black(rig) < 0.05, "松杆 2s 后黑视退到 %.2f" % _black(rig))


## ⑥ 推杆出红视,松杆退
func test_push_causes_redout_then_clears() -> void:
	var rig := _cruise()
	(rig[1] as RefCounted).pitch = -1.0
	var peak := 0.0
	for i in int(1.5 / DT):
		(rig[0] as RefCounted).step(rig[1], DT)
		peak = maxf(peak, _red(rig))
	Harness.assert_true(peak > 0.5, "满推杆 1.5s 红视峰值 %.2f" % peak)
	(rig[1] as RefCounted).pitch = 0.0
	for i in int(1.0 / DT):
		(rig[0] as RefCounted).step(rig[1], DT)
	Harness.assert_true(_red(rig) < 0.05, "松杆 1s 后红视退到 %.2f" % _red(rig))


## ⑦ 真空里没有气动过载:300km 轨道上怎么拉都不黑不红
func test_space_has_no_g_effects() -> void:
	var rig := _cruise(3000.0, 0.0)
	(rig[0] as RefCounted).state.position = Vector3(0, 300000.0, 0)
	(rig[1] as RefCounted).pitch = 1.0
	(rig[1] as RefCounted).turn = 1.0
	var r := _run(rig, 5.0)
	Harness.assert_true(float(r[0]) < 0.01 and _red(rig) < 0.01, "300km 轨道:黑视 %.2f 红视 %.2f" % [float(r[0]), _red(rig)])
