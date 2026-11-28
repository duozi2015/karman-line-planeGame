# res://scripts/fx/flare_visual.gd
## T11 干扰弹视觉:发光点 sprite 拖尾下坠,2.5s 渐灭(与核心诱饵逻辑解耦)。

class_name FlareVisual
extends Node3D

const LIFETIME := 2.5

var _vel := Vector3.ZERO
var _life := LIFETIME
var _mesh: MeshInstance3D


static func spawn(tree: SceneTree, pos: Vector3, vel: Vector3) -> void:
	var f: FlareVisual = FlareVisual.new()
	f._vel = vel
	tree.root.add_child(f)
	f.global_position = pos


func _ready() -> void:
	_mesh = MeshInstance3D.new()
	var s := SphereMesh.new()
	s.radius = 0.35
	s.height = 0.7
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(1.0, 0.85, 0.5)
	m.emission_enabled = true
	m.emission = Color(3.2, 2.4, 1.0)
	s.material = m
	_mesh.mesh = s
	add_child(_mesh)


func _process(delta: float) -> void:
	_life -= delta
	_vel.y -= 9.8 * 0.55 * delta
	_vel *= exp(-0.6 * delta)   # 空阻
	global_position += _vel * delta
	if _life < 1.0 and _mesh != null:
		_mesh.transparency = 1.0 - _life   # MeshInstance 渐隐(几何透明)
	if _life <= 0.0:
		queue_free()
