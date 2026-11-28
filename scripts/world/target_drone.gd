# res://scripts/world/target_drone.gd
## M0 训练靶机(T9 前置,T12 由 AI 敌机替代):悬停 RigidBody,frozen。
## 提供 enemies 组契约:is_dead / take_damage / missile_incoming。

extends RigidBody3D

const DamageModel = preload("res://scripts/core/damage.gd")

@export var hp_max := 60.0

var damage = DamageModel.new()
var missile_incoming := false


func _ready() -> void:
	add_to_group("enemies")
	freeze = true
	damage.max_hp = hp_max
	damage.hp = hp_max


func take_damage(amount: float) -> void:
	if is_dead():
		return
	damage.take_damage(amount)
	# 受击反馈:自发光闪一下
	var mi := get_node_or_null("Mesh") as MeshInstance3D
	if mi != null and mi.material_override != null:
		var m := mi.material_override as StandardMaterial3D
		var old := m.emission_energy_multiplier
		m.emission_enabled = true
		m.emission = Color(1.0, 0.4, 0.15)
		m.emission_energy_multiplier = 3.0
		var tw := create_tween()
		tw.tween_property(m, "emission_energy_multiplier", old, 0.18)
	if is_dead():
		_die()


func is_dead() -> bool:
	return damage.is_dead()


func _die() -> void:
	# 只塌不删:靶机缩放塌陷并禁用碰撞,留作战果参照(T12 波次重生会处理)
	freeze = true
	($CollisionShape3D as CollisionShape3D).disabled = true
	var tw := create_tween()
	tw.tween_property(self, "scale", Vector3(0.01, 0.01, 0.01), 0.5) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
