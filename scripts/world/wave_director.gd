# res://scripts/world/wave_director.gd
## 波次导演:击杀 N 架 → 下一波 → 结算(M0:3 波 × 4 机),30 分钟连续游玩闭环。
## 敌机在玩家四周环形刷新。两种战场(2026-12-26 太空战):
##   · 大气层:2.5–4km 的环上,随机方位与高度偏置,各自朝随机方向巡航。
##     (以前只摆了节点位置、没写进飞行模型 —— 所有敌机其实都从地形坪原点起飞)
##   · 太空:按玩家的速度刷在玩家周围 3–6km(速度对齐 + 朝玩家的接近分量),机头对着玩家。
##     以前 --space 是观景模式,不刷敌机。
## 太空里还会"重新包抄":玩家冲刺走了、或者从地面爬上来之后,被甩到 60km 以外(或还留在下层)的敌机
## 重新刷回玩家附近 —— 否则仗打着打着敌人全丢在几千公里外,这一波永远打不完。

extends Node

const ENEMY_SCENE := preload("res://scenes/enemy.tscn")
const ENEMY_KINDS := ["mirage2000", "f14b", "f16", "f22"]

const SPACE_DIST_MIN := 3000.0      # m:太空出生环的近端
const SPACE_DIST_MAX := 6000.0      # m:远端
const SPACE_APPROACH := 120.0       # m/s:出生时朝玩家的接近分量
const RECALL_DIST := 60000.0        # m:离玩家超过这么远的敌机重新包抄
const RECALL_CHECK := 0.5           # s:检查间隔

@export var player_path: NodePath
@export var waves_total := 3
@export var wave_size := 4

var wave := 0
var _alive := 0
var _player: Node3D
var _running := false
var _recall_t := 0.0


func _ready() -> void:
	add_to_group("wave_director")
	_player = get_node_or_null(player_path) as Node3D
	call_deferred("start")


func start() -> void:
	if _running:
		return
	_running = true
	if _player_space():
		_clear_range_drones()
	_next_wave()


## 地面靶场的练习靶机属于大气层:轨道出击时不带。它们是悬停在地形坪上空的冻结刚体,轨道上玩家以 3km/s
## 把它们甩在身后,却还会被选成目标(2026-12-26 拍太空战截图时:15km 外一架靶机顶着 +3027m/s 的接近速度当了目标)
func _clear_range_drones() -> void:
	for d in get_tree().get_nodes_in_group("world_anchor"):
		if is_instance_valid(d) and d.is_in_group("enemies"):
			d.queue_free()


func _physics_process(delta: float) -> void:
	_recall_t -= delta
	if _recall_t > 0.0:
		return
	_recall_t = RECALL_CHECK
	if not _player_space():
		return
	# 太空里:被甩远的、还留在下层大气里的敌机 → 重新包抄
	var rng := RandomNumberGenerator.new()
	for e in get_tree().get_nodes_in_group("enemies"):
		if not is_instance_valid(e) or not e.has_method("spawn_at"):
			continue                                  # 靶机不参与
		if e.is_dead():
			continue
		var lost: bool = e.global_position.distance_to(_player.global_position) > RECALL_DIST or not e.model.in_space()
		if lost:
			var sp: Dictionary = space_spawn(_player.get_master_position(), _player.model.state.basis,
					_player.model.state.velocity, rng)
			e.spawn_at(sp["pos"], sp["basis"], sp["vel"])


func _player_space() -> bool:
	return _player != null and is_instance_valid(_player) and _player.get("model") != null \
			and _player.model.in_space()


## 太空出生点(都是 master 坐标):玩家周围 3–6km、偏前方(方位 ±70°、仰角 ±35°),
## 速度 = 玩家速度 + 朝玩家的接近分量,机头对着玩家。纯函数,单测在这里锁几何。
static func space_spawn(pp: Vector3, pb: Basis, pv: Vector3, rng: RandomNumberGenerator) -> Dictionary:
	var az: float = rng.randf_range(-1.2, 1.2)
	var el: float = rng.randf_range(-0.6, 0.6)
	var dist: float = rng.randf_range(SPACE_DIST_MIN, SPACE_DIST_MAX)
	var dir: Vector3 = (pb * Vector3(sin(az) * cos(el), sin(el), cos(az) * cos(el))).normalized()
	var pos: Vector3 = pp + dir * dist
	var to_p: Vector3 = (pp - pos).normalized()
	var basis := Basis.looking_at(-to_p, pb.y)     # Godot 的 looking_at 让 −Z 指向目标;机头是 +Z,所以传反方向
	return {"pos": pos, "basis": basis, "vel": pv + to_p * SPACE_APPROACH}


func _next_wave() -> void:
	if wave >= waves_total:
		_finish()
		return
	wave += 1
	var in_space := _player_space()
	if in_space:
		get_tree().call_group("radio", "say", "ORBITAL CONTACTS · WAVE %d · %d BANDITS" % [wave, wave_size])
	else:
		get_tree().call_group("radio", "say", "WAVE %d INBOUND · %d BANDITS" % [wave, wave_size])
	var rng := RandomNumberGenerator.new()
	rng.seed = wave * 7919 + 11
	var base: Vector3 = _player.get_master_position() if _player != null and _player.has_method("get_master_position") \
			else Vector3(0, 2000, 0)
	for i in wave_size:
		var e: RigidBody3D = ENEMY_SCENE.instantiate()
		e.model_kind = ENEMY_KINDS[(wave - 1 + i) % ENEMY_KINDS.size()]
		get_tree().root.add_child(e)
		var az := TAU * (float(i) / wave_size) + rng.randf_range(-0.4, 0.4)
		if in_space:
			var sp: Dictionary = space_spawn(base, _player.model.state.basis, _player.model.state.velocity, rng)
			e.spawn_at(sp["pos"], sp["basis"], sp["vel"])
		else:
			var dist := rng.randf_range(2500.0, 4000.0)
			var pos := base + Vector3(sin(az) * dist, rng.randf_range(-350.0, 500.0), cos(az) * dist)
			var basis := Basis(Vector3.UP, rng.randf_range(0.0, TAU))
			e.spawn_at(pos, basis, basis * Vector3(0.0, 0.0, 220.0))
		_alive += 1


func on_enemy_dead(_e: Node) -> void:
	_alive -= 1
	if _alive > 0:
		return
	if wave < waves_total:
		get_tree().call_group("radio", "say", "WAVE %d CLEARED" % wave)
		call_deferred("_next_wave")
	else:
		call_deferred("_finish")


## 这一波还有敌机活着(配乐切战斗曲的依据;场景里常驻的靶机不算)
func is_engaged() -> bool:
	return _running and _alive > 0


func _finish() -> void:
	_running = false
	var score_txt := "MISSION COMPLETE"
	for h in get_tree().get_nodes_in_group("hud"):
		if h.has_method("mission_complete"):
			h.mission_complete(score_txt)
	get_tree().call_group("radio", "say", "MISSION COMPLETE · RTB", true)
	var t := get_tree().create_timer(12.0)
	t.timeout.connect(_restart)


## 30 分钟连续游玩闭环:整段任务自动重开
func _restart() -> void:
	wave = 0
	_alive = 0
	_running = true
	get_tree().call_group("radio", "say", "NEW SORTIE BEGIN", true)
	_next_wave()
