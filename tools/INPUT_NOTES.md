# INPUT_NOTES — 外设验证记录(plan.md T3,design.md §12)

> 运行 `godot --path . scenes/axis_probe.tscn`,逐项核对后填写。
> 通过标准:轴原始值随杆量变化、对应 action 强度非零、震动有反馈。

## Xbox / PS 手柄(首选,零配置)
- [ ] 枚举:pad 名显示正确
- [ ] 左摇杆 → pitch_up/pitch_down/roll_left/roll_right(推杆向下 = pitch_up,飞行惯例)
- [ ] LB/RB → yaw_left/yaw_right
- [ ] RT/LT → throttle_up/throttle_down(线性)
- [ ] A=missile · X=gun · L3=flare · R3=afterburner · Y=view_toggle · Start=pause · Back=reset_flight
- [ ] D-Right → target_next
- [ ] 震动(V 或 A 触发)

## 双 Joy-Con(macOS hidapi)
- [ ] L+R 合并为一只手柄(单 pad 条目)
- [ ] 若识别成两只:改用 Steam Input 合并后复测
- [ ] 死区是否需要加大(静止时轴漂移记录:____)

## 富斯 FS-i6(航模遥控,转接)
- 转接方式:____(教练口 USB 线 / i-BUS→USB)
- [ ] Mac 枚举成功(不成功换转接器再试,记录型号:____)
- [x] **2026-11-28 首测**:右杆 pitch/roll 正常(轴 0/1);左杆轴序不符(yaw 打右→油门涨)
- 通道定义(Mode 2,用户确认):**CH1=横滚 · CH2=俯仰 · CH3=油门(不回中) · CH4=偏航**
- 内置 profile 假设转接器按通道序映射:轴0=roll · 轴1=pitch · 轴2=油门(绝对) · 轴3=yaw
- **校准流程**(轴探测场景内,写入 `user://axis_map.json`,轴序不同时用它一键修正):
	1. 跑 `bash tools/run_axis_probe.sh`,确认 profile 命中(黄色行;若没命中,把显示的设备名抄给开发改 match 列表)
	2. 按 `P` → 60 帧内动右杆上下(拉杆=抬头);按 `R` → 动右杆左右;按 `Y` → 动左杆左右;按 `T` → 油门从最低推到最高
	3. 方向反了按 `F` 翻转该通道极性;全部不对按 `D` 删掉重来
	4. 油门为**绝对模式**(杆不回中=固定油门,这是 RC 的优点)
- [ ] 校准后:pitch/roll/yaw/油门四通道方向全部正确
- [ ] 开关/旋钮通道号记录(后续映射干扰弹/视角用):CH5=____ CH6=____

## 键鼠(默认方案,M1 之后)
> 键位契约由 `tests/test_input_contract.gd` 直接锁在 project.godot 上;改键先改那里。
- 方向:**S 拉杆抬头 · W 推杆俯冲**(杆往后拉 = 抬头,与手柄一致,参照皇牌空战 7 默认;`GameSession.invert_pitch` 整体反转)
- A / D = 左 / 右横滚(压坡度;配合 S 拉杆就是转弯,只压坡不拉杆也会顺着坡度缓缓转)· 松手后约 1.6s 时间常数回平,带杆时不回平
- Shift / Ctrl = 油门 + / − · 空格 = 加力(按秒计的能量:烧 8s、回 16s)· X = 减速板(掉速 + 转向 +20%)
- 鼠标左键 = 机炮 · 右键 = 导弹 · F = 诱饵弹 · Tab = 切目标 · Y = 切视角 · Esc = 暂停 · R = 重置飞行
- Q / E = 偏航(手柄 LB / RB;2026-12-26 起键盘也有了)
- **太空里**(主菜单 ORBIT · 轨道出击,或从地面爬过卡门线)语义不同:Shift / Ctrl 是设定**机动速度**(0 ~ 800m/s,不是累积加速)、X 把机动速度刹到 0、转机头只改机动速度的方向不改轨道速度、空格是冲刺(+5000m/s,松开自动刹回)。键位不变,变的是飞机怎么响应
- 鼠标操纵(可选,默认关):启动参数 `--mouse-steer`;鼠标下移 = 拉杆、右移 = 右转(弹簧回中)
- [ ] 待人工:按到满杆 0.15s / 松手回中 0.12s 的斜坡、D 按住 0.25s 压到约 50~70° 坡度(实测:0.25s → 68°),跟不跟手;压坡不拉杆时的"顺坡缓转 + 自动回平"要不要
