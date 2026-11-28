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

## 键鼠(默认方案)
- [ ] WASD/QE/Shift+Ctrl/Space 全部有 action 输出
- [ ] 鼠标左键=gun · 右键=missile(InputMap 层);俯仰横滚相对位移在 T5 由控制器处理
