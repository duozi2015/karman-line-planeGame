# res://scripts/core/flight_model.gd
## T5 — 飞行模型核心。纯逻辑 RefCounted，无节点依赖，可无头单测。
##
## 结构：
##  1) 气流角（α/β）→ 气动系数 → 机体力（升/阻/侧）+
##     推力 + 重力(世界) → 世界合力 → 积分平移（真实能量/失速/G）
##  2) 操纵走 rate-based 飞控增稳：杆量 → 目标角速度 → 平滑趋近 →
##     积分姿态（好调手感，抗数值发散）
##  3) 计算 G 载荷、黑视/红视、失速标志，供 HUD/特效消费
##
## 坐标约定（机体系）：+Z=机头前、+X=右翼、+Y=升力方向。
## 注：state/inputs 保持非类型化，因 FlightState/ControlInputs 为
##     class_name 但无头下类缓存未注册，类型化访问会被静态检查拒绝。

class_name FlightModel
extends RefCounted

const FS = preload("res://scripts/core/flight_state.gd")
const ORB = preload("res://scripts/core/orbit.gd")
const AERO = preload("res://scripts/core/aero.gd")
const ATM = preload("res://scripts/core/atmosphere.gd")

const GRAVITY := 9.81

var state = FS.new()

# —— 本次 step 的痕迹值（快照用） ——
var stall := false
var stall_intensity := 0.0
var blackout_intensity := 0.0
var redout_intensity := 0.0
var trim_elevator := 0.0      # 配平升降舵偏置（-1..1），杆量叠加其上
var rocket_active := false    # 卡门火箭模式(供 HUD/尾焰消费)

# —— 太空冲刺 ——
# 轨道设施是行星级的大尺度(枢纽轮半径 1019km,环长 26 万 km),3km/s 的轨道速度在里面飞半天看不出画面在变。
# 冲线(130km)以上按住加力 = 冲刺:飞行计算机把发动机推到 SPRINT_ACCEL(不看油门);松开后自动刹回冲刺开始时的速度,
# 所以冲多远是可预期的(加速多久就刹多久),不会冲过头一头扎进设施,也不用再加一个刹车键。
const SPRINT_MIN_ALT := 130000.0     # 卡门线以上才有的东西:8~130km 的火箭爬升保持原样
const SPRINT_ACCEL := 2000.0         # m/s²:3km/s → 60km/s 要 30s
const SPRINT_VMAX := 200000.0        # m/s:枢纽之间 44000km 约 5 分钟
var sprint := false                  # 正在冲刺(供 HUD / 尾焰消费)
var sprint_brake := false            # 松开加力后飞行计算机在往回刹
var _sprint_base := -1.0             # 这次冲刺开始时的速度;<0 = 没在冲刺也不在回刹

var _alpha := 0.0
var _beta := 0.0
var _speed := 0.0
var _q := 0.0
var _g_vert := 0.0


func step(inputs, dt: float) -> void:
	var p: Dictionary = AERO.PARAMS
	var st = state
	var speed: float = st.speed_ms()
	var v_body: Vector3 = st.basis.inverse() * st.velocity
	var alpha: float = atan2(-v_body.y, v_body.z)  # 抬头为正
	var beta: float = atan2(v_body.x, v_body.z)    # 右侧来流为正
	# 高度 = 到地心的距离 − 行星半径。不能图省事读 position.y:那只是"地形坪正上方"的高度,
	# 飞到星球别处(比如同步轨道环边)时 y 和真实高度能差一万公里。
	var alt: float = ORB.altitude(st.position)
	var q: float = ATM.dynamic_pressure(alt, speed)

	var cl_val: float = AERO.cl(alpha)
	var cd_val: float = AERO.cd(alpha, cl_val)
	var cy_val: float = AERO.cy(beta)

	# —— 合力（机体系） ——
	var thrust: float = (p.afb_thrust if inputs.afterburner else p.max_thrust) * clampf(inputs.throttle, 0.0, 1.0)
	var s: float = p.wing_area
	var body_force := Vector3(
		q * s * cy_val,          # 侧力 +X
		q * s * cl_val,          # 升力 +Y
		thrust - q * s * cd_val  # 推力 +Z − 阻力 −Z
	)

	# —— KÁRMÁN 火箭模式:90° 仰角 + 8-130km + 加力 → 火箭加速(15s 冲线规格) ——
	rocket_active = false
	if inputs.afterburner and inputs.throttle > 0.9:
		var up_dir0: Vector3 = (-ORB.gravity_at(st.position)).normalized()
		var nose0: Vector3 = st.basis * Vector3(0, 0, 1)
		var alt0: float = ORB.altitude(st.position)
		if nose0.dot(up_dir0) > 0.85 and alt0 > 8000.0 and alt0 < 130000.0:
			rocket_active = true
			body_force.z += 880.0 * p.mass   # 沿机体轴 +880 m/s²

	# —— 太空冲刺:冲线以上按住加力 → 沿机体轴 SPRINT_ACCEL(回刹在下面的"飞行计算机"一节) ——
	sprint = false
	sprint_brake = false
	if alt > SPRINT_MIN_ALT:
		if inputs.afterburner:
			if _sprint_base < 0.0:
				_sprint_base = speed            # 记下冲刺前的速度:松开后刹回到它
			sprint = true
			if speed < SPRINT_VMAX:
				# 最后一步只补到上限,不超出
				body_force.z += minf(SPRINT_ACCEL, (SPRINT_VMAX - speed) / dt) * p.mass
	else:
		_sprint_base = -1.0

	# —— 牛顿重力(行星中心在 (0,-R,0),地表重力≈9.82 随高度缓降) ——
	var g_vec: Vector3 = ORB.gravity_at(st.position)
	var world_force: Vector3 = st.basis * body_force + g_vec * p.mass
	var accel: Vector3 = world_force / p.mass
	st.step(dt, accel)

	# —— 太空惯性阻尼(飞行计算机):稀薄大气下抵消侧漂,指向即飞行 ——
	if ORB.density_ratio(st.position) < 0.25:
		var fwd: Vector3 = st.basis * Vector3(0, 0, 1)
		var v_perp: Vector3 = st.velocity - fwd * st.velocity.dot(fwd)
		st.velocity -= v_perp * (1.0 - exp(-dt * 1.6))

	# —— 冲刺后的回刹(同一个飞行计算机):沿速度反方向减速,回到冲刺前的速度为止 ——
	if alt > SPRINT_MIN_ALT and _sprint_base >= 0.0 and not inputs.afterburner:
		var over: float = st.velocity.length() - _sprint_base
		if over > 1.0:
			st.velocity -= st.velocity.normalized() * minf(SPRINT_ACCEL * dt, over)
			sprint_brake = true
		if st.velocity.length() - _sprint_base <= 1.0:
			_sprint_base = -1.0                 # 刹到了:这一步就不算在回刹
			sprint_brake = false

	# —— 操纵（舵面气动力矩） ——
	_apply_surfaces(inputs, speed, alpha, beta, q, dt, p)

	# —— 状态回写 ——
	st.throttle = clampf(inputs.throttle, 0.0, 1.0)
	st.afterburner = inputs.afterburner

	# —— 标志位与痕迹 ——
	var up_dir: Vector3 = (-g_vec).normalized()
	_g_vert = (st.basis * body_force / p.mass).dot(up_dir) / 9.81   # 比力沿"上"方向 / g
	blackout_intensity = clampf((_g_vert - p.g_positive) / 2.0, 0.0, 1.0)
	redout_intensity = clampf((p.g_negative - _g_vert) / 2.0, 0.0, 1.0)

	var alpha_deg: float = rad_to_deg(alpha)
	var overshoot: float = maxf(alpha_deg - rad_to_deg(float(p.stall_alpha)), 0.0) / 15.0
	var low_speed: float = clampf((float(p.stall_speed) - speed) / float(p.stall_speed), 0.0, 1.0) if speed < float(p.stall_speed) else 0.0
	stall_intensity = clampf(maxf(overshoot, low_speed), 0.0, 1.0)
	stall = stall_intensity > 0.01

	_alpha = alpha
	_beta = beta
	_speed = speed
	_q = q


## 舵面气动力矩模型：杆量 → 舵面偏转 → 力矩系数(静稳定+舵面+阻尼)
## → 力矩(动压×面积×参考长) → 分轴角加速度 → 积分姿态。
## 舵效随动压自然变化（低速/失速时失效），G 与能量均由物理涌现。
func _apply_surfaces(inputs, speed: float, alpha: float, beta: float, q: float, dt: float, p: Dictionary) -> void:
	var c: float = float(p.mac)
	var b: float = float(p.span)
	var vchar := maxf(speed, 10.0)   # 阻尼分母防低速发散
	var qS := q * float(p.wing_area)

	var auth := 1.0 - float(p.stab_loss_at_stall) * stall_intensity
	var de: float = clampf(inputs.pitch, -1.0, 1.0) + trim_elevator  # 升降舵（配平偏置叠加）
	var da: float = clampf(inputs.roll, -1.0, 1.0) * auth            # 副翼
	var dr: float = clampf(inputs.yaw, -1.0, 1.0) * auth             # 方向舵

	# 俯仰：零攻角力矩 + 静稳定(α>0→低头恢复) + 升降舵(拉杆→抬头) + 阻尼
	var cm_pitch: float = float(p.cm0) + float(p.cm_alpha) * alpha * auth - float(p.cm_de) * de * auth
	# 横滚：侧滑耦合 + 副翼。roll=+1(D) → 机背朝 +X = 右滚（从机尾看右翼下沉）
	var cl_roll: float = float(p.cl_beta) * beta - float(p.cl_da) * da
	# 偏航：侧滑静稳定 + 方向舵 + 阻尼
	var cn_yaw: float = float(p.cn_beta) * beta + float(p.cn_dr) * dr

	cm_pitch -= float(p.cm_damp) * (state.angular_velocity.x * c / (2.0 * vchar))
	cl_roll -= float(p.clp_damp) * (state.angular_velocity.z * b / (2.0 * vchar))
	cn_yaw -= float(p.cnr_damp) * (state.angular_velocity.y * b / (2.0 * vchar))

	var m_x := qS * c * cm_pitch   # 俯仰力矩（绕 X）
	var m_y := qS * b * cn_yaw     # 偏航力矩（绕 Y）
	var m_z := qS * b * cl_roll    # 滚转力矩（绕 Z）
	var ang_accel := Vector3(
		m_x / float(p.i_pitch),
		m_y / float(p.i_yaw),
		m_z / float(p.i_roll)
	)
	state.angular_velocity += ang_accel * dt

	# —— 真空 RCS:动压不足时飞控直接指令角速度(符号与气动舵面一致) ——
	var rcs_auth: float = clampf(1.0 - q / 300.0, 0.0, 1.0)
	if rcs_auth > 0.0:
		var target_w := Vector3(
			-inputs.pitch * 1.1,      # 拉杆抬头(与气动俯仰同向)
			inputs.yaw * 0.5,         # E 右偏航
			-inputs.roll * 2.2        # D 右滚
		) * rcs_auth
		state.angular_velocity = state.angular_velocity.lerp(target_w, 1.0 - exp(-dt * 5.0))

	var dv: Vector3 = state.angular_velocity * dt
	if dv.length() > 1e-9:
		# 显式右乘 = 机体系积分。Basis.rotated() 在此版本是左乘(世界系)，
		# 会导致"右滚90°后拉杆仍往世界正上方爬升"的错误。
		state.basis = state.basis * Basis(dv.normalized(), dv.length())
	state.normalize_basis()


func get_debug_snapshot() -> Dictionary:
	return {
		"speed_ms": _speed,
		"ias_ms": _speed * sqrt(ATM.density(ORB.altitude(state.position)) / ATM.RHO0),
		"altitude_m": ORB.altitude(state.position),
		"alpha_deg": rad_to_deg(_alpha),
		"beta_deg": rad_to_deg(_beta),
		"load_factor": _g_vert,
		"blackout_intensity": blackout_intensity,
		"redout_intensity": redout_intensity,
		"stall": stall,
		"stall_intensity": stall_intensity,
		"trim_elevator": trim_elevator,
		"dynamic_pressure": _q,
		"throttle": state.throttle,
		"afterburner": state.afterburner,
		"rocket": rocket_active,
		"sprint": sprint,
		"sprint_brake": sprint_brake,
	}


## 出生 / 重生 / 瞬移之后调用:速度是被摆出来的,不能再按上一次冲刺的速度往回刹
func cancel_sprint() -> void:
	_sprint_base = -1.0