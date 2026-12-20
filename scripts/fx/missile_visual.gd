# res://scripts/fx/missile_visual.gd
## 导弹的外观:弹体模型 + 尾烟,玩家和敌机的导弹共用。
## 弹体约定机头朝 +Z(和飞机一样),aim() 负责让 +Z 对准速度方向。

class_name MissileVisual
extends RefCounted


static func build() -> Node3D:
	var visual := Node3D.new()
	var cfg: Dictionary = AircraftCatalog.get_cfg("missile")
	var mscn: PackedScene = load(cfg["path"])
	if mscn != null:
		var mchild: Node3D = mscn.instantiate()
		visual.add_child(mchild)
		ModelFit.fit_cached(mchild, float(cfg["len"]), str(cfg["path"]) + str(cfg["len"]))
	# 导弹尾烟(GPUParticles):白灰小烟柱
	var trail := GPUParticles3D.new()
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, 0, -1)
	pm.spread = 6.0
	pm.initial_velocity_min = 1.5
	pm.initial_velocity_max = 3.5
	pm.gravity = Vector3(0, 1.2, 0)
	pm.scale_min = 0.35
	pm.scale_max = 0.9
	trail.process_material = pm
	var pmat := StandardMaterial3D.new()
	pmat.albedo_color = Color(0.75, 0.76, 0.8, 0.55)
	pmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	pmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	trail.draw_pass_1 = SphereMesh.new()
	(trail.draw_pass_1 as SphereMesh).radius = 0.32
	(trail.draw_pass_1 as SphereMesh).height = 0.64
	trail.material_override = pmat
	trail.amount = 70
	trail.lifetime = 1.1
	trail.local_coords = false
	visual.add_child(trail)
	return visual


## 让弹体对准速度方向(速度太小或正好竖直时不转)
static func aim(visual: Node3D, pos: Vector3, vel: Vector3) -> void:
	var d := vel.normalized() if vel.length_squared() > 1.0e-6 else Vector3(0, 0, 1)
	var up := Vector3.UP if absf(d.dot(Vector3.UP)) < 0.999 else Vector3.RIGHT
	# looking_at 让局部 -Z 朝向给定方向;弹头在 +Z,所以传反方向
	visual.global_transform = Transform3D(Basis.looking_at(-d, up), pos)
