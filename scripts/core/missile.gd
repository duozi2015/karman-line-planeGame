# res://scripts/core/missile.gd
## 导弹状态：追踪目标、燃料耗尽、命中判定。纯逻辑可测。
## 目标以 Dictionary 传入：{position: Vector3, velocity: Vector3, alive: bool}
## 坐标：发射者、目标、导弹都用同一套节点坐标；浮动原点挪动时由持有者把 position 平移（见 origin_rig 的 origin_shifted）。
##
## 两套参数（2026-12-26 太空战）：
##   大气层（PROFILE_AIR）：速度就是绝对速度，和以前一个数不差。
##   太空（PROFILE_SPACE）：继承发射者的速度 frame_vel，自己的"相对速度"从 init 加速到 max ——
##   追击、转向、前置量都在发射者的参考系里算。轨道上大家都是 3 ~ 7.7km/s，不继承的话导弹连自家尾焰都追不上
##   （以前在太空里发射的导弹以 120m/s 的绝对速度出膛，瞬间被甩到视线外）。

class_name MissileState
extends RefCounted

const PROFILE_AIR := {"init": 120.0, "accel": 800.0, "max": 620.0, "turn": 2.4, "fuel": 9.0, "hit_r": 9.0, "lead": false}
const PROFILE_SPACE := {"init": 200.0, "accel": 700.0, "max": 1000.0, "turn": 2.4, "fuel": 10.0, "hit_r": 12.0, "lead": true}

# 旧名字保留：大气层的参数，别处还按名字引用
const MAX_SPEED := 620.0     # m/s 巡航
const INIT_SPEED := 120.0    # m/s 出膛
const ACCEL_RATE := 800.0    # m/s² 加速
const TURN_RATE := 2.4       # rad/s 最大转向率
const FUEL_TIME := 9.0       # s 动力时间
const HIT_RADIUS := 9.0      # m 命中半径

var position: Vector3 = Vector3.ZERO
var velocity: Vector3 = Vector3.ZERO      # 绝对速度 = frame_vel + 相对速度
var frame_vel: Vector3 = Vector3.ZERO     # 发射者参考系的速度（大气层里是 0）
var fuel := FUEL_TIME
var hit := false             # 已命中
var expired := false         # 燃料耗尽/脱离（脱靶）
var _p: Dictionary = PROFILE_AIR
var _age := 0.0


## frame = 发射者的速度（太空里继承；大气层里不传 = 0）。profile 省略 = 大气层参数
func launch(from: Vector3, dir: Vector3, frame: Vector3 = Vector3.ZERO, profile: Dictionary = {}) -> void:
	position = from
	frame_vel = frame
	_p = PROFILE_AIR if profile.is_empty() else profile
	fuel = float(_p["fuel"])
	velocity = frame_vel + dir.normalized() * float(_p["init"])


func hit_radius() -> float:
	return float(_p["hit_r"])


## 相对发射者参考系的速度（大气层里就是 velocity 本身）
func rel_velocity() -> Vector3:
	return velocity - frame_vel


func update(delta: float, target: Dictionary) -> void:
	_age += delta
	var t_pos: Vector3 = target.get("position", position)      # 空字典 = 没有目标:直飞到燃料耗尽
	var t_vel: Vector3 = target.get("velocity", Vector3.ZERO)
	var alive: bool = target.get("alive", false)
	var rel: Vector3 = velocity - frame_vel

	# —— 转向：向目标引导，转弯受 turn 限制。太空里带前置量：目标相对发射者参考系的位移 ——
	var to_target: Vector3 = t_pos - position
	var dist := to_target.length()
	if dist > 0.01 and alive:
		var desired_dir: Vector3 = to_target / dist
		if bool(_p["lead"]):
			var t_go: float = dist / maxf(rel.length(), 1.0)
			desired_dir = (to_target + (t_vel - frame_vel) * t_go).normalized()
		var max_turn := float(_p["turn"]) * delta
		var ang := rel.normalized().angle_to(desired_dir) if rel.length() > 0.01 else 0.0
		var turn := minf(ang, max_turn)
		if ang > 1e-4:
			var axis := rel.normalized().cross(desired_dir).normalized()
			rel = rel.rotated(axis, turn)

	# —— 加速到巡航 ——
	var spd := rel.length()
	var target_spd := minf(float(_p["max"]), spd + float(_p["accel"]) * delta)
	rel = rel.normalized() * target_spd if spd > 0.01 else rel
	velocity = frame_vel + rel

	# —— 前进 ——
	var p0: Vector3 = position
	position += velocity * delta

	# —— 燃料/命中 ——
	# 命中按这一步扫过的线段判,并兼顾目标在这一步里的位移(目标相对发射者参考系的速度 × dt):
	# 以前只看"步末那一点到目标"的距离 —— 相对速度 1000m/s、目标迎面 400m/s 时一步 23m、命中半径 12m,
	# 迎头对射会从目标身上穿过去。敌机导弹那边早就是扫掠判,这里是 2026-12-26 做太空战时补齐的
	fuel -= delta
	if fuel <= 0.0:
		expired = true
		velocity = frame_vel                # 熄火后跟着参考系飘（大气层里 frame_vel = 0，和以前一样停住）
	var hr: float = float(_p["hit_r"])
	if dist < hr or _segment_distance(p0, position, t_pos) <= hr \
			or _segment_distance(p0, position, t_pos + (t_vel - frame_vel) * delta) <= hr:
		hit = true


func is_done() -> bool:
	return hit or expired


## 点 p 到线段 ab 的最近距离(扫掠命中用)
static func _segment_distance(a: Vector3, b: Vector3, p: Vector3) -> float:
	var ab := b - a
	var l2 := ab.length_squared()
	if l2 < 1.0e-8:
		return p.distance_to(a)
	var t: float = clampf((p - a).dot(ab) / l2, 0.0, 1.0)
	return p.distance_to(a + ab * t)
