# res://tools/shot.gd
## 开发截图(真渲染器):加载 flight 场景,跑 N 帧后把视口存成 PNG 退出。
## 无头 dummy 渲染器出不了画面 → 必须带窗口跑;run_shot.sh 负责小窗 + 静音 + 自动退出。
## 用法:bash tools/run_shot.sh [--space] [--alt=300] [--frames=45] [--out=/abs/x.png] [--cam=yaw,pitch]
##   --cam   自由机位(站在玩家位置看):yaw=方位角(0=机头前方,正值向右),pitch=仰角;省略=追尾相机
##   --out   PNG 绝对路径;省略则存 user://shots/ 并打印路径
##   --hud=0 隐藏 HUD(只看 3D 场景)   --hide=名1,名2 隐藏场景根下这些节点(排查用)
##   --teleport=高度m  第 4 帧把机体 master 高度瞬移到该值(触发浮动原点 rebase 的爬升路径复现)
##   --pos=x,y,z     第 4 帧把机体瞬移到任意 master 坐标、速度清零(看轨道设施用;配合 --cam 取景)
##   --vel=x,y,z     配合 --pos:瞬移后给这个速度(m/s,世界系);省略 = 0
##   --fwd=x,y,z --up=x,y,z   配合 --pos:瞬移后的机头 / 机腹朝向(master 坐标;省略 = 不转、世界 Y 朝上)
##   --look=x,y,z    自由机位:站在玩家位置看这个 master 坐标(等价于算好 --cam=yaw,pitch)
##   --hold=名1,名2   从第 5 帧起一直按着这些 action(如 afterburner、throttle_up)
##   --pframes=N      按物理帧计时(--hold 的起点和抓图时刻都数物理步):渲染帧率跟屏幕刷新率走,
##                    120Hz 屏一秒 120 帧、重场景掉帧时一秒不到 60 帧,都不等于物理时间。
##                    要看"按住 D 1.6s 后的坡度"这种瞬间必须用这个:N = 5 + 物理秒数 × 60
##   --foe=front|tail[:距离m]  第 4 帧在玩家前方(front,迎头飞来)/ 后方(tail,咬尾追来)摆一架真实敌机。
##                    位置和朝向写进它的飞行模型状态。用来拍 我方锁定 / 被锁定 / 导弹来袭 / 诱饵弹脱靶
##   --tl=动作@起-止,…  输入时间线(物理帧,配合 --pframes):如 --tl=roll_right@5-23,pitch_up@24-110
##                    = 先按 0.3s 横滚压坡度,松开再一直拉杆。拍"先滚后拉"这种序列用
##   --boom=距离,帧[,big]  在第"帧"个物理帧,于机头前方"距离"米处(节点坐标)炸一个爆炸(看特效用:
##                    以天空为背景、不受地形遮挡)。第三个参数写 big 是玩家坠毁那种大爆炸
##   --probe          每 10 帧打一行 master 位置 / 速度 / 高度,结束时打印 ISS / 哈勃的位置
##   SHOT_PERF=1      关垂直同步、不限帧,审计行里报后 40 帧的平均帧耗时与 draw call / 三角形数(粗测,受机器负载影响)
##   其余 --space/--alt 原样交给游戏(GameSession 解析),截的就是玩家实际看到的画面。

extends SceneTree

const OrbitS = preload("res://scripts/core/orbit.gd")

var _f := 0
var _frames := 45
var _out := ""
var _cam := Vector2(INF, INF)
var _world: Node = null
var _hud := true
var _hide: PackedStringArray = []
var _teleport := 0.0
var _pos := Vector3(INF, INF, INF)
var _vel := Vector3.ZERO
var _fwd := Vector3(INF, INF, INF)
var _up := Vector3.UP
var _hold: PackedStringArray = []
var _look := Vector3(INF, INF, INF)
var _perf := false
var _perf_t0 := 0
var _free_cam: Camera3D
var _probe := false
var _far := 0.0
var _near := 0.0
var _noshadow := false
var _back := 0.0
var _pframes := false
var _tl: Array = []                # [[动作名, 起始物理帧, 结束物理帧], ...]
var _boom := Vector3(INF, INF, INF)  # x=距离 y=物理帧 z=1 表示大爆炸
var _foe := ""
var _foe_dist := 1200.0
var _last_pf := -1


func _init() -> void:
	# 不抢键盘焦点(否则会吃掉用户正在敲的字,字里的 W/A/S/D/空格还会反过来操纵飞机)
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_NO_FOCUS, true)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			_out = a.get_slice("=", 1)
		elif a.begins_with("--frames="):
			_frames = maxi(int(a.get_slice("=", 1)), 4)
		elif a.begins_with("--pframes="):
			_pframes = true
			_frames = maxi(int(a.get_slice("=", 1)), 4)
		elif a.begins_with("--cam="):
			var p := a.get_slice("=", 1).split(",")
			if p.size() >= 2:
				_cam = Vector2(float(p[0]), float(p[1]))
		elif a.begins_with("--back="):
			_back = float(a.get_slice("=", 1))
		elif a == "--noshadow":
			_noshadow = true
		elif a.begins_with("--near="):
			_near = float(a.get_slice("=", 1))
		elif a.begins_with("--far="):
			_far = float(a.get_slice("=", 1))
		elif a == "--probe":
			_probe = true
		elif a == "--perf":
			_perf = true
		elif a == "--hud=0":
			_hud = false
		elif a.begins_with("--hide="):
			_hide = a.get_slice("=", 1).split(",")
		elif a.begins_with("--teleport="):
			_teleport = float(a.get_slice("=", 1))
		elif a.begins_with("--pos="):
			var q := a.get_slice("=", 1).split(",")
			if q.size() == 3:
				_pos = Vector3(float(q[0]), float(q[1]), float(q[2]))
		elif a.begins_with("--vel="):
			var q := a.get_slice("=", 1).split(",")
			if q.size() == 3:
				_vel = Vector3(float(q[0]), float(q[1]), float(q[2]))
		elif a.begins_with("--look="):
			var q := a.get_slice("=", 1).split(",")
			if q.size() == 3:
				_look = Vector3(float(q[0]), float(q[1]), float(q[2]))
		elif a.begins_with("--fwd="):
			var q := a.get_slice("=", 1).split(",")
			if q.size() == 3:
				_fwd = Vector3(float(q[0]), float(q[1]), float(q[2]))
		elif a.begins_with("--up="):
			var q := a.get_slice("=", 1).split(",")
			if q.size() == 3:
				_up = Vector3(float(q[0]), float(q[1]), float(q[2]))
		elif a.begins_with("--hold="):
			_hold = a.get_slice("=", 1).split(",")
		elif a.begins_with("--foe="):
			var q := a.get_slice("=", 1).split(":")
			_foe = q[0]
			if q.size() > 1:
				_foe_dist = float(q[1])
		elif a.begins_with("--boom="):
			var q := a.get_slice("=", 1).split(",")
			if q.size() >= 2:
				_boom = Vector3(float(q[0]), float(q[1]), 1.0 if q.size() > 2 and q[2] == "big" else 0.0)
		elif a.begins_with("--tl="):
			for item in a.get_slice("=", 1).split(","):
				var at: PackedStringArray = item.split("@")
				var span: PackedStringArray = (at[1] if at.size() > 1 else "").split("-")
				if at.size() == 2 and span.size() == 2:
					_tl.append([at[0], int(span[0]), int(span[1])])


func _process(_delta: float) -> bool:
	if _pframes:
		# 只在物理计数器变化的那个渲染帧上推进脚本、_f 才 +1(120Hz 屏上每两个渲染帧推进一次)。
		# 曾把 _f += 1 写在这段前面:计数每秒涨 120、物理只走 60 步,所有 --pframes 截图都抓在一半的时间上
		var pf := int(Engine.get_physics_frames())
		if pf == _last_pf:
			return false
		_last_pf = pf
	_f += 1
	# 无人值守:每帧松开全部 action,屏蔽真实键鼠对画面的干扰
	for a in InputMap.get_actions():
		if Input.is_action_pressed(a):
			Input.action_release(a)
	for a in _hold:                         # --hold=afterburner,...:这几个 action 从第 5 帧起一直按着
		if _f >= 5:
			Input.action_press(a)
	for e in _tl:                          # --tl=动作@起-止:这段时间里按着
		if _f >= int(e[1]) and _f <= int(e[2]):
			Input.action_press(String(e[0]))
	if _f == 1:
		# 窗口尺寸显式钉死(--resolution 偶发不生效时窗口会按屏幕原生分辨率全屏弹出)
		var rs := OS.get_environment("SHOT_RES").split("x")
		if rs.size() == 2:
			DisplayServer.window_set_size(Vector2i(int(rs[0]), int(rs[1])))
		_perf = OS.get_environment("SHOT_PERF") == "1"
		if _perf:
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
			Engine.max_fps = 0
		var scn: PackedScene = load("res://scenes/flight_test.tscn")
		if scn == null:
			printerr("SHOT FAIL: flight_test.tscn 加载失败")
			quit(1)
			return true
		_world = scn.instantiate()
		root.add_child(_world)
		if not _hud:
			(_world.get_node_or_null("HUD") as CanvasLayer).visible = false
		for h in _hide:
			var n := _world.get_node_or_null(NodePath(h))
			if n != null:
				if n is Node3D:
					(n as Node3D).visible = false
				elif n is CanvasLayer:
					(n as CanvasLayer).visible = false
				n.process_mode = Node.PROCESS_MODE_DISABLED
		return false
	# 瞬移走 teleport():节点一起落位、这一步的位移不拿去扫掠(否则会撞在"从出生点到目标点"这条路上的设施)
	if _f == 4 and _teleport > 0.0:
		var tp := _world.get_node_or_null("Player")
		var st = tp.model.state
		tp.teleport(Vector3(st.position.x, _teleport, st.position.z), Vector3(0, 0, 400), st.basis)
	if _f == 4 and _pos.x != INF:
		var tbasis := Basis.IDENTITY
		if _fwd.x != INF:                    # 机体约定:+Z 机头、+Y 升力方向(世界 Y 投影到与机头垂直的平面)
			var fz: Vector3 = _fwd.normalized()
			var fy: Vector3 = (_up - fz * _up.dot(fz)).normalized()
			tbasis = Basis(fy.cross(fz).normalized(), fy, fz)
		(_world.get_node_or_null("Player")).teleport(_pos, _vel, tbasis)
	if _f == 4 and _foe != "":
		_spawn_foe()
	if _f == int(_boom.y) and _boom.x != INF:
		var tb := _world.get_node_or_null("Player") as Node3D
		var at: Vector3 = tb.global_position + tb.global_transform.basis.z * _boom.x
		Explosion.spawn(root, at, _boom.z > 0.5)
		print("SHOT: boom at %s (tick %d)" % [str(at), _f])
	if _f == 8 and (_cam.x != INF or _look.x != INF):
		if _look.x != INF:
			var d: Vector3 = _look - (_world.get_node("Player") as Node3D).get_master_position()
			_cam = Vector2(rad_to_deg(atan2(-d.x, d.z)), rad_to_deg(asin(d.y / d.length())))    # 右是 −X,和 --cam 的"正值向右"一致
		_place_free_cam()
	if _f == 40 and _back > 0.0:
		var tb := _world.get_node_or_null("Player")
		var st = tb.model.state
		tb.teleport(Vector3(st.position.x, _back, st.position.z), Vector3(0, 0, 250), st.basis)
	if _f == 9 and _noshadow:
		for n in root.find_children("*", "DirectionalLight3D", true, false):
			(n as DirectionalLight3D).shadow_enabled = false
	if _free_cam != null:
		_follow_free_cam()
	# 位置审计:每 10 帧打一行 master 位置 / 速度 / 高度(排查出生点与轨道漂移)
	if _probe and _f % 10 == 0:
		var pa := _world.get_node_or_null("Player")
		if pa != null and pa.get("model") != null:
			var st = pa.model.state
			print("TRACE f=%d master=%s vel=%s alt=%.1fkm speed=%.0f" % [_f, str(st.position), str(st.velocity),
					OrbitS.altitude(st.position) / 1000.0, st.velocity.length()])
	if _probe and _f >= _frames - 4 and _f < _frames:
		var pl := _world.get_node_or_null("Player") as Node3D
		var cm := root.get_viewport().get_camera_3d() as Node3D
		print("PROBE f=%d node_z=%.1f master_z=%.1f cam_rel=%s phys=%s mode=%s" % [_f, pl.global_position.z,
				pl.get_master_position().z, str((cm.global_position - pl.global_position) * Vector3(1, 1, 1)),
				str(ProjectSettings.get_setting("physics/common/physics_interpolation", "unset")),
				str(pl.physics_interpolation_mode)])
	if _perf and _f == _frames - 40:
		_perf_t0 = Time.get_ticks_usec()
	if _f < _frames:
		return false
	var img: Image = root.get_texture().get_image()
	if img == null:
		printerr("SHOT FAIL: 视口取不到图像")
		quit(1)
		return true
	if _out == "":
		DirAccess.make_dir_recursive_absolute(OS.get_user_data_dir() + "/shots")
		_out = OS.get_user_data_dir() + "/shots/shot_%d.png" % int(Time.get_unix_time_from_system())
	var err := img.save_png(_out)
	if err != OK:
		printerr("SHOT FAIL: 存盘失败(%d) -> %s" % [err, _out])
		quit(1)
		return true
	var pl: Node3D = _world.get_node_or_null("Player")
	var snap: Dictionary = pl.get_snapshot() if pl != null and pl.has_method("get_snapshot") else {}
	print("SHOT: saved %s  %dx%d  alt=%.1fkm speed=%.0fm/s" % [_out, img.get_width(), img.get_height(),
			float(snap.get("altitude_m", 0.0)) / 1000.0, float(snap.get("speed_ms", 0.0))])
	# 飞行状态随图打印:坡度 / 转向率 / 过载 / 迎角 / 加力余量 / 黑视红视(截图是哪一瞬间,数字说了算)
	# 圆环状态随图打印(状态是真实发生的:锁定目标、进度、谁在锁定我、来袭导弹数)
	var hud_n: Node = _world.get_node_or_null("HUD")
	if hud_n != null and hud_n.has_method("reticle_state"):
		var wpn: Node = _world.get_node_or_null("Player/Weapons")
		var st: Dictionary = wpn.get_state() if wpn != null else {}
		var tdesc := "无"
		var tg = st.get("target") if wpn != null else null
		if tg is Node3D and is_instance_valid(tg):
			var to: Vector3 = (tg as Node3D).global_position - pl.global_position
			tdesc = "%s 距离 %.0fm 偏离机头 %.0f°" % [str((tg as Node3D).name), to.length(),
					rad_to_deg(pl.global_basis.z.normalized().angle_to(to.normalized()))]
		var lockers := 0
		for e in get_nodes_in_group("enemies"):
			if is_instance_valid(e) and e.get("lock") != null and float(e.get("lock").progress) > 0.0:
				lockers += 1
		var bat: Node = get_first_node_in_group("enemy_missiles")
		var inbound: int = int(bat.call("inbound_count")) if bat != null else 0
		var since_miss: float = float(bat.call("time_since_miss")) if bat != null else -1.0
		print("SHOT: reticle_state=%d (0 蓝默认 · 1 橙锁定中 · 2 红已锁定 · 3 红闪被锁定 · 4 绿脱靶) | 我方锁定: %s, 进度 %.2f, 阶段 %d | 敌机在锁定我 %d 架, 来袭导弹 %d 枚, 脱靶距今 %.1fs"
				% [int(hud_n.call("reticle_state")), tdesc, float(st.get("lock_progress", 0.0)), int(st.get("lock_phase", 0)),
				lockers, inbound, since_miss])
	if snap.has("bank_deg"):
		print("SHOT: flight bank=%+.0f° turn_rate=%+.1f°/s load=%+.1fG alpha=%+.1f° throttle=%.2f ab=%s ab_fuel=%.2f stall=%.2f blackout=%.2f redout=%.2f" % [
				float(snap.bank_deg), float(snap.get("turn_rate_deg", 0.0)), float(snap.get("load_factor", 0.0)),
				float(snap.get("alpha_deg", 0.0)), float(snap.get("throttle", 0.0)), str(snap.get("afterburner", false)),
				float(snap.get("ab_fuel", 0.0)), float(snap.get("stall_intensity", 0.0)),
				float(snap.get("blackout_intensity", 0.0)), float(snap.get("redout_intensity", 0.0))])
	# 削顶指标(配 --hud=0 量,免得仪表的白字混进来):三个通道都 ≥250 的像素占比 + 亮部平均色。
	# "淡蓝地球变成白块"在 720p 小图上肉眼不一定看得出,数字看得出:近地昼面被太阳光柱误当光源叠加时
	# 整幅画面 21%(下半幅 48%),修后 4% 左右。亮部平均色偏蓝 = 地球还看得出是地球。
	var stride := maxi(img.get_width() / 480, 1)
	var samples := 0
	var clipped := 0
	var near_white := 0
	var bright_sum := Vector3.ZERO
	var bright_n := 0
	for py in range(0, img.get_height(), stride):
		for px in range(0, img.get_width(), stride):
			var pc: Color = img.get_pixel(px, py)
			var mn: float = minf(pc.r, minf(pc.g, pc.b))
			samples += 1
			if mn >= 250.0 / 255.0:
				clipped += 1
			if mn >= 235.0 / 255.0:
				near_white += 1
			if (pc.r + pc.g + pc.b) / 3.0 > 60.0 / 255.0:
				bright_sum += Vector3(pc.r, pc.g, pc.b)
				bright_n += 1
	var bright_mean: Vector3 = bright_sum / float(maxi(bright_n, 1)) * 255.0
	print("SHOT: exposure clip=%.1f%% near_white=%.1f%% bright_mean_rgb=(%.0f,%.0f,%.0f)" % [
			float(clipped) / float(maxi(samples, 1)) * 100.0, float(near_white) / float(maxi(samples, 1)) * 100.0,
			bright_mean.x, bright_mean.y, bright_mean.z])
	# 定位审计:浮动原点下各节点应在的位置(排查"回到地表"类问题)

	var ors := get_first_node_in_group("origin_rig")
	var off: Vector3 = ors.origin_offset if ors != null else Vector3.ZERO
	var cam := root.get_viewport().get_camera_3d()
	var tn := _world.get_node_or_null("TerrainAnchor/Terrain")
	if tn == null:
		tn = _world.get_node_or_null("Terrain")
	var dk := _world.get_node_or_null("CloudDeck")
	if dk != null and _probe:
		var dmi := dk.get_child(0) as MeshInstance3D
		print("SHOT: deck visible=%s processing=%s child_visible=%s alpha=%s gpos=%s master=%s" % [dk.visible, dk.is_processing(),
				dmi.visible, str((dmi.material_override as ShaderMaterial).get_shader_parameter("global_alpha")),
				str(dk.global_position), str(pl.get_master_position())])
	if _probe:
		var yard := _world.get_node_or_null("SpaceRig/OrbitYard")
		if yard != null:
			for i in 10:
				print("BIRD %d %s dist=%.0fkm" % [i, str(yard.bird_master(i)), (yard.bird_master(i) - pl.get_master_position()).length() / 1000.0])
			var pts: Dictionary = yard.debug_points()
			for key in pts:
				print("SITE %s %s" % [key, str(pts[key])])
	if _perf and _perf_t0 > 0:
		print("SHOT: perf ms_per_frame=%.2f (last %d frames) draw_calls=%d primitives=%d video_mem_MB=%.0f" % [
				float(Time.get_ticks_usec() - _perf_t0) / 1000.0 / 40.0, 40,
				int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
				int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)),
				Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0])
	var md: Node = root.get_node_or_null("MusicDirector")
	if md != null and md.has_method("has_music"):
		print("SHOT: music has=%s ambient=%d audible=%d gains=%s transitioning=%s" % [str(md.call("has_music")), int(md.call("ambient_track")),
				int(md.call("audible_track")), str(md.call("gains")), str(md.call("is_transitioning"))])
	print("SHOT: audit origin_offset=%s player_node=%s cam_node=%s terrain_node=%s terrain_visible=%s far=%.0f near=%.3f space_rig_children=%d master=%s basis_x=%s basis_y=%s basis_z=%s cam_fwd=%s freecam=%s" % [
			off, pl.global_position if pl != null else null,
			(cam.global_position if cam != null else null),
			(tn.global_position if tn is Node3D else null), (tn.visible if tn != null else null),
			(cam.far if cam != null else 0.0), (cam.near if cam != null else 0.0),
			((_world.get_node_or_null("SpaceRig") as Node).get_child_count() if _world.get_node_or_null("SpaceRig") != null else -1),
			(pl.get_master_position() if pl != null and pl.has_method("get_master_position") else null),
			(str(pl.global_basis.x) if pl != null else null), (str(pl.global_basis.y) if pl != null else null), (str(pl.global_basis.z) if pl != null else null),
			(str(-cam.global_basis.z) if cam != null else null), (is_instance_valid(_free_cam) and _free_cam.current)])
	quit(0)
	return true


## 在玩家前方(迎头飞来)/ 后方(咬尾追来)摆一架真实敌机。走 spawn_at:位置、朝向、速度一起写进飞行模型状态。
## 只设节点位置会被它自己的 _integrate_forces 覆盖掉(敌机出生位置"不生效"的老毛病);
## 以前这里还是拿节点坐标当 master 坐标写 —— 大气层里原点偏移约等于 0 碰巧没事,在轨道上会把敌机放进地球里。
## 太空里敌机继承玩家的速度(轨道上不继承的话,220m/s 的敌机瞬间被甩到视线外),迎头的那架再叠加一个接近速度。
func _spawn_foe() -> void:
	var pl := _world.get_node("Player") as Node3D
	var scn: PackedScene = load("res://scenes/enemy.tscn")
	var e: RigidBody3D = scn.instantiate()
	root.add_child(e)
	var mb: Basis = pl.model.state.basis
	var m0: Vector3 = pl.get_master_position()
	var in_space: bool = bool(pl.model.in_space())
	var base_vel: Vector3 = pl.model.state.velocity if in_space else Vector3.ZERO
	var up: Vector3 = mb.y if absf(mb.y.dot(mb.z)) < 0.98 else Vector3.RIGHT
	if _foe == "front":
		# 机头(+Z = looking_at 的 −Z 反方向)朝着玩家:looking_at 的参数是 −Z 要指的方向
		e.spawn_at(m0 + mb.z * _foe_dist, Basis.looking_at(mb.z, up), base_vel - mb.z * (250.0 if in_space else 220.0))
	else:
		e.spawn_at(m0 - mb.z * _foe_dist, Basis.looking_at(-mb.z, up), base_vel + (Vector3.ZERO if in_space else mb.z * 220.0))
	print("SHOT: foe %s at %.0fm (tick %d, %s)" % [_foe, _foe_dist, _f, "太空:继承玩家速度" if in_space else "大气层"])


## 自由机位:站在玩家旁边朝 yaw/pitch 看(验星球/星场/地平线用)
func _place_free_cam() -> void:
	var player := _world.get_node_or_null("Player") as Node3D
	if player == null:
		return
	var b := Basis.from_euler(Vector3(deg_to_rad(_cam.y), PI - deg_to_rad(_cam.x), 0.0))
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.global_transform = Transform3D(b, player.global_position + b * Vector3(12.0, 5.0, 24.0))
	cam.near = 8.0        # far 开大时 near 必须同步抬,否则 float32 视锥退化、几何体全被剔除
	cam.far = 100000000.0
	cam.fov = 68.0
	cam.current = true
	_free_cam = cam


## 自由机位跟着玩家走(否则 7.7km/s 下一帧就把机体甩出画面)
func _follow_free_cam() -> void:
	var player := _world.get_node_or_null("Player") as Node3D
	if player == null:
		return
	var b := Basis.from_euler(Vector3(deg_to_rad(_cam.y), PI - deg_to_rad(_cam.x), 0.0))
	_free_cam.global_transform = Transform3D(b, player.global_position + b * Vector3(12.0, 5.0, 24.0))
	# near/far 按高度配对(远面开大时 near 必须同步抬,否则 float32 视锥退化);大气层内远面罩住地平线
	# 高度取到地心的距离(不是 position.y:飞到星球背面时 y 为负,远面会被压到 80km,整颗地球被裁掉)
	var alt: float = OrbitS.altitude(player.model.state.position) if player.get("model") != null else 0.0
	if _far > 0.0:
		_free_cam.far = _far
	elif alt > 60000.0:
		_free_cam.far = 80000000.0
	else:
		_free_cam.far = maxf(80000.0, sqrt(2.0 * 6371000.0 * alt + alt * alt) * 1.15)
	if _near > 0.0:
		_free_cam.near = _near
	else:
		_free_cam.near = 8.0 if alt > 60000.0 else maxf(0.05, _free_cam.far / 8000000.0)
