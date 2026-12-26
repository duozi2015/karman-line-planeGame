# res://tools/solid_smoke.gd
## 轨道设施实体冒烟(集成级,无头,真 Jolt 物理):碰撞体建没建起来、跟不跟着画面走,以及玩家撞上去的几种结局。
## 运行:Godot --headless --path . --script res://tools/solid_smoke.gd ++ --no-mcp      bash tools/run_solid_smoke.sh
## 按物理帧推进(Engine.get_physics_frames()),不受渲染帧率影响。
##
##   环边出生 → 实体统计 / 体素化做完 / 出生点不在任何实体里
##   撞环    → 从环外侧 4km 处以 3km/s 正对环体:停在表面(机头离壳 ≤ 十几米)、坠毁、2s 后回出生点满血
##   滑行    → 机腹离壳 10m、沿环 3km/s、法向 10m/s 压过去:贴着壳滑,不掉血,切向速度保住
##   浅陷    → 中心陷入 200m、向里 3km/s:当成被运动结构推进来的,照常碰撞 → 坠毁
##   深陷    → 中心陷入 50km、向里 30km/s:放行,从环体内侧穿出去
##   运动学  → 居住轮碰撞体跟着画面转(角速度 / 轮缘速度);悬停在轮辐前面会被转过来的轮辐撞上
##   射线    → 机炮 / 敌机用的 intersect_ray 打在环上
##   穿越    → 两根轮辐之间、电梯桁架内部扫掠过去不碰;对着轮辐 / 缆索扫掠会碰
##   显隐 / 原点 → 回到 55km 以下碰撞体撤出物理空间;回来后重摆;浮动原点挪动后仍压在画面节点上
##   卫星 / 航天器 → 飞到旁边时真模型出现、碰撞体压在模型上,扫进去会撞

extends SceneTree

const OrbitS = preload("res://scripts/core/orbit.gd")
const Orb = preload("res://scripts/core/orbit_structures.gd")
const Solids = preload("res://scripts/core/orbit_solids.gd")
const RING_TUBE_M := Orb.RING_TUBE * Orb.UNIT

var _step := 0
var _wait_pf := 0
var _world: Node = null
var _player: RigidBody3D
var _yard: Node
var _field: RefCounted
var _fails := 0
var _log: Array = []            # 最近几个物理帧的 [hp, 到地心距离, 速度]
var _last_pf := -1
var _k: Dictionary = {}         # 跨步骤暂存
var _hit_time := -1             # 已经汇报过的最近一次撞击(时刻)
var _max_us := 0                # 这一步里撞击判定最久花了多少微秒
var _us_log: Array = []         # 每个物理步的撞击判定耗时


func _check(ok: bool, what: String) -> void:
	if ok:
		print("SMOKE:   ok  %s" % what)
	else:
		_fails += 1
		printerr("SMOKE FAIL: %s" % what)


func _go(step: int, ticks: int) -> void:
	_step = step
	_wait_pf = Engine.get_physics_frames() + ticks


func _spawn() -> void:
	if _world != null:
		_world.free()
	var gs: Node = root.get_node_or_null("GameSession")
	gs.set("spawn_space", true)
	gs.set("spawn_ring", true)
	gs.set("spawn_alt_km", 0.0)
	_world = (load("res://scenes/flight_test.tscn") as PackedScene).instantiate()
	root.add_child(_world)
	_world.get_node_or_null("WaveDirector").set("_running", true)   # 只测碰撞:波次导演关掉,敌机不来捣乱
	_player = _world.get_node("Player")
	_yard = get_first_node_in_group("orbit_yard")
	_field = _yard.get("_field")


func _origin() -> Vector3:
	var ors: Node = get_first_node_in_group("origin_rig")
	return ors.origin_offset if ors != null else Vector3.ZERO


func _hp() -> float:
	return float(_player.get("damage").hp)


func _pos() -> Vector3:
	return _player.model.state.position


func _radius() -> float:
	return (_pos() - OrbitS.PLANET_C).length()


## 同步轨道环上、0 号枢纽站往东 theta 弧度处(世界系):位置 / 向外 / 向东。
## 环是圆的:偏 57.5 单位(≈5°)时直接沿切线走会偏离环面 2.5 个单位,必须按圆弧算
func _ring_pose(theta: float) -> Dictionary:
	var hb: Basis = Orb.hub_basis_master(0)
	var d: Vector3 = hb.x
	var e: Vector3 = -hb.z
	return {
		"out": d * cos(theta) + e * sin(theta),
		"east": -d * sin(theta) + e * cos(theta),
		"pos": OrbitS.PLANET_C + (d * cos(theta) + e * sin(theta)) * (Orb.GEO * Orb.UNIT),
	}


## 环边离开枢纽站和桁架斜撑都足够远的一个方位(57.5 单位 ≈ 5°,在 4° 和 6° 两根斜撑之间)
func _theta() -> float:
	return 57.5 / Orb.GEO


## 机头 fwd、"上"为 up 的右手系(机体约定:+Z 机头、+Y 升力方向)
func _basis(fwd: Vector3, up: Vector3) -> Basis:
	var z := fwd.normalized()
	var y := (up - z * up.dot(z)).normalized()
	return Basis(y.cross(z), y, z)


func _impact_str() -> String:
	var li: Dictionary = _player.last_impact
	if li.is_empty():
		return ""
	var what: String = li["name"]
	if what == "?":
		what = "?(%s)" % _owner_name(li["rid"])
	return "最近一次撞上 %s,闭合 %.0fm/s,伤害 %.0f" % [what, li["closing"], li["damage"]]


## 一个刚体 RID 是场景树里哪个节点的(排查"撞上了 ?"用)
func _owner_name(rid: RID) -> String:
	for n in root.find_children("*", "CollisionObject3D", true, false):
		if (n as CollisionObject3D).get_rid() == rid:
			return "%s(%s,层%d,组%s)" % [n.name, n.get_class(), (n as CollisionObject3D).collision_layer, str(n.get_groups())]
	return "场景树里找不到"

## 复活(冒烟里连续做几种撞击,不走 2s 重生等待)
func _revive() -> void:
	_player.get("damage").heal(999.0)
	_player.set("_respawn_timer", -1.0)


## 直接调 orbit_yard 的扫掠接口:from / motion / speed 用节点坐标,朝 motion 方向飞
func _sweep(from_node: Vector3, motion: Vector3, speed: float) -> Dictionary:
	var dir: Vector3 = motion.normalized()
	var up := Vector3.UP if absf(dir.y) < 0.99 else Vector3.RIGHT
	return _yard.resolve_player(Transform3D(_basis(dir, up), from_node), motion, dir * speed, _player.get_rid())


## 每个物理帧记一行,只留最近 _k.n 行
func _sample() -> void:
	if _field == null:
		return
	var pf := Engine.get_physics_frames()
	if pf == _last_pf:
		return
	_last_pf = pf
	_max_us = maxi(_max_us, int(_field.resolve_us))
	_us_log.append(int(_field.resolve_us))
	_log.append([_hp(), _radius(), float(_player.model.state.velocity.length())])
	if _log.size() > int(_k.get("n", 400)):
		_log.pop_front()
	_report_new_impact(pf)


## 掉血的撞击(和撞上"?"的)当场记一行,失败时好对着看
func _report_new_impact(pf: int) -> void:
	var li: Dictionary = _player.last_impact
	if li.is_empty() or int(li.get("time", -1)) <= _hit_time:
		return
	_hit_time = int(li["time"])
	if float(li["damage"]) <= 0.0 and li["name"] != "?":
		return
	print("SMOKE: info 帧%d 撞上 %s,闭合 %.0fm/s,伤害 %.0f,撞点离玩家 %s,玩家在节点坐标 %s" % [pf, li["name"], li["closing"], li["damage"],
		(li["point"] as Vector3) - _player.global_position, _player.global_position])


func _process(_delta: float) -> bool:
	if Engine.get_physics_frames() < _wait_pf:
		_sample()
		return false
	if _step >= 1 and _yard == null:
		# 场景没起来(例如编辑器正在重新导入):别空转,直接判失败退出
		_yard = get_first_node_in_group("orbit_yard")
		if _yard == null:
			printerr("SMOKE FAIL: 场景里没有 orbit_yard(flight_test 没起来?)")
			quit(1)
			return true
		_field = _yard.get("_field")
	match _step:
		0:
			_spawn()
			_go(1, 20)
		1:
			var stats: Dictionary = _yard.solid_stats()
			print("SMOKE: stats %s" % str(stats))
			_check(stats["enabled"] and stats["shown"], "环边出生:实体已建、设施在画")
			_check(stats["bodies"] >= 29 and stats["shapes"] > 5000, "刚体 %d 个 / 形状 %d 个" % [stats["bodies"], stats["shapes"]])
			_check(_player.collision_mask == 1, "玩家刚体自己的掩码没动(设施碰撞走专用查询替身,不进物理解算)")
			_check(not _player.can_sleep, "玩家刚体不会睡着(顶在壳上速度归零时回调不能停)")
			_check(_hp() == 100.0, "出生时满血")
			var still: Dictionary = _yard.resolve_player(_player.global_transform, Vector3.ZERO, Vector3.ZERO, _player.get_rid())
			_check(not still.is_empty() and still["hit"] == "" and float(still["damage"]) == 0.0, "出生点不在任何实体里")
			_go(2, 40)
		2:
			# 体素化是分帧做的:等它做完(最多等 10s)
			if int(_yard.solid_stats()["vox_jobs"]) > 0 and Engine.get_physics_frames() < 800:
				_go(2, 20)
				return false
			var stats: Dictionary = _yard.solid_stats()
			_check(stats["vox_jobs"] == 0 and stats["iss_boxes"] > 100 and stats["hubble_boxes"] > 100,
					"ISS / 哈勃体素化完毕(ISS %d 盒 / 哈勃 %d 盒)" % [stats["iss_boxes"], stats["hubble_boxes"]])
			var all_birds := true
			for i in 10:
				all_birds = all_birds and _yard.bird_body(i).is_valid()
			_check(all_birds, "10 个航天器都有碰撞体")
			# —— 撞环:环外侧 4km,机头正对环体,3km/s(1.3s 后撞上)——
			var rp := _ring_pose(_theta())
			var n: Vector3 = rp["out"]
			_player.teleport(rp["pos"] + n * (RING_TUBE_M + 4000.0), -n * 3000.0, _basis(-n, rp["east"]))
			_k = {"surface": Orb.GEO * Orb.UNIT + RING_TUBE_M, "n": 400}
			_log.clear()
			_player.last_impact = {}
			_go(3, 150)
		3:
			var surface: float = _k["surface"]
			var last: Array = _log.back() if not _log.is_empty() else [_hp(), 0.0]
			var gap: float = float(last[1]) - surface
			_check(_hp() == 0.0, "3km/s 正对环体:坠毁(hp %.0f;%s)" % [_hp(), _impact_str()])
			_check(gap > -10.0 and gap < 24.0, "停在环体表面:中心离壳 %.1fm(机头半长 6m;碰撞面与真实环面差 ±8m)" % gap)
			_go(4, 150)
		4:
			var spawn: Vector3 = Orb.ring_spawn_master().origin
			_check(_hp() == 100.0, "2s 后重生:满血")
			_check(_pos().distance_to(spawn) < 60000.0, "重生在环边出生点(偏离 %.0fkm,含重生后的飞行)" % (_pos().distance_to(spawn) / 1000.0))
			# —— 滑行:机腹离壳约 10m,沿环 3km/s,法向以 10m/s 压向壳面 ——
			var rp := _ring_pose(_theta() + 0.01)
			var n: Vector3 = rp["out"]
			var nose: Vector3 = (rp["east"] * cos(0.0033) - n * sin(0.0033)).normalized()
			_player.teleport(rp["pos"] + n * (RING_TUBE_M + 12.0), nose * 3000.0, _basis(nose, n))
			_k = {"surface": Orb.GEO * Orb.UNIT + RING_TUBE_M, "n": 400}
			_log.clear()
			_player.last_impact = {}
			_max_us = 0
			_us_log.clear()
			_field.dbg_contains = 0
			_field.dbg_sweep = 0
			_field.dbg_sweeps = 0
			_field.dbg_skip = 0
			_go(5, 240)
		5:
			var surface: float = _k["surface"]
			var tail: Array = _log.slice(maxi(_log.size() - 60, 0))
			var lo := 1e30
			var hi := -1e30
			for row in tail:
				lo = minf(lo, float(row[1]) - surface)
				hi = maxf(hi, float(row[1]) - surface)
			var v: Vector3 = _player.model.state.velocity
			_check(_hp() == 100.0, "贴着壳滑 4s:没掉血(hp %.0f;%s)" % [_hp(), _impact_str()])
			_check(lo > -10.0 and hi < 16.0, "贴在壳面上:机腹离壳 %.1f ~ %.1fm(半高 2.25m;碰撞面 ±8m)" % [lo - 2.25, hi - 2.25])
			_check(absf(v.length() - 3000.0) < 8.0, "切向速度保住(%.1fm/s)" % v.length())
			_us_log.sort()
			var cnt := _us_log.size()
			print("SMOKE: info 贴壳滑行时每物理步的撞击判定(无头,%d 步):中位 %dμs · 95分位 %dμs · 最久 %dμs" % [cnt,
			_us_log[cnt / 2] if cnt > 0 else 0, _us_log[cnt * 95 / 100] if cnt > 0 else 0, _max_us])
			print("SMOKE: info 拆开看:扫掠 %d 次共 %dμs(每次 %dμs);contains_point 计数 %d" % [_field.dbg_sweeps, _field.dbg_sweep,
				_field.dbg_sweep / maxi(_field.dbg_sweeps, 1), _field.dbg_contains])
			print("SMOKE: info 贴壳滑行 %d 步里跳过扫掠 %d 次(离设施的所有包围球都够远才会跳)" % [cnt, _field.dbg_skip])
			# 一次扫掠的代价和"离表面多远"的关系:平行于表面走 50m
			for gap in [1000000.0, 10000.0, 1000.0, 100.0, 10.0, 3.0, 0.5]:
				var rp2 := _ring_pose(_theta() + 0.06)
				var n2: Vector3 = rp2["out"]
				var from2: Vector3 = rp2["pos"] - _origin() + n2 * (RING_TUBE_M + gap)
				var t2 := Time.get_ticks_usec()
				_field.dbg_sweep = 0
				_field.dbg_sweeps = 0
				_field.dbg_skip = 0
				for rep in 20:
					_yard.resolve_player(Transform3D(_basis(rp2["east"], n2), from2), rp2["east"] * 50.0, rp2["east"] * 3000.0, _player.get_rid())
				print("SMOKE: info 离壳 %.1fm 沿环走 50m:每次判定 %dμs(%d 次扫掠,跳过 %d/20)" % [gap, (Time.get_ticks_usec() - t2) / 20, _field.dbg_sweeps / 20, _field.dbg_skip])
			# —— 浅陷:中心在壳里 200m,向里 3km/s ——
			_revive()
			var rp := _ring_pose(_theta() + 0.02)
			var n: Vector3 = rp["out"]
			_player.teleport(rp["pos"] + n * (RING_TUBE_M - 200.0), -n * 3000.0, _basis(-n, rp["east"]))
			_player.last_impact = {}
			_go(6, 6)
		6:
			_check(_hp() == 0.0, "中心陷入 200m(被运动着的结构推进来的情形):照常碰撞、坠毁(hp %.0f;%s)" % [_hp(), _impact_str()])
			# —— 深陷:中心在壳里 50km,离内侧壳面还有 141km;向里 30km/s 走 7s(210km)——
			#    要是仍被当成实体,陷着的这一段里就会被拦住(包括快到内侧壳面、深度掉到 1km 以内那一下)
			_revive()
			var rp := _ring_pose(_theta() + 0.03)
			var n: Vector3 = rp["out"]
			_player.teleport(rp["pos"] + n * (RING_TUBE_M - 50000.0), -n * 30000.0, _basis(-n, rp["east"]))
			_k = {"inner": Orb.GEO * Orb.UNIT - RING_TUBE_M}
			_player.last_impact = {}
			_go(7, 420)
		7:
			var inner: float = _k["inner"]
			_check(_hp() == 100.0, "中心陷入 50km(传送进去的):放行,不掉血(hp %.0f;%s)" % [_hp(), _impact_str()])
			_check(inner - _radius() > 20000.0 and inner - _radius() < 90000.0, "从环体内侧穿出去了(越过内侧壳面 %.0fkm,应约 70km)" % ((inner - _radius()) / 1000.0))
			# —— 居住轮碰撞体跟着画面转:先记下位姿 ——
			_k = {"wb": (_field.body_transform(_yard.wheel_body(0)) as Transform3D).basis,
					"wrot": float((_yard.get_node("YardRoot/Hub0/Wheel") as Node3D).rotation.z),
					"pf": Engine.get_physics_frames()}
			_go(8, 62)
		8:
			var wheel: Node3D = _yard.get_node("YardRoot/Hub0/Wheel")
			var hub: Node3D = _yard.get_node("YardRoot/Hub0")
			var body: RID = _yard.wheel_body(0)
			var tf: Transform3D = _field.body_transform(body)
			var want: Basis = hub.global_transform.basis.orthonormalized() * wheel.transform.basis.orthonormalized()
			_check(tf.basis.x.distance_to(want.x) < 1e-3 and tf.basis.y.distance_to(want.y) < 1e-3, "居住轮碰撞体的朝向 = 枢纽 × 轮子节点")
			_check(tf.origin.distance_to(hub.global_position) < 8.0, "居住轮碰撞体的原点压在枢纽站上(偏 %.1fm)" % tf.origin.distance_to(hub.global_position))
			var b0: Basis = _k["wb"]
			var turned: float = (Quaternion(tf.basis) * Quaternion(b0).inverse()).get_angle()
			var expect: float = Solids.wheel_omega() * float(Engine.get_physics_frames() - int(_k["pf"])) / 60.0
			_check(absf(turned - expect) < expect * 0.2 + 2e-5, "1s 后居住轮碰撞体转过 %.5frad(画面 %.5frad;轮缘 1g 应为 %.5f)"
					% [turned, float(wheel.rotation.z) - float(_k["wrot"]), expect])
			var rim: Vector3 = tf.origin + tf.basis.x * (Solids.WHEEL_R * Orb.UNIT)
			_check(absf(_field.surface_velocity(body, rim).length() - Solids.wheel_omega() * Solids.WHEEL_R * Orb.UNIT) < 400.0,
					"轮缘处表面速度 %.0fm/s(= ω·R)" % _field.surface_velocity(body, rim).length())
			_rays_and_passages()
			# —— 回到大气层:设施不画,碰撞体撤走 ——
			_player.teleport(Vector3(0, 10000.0, 0), Vector3(0, 0, 200.0))
			_go(9, 30)
		9:
			var ring: RID = _yard.ring_body()
			_check(_yard.resolve_player(_player.global_transform, Vector3(0, 0, 5000), Vector3(0, 0, 3000), _player.get_rid()).is_empty(),
					"离地 10km(设施不画):不拦")
			_check(not PhysicsServer3D.body_get_space(ring).is_valid(), "环的碰撞体撤出了物理空间")
			_check(not PhysicsServer3D.body_get_space(_yard.wheel_body(0)).is_valid(), "居住轮的碰撞体撤出了物理空间")
			# —— 回太空:碰撞体回来,并按当前原点重摆 ——
			var rp := _ring_pose(_theta() + 0.05)
			var n: Vector3 = rp["out"]
			_player.teleport(rp["pos"] + n * 600000.0, n * 500.0, _basis(n, rp["east"]))
			_go(10, 6)
		10:
			var geo: Node3D = _yard.get_node("YardRoot/GeoFrame")
			var ring: RID = _yard.ring_body()
			_check(PhysicsServer3D.body_get_space(ring).is_valid(), "回到太空:环的碰撞体回到物理空间")
			var off: float = (_field.body_transform(ring) as Transform3D).origin.distance_to(geo.global_position)
			_check(off < 8.0, "环的碰撞体原点压在 GeoFrame 上(偏 %.1fm)" % off)
			# —— 浮动原点挪 700km:静态体跟着重摆 ——
			_player.teleport(_pos() + Vector3(700000.0, 0.0, 0.0), Vector3.ZERO)
			_go(11, 8)
		11:
			var geo: Node3D = _yard.get_node("YardRoot/GeoFrame")
			var off: float = (_field.body_transform(_yard.ring_body()) as Transform3D).origin.distance_to(geo.global_position)
			_check(off < 8.0, "原点挪动 700km 后:环的碰撞体仍压在 GeoFrame 上(偏 %.1fm)" % off)
			_check(not _yard.resolve_player(_player.global_transform, Vector3.ZERO, Vector3.ZERO, _player.get_rid()).is_empty(), "原点挪动后扫掠照常工作")
			# —— 卫星:飞到 0 号卫星旁边 30km ——
			_player.teleport(_yard.sat_master(0) + Vector3(0, 30000.0, 0), Vector3.ZERO)
			_go(12, 14)
		12:
			var stats: Dictionary = _yard.solid_stats()
			var near: PackedInt32Array = _yard.get("_sat_near")
			_check(stats["sat_models"] >= 1, "卫星旁边:真模型出现了(%d 颗)" % stats["sat_models"])
			var sb: RID = _yard.sat_body(0)
			_check(sb.is_valid() and PhysicsServer3D.body_get_space(sb).is_valid(), "最近的那颗卫星带碰撞体,在物理空间里")
			if sb.is_valid() and near.size() > 0:
				var sm: Vector3 = _yard.sat_master(near[0]) - _origin()
				var bp: Vector3 = (_field.body_transform(sb) as Transform3D).origin
				_check(bp.distance_to(sm) < 3000.0, "卫星碰撞体压在模型上(偏 %.0fm)" % bp.distance_to(sm))
				var res: Dictionary = _sweep(bp + Vector3(0, 25000.0, 0), Vector3(0, -50000.0, 0), 3000.0)
				_check(res["hit"] == "Satellite" and float(res["damage"]) == 100.0, "对着卫星扫掠:撞上 %s、坠毁" % res["hit"])
				# 碰撞体必须和模型同一比例尺:本体 2.4×2.4×3.6km。曾经 km 写成 1 / UNIT(UNIT 是米),整颗卫星小了一千倍,
				# 而穿过中心的扫掠照样撞得上 —— 所以这里查尺寸,再从翼尖外侧沿 +X 扫进去(小一千倍时那里是空的)
				var half: Vector3 = ((_yard.get("_sat_solids") as Array)[0]["half"] as Vector3)
				_check(half.distance_to(Vector3(1200.0, 1200.0, 1800.0)) < 1.0, "卫星碰撞体的本体半长 %sm(应是 1200×1200×1800)" % str(half))
				var stf: Transform3D = _field.body_transform(sb)
				var res_p: Dictionary = _yard.resolve_player(Transform3D(Basis.IDENTITY, stf * Vector3(-14000.0, 0.0, 0.0)),
						stf.basis.x * 9000.0, stf.basis.x * 3000.0, _player.get_rid())
				_check(res_p["hit"] == "Satellite", "从翼尖外侧 3.7km 沿 +X 扫 9km:撞上太阳翼(实际 '%s')" % res_p["hit"])
				var res_o: Dictionary = _yard.resolve_player(Transform3D(Basis.IDENTITY, stf * Vector3(-14000.0, 0.0, 2500.0)),
						stf.basis.x * 9000.0, stf.basis.x * 3000.0, _player.get_rid())
				_check(res_o["hit"] == "", "同一条线挪到侧面 2.5km(翼展 3km 之外):不碰(实际 '%s')" % res_o["hit"])
			# —— ISS:飞到 0 号航天器旁边 30km ——
			_player.teleport(_yard.bird_master(0) + Vector3(0, 30000.0, 0), Vector3.ZERO)
			_go(13, 4)
		13:
			var bb: RID = _yard.bird_body(0)
			var bm: Vector3 = _yard.bird_master(0) - _origin()
			var bp: Vector3 = (_field.body_transform(bb) as Transform3D).origin
			_check(bp.distance_to(bm) < 3000.0, "ISS 的碰撞体压在模型上(偏 %.0fm)" % bp.distance_to(bm))
			var name := ""
			for dir in [Vector3.DOWN, Vector3.RIGHT, Vector3.BACK]:
				var res: Dictionary = _sweep(bp + dir * 400000.0, -dir * 800000.0, 3000.0)
				if res["hit"] != "":
					name = res["hit"]
			_check(name.begins_with("ISS"), "穿过 ISS 中心扫掠:撞上(实际 '%s')" % name)
			var res_h: Dictionary = _sweep((_field.body_transform(_yard.bird_body(1)) as Transform3D).origin + Vector3(0, 200000.0, 0),
					Vector3(0, -400000.0, 0), 3000.0)
			print("SMOKE: info 哈勃沿 -Y 穿心扫掠:'%s'" % res_h["hit"])
			# —— 悬停在 0 号枢纽站居住轮的吊舱前面:机体自己不动,等轮子转过来 ——
			var hub: Node3D = _yard.get_node("YardRoot/Hub0")
			var wheel: Node3D = _yard.get_node("YardRoot/Hub0/Wheel")
			# 吊舱(半径 1 单位)在轮子坐标系的 0° 处;它的前缘在 1/9 rad,再留 1s 的提前量 = 角速度 × 1s
			# (teleport 收的是 master 坐标:节点坐标 + 原点偏移)
			var a: float = float(wheel.rotation.z) + 1.0 / 9.0 + Solids.wheel_omega() * 1.0
			_player.teleport(hub.to_global(Vector3(cos(a) * 9.0, sin(a) * 9.0, 0.0)) + _origin(), Vector3.ZERO, Basis.IDENTITY)
			_player.last_impact = {}
			_go(14, 150)
		14:
			var li: Dictionary = _player.last_impact
			if _hp() != 0.0:
				var hub: Node3D = _yard.get_node("YardRoot/Hub0")
				var wheel: Node3D = _yard.get_node("YardRoot/Hub0/Wheel")
				var lp: Vector3 = hub.to_local(_player.global_position) / Orb.UNIT
				var inside: Array = _field.contains_point(_player.global_position)
				print("SMOKE: info 悬停排查:玩家在枢纽坐标(单位) %s,极角 %.4frad;轮子转角 %.4frad;此刻在实体里:%s;玩家速度 %s" % [
					lp, atan2(lp.y, lp.x), float(wheel.rotation.z), str(inside), _player.model.state.velocity])
				var wb: Dictionary = _field._bodies[_yard.wheel_body(0)]
				print("SMOKE: info 居住轮刚体:角速度 %s 线速度 %s" % [wb["ang_v"], wb["lin_v"]])
			_check(_hp() == 0.0 and li.get("name", "") == "Hub0.wheel", "悬停在吊舱前面:被转过来的居住轮撞上、坠毁(hp %.0f;%s)" % [_hp(), _impact_str()])
			_check(absf(float(li.get("closing", 0.0)) - Solids.wheel_omega() * 9.0 * Orb.UNIT) < 300.0,
				"撞上的闭合速度 = 吊舱处的轮缘速度 %.0fm/s(应 %.0f)" % [float(li.get("closing", 0.0)), Solids.wheel_omega() * 9.0 * Orb.UNIT])
			if _fails == 0:
				print("SMOKE: PASS (solid)")
				quit(0)
			else:
				printerr("SMOKE: FAILED (%d)" % _fails)
				quit(1)
			return true
	_sample()
	return false


## 射线打在环上;轮辐之间 / 桁架内部穿得过去;对着轮辐 / 缆索扫掠会撞
func _rays_and_passages() -> void:
	var space := _player.get_world_3d().direct_space_state
	var rp := _ring_pose(_theta() + 0.04)
	var n: Vector3 = rp["out"]
	var centre: Vector3 = rp["pos"] - _origin()
	# 射线(机炮曳光 / 敌机视线用):从环外 1km / 100km / 1200km 打向环心,都要落在环体表面。
	# 曾经三个距离全部落空 —— 根因不是射线,是缆索 / 圆柱的实体变换带着 UNIT 缩放(局部坐标 -1.4e12 米)
	for dist in [1000.0, 100000.0, 1200000.0]:
		var hit: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(centre + n * (RING_TUBE_M + dist), centre))
		var off: float = ((hit["position"] as Vector3).distance_to(centre) - RING_TUBE_M) if not hit.is_empty() else 1.0e30
		_check(not hit.is_empty() and hit.get("rid") == _yard.ring_body() and absf(off) < 100.0,
			"射线从环外 %.0fkm 打向环心:落在环体表面(偏离壳面 %.1fm)" % [dist / 1000.0, off])
	var hub: Node3D = _yard.get_node("YardRoot/Hub0")
	var wheel: Node3D = _yard.get_node("YardRoot/Hub0/Wheel")
	var axle: Vector3 = hub.global_transform.basis.orthonormalized().z
	var across: Vector3 = axle * (10.0 * Orb.UNIT)
	var rot := float(wheel.rotation.z)
	# 两根轮辐之间(轮子坐标系的 30° 处,半径 9 单位),沿轴穿过整个轮子
	var window_from: Vector3 = hub.to_global(Vector3(cos(rot + PI / 6.0) * 9.0, sin(rot + PI / 6.0) * 9.0, -5.0))
	var res: Dictionary = _yard.resolve_player(Transform3D(Basis.IDENTITY, window_from), across, axle * 3000.0, _player.get_rid())
	_check(not res.is_empty() and res["hit"] == "" and res["moved"] == across, "两根轮辐之间穿过去:不碰(实际 '%s')" % res["hit"])
	if res["hit"] != "":
		print("SMOKE: info 轮辐窗口撞点 = 枢纽坐标(单位) %s" % (hub.to_local(res["point"]) / Orb.UNIT))
	# 正对一根轮辐
	var spoke_from: Vector3 = hub.to_global(Vector3(cos(rot) * 9.0, sin(rot) * 9.0, -5.0))
	var res_s: Dictionary = _yard.resolve_player(Transform3D(Basis.IDENTITY, spoke_from), across, axle * 3000.0, _player.get_rid())
	_check(res_s["hit"] == "Hub0.wheel", "对着轮辐扫掠:撞上(实际 '%s')" % res_s["hit"])

	# 电梯桁架内部:离轴 0.4 单位(25km),沿缆索走 2000km —— 缆索在 1.25 单位的三角形顶点上,磁轨在轴心,都不挡
	var elev: Node3D = _yard.get_node("YardRoot/Elevator0")
	var up: Vector3 = elev.global_transform.basis.orthonormalized().y
	var side: Vector3 = elev.global_transform.basis.orthonormalized().x
	var inside: Vector3 = elev.to_global(Vector3(0.4, 100.0, 0.0))
	var along: Vector3 = up * (31.0 * Orb.UNIT)
	var res_e: Dictionary = _yard.resolve_player(Transform3D(Basis.IDENTITY, inside), along, up * 3000.0, _player.get_rid())
	_check(not res_e.is_empty() and res_e["hit"] == "" and res_e["moved"] == along, "电梯桁架内部穿过去:不碰(实际 '%s')" % res_e["hit"])
	# 朝 +X 那根缆索(在 (1.25, 0))横着走 0.95 单位
	var to_cable: Vector3 = side * (0.95 * Orb.UNIT)
	var res_c: Dictionary = _yard.resolve_player(Transform3D(Basis.IDENTITY, inside), to_cable, side * 3000.0, _player.get_rid())
	_check(res_c["hit"] == "Elevator0", "对着缆索扫掠:撞上(实际 '%s')" % res_c["hit"])

	# 枢纽轴杆的端部:轴杆(半径 3 单位、长 26 单位)比 MAX_LEN 长,是切成几节接起来的。
	# 链的两端必须是平的 —— 端盖(收口锥,半径 2.3 单位)旁边、离轴 2.67 单位的地方沿轴扫过去不该撞上任何东西。
	# 全用胶囊时两头的半球比端面多伸出一个半径(3 单位 = 191km),这里会被一堵看不见的墙拦住
	var past_end: Vector3 = hub.to_global(Vector3(2.67, 0.0, 16.47))
	var res_h: Dictionary = _yard.resolve_player(Transform3D(Basis.IDENTITY, past_end), -axle * (3.13 * Orb.UNIT), -axle * 3000.0, _player.get_rid())
	_check(res_h["hit"] == "", "枢纽端盖旁边、离轴 2.67 单位沿轴扫 200km:不碰(实际 '%s')" % res_h["hit"])
	# 端盖自己是实体:在 z = 13.5 单位处从离轴 3 单位朝着轴扫,撞上它的侧面
	var radial: Vector3 = hub.global_transform.basis.orthonormalized().x
	var res_v: Dictionary = _yard.resolve_player(Transform3D(Basis.IDENTITY, hub.to_global(Vector3(3.0, 0.0, 13.5))),
			-radial * (1.2 * Orb.UNIT), -radial * 3000.0, _player.get_rid())
	_check(res_v["hit"] == "Hub0", "对着端盖侧面扫掠:撞上(实际 '%s')" % res_v["hit"])
