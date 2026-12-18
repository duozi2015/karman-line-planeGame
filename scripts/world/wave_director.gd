# res://scripts/world/wave_director.gd
## T12 波次导演:击杀 N 架 → 下一波 → 结束结算(M0:3 波 × 4 机)。
## 敌机在玩家四周环形刷新(2.5–4km,随机方位与高度偏置)。
## 结算:广播 "hud" mission_complete(带评分),M0 无失败判定(玩家会重生)。

extends Node

const ENEMY_SCENE := preload("res://scenes/enemy.tscn")
const ENEMY_KINDS := ["mirage2000", "f14b", "f16", "f22"]

@export var player_path: NodePath
@export var waves_total := 3
@export var wave_size := 4

var wave := 0
var _alive := 0
var _player: Node3D
var _running := false


func _ready() -> void:
	add_to_group("wave_director")
	_player = get_node_or_null(player_path) as Node3D
	if GameSession.spawn_space:
		set_process(false)   # --space 观景模式:只看太空,不刷敌机
		return
	call_deferred("start")


func start() -> void:
	if _running:
		return
	_running = true
	_next_wave()


func _next_wave() -> void:
	if wave >= waves_total:
		_finish()
		return
	wave += 1
	get_tree().call_group("radio", "say", "WAVE %d INBOUND · %d BANDITS" % [wave, wave_size])
	var rng := RandomNumberGenerator.new()
	rng.seed = wave * 7919 + 11
	for i in wave_size:
		var az := TAU * (float(i) / wave_size) + rng.randf_range(-0.4, 0.4)
		var dist := rng.randf_range(2500.0, 4000.0)
		var base := _player.global_position if _player != null else Vector3(0, 2000, 0)
		var pos := base + Vector3(sin(az) * dist, rng.randf_range(-350.0, 500.0), cos(az) * dist)
		var e: RigidBody3D = ENEMY_SCENE.instantiate()
		e.model_kind = ENEMY_KINDS[(wave - 1 + i) % ENEMY_KINDS.size()]
		get_tree().root.add_child(e)
		e.global_position = pos
		e.rotation.y = rng.randf_range(0.0, TAU)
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
