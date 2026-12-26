# res://scripts/core/enemy_ai.gd
## 敌机 AI（有限状态机）：PATROL → ENGAGE → EVADE → DISENGAGE。
## 纯逻辑可测：输入上下文 ctx，输出飞控指令 + 开火/干扰弹请求。
## ctx: {self_pos, self_basis, self_vel, target_pos, target_vel, health_frac, missile_inbound}
## 坐标:自己和目标必须在同一套坐标里(游戏里都用 master 坐标)。
## 太空模式(2026-12-26):space = true 时转向走"俯仰 + 偏航"(没有升力,不用压坡度),
## 追击速度由 space_speed() 给(远追近收、贴脸刹车),由控制器换算成油门 / 减速板。

class_name EnemyAI
extends RefCounted

const ControlInputs = preload("res://scripts/core/control_inputs.gd")

enum State { PATROL, ENGAGE, EVADE, DISENGAGE }

const ENGAGE_RANGE := 6000.0
const FIRE_RANGE := 1600.0
const FIRE_FOV_DEG := 14.0
const DISENGAGE_HP := 0.25
const EVADE_TIME := 2.5
const SPACE_FIRE_RANGE := 1800.0    # m:太空里机炮的作用距离(目标相对速度只有几百 m/s,可以放近一点打)
const SPACE_SPEED_MAX := 800.0      # m/s:太空机动速度上限(= AircraftStats.space_speed_max;这里是纯逻辑,读不到资源)

var state := State.PATROL
var _state_time := 0.0
var control: RefCounted = ControlInputs.new()
var fire_wanted := false
var countermeasure_wanted := false
var space := false                  # 太空模式(由控制器按动压每步设置)


func update(delta: float, ctx: Dictionary) -> void:
	_state_time += delta
	var target_pos: Vector3 = ctx.target_pos
	var self_pos: Vector3 = ctx.self_pos
	var self_basis: Basis = ctx.self_basis
	var health_frac: float = ctx.health_frac
	var missile_inbound: bool = ctx.missile_inbound

	var to_t: Vector3 = target_pos - self_pos
	var dist := to_t.length()

	# 探测到目标 → 接战
	if state == State.PATROL and dist <= ENGAGE_RANGE:
		state = State.ENGAGE
	# 威胁优先级最高：来袭导弹 → 规避
	if missile_inbound and state != State.EVADE:
		state = State.EVADE
		_state_time = 0.0
	if state == State.EVADE and _state_time > EVADE_TIME:
		state = State.ENGAGE
		_state_time = 0.0
	# 低血量 → 脱离
	if health_frac < DISENGAGE_HP and state != State.EVADE:
		state = State.DISENGAGE

	fire_wanted = false
	countermeasure_wanted = false
	var desired: Vector3 = self_basis * Vector3(0, 0, 1)  # 默认维持航向

	match state:
		State.ENGAGE:
			desired = _lead_point(to_t, ctx).normalized()
			var fwd: Vector3 = self_basis * Vector3(0, 0, 1)
			var angle_deg := rad_to_deg(fwd.normalized().angle_to(to_t / maxf(dist, 0.01)))
			fire_wanted = dist < (SPACE_FIRE_RANGE if space else FIRE_RANGE) and angle_deg < FIRE_FOV_DEG
		State.EVADE:
			countermeasure_wanted = true
			# 垂直转向威胁，做急转规避
			var axis := to_t.cross(Vector3.UP)
			if axis.length() < 1e-4:
				axis = Vector3.RIGHT
			desired = (axis.normalized() + Vector3.UP * 0.4).normalized()
		State.DISENGAGE:
			desired = (-to_t).normalized()
		State.PATROL:
			pass  # 维持航向

	if space:
		control = _space_autopilot(self_basis, desired)      # 油门 / 减速板由控制器按 space_speed() 给
	else:
		control = _autopilot(self_basis, desired)
		control.throttle = 0.9


## 追击引导：瞄向目标的前置点。前置量按**相对速度**算(目标 − 自己):
## 以前只加目标的绝对速度 —— 在轨道上那是 7.7km/s,前置点会落到几百公里外
func _lead_point(to_target: Vector3, ctx: Dictionary) -> Vector3:
	var target_vel: Vector3 = ctx.target_vel
	var self_vel: Vector3 = ctx.get("self_vel", Vector3.ZERO)
	var dist := to_target.length()
	if dist > 1.0:
		var lead_time: float = minf(dist / 1600.0, 1.2) if space else dist / 900.0
		return to_target + (target_vel - self_vel) * lead_time
	return to_target


## 自动驾驶仪：把世界系期望方向转成机体控制量。
## 按 M1 飞行模型的语义：turn = 自动压坡度的协调转弯(专门留给 AI / 鼠标操纵)，roll = 横滚角速度指令。
## 以前写的是 roll = -local.x —— 那是旧模型的"压坡度"，在新模型里等于"只要目标在侧方就一直滚"，
## 敌机发射一次导弹之后就再也对不准玩家(M1 换模型时带出来的回归，靠威胁冒烟 D 段查出来的)
## 太空自动驾驶:没有升力,不用压坡度 —— 俯仰 + 偏航一起把机头转向期望方向。
## 目标在侧后方时两个轴一起满舵,朝它所在的那一侧掉头(偏航 57°/s + 俯仰 86°/s,两秒内转过来)
func _space_autopilot(self_basis: Basis, desired_dir: Vector3) -> RefCounted:
	var ci = ControlInputs.new()
	var local: Vector3 = self_basis.inverse() * desired_dir.normalized()
	var right: float = -local.x                 # 机体 +X 是左翼,右 = −local.x
	if local.z < 0.15:
		ci.pitch = 1.0 if local.y >= 0.0 else -1.0
		ci.yaw = 1.0 if right >= 0.0 else -1.0
		return ci
	ci.pitch = clampf(local.y * 3.0, -1.0, 1.0)
	ci.yaw = clampf(right * 3.0, -1.0, 1.0)
	return ci


## 太空追击的速度指令:按距离控制接近速度 —— 远了追、近了收、贴脸就刹车,不会一头撞穿玩家。
## target_along = 玩机动速度在"我 → 玩家"方向上的分量;closing = 我的机动速度沿该方向的分量。
## 返回 {throttle(0..1, = 目标机动速度 / 上限), brake}
static func space_speed(dist: float, closing: float, target_along: float) -> Dictionary:
	var want: float
	if dist > 3000.0:
		want = 320.0
	elif dist > 1000.0:
		want = 150.0
	elif dist > 450.0:
		want = 50.0
	else:
		want = -30.0
	var goal: float = clampf(target_along + want, 0.0, SPACE_SPEED_MAX)
	var brake: bool = dist < 700.0 and closing - target_along > 220.0
	return {"throttle": goal / SPACE_SPEED_MAX, "brake": brake}


func _autopilot(self_basis: Basis, desired_dir: Vector3) -> RefCounted:
	var ci = ControlInputs.new()
	var local := self_basis.inverse() * desired_dir.normalized()
	# 机体是右手系(+Z 机头、+Y 上):local.x 是沿机体 +X 的分量,那是左翼一侧 —— 右 = −local.x。
	# turn / yaw 为正 = 向右(2026-12-20 修了整套左右的镜像;以前按 local.x 给正号,等于朝目标反一侧转)
	var right := -local.x
	if local.z < 0.0:
		# 目标/期望在正后方：朝着它所在的那一侧压坡度拉杆掉头
		ci.pitch = 1.0
		ci.turn = 1.0 if right >= 0.0 else -1.0
		return ci
	ci.pitch = clampf(local.y, -1.0, 1.0)
	ci.turn = clampf(right, -1.0, 1.0)          # 压坡度转向
	ci.yaw = clampf(right * 0.35, -1.0, 1.0)    # 方向舵只做小幅修正
	return ci