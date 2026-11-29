# res://scripts/world/origin_rig.gd
## 浮动原点(earth-migration 蒸馏):master 世界坐标(GDScript double)全链路,
## 仅节点变换走 float32;玩家节点离原点 >25km 时 rebase,锚定节点(地形)平移跟随。

extends Node

const OriginRigS = preload("res://scripts/world/origin_rig.gd")   # 自引用供静态访问

static var instance: Node = null

var origin_offset := Vector3.ZERO   # 双精度
var _player: Node = null


func _ready() -> void:
	instance = self
	add_to_group("origin_rig")


## master 世界坐标 → 场景局部坐标
static func to_local(p_master: Vector3) -> Vector3:
	return p_master - (instance.origin_offset if instance != null else Vector3.ZERO)


func _process(_d: float) -> void:
	if _player == null or not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player")
	if _player == null or not _player.has_method("get_master_position"):
		return
	var mp: Vector3 = _player.get_master_position()
	var node_p: Vector3 = mp - origin_offset
	if node_p.length() > 25000.0:
		origin_offset = mp   # rebase
	# 锚定节点(地形)平移:地形世界锚 = 0
	var terrain := get_tree().get_first_node_in_group("terrain_anchor")
	if terrain != null:
		terrain.position = -origin_offset
