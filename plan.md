# 实施计划 (plan.md) — 卡门线 · M0 爽感原型

> 依据 design.md v0.1(含 §12 输入方案、§13 super_plane 遗产移植)。日期:2026-11-28。
> 验收线:**自己连玩 30 分钟不想停**;手柄全程可玩;headless 测试全绿。

---

## 0. 基线与约定

- **工程路径**:`/Users/doudou_files/Claude/karman-line/`,Godot 工程 `project.godot` 在根(参照 super_plane 模式);Godot 4.7 Forward+ / Jolt
- **测试**:`tests/run_tests.gd` 头测试 harness 从 super_plane 移植;跑法 `bash tools/run_tests.sh`,全绿为过。已知 headless 测试时序坑见 fps_game2 记忆(时序敏感断言用引擎帧驱动而非真实时间)
- **TDD**:核心逻辑一律纯 `RefCounted` 类(无场景依赖),Red→Green→Refactor;表现层用手测口径
- **YAGNI**:座舱模式/评级/辅助三档/跨层/僚机命令全部不进 M0
- 前作弃坑铁律(design.md §13):**爽感层优先于物理,占位模型也要讲究**

---

## 1. M0 范围

| ✅ 包括 | ❌ 不包括 |
|---|---|
| 一张大气峡谷图、1 机体、4–6 AI、导弹+机炮+曳光弹 | 座舱第一人称、评级、辅助三档、僚机命令 |
| 追尾相机、玻璃 HUD v1、程序音效、击杀广播 | 跨层穿梭(M2)、剧情简报、正式模型资产 |
| 手柄/键鼠全支持 + 轴测试场景 | FS-i6 校准界面(仅验证可枚举)、HOTAS |

---

## 2. 任务清单

### 阶段 A · 工程奠基

**T1 工程骨架 + 输入 action 全量定义**(0.5d)
- `project.godot`(主场景 `scenes/boot.tscn`、Forward+、Jolt)、目录树 `scripts/{core,player,enemy,camera,hud,world,audio,dev} scenes/ tests/ tools/ assets/`、`.gitignore`(参照 super_plane)、git init + 首提交
- Input Map 抽象 action 全量:`pitch/roll/yaw/throttle/afterburner/gun/missile/flare/target_next/view_toggle/pause`,键鼠 + 手柄双映射(键位见 design §12);死区/非线性曲线做成 `scripts/core/input_curve.gd`(纯逻辑,可测)
- ✅ `godot --headless --quit` 无报错;手柄拔插 `joy_connection_changed` 日志可见

**T2 测试基建移植**(0.5d)
- `tests/run_tests.gd` + `test_harness.gd` + `test_smoke.gd` 从 super_plane 搬运适配;`tools/run_tests.sh`
- ✅ `bash tools/run_tests.sh` 冒烟全绿

**T3 轴探测场景(输入方案待办 #1)**(0.5d)
- `scenes/axis_probe.tscn` + `scripts/dev/axis_probe.gd`:实时显示全部 joy 轴/按钮/映射后 action 值、死区与曲线前后对比、`start_joy_vibration` 测试钮
- 手测记录 Joy-Con(L+R 合并)与 FS-i6(转接器)枚举结果 → `tools/INPUT_NOTES.md`
- ✅ 场景打开即读数;FS-i6 油门不回中在曲线上可见

### 阶段 B · 核心移植(测试随代码同迁)

**T4 纯逻辑核心搬运 ×9 + 测试 ×12**(1d)
- `scripts/core/`:aero / atmosphere / flight_state / flight_model / control_inputs / weapon_system / missile / damage / enemy_ai;`tests/` 对应 12 件(含 input_curve 顺手接入 input_map 测试)
- 适配 class_name/路径/自动加载差异,**不改物理行为**;发现原测试跳过的项如实记录
- ✅ `bash tools/run_tests.sh` 全绿(约 60+ 断言)

**T5 飞行控制器接线 + 防炸护栏**(0.5d)
- `scripts/player/flight_controller.gd` 适配;`scenes/player.tscn`(RigidBody3D + 简单碰撞盒);地面碰撞自愈 + `R` 重置键
- ✅ 编辑器手柄飞 5 分钟不炸不卡死;G/失速读数正常

**T6 占位机体 v1(画风第一次落地)**(0.5d)
- `scripts/dev/kitbash_plane.gd`:基元拼装(比例参照真机:翼展:身长 ≈ 1:1.5),材质三色分离(主壳/暗部/金属)+ 发光航灯(红左绿右白尾)+ `afterburner_plume.tscn`(GPU 粒子 + 马赫环 shader,冰蓝白焰)
- ✅ 追尾视角看着"像架战斗机"而非灰盒;加力有视觉变化

### 阶段 C · 爽感层(弃坑主因,最高优先)

**T7 追尾相机手感**(0.5d)
- `scripts/camera/chase_cam.gd`:滞后跟随(四元数 slerp,τ≈0.15s)+ G 位移(过载推相机)+ 速度 FOV(380kn→+8°)+ 轻微抖动(仅失速/告警时)
- ✅ 手测口径:急转弯"机身先行、相机咬住",有重量感;无晕感

**T8 引擎声 + 无线电广播(全程序合成)**(1d)
- `scripts/audio/engine_sfx.gd`:布朗噪声(漏积分器)+ lowpass 随油门/G;加力层;告警音阶随威胁等级
- `scripts/audio/radio.gd`:击杀广播文本("SPLASH ONE")+ 无线电滤波哔声前缀;TTS 后置不阻塞
- ✅ 头测包络(油门→截止频率/音量);手听无爆音,变化用 `set_target_at_time` 思路(ASR 包络)

**T9 武器反馈包**(0.5d)
- 命中标记(声+十字闪)、击杀广播、评分浮字、爆炸(GPU 粒子 + 闪光 + 相机微震)
- ✅ 击落一架全链路反馈 <0.3s 内到位;头测 scoring 数字

**T10 玻璃 HUD v1**(1d)
- `scripts/hud/`:速度/高度/油门/姿态线/锁定框(收缩动画)/导弹告警(琥珀→红)/雷达小图;冰蓝 `#9fd8ff` 状态、琥珀 `#ffb547` 警告;数值 diff 后才写(≤10Hz)、动画 transform-only;字体 Orbitron/Rajdhani/JetBrains Mono
- ✅ 380kn 超低空仍可读;不遮挡追尾视线

**T11 曳光弹 / 尾迹 / 干扰弹表现**(0.5d)
- 点精灵曳光(亚像素守卫:尺寸钳制+远处合并)、翼尖涡流尾迹 GPU 粒子、干扰弹点云拖尾
- ✅ 远近都不闪烁;<2px 时退化为光点

### 阶段 D · 敌人与玩法闭环

**T12 AI 接线 + 波次**(1d)
- `enemy_controller.gd` 适配(同玩家物理);`scripts/world/wave_director.gd`:波次生成(4–6 机、难度递增、刷新点在地形外)→ 击杀 N → 下一波 → 最小结算
- ✅ 头测波次状态迁移;实战 10 分钟不被秒

**T13 对抗平衡初调**(0.5d)
- `tools/balance.csv`:导弹不可逃逸区半径/追踪 G/诱饵成功率/敌 AI 攻击间隔;记录每次改动
- ✅ 手测:防御循环(告警→机动→解除)成功率 40–60%,过易过难都记录调参

### 阶段 E · 战场

**T14 大气峡谷图**(1.5d)
- **Terrain3D 路线(主线,用户定:图可救,用 MCP 改大)**:搬 `terrain_bootstrap.gd` 并放大参数——前作病根是 2×2 region×256px×2.5m ≈ **1.28km 见方**;新图 region 网格 8×8~12×12、region size 1024、spacing 2m → **16–24km 见方**,山高 300–800m 峡谷地貌,`force_rebuild` 经 MCP(godot_mcp / godot:cli 无头脚本)重建,不手工捏图
- Godot 物理天空 + 体积雾 + 云层;出生点/巡航航点/**地形骗弹路线**(峡谷走廊)刻意设计
- ✅ 300kn 低空飞行 2 分钟不飞出边界、不穿模、有速度感;晨昏光有层次

**T15 世界光与后期**(0.5d)
- WorldEnvironment:HDR + ACES + bloom;定向光低角度(晨昏)+ 雾色大气感;若 Godot 内置不够,M2 再上自定义大气 shader(M0 不做)
- ✅ 截图对比 super_plane 旧图:画风明显进化

### 阶段 F · 收口

**T16 循环收口**(0.5d):重开/暂停/失败重生/最小结算画面。✅ 30 分钟连续游玩无死机无死循环
**T17 性能预算**(0.5d):profiler 过一遍(物理/AI/渲染);导弹/曳光对象池;帧时记录 `tools/PERF_NOTES.md`。✅ 中档 Mac ≥60fps
**T18 M0 验收**(0.5d):检查清单自测——30 分钟不想停?攻防循环有张力?手柄全程可玩?结果写回 design.md M0 行。**不过关→改循环,不加内容(纪律)**

---

## 3. 每任务 DoD 模板

- [ ] 有测试(核心逻辑)或手测口径(表现层)且通过
- [ ] 无新增全局状态/单点耦合;YAGNI(M0 范围外的不做)
- [ ] `bash tools/run_tests.sh` 保持全绿
- [ ] 手柄与键鼠双通道可玩(涉及操作的任务)

## 4. 总估时与顺序

A(1.5d)→ B(2d)→ C(3.5d)→ D(1.5d)→ E(2d)→ F(1.5d)≈ **12 个工作日**。C 阶段是本作与前作的分水岭,如需砍范围,**砍 E 不砍 C**。

## 5. 风险与应对

| 风险 | 应对 |
|---|---|
| 移植后测试不绿(4.7 版本差异) | T4 只搬不改物理;失败断言逐条对照 super_plane 行为 |
| Terrain3D 与缩放/雾配合问题 | 用户已确认用 MCP 放大重建(病根=前作 1.28km 太小);程序峡谷保留为兜底路线,一天内可切换 |
| 程序音效单薄 | TTS/CC0 音源后置为 M1 增强,M0 先保"有反馈" |
| 爽感自评主观 | T18 用检查清单 + 间隔两天二测,不靠当日感觉 |
