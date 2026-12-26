# res://scripts/core/aircraft_stats.gd
## 机体性能配置(M1 起):飞行模型从资源里读数,不再把参数写死在一张全局表里。
## 六款机型各一份(做法见 docs/combat-refactor-plan.md 的 M1 / M7);
## 现在先给一份默认值 = 主战机,其它机型在 M7 里逐个配。
## 数值的量级参照 Metalstorm 的公开数据(转向率 28–41°/s、加力按秒计),按本机手感调。

class_name AircraftStats
extends Resource

@export var id := "default"
@export var display_name := "F-16"

# —— 尺寸 / 质量 ——
@export var mass := 12000.0              # kg
@export var wing_area := 27.5            # m²

# —— 推进 ——
@export var mil_thrust := 70000.0        # N 军用推力(油门 100%)
@export var ab_thrust_ratio := 2.4       # 加力 = 军用推力 × 它(不看油门,一键点燃)
@export var cd0 := 0.036                 # 零升阻力系数
@export var oswald_e := 0.8              # 诱导阻力效率
@export var aspect_ratio := 3.0
@export var induced_drag_scale := 0.5    # 街机折扣:满过载转弯每小时掉多少速度全看它

# —— 转向 ——
@export var ideal_speed := 230.0         # 理想转向速度(m/s,海平面;2km 高度约 255):低于它转向率随空速平方掉,高于它受过载限制
@export var g_max := 13.5                # 结构 / 飞行员过载上限(理想速度以上转弯靠它限)
@export var bank_max_deg := 86.0         # 协调转弯的最大坡度(满杆转向需要的坡度随机速变陡)
@export var roll_rate_deg := 240.0       # 坡度跟随的最大滚转率
@export var manual_roll_rate_deg := 270.0   # 横滚角速度(A/D、手柄摇杆横轴)
@export var neg_g := 3.0                 # 负过载上限

# —— 资源 ——
@export var ab_duration := 8.0           # 一条加力能烧几秒
@export var ab_regen := 16.0             # 不开加力时几秒回满
@export var ab_relight := 0.25           # 烧空之后要充到多少才能再点
@export var brake_drag := 2.2            # 减速板:零升阻力再乘这么多
@export var brake_turn_bonus := 0.2      # 刹车时可用过载 +20%(参照 Metalstorm)

# —— 包线 ——
@export var stall_speed := 70.0          # m/s:低于它升力撑不住 1G(HUD 的失速告警按它算)
@export var hp := 100.0

# —— 太空(轨道承载速度 + 机动速度,见 flight_model.gd 的"太空层")。大气层的飞行 / 武器参数不套到太空 ——
@export var space_pitch_rate := 1.5        # rad/s 俯仰角速度(约 86°/s)
@export var space_yaw_rate := 1.0          # rad/s 偏航角速度(约 57°/s)
@export var space_roll_rate := 2.8         # rad/s 滚转角速度(约 160°/s)
@export var space_speed_max := 800.0       # m/s 机动速度上限(相对所在轨道)
@export var space_accel := 150.0           # m/s² 朝目标机动速度加速
@export var space_decel := 220.0           # m/s² 目标速度低于当前时减速
@export var space_brake := 260.0           # m/s² 减速板(X):立刻全力减速


## 不写返回类型 AircraftStats、也不用类名调 new:新文件的 class_name 在无头检查时还没进类缓存,会报 Identifier not found
static func make() -> Resource:
	return new()
