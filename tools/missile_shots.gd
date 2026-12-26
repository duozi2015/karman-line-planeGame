# res://tools/missile_shots.gd
## 导弹分型的 HUD 截图(带窗口、真实场景):左下角弹种面板在五种导弹下的样子,以及 ATM-02N 在途时的
## "保持锁定 / 引导已丢失"提示。按条件抓图,不用猜帧数。
## 运行:bash tools/run_missile_shots.sh --shot=名 --out=/abs/x.png
##   msl       当前战场的某个弹种(--type=ATM-01N / ATM-01P / ATM-02N / SPA-01N / SPA-01P;--space 时才有 SPA 系列)
##   guiding   大气层:ATM-02N 发射后、机头还对着靶机 —— 面板提示 GUIDING,无线电 FOX 1 - HOLD LOCK
##   lost      大气层:ATM-02N 发射后机头转开 —— 面板红字 GUIDANCE LOST,无线电 GUIDANCE LOST

extends SceneTree

const EnemyMissiles = preload("res://scripts/enemy/enemy_missiles.gd")
const DRONE_SCENE := preload("res://scenes/target_drone.tscn")

var _shot := ""
var _type := ""
var _space := false
var _out := ""
var _world: Node
var _player: RigidBody3D
var _hud: Node
var _weapons: Node
var _drone: RigidBody3D
var _drone_off := Vector3.ZERO
var _t := 0
var _last_pf := -1
var _mark := -1
var _fired := false
var _lost := false
const SETTLE := 6


func _init() -> void:
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_NO_FOCUS, true)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shot="):
			_shot = a.substr(7)
		elif a.begins_with("--type="):
			_type = a.substr(7)
		elif a == "--space":
			_space = true
		elif a.begins_with("--out="):
			_out = a.substr(6)


func _fail(msg: String) -> void:
	printerr("SHOT FAIL: %s" % msg)
	quit(1)


func _spawn_world() -> void:
	var gs: Node = root.get_node_or_null("GameSession")
	gs.set("spawn_space", _space)
	gs.set("spawn_ring", _space)
	gs.set("spawn_alt_km", 0.0)
	_world = (load("res://scenes/flight_test.tscn") as PackedScene).instantiate()
	root.add_child(_world)
	_world.get_node_or_null("WaveDirector").set("_running", true)   # 不要波次:这里的局面是自己摆的
	_player = _world.get_node("Player")
	_hud = _world.get_node("HUD")
	_weapons = _player.get_node("Weapons")
	EnemyMissiles.ensure(self)


## 摆一架跟着玩家飞的靶机(相对速度 0),在机头前方 dist 米
func _spawn_drone(dist: float) -> void:
	_drone_off = (_player.model.state.basis * Vector3(0, 0, 1)) * dist
	_drone = DRONE_SCENE.instantiate()
	root.add_child(_drone)
	_drone.global_position = _player.global_position + _drone_off


func _aim_at_drone() -> void:
	var to: Vector3 = _drone.global_position - _player.global_position
	var fwd: Vector3 = to.normalized()
	var up: Vector3 = Vector3.UP - fwd * fwd.dot(Vector3.UP)
	_player.model.state.basis = Basis(up.normalized().cross(fwd), up.normalized(), fwd)


func _state() -> Dictionary:
	return _weapons.call("get_state")


func _radio() -> String:
	var lb: Label = _hud.get("_radio_lb")
	return lb.text if lb != null else ""


## 按 P 换到 want(按输入走真实的切换逻辑,不是直接改字段)
func _select(want: String) -> void:
	var ws = _weapons.get("ws")
	for i in 8:
		if str(ws.current) == want:
			return
		ws.cycle_missile()


func _process(_delta: float) -> bool:
	if _world == null:
		if _shot == "" or _out == "":
			_fail("用法:--shot=msl|guiding|lost [--type=名] [--space] --out=/abs/x.png")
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
	for a in InputMap.get_actions():
		if Input.is_action_pressed(a):
			Input.action_release(a)
	_player.damage.heal(999.0)
	if _t > 3600:
		_fail("60 秒内条件没成立(弹种 %s)" % str(_state().get("missile")))
		return true

	var go := false
	match _shot:
		"msl":
			if _t == 90:
				_select(_type)
			go = _t == 90 + SETTLE + 6 and str(_state().get("missile")) == _type
		"guiding", "lost":
			if _t == 30:
				_spawn_drone(3000.0)
			if not is_instance_valid(_drone):
				return false
			_drone.global_position = _player.global_position + _drone_off
			var away: bool = _shot == "lost" and _fired and _t >= _mark + 15
			if away:
				var b: Basis = _player.model.state.basis
				_player.model.state.basis = b * Basis(Vector3.UP, -PI * 0.5)
			else:
				_aim_at_drone()
			var st := _state()
			if not _fired:
				if _t == 60:
					_select("ATM-02N")
				if _t > 70 and int(st.get("lock_phase", 0)) == 2 and str(st.get("missile")) == "ATM-02N":
					_weapons.call("_fire_missile", _player, _player.model.state.basis * Vector3(0, 0, 1))
					_fired = true
					_mark = _t
			else:
				var flying: Array = st.get("msl_inflight", [])
				if _shot == "lost":
					go = _t == _mark + 15 + 75 and not flying.is_empty() and bool(flying[0].get("lost", false)) \
							and _radio().contains("GUIDANCE LOST")
				else:
					go = _t == _mark + 25 and not flying.is_empty() and not bool(flying[0].get("lost", false)) \
							and _radio().contains("HOLD LOCK")
		_:
			_fail("不认识的镜头: %s" % _shot)
			return true
	if not go:
		return false
	_snap()
	return true


func _snap() -> void:
	var img: Image = root.get_texture().get_image()
	if img == null:
		_fail("视口取不到图像")
		return
	var err := img.save_png(_out)
	if err != OK:
		_fail("存盘失败(%d) -> %s" % [err, _out])
		return
	var st := _state()
	var rows := ""
	for r in st.get("missile_rows", []):
		rows += "%s%s×%d " % ["*" if bool(r["current"]) else "", str(r["name"]), int(r["ammo"])]
	print("SHOT: OK %s  %dx%d  第 %d 物理帧 | 当前弹种 %s,本战场共 %d 枚 | 面板各行(*=当前): %s| 在途 %s | 无线电:%s" % [
		_out, img.get_width(), img.get_height(), _t, str(st.get("missile")), int(st.get("missiles", 0)), rows,
		str(st.get("msl_inflight", [])), _radio()])
	quit(0)
