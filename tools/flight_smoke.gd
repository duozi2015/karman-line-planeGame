# res://tools/flight_smoke.gd
## 飞行冒烟(集成级,无头):加载 flight_test 场景,脚本输入跑两段 ——
##   第一段 600 物理帧:拉起 / 横滚压坡 + 拉杆右转 / 推杆俯冲 + 油门 / 机炮 / 加力,验证位置健康、不连环重生、加力接进了飞控
##   第二段:推杆俯冲(航迹到 −45° 松杆)直到撞地 —— 撞地必须是坠毁(带原因 "terrain"),2 秒后在出生点满血重生
##     (以前护栏查的是场景根节点的位置,只在海拔 182m 以下才触发,而且触发后是悄悄传送回去)
## 运行:bash tools/run_flight_smoke.sh

extends SceneTree

const DURATION_FRAMES := 600
const CRASH_TIMEOUT := 4200

## 一律按物理帧计数:无头模式下渲染帧不受垂直同步限制,比物理帧快好几倍(按渲染帧数等 20s,物理时间才 4s 左右)
var _f := 0
var _pf := -1
var _player: RigidBody3D
var _min_y := INF
var _dead_frames := 0
var _crash_cause := ""
var _died_at := -1
var _alive_frames := 0
var _y120 := 0.0
var _hx240 := 0.0
var _shown_while_dead := false
var _explosion_seen := false
var _cam_kick_seen := false
var _boom_audio_seen := false
var _loaded := false


## 把会打玩家的东西全部清场:敌机(现在真的会咬尾发射导弹)、靶机、波次、已经在飞的敌机导弹,并回满血。
## 俯冲的这几秒里要是被导弹打下来,死因就不是 terrain 了(2026-12-20 威胁链路修通之后出的)。
func _clear_threats() -> void:
	for g in ["wave_director", "enemies", "enemy_missiles"]:
		for n in get_nodes_in_group(g):
			n.free()
	_player.damage.heal(999.0)


func _process(_delta: float) -> bool:
	if not _loaded:
		_loaded = true
		var scn: PackedScene = load("res://scenes/flight_test.tscn")
		if scn == null:
			printerr("SMOKE FAIL: flight_test.tscn 加载失败")
			quit(1)
			return true
		var world: Node = scn.instantiate()
		root.add_child(world)
		_player = world.get_node("Player")
		_player.connect("crashed", func(cause: String) -> void: _crash_cause = cause)
		return false
	if _player == null:
		return false
	var pf := int(Engine.get_physics_frames())
	if pf == _pf:
		return false                       # 同一个物理帧里被叫了好几次,只处理第一次
	_pf = pf
	_f += 1

	var p := _player.global_position
	if not is_finite(p.x + p.y + p.z):
		printerr("SMOKE FAIL: 位置出现 NaN/Inf @ 物理帧 %d" % _f)
		quit(1)
		return true
	_min_y = minf(_min_y, p.y)
	if _player.is_dead():
		_dead_frames += 1
		_shown_while_dead = _shown_while_dead or _player.visible
		if not _explosion_seen:
			for n in root.find_children("*", "GPUParticles3D", true, false):
				if (n as GPUParticles3D).emitting:
					_explosion_seen = true
		if not _cam_kick_seen:
			# 爆炸的镜头震动:相机要在 "cam" 分组里(以前分组是空的,震动调用全部落空),而且真的被踢到
			for c in root.get_tree().get_nodes_in_group("cam"):
				if c is Camera3D and float(c.get("_kick")) > 0.0:
					_cam_kick_seen = true
		if not _boom_audio_seen:
			# 爆炸音:一次性播放器在放、音量听得见(不是留在建它时的 -60dB 上)
			for s in root.get_tree().get_nodes_in_group("engine_sfx"):
				var ap = s.get("_boom")
				if ap != null and (ap as AudioStreamPlayer).playing and (ap as AudioStreamPlayer).volume_db > -20.0:
					_boom_audio_seen = true

	if _f <= DURATION_FRAMES:
		# 输入脚本(物理帧):0-120 拉起 · 121-144 D 横滚压坡 + 145-240 拉杆右转 · 240-360 推杆俯冲+油门加满 ·
		# 360-400 松杆 · 400 切目标 · 410-500 机炮扫射 · 500+ 松键加力巡航
		if _f == 120:
			# 端到端方向契约之一:pitch_up(= S 键)按住 2s 必须是抬头爬升
			_y120 = p.y
			if _y120 - 2000.0 < 80.0:
				printerr("SMOKE FAIL: pitch_up(S 键)按住 2s 应抬头爬升(高度 2000 → %.0f)" % _y120)
				quit(1)
				return true
		if _f == 145:
			# 端到端方向契约之二:D(横滚)按 0.4s 必须压出明显的右坡度。
			# 右 = 前 × 上:机头朝 +Z、+Y 朝上时右翼在 −X,所以"机背朝右"是机背的 x 分量为负
			var ux: float = (_player.model.state.basis as Basis).y.x
			if ux > -0.6:
				printerr("SMOKE FAIL: D 键(横滚)按 0.4s 应压到右坡度(机背 x 分量 %.2f,应 < -0.6)" % ux)
				quit(1)
				return true
		if _f == 240:
			# 压坡 + 拉杆 1.6s:航向必须向右(右是 −X,所以机头 x 分量为负)
			var hx: float = (_player.model.state.basis as Basis).z.x
			if hx > -0.35:
				printerr("SMOKE FAIL: 压坡度 + 拉杆(S 键)1.6s 应明显右转(机头 x 分量 %.2f,应 < -0.35)" % hx)
				quit(1)
				return true
			_hx240 = hx
		if _f <= 120:
			Input.action_press("pitch_up")
		elif _f <= 144:
			Input.action_release("pitch_up")
			Input.action_press("roll_right")
		elif _f <= 240:
			Input.action_release("roll_right")
			Input.action_press("pitch_up")
		elif _f <= 360:
			Input.action_release("roll_right")
			Input.action_press("throttle_up")
			Input.action_press("pitch_down")
		elif _f == 400:
			for a in ["throttle_up", "pitch_down"]:
				Input.action_release(a)
			Input.action_press("target_next")
		elif _f == 401:
			Input.action_release("target_next")
		elif _f <= 500:
			Input.action_press("gun")
		else:
			Input.action_release("gun")
			Input.action_press("afterburner")   # 巡航段:加力链路覆盖
		if _f == DURATION_FRAMES:
			for a in ["pitch_up", "roll_right", "throttle_up", "pitch_down", "gun"]:
				Input.action_release(a)
			var hp: float = float(_player.get_snapshot().get("player_hp", -1.0))
			var snap: Dictionary = _player.get_snapshot()
			print("SMOKE: 方向契约:S 键 2s 高度 2000 → %.0f(抬头爬升)· D 键压坡 + S 键拉杆 1.6s 后机头 x 分量 %.2f,负 = 朝右转)" % [_y120, _hx240])
			print("SMOKE: pos=(%.0f, %.0f, %.0f)  min_y=%.1f  dead_frames=%d  hp=%.0f  afb=%s  y_end=%.0f  speed=%.0f  bank=%.0f°  ab_fuel=%.2f"
					% [p.x, p.y, p.z, _min_y, _dead_frames, hp, str(snap.get("afterburner", false)), p.y,
					float(snap.get("speed_ms", 0.0)), float(snap.get("bank_deg", 0.0)), float(snap.get("ab_fuel", -1.0))])
			if not bool(snap.get("afterburner", false)):
				printerr("SMOKE FAIL: 加力输入未接入飞控")
				quit(1)
				return true
			if _dead_frames > 120:   # 死亡超过 2 秒 = 重生护栏失效
				printerr("SMOKE FAIL: 重生护栏疑似失效(dead_frames=%d)" % _dead_frames)
				quit(1)
				return true
			Input.action_release("afterburner")
			_clear_threats()                     # 第二段只测"撞地 → 爆炸 → 重生"
			Input.action_press("pitch_down")     # —— 第二段:推杆俯冲到撞地
			Input.action_press("throttle_down")
		return false

	if _died_at < 0:
		# 一直满推杆是个外侧筋斗(俯冲、改平、再拉起),撞不到地:航迹压到 −45° 就松杆,
		# 之后靠"手放开保持航迹"一路扎下去
		var v: Vector3 = _player.model.state.velocity
		if v.length() > 1.0 and v.y / v.length() < -0.707:
			for a in ["pitch_down", "throttle_down"]:
				Input.action_release(a)
		if _player.is_dead():
			_died_at = _f
			for a in ["pitch_down", "throttle_down"]:
				Input.action_release(a)
		elif _f > DURATION_FRAMES + CRASH_TIMEOUT:
			printerr("SMOKE FAIL: 俯冲 %d 物理帧都没有撞地(高度 %.0fm)" % [CRASH_TIMEOUT, p.y])
			quit(1)
			return true
		return false
	if _player.is_dead():
		if _f - _died_at > 130:
			printerr("SMOKE FAIL: 坠毁后 %d 物理帧还没重生" % (_f - _died_at))
			quit(1)
			return true
		return false
	_alive_frames += 1
	if _alive_frames < 3:
		return false     # 重生那一步走的是死亡分支(传送 + 回血后直接 return),快照下一步才刷新
	var waited: int = _f - _died_at - _alive_frames
	var hp: float = float(_player.get_snapshot().get("player_hp", -1.0))
	var ok := true
	if _crash_cause != "terrain":
		printerr("SMOKE FAIL: 撞地的原因应是 terrain(实际 '%s')" % _crash_cause)
		ok = false
	if p.y < 1990.0 or p.y > 2010.0:
		printerr("SMOKE FAIL: 重生高度应约 2000m(实际 %.0f)" % p.y)
		ok = false
	if hp < 100.0:
		printerr("SMOKE FAIL: 重生后 3 个物理帧内应满血(实际 %.0f)" % hp)
		ok = false
	if _shown_while_dead:
		printerr("SMOKE FAIL: 死亡期间机体不该还显示在画面上")
		ok = false
	if not _explosion_seen:
		printerr("SMOKE FAIL: 坠毁时没有生成爆炸粒子")
		ok = false
	if not _cam_kick_seen:
		printerr("SMOKE FAIL: 坠毁的爆炸没有踢到相机(相机不在 cam 分组,或 kick 没生效)")
		ok = false
	if not _boom_audio_seen:
		printerr("SMOKE FAIL: 坠毁时没有播放爆炸音(或音量听不见)")
		ok = false
	if not _player.visible:
		printerr("SMOKE FAIL: 重生后机体没有重新显示")
		ok = false
	print("SMOKE: 撞地 → crashed(cause=%s),%d 物理帧后重生在高度 %.0fm、hp %.0f" % [_crash_cause, waited, p.y, hp])
	if not ok:
		quit(1)
		return true
	print("SMOKE: PASS")
	quit(0)
	return true
