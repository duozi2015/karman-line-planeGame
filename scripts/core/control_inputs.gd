# res://scripts/core/control_inputs.gd
## 操纵输入(归一化)。飞行计算机把它们翻译成协调的机动,不直接对应舵面:
##   pitch      ∈ [-1, 1]  拉杆为正:爬升 / 收紧转弯;推杆为负:俯冲 / 放松转弯
##   roll       ∈ [-1, 1]  横滚角速度指令(右为正):键盘 A/D、手柄摇杆横轴。压坡度 + 拉杆 = 转弯;
##                         松手(且不带杆)后缓慢回平;按住不放可以做桶滚、翻到倒飞
##   turn       ∈ [-1, 1]  转向率指令(右为正):自动压坡度、自动拉到协调转弯 —— 给 AI 和鼠标操纵用
##   yaw        ∈ [-1, 1]  方向舵(右为正),小幅偏航,微调瞄准用
##   throttle   ∈ [0, 1]
##   afterburner           加力开关(按秒计的能量,见 AircraftStats)
##   brake                 减速板

class_name ControlInputs
extends RefCounted

var pitch := 0.0
var turn := 0.0
var roll := 0.0
var yaw := 0.0
var throttle := 0.0
var afterburner := false
var brake := false
