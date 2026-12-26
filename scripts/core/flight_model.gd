# res://scripts/core/flight_model.gd
## M1 — 飞行模型。纯逻辑 RefCounted，无节点依赖，可无头单测。
##
## 大气层（动压够用，约 45km 以下）：升力矢量 + 飞行计算机
##   1) 输入 → 机动指令。roll（键盘 A/D、手柄摇杆横轴）= 横滚角速度指令：压坡度把升力矢量指过去，
##      拉杆就朝那边转（桶滚、规避也是它）；turn = 自动压坡度的协调转弯，给 AI 和鼠标操纵用。
##      飞行计算机按当前坡度自动给"不掉高度、不侧滑"的过载；拉杆 / 推杆在转弯平面上加 / 减过载
##   2) 升力矢量的长度受"可用过载"限制：min(结构 / 飞行员上限, 动压 × 升力面给得起的)
##      → 高速受过载限制、低速受升力限制，于是存在"理想转向速度"；空气稀薄时同样的速度也转不动
##   3) 航迹 = 升力 + 重力 + 推力 − 阻力；诱导阻力 ∝ 过载²，持续转弯一定掉速
##   4) 机体姿态以受限的角速度跟随航迹和坡度，机头略领先航迹 —— "机身先行、航线跟上"
## 太空（动压不够）：沿用火箭爬升 / RCS 角速度指令 / 惯性阻尼 / 冲刺。两段按动压连续混合。
## 过卡门线不能有断裂，所以太空那一层的阈值和系数一条都没动。
##
## 坐标约定（机体系，右手系）：+Z=机头前、+Y=升力方向、**+X 是左翼**，右翼在 −X（右 = 前 × 上）。
## 输入符号：roll / turn / yaw 为正 = 向右；坡度 bank 为正 = 右坡度（右翼低、机背朝右）。
## （2026-12-20 用户指出按 A/D 横滚方向是反的：以前这里写着"+X=右翼"，整套左右是镜像的 —— 按 D 实际向左滚、
##   右舵往左偏。单测当年也是按镜像的约定写的，所以一直是绿的；现在判左右一律用真实世界的右翼向量。）
## 注：state/inputs 保持非类型化，因 FlightState/ControlInputs 为
##     class_name 但无头下类缓存未注册，类型化访问会被静态检查拒绝。

class_name FlightModel
extends RefCounted

const FS = preload("res://scripts/core/flight_state.gd")
const ORB = preload("res://scripts/core/orbit.gd")
const ATM = preload("res://scripts/core/atmosphere.gd")
const StatsS = preload("res://scripts/core/aircraft_stats.gd")

const GRAVITY := 9.81
const Q_AIR_MIN := 50.0         # Pa：动压低于它气动面就不够用（约 45km 以上），交给太空那一层
const TAU_INPUT := 0.06         # s：输入再过一阶（测试 / AI 直接给阶跃也不会硬邦邦）
const TAU_POSE := 0.10          # s：机头跟随航迹的时间常数
const TAU_LEVEL := 1.6          # s：松开手动横滚后坡度回平的时间常数
const K_BANK := 7.0             # 坡度跟随增益
const EXPO_STEER := 1.8         # 摇杆曲线：小杆量更细腻
const EXPO_PULL := 1.5
const POSE_RATE_MAX := 4.0      # rad/s：机头跟随航迹的角速度上限（滚转另算）
const PITCH_NEUTRAL := 0.08      # 带杆量小于它才算"杆松开了":这时松开横滚才自动回平,带杆转弯则保持坡度
const TAU_TURN_LOAD := 0.08      # s：维持坡度所需过载的平滑(快速滚过 90° 时不至于在 ±13.5G 之间跳)
const AB_THRUST_SPACE := 550000.0   # N：太空里加力的推力（× 油门），沿用旧模型的值
# G 效应（只算强度；暗角 / 染色由 HUD 画，抖动由相机取）
const G_BLACK_ONSET := 0.6       # 过载超过 g_max 的这个比例才开始累积黑视（13.5G → 8.1G）
const G_BLACK_BUILD := 0.24      # /s：满过载时的累积速率（约 4.5s 全黑）；越靠近起累点越慢，约 11G 以下转为消退
const G_BLACK_DECAY := 0.6       # /s：过载降下来之后的消退速率
const RED_BUILD := 0.6           # /s：红视（负过载）的累积速率
const RED_DECAY := 1.5           # /s：红视的消退速率

## 机体性能。类型是 AircraftStats，无头下类缓存不注册，所以按 Resource 用、按键名取值
var stats: Resource = StatsS.make()

var state = FS.new()

# —— 本次 step 的痕迹值（快照用） ——
var stall := false
var stall_intensity := 0.0
var blackout_intensity := 0.0
var redout_intensity := 0.0
var trim_elevator := 0.0       # 旧模型配平舵的字段，新模型不用（HUD / 旧测试还读它）
var rocket_active := false     # 卡门火箭模式（供 HUD / 尾焰消费）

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

# —— 协调转弯这一层的痕迹值 ——
var ab_fuel := 1.0             # 加力能量 0..1
var ab_on := false             # 加力真的点着了（按键按下且有油）
var load_factor := 1.0         # 沿机体升力方向的过载（1 = 平飞）
var turn_rate := 0.0           # 航迹转向率 rad/s
var bank := 0.0                # 当前坡度 rad（右坡度为正：右翼低、机背朝右翼一侧）

var _manual_bank := 0.0        # 松开横滚那一刻的坡度 = 保持目标(杆也松开时才缓慢回平)
var _n_turn_s := 1.0            # 维持坡度所需过载的平滑值
var _cosb_sign := 1.0           # 上一步 cos(坡度) 的符号(正好 90° 时沿用)
var _in_pitch := 0.0
var _in_turn := 0.0
var _in_yaw := 0.0
var _ab_lit := false           # 上一步加力是否点着（烧空之前不中断）
var _g_fatigue := 0.0          # 持续过载的累积（黑视不是瞬时的）
var _red := 0.0                 # 红视累积
var _brake := false
var _alpha := 0.0
var _beta := 0.0
var _speed := 0.0
var _q := 0.0
var _g_vert := 1.0


static func _expo(v: float, e: float) -> float:
	return signf(v) * pow(absf(v), e)


## 出生 / 重生 / 瞬移之后调用：能量回满、坡度偏移清零、不按上一次冲刺的速度往回刹
func reset_for_spawn() -> void:
	cancel_sprint()
	ab_fuel = 1.0
	_manual_bank = 0.0
	_in_pitch = 0.0
	_in_turn = 0.0
	_in_yaw = 0.0
	_g_fatigue = 0.0
	_red = 0.0
	_n_turn_s = 1.0
	_cosb_sign = 1.0


func step(inputs, dt: float) -> void:
	var st = state
	var mass: float = float(stats.get("mass"))
	var wing: float = float(stats.get("wing_area"))
	var ideal: float = float(stats.get("ideal_speed"))
	var g_max: float = float(stats.get("g_max"))
	var neg_g: float = float(stats.get("neg_g"))
	var speed: float = st.speed_ms()
	# 高度 = 到地心的距离 − 行星半径。不能图省事读 position.y：那只是"地形坪正上方"的高度，
	# 飞到星球别处（比如同步轨道环边）时 y 和真实高度能差一万公里。
	var alt: float = ORB.altitude(st.position)
	var q: float = ATM.dynamic_pressure(alt, speed)
	var g_vec: Vector3 = ORB.gravity_at(st.position)
	var g: float = g_vec.length()
	var air_w: float = clampf(q / Q_AIR_MIN, 0.0, 1.0)
	var nose: Vector3 = st.basis * Vector3(0.0, 0.0, 1.0)
	var fwd_p: Vector3 = (st.velocity / speed) if speed > 1.0 else nose      # 航迹方向

	# —— 输入：指数曲线 + 一阶滤波 ——
	var k_in: float = 1.0 - exp(-dt / TAU_INPUT)
	_in_pitch += (_expo(clampf(float(inputs.pitch), -1.0, 1.0), EXPO_PULL) - _in_pitch) * k_in
	_in_turn += (_expo(clampf(float(inputs.turn), -1.0, 1.0), EXPO_STEER) - _in_turn) * k_in
	_in_yaw += (clampf(float(inputs.yaw), -1.0, 1.0) - _in_yaw) * k_in
	var roll_in: float = clampf(float(inputs.roll), -1.0, 1.0)
	_brake = bool(inputs.brake)

	# —— 加力：按秒计的能量，不看油门。烧空了要充到 ab_relight 才能再点 ——
	ab_on = false
	if inputs.afterburner and (_ab_lit or ab_fuel >= float(stats.get("ab_relight"))) and ab_fuel > 0.0:
		ab_on = true
	_ab_lit = ab_on
	if ab_on:
		ab_fuel = maxf(ab_fuel - dt / float(stats.get("ab_duration")), 0.0)
	else:
		ab_fuel = minf(ab_fuel + dt / float(stats.get("ab_regen")), 1.0)
	# 大气层:加力点着就是满加力推力,不看油门(一键加力)。太空:沿用原来的算法(加力推力 × 油门),
	# 按大气权重混合 —— 冲刺 / 火箭爬升那条已经验证过的链路一个数都不变
	var throttle: float = clampf(float(inputs.throttle), 0.0, 1.0)
	var thrust_atm: float = float(stats.get("mil_thrust")) * (float(stats.get("ab_thrust_ratio")) if ab_on else throttle)
	var thrust_space: float = (AB_THRUST_SPACE if inputs.afterburner else float(stats.get("mil_thrust"))) * throttle
	var thrust: float = lerpf(thrust_space, thrust_atm, air_w)

	# —— 沿机头的加速度：推力 + 卡门火箭模式 + 太空冲刺 ——
	var acc_nose: float = thrust / mass
	rocket_active = false
	if inputs.afterburner and inputs.throttle > 0.9:
		# KÁRMÁN 火箭模式:90° 仰角 + 8-130km + 加力 → 火箭加速(15s 冲线规格)
		var up_dir0: Vector3 = (-ORB.gravity_at(st.position)).normalized()
		var alt0: float = ORB.altitude(st.position)
		if nose.dot(up_dir0) > 0.85 and alt0 > 8000.0 and alt0 < 130000.0:
			rocket_active = true
			acc_nose += 880.0            # 沿机体轴 +880 m/s²
	sprint = false
	sprint_brake = false
	if alt > SPRINT_MIN_ALT:
		if inputs.afterburner:
			if _sprint_base < 0.0:
				_sprint_base = speed                # 记下冲刺前的速度:松开后刹回到它
			sprint = true
			if speed < SPRINT_VMAX:
				acc_nose += minf(SPRINT_ACCEL, (SPRINT_VMAX - speed) / dt)   # 最后一步只补到上限,不超出
	else:
		_sprint_base = -1.0

	# —— 可用过载：min(结构 / 飞行员上限, 动压 × 升力面给得起的)。升力面的上限按"海平面理想速度下刚好 g_max"反推 ——
	# 高速一侧是平的一条线(过载墙),低速一侧随空速平方掉(升力不够),交点就是理想转向速度
	var cl_max: float = g_max * mass * g / maxf(0.5 * ATM.RHO0 * ideal * ideal * wing, 1.0)
	var n_avail: float = minf(g_max, q * wing * cl_max / (mass * g))
	var n_max: float = n_avail * (1.0 + float(stats.get("brake_turn_bonus"))) if _brake else n_avail   # 拉杆能拉到的上限

	# —— 航迹坐标系：up 取世界"上"在垂直航迹平面里的投影；机体 up 在同一平面里的方向 = 升力方向 ——
	var up_w: Vector3 = -g_vec / g
	var up_p: Vector3 = up_w - fwd_p * up_w.dot(fwd_p)
	if up_p.length_squared() < 1.0e-6:
		up_p = st.basis.y - fwd_p * fwd_p.dot(st.basis.y)       # 正好垂直俯冲 / 爬升：拿机体 up 当参考
	up_p = up_p.normalized()
	var right_p: Vector3 = fwd_p.cross(up_p)       # 右 = 前 × 上(右手系)。以前写成 上 × 前,那其实是左
	var up_b: Vector3 = st.basis.y - fwd_p * fwd_p.dot(st.basis.y)
	if up_b.length_squared() < 1.0e-6:
		up_b = up_p
	up_b = up_b.normalized()
	bank = atan2(up_b.dot(right_p), up_b.dot(up_p))

	# —— 坡度 / 横滚。roll = 角速度指令(玩家);turn = 转向率指令 → 协调转弯需要的坡度(AI / 鼠标) ——
	var auth: float = (0.35 + 0.65 * clampf(speed / ideal, 0.0, 1.0)) * air_w     # 低速 / 高空舵效差
	var bank_max: float = deg_to_rad(float(stats.get("bank_max_deg")))
	var roll_step: float = 0.0
	if absf(roll_in) > 0.02:
		# 横滚是角速度指令:按住就一直滚(桶滚、翻到倒飞都不受限),松手那一刻的坡度成为保持目标。
		# (曾经是"累加目标坡度":按住两秒多目标就跑到飞机身后,飞机会在半空反向滚回来)
		roll_step = roll_in * deg_to_rad(float(stats.get("manual_roll_rate_deg"))) * auth * dt
		_manual_bank = bank
	else:
		if absf(_in_pitch) < PITCH_NEUTRAL:
			_manual_bank *= exp(-dt / TAU_LEVEL)          # 杆也松开了才缓慢回平(街机自动水平);带杆转弯时保持坡度
			if absf(_manual_bank) < 0.005:
				_manual_bank = 0.0
		var omega_cmd: float = _in_turn * n_avail * g / maxf(speed, 30.0)
		var bank_cmd: float = clampf(atan(omega_cmd * speed / g), -bank_max, bank_max) + _manual_bank
		var roll_lim: float = deg_to_rad(float(stats.get("roll_rate_deg")))
		roll_step = clampf(wrapf(bank_cmd - bank, -PI, PI) * K_BANK, -roll_lim, roll_lim) * auth * dt
	if absf(roll_step) > 0.0:
		# 绕航迹轴滚转。右手系里绕机头正转是"上 → 右"(+Y 转向 −X),所以正的 roll_step 就是右滚、右坡度增大。
		# (以前取负角:那是把 +X 当成右翼的结果,按 D 实际向左滚)
		st.basis = Basis(fwd_p, roll_step) * st.basis
		up_b = up_b.rotated(fwd_p, roll_step)
		bank = atan2(up_b.dot(right_p), up_b.dot(up_p))

	# —— 过载指令：维持当前坡度(不掉高、不侧滑)所需的过载 1/cos(坡度) + 拉杆 / 推杆。升力沿机体"上" ——
	# 坡度过了 90°(倒飞一侧)它是负的 = 推杆,倒飞也能平飞;正好 90° 时需要的过载无穷大,按可用过载截断。
	# (曾经把坡度夹在 ±bank_max 再取余弦:倒飞时会朝机腹方向拉 14G)
	var cosb: float = cos(bank)
	if absf(cosb) < 1.0e-3:
		cosb = 1.0e-3 * _cosb_sign                     # 正好垂直:沿用上一步的方向,不在正负之间抖
	_cosb_sign = 1.0 if cosb >= 0.0 else -1.0
	_n_turn_s += (clampf(1.0 / cosb, -neg_g * air_w, n_avail) - _n_turn_s) * (1.0 - exp(-dt / TAU_TURN_LOAD))
	var n_turn: float = _n_turn_s
	var n_demand: float
	if _in_pitch >= 0.0:
		n_demand = n_turn + _in_pitch * maxf(n_max - n_turn, 0.0)
	else:
		n_demand = n_turn + _in_pitch * (n_turn + neg_g)
	# 减速板直接放大已经算出来的升力(坡度封顶在 bank_max,靠加大坡度是榨不出这 20% 的)
	var n_cmd: float = clampf(n_demand, -neg_g * air_w, n_avail)
	if _brake:
		n_cmd *= 1.0 + float(stats.get("brake_turn_bonus"))
	var a_lift: Vector3 = up_b * (n_cmd * g)
	var a_rudder: Vector3 = right_p * (_in_yaw * 0.10 * n_avail * g)

	# —— 阻力(沿航迹)。诱导阻力 ∝ 过载² ——
	var cd0: float = float(stats.get("cd0"))
	var cl_used: float = clampf(n_cmd * mass * g / maxf(q * wing, 1.0), -cl_max, cl_max)
	var k_ind: float = float(stats.get("induced_drag_scale")) / (PI * float(stats.get("oswald_e")) * float(stats.get("aspect_ratio")))
	var cd: float = cd0 + (cd0 * float(stats.get("brake_drag")) if _brake else 0.0) + k_ind * cl_used * cl_used
	var a_drag: float = -q * wing * cd / mass
	if speed > 1.0:
		a_drag = maxf(a_drag, -speed * 0.5 / dt)       # 一步之内不至于把速度减成倒飞

	# 推力沿机头;阻力沿航迹;重力是整个矢量(以前只算了沿航迹的分量,垂直分量漏了 ——
	# 手放开时升力没有重力可抵,飞机一路往上爬);升力 / 舵力在垂直航迹的平面里
	st.velocity += (nose * acc_nose + fwd_p * a_drag + g_vec) * dt + (a_lift + a_rudder) * air_w * dt
	var fwd_new: Vector3 = st.velocity.normalized()
	turn_rate = fwd_p.angle_to(fwd_new) / dt if speed > 1.0 and dt > 0.0 else 0.0
	st.position += st.velocity * dt

	# —— 机头跟随：领先航迹一个迎角，方向舵给一点侧滑；角速度有上限，所以姿态过渡是平滑的 ——
	var alpha: float = minf(deg_to_rad(1.2 + 0.9 * maxf(n_cmd, 0.0)), deg_to_rad(14.0)) * air_w
	var beta: float = deg_to_rad(6.0) * _in_yaw * air_w      # 侧滑角:正舵 = 机头偏向右
	_alpha = alpha
	_beta = beta
	load_factor = n_cmd
	st.angular_velocity = Vector3.ZERO
	if air_w > 0.0:
		var right_b: Vector3 = fwd_new.cross(up_b)     # 右 = 前 × 上
		var zb: Vector3 = (fwd_new + up_b * tan(alpha) + right_b * tan(beta)).normalized()
		var xb: Vector3 = up_b.cross(zb).normalized()
		var target: Basis = Basis(xb, zb.cross(xb), zb)
		var rel: Quaternion = Quaternion(st.basis).inverse() * Quaternion(target)
		if rel.w < 0.0:
			rel = -rel                                # 取短弧
		var ang: float = 2.0 * acos(clampf(rel.w, -1.0, 1.0))
		if ang > 1.0e-5:
			var ang_step: float = minf(ang * (1.0 - exp(-dt / TAU_POSE)), POSE_RATE_MAX * auth * dt)
			var axis: Vector3 = rel.get_axis()
			if axis.length_squared() > 1.0e-10:
				axis = axis.normalized()
				st.basis = st.basis * Basis(axis, ang_step)     # 右乘 = 机体系积分
				st.angular_velocity = axis * (ang_step / dt)
		st.angular_velocity.z += roll_step / dt                # 绕机头轴正转 = 右滚(右翼下沉),和上面 basis 的转动一致
	st.normalize_basis()

	# —— 真空 RCS：动压不足时飞控直接指令角速度（符号与大气层一致），随动压连续淡出 ——
	var rcs_auth: float = clampf(1.0 - q / 3000.0, 0.0, 1.0) * (1.0 - air_w)
	if rcs_auth > 0.0:
		var target_w := Vector3(
			-_in_pitch * 1.1,              # 拉杆抬头
			-(_in_yaw + _in_turn) * 0.5,   # 太空里没有升力,转向杆当偏航用。绕机体 +Y 正转是机头偏向 +X(左),所以取负
			roll_in * 2.2,                 # 绕机头正转 = 右滚
		) * rcs_auth
		st.angular_velocity = st.angular_velocity.lerp(target_w, 1.0 - exp(-dt * 5.0))
		var dv: Vector3 = st.angular_velocity * dt
		if dv.length() > 1e-9:
			# 显式右乘 = 机体系积分。Basis.rotated() 在此版本是左乘(世界系)，
			# 会导致"右滚90°后拉杆仍往世界正上方爬升"的错误。
			st.basis = st.basis * Basis(dv.normalized(), dv.length())
		st.normalize_basis()

	# —— 太空惯性阻尼(飞行计算机)：稀薄大气下抵消侧漂，指向即飞行（阈值与原来相同）——
	if ORB.density_ratio(st.position) < 0.25:
		var fwd: Vector3 = st.basis * Vector3(0.0, 0.0, 1.0)
		var v_perp: Vector3 = st.velocity - fwd * st.velocity.dot(fwd)
		st.velocity -= v_perp * (1.0 - exp(-dt * 1.6)) * (1.0 - air_w)

	# —— 冲刺后的回刹(同一个飞行计算机)：沿速度反方向减速，回到冲刺前的速度为止 ——
	if alt > SPRINT_MIN_ALT and _sprint_base >= 0.0 and not inputs.afterburner:
		var over: float = st.velocity.length() - _sprint_base
		if over > 1.0:
			st.velocity -= st.velocity.normalized() * minf(SPRINT_ACCEL * dt, over)
			sprint_brake = true
		if st.velocity.length() - _sprint_base <= 1.0:
			_sprint_base = -1.0                  # 刹到了:这一步就不算在回刹
			sprint_brake = false

	st.throttle = clampf(float(inputs.throttle), 0.0, 1.0)
	st.afterburner = ab_on

	# —— 标志位与痕迹 ——
	# 失速 / 失速边缘：要的过载升力面给不出（低速、高空、拉太狠），或者表速掉到失速速度附近
	var ias: float = speed * sqrt(ATM.density(alt) / ATM.RHO0)
	var lift_short: float = clampf((n_demand - n_avail) / maxf(n_avail, 0.5) * 0.6, 0.0, 1.0)
	var slow: float = clampf((float(stats.get("stall_speed")) * 1.08 - ias) / (float(stats.get("stall_speed")) * 0.35), 0.0, 1.0)
	stall_intensity = clampf(maxf(lift_short, slow), 0.0, 1.0) * air_w
	stall = stall_intensity > 0.01
	# G 效应：黑视要"持续"大过载才累积（不是一拉杆就黑）。过载超过 g_max 的 60% 开始，
	# 越接近满过载越快：满过载约 4.5s 全黑（三四秒的急转只出暗角，硬撑五秒才黑）、约 11G 以下不累积；
	# 松杆后 1.5s 左右退干净。
	# 旧逻辑起累点 12.15G、上限 0.6、0.4s 就退干净 —— 持续转弯两三秒就掉到 12G 以下，实战里等于没有。
	# 真空里没有气动过载，既不累积也不消退（乘 air_w）
	var g_onset: float = g_max * G_BLACK_ONSET
	var over: float = clampf((load_factor - g_onset) / maxf(g_max - g_onset, 0.1), 0.0, 1.0)
	_g_fatigue = clampf(_g_fatigue + dt * (G_BLACK_BUILD * over - G_BLACK_DECAY * (1.0 - over)) * air_w, 0.0, 1.0)
	blackout_intensity = _g_fatigue * air_w
	# 红视（负过载）：来得快、去得也快，但不是瞬时跳变
	var red_want: float = clampf((-load_factor - neg_g * 0.5) / 2.0, 0.0, 1.0)
	_red = clampf(_red + clampf(red_want - _red, -RED_DECAY * dt, RED_BUILD * dt) * air_w, 0.0, 1.0)
	redout_intensity = _red * air_w
	_g_vert = load_factor
	_speed = speed
	_q = q


func get_debug_snapshot() -> Dictionary:
	return {
		"speed_ms": _speed,
		"ias_ms": _speed * sqrt(ATM.density(ORB.altitude(state.position)) / ATM.RHO0),
		"altitude_m": ORB.altitude(state.position),
		"alpha_deg": rad_to_deg(_alpha),
		"beta_deg": rad_to_deg(_beta),
		"load_factor": load_factor,
		"blackout_intensity": blackout_intensity,
		"redout_intensity": redout_intensity,
		"stall": stall,
		"stall_intensity": stall_intensity,
		"trim_elevator": trim_elevator,
		"dynamic_pressure": _q,
		"throttle": state.throttle,
		"afterburner": ab_on,
		"rocket": rocket_active,
		"sprint": sprint,
		"sprint_brake": sprint_brake,
		"ab_fuel": ab_fuel,
		"brake": _brake,
		"bank_deg": rad_to_deg(bank),
		"ideal_speed_ms": float(stats.get("ideal_speed")),
		"turn_rate_deg": rad_to_deg(turn_rate),
		"g_max": float(stats.get("g_max")),
	}


## 出生 / 重生 / 瞬移之后调用：速度是被摆出来的，不能再按上一次冲刺的速度往回刹
func cancel_sprint() -> void:
	_sprint_base = -1.0
