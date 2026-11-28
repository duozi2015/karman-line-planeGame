# res://scripts/fx/explosion.gd
## 爆炸反馈(T9):GPUParticles 火球 + 全向光闪,一次性生成自动回收。
## 用法:Explosion.spawn(parent_node, pos, big)

class_name Explosion
extends RefCounted


static func spawn(parent: Node, pos: Vector3, big := false) -> void:
	if parent == null or not is_instance_valid(parent):
		return
	var scale := 1.6 if big else 1.0
	var gp := GPUParticles3D.new()
	gp.one_shot = true
	gp.explosiveness = 1.0
	gp.amount = 60 if big else 36
	gp.lifetime = 0.9 if big else 0.7
	gp.local_coords = false
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 80.0
	pm.initial_velocity_min = 7.0 * scale
	pm.initial_velocity_max = 16.0 * scale
	pm.gravity = Vector3(0, -7, 0)
	pm.scale_min = 0.6 * scale
	pm.scale_max = 1.8 * scale
	pm.damping_min = 2.0
	pm.damping_max = 5.0
	gp.process_material = pm
	var pmesh := SphereMesh.new()
	pmesh.radius = 0.55
	pmesh.height = 1.1
	pmesh.radial_segments = 10
	pmesh.rings = 6
	gp.draw_pass_1 = pmesh
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.albedo_color = Color(1.0, 0.62, 0.2)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.55, 0.15)
	mat.emission_energy_multiplier = 3.0
	gp.material_override = mat
	parent.add_child(gp)
	gp.global_position = pos
	gp.emitting = true
	# 光闪:能量 14→0(0.35s)
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.6, 0.25)
	light.light_energy = 14.0 if big else 8.0
	light.omni_range = 90.0 * scale
	light.position = pos
	parent.add_child(light)
	var tw := light.create_tween()
	tw.tween_property(light, "light_energy", 0.0, 0.35)
	tw.tween_callback(light.queue_free)
	# 相机踢(T7 kick 接口):爆炸越近越晃
	parent.get_tree().call_group("cam", "kick", 0.35 if big else 0.18)
	# 火粒子淡出回收
	var t2 := gp.get_tree().create_timer(gp.lifetime + 0.6)
	t2.timeout.connect(gp.queue_free)
