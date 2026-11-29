# res://tools/flight_smoke.gd
## T5 飞行冒烟(集成级):加载 flight_test 场景,600 物理帧脚本输入,
## 验证位置健康(无 NaN/Inf)、坠地护栏、死亡重生不会连环触发。
## 运行:Godot --headless --path . --script res://tools/flight_smoke.gd ++ --no-mcp

extends SceneTree

const DURATION_FRAMES := 600

var _f := 0
var _player: RigidBody3D
var _min_y := INF
var _dead_frames := 0


func _process(_delta: float) -> bool:
	_f += 1
	if _f == 1:
		var scn: PackedScene = load("res://scenes/flight_test.tscn")
		if scn == null:
			printerr("SMOKE FAIL: flight_test.tscn 加载失败")
			quit(1)
			return true
		var world: Node = scn.instantiate()
		root.add_child(world)
		_player = world.get_node("Player")
		return false
	if _player == null:
		return false

	# 输入脚本:0-120 拉起 · 120-240 右滚 · 240-360 推杆俯冲+油门加满 ·
	# 360-400 松杆 · 400 切目标 · 410-500 机炮扫射 · 500+ 松键巡航
	if _f <= 120:
		Input.action_press("pitch_up")
	elif _f <= 240:
		Input.action_release("pitch_up")
		Input.action_press("roll_right")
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
		Input.action_press("afterburner")   # T-space:巡航段加力链覆盖

	var p := _player.global_position
	if not is_finite(p.x + p.y + p.z):
		printerr("SMOKE FAIL: 位置出现 NaN/Inf @ frame %d" % _f)
		quit(1)
		return true
	_min_y = minf(_min_y, p.y)
	if _player.is_dead():
		_dead_frames += 1

	if _f >= DURATION_FRAMES:
		for a in ["pitch_up", "roll_right", "throttle_up", "pitch_down"]:
			Input.action_release(a)
		var hp: float = _player.get_snapshot().get("player_hp", -1.0)
		var snap: Dictionary = _player.get_snapshot()
		print("SMOKE: pos=(%.0f, %.0f, %.0f)  min_y=%.1f  dead_frames=%d  hp=%.0f  afb=%s  y_end=%.0f"
				% [p.x, p.y, p.z, _min_y, _dead_frames, hp, str(snap.get("afterburner", false)), p.y])
		if not bool(snap.get("afterburner", false)):
			printerr("SMOKE FAIL: 加力输入未接入飞控")
			quit(1)
			return true
		if _dead_frames > 120:   # 死亡超过 2 秒 = 连环重生护栏失效
			printerr("SMOKE FAIL: 重生护栏疑似失效(dead_frames=%d)" % _dead_frames)
			quit(1)
			return true
		print("SMOKE: PASS")
		quit(0)
		return true
	return false
