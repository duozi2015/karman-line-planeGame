# res://tests/test_manoeuvre.gd
## M1 — 操纵:A/D 横滚(角速度指令、桶滚、松手回平、带杆保持坡度)、压坡度 + 拉杆转弯、倒飞是推杆、
## 转向通道(AI / 鼠标用的协调转弯)、转向率随空速有峰值、拉杆推杆、低速还有舵效、阶跃输入是平滑的。
## 方向契约在这里锁"action → 模型"这一半:pull 拉杆抬头、roll 右滚、turn 右转。
## 判左右一律用真实世界的右(机头朝 +Z、+Y 朝上时右翼在 −X),不看机体 +X。
## "键位 → action"那一半(S 拉杆、W 推杆、A/D 横滚)在 test_input_contract.gd。

extends RefCounted

const Harness = preload("res://tests/test_harness.gd")
const FlightModel = preload("res://scripts/core/flight_model.gd")
const ControlInputs = preload("res://scripts/core/control_inputs.gd")
const DT := 1.0 / 60.0
const RIGHT0 := Vector3(-1.0, 0.0, 0.0)       # 机头朝 +Z、+Y 朝上时的"右"(右手系:右 = 前 × 上)


func _cruise(speed: float = 250.0, throttle: float = 1.0) -> Array:
	var m = FlightModel.new()
	m.state.position = Vector3(0, 2000, 0)
	m.state.velocity = Vector3(0, 0, speed)
	var ci = ControlInputs.new()
	ci.throttle = throttle
	return [m, ci]


func _run(rig: Array, seconds: float) -> void:
	for i in int(round(seconds / DT)):
		(rig[0] as RefCounted).step(rig[1], DT)


func _fwd(rig: Array) -> Vector3:
	return ((rig[0] as RefCounted).state.basis as Basis) * Vector3(0.0, 0.0, 1.0)


func _up(rig: Array) -> Vector3:
	return ((rig[0] as RefCounted).state.basis as Basis) * Vector3(0.0, 1.0, 0.0)


## 真实世界的"右翼矢量" = −basis.x:机体是右手系(+Z 机头、+Y 朝上),右翼在 −X。
## 以前这些测试拿 up.x / fwd.x > 0 当"朝右",那是镜像的约定(2026-12-20 用户指出按 D 实际向左滚)。
func _right_wing(rig: Array) -> Vector3:
	return ((rig[0] as RefCounted).state.basis as Basis) * RIGHT0


## 朝世界右方的分量(平飞时机头朝 +Z,右翼一侧是 −X)
func _rightward(v: Vector3) -> float:
	return v.dot(RIGHT0)


## 满杆转弯,取 0.5s 之后的转向率峰值(°/s)
func _peak_turn_rate(rig: Array, seconds: float) -> float:
	(rig[1] as RefCounted).turn = 1.0
	var peak := 0.0
	for i in int(seconds / DT):
		(rig[0] as RefCounted).step(rig[1], DT)
		if i > 30:
			peak = maxf(peak, rad_to_deg(float((rig[0] as RefCounted).turn_rate)))
	return peak


## ① 拉杆抬头:杆量 +0.5 一步之后绕机体 X 的角速度为负(抬头)
func test_pull_raises_the_nose() -> void:
	var rig := _cruise(150.0, 0.5)
	(rig[1] as RefCounted).pitch = 0.5
	(rig[0] as RefCounted).step(rig[1], DT)
	var wx: float = ((rig[0] as RefCounted).state.angular_velocity as Vector3).x
	Harness.assert_true(wx < 0.0, "拉杆 → 抬头(ωx < 0), got %.4f" % wx)


## ② 转向通道(AI / 鼠标用;键盘 A/D 不走这条)是协调转弯:自动压到右坡度、航向右转、高度不掉
func test_turn_stick_is_a_coordinated_level_turn() -> void:
	var rig := _cruise()
	(rig[1] as RefCounted).turn = 1.0
	_run(rig, 2.0)
	var m: RefCounted = rig[0]
	Harness.assert_true(float(m.bank) > deg_to_rad(60.0), "转向杆满 2s 压到右坡度(%.0f°)" % rad_to_deg(float(m.bank)))
	Harness.assert_true(_rightward(_up(rig)) > 0.1, "右坡度:机背朝右(up·右 = %.2f)" % _rightward(_up(rig)))
	Harness.assert_true(_rightward(_fwd(rig)) > 0.3, "航向右转(fwd·右 = %.2f)" % _rightward(_fwd(rig)))
	var drift: float = ((m.state.position as Vector3).y - 2000.0)
	Harness.assert_true(absf(drift) < 25.0, "协调转弯不掉高度(2s 漂 %.0fm)" % drift)
	var rate: float = rad_to_deg(float(m.turn_rate))
	Harness.assert_true(rate > 15.0, "250m/s 满杆转向率在 15°/s 以上(%.0f°/s)" % rate)


## ③ 转向率随空速有峰值:理想速度附近最高,慢了升力不够、快了过载受限
func test_turn_rate_peaks_near_ideal_speed() -> void:
	var rate := []
	for v in [120.0, 250.0, 420.0]:
		rate.append(_peak_turn_rate(_cruise(v), 1.5))
	Harness.assert_true(float(rate[1]) > 20.0, "理想速度附近转向率 > 20°/s(%.1f)" % float(rate[1]))
	Harness.assert_true(float(rate[1]) > float(rate[0]) * 1.3, "比 120m/s 时快 30%% 以上(120: %.1f)" % float(rate[0]))
	Harness.assert_true(float(rate[1]) > float(rate[2]) * 1.3, "比 420m/s 时快 30%% 以上(420: %.1f)" % float(rate[2]))


## ④ 小杆量是小转弯:转向杆有指数曲线,不是一碰就满坡度
func test_small_turn_input_is_a_small_turn() -> void:
	var rig := _cruise()
	(rig[1] as RefCounted).turn = 0.2
	_run(rig, 2.0)
	var bank: float = rad_to_deg(float((rig[0] as RefCounted).bank))
	var full_rig := _cruise()
	(full_rig[1] as RefCounted).turn = 1.0
	_run(full_rig, 2.0)
	var full: float = rad_to_deg(float((full_rig[0] as RefCounted).bank))
	Harness.assert_true(bank > 5.0 and bank < 45.0, "20%% 杆量 → 坡度在 5°~45°(实际 %.0f°)" % bank)
	Harness.assert_true(bank < full * 0.6, "20%% 杆量的坡度不到满杆的六成(%.0f° 对 %.0f°)" % [bank, full])


## ⑤ 拉杆爬、推杆俯冲;机头领先航迹(迎角为正)
func test_pull_climbs_push_dives() -> void:
	var up_rig := _cruise()
	(up_rig[1] as RefCounted).pitch = 1.0
	_run(up_rig, 1.0)
	Harness.assert_true(_fwd(up_rig).y > 0.2, "满拉杆 1s 机头朝上(fwd.y = %.2f)" % _fwd(up_rig).y)
	var g: float = float((up_rig[0] as RefCounted).get_debug_snapshot().load_factor)
	Harness.assert_true(g > 8.0, "满拉杆拉出 8G 以上(%.1fG)" % g)
	var alpha: float = float((up_rig[0] as RefCounted).get_debug_snapshot().alpha_deg)
	Harness.assert_true(alpha > 0.5, "机头领先航迹(迎角 %.1f°)" % alpha)
	var down_rig := _cruise()
	(down_rig[1] as RefCounted).pitch = -1.0
	_run(down_rig, 1.0)
	Harness.assert_true(_fwd(down_rig).y < -0.08, "满推杆 1s 机头朝下(fwd.y = %.2f)" % _fwd(down_rig).y)


## ⑥ 压坡度 + 拉杆 = 转弯:向低翼方向转(机体系里生效),不是朝世界上方爬升
func test_banked_pull_turns_toward_the_low_wing() -> void:
	var rig := _cruise()
	var m: RefCounted = rig[0]
	(rig[1] as RefCounted).roll = 1.0
	_run(rig, 0.35)                                               # 先手动滚到约 80° 右坡度
	var b0: float = rad_to_deg(float(m.bank))
	(rig[1] as RefCounted).roll = 0.0
	(rig[1] as RefCounted).pitch = 1.0                            # 松开滚转、满拉杆
	_run(rig, 0.5)
	var f: Vector3 = _fwd(rig)
	Harness.assert_true(b0 > 60.0, "前提:拉杆前已经在右坡度(%.0f°)" % b0)
	Harness.assert_true(_rightward(f) > 0.1, "右滚拉杆向右转(fwd·右 = %.2f)" % _rightward(f))
	Harness.assert_true(f.y < 0.3, "不是朝世界上方爬升(fwd.y = %.2f)" % f.y)


## ⑦ A/D 横滚:机背转向右,松手后自己回平
func test_manual_roll_right_and_level_off() -> void:
	var rig := _cruise()
	var m: RefCounted = rig[0]
	(rig[1] as RefCounted).roll = 1.0
	_run(rig, 0.3)
	Harness.assert_true(_right_wing(rig).y < -0.3, "D 按住 0.3s 右滚:右翼下沉(右翼 y = %.2f)" % _right_wing(rig).y)
	var b0: float = absf(rad_to_deg(float(m.bank)))
	(rig[1] as RefCounted).roll = 0.0
	_run(rig, 6.0)
	Harness.assert_true(b0 > 30.0 and absf(rad_to_deg(float(m.bank))) < 5.0,
		"松手 6s 内回平(松手时 %.0f° → %.1f°)" % [b0, rad_to_deg(float(m.bank))])


## ⑧ 低速还有舵效:机头一直在动、不发散;60m/s 报失速
func test_low_speed_stays_controllable_and_reports_stall() -> void:
	var rig := _cruise(120.0, 1.0)
	(rig[1] as RefCounted).pitch = 1.0
	var dirs: Array[Vector3] = []
	for i in 90:
		(rig[0] as RefCounted).step(rig[1], DT)
		dirs.append(_fwd(rig))
	var rot := 0.0
	for i in range(1, dirs.size()):
		rot += dirs[i].angle_to(dirs[i - 1])
	Harness.assert_true(rot > 0.2, "120m/s 满拉杆机头持续转动(rot %.2f rad)" % rot)
	var st = (rig[0] as RefCounted).state
	Harness.assert_true((st.velocity as Vector3).is_finite() and (st.position as Vector3).is_finite(), "没有 NaN")
	var slow := _cruise(60.0, 0.0)
	_run(slow, 1.0)
	Harness.assert_true(bool((slow[0] as RefCounted).stall), "60m/s 报失速")


## ⑨ 阶跃输入不生硬:满杆第一步的坡度变化远小于一整档,机头角速度有上限
func test_step_input_is_smoothed() -> void:
	var rig := _cruise()
	var m: RefCounted = rig[0]
	(rig[1] as RefCounted).turn = 1.0
	_run(rig, 0.1)
	var b01: float = absf(rad_to_deg(float(m.bank)))
	Harness.assert_true(b01 < 30.0, "D 按下 0.1s 坡度不到 30°(实际 %.1f°)—— 滚转率有上限,再加上控制器的按键斜坡" % b01)
	(rig[1] as RefCounted).pitch = 1.0
	(rig[1] as RefCounted).turn = 0.0
	var worst := 0.0
	for i in 60:
		m.step(rig[1], DT)
		worst = maxf(worst, ((m.state.angular_velocity as Vector3).length()))
	Harness.assert_true(worst < 4.5, "机头角速度不超过上限(最大 %.1f rad/s)" % worst)


## ⑩ 横滚是角速度指令:按住 D 2.6s 一直朝同一个方向滚(接近两圈,中途不反向)—— 桶滚。
##    (按 2.6s 是为了能区分旧实现:旧实现按住 2.2s 以后目标坡度跑到飞机身后,会反向滚回来)
func test_roll_held_keeps_rolling_the_same_way() -> void:
	var rig := _cruise()
	var m: RefCounted = rig[0]
	(rig[1] as RefCounted).roll = 1.0
	var prev: float = float(m.bank)
	var total := 0.0
	var worst := 0.0                       # 最"倒退"的单步(度)
	for i in int(2.6 / DT):
		m.step(rig[1], DT)
		var d := rad_to_deg(wrapf(float(m.bank) - prev, -PI, PI))
		total += d
		worst = minf(worst, d)
		prev = float(m.bank)
	Harness.assert_true(total > 600.0, "按住 D 2.6s 累计滚转 %.0f°(应接近两圈)" % total)
	Harness.assert_true(worst > -0.5, "中途不该反向(最倒退的一步 %.2f°)" % worst)


## ⑪ 压坡度后带杆转弯:坡度保持住(不自动回平),航向一直在变
func test_bank_is_held_while_pulling() -> void:
	var rig := _cruise()
	var m: RefCounted = rig[0]
	(rig[1] as RefCounted).roll = 1.0
	_run(rig, 0.3)
	(rig[1] as RefCounted).roll = 0.0
	(rig[1] as RefCounted).pitch = 1.0
	var b0: float = rad_to_deg(float(m.bank))
	_run(rig, 3.0)
	var b1: float = rad_to_deg(float(m.bank))
	Harness.assert_true(b0 > 50.0, "前提:已经压到右坡度(%.0f°)" % b0)
	Harness.assert_true(absf(b1) > 45.0, "带杆转 3s 坡度还在(%.0f° → %.0f°),没有自动回平" % [b0, b1])
	Harness.assert_true(_rightward(_fwd(rig)) > 0.5, "航向大幅右转(fwd·右 = %.2f)" % _rightward(_fwd(rig)))


## ⑫ 倒飞(坡度过 90°)是推杆维持,不是朝机腹方向拉满过载
func test_inverted_flight_pushes_instead_of_yanking() -> void:
	var rig := _cruise()
	var m: RefCounted = rig[0]
	(rig[1] as RefCounted).roll = 1.0
	_run(rig, 0.75)                                       # 约 186°:接近倒飞
	(rig[1] as RefCounted).roll = 0.0
	_run(rig, 0.3)
	var load: float = float(m.get_debug_snapshot().load_factor)
	Harness.assert_true(absf(rad_to_deg(float(m.bank))) > 120.0, "前提:还在倒飞一侧(%.0f°)" % rad_to_deg(float(m.bank)))
	Harness.assert_true(load < -0.3 and load > -3.5, "倒飞时过载是负的(推杆),量级 1~3G(实际 %.2fG)" % load)


## ⑬ 真实世界的左右(2026-12-20 用户指出按 D 实际向左滚)。以前整套按"机体 +X 是右翼"来判,而 +X 其实是左翼:
##    这些断言当年都是绿的,画面上却是反的。roll 为正 → 右翼下沉、坡度为正;roll 为负 → 左翼下沉。
func test_roll_right_lowers_the_right_wing_and_roll_left_the_left_wing() -> void:
	var rig := _cruise()
	(rig[1] as RefCounted).roll = 1.0
	_run(rig, 0.3)
	Harness.assert_true(_right_wing(rig).y < -0.3, "roll=+1 0.3s:右翼矢量朝下(y = %.2f)" % _right_wing(rig).y)
	Harness.assert_true(_up(rig).x < -0.3, "roll=+1 0.3s:机背转向右翼一侧(−X)(up.x = %.2f)" % _up(rig).x)
	Harness.assert_true(float((rig[0] as RefCounted).bank) > 0.0, "roll=+1:坡度为正(右坡度)")
	var left := _cruise()
	(left[1] as RefCounted).roll = -1.0
	_run(left, 0.3)
	Harness.assert_true(_right_wing(left).y > 0.3, "roll=−1 0.3s:右翼朝上 = 左翼下沉(y = %.2f)" % _right_wing(left).y)
	Harness.assert_true(float((left[0] as RefCounted).bank) < 0.0, "roll=−1:坡度为负(左坡度)")
	_run(left, 1.0)                                              # 松手:飞行计算机顺着坡度缓缓转
	Harness.assert_true(_rightward(_fwd(left)) < -0.01, "左坡度松手:向左转(fwd·右 = %.3f)" % _rightward(_fwd(left)))


## ⑭ 转向通道 / 偏航为正 = 向右(AI 和鼠标操纵走这两条;以前也是反的:右舵往左偏)
func test_turn_and_yaw_positive_steer_right() -> void:
	var rig := _cruise()
	(rig[1] as RefCounted).yaw = 1.0
	_run(rig, 1.0)
	Harness.assert_true(_rightward(_fwd(rig)) > 0.005, "yaw=+1 1s:机头偏向右(fwd·右 = %.3f)" % _rightward(_fwd(rig)))
	var neg := _cruise()
	(neg[1] as RefCounted).yaw = -1.0
	_run(neg, 1.0)
	Harness.assert_true(_rightward(_fwd(neg)) < -0.005, "yaw=−1 1s:机头偏向左(fwd·右 = %.3f)" % _rightward(_fwd(neg)))
	var turn := _cruise()
	(turn[1] as RefCounted).turn = -1.0
	_run(turn, 2.0)
	Harness.assert_true(_rightward(_fwd(turn)) < -0.3, "turn=−1 2s:向左转(fwd·右 = %.2f)" % _rightward(_fwd(turn)))
	Harness.assert_true(float((turn[0] as RefCounted).bank) < 0.0, "turn=−1:左坡度")


## ⑮ 太空里同一套符号(RCS):roll 为正右翼下沉,yaw / turn 为正机头偏向右。
##    (太空层的 RCS 每步从零起算再插值,有效角速度只有目标值的约 8%:横滚约 0.18 rad/s、偏航约 0.04 rad/s,
##     所以这里转 1.5s 才看得清。那是太空层原有的调校,这次只改了符号。)func test_space_rcs_uses_the_same_left_right_signs() -> void:
	var m = FlightModel.new()
	m.state.position = Vector3(0, 36000000.0, 0)      # 同步轨道高度:动压为 0,只有 RCS
	m.state.velocity = Vector3(0, 0, 3079.0)
	var ci = ControlInputs.new()
	ci.roll = 1.0
	for i in 90:
		m.step(ci, DT)
	var wing: Vector3 = (m.state.basis as Basis) * RIGHT0
	Harness.assert_true(wing.y < -0.1, "太空 roll=+1 1.5s:右翼朝下(y = %.2f)" % wing.y)
	for setting in [["yaw", 1.0, true], ["yaw", -1.0, false], ["turn", 1.0, true]]:
		var n = FlightModel.new()
		n.state.position = Vector3(0, 36000000.0, 0)
		n.state.velocity = Vector3(0, 0, 3079.0)
		var c = ControlInputs.new()
		c.set(setting[0], setting[1])
		for i in 90:
			n.step(c, DT)
		var f: Vector3 = (n.state.basis as Basis) * Vector3(0.0, 0.0, 1.0)
		var rw := f.dot(RIGHT0)
		if setting[2]:
			Harness.assert_true(rw > 0.03, "太空 %s=+1 1.5s:机头偏向右(f·右 = %.3f)" % [setting[0], rw])
		else:
			Harness.assert_true(rw < -0.03, "太空 %s=−1 1.5s:机头偏向左(f·右 = %.3f)" % [setting[0], rw])
