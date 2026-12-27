# res://tools/space_combat_smoke.gd
## 太空战冒烟(无头,加载真实场景,按物理帧推进)。2026-12-26。
##   A 太空波次:--space ring 下敌机刷在玩家周围 3–6km,速度对齐,节点位置扣了浮动原点偏移
##   B 敌机接战:追到玩家附近、机炮命中掉血、咬尾发射导弹;不会一头撞穿玩家
##   C 玩家的导弹:太空里锁定 → 发射(继承本机速度)→ 命中(80 伤害)→ 击落
##   D 诱饵弹:逼近时投放 → 导弹被骗走 → 圆环变绿 → 玩家不掉血
##   E 原点挪动:导弹在途时玩家瞬移 600km 触发 rebase → 导弹位置跟着平移,不瞬移
##   F 重新包抄:被甩到 2000km 外的敌机回到玩家附近
##   G 没带 --space、在太空被击落 → 就地重生在轨道上(不回地面)
##   H 冲刺甩导弹:按住加力拉开 → 导弹脱靶;松开后速度回到轨道速度
##   I 轨道出击(--space ring)下被击落 → 就地重生:位置、机头、速度都不动(以前被送回环边出生点,敌机留在身后几十公里)
## 运行:bash tools/run_space_combat_smoke.sh

extends SceneTree

const OrbitS = preload("res://scripts/core/orbit.gd")
const OriginRigS = preload("res://scripts/world/origin_rig.gd")
const EnemyMissiles = preload("res://scripts/enemy/enemy_missiles.gd")
const ReticleLogic = preload("res://scripts/hud/reticle_logic.gd")
const ENEMY_SCENE := preload("res://scenes/enemy.tscn")

var _f := 0
var _pf := -1
var _world: Node
var _player: RigidBody3D
var _hud: Node
var _wd: Node
var _bat: Node
var _weapons: Node
var _phase := 0
var _t := 0                       # 当前阶段内的物理帧
var _done := false
var _v := {}                      # 跨阶段记下的观测值
var _bad := 0                     # 没过的检查项数:只要有一条,最后就不打印 PASS


func _hp() -> float:
	return float(_player.damage.hp)


func _state() -> int:
	return int(_hud.call("reticle_state"))


func _check(ok: bool, what: String) -> void:
	if ok:
		print("SMOKE:   ok  %s" % what)
	else:
		_bad += 1                   # 只打印不计数的活:检查没过也照样走到 PASS。2026-12-26 补上
		printerr("SMOKE FAIL: %s" % what)


func _fail(msg: String) -> void:
	printerr("SMOKE FAIL: %s" % msg)
	_done = true
	quit(1)


func _next() -> void:
	_phase += 1
	_t = 0


## 波次刷出来的敌机(场景里常驻的靶机不算)
func _enemies() -> Array:
	var list := []
	for e in get_nodes_in_group("enemies"):
		if is_instance_valid(e) and e.has_method("spawn_at") and not e.is_dead():
			list.append(e)
	return list


func _nearest_enemy() -> float:
	var best := INF
	for e in _enemies():
		best = minf(best, (e as Node3D).global_position.distance_to(_player.global_position))
	return best


func _clear_threats() -> void:
	for e in _enemies():
		e.free()
	for rec in _bat.get("_shots"):
		if is_instance_valid(rec.visual):
			(rec.visual as Node).queue_free()
	_bat.set("_shots", [])
	Input.action_release("afterburner")


## 从玩家正后方 dist 米处朝玩家发射一枚敌机导弹(继承给定的参考系速度)
func _fire_at_player(dist: float, frame: Vector3) -> void:
	var b: Basis = _player.global_basis
	var from: Vector3 = _player.global_position - b.z * dist + b.y * 25.0
	_bat.call("fire", from, (_player.global_position - from).normalized(), frame, true)


func _offset() -> Vector3:
	return OriginRigS.instance.origin_offset if OriginRigS.instance != null else Vector3.ZERO


func _spawn_world(ring: bool) -> void:
	if _world != null:
		_world.free()
		_world = null
		_player = null
	var gs: Node = root.get_node_or_null("GameSession")
	gs.set("spawn_space", ring)
	gs.set("spawn_ring", ring)
	gs.set("spawn_alt_km", 0.0)
	_world = (load("res://scenes/flight_test.tscn") as PackedScene).instantiate()
	root.add_child(_world)
	_player = _world.get_node("Player")
	_hud = _world.get_node("HUD")
	_wd = _world.get_node("WaveDirector")
	_weapons = _player.get_node("Weapons")
	_weapons.connect("target_hit", _on_target_hit)
	_weapons.connect("target_killed", _on_target_killed)
	_bat = EnemyMissiles.ensure(self)


## 武器节点的击中信号在扣血之后发出:此刻目标剩的血就是"这一击之后剩多少"
func _on_target_hit(node: Node, amount: float) -> void:
	if not bool(_v.get("c_hit_seen", false)):
		_v["c_hit_seen"] = true
		_v["c_hp_after"] = float(node.damage.hp)
		_v["c_hit_amount"] = amount


func _on_target_killed(_node: Node) -> void:
	_v["c_kill"] = int(_v.get("c_kill", 0)) + 1


func _process(_delta: float) -> bool:
	if _done:
		return true
	if _world == null:
		_spawn_world(true)
		return false
	var pf := int(Engine.get_physics_frames())
	if pf == _pf:
		return false
	_pf = pf
	_f += 1
	_t += 1
	if _f > 14000:
		_fail("跑了 %d 物理帧还没走完(阶段 %d)" % [_f, _phase])
		return true

	match _phase:
		0:
			# ———— A:太空波次 ————
			if _t < 90:
				return false
			var list: Array = _enemies()
			_check(_offset().length() > 1.0e6, "A 环边:浮动原点跟着玩家(偏移 %.0fkm)" % (_offset().length() / 1000.0))
			_check(int(_wd.get("wave")) == 1 and list.size() == 4, "A --space ring 也会刷敌机:第 1 波 4 架(实际 %d 架;以前是观景模式)" % list.size())
			var band := true
			var vel_ok := true
			var aimed := 0
			var worst := 0.0
			for e in list:
				var d: float = (e as Node3D).global_position.distance_to(_player.global_position)
				band = band and d > 2200.0 and d < 7000.0
				var dv: float = (e.model.state.velocity - _player.model.state.velocity).length()
				vel_ok = vel_ok and dv < 600.0
				var nose: Vector3 = (e as Node3D).global_basis * Vector3(0, 0, 1)
				if nose.dot((_player.global_position - (e as Node3D).global_position).normalized()) > 0.9:
					aimed += 1
				# 节点位置必须和"模型状态换算出的节点位置"一致(扣了原点偏移):以前直接写 master 坐标,敌机在几万公里外
				worst = maxf(worst, (e as Node3D).global_position.distance_to(OriginRigS.to_local(e.model.state.position)))
			_check(band, "A 敌机在玩家周围 2.2–7km 内(最近 %.0fm)" % _nearest_enemy())
			_check(vel_ok, "A 速度对齐(和玩家的速度差 < 600m/s;玩家速度 %.0fm/s)" % _player.model.state.velocity.length())
			_check(aimed >= 3, "A 至少 3 架机头对着玩家(实际 %d 架)" % aimed)
			_check(worst < 1.0, "A 节点位置 = 模型状态 − 原点偏移(最大偏差 %.2fm)" % worst)
			_check(get_nodes_in_group("world_anchor").filter(func(n: Node) -> bool: return is_instance_valid(n)).size() == 0, "A 轨道出击不带地面靶场的靶机(剩 %d 架;以前留在地形坪上空,被甩到 15km 外还会被选成目标)" % get_nodes_in_group("world_anchor").filter(func(n: Node) -> bool: return is_instance_valid(n)).size())
			_v["min_d"] = INF
			_v["gun_hit"] = false
			_v["missile"] = false
			_v["flash"] = false
			print("SMOKE: A 玩家速度 %.0fm/s(刚体速度读数 %.0fm/s,被物理引擎截在 500),敌机最近 %.0fm" % [_player.model.state.velocity.length(), _player.linear_velocity.length(), _nearest_enemy()])
			_next()

		1:
			# ———— B:敌机接战 ————
			if _hp() < 100.0:
				_v["gun_hit"] = true
			_player.damage.heal(999.0)              # 玩家站着不动挨打:回血,让它撑到看完整个过程
			_v["min_d"] = minf(float(_v["min_d"]), _nearest_enemy())
			if _bat.call("inbound_count") > 0:
				_v["missile"] = true
			_v["flash"] = bool(_v["flash"]) or _state() == int(ReticleLogic.State.FLASH)
			if bool(_v["gun_hit"]) and bool(_v["missile"]) and float(_v["min_d"]) < 2500.0:
				_check(float(_v["min_d"]) < 2500.0, "B 敌机追到了 2.5km 以内(最近 %.0fm,%.1fs)" % [float(_v["min_d"]), float(_t) / 60.0])
				_check(bool(_v["gun_hit"]), "B 敌机机炮命中:玩家掉过血")
				_check(bool(_v["missile"]), "B 敌机咬尾发射了导弹(%.0fs 内)" % (float(_t) / 60.0))
				_check(bool(_v["flash"]), "B 导弹来袭时圆环红闪")
				_check(float(_v["min_d"]) > 90.0, "B 没有一头撞穿玩家(最近 %.0fm)" % float(_v["min_d"]))
				_v["fired"] = 0
				_v["last_fire"] = -999
				_v["locked_seen"] = false
				_v["c_hit_seen"] = false
				_v["c_kill"] = 0
				_next()
			elif _t > 4500:
				_check(float(_v["min_d"]) < 2500.0, "B 敌机追到了 2.5km 以内(最近 %.0fm)" % float(_v["min_d"]))
				_check(bool(_v["gun_hit"]), "B 敌机机炮命中:玩家掉过血")
				_check(bool(_v["missile"]), "B 敌机咬尾发射了导弹")
				_fail("B 75 秒内敌机没有完成'追上 + 机炮命中 + 发射导弹'")
				return true
			return false

		2:
			# ———— C:玩家的导弹 ————
			_player.damage.heal(999.0)
			var tgt: Node3D = _weapons.call("get_target")
			if tgt == null or not is_instance_valid(tgt) or tgt.is_dead():
				if _t > 2400:
					_fail("C 40 秒内武器系统没有选到目标(活着的敌机 %d 架)" % _enemies().size())
					return true
				return false
			# 把机头对准当前目标(测试替玩家瞄准;速度不受影响 —— 太空里机动速度为 0,轨道速度不随机头转)
			var dir: Vector3 = (tgt.global_position - _player.global_position).normalized()
			var up: Vector3 = _player.global_basis.y
			if absf(dir.dot(up)) > 0.98:
				up = Vector3.RIGHT
			_player.model.state.basis = Basis.looking_at(-dir, up)
			var st: Dictionary = _weapons.call("get_state")
			if int(st.get("lock_phase", 0)) == 2:
				_v["locked_seen"] = true
			if bool(_v["locked_seen"]) and _t - int(_v["last_fire"]) >= 90 and int(_v["fired"]) < 3:
				_player.model.state.basis = Basis.looking_at(-dir, up)
				_weapons.call("_fire_missile", _player, _player.model.state.basis * Vector3(0, 0, 1))
				_v["fired"] = int(_v["fired"]) + 1
				_v["last_fire"] = _t
				var d0: float = tgt.global_position.distance_to(_player.global_position)
				print("SMOKE: C 第 %d 枚导弹发射:目标距离 %.0fm,圆环状态 %d(2 = 已锁定)" % [int(_v["fired"]), d0, _state()])
			# 击落靠信号观察:目标一死,武器系统下一步就换到下一架,在这里轮询"目标死了没"永远看不到
			# (2026-12-26 第一次跑就是这样误报的:三枚导弹其实全都命中了)
			if int(_v.get("c_kill", 0)) > 0:
				var after: float = float(_v.get("c_hp_after", -1.0))
				_check(bool(_v["locked_seen"]), "C 太空里建立了锁定(圆环变红)")
				# SPA-01N 伤害 85(用户 2026-12-27):第一枚 100 → 15,第二枚击落
				_check(after > 10.0 and after < 20.0 and absf(float(_v.get("c_hit_amount", 0.0)) - 85.0) < 0.5, "C 第一枚导弹命中:敌机 100 → %.0f 血(伤害 %.0f)" % [after, float(_v.get("c_hit_amount", 0.0))])
				_check(int(_v["fired"]) >= 2 and int(_v["fired"]) <= 3, "C 击落第一架:一共发射 %d 枚,%.1fs" % [int(_v["fired"]), float(_t) / 60.0])
				_next()
			elif _t > 2400:
				_fail("C 40 秒内没能用导弹击落目标(发射 %d 枚,锁定过 = %s,击中过 = %s)" % [int(_v["fired"]), str(_v["locked_seen"]), str(_v.get("c_hit_seen", false))])
				return true
			return false

		3:
			# ———— D:诱饵弹 ————
			if _t == 1:
				_clear_threats()
			if _t == 40:
				print("SMOKE: D 从正后方 1500m 发射一枚敌机导弹(继承玩家速度)")
				_fire_at_player(1500.0, _player.model.state.velocity)
			if _t < 41:
				return false
			if not bool(_v.get("d_fired", false)):
				_v["d_fired"] = true
			var nd: float = float(_bat.call("nearest_inbound_distance", _player.global_position))
			if not bool(_v.get("d_decoyed", false)):
				_v["d_flash"] = bool(_v.get("d_flash", false)) or _state() == int(ReticleLogic.State.FLASH)
				if nd <= 900.0:
					var n: int = int(_bat.call("deploy_decoy", _player.global_position, _player.model.state.velocity, true))
					_v["d_decoyed"] = true
					_v["d_decoy_t"] = _t
					_check(n == 1, "D 导弹到 %.0fm 时放诱饵弹:骗到 %d 枚(实际 %d)" % [nd, 1, n])
			elif not bool(_v.get("d_green", false)):
				if _state() == int(ReticleLogic.State.MISS):
					_v["d_green"] = true
					_v["d_green_t"] = _t
			elif _state() != int(ReticleLogic.State.MISS):
				var held := float(_t - int(_v["d_green_t"])) / 60.0
				_check(bool(_v.get("d_flash", false)), "D 导弹来袭时圆环红闪")
				_check(bool(_v["d_green"]), "D 导弹被骗走脱靶:圆环变绿,持续 %.2fs" % held)
				_check(_hp() >= 100.0, "D 玩家没掉血(hp %.0f)" % _hp())
				_check(int(_bat.call("inbound_count")) == 0, "D 没有导弹还在追踪")
				_next()
			elif _t > 900:
				_fail("D 诱饵弹之后 15 秒内圆环没有变绿(状态 %d,脱靶数 %d)" % [_state(), int(_bat.call("miss_count"))])
				return true
			return false

		4:
			# ———— E:原点挪动时导弹不瞬移 ————
			if _t == 1:
				_v["e_offset0"] = _offset()
				print("SMOKE: E 从正后方 4500m 发射一枚敌机导弹,1 秒后玩家瞬移 600km")
				_fire_at_player(4500.0, _player.model.state.velocity)
			if _t < 61:
				return false
			if _t == 61:
				var m0: Vector3 = _player.get_master_position()
				_v["e_m0"] = m0
				_player.teleport(m0 + _player.global_basis.z * 600000.0, _player.model.state.velocity, _player.global_basis)
				var shots: Array = _bat.get("_shots")
				if shots.is_empty():
					_fail("E 导弹已经不在了(应还在途)")
					return true
				_v["e_shot0"] = ((shots[0].state as RefCounted).position as Vector3) + _offset()
			if _t < 100:
				return false
			var shots2: Array = _bat.get("_shots")
			if not shots2.is_empty():
				_v["e_shot1"] = ((shots2[0].state as RefCounted).position as Vector3) + _offset()
			var moved: float = (_v["e_shot1"] as Vector3).distance_to(_v["e_shot0"] as Vector3)
			_check(_offset().distance_to(_v["e_offset0"]) > 5.0e5, "E 玩家瞬移 600km 后浮动原点跟着挪了(偏移变化 %.0fkm)" % (_offset().distance_to(_v["e_offset0"]) / 1000.0))
			_check(moved < 2500.0, "E 在途导弹的位置跟着平移:master 位置 0.65 秒内只前进了 %.0fm(不平移的话会差 600km)" % moved)
			_v["e_minhp"] = _hp()
			_next()

		5:
			# ———— E 续:那枚导弹追不上,脱靶;F:被甩远的敌机重新包抄 ————
			_v["e_minhp"] = minf(float(_v["e_minhp"]), _hp())
			if _t == 1 and not bool(_v.get("f_spawned", false)):
				_v["f_spawned"] = true
				var e: RigidBody3D = ENEMY_SCENE.instantiate()
				root.add_child(e)
				var m: Vector3 = _player.get_master_position()
				var b: Basis = _player.global_basis
				e.spawn_at(m - b.z * 2000000.0, b, _player.model.state.velocity)
				_v["f_t"] = _t
				print("SMOKE: F 把一架敌机放到 2000km 外(速度和玩家相同)")
			if _bat.call("inbound_count") > 0 or _t < 240:
				if _t > 900:
					_fail("E/F 15 秒内导弹没有脱靶")
				return false
			_check(float(_v["e_minhp"]) >= 100.0, "E 玩家在 600km 外:导弹追不上、玩家没掉血(hp %.0f)" % float(_v["e_minhp"]))
			var list5: Array = _enemies()
			var d5: float = (list5[0] as Node3D).global_position.distance_to(_player.global_position) if list5.size() > 0 else INF
			_check(list5.size() == 1 and d5 < 8000.0, "F 2000km 外的敌机 %.1f 秒内重新包抄回到玩家 %.0fm 内" % [(240 - int(_v["f_t"])) / 60.0 + 4.0, d5])
			_check(_bat.call("miss_count") >= 2, "E/F 两枚导弹都记为脱靶(脱靶数 %d)" % int(_bat.call("miss_count")))
			_clear_threats()
			_next()

		6:
			# ———— G:没带 --space、在太空被击落 → 就地重生 ————
			if _t == 1:
				_spawn_world(false)
				return false
			if _t == 30:
				_player.teleport(Vector3(0, 300000.0, 0), Vector3(0, 0, sqrt(OrbitS.GM / (OrbitS.PLANET_R + 300000.0))), Basis.IDENTITY)
				return false
			if _t < 70:
				return false
			if not bool(_v.get("g_killed", false)):
				_v["g_killed"] = true
				_check(bool(_player.model.in_space()), "G 从地面(没带 --space)来到 300km 轨道:算在太空")
				_check(str((_weapons.call("get_state") as Dictionary).get("missile")) == "SPA-01N", "G 从大气层爬上太空:弹种自动从 ATM 系列换成 SPA-01N")
				var list6: Array = _enemies()
				var d6 := INF
				for e in list6:
					d6 = minf(d6, (e as Node3D).global_position.distance_to(_player.global_position))
				_check(list6.size() == 4 and d6 < 8000.0, "G 地面那一波的 4 架敌机跟着上了轨道(最近 %.0fm)" % d6)
				_player.take_damage(9999.0)
				_v["g_t"] = _t
				return false
			if _player.is_dead():
				_v["g_hidden"] = bool(_v.get("g_hidden", false)) or not _player.visible
				if _t - int(_v["g_t"]) > 300:
					_fail("G 被击落 5 秒后还没重生")
				return false
			var alt: float = OrbitS.altitude(_player.get_master_position())
			_check(bool(_v.get("g_hidden", false)), "G 被击落的 2 秒里机体是隐藏的")
			_check(alt > 290000.0, "G 在太空里被击落 → 就地重生在轨道上(高度 %.0fkm;以前回地面 2km)" % (alt / 1000.0))
			_check(_hp() >= 100.0 and _player.visible, "G 重生:满血、机体重新显示(%.1f 秒)" % (float(_t - int(_v["g_t"])) / 60.0))
			_clear_threats()
			_next()

		7:
			# ———— H:冲刺甩导弹 ————
			if _t == 30:
				_v["h_v0"] = _player.model.state.velocity
				_v["h_minhp"] = _hp()
				print("SMOKE: H 从正后方 2500m 发射一枚敌机导弹,同时按住加力冲刺 2.5 秒")
				_fire_at_player(2500.0, _player.model.state.velocity)
				Input.action_press("afterburner")
			if _t == 180:
				Input.action_release("afterburner")
				_v["h_release"] = _player.model.state.velocity.length()
			if _t > 30:
				_v["h_minhp"] = minf(float(_v["h_minhp"]), _hp())
			if _t < 180 + 360:
				return false
			var v: Vector3 = _player.model.state.velocity
			var shots7: Array = _bat.get("_shots")
			_check(float(_v["h_minhp"]) >= 100.0, "H 冲刺把导弹甩掉:玩家没掉血(hp %.0f),在途导弹 %d 枚" % [float(_v["h_minhp"]), shots7.size()])
			_check(float(_v["h_release"]) > 6000.0, "H 松开加力时的速度 %.0fm/s(轨道 %.0f + 冲刺)" % [float(_v["h_release"]), (_v["h_v0"] as Vector3).length()])
			_check(v.distance_to(_v["h_v0"]) < 60.0, "H 松开 6 秒后回到轨道速度(现在 %.0fm/s,原 %.0fm/s)" % [v.length(), (_v["h_v0"] as Vector3).length()])
			_clear_threats()
			_next()

		8:
			# ———— I:轨道出击模式下被击落 → 就地重生 ————
			if _t == 1:
				_spawn_world(true)                 # 和主菜单"轨道出击"同一个入口
				return false
			if _t < 600:
				_player.damage.heal(999.0)         # 先沿环飞 10 秒(离出生点约 30km);这期间敌机的火力不算数
				return false
			if _t == 600:
				var vm: Vector3 = _player.model.state.velocity
				_v["i_p0"] = _player.get_master_position()
				_v["i_v0"] = vm
				# 机头故意偏离航向 60°(太空里机头经常指着别处):重生后机头和速度都原样保留,谁也不改谁
				var side: Vector3 = vm.normalized().cross(Vector3.RIGHT)
				side = side.normalized() if side.length() > 0.1 else Vector3.UP
				var n: Vector3 = vm.normalized().rotated(side, deg_to_rad(60.0))
				_player.model.state.basis = Basis.looking_at(-n, side.cross(n).normalized())
				_player.take_damage(9999.0)
			if _player.is_dead():
				if _t > 900:
					_fail("I 被击落 5 秒后还没重生")
				return false
			var dpos: float = _player.get_master_position().distance_to(_v["i_p0"])
			var v: Vector3 = _player.model.state.velocity
			var v0: Vector3 = _v["i_v0"]
			_check(dpos < 2000.0, "I --space ring 下被击落:就地重生(离坠毁点 %.0fm;以前送回环边出生点,差约 30km)" % dpos)
			var nose: Vector3 = (_player.model.state.basis * Vector3(0, 0, 1)).normalized()
			_check(v.distance_to(v0) < 60.0, "I 重生后速度和死亡那一刻一样、机头朝向不变(速度 %.0fm/s,原来 %.0fm/s;机头和航向的夹角 %.0f°,原来 60°)" % [v.length(), v0.length(), rad_to_deg(nose.angle_to(v.normalized()))])
			_check(_hp() >= 100.0 and _player.visible, "I 重生:满血、机体重新显示")
			_next()

		9:
			# ———— J:P 键在太空里切换弹种(导弹分型,2026-12-26)————
			var st: Dictionary = _weapons.call("get_state")
			if _t == 1:
				_check(str(st.get("missile")) == "SPA-01N", "J 太空里默认弹种是 SPA-01N(本战场共 %d 枚)" % int(st.get("missiles", 0)))
				var names: Array = []
				for r in st.get("missile_rows", []):
					names.append(str(r["name"]))
				_check(names == ["SPA-01N", "SPA-01P"], "J 太空里只有 SPA 系列(%s);ATM 系列带不上天" % str(names))
				Input.action_press("missile_next")
			elif _t == 2:
				Input.action_release("missile_next")
			elif _t == 6:
				_check(str(st.get("missile")) == "SPA-01P", "J 按一次 P:SPA-01N → SPA-01P")
				Input.action_press("missile_next")
			elif _t == 7:
				Input.action_release("missile_next")
			elif _t == 11:
				_check(str(st.get("missile")) == "SPA-01N", "J 再按一次 P:SPA-01P → SPA-01N(循环)")
				if _bad > 0:
					_fail("有 %d 条检查没过" % _bad)
					return true
				print("SMOKE: PASS (space combat)")
				_done = true
				quit(0)
			return false
	return false
