# res://scripts/camera/chase_cam.gd
## 简化追尾相机(T7 前置版,手感打磨仍归 T7):滞后跟随 + 注视机头前方。
## 挂在场景里的 Camera3D 上,target_path 指向玩家。

extends Camera3D

@export var target_path: NodePath
@export var distance := 30.0
@export var height := 8.0
@export var follow_tau := 0.15  # 越小越"咬",越大越"飘"

var _target: Node3D
var _pos: Vector3


func _ready() -> void:
	_target = get_node_or_null(target_path) as Node3D
	if _target:
		_pos = _cam_pos_for(_target)
		global_position = _pos


func _cam_pos_for(t: Node3D) -> Vector3:
	return t.global_position - t.global_transform.basis.z * distance + Vector3.UP * height


func _process(delta: float) -> void:
	if _target == null:
		return
	var k := 1.0 - exp(-delta / maxf(follow_tau, 0.001))
	_pos = _pos.lerp(_cam_pos_for(_target), k)
	global_position = _pos
	look_at(_target.global_position + _target.global_transform.basis.z * 10.0, Vector3.UP)
