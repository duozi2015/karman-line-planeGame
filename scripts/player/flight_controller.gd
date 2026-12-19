# res://scripts/player/flight_controller.gd
## T7 — 玩家飞行控制器：读输入 → FlightModel → 写回刚体。
## 挂在 Player 场景根节点（RigidBody3D）上。
## 控制（可在项目设置重绑）：
##   W/S 俯仰 · A/D 横滚 · Q/E 偏航 · ↑/↓ 油门
## 出生即处于配平巡航（低头升重、推力=阻力），手放开能稳高度。

extends RigidBody3D

const FM = preload("res://scripts/core/flight_model.gd")
const OriginRigS = preload("res://scripts/world/origin_rig.gd")
const OrbitS = preload("res://scripts/core/orbit.gd")
const OrbitStruct = preload("res://scripts/core/orbit_structures.gd")
const CI = preload("res://scripts/core/control_inputs.gd")
const DamageModel = preload("res://scripts/core/damage.gd")

# 配平巡航初始条件（与 T5 测试一致：V=250、α_trim=1.42°、油门 0.326、配平舵 δe=0.081）
const SPAWN_ALT := 2000.0
const SPAWN_ALPHA := 0.02485
const SPAWN_SPEED := 250.0
const SPAWN_THROTTLE := 0.326
const CRUISE_TRIM_DE := 0.081
const RESPAWN_ALT := 2000.0
const SPAWN_SPACE_ALT := 300000.0   # --space 默认高度:300km 近地轨道(LOW ORBIT)

var model = FM.new()
var damage = DamageModel.new()
var _throttle := SPAWN_THROTTLE
var _snapshot: Dictionary = {}
var _respawn_timer := -1.0

const RESPAWN_DELAY := 2.0

## 机体外观来源(T6):kitbash 真机轮廓(F-16/F-22/MiG-25)或旧 glb 文件
@export var model_name := "f16"
@export var terrain_path: NodePath   # 指向 Terrain3D,用于地形感知防穿护栏
const MODEL_FILES := {"racer": "res://assets/models/player/craft_racer.glb"}

## 横滚方向开关：true=按下 D 时横滚反向（若手感/D键方向不符可在此翻转）
@export var invert_roll := true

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
	# 主菜单选择的机型(会话单例)
	if has_node("Model") == false and Engine.get_main_loop().root.get_node_or_null("GameSession") != null:
		model_name = GameSession.selected_model
	_build_visual()
	_setup_spawn()
	_terrain = get_node_or_null(terrain_path) as Terrain3D
	if _terrain != null:
		_terrain_data = _terrain.get_data()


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
		"pitch_up": KEY_W, "pitch_down": KEY_S,
		"roll_left": KEY_A, "roll_right": KEY_D,
		"yaw_left": KEY_Q, "yaw_right": KEY_E,
		"throttle_up": KEY_UP, "throttle_down": KEY_DOWN,
		# 战斗按键兜底(设计主键:鼠标左键=gun、右键=missile、L3=flare)
		"gun": KEY_SPACE, "missile": KEY_M, "flare": KEY_C,
	}
	for action in defs:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		if InputMap.action_get_events(action).is_empty():
			var ev := InputEventKey.new()
			ev.device = -1
			ev.keycode = defs[action]
			ev.physical_keycode = defs[action]
			InputMap.action_add_event(action, ev)


func _setup_spawn() -> void:
	var st = model.state
	if GameSession.spawn_space:
		# --space:近地轨道出生。机头沿 +Z 与地平线平行,速度取该高度圆轨道切向速度,
		# 引擎怠速(纯惯性滑行)——重生也回太空,直到回主菜单清除预设。
		if GameSession.spawn_ring:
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
	else:
		st.position = Vector3(0, SPAWN_ALT, 0)
		st.basis = Basis(Vector3.RIGHT, -SPAWN_ALPHA)  # 抬头 1.42°
		st.velocity = Vector3(0, 0, SPAWN_SPEED)
	st.angular_velocity = Vector3.ZERO
	model.trim_elevator = CRUISE_TRIM_DE  # 配平舵：手放开能稳高度
	model.cancel_sprint()                 # 出生速度是摆出来的,不按上一次冲刺的速度往回刹
	_teleport_pending = true              # 落位是传送,不能把"从这里到出生点"当成一步的位移去撞
	global_transform = Transform3D(st.basis, OriginRigS.to_local(st.position))
	linear_velocity = st.velocity


func _integrate_forces(s: PhysicsDirectBodyState3D) -> void:
	# 死亡：冻结动作，倒计时重生
	if damage.is_dead():
		_respawn_timer -= s.step
		if _respawn_timer <= 0.0:
			_setup_spawn()
			damage.heal(999.0)
			_respawn_timer = -1.0
		s.linear_velocity = Vector3.ZERO
		s.angular_velocity = Vector3.ZERO
		return
	# 坠地重生护栏:地形感知(撞山/落水都拉回),无地形时退回绝对高度判据
	var g_h := -1e9
	if _terrain_data != null and _terrain != null:
		g_h = _terrain_data.get_height((get_parent() as Node3D).global_position)
	# 判据用"到地心的距离 − 半径",不能用 position.y:y 只是地形坪正上方的高度,飞到星球背面
	# (master y < 0)时会被当成坠地拉回出生点。在地形坪上空两者相等;远离地形坪时阈值退回 1m = 行星护栏。
	if OrbitS.altitude(model.state.position) < maxf(g_h + 2.5, 1.0):
		_setup_spawn()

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


func is_dead() -> bool:
	return damage.is_dead()


func _read_inputs(dt: float) -> RefCounted:
	var ci = CI.new()
	# 方向契约（务必测试锁定）：W 抬头、D 右滚、E 右偏航 —— get_axis 已约定方向
	var roll: float = Input.get_axis("roll_left", "roll_right")
	if invert_roll:
		roll = -roll
	ci.pitch = Input.get_axis("pitch_down", "pitch_up")
	if GameSession.invert_pitch:
		ci.pitch = -ci.pitch
	ci.roll = roll
	ci.yaw = Input.get_axis("yaw_left", "yaw_right")
	# 遥控器 profile（FS-i6 等，design.md §12）：命中设备时轴直读覆盖上面全部，
	# 油门可为绝对模式（杆不回中）。标准手柄/键盘不受影响。
	var binding: Variant = AxisMap.active_binding()
	if binding != null:
		var c: Dictionary = AxisMap.axis_contributions(binding["profile"], binding["raw"])
		var prof_roll: float = c.get("roll", 0.0)
		if invert_roll:
			prof_roll = -prof_roll
		ci.pitch = c.get("pitch", 0.0)
		ci.roll = prof_roll
		ci.yaw = c.get("yaw", 0.0)
	# 油门：绝对模式优先（遥控器油门杆），否则增量式调节：↑↓ 以 0.5/s 增减
	var tv: Variant = AxisMap.throttle_value(binding["profile"], binding["raw"]) if binding != null else null
	if tv != null:
		_throttle = clampf(tv, 0.0, 1.0)
	else:
		_throttle = clampf(_throttle + Input.get_axis("throttle_down", "throttle_up") * 0.5 * dt, 0.0, 1.0)
	# 加力输入(R3 / Space)——此前从未接线,导致永远飞不到太空
	ci.afterburner = Input.is_action_pressed("afterburner")
	ci.throttle = _throttle
	return ci


func get_master_position() -> Vector3:
	return model.state.position   # 双精度 master 世界坐标


func get_snapshot() -> Dictionary:
	return _snapshot
