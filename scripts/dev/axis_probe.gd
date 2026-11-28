# res://scripts/dev/axis_probe.gd
## T3 轴探测场景:验证手柄/航模遥控器枚举、轴/按钮原始值、action 映射、震动。
## 手测清单见 tools/INPUT_NOTES.md(Joy-Con 合并、FS-i6 转接待验证)。
## 运行:godot --path . scenes/axis_probe.tscn 或编辑器里直接跑本场景。

extends Control

const ACTIONS := ["pitch_up", "pitch_down", "roll_left", "roll_right", "yaw_left", "yaw_right",
		"throttle_up", "throttle_down", "afterburner", "gun", "missile", "flare",
		"target_next", "view_toggle", "pause", "reset_flight"]
const AXIS_NAMES := ["LX", "LY", "RX", "RY", "LT", "RT"]
const BUTTON_NAMES := ["A", "B", "X", "Y", "Back", "Guide", "Start", "L3", "R3",
		"LB", "RB", "D-Up", "D-Down", "D-Left", "D-Right"]

var _out: RichTextLabel


func _ready() -> void:
	_out = RichTextLabel.new()
	_out.set_anchors_preset(Control.PRESET_FULL_RECT)
	_out.add_theme_font_size_override("normal_font_size", 14)
	add_child(_out)


func _process(_delta: float) -> void:
	if Input.is_action_just_pressed("pause"):
		get_tree().quit()
	# 震动测试:键盘 V 或任意手柄 A
	if Input.is_key_pressed(KEY_V):
		for pad in Input.get_connected_joypads():
			Input.start_joy_vibration(pad, 0.3, 0.8, 0.4)

	var lines: Array[String] = []
	lines.append("[b]KÁRMÁN LINE · 轴探测[/b] — V/手柄A=震动测试 · Esc=退出")
	var pads := Input.get_connected_joypads()
	if pads.is_empty():
		lines.append("[color=#ffb547]未检测到手柄 — 键鼠方案可直接用[/color]")
	for pad in pads:
		var ax := []
		for a in 6:
			ax.append("%s%+.2f" % [AXIS_NAMES[a], Input.get_joy_axis(pad, a)])
		var btn := []
		for b in mini(BUTTON_NAMES.size(), 16):
			if Input.is_joy_button_pressed(pad, b):
				btn.append(BUTTON_NAMES[b])
		lines.append("pad %d [color=#9fd8ff]%s[/color]  轴: %s  按下: %s"
				% [pad, Input.get_joy_name(pad), " ".join(ax), " ".join(btn)])
	lines.append("")
	for a in ACTIONS:
		var strength := Input.get_action_strength(a)
		var mark := ""
		if strength > 0.01:
			mark = " [color=#ffb547]◀[/color]"
		lines.append("%-13s %+.2f%s" % [a, strength, mark])
	_out.text = "\n".join(lines)
