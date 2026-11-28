# res://scripts/player/afterburner_fx.gd
## T11 加力尾焰:读 flight_controller 快照(throttle/afterburner),驱动尾部
## 冰蓝加色锥体显隐与脉动(马赫环 M0 用脉动近似,M2 再上 shader)。
## 挂在 Player 场景;按机体型号取尾部偏移。

extends Node3D

const TAIL_Z := {"f16": -7.8, "f22": -9.0, "mig25": -9.2, "racer": -5.4}

var _cone: MeshInstance3D
var _halo: MeshInstance3D


func _ready() -> void:
	var z: float = TAIL_Z.get(get_parent().get("model_name") if get_parent().get("model_name") != null else "racer", -7.0)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.albedo_color = Color(0.45, 0.65, 1.15)
	mat.emission_enabled = true
	mat.emission = Color(0.45, 0.65, 1.15)
	mat.emission_energy_multiplier = 4.0
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var m := CylinderMesh.new()
	m.top_radius = 0.06
	m.bottom_radius = 0.5
	m.height = 1.0
	m.radial_segments = 16
	_cone = MeshInstance3D.new()
	_cone.mesh = m
	_cone.material_override = mat
	_cone.rotation = Vector3(-PI / 2, 0, 0)   # 锥尖朝 +Z 前方,锥底向后展开
	_cone.position = Vector3(0, 0, z - 0.4)
	add_child(_cone)
	_halo = MeshInstance3D.new()
	var hm := SphereMesh.new()
	hm.radius = 0.5
	hm.height = 1.0
	hm.radial_segments = 16
	hm.rings = 8
	_halo.mesh = hm
	_halo.material_override = mat
	_halo.position = Vector3(0, 0, z - 0.2)
	add_child(_halo)


func _process(_delta: float) -> void:
	var snap: Dictionary = get_parent().get_snapshot() if get_parent().has_method("get_snapshot") else {}
	var thr: float = snap.get("throttle", 0.0)
	var afb: bool = snap.get("afterburner", false)
	var strength: float = 0.0
	if afb:
		strength = 1.0
	elif thr > 0.9:
		strength = (thr - 0.9) / 0.1 * 0.5
	if strength <= 0.02:
		_cone.visible = false
		_halo.visible = false
		return
	_cone.visible = true
	_halo.visible = true
	var t := Time.get_ticks_msec() / 1000.0
	var pulse := 0.9 + 0.1 * sin(t * 34.0)   # 高频脉动在小尺度读作火焰抖动
	var len_s: float = (2.0 + 2.6 * strength) * pulse
	_cone.scale = Vector3(0.8 + 0.3 * strength, 0.8 + 0.3 * strength, len_s)
	_cone.position.z = TAIL_Z.get(_model_key(), -7.0) - 0.4 - len_s * 0.5
	_halo.scale = Vector3(0.7 + 0.5 * strength, 0.7 + 0.5 * strength, 0.7 + 0.5 * strength) * pulse


func _model_key() -> String:
	var v = get_parent().get("model_name")
	return v if v != null else "racer"
