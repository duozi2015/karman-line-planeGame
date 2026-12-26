# res://tools/space_combat_shots.gd
## 太空战的真实渲染截图(带窗口、真实场景):按"条件"抓图,不靠猜帧数。
## 敌机锁定 / 发射的时间带随机,猜帧数十次里对不了一次;这里每个镜头都等它的条件成立再按快门,
## 并把当时的状态打印出来(圆环状态、目标距离、来袭导弹数),存图后拿这些数字核对画面。
## 运行:bash tools/run_space_combat_shots.sh --shot=名 --out=/abs/x.png
##   entry    entry    环边出生 2.5 秒:无线电的轨道模式提示 + 太空读数
##   wave     第 1 波接战(玩家不动):最近的目标进入 2.5km,圆环"锁定中"(橙)
##   locked   前方 2500m 迎头的敌机被锁定(红)
##   arrow    机头转开、所有敌机都在身后:屏外箭头 + 距离
##   flash    后方 700m 被咬尾:圆环红闪 + 告警
##   missile  玩家的导弹在途(继承本机速度)
##   kill     导弹击落敌机后 0.15 秒:爆炸
##   green    来袭导弹逼近时放诱饵弹、被骗走:圆环变绿

extends SceneTree

const OriginRigS = preload("res://scripts/world/origin_rig.gd")
const EnemyMissiles = preload("res://scripts/enemy/enemy_missiles.gd")
const ReticleLogic = preload("res://scripts/hud/reticle_logic.gd")
const ENEMY_SCENE := preload("res://scenes/enemy.tscn")

var _shot := ""
var _out := ""
var _world: Node
var _player: RigidBody3D
var _hud: Node
var _weapons: Node
var _bat: Node
var _foe: Node3D = null
var _t := 0                  # 物理帧
var _last_pf := -1
var _mark := -1              # 条件成立的那一帧
var _settle := -1             # 条件成立、开始稳帧的那一帧
var _killed := false
const SETTLE := 4                 # 条件成立后稳几帧再按快门


func _init() -> void:
	# 不抢键盘焦点(否则会吃掉用户正在敲的字)
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_NO_FOCUS, true)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shot="):
			_shot = a.substr(7)
		elif a.begins_with("--out="):
			_out = a.substr(6)


func _fail(msg: String) -> void:
	printerr("SHOT FAIL: %s" % msg)
	quit(1)


func _spawn_world() -> void:
	var gs: Node = root.get_node_or_null("GameSession")
	gs.set("spawn_space", true)          # 和主菜单"轨道出击"同一个入口
	gs.set("spawn_ring", true)
	gs.set("spawn_alt_km", 0.0)
	_world = (load("res://scenes/flight_test.tscn") as PackedScene).instantiate()
	root.add_child(_world)
	_player = _world.get_node("Player")
	_hud = _world.get_node("HUD")
	_weapons = _player.get_node("Weapons")
	_bat = EnemyMissiles.ensure(self)
	_weapons.connect("target_killed", func(_n: Node) -> void: _killed = true)
	match _shot:
		"locked", "missile", "kill":
			_spawn_foe(true, 2500.0)
		"flash", "green":
			_spawn_foe(false, 700.0)


## 在玩家前方(迎头,带 250m/s 接近速度)/ 后方(咬尾,速度和玩家相同)摆一架敌机
func _spawn_foe(front: bool, dist: float) -> void:
	_foe = ENEMY_SCENE.instantiate()
	root.add_child(_foe)
	var mb: Basis = _player.model.state.basis
	var m0: Vector3 = _player.get_master_position()
	var v: Vector3 = _player.model.state.velocity
	var up: Vector3 = mb.y if absf(mb.y.dot(mb.z)) < 0.98 else Vector3.RIGHT
	if front:
		_foe.spawn_at(m0 + mb.z * dist, Basis.looking_at(mb.z, up), v - mb.z * 250.0)
	else:
		_foe.spawn_at(m0 - mb.z * dist, Basis.looking_at(-mb.z, up), v)


func _state() -> int:
	return int(_hud.call("reticle_state"))


func _target() -> Node3D:
	return _weapons.call("get_target")


func _lock_phase() -> int:
	return int((_weapons.call("get_state") as Dictionary).get("lock_phase", 0))


func _process(_delta: float) -> bool:
	if _world == null:
		if _shot == "" or _out == "":
			_fail("用法:--shot=名 --out=/abs/x.png")
			return true
		_spawn_world()
		return false
	var pf := int(Engine.get_physics_frames())
	if pf == _last_pf:
		return false
	_last_pf = pf
	_t += 1
	if _t == 1:
		var rs := OS.get_environment("SHOT_RES").split("x")
		if rs.size() == 2:
			DisplayServer.window_set_size(Vector2i(int(rs[0]), int(rs[1])))
		return false
	# 无人值守:每帧松开全部 action,屏蔽真实键鼠对画面的干扰
	for a in InputMap.get_actions():
		if Input.is_action_pressed(a):
			Input.action_release(a)
	if _shot != "entry" and _shot != "respawn":
		_player.damage.heal(999.0)       # 站着不动挨打:回血,让镜头撑到条件成立
	if _t > 3600:
		_fail("60 秒内条件没成立(圆环状态 %d)" % _state())
		return true

	# get_image() 取到的是上一帧的画面:条件刚成立就按快门,图会比状态慢一帧(锁定刚完成那一帧图上还是橙色)。
	# 所以条件成立后先记下帧号、稳 SETTLE 帧,按快门时再核对一次状态;不符(瞬态过去了)就继续等下一次
	var go := false
	var cond := false
	var want := -1                  # 按快门时圆环必须处于的状态;-1 = 不要求
	match _shot:
		"entry":
			cond = _t >= 150
		"wave":
			var tg := _target()
			cond = tg != null and tg.global_position.distance_to(_player.global_position) < 2500.0 and _state() == int(ReticleLogic.State.LOCKING)
			want = int(ReticleLogic.State.LOCKING)
		"locked":
			cond = _lock_phase() == 2
			want = int(ReticleLogic.State.LOCKED)
		"arrow":
			if _t == 240:
				# 机头转开 180°(速度不变 —— 太空里转机头不改航向):所有敌机都到了身后
				var b: Basis = _player.model.state.basis
				_player.model.state.basis = Basis(-b.x, b.y, -b.z)
			cond = _t >= 360                 # 等相机跟着转稳(追尾相机是插值跟随,要 1 秒多才回到机尾)
		"flash":
			cond = _state() == int(ReticleLogic.State.FLASH) and _t > 30
			want = int(ReticleLogic.State.FLASH)
		"missile":
			if _mark < 0 and _lock_phase() == 2 and _t > 40:
				_fire()
				_mark = _t
			cond = _mark > 0 and _t >= _mark + 45
			want = int(ReticleLogic.State.LOCKED)
		"kill":
			if _killed and _mark < 0:
				_mark = _t
			elif _mark < 0 and _t % 90 == 0 and _lock_phase() == 2 and int((_weapons.call("get_state") as Dictionary).get("missiles", 0)) > 0:
				_fire()
			cond = _mark > 0 and _t >= _mark + 9
		"green":
			if _mark < 0 and _bat.call("nearest_inbound_distance", _player.global_position) <= 900.0:
				Input.action_press("flare")
				_mark = _t
			cond = _mark > 0 and _t >= _mark + 12 and _state() == int(ReticleLogic.State.MISS)
			want = int(ReticleLogic.State.MISS)
		_:
			_fail("不认识的镜头: %s" % _shot)
			return true
	if cond and _settle < 0:
		_settle = _t
	elif not cond:
		_settle = -1
	go = _settle > 0 and _t >= _settle + SETTLE and (want < 0 or _state() == want)
	if not go:
		return false
	_snap()
	return true


func _fire() -> void:
	_weapons.call("_fire_missile", _player, _player.model.state.basis * Vector3(0, 0, 1))


func _snap() -> void:
	var img: Image = root.get_texture().get_image()
	if img == null:
		_fail("视口取不到图像")
		return
	var err := img.save_png(_out)
	if err != OK:
		_fail("存盘失败(%d) -> %s" % [err, _out])
		return
	var tg := _target()
	var tdesc := "无"
	if tg != null:
		var to: Vector3 = tg.global_position - _player.global_position
		tdesc = "距离 %.0fm 偏离机头 %.0f°" % [to.length(), rad_to_deg((_player.global_basis * Vector3(0, 0, 1)).normalized().angle_to(to.normalized()))]
	var snap: Dictionary = _player.get_snapshot()
	print("SHOT: OK %s  %dx%d  第 %d 物理帧(%.1fs)" % [_out, img.get_width(), img.get_height(), _t, float(_t) / 60.0])
	print("SHOT: 圆环状态 %d (0 蓝 · 1 橙锁定中 · 2 红已锁定 · 3 红闪被锁定 · 4 绿脱靶) | 我方目标: %s, 锁定进度 %.2f | 敌机在锁定我 %d 架, 来袭导弹 %d 枚, 脱靶距今 %.2fs" % [
		_state(), tdesc, float((_weapons.call("get_state") as Dictionary).get("lock_progress", 0.0)),
		get_nodes_in_group("enemies").filter(func(e: Node) -> bool: return is_instance_valid(e) and e.get("lock") != null and float(e.get("lock").progress) > 0.0).size(),
		int(_bat.call("inbound_count")), float(_bat.call("time_since_miss"))])
	print("SHOT: 机动速度 %.0fm/s 轨道速度 %.0fm/s 高度 %.0fkm hp %.0f" % [float(snap.get("maneuver_speed_ms", 0.0)), float(snap.get("orbital_speed_ms", 0.0)),
		float(snap.get("altitude_m", 0.0)) / 1000.0, float(_player.damage.hp)])
	quit(0)
