# res://tools/flight_probe.gd
## M1 飞行包线探针(无头):用脚本驾驶飞行模型,把验收要看的数字直接打出来 ——
## 手放开稳不稳、转向率随空速怎么变、持续转弯掉多少速、加力能烧几秒、刹车多管用、横滚多快、低速什么表现。
## 纯逻辑,不加载场景。用法:bash tools/run_flight_probe.sh
extends SceneTree

const FM = preload("res://scripts/core/flight_model.gd")
const CI = preload("res://scripts/core/control_inputs.gd")
const DT := 1.0 / 60.0

var _done := false


func _process(_delta: float) -> bool:
	if _done:
		return true
	_done = true
	_hands_off()
	_turn_table()
	_sustained_turn()
	_pull_up()
	_afterburner()
	_brake()
	_roll()
	_low_speed()
	_g_effects()
	print("PROBE: DONE")
	quit(0)
	return true


## 平飞起始:默认 2km、250m/s、油门 0.42
func _cruise(speed: float = 250.0, throttle: float = 0.42, alt: float = 2000.0) -> Dictionary:
	var m = FM.new()
	m.state.position = Vector3(0, alt, 0)
	m.state.velocity = Vector3(0, 0, speed)
	m.state.basis = Basis.IDENTITY
	var ci = CI.new()
	ci.throttle = throttle
	return {"m": m, "ci": ci}


func _run(rig: Dictionary, seconds: float) -> void:
	var n := int(round(seconds / DT))
	for i in n:
		(rig["m"] as RefCounted).step(rig["ci"], DT)


func _snap(rig: Dictionary) -> Dictionary:
	return (rig["m"] as RefCounted).get_debug_snapshot()


func _fwd(rig: Dictionary) -> Vector3:
	return ((rig["m"] as RefCounted).state.basis as Basis) * Vector3(0.0, 0.0, 1.0)


func _hands_off() -> void:
	print("\n== 手放开 10s(2km · 250m/s · 油门 0.42)")
	var rig := _cruise()
	_run(rig, 10.0)
	var s: Dictionary = _snap(rig)
	print("   速度 %.0f → %.0f m/s · 高度变化 %+.0fm · 过载 %.2fG · 坡度 %+.1f°" % [250.0, float(s.speed_ms),
			(rig["m"] as RefCounted).state.position.y - 2000.0, float(s.load_factor), float(s.bank_deg)])


func _turn_table() -> void:
	print("\n== 满杆协调转弯:转向率随空速(2km · 各飞 2s,取 0.5s 后的峰值)")
	print("   空速   转向率    过载    坡度    2s 内高度变化   2s 后空速")
	for v in [100.0, 140.0, 180.0, 220.0, 260.0, 300.0, 360.0, 420.0]:
		var rig := _cruise(v, 1.0)
		(rig["ci"] as RefCounted).turn = 1.0
		var peak := 0.0
		var load := 0.0
		for i in int(2.0 / DT):
			(rig["m"] as RefCounted).step(rig["ci"], DT)
			if i > 30:
				peak = maxf(peak, rad_to_deg(float((rig["m"] as RefCounted).turn_rate)))
				load = maxf(load, float((rig["m"] as RefCounted).load_factor))
		var s: Dictionary = _snap(rig)
		print("   %4.0f   %5.1f°/s   %4.1fG   %5.1f°   %+8.0fm      %4.0f" % [v, peak, load, float(s.bank_deg),
				(rig["m"] as RefCounted).state.position.y - 2000.0, float(s.speed_ms)])
	print("   理想转向速度 %.0f m/s" % float(_snap(_cruise()).ideal_speed_ms))


func _sustained_turn() -> void:
	for mode in ["军用推力满", "加力"] :
		print("\n== 持续满杆转弯 10s(250m/s 起 · %s)" % mode)
		var rig := _cruise(250.0, 1.0)
		(rig["ci"] as RefCounted).turn = 1.0
		if mode == "加力":
			(rig["ci"] as RefCounted).afterburner = true
		var line := "   "
		for t in 10:
			_run(rig, 1.0)
			var s: Dictionary = _snap(rig)
			line += "%ds: %.0fm/s %.0f°/s %.1fG  |  " % [t + 1, float(s.speed_ms), rad_to_deg(float((rig["m"] as RefCounted).turn_rate)), float(s.load_factor)]
		print(line)


func _pull_up() -> void:
	print("\n== 满拉杆(250m/s · 油门 1.0)")
	var rig := _cruise(250.0, 1.0)
	(rig["ci"] as RefCounted).pitch = 1.0
	var t20 := -1.0
	var peak := 0.0
	for i in int(4.0 / DT):
		(rig["m"] as RefCounted).step(rig["ci"], DT)
		peak = maxf(peak, float((rig["m"] as RefCounted).load_factor))
		if t20 < 0.0 and rad_to_deg(asin(clampf(_fwd(rig).y, -1.0, 1.0))) >= 20.0:
			t20 = float(i) * DT
	print("   机头抬到 +20° 用时 %.2fs · 峰值过载 %.1fG · 4s 后速度 %.0fm/s" % [t20, peak, float(_snap(rig).speed_ms)])


func _afterburner() -> void:
	print("\n== 加力(250m/s 起 · 油门 0.42 · 一直按着)")
	var rig := _cruise()
	(rig["ci"] as RefCounted).afterburner = true
	var t_out := -1.0
	var t_relit := -1.0
	var v_out := 0.0
	for i in int(30.0 / DT):
		(rig["m"] as RefCounted).step(rig["ci"], DT)
		var on: bool = (rig["m"] as RefCounted).ab_on
		if t_out < 0.0 and not on:
			t_out = float(i) * DT
			v_out = float(_snap(rig).speed_ms)
		if t_out >= 0.0 and t_relit < 0.0 and on:
			t_relit = float(i) * DT - t_out
	print("   烧了 %.1fs 熄火(速度 %.0f m/s,平均 +%.1f m/s²)· 熄火后 %.1fs 可以再点" % [t_out, v_out, (v_out - 250.0) / maxf(t_out, 0.01), t_relit])


func _brake() -> void:
	print("\n== 减速板(320m/s · 油门 0.42)")
	for braking in [false, true]:
		var rig := _cruise(320.0)
		(rig["ci"] as RefCounted).brake = braking
		_run(rig, 3.0)
		print("   %s:3s 后 %.0f m/s" % ["刹车  " if braking else "不刹车", float(_snap(rig).speed_ms)])
	for braking in [false, true]:
		var rig := _cruise(320.0, 1.0)
		(rig["ci"] as RefCounted).brake = braking
		(rig["ci"] as RefCounted).turn = 1.0
		var peak := 0.0
		for i in int(2.0 / DT):
			(rig["m"] as RefCounted).step(rig["ci"], DT)
			if i > 30:
				peak = maxf(peak, rad_to_deg(float((rig["m"] as RefCounted).turn_rate)))
		print("   %s:320m/s 满杆转向率 %.1f°/s" % ["刹车  " if braking else "不刹车", peak])


func _roll() -> void:
	print("\n== 横滚(A/D)与坡度")
	var rig := _cruise()
	(rig["ci"] as RefCounted).roll = 1.0
	_run(rig, 0.25)
	var b_rel: float = rad_to_deg(float((rig["m"] as RefCounted).bank))
	# 方向核对:右翼矢量 = −basis.x,它的 y 为负 = 右翼下沉(以前按 D 实际是左翼下沉)
	var wing_y: float = (((rig["m"] as RefCounted).state.basis as Basis) * Vector3(-1.0, 0.0, 0.0)).y
	(rig["ci"] as RefCounted).roll = 0.0
	var t10 := -1.0
	for i in int(8.0 / DT):
		(rig["m"] as RefCounted).step(rig["ci"], DT)
		if t10 < 0.0 and absf(rad_to_deg(float((rig["m"] as RefCounted).bank))) < 10.0:
			t10 = float(i) * DT
	print("   D 按住 0.25s 压到 %.0f° 坡度(右翼矢量 y = %+.2f,负 = 右翼下沉) · 松手(不带杆)%.1fs 回到 10° 以内" % [b_rel, wing_y, t10])
	rig = _cruise(250.0, 1.0)
	(rig["ci"] as RefCounted).roll = 1.0
	_run(rig, 0.32)
	(rig["ci"] as RefCounted).roll = 0.0
	(rig["ci"] as RefCounted).pitch = 1.0
	var peak := 0.0
	var b_end := 0.0
	var turn_total := 0.0
	var prev_fwd := _fwd(rig)
	for i in int(2.0 / DT):
		(rig["m"] as RefCounted).step(rig["ci"], DT)
		peak = maxf(peak, rad_to_deg(float((rig["m"] as RefCounted).turn_rate)))
		turn_total += rad_to_deg(prev_fwd.angle_to(_fwd(rig)))
		prev_fwd = _fwd(rig)
	b_end = rad_to_deg(float((rig["m"] as RefCounted).bank))
	print("   D 按住 0.32s + 满拉杆 2s:转向率峰值 %.0f°/s · 航向变化 %.0f° · 结束时坡度 %.0f°(带杆不回平)" % [peak, turn_total, b_end])
	rig = _cruise()
	(rig["ci"] as RefCounted).roll = 1.0
	var total := 0.0
	var prev := 0.0
	for i in int(1.6 / DT):
		(rig["m"] as RefCounted).step(rig["ci"], DT)
		var b: float = rad_to_deg(float((rig["m"] as RefCounted).bank))
		total += wrapf(b - prev, -180.0, 180.0)
		prev = b
	print("   D 按住 1.6s 累计滚转 %.0f°(桶滚:一路同向)" % total)
	rig = _cruise()
	(rig["ci"] as RefCounted).roll = 1.0
	_run(rig, 0.75)
	(rig["ci"] as RefCounted).roll = 0.0
	_run(rig, 0.3)
	print("   翻到倒飞(坡度 %.0f°)松手:过载 %+.2fG(负 = 推杆维持)" % [rad_to_deg(float((rig["m"] as RefCounted).bank)),
			float(_snap(rig).load_factor)])
	rig = _cruise()
	(rig["ci"] as RefCounted).turn = 1.0
	var t60 := -1.0
	for i in int(2.0 / DT):
		(rig["m"] as RefCounted).step(rig["ci"], DT)
		if t60 < 0.0 and absf(float((rig["m"] as RefCounted).bank)) >= deg_to_rad(60.0):
			t60 = float(i) * DT
	print("   (对照)转向通道 turn=满,AI / 鼠标用:到 60° 坡度 %.2fs(2s 后 %.0f°)" % [t60, float(_snap(rig).bank_deg)])


func _low_speed() -> void:
	print("\n== 低速")
	var rig := _cruise(60.0, 0.0)
	_run(rig, 3.0)
	var s: Dictionary = _snap(rig)
	print("   60m/s 手放开 3s:高度变化 %+.0fm · 失速强度 %.2f · 速度 %.0f" % [(rig["m"] as RefCounted).state.position.y - 2000.0,
			float(s.stall_intensity), float(s.speed_ms)])
	rig = _cruise(130.0, 1.0)
	(rig["ci"] as RefCounted).pitch = 1.0
	var peak := 0.0
	var stall := 0.0
	for i in int(2.0 / DT):
		(rig["m"] as RefCounted).step(rig["ci"], DT)
		peak = maxf(peak, float((rig["m"] as RefCounted).load_factor))
		stall = maxf(stall, float((rig["m"] as RefCounted).stall_intensity))
	print("   130m/s 满拉杆:峰值过载 %.1fG(升力面给不了更多)· 失速强度 %.2f" % [peak, stall])


func _g_effects() -> void:
	print("\n== G 效应(黑视 / 红视,强度 0..1;画面上的暗角 / 染色在 HUD 重做时接)")
	var rig := _cruise(260.0, 1.0)
	(rig["ci"] as RefCounted).turn = 1.0
	(rig["ci"] as RefCounted).afterburner = true
	var t_half := -1.0
	var t_full := -1.0
	var load1 := 0.0                 # 1s 时的过载(坡度已经压满)
	var load_end := 0.0
	for i in int(6.0 / DT):
		(rig["m"] as RefCounted).step(rig["ci"], DT)
		var s: Dictionary = _snap(rig)
		if i == 60:
			load1 = float(s.load_factor)
		load_end = float(s.load_factor)
		if t_half < 0.0 and float(s.blackout_intensity) >= 0.5:
			t_half = float(i) * DT
		if t_full < 0.0 and float(s.blackout_intensity) >= 0.95:
			t_full = float(i) * DT
	print("   加力 + 满杆持续转 6s:过载 %.1f → %.1fG · 黑视到一半 %.2fs · 接近全黑 %.2fs(没到 = -1.00)" % [load1, load_end, t_half, t_full])
	(rig["ci"] as RefCounted).turn = 0.0
	(rig["ci"] as RefCounted).afterburner = false
	var t_clear := -1.0
	for i in int(4.0 / DT):
		(rig["m"] as RefCounted).step(rig["ci"], DT)
		if t_clear < 0.0 and float(_snap(rig).blackout_intensity) < 0.05:
			t_clear = float(i) * DT
	print("   松杆后黑视退净 %.2fs" % t_clear)
	var peak := 0.0
	rig = _cruise(250.0, 1.0)
	(rig["ci"] as RefCounted).turn = 1.0
	for i in int(10.0 / DT):
		(rig["m"] as RefCounted).step(rig["ci"], DT)
		peak = maxf(peak, float(_snap(rig).blackout_intensity))
	print("   军用推力满杆转 10s(不加力):黑视峰值 %.2f · 终值 %.2f(速度掉下去后自己退了)" % [peak, float(_snap(rig).blackout_intensity)])
	rig = _cruise(250.0, 1.0)
	(rig["ci"] as RefCounted).turn = 0.5
	_run(rig, 8.0)
	print("   半杆转 8s:黑视 %.2f(起累点以下不累积)" % float(_snap(rig).blackout_intensity))
	rig = _cruise(250.0, 0.42)
	(rig["ci"] as RefCounted).pitch = -1.0
	_run(rig, 1.5)
	var red_peak := float(_snap(rig).redout_intensity)
	(rig["ci"] as RefCounted).pitch = 0.0
	_run(rig, 1.0)
	print("   满推杆 1.5s:红视 %.2f · 松杆 1s 后 %.2f" % [red_peak, float(_snap(rig).redout_intensity)])
