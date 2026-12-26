# res://tests/test_input_contract.gd
## 操纵方向契约 —— 键位 → action 这一半,直接读 project.godot 的 InputMap(不经过控制器兜底表)。
## S 拉杆抬头 · W 推杆俯冲 · D / A 向右 / 左横滚(杆往后拉 = 抬头,参照皇牌空战 7 默认;转弯 = 压坡度 + 拉杆)。
## action → 模型那一半在 test_maneuver.gd;真机走一遍控制器在 tools/flight_smoke.gd。

extends RefCounted
const Harness = preload("res://tests/test_harness.gd")


func _physical_key(action: String) -> Key:
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey:
			return (ev as InputEventKey).physical_keycode
	return KEY_NONE


func test_flight_keys_match_the_documented_scheme() -> void:
	Harness.assert_eq(_physical_key("pitch_up"), KEY_S, "S = 拉杆抬头")
	Harness.assert_eq(_physical_key("pitch_down"), KEY_W, "W = 推杆俯冲")
	Harness.assert_eq(_physical_key("roll_right"), KEY_D, "D = 向右横滚")
	Harness.assert_eq(_physical_key("roll_left"), KEY_A, "A = 向左横滚")
	Harness.assert_eq(_physical_key("brake"), KEY_X, "X = 减速板")
	Harness.assert_eq(_physical_key("yaw_left"), KEY_Q, "Q = 左偏航(太空里转头用)")
	Harness.assert_eq(_physical_key("yaw_right"), KEY_E, "E = 右偏航")
	Harness.assert_eq(_physical_key("afterburner"), KEY_SPACE, "空格 = 加力")
	Harness.assert_eq(_physical_key("missile_next"), KEY_P, "P = 切换导弹弹种(用户 2026-12-26 指定)")


## 横滚必须走 roll 通道(角速度指令),不能走"自动压坡度"的 turn 通道 —— 用户 2026-12-20 明确要 A/D 横滚
func test_roll_actions_are_not_remapped_to_auto_turn() -> void:
	for action in ["roll_left", "roll_right"]:
		var names: Array[String] = []
		for ev in InputMap.action_get_events(action):
			if ev is InputEventKey:
				names.append(OS.get_keycode_string((ev as InputEventKey).physical_keycode))
		Harness.assert_true(names.size() == 1, "%s 只绑一个键盘键(实际 %s)" % [action, str(names)])
	Harness.assert_true(not InputMap.has_action("manual_roll_right"), "不再有单独的手动横滚键(Q/E 已撤)")


func test_gamepad_stick_back_is_pull_up() -> void:
	# 手柄左摇杆 Y 轴:+1 = 摇杆往后(下)拉。往后拉必须对应抬头(和键盘 S 同一个 action)
	var back_action := ""
	for action in ["pitch_up", "pitch_down"]:
		for ev in InputMap.action_get_events(action):
			if ev is InputEventJoypadMotion and (ev as InputEventJoypadMotion).axis == JOY_AXIS_LEFT_Y:
				if (ev as InputEventJoypadMotion).axis_value > 0.0:
					back_action = action
	Harness.assert_eq(back_action, "pitch_up", "摇杆往后拉 = 拉杆抬头")
