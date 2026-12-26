# res://scripts/enemy/enemy_controller.gd
## 敌机控制器：FlightModel（真物理）+ EnemyAI（FSM 驾驶）+ DamageModel。挂在 RigidBody3D 根节点，编组 "enemies"。
## 收到导弹来袭标记（missile_incoming）时 AI 规避 + 投放干扰弹。
## 导弹：咬尾锁定玩家（core/lock_on.gd）后发射，每架 MISSILES 枚、两次发射间隔 LAUNCH_CD 秒。
##
## 坐标（2026-12-26 做太空战时理清，以前三处混用）：
##   · 飞行模型状态 = master 坐标；节点位置每一步由它换算（减去浮动原点偏移）。
##     以前直接把 master 坐标写给节点：原点一挪（轨道上必然）敌机就出现在几百上千公里外。
##   · AI 的上下文全部用 master 坐标（自己、玩家在同一套里）。以前自己的位置用 master、玩家的用节点坐标。
##   · 武器的射线 / 导弹 / 锁定用节点坐标（和物理体一致）。

extends RigidBody3D

const FM = preload("res://scripts/core/flight_model.gd")
const CI = preload("res://scripts/core/control_inputs.gd")
const EnemyAI = preload("res://scripts/core/enemy_ai.gd")
const DamageModel = preload("res://scripts/core/damage.gd")
const LockOn = preload("res://scripts/core/lock_on.gd")
const EnemyMissiles = preload("res://scripts/enemy/enemy_missiles.gd")
const OriginRigS = preload("res://scripts/world/origin_rig.gd")
const BodyKin = preload("res://scripts/combat/body_kin.gd")

const MISSILES := 2                 # 每架敌机带的导弹数
const LAUNCH_CD := 8.0              # s:两次发射之间
const LAUNCH_MIN_DIST := 300.0      # m:贴脸不发射
const GUN_RANGE := 1600.0           # m:大气层里机炮的作用距离
const GUN_RANGE_SPACE := 1800.0     # m:太空里

const CRUISE_SPEED := 220.0
const SPAWN_ALPHA := 0.018

## 敌机机型:kitbash 真机轮廓(T6)——"mig25" / "f16" / "f22",或空串走 glb 文件
@export var model_kind := "mig25"
@export var model_path := ""   # 旧 GLB 兼容分支,默认不用

var model = FM.new()
var ai = EnemyAI.new()
var damage = DamageModel.new()
var missile_incoming := false
var lock = LockOn.new()             # 对玩家的导弹锁定(Threat / HUD 读 lock.progress)
var missiles_left := MISSILES
var _launch_cd := 0.0

var _throttle := 0.8
var _fire_cd := 0.0
var _player: Node3D = null
var _dead_fx_done := false


func _ready() -> void:
	add_to_group("enemies")
	model.trim_elevator = 0.081
	model.state.basis = Basis(Vector3.RIGHT, -SPAWN_ALPHA)
	model.state.velocity = Vector3(0, 0, CRUISE_SPEED)
	_build_visual()


## 按波次导演给的位置 / 朝向 / 速度落位（都是 master 坐标）。
## 必须写进飞行模型的状态：节点的位置每一步都会被模型状态覆盖 ——
## 以前波次导演只摆节点位置，所有敌机其实都从地形坪原点起飞（大气层里也一样）。
func spawn_at(pos: Vector3, basis: Basis, vel: Vector3) -> void:
	var st = model.state
	st.position = pos
	st.basis = basis
	st.velocity = vel
	st.angular_velocity = Vector3.ZERO
	model.reset_for_spawn()                    # 承载速度按新速度重新捕获、加力回满、不在回刹
	global_transform = Transform3D(basis, OriginRigS.to_local(pos))
	linear_velocity = vel
	reset_combat()


## 重新交战:锁定、发射冷却、开火冷却从头来(出生 / 被重新包抄 / 玩家重生后的宽限)
func reset_combat() -> void:
	lock.reset()
	_launch_cd = 3.0
	_fire_cd = 1.0


## 视觉:kitbash 真机轮廓优先,glb 文件为兼容分支;机头对齐 +Z
func _build_visual() -> void:
	if has_node("Model"):
		return
	var inst: Node3D = null
	if AircraftCatalog.has(model_kind):
		var cfg: Dictionary = AircraftCatalog.get_cfg(model_kind)
		var scn: PackedScene = load(cfg["path"])
		if scn == null:
			return
		var wrapper := Node3D.new()
		var child: Node3D = scn.instantiate()
		wrapper.add_child(child)
		ModelFit.fit_cached(child, float(cfg["len"]), str(cfg["path"]) + str(cfg["len"]))
		inst = wrapper
	elif model_path != "":
		var scn: PackedScene = load(model_path)
		if scn == null:
			return
		inst = scn.instantiate()
		inst.scale = Vector3(6.0, 6.0, 6.0)
	else:
		return
	if has_node("Body"):
		get_node("Body").visible = false
	inst.name = "Model"
	add_child(inst)


func is_dead() -> bool:
	return damage.is_dead()


func take_damage(amount: float) -> void:
	var was := damage.is_dead()
	damage.take_damage(amount)
	if not was and damage.is_dead():
		_die()


## 死亡反馈:爆炸 + 通知波次导演 + 延迟回收(尸体不可再命中)
func _die() -> void:
	if _dead_fx_done:
		return
	_dead_fx_done = true
	Explosion.spawn(get_tree().root, global_position, false)   # 节点坐标:浮动原点挪动后 master 坐标会和画面对不上
	get_tree().call_group("wave_director", "on_enemy_dead", self)
	var t := get_tree().create_timer(1.2)
	t.timeout.connect(queue_free)


func _integrate_forces(s: PhysicsDirectBodyState3D) -> void:
	if damage.is_dead():
		s.linear_velocity = Vector3.ZERO
		s.angular_velocity = Vector3.ZERO
		visible = false
		return

	_fire_cd = maxf(_fire_cd - s.step, 0.0)
	if _player == null or not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player")
	var space: bool = model.in_space()
	ai.space = space
	var target_pos := Vector3.ZERO
	var target_vel := Vector3.ZERO
	var target_u := Vector3.ZERO                # 玩家的机动速度(太空):追击速度控制的基准
	var dist := INF
	if is_instance_valid(_player):
		target_pos = _master_pos(_player)
		target_vel = BodyKin.velocity_of(_player)        # 读模型:刚体速度被物理引擎截在 500m/s
		var pm = _player.get("model")
		if pm != null:
			target_u = pm.maneuver_velocity()
		dist = target_pos.distance_to(model.state.position)

	var ctx := {
		"self_pos": model.state.position,       # 全部 master 坐标
		"self_basis": model.state.basis,
		"self_vel": model.state.velocity,
		"target_pos": target_pos,
		"target_vel": target_vel,
		"health_frac": damage.hp / damage.max_hp,
		"missile_inbound": missile_incoming,      # AI 读的键名是 missile_inbound(节点属性才叫 missile_incoming)
	}
	ai.update(s.step, ctx)
	var ci = ai.control
	if space and is_instance_valid(_player) and dist < INF:
		var dir: Vector3 = (target_pos - model.state.position) / dist
		var cmd: Dictionary = EnemyAI.space_speed(dist, model.maneuver_velocity().dot(dir), target_u.dot(dir))
		ci.throttle = float(cmd["throttle"])
		ci.brake = bool(cmd["brake"])
	else:
		ci.throttle = _throttle
		ci.brake = false
	model.step(ci, s.step)
	_update_missile_lock(s.step)

	s.transform = Transform3D(model.state.basis, OriginRigS.to_local(model.state.position))
	s.linear_velocity = model.state.velocity
	s.angular_velocity = Vector3.ZERO

	# 机炮开火
	if ai.fire_wanted and _fire_cd <= 0.0:
		_fire_guns()
		_fire_cd = 0.6


## 玩家的 master 坐标(没有这个方法的节点退回节点坐标 —— 只在原点钉在地形坪时成立)
static func _master_pos(n: Node3D) -> Vector3:
	if n.has_method("get_master_position"):
		return n.get_master_position()
	return n.global_position


## 机炮：对玩家方向射线（简化伤害模型）。节点坐标:和两个物理体一致
func _fire_guns() -> void:
	if _player == null or not is_instance_valid(_player):
		return
	var fwd: Vector3 = global_basis * Vector3(0, 0, 1)
	var to_p: Vector3 = _player.global_position - global_position
	if to_p.length() > (GUN_RANGE_SPACE if model.in_space() else GUN_RANGE):
		return
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(global_position + fwd * 2.0, _player.global_position)
	var hit := space.intersect_ray(q)
	if hit and hit.collider == _player:
		_player.take_damage(10.0)


## 导弹锁定与发射。两边都用节点坐标(敌机节点的位置和玩家节点的位置在同一个坐标系里;
## model.state 是 master 坐标,浮动原点挪动后两者差一个偏移,不能混用)
func _update_missile_lock(dt: float) -> void:
	_launch_cd = maxf(_launch_cd - dt, 0.0)
	if _player == null or not is_instance_valid(_player) or _player.is_dead():
		lock.reset()
		return
	lock.update(dt, global_position, global_basis * Vector3(0, 0, 1),
			_player.global_position, _player.global_basis * Vector3(0, 0, 1))
	if not lock.locked or missiles_left <= 0 or _launch_cd > 0.0:
		return
	if ai.state == EnemyAI.State.EVADE:
		return                           # 自己被追着打的时候顾不上发射
	var to_p: Vector3 = _player.global_position - global_position
	if to_p.length() < LAUNCH_MIN_DIST:
		return
	_launch_missile(to_p.normalized())


func _launch_missile(dir: Vector3) -> void:
	var bat := EnemyMissiles.ensure(get_tree())
	if bat == null:
		return
	# 太空里导弹继承本机速度(轨道上 3 ~ 7.7km/s,不继承就追不上任何人)
	bat.call("fire", global_position + dir * 9.0, dir, model.state.velocity, model.in_space())
	missiles_left -= 1
	_launch_cd = LAUNCH_CD
	lock.break_lock()
	get_tree().call_group("radio", "say", "MISSILE INBOUND - BREAK AND FLARE!", true)
