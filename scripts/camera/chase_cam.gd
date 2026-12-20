# res://scripts/camera/chase_cam.gd
## T7 追尾相机:滞后跟随 + 速度 FOV + G 位移 + 条件性抖动(仅失速/过载时)。
## 手感设计(design.md §2/§7):急转弯"机身先行、相机咬住",平时零抖动。
## 事件震动(爆炸、开炮):节点在 "cam" 分组里,爆炸 / 武器用 call_group("cam", "kick", 强度) 踢它。

extends Camera3D

@export var target_path: NodePath
@export var distance := 50.0
@export var height := 14.0
@export var follow_tau := 0.12          # 越小越"咬",越大越"飘"
@export var base_fov := 68.0
@export var speed_fov := 12.0           # 高速 FOV 加成上限(度)
@export var g_shift := 1.4              # 满过载(9G)相机沿体轴下压量(米)

var _target: Node3D
var _pos: Vector3
var _fov: float = 68.0
var _kick := 0.0
var _prev_target := Vector3.ZERO
var _has_prev := false
var _up_hint := Vector3.UP

const KICK_DEG := 1.1               # 每单位震动强度对应的镜头转动幅度(度)


## 外部事件踢动(爆炸/导弹告警,0..1):叠加到条件抖动上,指数衰减
func kick(strength: float) -> void:
	_kick = minf(_kick + strength, 1.0)


func _ready() -> void:
	add_to_group("cam")              # 爆炸 / 武器靠这个分组找到相机(以前没进分组,震动调用全部落空)
	_target = get_node_or_null(target_path) as Node3D
	if _target:
		_pos = _want_pos(_target, 0.0)
		_prev_target = _target.global_position
		_has_prev = true
		global_position = _pos
		look_at(_look_point(_target), Vector3.UP)


## 单位向量的球面插值(显式公式,退化情况有保护)。不用 Vector3.slerp:Godot 4.7.1 无头跑威胁冒烟时,
## 它会在内部每帧报一条 "The axis … must be normalized"(返回值却是对的;单独调用复现不出来,触发条件没定位到),
## 错误日志被刷满后真错误就看不见了。a 不是单位向量(上一步退化后留下的零向量)时直接取 b。
static func _slerp_unit(a: Vector3, b: Vector3, w: float) -> Vector3:
	if a.length_squared() < 0.25:
		return b
	var ang := acos(clampf(a.dot(b), -1.0, 1.0))
	if ang > PI - 0.001:
		return b                     # 方向相反:没有唯一的旋转平面,直接切过去
	if ang < 0.001:
		return a.lerp(b, w).normalized()
	var s := sin(ang)
	return (a * sin((1.0 - w) * ang) + b * sin(w * ang)) / s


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
	# 平动补偿:目标自身的位移直接带走相机,插值只负责"机身先行、相机咬住"的转向滞后。
	# 旧实现按绝对位置插值 → 相机落后距离 ∝ 速度(250m/s 落后 28m、3km/s 火箭段落后 340m、
	# 7.7km/s 落后 860m 机体缩成一个点);rebase/重生的瞬移也会被直接带走而不会甩镜头。
	var tpos: Vector3 = _target.global_position
	if _has_prev:
		_pos += tpos - _prev_target
	_prev_target = tpos
	_has_prev = true
	_pos = _pos.lerp(want, k)

	# 条件性抖动:平时零抖动,只有失速抖振/黑视红视/事件踢动时出现
	_kick *= exp(-6.0 * delta)
	var amp: float = stall_i * 0.25 + black * 0.5 + red * 0.5 + _kick
	var shake := Vector3.ZERO
	if amp > 0.01:
		var t := Time.get_ticks_msec() / 1000.0
		shake = Vector3(sin(t * 47.0), sin(t * 53.0 + 1.7), sin(t * 41.0 + 0.9)) * amp * 0.22
	global_position = _pos + shake

	# 动态远/近平面(earth-migration 纪律):低空 far=60km,太空 far=1e8(月球 5e7 在内)。
	# near 必须随 far 一起抬:引擎在 CPU 侧用 float32 投影矩阵反推视锥,far 超过 near×~1.6e7 时
	# 远裁剪面法线被舍入成零 → 视锥退化 → 全部几何体被剔除(画面只剩天空和 HUD,
	# 并逐帧报 create_frustum_points)。旧实现 near 固定 0.05、far 拉到 1e9,等于过 65km 就关掉整个 3D 世界。
	# 太空里相机离机体 ≥25m,near=8m 无感; reversed-Z 下 near 大反而让地物深度精度更好。
	var alt: float = snap.get("altitude_m", 0.0)
	var space_k := clampf((alt - 60000.0) / 40000.0, 0.0, 1.0)
	# 近地段的远面必须罩住地平线(≈√(2Rh)):截在地平线以内时,远处的地球球体被裁掉、露出程序化天空的
	# 下半球 —— 30km 高度看是横贯画面的一条硬边;逼近 60km 时 60km 的远面还会把正下方裁成一片黑。
	var horizon := sqrt(2.0 * 6371000.0 * alt + alt * alt)
	far = lerpf(maxf(60000.0, horizon * 1.15), 100000000.0, space_k)
	near = maxf(lerpf(0.05, 8.0, sqrt(space_k)), far / 8000000.0)
	# 速度 FOV:200→580 m/s 之间平滑 +12°
	var want_fov: float = base_fov + speed_fov * clampf((speed - 200.0) / 380.0, 0.0, 1.0)
	_fov = lerpf(_fov, want_fov, k)
	fov = _fov
	# 滚转参考:平时用世界 UP(地平线保持水平);接近垂直爬升/俯冲时世界 UP 与视线平行,
	# look_at 会退化 → 冻结上一帧的 up 提示并重新正交化,过顶不翻滚。
	var look := _look_point(_target)
	var fwd := (look - global_position).normalized()
	var want_up := Vector3.UP - fwd * fwd.dot(Vector3.UP)
	var wl := want_up.length()
	if wl > 0.2:
		_up_hint = _slerp_unit(_up_hint, want_up / wl, clampf((wl - 0.2) * 2.5, 0.0, 1.0) * (1.0 - exp(-delta * 6.0)))
	_up_hint = _up_hint - fwd * _up_hint.dot(fwd)
	if _up_hint.length_squared() > 1e-6:
		_up_hint = _up_hint.normalized()
	if not global_position.is_equal_approx(look):    # 相机和瞄准点重合的那一帧(出生 / 传送)look_at 只会报错
		look_at(look, _up_hint)
	# 事件震动做成镜头转动:位置平移在 50m 跟随距离上只有零点几像素,接通了也看不出
	if _kick > 0.01:
		var kt := Time.get_ticks_msec() / 1000.0
		rotate_object_local(Vector3.UP, sin(kt * 61.0) * _kick * deg_to_rad(KICK_DEG))
		rotate_object_local(Vector3.RIGHT, sin(kt * 47.0 + 1.3) * _kick * deg_to_rad(KICK_DEG))
		rotate_object_local(Vector3.FORWARD, sin(kt * 53.0 + 0.4) * _kick * deg_to_rad(KICK_DEG) * 0.5)
