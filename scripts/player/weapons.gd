# res://scripts/player/weapons.gd
## T9 玩家武器挂载:持有 WeaponSystem(纯逻辑)+ 机炮射线命中 + 导弹追踪 + 曳光。
## 移植自 super_plane,适配卡门线键位(design.md §12:gun/missile/flare/target_next)
## 与反馈事件(击中/击杀信号给 HUD 与无线电)。
## 导弹分型(2026-12-26,型号表 core/missile_defs.gd):P 键换弹种;ATM-02N 在途时每一步问"目标还在不在锁定范围",
## 不在就断引导(导弹沿弹道直飞,不重锁)并通知 HUD。

extends Node

signal target_hit(node: Node, amount: float)
signal target_killed(node: Node)
signal fired_missile(target: Node, missile: String)        # missile = 弹种名(ATM-01N / SPA-01P …)
signal flare_deployed
signal missile_selected(missile: String)                   # P 键换了弹种
signal missile_guidance_lost(missile: String)              # 需要保持锁定的导弹出了锁定范围(ATM-02N)

const WeaponSystem = preload("res://scripts/core/weapon_system.gd")
const MissileVisual = preload("res://scripts/fx/missile_visual.gd")
const BodyKin = preload("res://scripts/combat/body_kin.gd")

const GUN_DAMAGE := 8.0
const MISSILE_DAMAGE := 80.0   # 旧的全局伤害,只在型号表缺 damage 时兜底;实际伤害按弹种走(missile_defs.gd)
const GUN_RANGE := 2600.0
const GUN_RANGE_SPACE := 3200.0     # 太空里机炮的作用距离(瞬发命中,和大气层同一套)
const GUN_SPREAD := 0.006
const TRACER_LIFETIME := 0.08
const KEEP_RATIO := 1.25            # 自动选目标的滞回:当前目标的分数不超过最佳候选的 1.25 倍就不换
const TARGET_MAX_DIST := 30000.0    # m:更远的不当选(太空锁定距离 9km、重新包抄的门槛 60km;地面靶场的靶机留在几百公里外时不算目标)

var ws = WeaponSystem.new()
var _target_node: Node3D = null
var _target_index := -1
var _target_manual := false        # 玩家按 target_next 手动选的:保持到它死掉或离开视野
var _shots: Array = []
var _tracers: Array = []
var _pool: VfxPool
var _rig_hooked := false           # 已订阅浮动原点的挪动通知


func _ready() -> void:
	add_to_group("player_weapons")
	_pool = VfxPool.new()
	add_child(_pool)


func _physics_process(delta: float) -> void:
	var body := get_parent() as Node3D
	if body == null:
		return
	_hook_origin_rig()
	ws.set_regime(_in_space(body), BodyKin.velocity_of(body))     # 太空:锁定参数切换,导弹继承本机速度(读模型:刚体速度被引擎截在 500)
	_pick_target(body)
	var fwd: Vector3 = body.global_basis * Vector3(0, 0, 1)
	ws.update(delta, body.global_position, fwd, _target_data())
	_handle_input(body, fwd)
	_update_shots(delta, body)
	_update_tracers(delta)


## 本机是否在太空(按飞行模型的动压判定;拿不到模型时当作在大气层里)
func _in_space(body: Node3D) -> bool:
	var mdl = body.get("model")
	return mdl != null and mdl.has_method("in_space") and mdl.in_space()


func _hook_origin_rig() -> void:
	if _rig_hooked:
		return
	var rig: Node = get_tree().get_first_node_in_group("origin_rig")
	if rig == null:
		return
	rig.connect("origin_shifted", _on_origin_shifted)
	_rig_hooked = true


## 浮动原点挪了:在途导弹记在内存里的位置是节点坐标,要跟着平移(否则原点一挪,导弹瞬移几百公里)
func _on_origin_shifted(delta: Vector3) -> void:
	for rec in _shots:
		(rec.state as RefCounted).position = ((rec.state as RefCounted).position as Vector3) + delta


func _enemies() -> Array:
	var list := []
	for e in get_tree().get_nodes_in_group("enemies"):
		if is_instance_valid(e) and not (e.has_method("is_dead") and e.is_dead()):
			list.append(e)
	return list


## 目标选择。target_next 手动循环;否则自动挑"最值得打"的(距离 + 偏离机头角度),带滞回:
## 当前目标活着、还在视野里、分数不超过最佳候选的 KEEP_RATIO 倍就保持,否则换人。
## (以前选中的目标只要活着就永不更换:开局选中一架偏在旁边的靶机之后,正前方来了敌机也不换,
##  锁定进度永远卡在零点几)
func _pick_target(body: Node3D) -> void:
	var list := _enemies()
	if Input.is_action_just_pressed("target_next"):
		if not list.is_empty():
			_target_index = (_target_index + 1) % list.size()
			_target_node = list[_target_index]
			_target_manual = true
		return
	var fwd: Vector3 = body.global_basis * Vector3(0, 0, 1)
	var best: Node3D = null
	var best_score := INF
	var cur_score := INF
	for e in list:
		var to: Vector3 = e.global_position - body.global_position
		if to.length() > TARGET_MAX_DIST:
			continue
		var ang: float = rad_to_deg(fwd.normalized().angle_to(to.normalized()))
		if ang > 70.0:
			continue
		var score: float = to.length() + ang * 40.0
		if score < best_score:
			best_score = score
			best = e
		if e == _target_node:
			cur_score = score
	var cur_ok: bool = is_instance_valid(_target_node) and not _target_node.is_dead() and cur_score < INF
	if _target_manual:
		if cur_ok:
			return
		_target_manual = false
	if cur_ok and cur_score <= best_score * KEEP_RATIO:
		return
	if best == null:
		# 机头 70° 内一个候选都没有(太空里敌机可能在任何方向 —— 咬尾时就在正后方):
		# 选最近的一架,让 HUD 的目标框 / 屏外箭头有东西可指;锁定仍然只在锥内积累
		var nearest := TARGET_MAX_DIST
		for e in list:
			var d: float = (e.global_position - body.global_position).length()
			if d < nearest:
				nearest = d
				best = e
	_target_node = best
	_target_index = list.find(best)


func _target_data() -> Dictionary:
	if is_instance_valid(_target_node):
		var alive: bool = not (_target_node.has_method("is_dead") and _target_node.is_dead())
		return {"position": _target_node.global_position, "velocity": BodyKin.velocity_of(_target_node), "alive": alive}
	return {"position": Vector3.ZERO, "velocity": Vector3.ZERO, "alive": false}


func _handle_input(body: Node3D, fwd: Vector3) -> void:
	if Input.is_action_pressed("gun"):
		_fire_guns(body, fwd)
	if Input.is_action_just_pressed("missile"):
		_fire_missile(body, fwd)
	if Input.is_action_just_pressed("missile_next"):
		# P 键:在本战场的弹种之间循环(大气层 ATM 系列 / 太空 SPA 系列);都打光了就不换
		var before: String = ws.current
		if ws.cycle_missile() != before:
			missile_selected.emit(ws.current)
	if Input.is_action_just_pressed("flare"):
		if ws.deploy_flare():
			# 诱饵弹真的有用:通知敌机导弹节点,把逼近中的导弹骗到身后的诱饵点上
			get_tree().call_group("enemy_missiles", "deploy_decoy", body.global_position, BodyKin.velocity_of(body), _in_space(body))
			flare_deployed.emit()
			# (以前不看返回值:冷却中、没弹了也照样放特效、发信号)


func _fire_guns(body: Node3D, fwd: Vector3) -> void:
	if not ws.try_fire_guns():
		return
	get_tree().call_group("engine_sfx", "gun_burst")
	var axis := fwd.cross(Vector3.UP)
	if axis.length() < 1e-4:
		axis = Vector3.RIGHT
	axis = axis.normalized()
	var dir := fwd.rotated(axis, randf_range(-GUN_SPREAD, GUN_SPREAD))
	dir = dir.rotated(fwd, randf_range(-GUN_SPREAD, GUN_SPREAD))
	var from := _muzzle_pos(body, fwd)
	var space := body.get_world_3d().direct_space_state
	var rng: float = GUN_RANGE_SPACE if _in_space(body) else GUN_RANGE
	var q := PhysicsRayQueryParameters3D.create(from, from + dir * rng)
	var hit := space.intersect_ray(q)
	var end_pos: Vector3 = hit.position if hit else from + dir * rng
	if hit and hit.collider is Node and (hit.collider as Node).is_in_group("enemies"):
		var node := hit.collider as Node
		var was_dead: bool = node.has_method("is_dead") and node.is_dead()
		node.take_damage(GUN_DAMAGE)
		if not was_dead:
			target_hit.emit(node, GUN_DAMAGE)
			if node.has_method("is_dead") and node.is_dead():
				target_killed.emit(node)
	_var_tracer(from, end_pos)


func _muzzle_pos(body: Node3D, fwd: Vector3) -> Vector3:
	var model := body.get_node_or_null("Model")
	if model != null:
		for mn in ["GunMuzzleL", "GunMuzzleR"]:
			var m3 := model.get_node_or_null(mn)
			if m3 is Marker3D:
				return (m3 as Marker3D).global_position
	return body.global_position + fwd * 4.0


func _var_tracer(a: Vector3, b: Vector3) -> void:
	var line: MeshInstance3D = _pool.acquire_tracer()
	var im := line.mesh as ImmediateMesh
	im.clear_surfaces()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	im.surface_add_vertex(a)
	im.surface_add_vertex(b)
	im.surface_end()
	_tracers.append({"visual": line, "life": TRACER_LIFETIME})


func _fire_missile(body: Node3D, fwd: Vector3) -> void:
	if not is_instance_valid(_target_node) or ws.current == "":
		return
	var fired: String = ws.current            # 打光的弹种发射后会自动换到下一种,所以先记下打的是谁
	var def: Dictionary = ws.current_def()
	if not ws.try_fire_missile(body.global_position, fwd):
		return
	get_tree().call_group("engine_sfx", "missile_launch")
	var m = ws.missiles.pop_back()
	var visual := MissileVisual.build()
	add_child(visual)
	MissileVisual.aim(visual, m.position, m.rel_velocity())
	# 需要保持锁定的弹种(keep_lock)记住它自己的锁定锥和射程:在途时按它判"目标还在不在范围内",
	# 和玩家之后换到哪个弹种无关
	_shots.append({"state": m, "target": _target_node, "visual": visual, "missile": fired,
		"keep_lock": bool(def.get("keep_lock", false)), "fov": float(def.get("fov_deg", 0.0)),
		"range": float(def.get("range", 0.0)), "lost": false,
		"damage": float(def.get("damage", MISSILE_DAMAGE))})      # 伤害按弹种(ATM-01N 75 / SPA-01N 85 / 其余 100)
	_target_node.set("missile_incoming", true)
	fired_missile.emit(_target_node, fired)


func _update_shots(delta: float, body: Node3D) -> void:
	var keep: Array = []
	for rec in _shots:
		var m = rec.state
		var tgt: Node = rec.target
		var done := false
		if is_instance_valid(tgt):
			var tdata := {
				"position": (tgt as Node3D).global_position,
				"velocity": BodyKin.velocity_of(tgt),
				"alive": not (tgt.has_method("is_dead") and tgt.is_dead()),
			}
			# 需要保持锁定的导弹(ATM-02N):目标还在"机头前方的锁定锥 + 射程"里才继续引导;
			# 出过一次范围就永久断引导,导弹沿弹道直飞到射程耗尽(用户 2026-12-26 指定的规则)
			var guided := true
			if bool(rec.get("keep_lock", false)):
				guided = not bool(rec.lost) and WeaponSystem.in_lock_zone(body.global_position,
						body.global_basis * Vector3(0, 0, 1), tdata, float(rec.fov), float(rec.range))
			m.update(delta, tdata, guided)
			if bool(rec.get("keep_lock", false)) and m.lock_lost and not bool(rec.lost):
				rec.lost = true
				missile_guidance_lost.emit(String(rec.missile))
			if m.hit:
				var was_dead: bool = tgt.has_method("is_dead") and tgt.is_dead()
				var dmg: float = float(rec.get("damage", MISSILE_DAMAGE))
				tgt.take_damage(dmg)
				# 死亡爆炸由敌机 _die() 负责(避免双爆炸);存活受击不爆
				if not was_dead:
					target_hit.emit(tgt, dmg)
					if tgt.has_method("is_dead") and tgt.is_dead():
						target_killed.emit(tgt)
				tgt.set("missile_incoming", false)
				done = true
			elif m.expired:
				tgt.set("missile_incoming", false)
				done = true
		else:
			done = true
		if rec.visual is Node3D and is_instance_valid(rec.visual):
			# 朝向用相对速度:太空里导弹的运动方向是它相对发射者参考系的那一个
			MissileVisual.aim(rec.visual as Node3D, m.position, m.rel_velocity())
			if done:
				(rec.visual as Node3D).queue_free()
		if not done:
			keep.append(rec)
	_shots = keep


func _update_tracers(delta: float) -> void:
	var keep: Array = []
	for tr in _tracers:
		tr.life -= delta
		var vis: Node3D = tr.visual
		if is_instance_valid(vis):
			if tr.life > 0.0:
				keep.append(tr)
			else:
				_pool.release_tracer(vis)
	_tracers = keep


## 当前目标;已经被释放的(击落后延时回收)返回 null。
## 以前直接把 _target_node 交出去:目标死后、下一次选目标之前的那几帧,HUD 拿到的是已释放的节点,
## 赋给 Node3D 变量时每帧报 "Trying to assign invalid previously freed instance",目标框画不出来(2026-12-26 太空战冒烟查出来的)
func get_target() -> Node3D:
	return _target_node if is_instance_valid(_target_node) else null


func get_state() -> Dictionary:
	var st: Dictionary = ws.get_state()
	st["target"] = get_target()
	# 在途导弹(HUD 提示"保持锁定 / 引导已丢失"用):弹种、是否需要保持锁定、是否已经断了引导
	var flying: Array = []
	for rec in _shots:
		flying.append({"missile": String(rec.get("missile", "")), "keep_lock": bool(rec.get("keep_lock", false)),
			"lost": bool(rec.get("lost", false))})
	st["msl_inflight"] = flying
	return st
