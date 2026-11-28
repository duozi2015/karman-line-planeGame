# INPUT_NOTES — 外设验证记录(plan.md T3,design.md §12)

> 运行 `godot --path . scenes/axis_probe.tscn`,逐项核对后填写。
> 通过标准:轴原始值随杆量变化、对应 action 强度非零、震动有反馈。

## Xbox / PS 手柄(首选,零配置)
- [ ] 枚举:pad 名显示正确
- [ ] 左摇杆 → pitch_up/pitch_down/roll_left/roll_right(推杆向下 = pitch_up,飞行惯例)
- [ ] LB/RB → yaw_left/yaw_right
- [ ] RT/LT → throttle_up/throttle_down(线性)
- [ ] A=gun · X=missile · L3=flare · R3=afterburner · Y=view_toggle · Start=pause · Back=reset_flight
- [ ] D-Right → target_next
- [ ] 震动(V 或 A 触发)

## 双 Joy-Con(macOS hidapi)
- [ ] L+R 合并为一只手柄(单 pad 条目)
- [ ] 若识别成两只:改用 Steam Input 合并后复测
- [ ] 死区是否需要加大(静止时轴漂移记录:____)

## 富斯 FS-i6(航模遥控,转接)
- 转接方式:____(教练口 USB 线 / i-BUS→USB)
- [ ] Mac 枚举成功(不成功换转接器再试,记录型号:____)
- [ ] 4 轴齐全;油门通道不回中且方向正确(throttle_up 随推杆增大)
- [ ] 开关/旋钮通道号记录(后续映射干扰弹/视角用):CH5=____ CH6=____

## 键鼠(默认方案)
- [ ] WASD/QE/Shift+Ctrl/Space 全部有 action 输出
- [ ] 鼠标左键=gun · 右键=missile(InputMap 层);俯仰横滚相对位移在 T5 由控制器处理
