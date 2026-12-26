# res://scripts/player/flight_controller.gd
## M1 — 玩家飞行控制器：读输入 → FlightModel → 写回刚体。
## 挂在 Player 场景根节点（RigidBody3D）上。
## 控制（可在项目设置重绑；键位契约由 tests/test_input_contract.gd 锁在 project.godot 上）。
## 键盘四轴是默认方案（design.md §12：无鼠标指向飞行；用户 2026-12-20 确认）：
##   S/W 拉杆 / 推杆（抬头 / 俯冲）· A/D 横滚（压坡度把升力矢量指过去，拉杆就朝那边转；松手缓慢回平）
##   Shift / Ctrl 油门 + / − · 空格 加力 · X 减速板
## 俯仰方向是"杆往后拉 = 抬头"：键盘 S、手柄摇杆往后拉都是抬头（参照皇牌空战 7 默认），
## GameSession.invert_pitch 可以整体反转。
## 键盘按下做斜坡、所有杆量再做一阶滤波，所以一按到底的键也能有平滑的杆量。
## 出生是定高度平飞，手放开航迹保持不变。

extends RigidBody3D

const FM = preload("res://scripts/core/flight_model.gd")
const OriginRigS = preload("res://scripts/world/origin_rig.gd")
const OrbitS = preload("res://scripts/core/orbit.gd")
const OrbitStruct = preload("res://scripts/core/orbit_structures.gd")
const CI = preload("res://scripts/core/control_inputs.gd")
const DamageModel = preload("res://scripts/core/damage.gd")

const SPAWN_ALT := 2000.0
const SPAWN_SPEED := 250.0
const SPAWN_THROTTLE := 0.42        # 250m/s 平飞时推力 ≈ 阻力
const RESPAWN_ALT := 2000.0
const SPAWN_SPACE_ALT := 300000.0   # --space 默认高度:300km 近地轨道(LOW ORBIT)

const RAMP_UP := 0.15               # s：按键从 0 到满杆
const RAMP_DOWN := 0.12             # s：松开从满杆回中
const MOUSE_STEER_GAIN := 0.0022    # 每像素相对位移给多少杆量（鼠标操纵，可选）
const MOUSE_STEER_TAU := 0.30       # s：鼠标摇杆自己回中的速度

## 坠毁（撞地 / 撞山）：特效、音效、对局导演都听它
signal crashed(cause: String)

var model = FM.new()
var damage = DamageModel.new()
var _throttle := SPAWN_THROTTLE
var _snapshot: Dictionary = {}
var _respawn_timer := -1.0
var _died_in_space := false       # 上一次死在太空里:重生也回太空(以前不管死在哪都回地面 2km)
var _spawned := false             # 已经出生过:之后再进 _setup_spawn 都是重生(轨道出击模式下也要就地重生)
var _died_on_structure := false   # 撞轨道设施坠毁:重生回出击出生点(机体停在设施表面,原地重生等于贴着壳面出生)
var _k_pitch := 0.0                 # 键盘斜坡后的杆量
var _k_roll := 0.0                  # A/D 横滚
var _mouse_stick := Vector2.ZERO    # 鼠标虚拟摇杆（弹簧回中）
var _want_mouse_steer := false      # 运行中按下鼠标左键 + 右键以外的移动时才接管（见 GameSession.mouse_steer）

const RESPAWN_DELAY := 2.0

## 机体外观来源(T6):kitbash 真机轮廓(F-16/F-22/MiG-25)或旧 glb 文件
@export var model_name := "f16"
@export var terrain_path: NodePath   # 指向 Terrain3D,用于地形感知防穿护栏
const MODEL_FILES := {"racer": "res://assets/models/player/craft_racer.glb"}

## 横滚方向开关：true=按下 D 时向左滚（若手感/D键方向不符可在此翻转）
@export var invert_roll := false

## 模型横向微调（修正横滚观感偏心）：正=向右(+X)，负=向左(-X)
@export var model_x_offset := 0


var _terrain: Terrain3D = null
var _terrain_data: Terrain3DData = null

# —— 轨道设施的实体(scripts/world/solid_field.gd)——
var _yard: Node = null                 # orbit_yard;场景里没有它(或 KL_SOLIDS=0)就什么都不拦
var _col_origin := Vector3.INF         # 上一步做碰撞时的原点:原点一挪,这一步的位移不能拿去扫掠
var _teleport_pending := false         # 出生 / 重生 / 瞬移后的第一步:直接落位,不做扫掠
var last_impact: Dictionary = {}        # 最近一次撞上轨道设施:{ name, closing, damage, time }(排查 / HUD 用)


func _ready() -> void:
	add_to_group("player")
	# 位置 / 速度每一步都由飞行模型整体改写(见 _integrate_forces),刚体一旦睡着回调就不再来,
	# 模型也跟着停摆 —— 顶在空间站外壳上速度归零时会卡死。这个刚体永远不许睡。
	can_sleep = false
	_ensure_input_actions()
	if GameSession.mouse_steer:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED     # 鼠标操纵:光标别撞窗口边
	# 主菜单选择的机型(会话单例)
	if has_node("Model") == false and Engine.get_main_loop().root.get_node_or_null("GameSession") != null:
		model_name = GameSession.selected_model
	_build_visual()
	_setup_spawn()
	_terrain = get_node_or_null(terrain_path) as Terrain3D
	if _terrain != null:
		_terrain_data = _terrain.get_data()


func _exit_tree() -> void:
	# 回主菜单 / 关卡重开:把光标还回去(鼠标操纵时它在飞行中是被捕获的)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


## 加载真实模型替换占位盒（若场景里已手动放模型则跳过）
## 模型默认假设机头朝 -Z（Blender 导出习惯）；机体约定机头 +Z，故绕 Y 转 180°
func _build_visual() -> void:
	if has_node("Model"):
		return
	var inst: Node3D = null
	var kit: Node3D = null
	if AircraftCatalog.has(model_name):
		# 真机 GLB(flygame 资产):wrapper + 适配(居中/对 +Z/真实尺度)
		var cfg: Dictionary = AircraftCatalog.get_cfg(model_name)
		var scn: PackedScene = load(cfg["path"])
		if scn == null:
			push_warning("机模加载失败: " + str(cfg["path"]))
			return
		var wrapper := Node3D.new()
		var child: Node3D = scn.instantiate()
		wrapper.add_child(child)
		ModelFit.fit_cached(child, float(cfg["len"]), str(cfg["path"]) + str(cfg["len"]))
		inst = wrapper
		inst.set_meta("len", cfg["len"])
		inst.set_meta("twin", cfg["twin"])
	elif KitbashFighter.has_model(model_name):
		kit = KitbashFighter.build(model_name)
		inst = kit   # kitbash 已是真实尺度、机头 +Z、原点即机身中心
	elif MODEL_FILES.has(model_name):
		var scn: PackedScene = load(MODEL_FILES[model_name])
		if scn == null:
			push_warning("玩家模型加载失败: " + MODEL_FILES[model_name])
			return
		inst = scn.instantiate()
		inst.scale = Vector3(6.0, 6.0, 6.0)
	else:
		return
	# 隐藏占位盒，换真实模型
	if has_node("Body"):
		get_node("Body").visible = false
	inst.name = "Model"
	add_child(inst)
	# glb 文件需 Y 对齐(模型 pivot 偏低);kitbash 无需偏移
	if kit == null:
		inst.position = Vector3(model_x_offset, -0.375 * inst.scale.y, 0.0)
	# 机炮挂点：机头两侧 Marker3D,按机型真实长度放(真机 nose≈+len*0.42;kitbash 旧值兜底)
	var mz_len := float(inst.get_meta("len")) if inst.has_meta("len") else 2.2
	for side in [-0.55, 0.55]:
		var m3 := Marker3D.new()
		m3.name = "GunMuzzle%s" % ("L" if side < 0 else "R")
		m3.position = Vector3(side * (1.0 + mz_len * 0.06), 0.12, mz_len * 0.42)
		inst.add_child(m3)


## 运行时加固输入绑定：MCP 写入 project.godot 的按键事件带有 device=16/keycode=0，## 导致动作永远无法与真实键盘（device 0）匹配。这里重建为：
##   device=-1（匹配任意设备）+ keycode 与 physical_keycode 双填。
func _ensure_input_actions() -> void:
	## 卡门线输入方案(design.md §12):project.godot 已定义全部 action(键鼠+手柄双映射)。
	## 这里只补"缺失 action"的键盘兜底,绝不 erase 已有事件——否则会抹掉手柄映射。
	var defs := {
		"pitch_up": KEY_S, "pitch_down": KEY_W,       # 拉杆 = 抬头 = S(与 project.godot 一致)
		"roll_left": KEY_A, "roll_right": KEY_D,
		"yaw_left": KEY_Q, "yaw_right": KEY_E,       # 偏航:太空里转头必需(大气层里是小幅方向舵)
		"throttle_up": KEY_SHIFT, "throttle_down": KEY_CTRL,
		"brake": KEY_X,
		# 战斗按键兜底(设计主键:鼠标左键=gun、右键=missile、F=flare)
		"gun": KEY_SPACE, "missile": KEY_M, "flare": KEY_F,
		"missile_next": KEY_P,                  # 切换导弹弹种(手柄:十字键左)
	}
	# 飞行轴(不含机炮 / 导弹这类战斗键)除了手柄映射还必须有键盘键:输入表里的键盘事件被抹掉时在这里补回。
	# (2026-12-26 加 Q/E 偏航时顺手加固:以前只在 action 完全没有事件时才补,而偏航一直有手柄事件 → 键盘永远补不上)
	var axes := ["pitch_up", "pitch_down", "roll_left", "roll_right", "yaw_left", "yaw_right",
			"throttle_up", "throttle_down", "brake"]
	for action in defs:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		var evs := InputMap.action_get_events(action)
		var has_key := false
		if action in axes:
			for ev in evs:
				if ev is InputEventKey:
					has_key = true
		if evs.is_empty() or (action in axes and not has_key):
			var ev := InputEventKey.new()
			ev.device = -1
			ev.keycode = defs[action]
			ev.physical_keycode = defs[action]
			InputMap.action_add_event(action, ev)


func _setup_spawn() -> void:
	var st = model.state
	# 回出击出生点的两种情况:首次出生;在太空里撞轨道设施坠毁(机体停在设施表面,原地重生等于贴着壳面出生)。
	# 被击落不在此列 —— 原地重生,接着打(见下面的 _died_in_space 分支)
	var back_to_base: bool = not _spawned or (_died_on_structure and _died_in_space)
	if (GameSession.spawn_space and not _spawned) or (back_to_base and (GameSession.spawn_space or _died_in_space)):
		# --space:近地轨道出生。机头沿 +Z 与地平线平行,速度取该高度圆轨道切向速度,
		# 引擎怠速(纯惯性滑行)。从地面爬上太空后撞设施的,没有 --space 预设也回环边出生点
		if GameSession.spawn_ring or not GameSession.spawn_space:
			# --space ring:同步轨道大圆环旁,机头正对 0 号枢纽站,沿环以同步轨道速度飞(几何见 orbit_structures.gd)
			var tf: Transform3D = OrbitStruct.ring_spawn_master()
			st.position = tf.origin
			st.basis = tf.basis
			st.velocity = OrbitStruct.ring_spawn_velocity()
		else:
			var alt: float = GameSession.spawn_alt_km * 1000.0 if GameSession.spawn_alt_km > 0.0 else SPAWN_SPACE_ALT
			st.position = Vector3(0, alt, 0)
			st.basis = Basis.IDENTITY
			st.velocity = Vector3(0, 0, sqrt(OrbitS.GM / (OrbitS.PLANET_R + alt)))
		_throttle = 0.0
	elif _died_in_space:
		# 在太空里被击落(不管是"轨道出击"出生的,还是从地面爬上来的):就地重生 —— 位置、机头、速度都保持
		# 死亡那一刻的状态,和周围的敌机继续在同一个参考系里(敌机重新锁定要 3 秒,见 _integrate_forces)。
		# 以前不管死在哪都重生回地面 2km(敌机还在 400km 外的天上,这一仗就断了);
		# 2026-12-26 第一次做太空重生时只修了"从地面爬上来"那条路:--space ring 下首次出生的分支又跑了一遍,
		# 玩家被送回环边出生点、敌机留在身后几十公里(真实渲染截图时发现的,无头冒烟当时没测这条路)。
		# 速度不改:环边出生的速度本来就比当地水平面低 41°(机头正对 2000km 外的枢纽),把它扳到"圆轨道切向"
		# 会让玩家瞬间相对敌机转出 2km/s,周围的敌机全被甩掉
		if st.velocity.length_squared() < 100.0 * 100.0:
			# 速度几乎为零(撞地 / 撞设施那条路会清零速度):补一条该高度的圆轨道速度,沿机头方向的切向分量
			var up: Vector3 = st.position.normalized()
			var alt_d: float = maxf(OrbitS.altitude(st.position), OrbitS.KARMAN + 30000.0)
			var h: Vector3 = st.basis * Vector3(0, 0, 1)
			h = h - up * h.dot(up)
			if h.length_squared() < 1.0:
				h = up.cross(Vector3.FORWARD if absf(up.z) < 0.9 else Vector3.RIGHT)
			st.velocity = h.normalized() * sqrt(OrbitS.GM / (OrbitS.PLANET_R + alt_d))
		_throttle = 0.0
	else:
		st.position = Vector3(0, SPAWN_ALT, 0)
		st.basis = Basis.IDENTITY
		st.velocity = Vector3(0, 0, SPAWN_SPEED)
		_throttle = SPAWN_THROTTLE
	st.angular_velocity = Vector3.ZERO
	model.reset_for_spawn()              # 加力回满、坡度偏移清零、不按上一次冲刺的速度往回刹
	_teleport_pending = true              # 落位是传送,不能把"从这里到出生点"当成一步的位移去撞
	global_transform = Transform3D(st.basis, OriginRigS.to_local(st.position))
	linear_velocity = st.velocity
	visible = true                        # 死亡期间机体是隐藏的
	_spawned = true


func _integrate_forces(s: PhysicsDirectBodyState3D) -> void:
	# 死亡：冻结动作，倒计时重生
	if damage.is_dead():
		_respawn_timer -= s.step
		if _respawn_timer <= 0.0:
			_setup_spawn()
			damage.heal(999.0)
			_respawn_timer = -1.0
			# 重生后的 3 秒宽限:敌机重新锁定、重新开火都要从头来
			for e in get_tree().get_nodes_in_group("enemies"):
				if is_instance_valid(e) and e.has_method("reset_combat"):
					e.reset_combat()
		s.linear_velocity = Vector3.ZERO
		s.angular_velocity = Vector3.ZERO
		return
	# 坠地护栏:地形感知。查的是玩家脚下这一点的地形高度(节点坐标,地形在节点原点);
	# 曾经查的是场景根节点的位置(恒在原点,高度约 180m),等于"海拔低于 182m 才算坠地",山区里撞山直接穿过去。
	var g_h := -1e9
	if _terrain_data != null and _terrain != null:
		g_h = _terrain_data.get_height(global_position)
	# 判据用"到地心的距离 − 半径",不能用 position.y:y 只是地形坪正上方的高度,飞到星球背面
	# (master y < 0)时会被当成坠地拉回出生点。在地形坪上空两者相等;远离地形坪时阈值退回 1m = 行星护栏。
	if OrbitS.altitude(model.state.position) < maxf(g_h + 2.5, 1.0):
		crash("terrain")

	var dt: float = s.step
	var ci = _read_inputs(dt)
	model.step(ci, dt)
	# 浮动原点:节点变换用 origin 相对坐标(master 双精度由 origin_rig 管)
	var pos_node := OriginRigS.to_local(model.state.position)
	var vel: Vector3 = model.state.velocity
	# 轨道设施是实体:这一步想走的位移先拿去扫掠(高速也不会穿过薄板),撞上就停在表面、
	# 沿着表面滑、按法向闭合速度掉血。把模型物理状态写回刚体:姿态/位置/速度由模型驱动。
	if _teleport_pending:
		_teleport_pending = false
	else:
		var origin: Vector3 = OriginRigS.instance.origin_offset if OriginRigS.instance != null else Vector3.ZERO
		if origin != _col_origin:
			_col_origin = origin      # 浮动原点刚挪过:旧坐标系里的位置不能和新坐标系里的位移放在一起扫
		elif _find_yard():
			var motion := pos_node - s.transform.origin
			# 只对轨道设施做撞击判定:敌机 / 靶机照旧穿过(撞它们算不算坠毁是另一个决定)
			var hit: Dictionary = _yard.resolve_player(s.transform, motion, vel, get_rid())
			if not hit.is_empty():
				vel = hit["vel"]
				if hit["hit"] != "":
					last_impact = {"name": hit["hit"], "closing": hit["closing"], "damage": hit["damage"], "time": Time.get_ticks_msec(),
						"rid": hit["rid"], "point": hit["point"]}
				if hit["damage"] > 0.0:
					take_damage(hit["damage"])
				if hit["moved"] != motion:
					pos_node = s.transform.origin + hit["moved"]
					model.state.position = pos_node + origin
	model.state.velocity = vel
	s.transform = Transform3D(model.state.basis, pos_node)
	s.linear_velocity = vel
	s.angular_velocity = Vector3.ZERO
	var snap: Dictionary = model.get_debug_snapshot()
	snap["player_hp"] = damage.hp
	_snapshot = snap


func _find_yard() -> bool:
	if _yard == null or not is_instance_valid(_yard):
		_yard = get_tree().get_first_node_in_group("orbit_yard")
	return _yard != null


## 瞬移到 master 坐标 pos(工具 / 冒烟用):机体立刻落位,这一步的位移不做扫掠
func teleport(pos: Vector3, vel: Vector3, basis: Basis = Basis.IDENTITY) -> void:
	var st = model.state
	st.position = pos
	st.velocity = vel
	st.basis = basis
	st.angular_velocity = Vector3.ZERO
	cancel_sprint()
	_teleport_pending = true
	global_transform = Transform3D(basis, OriginRigS.to_local(pos))
	linear_velocity = vel


func cancel_sprint() -> void:
	model.cancel_sprint()


func take_damage(amount: float) -> void:
	var was: float = damage.hp
	damage.take_damage(amount)
	if damage.is_dead() and was > 0.0:
		_respawn_timer = RESPAWN_DELAY
		_die()
		crashed.emit("shot_down")


## 坠毁(撞地 / 撞山):走同一条重生流程,原因不一样(特效 / 对局导演听 crashed 的参数)
func crash(cause: String) -> void:
	if damage.is_dead():
		return
	model.state.velocity = Vector3.ZERO
	damage.take_damage(9999.0)
	_respawn_timer = RESPAWN_DELAY
	_die()
	crashed.emit(cause)


func is_dead() -> bool:
	return damage.is_dead()


## 坠毁 / 被击落的共同部分:原地爆炸、机体消失。
## 以前 crashed 信号没有任何监听者,死亡的两秒里画面上还停着一架完好的飞机,然后悄悄出现在出生点。
## 坐标用节点系(浮动原点下不等于 master 坐标);爆炸特效内部的相机震动走 "cam" 分组,相机重做(M2)时接上
func _die() -> void:
	_died_in_space = model.in_space()
	# 刚刚才撞上设施(100ms 内)就是撞设施坠毁。设施撞击只按法向闭合速度掉血,走的是 take_damage,
	# 这里靠 last_impact 的时间戳把它和"被击落"分开
	_died_on_structure = not last_impact.is_empty() \
			and Time.get_ticks_msec() - int(last_impact.get("time", 0)) < 100
	Explosion.spawn(get_tree().root, global_position, true)
	visible = false


## 鼠标操纵(可选,默认关):相对位移推一个弹簧回中的虚拟摇杆。下 = 拉杆,右 = 右转
func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and GameSession.mouse_steer and not get_tree().paused:
		_mouse_stick += Vector2(event.relative.x, -event.relative.y) * MOUSE_STEER_GAIN
		_mouse_stick = _mouse_stick.limit_length(1.0)


## 朝目标杆量走:往大走用按下斜坡,往回走用松开斜坡
static func _ramp(cur: float, target: float, k_up: float, k_down: float) -> float:
	return cur + (target - cur) * (k_up if absf(target) > absf(cur) else k_down)


func _read_inputs(dt: float) -> RefCounted:
	var ci = CI.new()
	# 键盘先过斜坡。方向契约:action 的正负在 tests/test_maneuver.gd 锁模型、tests/test_input_contract.gd 锁键位
	var k_up: float = 1.0 - exp(-dt / RAMP_UP)
	var k_down: float = 1.0 - exp(-dt / RAMP_DOWN)
	var roll_ax: float = Input.get_axis("roll_left", "roll_right")
	if invert_roll:
		roll_ax = -roll_ax
	_k_pitch = _ramp(_k_pitch, Input.get_axis("pitch_down", "pitch_up"), k_up, k_down)
	_k_roll = _ramp(_k_roll, roll_ax, k_up, k_down)
	# 鼠标摇杆自己回中
	_mouse_stick *= exp(-dt / MOUSE_STEER_TAU)
	if _mouse_stick.length_squared() < 1.0e-6:
		_mouse_stick = Vector2.ZERO
	ci.pitch = clampf(_k_pitch + _mouse_stick.y, -1.0, 1.0)
	ci.roll = _k_roll
	ci.turn = _mouse_stick.x           # 鼠标操纵(可选)的横移 = 自动压坡度的转弯;键盘 A/D 不走这条
	ci.yaw = Input.get_axis("yaw_left", "yaw_right")
	if GameSession.invert_pitch:
		ci.pitch = -ci.pitch
	# 遥控器 profile（FS-i6 等，design.md §12）：命中设备时轴直读覆盖上面全部，
	# 油门可为绝对模式（杆不回中）。标准手柄 / 键盘不受影响。
	var binding: Variant = AxisMap.active_binding()
	if binding != null:
		var c: Dictionary = AxisMap.axis_contributions(binding["profile"], binding["raw"])
		ci.pitch = c.get("pitch", 0.0)
		if GameSession.invert_pitch:
			ci.pitch = -ci.pitch
		ci.roll = c.get("roll", 0.0)                 # 副翼 → 横滚
		if invert_roll:
			ci.roll = -ci.roll
		ci.turn = 0.0
		ci.yaw = c.get("yaw", 0.0)
	# 油门：绝对模式优先（遥控器油门杆），否则增量式调节：以 0.5/s 增减
	var tv: Variant = AxisMap.throttle_value(binding["profile"], binding["raw"]) if binding != null else null
	if tv != null:
		_throttle = clampf(tv, 0.0, 1.0)
	else:
		_throttle = clampf(_throttle + Input.get_axis("throttle_down", "throttle_up") * 0.5 * dt, 0.0, 1.0)
	ci.afterburner = Input.is_action_pressed("afterburner")
	ci.brake = Input.is_action_pressed("brake")
	ci.throttle = _throttle
	return ci


func get_master_position() -> Vector3:
	return model.state.position   # 双精度 master 世界坐标


func get_snapshot() -> Dictionary:
	return _snapshot
