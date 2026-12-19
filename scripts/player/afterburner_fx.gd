# res://scripts/player/afterburner_fx.gd
## T11 加力尾焰 v2(参考 flygame 双层光锥+高频闪烁,配色走 earth-migration 冰蓝):
##   外层柔和锥 + 内核亮锥,喷口位置按机型目录(fit 后真实长度);马赫环 M2 再上 shader。
## 挂在 Player 场景;加力时点燃,高频脉动。

extends Node3D

const KITBASH_TAIL_Z := {"mig25": -9.6, "racer": -5.4}

var _outer: Array = []
var _core: Array = []
var _t := 0.0


func _ready() -> void:
	var parent := get_parent()
	var id := str(parent.get("model_name")) if parent.get("model_name") != null else "racer"
	var len_m := 15.0
	var twin := false
	if AircraftCatalog.has(id):
		var cfg: Dictionary = AircraftCatalog.get_cfg(id)
		len_m = float(cfg["len"])
		twin = bool(cfg["twin"])
	else:
		len_m = absf(KITBASH_TAIL_Z.get(id, -7.0)) * 2.1
	var tail_z := -(len_m / 2.0) + len_m * 0.02
	var xs: Array = [-len_m * 0.055, len_m * 0.055] if twin else [0.0]
	for x_v in xs:
		_outer.append(_make_cone(len_m * 0.30, len_m * 0.05, Color(0.45, 0.65, 1.15), 3.2))
		_core.append(_make_cone(len_m * 0.17, len_m * 0.024, Color(0.85, 0.93, 1.25), 5.5))
	for i in _outer.size():
		var x: float = xs[i]
		(_outer[i] as MeshInstance3D).position = Vector3(x, 0, tail_z - len_m * 0.15)
		(_core[i] as MeshInstance3D).position = Vector3(x, 0, tail_z - len_m * 0.085)
		add_child(_outer[i])
		add_child(_core[i])
	visible = false


func _make_cone(length: float, radius: float, col: Color, energy: float) -> MeshInstance3D:
	var m := CylinderMesh.new()
	m.top_radius = radius * 0.12
	m.bottom_radius = radius
	m.height = length
	m.radial_segments = 14
	m.cap_bottom = false
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.albedo_color = Color(col.r, col.g, col.b, 0.7)
	mat.emission_enabled = true
	mat.emission = col
	mat.emission_energy_multiplier = energy
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var mi := MeshInstance3D.new()
	mi.mesh = m
	mi.material_override = mat
	mi.rotation = Vector3(PI / 2, 0, 0)   # 锥尖(+Y)朝 +Z 喷口,底向后展开
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


func _process(delta: float) -> void:
	_t += delta
	var snap: Dictionary = get_parent().get_snapshot() if get_parent().has_method("get_snapshot") else {}
	var afb: bool = snap.get("afterburner", false)
	var rocket: bool = snap.get("rocket", false)
	visible = afb
	if not afb:
		return
	var boost := 2.5 if rocket else (1.6 if snap.get("sprint", false) else 1.0)   # 冲刺:喷流更长更亮
	# 高频闪烁(参考 flygame:双层各自相位,读作喷流湍流而非闪烁噪点)
	var f1 := 0.78 + 0.22 * (sin(_t * 93.0) * 0.5 + 0.5) + randf_range(-0.05, 0.05)
	var f2 := 0.9 + 0.18 * (sin(_t * 141.0 + 1.3) * 0.5 + 0.5)
	for mi in _outer:
		(mi as MeshInstance3D).scale = Vector3(f1 * boost, f1 * boost, boost * (1.0 + (f1 - 1.0) * 2.0))
	for mi in _core:
		(mi as MeshInstance3D).scale = Vector3(f2, f2, 1.0 + (f2 - 1.0) * 1.4)
