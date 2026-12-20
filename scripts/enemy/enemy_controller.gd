# res://scripts/enemy/enemy_controller.gd
## 敌机控制器：FlightModel（真物理）+ EnemyAI（FSM 驾驶）+ DamageModel。
## 挂在 RigidBody3D 根节点。编组 "enemies"。
## 收到导弹来袭标记（missile_incoming）时 AI 规避+投放干扰弹。
## 导弹：咬尾锁定玩家（core/lock_on.gd）后发射，每架 MISSILES 枚、两次发射间隔 LAUNCH_CD 秒
##（以前敌机只会机炮，"被敌机锁定 / 导弹来袭"这两个状态在游戏里根本不会发生）。

extends RigidBody3D

const FM = preload("res://scripts/core/flight_model.gd")
const CI = preload("res://scripts/core/control_inputs.gd")
const EnemyAI = preload("res://scripts/core/enemy_ai.gd")
const DamageModel = preload("res://scripts/core/damage.gd")
const LockOn = preload("res://scripts/core/lock_on.gd")
const EnemyMissiles = preload("res://scripts/enemy/enemy_missiles.gd")

const MISSILES := 2                 # 每架敌机带的导弹数
const LAUNCH_CD := 8.0              # s:两次发射之间
const LAUNCH_MIN_DIST := 300.0      # m:贴脸不发射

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
	var target_pos := Vector3.ZERO
	var target_vel := Vector3.ZERO
	if is_instance_valid(_player):
		target_pos = _player.global_position
		target_vel = _player.linear_velocity

	var ctx := {
		"self_pos": model.state.position,
		"self_basis": model.state.basis,
		"target_pos": target_pos,
		"target_vel": target_vel,
		"health_frac": damage.hp / damage.max_hp,
		"missile_inbound": missile_incoming,
	}
	ai.update(s.step, ctx)
	var ci = ai.control
	ci.throttle = _throttle
	model.step(ci, s.step)
	_update_missile_lock(s.step)

	s.transform = Transform3D(model.state.basis, model.state.position)
	s.linear_velocity = model.state.velocity
	s.angular_velocity = Vector3.ZERO

	# 机炮开火
	if ai.fire_wanted and _fire_cd <= 0.0:
		_fire_guns()
		_fire_cd = 0.6


## 机炮：对玩家方向射线（简化伤害模型）
func _fire_guns() -> void:
	if _player == null or not is_instance_valid(_player):
		return
	var fwd: Vector3 = model.state.basis * Vector3(0, 0, 1)
	var to_p: Vector3 = _player.global_position - model.state.position
	if to_p.length() > 1600.0:
		return
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(model.state.position + fwd * 2.0, _player.global_position)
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
	bat.call("fire", global_position + dir * 9.0, dir)
	missiles_left -= 1
	_launch_cd = LAUNCH_CD
	lock.break_lock()
	get_tree().call_group("radio", "say", "MISSILE INBOUND - BREAK AND FLARE!", true)
