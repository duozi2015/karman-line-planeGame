# res://scripts/enemy/enemy_missiles.gd
## 敌机导弹:所有敌机共用这一个节点(编组 "enemy_missiles";第一次发射时由敌机创建,挂在当前场景下,
## 换场景时跟着场景一起回收)。飞行用 core/missile.gd,和玩家的导弹同一套。
##   fire(from, dir, frame_vel, space)   敌机发射:追踪玩家,命中掉 HIT_DAMAGE 点血。
##                           太空里继承敌机的速度 frame_vel、用太空参数(2026-12-26):
##                           轨道上大家 3 ~ 7.7km/s,不继承的话导弹以 120m/s 的绝对速度出膛,瞬间被甩到身后
##   deploy_decoy(pos, vel) 玩家投放诱饵弹:把正在追踪玩家、并且已经逼近到 [DECOY_NEAR, DECOY_FAR] 的导弹
##                           骗到诱饵点上。太早放(导弹还远)没用,太近也来不及 —— 这就是时机窗口
##   inbound_count()        正在追踪玩家(没被骗走)的导弹数:HUD 圆环 / 告警音经 Threat 从这里读
##   time_since_miss()      上一次"导弹没打中"距今几秒:HUD 圆环据此绿 2 秒
## 脱靶的两种来源都算"没打中":被诱饵弹骗走、燃料耗尽追不上。

extends Node

const MissileState = preload("res://scripts/core/missile.gd")
const MissileVisual = preload("res://scripts/fx/missile_visual.gd")
const Explosion = preload("res://scripts/fx/explosion.gd")
const BodyKin = preload("res://scripts/combat/body_kin.gd")

const HIT_DAMAGE := 60.0         # 玩家 100 血:一枚导弹打不死,两枚坠毁
const DECOY_NEAR := 150.0        # m:比这更近的导弹骗不走
const DECOY_FAR := 1400.0        # m:比这更远的导弹不受这一枚诱饵弹影响
const DECOY_KEEP := 0.5          # 诱饵点保留玩家速度的几成(所以会落到玩家身后)
const DECOY_KEEP_SPACE := 0.9    # 太空:轨道速度的 10% 已经是几百 m/s 的落后量,再多导弹就追不上诱饵点了
const DECOY_LIFE := 2.5          # s:诱饵点存在多久

var _player: Node3D = null
var _shots: Array = []           # {state: MissileState, decoy: {} 或诱饵点字典, visual: Node3D}
var _decoys: Array = []          # {position, velocity, life}
var _since_miss := 1.0e9         # s:没发生过就一直是很大的数
var _miss_count := 0             # 一共脱靶了几枚(测试用来区分"这一次"和"上一次")
var _last_miss_decoyed := false
var _rng := RandomNumberGenerator.new()
var _rig_hooked := false


func _ready() -> void:
	add_to_group("enemy_missiles")
	_rng.randomize()


## 拿到场景里那一个敌机导弹节点;没有就建(挂在当前场景下)
static func ensure(tree: SceneTree) -> Node:
	var n: Node = tree.get_first_node_in_group("enemy_missiles")
	if n == null:
		n = (load("res://scripts/enemy/enemy_missiles.gd") as GDScript).new()
		n.name = "EnemyMissiles"
		var parent: Node = tree.current_scene if tree.current_scene != null else tree.root
		parent.add_child(n)
	return n


func fire(from: Vector3, dir: Vector3, frame_vel: Vector3 = Vector3.ZERO, space: bool = false) -> void:
	var m = MissileState.new()
	# 稍微歪一点出膛,不全是同一个弹道
	var side := dir.cross(Vector3.UP)
	if side.length_squared() < 1.0e-6:
		side = Vector3.RIGHT
	var aim: Vector3 = dir.rotated(side.normalized(), _rng.randf_range(-0.03, 0.03)).normalized()
	m.launch(from, aim, frame_vel, MissileState.PROFILE_SPACE if space else {})
	var visual := MissileVisual.build()
	add_child(visual)
	MissileVisual.aim(visual, from, m.rel_velocity())
	_shots.append({"state": m, "decoy": {}, "visual": visual})


## 投放一枚诱饵弹。返回骗到了几枚导弹。太空里(space = true)诱饵点保留九成速度、不受"重力"下坠
func deploy_decoy(pos: Vector3, vel: Vector3, space: bool = false) -> int:
	var d := {"position": pos + Vector3(0, -2.0, 0),
		"velocity": vel * (DECOY_KEEP_SPACE if space else DECOY_KEEP) + (Vector3.ZERO if space else Vector3(0, -6.0, 0)),
		"life": DECOY_LIFE, "g": 0.0 if space else 9.0}
	_decoys.append(d)
	var pl = _player_node()
	var taken := 0
	if pl != null:
		for rec in _shots:
			if (rec.decoy as Dictionary).is_empty():
				var dist: float = ((rec.state as RefCounted).position as Vector3).distance_to(pl.global_position)
				if dist >= DECOY_NEAR and dist <= DECOY_FAR:
					rec.decoy = d
					taken += 1
	return taken


func inbound_count() -> int:
	var n := 0
	for rec in _shots:
		if (rec.decoy as Dictionary).is_empty():
			n += 1
	return n


func time_since_miss() -> float:
	return _since_miss


## 最近的、还在追踪玩家的导弹离 to 有多远;没有就返回 INF
func nearest_inbound_distance(to: Vector3) -> float:
	var best := INF
	for rec in _shots:
		if (rec.decoy as Dictionary).is_empty():
			best = minf(best, ((rec.state as RefCounted).position as Vector3).distance_to(to))
	return best


func last_miss_decoyed() -> bool:
	return _last_miss_decoyed


func miss_count() -> int:
	return _miss_count


func _player_node() -> Node3D:
	if _player == null or not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player") as Node3D
	return _player


func _physics_process(delta: float) -> void:
	if not _rig_hooked:
		var rig: Node = get_tree().get_first_node_in_group("origin_rig")
		if rig != null:
			rig.connect("origin_shifted", _on_origin_shifted)
			_rig_hooked = true
	_since_miss += delta
	for d in _decoys:
		if d.life > 0.0:
			d.life -= delta
			d.position += d.velocity * delta
			d.velocity.y -= float(d.get("g", 9.0)) * delta
	# 过期的诱饵点:导弹手里还攥着它的字典,数组里不用再留
	_decoys = _decoys.filter(func(d) -> bool: return d.life > -2.0)

	var pl = _player_node()
	var keep: Array = []
	for rec in _shots:
		var m = rec.state
		var prev: Vector3 = m.position
		var tracking: bool = (rec.decoy as Dictionary).is_empty()
		var done := false
		var hit_player := false
		if tracking:
			if pl == null or not is_instance_valid(pl) or pl.is_dead():
				done = true                         # 玩家已经不在了(坠毁 / 被打下来):导弹自毁,不算脱靶
			else:
				# 读模型速度:刚体速度被物理引擎截在 500m/s,在轨道上拿它算前置量 / 扫掠会错
				var pv: Vector3 = BodyKin.velocity_of(pl)
				m.update(delta, {"position": pl.global_position, "velocity": pv, "alive": true})
				# 扫掠命中:导弹一步能飞 10m,只比点到点的距离会从机体里穿过去
				var hit_r: float = (m as RefCounted).hit_radius()
				if _segment_distance(prev, m.position, pl.global_position) <= hit_r \
						or _segment_distance(prev, m.position, pl.global_position + (pv - (m as RefCounted).frame_vel) * delta) <= hit_r or m.hit:
					hit_player = true
					done = true
				elif m.expired:
					done = true
					_miss(false)
		else:
			var d: Dictionary = rec.decoy
			m.update(delta, {"position": d.position, "velocity": d.velocity, "alive": true})
			if m.hit or m.expired:
				done = true
				_miss(true)
		var vis: Node3D = rec.visual
		if is_instance_valid(vis):
			MissileVisual.aim(vis, m.position, (m as RefCounted).rel_velocity())
			if done:
				vis.queue_free()
		if done:
			if hit_player and pl != null and is_instance_valid(pl):
				pl.take_damage(HIT_DAMAGE)
				# 打死了:玩家自己会炸(大爆炸);只是受伤:在命中点补一个小爆炸
				if not pl.is_dead():
					Explosion.spawn(get_tree().root, m.position, false)
			else:
				Explosion.spawn(get_tree().root, m.position, false)
		else:
			keep.append(rec)
	_shots = keep


## 浮动原点挪了:在途导弹和诱饵点记在内存里的位置都是节点坐标,要跟着平移
func _on_origin_shifted(delta: Vector3) -> void:
	for rec in _shots:
		(rec.state as RefCounted).position = ((rec.state as RefCounted).position as Vector3) + delta
	for d in _decoys:
		d.position = (d.position as Vector3) + delta


func _miss(decoyed: bool) -> void:
	_since_miss = 0.0
	_miss_count += 1
	_last_miss_decoyed = decoyed


## 点 p 到线段 ab 的最近距离
static func _segment_distance(a: Vector3, b: Vector3, p: Vector3) -> float:
	var ab := b - a
	var l2 := ab.length_squared()
	if l2 < 1.0e-8:
		return p.distance_to(a)
	var t: float = clampf((p - a).dot(ab) / l2, 0.0, 1.0)
	return p.distance_to(a + ab * t)
