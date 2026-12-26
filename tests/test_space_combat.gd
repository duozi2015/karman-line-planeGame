# res://tests/test_space_combat.gd
## 太空战的纯逻辑部分(2026-12-26):导弹在发射者参考系里的运动、太空锁定参数、敌机的太空转向与追击速度、
## 太空出生几何。真实场景里的整条链路在 tools/space_combat_smoke.gd。
## 以前太空里打不了仗:导弹是绝对速度 620m/s(轨道上 3 ~ 7.7km/s,连自家尾焰都追不上)、--space 不刷敌机、
## 敌机节点的位置没扣浮动原点偏移、AI 的上下文混用两套坐标、RCS 转向只有设计值的 8%。

extends RefCounted

const Harness = preload("res://tests/test_harness.gd")
const MissileState = preload("res://scripts/core/missile.gd")
const WeaponSystem = preload("res://scripts/core/weapon_system.gd")
const EnemyAI = preload("res://scripts/core/enemy_ai.gd")
const WaveDirector = preload("res://scripts/world/wave_director.gd")
const Orbit = preload("res://scripts/core/orbit.gd")

const DT := 1.0 / 60.0
const LEO := Vector3(0.0, 0.0, 7730.0)          # 300km 近地轨道速度,机头朝 +Z


func _t(pos: Vector3, vel: Vector3) -> Dictionary:
	return {"position": pos, "velocity": vel, "alive": true}


## ① 出膛 = 发射者速度 + 初速;熄火后跟着参考系飘
func test_space_missile_inherits_the_launchers_velocity() -> void:
	var m = MissileState.new()
	m.launch(Vector3.ZERO, Vector3(0, 0, 1), LEO, MissileState.PROFILE_SPACE)
	Harness.assert_true(m.velocity.distance_to(LEO + Vector3(0, 0, 200.0)) < 0.01, "出膛速度 = 7730 + 200(实际 %s)" % str(m.velocity))
	Harness.assert_true(m.rel_velocity().distance_to(Vector3(0, 0, 200.0)) < 0.01, "相对速度 200")
	var air = MissileState.new()
	air.launch(Vector3.ZERO, Vector3(0, 0, 1))
	Harness.assert_true(air.velocity.distance_to(Vector3(0, 0, 120.0)) < 0.01 and air.frame_vel == Vector3.ZERO,
		"大气层里不继承:还是 120m/s 绝对速度出膛(一个数没变)")


## ② 同轨道的目标(相对静止)在 3km 外:追得上、打得中
func test_space_missile_hits_a_comoving_target() -> void:
	var m = MissileState.new()
	m.launch(Vector3.ZERO, Vector3(0, 0, 1), LEO, MissileState.PROFILE_SPACE)
	var t := Vector3(0, 0, 3000.0)
	var hit_at := -1.0
	for i in 600:
		t += LEO * DT
		m.update(DT, _t(t, LEO))
		if m.is_done():
			hit_at = float(i) * DT
			break
	Harness.assert_true(m.hit and not m.expired, "同轨道 3km 外的目标被命中(expired=%s)" % str(m.expired))
	Harness.assert_true(hit_at > 2.0 and hit_at < 6.0, "3km 用了 %.1fs(相对速度 200 → 1000m/s)" % hit_at)


## ②b 迎头高速目标:导弹 1000m/s、目标满速 800m/s 迎面 —— 一步 30m,比命中半径的两倍(24m)还长。
## 旧的判定只看每一步"步首"那一点到目标的距离(±12m 的窗口),这一步步首 12.5m、下一步步首已经在目标身后 17.5m,穿过去都不算
func test_space_missile_swept_hit_on_a_headon_target() -> void:
	var m = MissileState.new()
	m.launch(Vector3.ZERO, Vector3(0, 0, 1), LEO, MissileState.PROFILE_SPACE)
	m.position = Vector3.ZERO
	m.velocity = LEO + Vector3(0, 0, 1000.0)
	var tv: Vector3 = LEO + Vector3(0, 0, -800.0)
	var t := Vector3(0, 0, 12.5)          # 步内:目标到 -0.83,导弹到 16.67
	m.update(DT, _t(t, tv))
	Harness.assert_true(m.hit, "迎头对射:一步 30m 跨过目标,按扫过的线段判命中(只看步首那一点会穿过去)")


## ③ 横穿的目标(相对速度 300m/s 侧向):带前置量,照样命中
func test_space_missile_leads_a_crossing_target() -> void:
	var m = MissileState.new()
	m.launch(Vector3.ZERO, Vector3(0, 0, 1), LEO, MissileState.PROFILE_SPACE)
	var t := Vector3(0, 0, 2500.0)
	var tv: Vector3 = LEO + Vector3(300.0, 0, 0)
	for i in 600:
		t += tv * DT
		m.update(DT, _t(t, tv))
		if m.is_done():
			break
	Harness.assert_true(m.hit, "横穿目标被命中(前置量按相对速度算;expired=%s)" % str(m.expired))


## ④ 对方冲刺(相对 2000m/s 拉开):追不上,燃料耗尽脱靶 —— 冲刺是躲导弹的办法
func test_space_missile_cannot_catch_a_sprinting_target() -> void:
	var m = MissileState.new()
	m.launch(Vector3.ZERO, Vector3(0, 0, 1), LEO, MissileState.PROFILE_SPACE)
	var t := Vector3(0, 0, 2500.0)
	var tv: Vector3 = LEO + Vector3(0, 0, 2000.0)
	for i in 900:
		t += tv * DT
		m.update(DT, _t(t, tv))
		if m.is_done():
			break
	Harness.assert_true(m.expired and not m.hit, "冲刺的目标追不上:脱靶(hit=%s)" % str(m.hit))


## ⑤ 太空锁定:锥更窄、更远、更慢。5.5km 正前方的目标在太空能锁、在大气层里超出距离
func test_space_lock_is_narrower_longer_and_slower() -> void:
	var far := {"position": Vector3(0, 0, 5500.0), "velocity": Vector3.ZERO, "alive": true}
	var ws = WeaponSystem.new()
	ws.set_regime(true, LEO)
	var steps := 0
	while not ws.is_locked() and steps < 200:
		ws.update(0.05, Vector3.ZERO, Vector3(0, 0, 1), far)
		steps += 1
	Harness.assert_true(ws.is_locked(), "太空:5.5km 正前方的目标能锁上")
	Harness.assert_true(float(steps) * 0.05 < 5.6, "太空:5.5km(接近锁定距离的边)约 5s 锁上(实际 %.2fs)" % (float(steps) * 0.05))
	var near := {"position": Vector3(0, 0, 3000.0), "velocity": Vector3.ZERO, "alive": true}
	var wn = WeaponSystem.new()
	wn.set_regime(true, LEO)
	var n := 0
	while not wn.is_locked() and n < 200:
		wn.update(0.05, Vector3.ZERO, Vector3(0, 0, 1), near)
		n += 1
	Harness.assert_true(float(n) * 0.05 > 1.6 and float(n) * 0.05 < 3.4, "太空:3km 约 2.3s 锁上(实际 %.2fs)—— 近的锁得快" % (float(n) * 0.05))
	var air = WeaponSystem.new()
	air.set_regime(false, Vector3.ZERO)
	for i in 200:
		air.update(0.05, Vector3.ZERO, Vector3(0, 0, 1), far)
	Harness.assert_true(not air.is_locked(), "大气层:5.5km 已超出锁定距离(7000km 的 70% 以内才积累)")
	var side := {"position": Vector3(sin(deg_to_rad(20.0)), 0, cos(deg_to_rad(20.0))) * 3000.0, "velocity": Vector3.ZERO, "alive": true}
	var sp = WeaponSystem.new()
	sp.set_regime(true, LEO)
	for i in 200:
		sp.update(0.05, Vector3.ZERO, Vector3(0, 0, 1), side)
	Harness.assert_true(not sp.is_locked(), "太空:偏离机头 20° 的目标锁不上(锥 30°,加上最低质量要求)")


## ⑥ 太空自动驾驶:目标在右 → 右偏航;在上方 → 拉杆;在侧后方 → 两个轴一起满舵掉头
func test_space_autopilot_steers_with_pitch_and_yaw() -> void:
	var ai = EnemyAI.new()
	ai.space = true
	ai.update(0.05, _ctx(Vector3(-1000.0, 0, 1000.0)))         # 右前方(机体 +X 是左翼,右 = −X)
	Harness.assert_true(float(ai.control.yaw) > 0.5, "目标在右前方:右偏航(yaw %.2f)" % float(ai.control.yaw))
	Harness.assert_true(float(ai.control.roll) == 0.0, "太空里不压坡度(roll 0)")
	ai.update(0.05, _ctx(Vector3(0, 1000.0, 1000.0)))
	Harness.assert_true(float(ai.control.pitch) > 0.5 and absf(float(ai.control.yaw)) < 0.1, "目标在正上方偏前:拉杆(pitch %.2f)" % float(ai.control.pitch))
	ai.update(0.05, _ctx(Vector3(600.0, 0, -2000.0)))           # 左后方
	Harness.assert_true(float(ai.control.yaw) < -0.9 and absf(float(ai.control.pitch)) > 0.9, "目标在左后方:满舵掉头(yaw %.2f, pitch %.2f)" % [float(ai.control.yaw), float(ai.control.pitch)])
	ai.space = false
	ai.update(0.05, _ctx(Vector3(-1000.0, 0, 1000.0)))
	Harness.assert_true(float(ai.control.turn) > 0.5, "大气层里照旧走压坡度转向的 turn 通道(%.2f)" % float(ai.control.turn))


## ⑦ 追击速度:远追近收贴脸刹车,跟着玩家的机动速度走
func test_space_pursuit_speed_by_distance() -> void:
	var far: Dictionary = EnemyAI.space_speed(5000.0, 0.0, 0.0)
	Harness.assert_true(absf(float(far["throttle"]) * 800.0 - 320.0) < 1.0, "5km:目标机动速度 320(追上去)")
	var near: Dictionary = EnemyAI.space_speed(300.0, 0.0, 0.0)
	Harness.assert_true(float(near["throttle"]) == 0.0, "300m:收油(目标 0)")
	Harness.assert_true(bool(EnemyAI.space_speed(500.0, 400.0, 0.0)["brake"]), "500m 还在以 400m/s 接近:刹车")
	Harness.assert_true(not bool(EnemyAI.space_speed(500.0, 100.0, 0.0)["brake"]), "500m、100m/s 接近:不刹")
	var moving: Dictionary = EnemyAI.space_speed(5000.0, 0.0, 500.0)
	Harness.assert_true(absf(float(moving["throttle"]) * 800.0 - 800.0) < 1.0, "玩家自己在跑 500:目标 = 500 + 320,再截到上限 800(实际 %.0f)" % (float(moving["throttle"]) * 800.0))


## ⑧ 太空出生几何:3–6km 环上、速度对齐(只带 120m/s 接近分量)、机头对着玩家、右手系
func test_space_spawn_geometry() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var worst_vel := 0.0
	var worst_nose := 1.0
	for i in 60:
		var sp: Dictionary = WaveDirector.space_spawn(Vector3(0, 4.2e7, 0), Basis.IDENTITY, Vector3(0, 0, 3079.0), rng)
		var rel: Vector3 = sp["pos"] - Vector3(0, 4.2e7, 0)
		Harness.assert_true(rel.length() >= 3000.0 and rel.length() <= 6000.0, "距离在 3–6km(%.0f)" % rel.length())
		Harness.assert_true(rel.z > 0.0, "出生在玩家前方(偏前 ±70°)")
		var dv: Vector3 = sp["vel"] - Vector3(0, 0, 3079.0)
		worst_vel = maxf(worst_vel, absf(dv.length() - 120.0))
		var b: Basis = sp["basis"]
		worst_nose = minf(worst_nose, b.z.dot(-rel.normalized()))
		Harness.assert_true(absf(b.determinant() - 1.0) < 1e-4 and absf(b.x.dot(b.y)) < 1e-4, "出生朝向是正交右手系")
	Harness.assert_true(worst_vel < 0.5, "和玩家的速度差 = 朝玩家的 120m/s(最大偏差 %.2f)" % worst_vel)
	Harness.assert_true(worst_nose > 0.9999, "机头正对玩家(点积最小 %.4f)" % worst_nose)


## ⑨ 前置量按相对速度算:轨道上目标的绝对速度是 7.7km/s,前置点不能飞到几百公里外
func test_lead_uses_relative_velocity() -> void:
	var ai = EnemyAI.new()
	ai.space = true
	var p: Vector3 = ai._lead_point(Vector3(0, 0, 1500.0), {"target_vel": LEO, "self_vel": LEO})
	Harness.assert_true(p.distance_to(Vector3(0, 0, 1500.0)) < 1.0, "同轨道(相对速度 0):前置点就是目标本身(偏 %.1fm)" % p.distance_to(Vector3(0, 0, 1500.0)))
	var q: Vector3 = ai._lead_point(Vector3(0, 0, 1500.0), {"target_vel": LEO + Vector3(0, 300.0, 0), "self_vel": LEO})
	Harness.assert_true(q.y > 270.0 and q.y < 310.0, "目标以 300m/s 侧移:前置点在侧前方 %.0fm(1.5km / 1600 ≈ 0.94s × 300 ≈ 281)" % q.y)


func _ctx(target_pos: Vector3) -> Dictionary:
	return {
		"self_pos": Vector3.ZERO,
		"self_basis": Basis.IDENTITY,
		"self_vel": LEO,
		"target_pos": target_pos,
		"target_vel": LEO,
		"health_frac": 1.0,
		"missile_inbound": false,
	}
