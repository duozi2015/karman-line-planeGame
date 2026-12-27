# res://tests/test_missile_types.gd
## 导弹分型(用户 2026-12-26 指定,型号表 core/missile_defs.gd):
##   型号表的数字 · 两个战场各自的可用弹种 · P 键循环切换 · 按弹种的锁定锥 / 射程 / 备弹 ·
##   导弹按射程限程 · ATM-02N 的"发射后必须保持锁定,出了范围就直飞、不重锁"。
## 真实场景里的整条链路在 tools/threat_smoke.gd(大气层)和 tools/space_combat_smoke.gd(太空)。

extends RefCounted

const Harness = preload("res://tests/test_harness.gd")
const MissileDefs = preload("res://scripts/core/missile_defs.gd")
const MissileState = preload("res://scripts/core/missile.gd")
const WeaponSystem = preload("res://scripts/core/weapon_system.gd")

const DT := 1.0 / 60.0
const FWD := Vector3(0, 0, 1)


func _t(pos: Vector3, vel := Vector3.ZERO, alive := true) -> Dictionary:
	return {"position": pos, "velocity": vel, "alive": alive}


## 机头偏离 angle_deg、距离 dist 的目标位置(水平面内)
func _off(angle_deg: float, dist: float) -> Vector3:
	return Vector3(sin(deg_to_rad(angle_deg)), 0, cos(deg_to_rad(angle_deg))) * dist


## 让 ws 锁上 pos 处的目标;返回花了多少秒(没锁上返回 -1)
func _lock_time(ws, pos: Vector3, max_s := 6.0) -> float:
	var n := int(max_s / DT)
	for i in n:
		ws.update(DT, Vector3.ZERO, FWD, _t(pos))
		if ws.is_locked():
			return float(i + 1) * DT
	return -1.0


## ① 型号表就是用户给的那五个,数字一个不差
##    2026-12-27 用户补给的:伤害、锁定时间、速度(标准速度 x 的倍数:ATM-01N x · ATM-01P 1.5x · ATM-02N 3x · SPA-01N x · SPA-01P 1.25x)
func test_defs_match_the_users_spec() -> void:
	Harness.assert_eq(MissileDefs.DEFS.size(), 5, "一共五个型号")
	Harness.assert_eq(MissileDefs.ORDER[MissileDefs.REGIME_ATMO], ["ATM-01N", "ATM-01P", "ATM-02N"], "大气层的循环顺序")
	Harness.assert_eq(MissileDefs.ORDER[MissileDefs.REGIME_SPACE], ["SPA-01N", "SPA-01P"], "太空的循环顺序")
	# 弹种:[锁定角, 射程, 备弹, 保持锁定, 伤害, 锁定时间, 速度倍数]
	var spec := {
		"ATM-01N": [30.0, 1500.0, 4, false, 75.0, 3.0, 1.0],
		"ATM-01P": [35.0, 2200.0, 2, false, 100.0, 1.5, 1.5],
		"ATM-02N": [40.0, 5000.0, 2, true, 100.0, 2.5, 3.0],
		"SPA-01N": [30.0, 5000.0, 2, false, 85.0, 1.5, 1.0],
		"SPA-01P": [35.0, 7500.0, 2, false, 100.0, 2.5, 1.25],    # 锥角 / 射程 / 备弹是我的默认值,这里一并锁住现值
	}
	for mn in spec:
		var d: Dictionary = MissileDefs.get_def(mn)
		Harness.assert_true(not d.is_empty(), "%s 在表里" % mn)
		var want: Array = spec[mn]
		Harness.assert_true(is_equal_approx(float(d.get("fov_deg", -1.0)), float(want[0])), "%s 锁定角度 %d°(实际 %s)" % [mn, int(want[0]), str(d.get("fov_deg"))])
		Harness.assert_true(is_equal_approx(float(d.get("range", -1.0)), float(want[1])), "%s 射程 %dm(实际 %s)" % [mn, int(want[1]), str(d.get("range"))])
		Harness.assert_eq(int(d.get("ammo", -1)), int(want[2]), "%s 备弹 %d 发" % [mn, int(want[2])])
		Harness.assert_eq(bool(d.get("keep_lock", false)), bool(want[3]), "%s 要不要保持锁定" % mn)
		Harness.assert_true(is_equal_approx(float(d.get("damage", -1.0)), float(want[4])), "%s 伤害 %d(实际 %s)" % [mn, int(want[4]), str(d.get("damage"))])
		Harness.assert_true(is_equal_approx(float(d.get("lock_time", -1.0)), float(want[5])), "%s 锁定时间 %.1fs(实际 %s)" % [mn, float(want[5]), str(d.get("lock_time"))])
		Harness.assert_true(is_equal_approx(float(d.get("speed_mult", -1.0)), float(want[6])), "%s 速度 %.2fx(实际 %s)" % [mn, float(want[6]), str(d.get("speed_mult"))])
		Harness.assert_true(is_equal_approx(MissileDefs.max_speed(mn), MissileDefs.STANDARD_SPEED[MissileDefs.regime_of(mn)] * float(want[6])), "%s 巡航速度 = 标准速度 × 倍数" % mn)
		for k in ["init", "accel", "speed_mult", "turn", "hit_r", "lock_time", "damage", "regime", "role"]:
			Harness.assert_true(d.has(k), "%s 缺参数 %s" % [mn, k])
	Harness.assert_eq(MissileDefs.regime_of("SPA-01N"), MissileDefs.REGIME_SPACE, "SPA-01N 仅太空可用")
	Harness.assert_eq(MissileDefs.regime_of("SPA-01P"), MissileDefs.REGIME_SPACE, "SPA-01P 仅太空可用")
	for mn in ["ATM-01N", "ATM-01P", "ATM-02N"]:
		Harness.assert_eq(MissileDefs.regime_of(mn), MissileDefs.REGIME_ATMO, "%s 在大气层内使用" % mn)


## ② P 型比 N 型快(用户对 SPA-01P 明说了"速度比 SPA-01N 更快")
func test_p_type_is_faster_than_n_type() -> void:
	Harness.assert_true(MissileDefs.max_speed("SPA-01P") > MissileDefs.max_speed("SPA-01N"),
		"SPA-01P 的速度 %d > SPA-01N 的 %d" % [int(MissileDefs.max_speed("SPA-01P")), int(MissileDefs.max_speed("SPA-01N"))])
	Harness.assert_true(MissileDefs.max_speed("ATM-01P") > MissileDefs.max_speed("ATM-01N"), "ATM-01P(1.5x)也比 ATM-01N 快")
	Harness.assert_true(is_equal_approx(MissileDefs.max_speed("ATM-02N"), 1860.0) and is_equal_approx(MissileDefs.max_speed("SPA-01P"), 1250.0),
		"ATM-02N = 3 × 620 = 1860m/s,SPA-01P = 1.25 × 1000 = 1250m/s")
	var fast = MissileState.new()
	var slow = MissileState.new()
	fast.launch(Vector3.ZERO, FWD, Vector3.ZERO, MissileDefs.flight_profile("SPA-01P"))
	slow.launch(Vector3.ZERO, FWD, Vector3.ZERO, MissileDefs.flight_profile("SPA-01N"))
	var ft := _t(Vector3(0, 0, 90000.0))
	var st := _t(Vector3(0, 0, 90000.0))
	var fast_first := -1
	for i in 600:
		fast.update(DT, ft)
		slow.update(DT, st)
		if fast.position.z > 4000.0:
			fast_first = i
			break
	Harness.assert_true(fast_first > 0 and slow.position.z < 4000.0, "同样飞了 %.2fs:SPA-01P 已过 4000m,SPA-01N 才到 %.0fm" % [float(fast_first) * DT, slow.position.z])


## ③ 两个战场各自只能用各自的弹;跨过卡门线自动换成本战场的弹种,换回来还是原来那种的余量
func test_missile_types_are_bound_to_their_regime() -> void:
	var ws = WeaponSystem.new()
	Harness.assert_eq(ws.current, "ATM-01N", "大气层里默认 ATM-01N")
	for r in ws.missile_rows():
		Harness.assert_eq(MissileDefs.regime_of(str(r["name"])), MissileDefs.REGIME_ATMO, "大气层的面板里只有 ATM 系列(%s)" % str(r["name"]))
	Harness.assert_eq(ws.total_ammo(), 8, "大气层一共 4 + 2 + 2 = 8 枚")
	ws.set_regime(true, Vector3.ZERO)
	Harness.assert_eq(ws.current, "SPA-01N", "进了太空自动换成 SPA-01N")
	Harness.assert_eq(ws.total_ammo(), 4, "太空一共 2 + 2 = 4 枚")
	for i in 5:
		ws.cycle_missile()
		Harness.assert_true(MissileDefs.regime_of(ws.current) == MissileDefs.REGIME_SPACE, "太空里按 P 只在 SPA 系列里转(现在 %s)" % ws.current)
	ws.ammo["ATM-01N"] = 1
	ws.set_regime(false, Vector3.ZERO)
	Harness.assert_eq(ws.current, "ATM-01N", "回到大气层自动换回 ATM-01N")
	Harness.assert_eq(ws.ammo_left("ATM-01N"), 1, "大气层的余量还是离开时的那些")
	Harness.assert_true(not MissileDefs.available("SPA-01N", MissileDefs.REGIME_ATMO), "SPA-01N 在大气层里不可用")


## ④ P 键按顺序循环;打光的跳过;全打光就不换
func test_p_key_cycles_in_order_and_skips_empty_types() -> void:
	var ws = WeaponSystem.new()
	Harness.assert_eq(ws.cycle_missile(), "ATM-01P", "01N → 01P")
	Harness.assert_eq(ws.cycle_missile(), "ATM-02N", "01P → 02N")
	Harness.assert_eq(ws.cycle_missile(), "ATM-01N", "02N → 01N(循环)")
	ws.ammo["ATM-01P"] = 0
	Harness.assert_eq(ws.cycle_missile(), "ATM-02N", "01P 打光了:01N → 02N")
	ws.ammo["ATM-02N"] = 0
	ws.ammo["ATM-01N"] = 0
	Harness.assert_eq(ws.cycle_missile(), "ATM-02N", "全打光:不换")
	Harness.assert_eq(ws.try_fire_missile(Vector3.ZERO, FWD), false, "全打光:发射不了")


## ⑤ 换弹种后锁定从头来;发射只消耗当前弹种;打光后自动换到下一种还有弹的
func test_firing_consumes_the_current_type_and_switches_when_empty() -> void:
	var ws = WeaponSystem.new()
	ws.ammo["ATM-01N"] = 1
	Harness.assert_true(_lock_time(ws, Vector3(0, 0, 1000.0)) > 0.0, "ATM-01N 锁上 1000m 的目标")
	Harness.assert_eq(ws.cycle_missile(), "ATM-01P", "换到 01P")
	Harness.assert_true(float(ws.lock_progress) == 0.0 and not ws.is_locked(), "换了导引头:锁定进度清零")
	Harness.assert_true(not ws.try_fire_missile(Vector3.ZERO, FWD), "新弹种还没锁上:不能发射")
	ws.cycle_missile()
	Harness.assert_eq(ws.cycle_missile(), "ATM-01N", "再按两次回到 01N(01P → 02N → 01N)")
	Harness.assert_true(_lock_time(ws, Vector3(0, 0, 1000.0)) > 0.0, "重新锁上")
	Harness.assert_true(ws.try_fire_missile(Vector3.ZERO, FWD), "发射 01N(最后一发)")
	Harness.assert_eq(ws.ammo_left("ATM-01N"), 0, "01N 打光")
	Harness.assert_eq(ws.ammo_left("ATM-01P"), 2, "01P 一发没少")
	Harness.assert_eq(ws.current, "ATM-01P", "打光后自动换到下一种还有弹的")
	Harness.assert_true(float(ws.lock_progress) == 0.0, "自动换弹种后也要重新锁定")


## ⑥ 锁定包线按弹种走:射程和锥角都是用户给的那个数,不是"打个七折";
##    锁定时间在整个包线内就是用户给的那个数(锥心贴脸、射程边、锥边一样快)
func test_lock_envelope_is_the_advertised_range_and_cone() -> void:
	var ws = WeaponSystem.new()
	# ATM-01N:30° / 1500m
	var t0 := _lock_time(ws, Vector3(0, 0, 1450.0), 6.0)
	Harness.assert_true(t0 > 0.0 and absf(t0 - 3.0) < 0.1, "01N:射程边上 1450m 照样锁得上,%.2fs(用户指定 3s)" % t0)
	ws = WeaponSystem.new()
	_lock_time(ws, Vector3(0, 0, 1600.0), 4.0)
	Harness.assert_true(float(ws.lock_progress) == 0.0, "01N 射程 1500m:1600m 锁不上(进度 %.2f)" % float(ws.lock_progress))
	ws = WeaponSystem.new()
	_lock_time(ws, _off(32.0, 1000.0), 6.0)
	Harness.assert_true(float(ws.lock_progress) == 0.0, "01N 锁定角 30°:偏离 32° 锁不上(进度 %.2f)" % float(ws.lock_progress))
	# ATM-01P:35° / 2200m
	ws = WeaponSystem.new()
	ws.cycle_missile()
	var t31 := _lock_time(ws, _off(31.0, 1000.0), 6.0)
	Harness.assert_true(t31 > 0.0 and absf(t31 - 1.5) < 0.1, "01P 锁定角 35°:偏离 31° 锁得上,%.2fs(用户指定 1.5s;01N 锁不上的角度)" % t31)
	ws = WeaponSystem.new()
	ws.cycle_missile()
	var tp := _lock_time(ws, Vector3(0, 0, 2150.0), 6.0)
	Harness.assert_true(tp > 0.0 and absf(tp - 1.5) < 0.1, "01P:2150m(射程 2200m 的边上)%.2fs 锁上(射程边和锥边一样快)" % tp)
	# ATM-02N:40° / 5000m
	ws = WeaponSystem.new()
	ws.cycle_missile()
	ws.cycle_missile()
	Harness.assert_eq(ws.current, "ATM-02N", "换到 02N")
	var tm := _lock_time(ws, _off(38.0, 1000.0), 8.0)
	Harness.assert_true(tm > 0.0 and absf(tm - 2.5) < 0.1, "02N 锁定角 40°:偏离 38° 也能锁上,%.2fs(用户指定 2.5s)" % tm)
	ws = WeaponSystem.new()
	ws.cycle_missile()
	ws.cycle_missile()
	tm = _lock_time(ws, Vector3(0, 0, 4800.0), 8.0)
	Harness.assert_true(tm > 0.0 and absf(tm - 2.5) < 0.1, "02N:4800m %.2fs 锁上(01N / 01P 够不到)" % tm)
	ws = WeaponSystem.new()
	ws.cycle_missile()
	ws.cycle_missile()
	_lock_time(ws, Vector3(0, 0, 5200.0), 8.0)
	Harness.assert_true(float(ws.lock_progress) == 0.0, "02N 射程 5000m:5200m 锁不上")
	# 太空
	ws = WeaponSystem.new()
	ws.set_regime(true, Vector3.ZERO)
	tm = _lock_time(ws, Vector3(0, 0, 4900.0), 6.0)
	Harness.assert_true(tm > 0.0 and absf(tm - 1.5) < 0.1, "SPA-01N:4900m %.2fs 锁上(用户指定 1.5s)" % tm)


## ⑦ 导弹按射程限程:到了射程就熄火,飞不远过它;射程内打得中
func test_missile_flies_no_farther_than_its_range() -> void:
	var m = MissileState.new()
	m.launch(Vector3.ZERO, FWD, Vector3.ZERO, MissileDefs.flight_profile("ATM-01N"))
	var far := _t(Vector3(0, 0, 60000.0))          # 直线上的远目标:只为看它飞多远
	for i in 1200:
		m.update(DT, far)
		if m.is_done():
			break
	Harness.assert_true(m.expired and not m.hit, "ATM-01N 打不到 60km 外:射程耗尽脱靶")
	Harness.assert_true(m.flown >= 1500.0 and m.flown < 1520.0, "飞过的路程停在射程 1500m(实际 %.1fm)" % m.flown)
	Harness.assert_true(absf(m.position.z - 1500.0) < 15.0, "熄火的位置离出发点 %.1fm" % m.position.z)
	var m2 = MissileState.new()
	m2.launch(Vector3.ZERO, FWD, Vector3.ZERO, MissileDefs.flight_profile("ATM-02N"))
	for i in 1200:
		m2.update(DT, far)
		if m2.is_done():
			break
	Harness.assert_true(m2.expired and m2.flown >= 5000.0 and m2.flown < 5045.0, "ATM-02N 停在射程 5000m(实际 %.1fm;容差 = 1860m/s 时一步 31m)" % m2.flown)
	# 射程内:01N 打 1400m 外静止目标命中
	var m3 = MissileState.new()
	m3.launch(Vector3.ZERO, FWD, Vector3.ZERO, MissileDefs.flight_profile("ATM-01N"))
	for i in 600:
		m3.update(DT, _t(Vector3(0, 0, 1400.0)))
		if m3.is_done():
			break
	Harness.assert_true(m3.hit and not m3.expired, "ATM-01N:1400m 外的目标命中")


## ⑧ 太空里射程按"相对发射者的路程"算:轨道速度 7.7km/s 不吃射程
func test_space_range_is_measured_relative_to_the_launcher() -> void:
	var leo := Vector3(0, 0, 7730.0)
	var m = MissileState.new()
	m.launch(Vector3.ZERO, FWD, leo, MissileDefs.flight_profile("SPA-01N"))
	var tp := Vector3(0, 0, 3000.0)
	var hit := false
	for i in 600:
		tp += leo * DT
		m.update(DT, _t(tp, leo))
		if m.is_done():
			hit = m.hit
			break
	Harness.assert_true(hit, "SPA-01N 打 3km 外同轨道的目标:命中")
	Harness.assert_true(m.flown < 5000.0, "相对路程 %.0fm < 射程 5000m(绝对路程早就 %.0fkm 了)" % [m.flown, m.position.length() / 1000.0])
	var m2 = MissileState.new()
	m2.launch(Vector3.ZERO, FWD, leo, MissileDefs.flight_profile("SPA-01N"))
	var far := Vector3(0, 0, 9000.0)
	for i in 1200:
		far += leo * DT
		m2.update(DT, _t(far, leo))
		if m2.is_done():
			break
	Harness.assert_true(m2.expired and m2.flown >= 5000.0 and m2.flown < 5030.0, "打不到 9km 外的:相对路程停在 5000m(实际 %.0fm)" % m2.flown)


## ⑨ ATM-02N:发射后必须保持锁定到命中。横穿的目标 —— 一直引导就命中
func test_atm02_hits_while_lock_is_held() -> void:
	var m = MissileState.new()
	m.launch(Vector3.ZERO, FWD, Vector3.ZERO, MissileDefs.flight_profile("ATM-02N"))
	var tp := Vector3(0, 0, 2500.0)
	var tv := Vector3(200.0, 0, 0)
	var hit := false
	var at := -1.0
	for i in 900:
		tp += tv * DT
		var guided := WeaponSystem.in_lock_zone(Vector3.ZERO, FWD, _t(tp, tv), 40.0, 5000.0)
		m.update(DT, _t(tp, tv), guided)
		if m.is_done():
			hit = m.hit
			at = float(i) * DT
			break
	Harness.assert_true(hit and not m.lock_lost, "机头一直对着目标:02N 命中横穿的目标(%.1fs)" % at)
	Harness.assert_true(m.flown < 5000.0, "命中时飞了 %.0fm" % m.flown)


## ⑩ ATM-02N:出过一次锁定范围就永久断引导 —— 目标回到锥里也不重锁,导弹沿弹道直飞到射程耗尽
func test_atm02_never_relocks_after_losing_the_target() -> void:
	var m = MissileState.new()
	m.launch(Vector3.ZERO, FWD, Vector3.ZERO, MissileDefs.flight_profile("ATM-02N"))
	var tp := Vector3(0, 0, 2500.0)
	var tv := Vector3(200.0, 0, 0)
	var nose := FWD
	var lost_at := -1
	var reentered := false
	var straight_ok := true
	var prev_dir := Vector3.ZERO
	for i in 1800:
		tp += tv * DT
		# 0.3s 时机头转开(目标出了锁定锥);再过 0.5s 机头转回来,目标回到锥里
		nose = Vector3(1, 0, 0) if (i >= 18 and i < 48) else FWD
		var in_zone := WeaponSystem.in_lock_zone(Vector3.ZERO, nose, _t(tp, tv), 40.0, 5000.0)
		m.update(DT, _t(tp, tv), in_zone)
		if m.lock_lost and lost_at < 0:
			lost_at = i
		if lost_at >= 0 and i >= 48 and not m.is_done():       # 熄火后速度归零,归零向量没法比方向
			reentered = in_zone
			var d: Vector3 = m.rel_velocity().normalized()
			if prev_dir != Vector3.ZERO and d.dot(prev_dir) < 0.99999:
				straight_ok = false           # 断引导之后还在转弯
			prev_dir = d
		if m.is_done():
			break
	Harness.assert_true(lost_at == 18, "机头一转开就断引导(第 %d 帧,应是 18)" % lost_at)
	Harness.assert_true(reentered, "前提:机头转回来后目标确实回到了锁定锥里")
	Harness.assert_true(m.lock_lost, "目标回到锥里也不重锁")
	Harness.assert_true(straight_ok, "断引导之后沿弹道直飞,不再转弯")
	Harness.assert_true(m.expired and not m.hit, "没打中,飞到射程耗尽")
	Harness.assert_true(m.flown >= 5000.0 and m.flown < 5045.0, "飞到 5000m 为止(实际 %.1fm)" % m.flown)


## ⑪ 不需要保持锁定的弹种(01N / 01P / SPA 系列):发射后不用管,guided 传 false 也照样追
func test_fire_and_forget_types_ignore_the_guided_flag() -> void:
	for mn in ["ATM-01P", "SPA-01N"]:
		var frame := Vector3(0, 0, 7730.0) if mn.begins_with("SPA") else Vector3.ZERO
		var m = MissileState.new()
		m.launch(Vector3.ZERO, FWD, frame, MissileDefs.flight_profile(mn))
		var tp := Vector3(0, 0, 1800.0)
		var tv := Vector3(150.0, 0, 0) + frame
		var hit := false
		for i in 900:
			tp += tv * DT
			m.update(DT, _t(tp, tv), false)          # 相当于"目标早就出了锁定锥"
			if m.is_done():
				hit = m.hit
				break
		Harness.assert_true(hit and not m.lock_lost, "%s 是发射后不管的:照样命中横穿的目标" % mn)


## ⑫ HUD 面板的数据:本战场的弹种、余量、谁是当前
func test_hud_rows_list_the_regimes_types_with_ammo() -> void:
	var ws = WeaponSystem.new()
	ws.ammo["ATM-01N"] = 2
	ws.cycle_missile()
	var rows: Array = ws.missile_rows()
	Harness.assert_eq(rows.size(), 3, "大气层面板三行")
	Harness.assert_eq(str(rows[0]["name"]), "ATM-01N", "第一行 ATM-01N")
	Harness.assert_eq(int(rows[0]["ammo"]), 2, "01N 还剩 2")
	Harness.assert_eq(int(rows[0]["max"]), 4, "01N 满 4")
	Harness.assert_true(bool(rows[0]["current"]) == false and bool(rows[1]["current"]), "当前是第二行(ATM-01P)")
	Harness.assert_true(bool(rows[2]["keep_lock"]) and not bool(rows[0]["keep_lock"]), "只有 02N 要保持锁定")
	var st: Dictionary = ws.get_state()
	Harness.assert_eq(st["missile"], "ATM-01P", "状态里有当前弹种名")
	Harness.assert_eq(int(st["missiles"]), 6, "MSL 总数 = 本战场各弹种之和")
	ws.set_regime(true, Vector3.ZERO)
	Harness.assert_eq(ws.missile_rows().size(), 2, "太空面板两行")
