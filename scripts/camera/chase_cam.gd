# res://scripts/camera/chase_cam.gd
## T7 追尾相机:滞后跟随 + 速度 FOV + G 位移 + 条件性抖动(仅失速/过载时)。
## 手感设计(design.md §2/§7):急转弯"机身先行、相机咬住",平时零抖动。

extends Camera3D

@export var target_path: NodePath
@export var distance := 30.0
@export var height := 8.0
@export var follow_tau := 0.12          # 越小越"咬",越大越"飘"
@export var base_fov := 68.0
@export var speed_fov := 12.0           # 高速 FOV 加成上限(度)
@export var g_shift := 1.4              # 满过载(9G)相机沿体轴下压量(米)

var _target: Node3D
var _pos: Vector3
var _fov: float = 68.0
var _kick := 0.0


## 外部事件踢动(爆炸/导弹告警,0..1):叠加到条件抖动上,指数衰减
func kick(strength: float) -> void:
	_kick = minf(_kick + strength, 1.0)


func _ready() -> void:
	_target = get_node_or_null(target_path) as Node3D
	if _target:
		_pos = _want_pos(_target, 0.0)
		global_position = _pos
		look_at(_look_point(_target), Vector3.UP)


func _want_pos(t: Node3D, g_down: float) -> Vector3:
	return t.global_position - t.global_transform.basis.z * distance \
			+ t.global_transform.basis.y * (height - g_down)


func _look_point(t: Node3D) -> Vector3:
	return t.global_position + t.global_transform.basis.z * 10.0


func _process(delta: float) -> void:
	if _target == null:
		return
	var snap: Dictionary = {}
	if _target.has_method("get_snapshot"):
		snap = _target.get_snapshot()
	var speed: float = snap.get("speed_ms", 0.0)
	var load: float = snap.get("load_factor", 1.0)
	var stall_i: float = snap.get("stall_intensity", 0.0)
	var black: float = snap.get("blackout_intensity", 0.0)
	var red: float = snap.get("redout_intensity", 0.0)

	# G 位移:拉杆过载越大,飞行员被压进座椅,相机相对机身下压
	var g_down: float = clampf((load - 1.0) / 8.0, -0.5, 1.0) * g_shift \
			+ clampf(-(load - 1.0) / 4.0, -0.6, 0.0) * g_shift * 0.5
	var want := _want_pos(_target, g_down)
	var k := 1.0 - exp(-delta / maxf(follow_tau, 0.001))
	_pos = _pos.lerp(want, k)

	# 条件性抖动:平时零抖动,只有失速抖振/黑视红视/事件踢动时出现
	_kick *= exp(-6.0 * delta)
	var amp: float = stall_i * 0.25 + black * 0.5 + red * 0.5 + _kick
	var shake := Vector3.ZERO
	if amp > 0.01:
		var t := Time.get_ticks_msec() / 1000.0
		shake = Vector3(sin(t * 47.0), sin(t * 53.0 + 1.7), sin(t * 41.0 + 0.9)) * amp * 0.22
	global_position = _pos + shake

	# 动态远/近平面(earth-migration 纪律):低空 far=60km,太空 far=1e9(地球/月球/太阳进视锥)
	var space_k := clampf((snap.get("altitude_m", 0.0) - 60000.0) / 40000.0, 0.0, 1.0)
	far = lerpf(60000.0, 1000000000.0, space_k)
	near = 0.05
	# 速度 FOV:200→580 m/s 之间平滑 +12°
	var want_fov: float = base_fov + speed_fov * clampf((speed - 200.0) / 380.0, 0.0, 1.0)
	_fov = lerpf(_fov, want_fov, k)
	fov = _fov
	look_at(_look_point(_target), Vector3.UP)
