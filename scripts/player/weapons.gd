# res://scripts/player/weapons.gd
## T9 玩家武器挂载:持有 WeaponSystem(纯逻辑)+ 机炮射线命中 + 导弹追踪 + 曳光。
## 移植自 super_plane,适配卡门线键位(design.md §12:gun/missile/flare/target_next)
## 与反馈事件(击中/击杀信号给 HUD 与无线电)。

extends Node

signal target_hit(node: Node, amount: float)
signal target_killed(node: Node)
signal fired_missile(target: Node)
signal flare_deployed

const WeaponSystem = preload("res://scripts/core/weapon_system.gd")

const GUN_DAMAGE := 8.0
const MISSILE_DAMAGE := 80.0
const GUN_RANGE := 2600.0
const GUN_SPREAD := 0.006
const TRACER_LIFETIME := 0.08

var ws = WeaponSystem.new()
var _target_node: Node3D = null
var _target_index := -1
var _shots: Array = []
var _tracers: Array = []


func _physics_process(delta: float) -> void:
	var body := get_parent() as Node3D
	if body == null:
		return
	_pick_target(body)
	var fwd: Vector3 = body.global_basis * Vector3(0, 0, 1)
	ws.update(delta, body.global_position, fwd, _target_data())
	_handle_input(body, fwd)
	_update_shots(delta)
	_update_tracers(delta)


func _enemies() -> Array:
	var list := []
	for e in get_tree().get_nodes_in_group("enemies"):
		if is_instance_valid(e) and not (e.has_method("is_dead") and e.is_dead()):
			list.append(e)
	return list


## 锁定选择:先看雷达锥内目标(咬尾优先);target_next 手动循环切走
func _pick_target(body: Node3D) -> void:
	if Input.is_action_just_pressed("target_next"):
		var list := _enemies()
		if not list.is_empty():
			_target_index = (_target_index + 1) % list.size()
			_target_node = list[_target_index]
		return
	if is_instance_valid(_target_node) and not _target_node.is_dead():
		return
	_target_node = null
	_target_index = -1
	var best_score := INF
	var fwd: Vector3 = body.global_basis * Vector3(0, 0, 1)
	for e in _enemies():
		var to: Vector3 = e.global_position - body.global_position
		var ang: float = rad_to_deg(fwd.normalized().angle_to(to.normalized()))
		if ang > 70.0:
			continue
		var score: float = to.length() + ang * 40.0
		if score < best_score:
			best_score = score
			_target_node = e
			_target_index = _enemies().find(e)


func _target_data() -> Dictionary:
	if is_instance_valid(_target_node):
		var alive: bool = not (_target_node.has_method("is_dead") and _target_node.is_dead())
		return {"position": _target_node.global_position, "velocity": _target_node.linear_velocity, "alive": alive}
	return {"position": Vector3.ZERO, "velocity": Vector3.ZERO, "alive": false}


func _handle_input(body: Node3D, fwd: Vector3) -> void:
	if Input.is_action_pressed("gun"):
		_fire_guns(body, fwd)
	if Input.is_action_just_pressed("missile"):
		_fire_missile(body, fwd)
	if Input.is_action_just_pressed("flare"):
		ws.deploy_flare()
		flare_deployed.emit()


func _fire_guns(body: Node3D, fwd: Vector3) -> void:
	if not ws.try_fire_guns():
		return
	get_tree().call_group("engine_sfx", "gun_burst")
	var axis := fwd.cross(Vector3.UP)
	if axis.length() < 1e-4:
		axis = Vector3.RIGHT
	axis = axis.normalized()
	var dir := fwd.rotated(axis, randf_range(-GUN_SPREAD, GUN_SPREAD))
	dir = dir.rotated(fwd, randf_range(-GUN_SPREAD, GUN_SPREAD))
	var from := _muzzle_pos(body, fwd)
	var space := body.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(from, from + dir * GUN_RANGE)
	var hit := space.intersect_ray(q)
	var end_pos: Vector3 = hit.position if hit else from + dir * GUN_RANGE
	if hit and hit.collider is Node and (hit.collider as Node).is_in_group("enemies"):
		var node := hit.collider as Node
		var was_dead: bool = node.has_method("is_dead") and node.is_dead()
		node.take_damage(GUN_DAMAGE)
		if not was_dead:
			target_hit.emit(node, GUN_DAMAGE)
			if node.has_method("is_dead") and node.is_dead():
				target_killed.emit(node)
	_var_tracer(from, end_pos)


func _muzzle_pos(body: Node3D, fwd: Vector3) -> Vector3:
	var model := body.get_node_or_null("Model")
	if model != null:
		for mn in ["GunMuzzleL", "GunMuzzleR"]:
			var m3 := model.get_node_or_null(mn)
			if m3 is Marker3D:
				return (m3 as Marker3D).global_position
	return body.global_position + fwd * 4.0


func _var_tracer(a: Vector3, b: Vector3) -> void:
	var line := MeshInstance3D.new()
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	im.surface_add_vertex(a)
	im.surface_add_vertex(b)
	im.surface_end()
	line.mesh = im
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.85, 0.4, 1.0)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.7, 0.2)
	mat.emission_energy_multiplier = 3.0
	line.material_override = mat
	add_child(line)
	line.global_position = Vector3.ZERO
	_tracers.append({"visual": line, "life": TRACER_LIFETIME})


func _fire_missile(body: Node3D, fwd: Vector3) -> void:
	if not is_instance_valid(_target_node):
		return
	if not ws.try_fire_missile(body.global_position, fwd):
		return
	get_tree().call_group("engine_sfx", "missile_launch")
	var m = ws.missiles.pop_back()
	var visual := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.18
	cm.bottom_radius = 0.18
	cm.height = 1.6
	visual.mesh = cm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.85, 0.85, 0.9)
	visual.material_override = mat
	add_child(visual)
	visual.global_position = m.position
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
	_shots.append({"state": m, "target": _target_node, "visual": visual})
	_target_node.set("missile_incoming", true)
	fired_missile.emit(_target_node)


func _update_shots(delta: float) -> void:
	var keep: Array = []
	for rec in _shots:
		var m = rec.state
		var tgt: Node = rec.target
		var done := false
		if is_instance_valid(tgt):
			var tdata := {
				"position": (tgt as Node3D).global_position,
				"velocity": (tgt as Node3D).linear_velocity,
				"alive": not (tgt.has_method("is_dead") and tgt.is_dead()),
			}
			m.update(delta, tdata)
			if m.hit:
				var was_dead: bool = tgt.has_method("is_dead") and tgt.is_dead()
				tgt.take_damage(MISSILE_DAMAGE)
				# 死亡爆炸由敌机 _die() 负责(避免双爆炸);存活受击不爆
				if not was_dead:
					target_hit.emit(tgt, MISSILE_DAMAGE)
					if tgt.has_method("is_dead") and tgt.is_dead():
						target_killed.emit(tgt)
				tgt.set("missile_incoming", false)
				done = true
			elif m.expired:
				tgt.set("missile_incoming", false)
				done = true
		else:
			done = true
		if rec.visual is Node3D and is_instance_valid(rec.visual):
			(rec.visual as Node3D).global_position = m.position
			if done:
				(rec.visual as Node3D).queue_free()
		if not done:
			keep.append(rec)
	_shots = keep


func _update_tracers(delta: float) -> void:
	var keep: Array = []
	for tr in _tracers:
		tr.life -= delta
		var vis: Node3D = tr.visual
		if is_instance_valid(vis):
			if tr.life > 0.0:
				keep.append(tr)
			else:
				vis.queue_free()
	_tracers = keep


func get_target() -> Node3D:
	return _target_node


func get_state() -> Dictionary:
	var st: Dictionary = ws.get_state()
	st["target"] = _target_node
	return st
