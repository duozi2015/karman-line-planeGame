# res://scripts/fx/vfx_pool.gd
## T17 对象池(参考 flygame VfxPool):曳光弹高频小对象不进 GC。
## 预建 ImmediateMesh 线段实例循环复用;top_level 隔离玩家位移。

class_name VfxPool
extends Node

const SIZE := 48

var _free: Array = []
var _mat: StandardMaterial3D


func _ready() -> void:
	add_to_group("vfx_pool")
	_mat = StandardMaterial3D.new()
	_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat.albedo_color = Color(1.0, 0.85, 0.4, 1.0)
	_mat.emission_enabled = true
	_mat.emission = Color(1.0, 0.7, 0.2)
	_mat.emission_energy_multiplier = 3.0


func acquire_tracer() -> MeshInstance3D:
	var mi: MeshInstance3D
	if _free.size() > 0:
		mi = _free.pop_back()
	else:
		mi = MeshInstance3D.new()
		mi.mesh = ImmediateMesh.new()
		mi.material_override = _mat
		mi.top_level = true   # 顶点是世界坐标,不受玩家位移继承
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)   # 仅新建时挂一次,复用不重复挂
	mi.visible = true
	return mi


func release_tracer(mi: MeshInstance3D) -> void:
	if is_instance_valid(mi):
		mi.visible = false
		_free.append(mi)
