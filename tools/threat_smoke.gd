# res://tools/threat_smoke.gd
## 威胁链路冒烟(无头,加载真实场景,按物理帧推进)。这一条链路以前是断的:敌机不会发射导弹、
## 诱饵弹骗不了任何东西、"MISSILE" 告警在自己的导弹追敌机时才亮。
##   A 敌机导弹命中:玩家掉血
##   B 导弹逼近时放诱饵弹:导弹被骗走、脱靶,玩家不掉血
##   C 诱饵弹放太早(导弹还远):骗不到,照样命中 —— 时机窗口是真的
##   D 敌机咬尾 → 锁定 → 发射;HUD 中央圆环:红闪 → (放诱饵弹)绿 2 秒 → 回到红闪
## 运行:bash tools/run_threat_smoke.sh

extends SceneTree

const Threat = preload("res://scripts/combat/threat.gd")
const ReticleLogic = preload("res://scripts/hud/reticle_logic.gd")
const EnemyMissiles = preload("res://scripts/enemy/enemy_missiles.gd")
const ENEMY_SCENE := preload("res://scenes/enemy.tscn")

const MAX_TICKS := 1800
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
					print("SMOKE: PASS")
					_done = true
					quit(0)
				return true
	return false
