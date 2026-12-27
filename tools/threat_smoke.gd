# res://tools/threat_smoke.gd
## 威胁链路冒烟(无头,加载真实场景,按物理帧推进)。这一条链路以前是断的:敌机不会发射导弹、
## 诱饵弹骗不了任何东西、"MISSILE" 告警在自己的导弹追敌机时才亮。
##   A 敌机导弹命中:玩家掉血
##   B 导弹逼近时放诱饵弹:导弹被骗走、脱靶,玩家不掉血
##   C 诱饵弹放太早(导弹还远):骗不到,照样命中 —— 时机窗口是真的
##   D 敌机咬尾 → 锁定 → 发射;HUD 中央圆环:红闪 → (放诱饵弹)绿 2 秒 → 回到红闪
##   E 导弹分型(2026-12-26):默认 ATM-01N 锁上靶机 → 按 P 两次换到 ATM-02N → 发射后机头转开、靶机横移:
##     断引导(HUD 播报 GUIDANCE LOST)→ 直飞到射程耗尽、没打中 → 机头转回靶机也不重锁 → 第二枚保持机头对准 → 命中
## 运行:bash tools/run_threat_smoke.sh

extends SceneTree

const Threat = preload("res://scripts/combat/threat.gd")
const ReticleLogic = preload("res://scripts/hud/reticle_logic.gd")
const EnemyMissiles = preload("res://scripts/enemy/enemy_missiles.gd")
const ENEMY_SCENE := preload("res://scenes/enemy.tscn")
const DRONE_SCENE := preload("res://scenes/target_drone.tscn")

const MAX_TICKS := 3600          # A–D 约 1400 帧;E 段(导弹分型)最长约 1200 帧
const DECOY_AT := 1150.0          # 导弹逼近到这个距离放诱饵弹(窗口是 150~1400m)

var _f := 0
var _pf := -1
var _world: Node
var _player: RigidBody3D
var _hud: Node
var _bat: Node
var _foe: RigidBody3D
var _phase := 0
var _t := 0                       # 当前阶段内的物理帧
var _hp0 := 100.0
var _miss_tick := -1
var _saw_flash := false
var _miss0 := 0                   # 进入本阶段时的脱靶数
var _done := false
var _weapons: Node                 # 玩家的武器挂载(E 段)
var _drone: RigidBody3D            # E 段的靶机:跟着玩家一起飞(相对速度 0),需要时横移
var _drone_off := Vector3.ZERO     # 靶机相对玩家的位置(世界系)
var _e_step := 0
var _e_away := false               # E 段:机头故意转开
var _bad := 0                      # 没过的检查项数:只要有一条,最后就不打印 PASS


func _hp() -> float:
	return float(_player.get_snapshot().get("player_hp", -1.0))


func _state() -> int:
	return int(_hud.call("reticle_state"))


func _fail(msg: String) -> void:
	printerr("SMOKE FAIL: " + msg)
	_done = true
	quit(1)


func _next() -> void:
	_phase += 1
	_t = 0


## 从玩家正后方 dist 米处、朝着玩家发射
func _fire_behind(dist: float) -> void:
	var b: Basis = _player.global_basis
	_bat.call("fire", _player.global_position - b.z * dist + Vector3(0, 15, 0), b.z)


func _inbound_dist() -> float:
	return float(_bat.call("nearest_inbound_distance", _player.global_position))


## E 段:把机头对准靶机(测试替玩家瞄准)
func _aim_at_drone() -> void:
	if not is_instance_valid(_drone):
		return
	var to: Vector3 = _drone.global_position - _player.global_position
	if to.length_squared() < 1.0:
		return
	var fwd: Vector3 = to.normalized()
	var up: Vector3 = Vector3.UP - fwd * fwd.dot(Vector3.UP)
	if up.length_squared() < 1e-6:
		up = Vector3.RIGHT
	_player.model.state.basis = Basis(up.normalized().cross(fwd), up.normalized(), fwd)


func _e_fire() -> void:
	_weapons.call("_fire_missile", _player, _player.model.state.basis * Vector3(0, 0, 1))


func _e_radio() -> String:
	var lb: Label = _hud.get("_radio_lb")
	return lb.text if lb != null else ""


func _e_print(ok: bool, what: String) -> void:
	if ok:
		print("SMOKE:   ok  E %s" % what)
	else:
		_bad += 1
		printerr("SMOKE FAIL: E %s" % what)


func _process(_delta: float) -> bool:
	if _done:
		return true
	if _world == null:
		_world = (load("res://scenes/flight_test.tscn") as PackedScene).instantiate()
		root.add_child(_world)
		var wd: Node = _world.get_node_or_null("WaveDirector")
		if wd != null:
			wd.free()                # 这一轮不刷敌机波次,只测自己摆的局面
		_player = _world.get_node("Player")
		_hud = _world.get_node("HUD")
		_bat = EnemyMissiles.ensure(self)
		return false
	var pf := int(Engine.get_physics_frames())
	if pf == _pf:
		return false
	_pf = pf
	_f += 1
	_t += 1
	if _phase >= 7 and _player != null and not _player.is_dead():
		_player.damage.heal(999.0)       # D 段:咬尾的敌机机炮每 0.6s 必中 10 点,不回血的话玩家撑不到绿色结束
	if _f > MAX_TICKS:
		_fail("跑了 %d 物理帧还没走完(阶段 %d)" % [MAX_TICKS, _phase])
		return true

	match _phase:
		0:
			if _f < 5:
				return false
			_hp0 = _hp()
			print("SMOKE: A 导弹从正后方 1500m 发射,不放诱饵弹(开始 hp %.0f)" % _hp0)
			_fire_behind(1500.0)
			_next()
		1:
			if _hp() < _hp0 - 50.0:
				print("SMOKE: A 命中:hp %.0f → %.0f(%d 物理帧后)" % [_hp0, _hp(), _t])
				_next()
			elif _t > 480:
				_fail("A 导弹 8 秒都没命中(hp %.0f)" % _hp())
		2:
			if _t == 5:
				_player.damage.heal(999.0)
			elif _t == 10:
				_hp0 = _hp()
				print("SMOKE: B 再发射一枚,逼近时放诱饵弹")
				_fire_behind(1500.0)
			elif _t > 10 and _inbound_dist() <= DECOY_AT:
				var at: float = _inbound_dist()
				var n: int = _bat.call("deploy_decoy", _player.global_position, _player.linear_velocity)
				print("SMOKE: B 导弹到 %.0fm 时放诱饵弹,骗到 %d 枚" % [at, n])
				if n != 1:
					_fail("B 逼近中的导弹应该正好骗到 1 枚(实际 %d)" % n)
					return true
				_next()
			elif _t > 480:
				_fail("B 导弹一直没逼近到 %.0fm 内" % DECOY_AT)
		3:
			if int(_bat.call("miss_count")) > _miss0:
				_miss0 = int(_bat.call("miss_count"))
				var decoyed: bool = _bat.call("last_miss_decoyed")
				print("SMOKE: B 导弹脱靶(被诱饵弹骗走 = %s),hp %.0f → %.0f" % [str(decoyed), _hp0, _hp()])
				if not decoyed:
					_fail("B 应该是被诱饵弹骗走的")
				elif _hp() < _hp0 - 0.5:
					_fail("B 导弹被骗走了,玩家却掉了血(%.0f → %.0f)" % [_hp0, _hp()])
				else:
					_next()
			elif _hp() < _hp0 - 50.0:
				_fail("B 放了诱饵弹导弹还是命中了(hp %.0f)" % _hp())
			elif _t > 480:
				_fail("B 导弹 8 秒都没脱靶")
		4:
			if _t == 5:
				_player.damage.heal(999.0)
			elif _t == 10:
				_hp0 = _hp()
				_miss0 = int(_bat.call("miss_count"))
				print("SMOKE: C 从 2600m 发射,立刻放诱饵弹(放太早)")
				_fire_behind(2600.0)
				var n: int = _bat.call("deploy_decoy", _player.global_position, _player.linear_velocity)
				print("SMOKE: C 导弹在 %.0fm 外,诱饵弹骗到 %d 枚" % [_inbound_dist(), n])
				if n != 0:
					_fail("C 太远的时候诱饵弹不该起作用(骗到 %d 枚)" % n)
					return true
				_next()
		5:
			if _hp() < _hp0 - 50.0:
				print("SMOKE: C 命中:hp %.0f → %.0f —— 时机窗口是真的" % [_hp0, _hp()])
				_next()
			elif int(_bat.call("miss_count")) > _miss0:
				_fail("C 导弹没被诱饵弹骗走,却自己脱靶了(燃料不够?)")
			elif _t > 600:
				_fail("C 导弹 10 秒都没命中(hp %.0f)" % _hp())
		6:
			if _t == 5:
				_player.damage.heal(999.0)
				var b: Basis = _player.global_basis
				_foe = ENEMY_SCENE.instantiate()
				root.add_child(_foe)
				# 出生位置必须写进飞行模型的状态(直接设节点位置会被模型的 _integrate_forces 覆盖)
				_foe.model.state.position = _player.global_position - b.z * 700.0
				print("SMOKE: D 敌机在正后方 700m 咬尾")
				_next()
		7:
			var lock = _foe.get("lock")
			_saw_flash = _saw_flash or _state() == int(ReticleLogic.State.FLASH)
			if _saw_flash:
				# 导弹已经出门:等它逼近再放诱饵弹
				if _inbound_dist() <= DECOY_AT:
					var at: float = _inbound_dist()
					var n: int = _bat.call("deploy_decoy", _player.global_position, _player.linear_velocity)
					_miss0 = int(_bat.call("miss_count"))
					print("SMOKE: D 圆环红闪;敌机锁定进度 %.2f、已发射;导弹到 %.0fm 时放诱饵弹,骗到 %d 枚" % [float(lock.progress), at, n])
					if n != 1:
						_fail("D 应该正好骗到 1 枚(实际 %d)" % n)
						return true
					_next()
				elif _t > 600:
					_fail("D 敌机 %d 帧都没发射导弹(锁定进度 %.2f, 剩余导弹 %d)" % [_t, float(lock.progress), int(_foe.get("missiles_left"))])
		8:
			if int(_bat.call("miss_count")) > _miss0:
				_next()
			elif _t > 480:
				_fail("D 导弹 8 秒都没脱靶")
		9:
			if _state() == int(ReticleLogic.State.MISS):
				_miss_tick = _t
				print("SMOKE: D 圆环变绿")
				_next()
			elif _t > 30:
				_fail("D 导弹脱靶后圆环没有变绿(状态 %d)" % _state())
		10:
			if _state() != int(ReticleLogic.State.MISS):
				var held := float(_t) / 60.0
				var after := _state()
				var lock2 = _foe.get("lock")
				print("SMOKE: D 绿色持续 %.2fs,然后变成状态 %d(3 = 红闪:敌机还在重新锁定,此时它的锁定进度 %.2f、剩余导弹 %d)"
						% [held, after, float(lock2.progress), int(_foe.get("missiles_left"))])
				if held < 1.6 or held > 2.6:
					_fail("D 绿色应该持续约 2 秒(实际 %.2fs)" % held)
				elif after != int(ReticleLogic.State.FLASH):
					_fail("D 绿色结束后敌机还咬着尾,应该是红闪(实际状态 %d)" % after)
				else:
					# —— 清场,准备 E 段 ——
					if is_instance_valid(_foe):
						_foe.free()
					for rec in _bat.get("_shots"):
						if is_instance_valid(rec.visual):
							(rec.visual as Node).queue_free()
					_bat.set("_shots", [])
					_weapons = _player.get_node("Weapons")
					_drone_off = (_player.model.state.basis * Vector3(0, 0, 1)) * 1200.0
					_drone = DRONE_SCENE.instantiate()
					root.add_child(_drone)
					_drone.global_position = _player.global_position + _drone_off
					_e_step = 0
					print("SMOKE: E 导弹分型:前方 1200m 摆一架跟着飞的靶机(血 %.0f)" % float(_drone.damage.hp))
					_next()
				return false             # SceneTree._process 返回 true = 结束主循环;D 段通过后还要接着跑 E 段
		11:
			# ———— E:导弹分型(大气层)————
			if is_instance_valid(_drone) and not _drone.is_dead():
				_drone.global_position = _player.global_position + _drone_off
			if _e_away:
				# 机头转开:朝远离靶机的一侧偏 90°
				var b: Basis = _player.model.state.basis
				_player.model.state.basis = b * Basis(Vector3.UP, -PI * 0.5)
			else:
				_aim_at_drone()
			var st: Dictionary = _weapons.call("get_state")
			var flying: Array = st.get("msl_inflight", [])
			var phase: int = int(st.get("lock_phase", 0))
			match _e_step:
				0:
					if phase == 2:
						_e_print(str(st.get("missile")) == "ATM-01N", "大气层默认弹种是 ATM-01N,1200m 外的靶机已锁定(余弹 %d)" % int(st.get("missiles")))
						_e_step = 1
						_t = 0
					elif _t > 300:
						_fail("E 默认弹种 5 秒内没锁上 1200m 外的靶机(弹种 %s,进度 %.2f)" % [str(st.get("missile")), float(st.get("lock_progress", 0.0))])
				1:
					if _t == 1:
						Input.action_press("missile_next")
					elif _t == 2:
						Input.action_release("missile_next")
					elif _t == 6:
						_e_print(str(st.get("missile")) == "ATM-01P", "按一次 P:ATM-01N → ATM-01P")
						Input.action_press("missile_next")
					elif _t == 7:
						Input.action_release("missile_next")
					elif _t == 11:
						_e_print(str(st.get("missile")) == "ATM-02N", "再按一次 P:ATM-01P → ATM-02N")
						_e_step = 2
						_t = 0
				2:
					if phase == 2:
						_e_fire()
						_e_step = 3
						_t = 0
					elif _t > 400:
						_fail("E ATM-02N 6 秒内没重新锁上(进度 %.2f)" % float(st.get("lock_progress", 0.0)))
				3:
					# 发射后 10 帧:机头转开 90°,同时靶机横移 800m(断引导的导弹沿弹道直飞,必然打不中)
					if _t == 10:
						var right: Vector3 = -(_player.model.state.basis.x)
						_drone_off += right * 800.0
						_e_away = true
					if _t > 10 and not flying.is_empty() and bool(flying[0].get("lost", false)):
						_e_print(flying.size() == 1 and bool(flying[0].get("keep_lock", false)), "ATM-02N 发射 %d 帧后机头转开:断引导(在途 %d 枚)" % [_t, flying.size()])
						_e_step = 4
						_t = 0
					elif flying.is_empty() and _t > 10:
						_fail("E 02N 没断引导就自己打完了")
					elif _t > 120:
						_fail("E 机头转开 2 秒了还没断引导")
				4:
					# 机头转回靶机(目标回到锁定锥里):不重锁
					if _t == 1:
						_e_away = false
					if _t == 40:
						var shots: Array = _weapons.get("_shots")
						var still: bool = not shots.is_empty() and bool(shots[0].get("lost", false)) and bool(shots[0].state.lock_lost)
						_e_print(still, "机头转回靶机 %d 帧(目标回到 40° 锥内):不重锁(锁定进度 %.2f)" % [_t, float(st.get("lock_progress", 0.0))])
						_e_step = 5
						_t = 0
				5:
					# 等它直飞到射程耗尽;靶机不能掉血
					if _t == 20:
						# 无线电队列两条播报至少间隔 0.9s:GUIDANCE LOST 最早在上一条(FOX 1 - HOLD LOCK)之后 0.9s 上屏。
						# 弹种面板上的红字是断引导当帧就有的,无线电是补充提示
						_e_print(_e_radio().contains("GUIDANCE LOST"), "断引导约 1.2s 后无线电播报 GUIDANCE LOST(屏上:%s)" % _e_radio())
					if flying.is_empty():
						var hp: float = float(_drone.damage.hp) if is_instance_valid(_drone) else -1.0
						_e_print(hp == 60.0, "断了引导的 02N 直飞 %.1fs 后射程耗尽,横移 800m 的靶机没掉血(hp %.0f)" % [float(_t + 40) / 60.0, hp])
						_drone_off = (_player.model.state.basis * Vector3(0, 0, 1)) * 2500.0
						_e_step = 6
						_t = 0
					elif is_instance_valid(_drone) and float(_drone.damage.hp) < 60.0:
						_fail("E 断了引导的 02N 居然打中了横移 800m 的靶机")
					elif _t > 900:
						_fail("E 断引导的 02N 15 秒了还没射程耗尽")
				6:
					# 第二枚 02N:机头一直对着靶机 → 命中
					var drone_ok: bool = is_instance_valid(_drone) and float(_drone.damage.hp) >= 60.0
					if phase == 2 and flying.is_empty() and _t > 5 and int(_weapons.get("ws").ammo_left("ATM-02N")) > 0 and drone_ok:
						_e_fire()
						_e_step = 7
						_t = 0
					elif _t > 480:
						_fail("E 第二枚 02N 8 秒内没锁上 2500m 外的靶机(进度 %.2f)" % float(st.get("lock_progress", 0.0)))
				7:
					if not is_instance_valid(_drone) or float(_drone.damage.hp) < 60.0:
						var hp: float = float(_drone.damage.hp) if is_instance_valid(_drone) else 0.0
						_e_print(flying.is_empty(), "第二枚 02N 保持机头对准:%.1fs 命中,100 点伤害一发送掉 60 血的靶机(靶机血 %.0f,在途 %d 枚)" % [float(_t) / 60.0, hp, flying.size()])
						if _bad > 0:
							_fail("E 段有 %d 条检查没过" % _bad)
							return true
						print("SMOKE: PASS")
						_done = true
						quit(0)
						return true
					elif _t > 600:
						_fail("E 第二枚 02N 10 秒内没命中")
	return false
