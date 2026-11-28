# res://scripts/dev/axis_probe.gd
## T3 轴探测 + 可视化轴校准(design.md §12):
##   查看设备枚举/轴/按钮/action 强度,并为遥控器(FS-i6 等)生成轴映射 profile,
##   写入 user://axis_map.json,飞行时经 AxisMap 生效。
## 校准:P=pitch · R=roll · Y=yaw · T=油门 —— 按下后 60 帧内把对应杆动满全程,
##       自动抓取变化最大的轴+量程;F=翻转上一个绑定极性 · D=删除 profile 回内置
## 震动:V=测试 · 退出:Esc。手测清单见 tools/INPUT_NOTES.md。

extends Control

const ACTIONS := ["pitch_up", "pitch_down", "roll_left", "roll_right", "yaw_left", "yaw_right",
		"throttle_up", "throttle_down", "afterburner", "gun", "missile", "flare",
		"target_next", "view_toggle", "pause", "reset_flight"]
const AXIS_NAMES := ["0 LX", "1 LY", "2 RX", "3 RY", "4 LT", "5 RT", "6", "7", "8", "9", "10", "11"]
const BUTTON_NAMES := ["A", "B", "X", "Y", "Back", "Guide", "Start", "L3", "R3",
		"LB", "RB", "D-Up", "D-Down", "D-Left", "D-Right"]
const CAL_KEYS := {"pitch": KEY_P, "roll": KEY_R, "yaw": KEY_Y, "throttle": KEY_T}
const POS_NEG := {
	"pitch": ["pitch_up", "pitch_down"],
	"roll": ["roll_right", "roll_left"],
	"yaw": ["yaw_right", "yaw_left"],
}

var _out: RichTextLabel
var _cal_key := ""
var _cal_left := 0
var _cal_min: Array[float] = []
var _cal_max: Array[float] = []
var _last_pair := ""


func _ready() -> void:
	_out = RichTextLabel.new()
	_out.set_anchors_preset(Control.PRESET_FULL_RECT)
	_out.add_theme_font_size_override("normal_font_size", 13)
	add_child(_out)
	for i in 12:
		_cal_min.append(INF)
		_cal_max.append(-INF)


func _input(event: InputEvent) -> void:
	# "刚按下"语义走事件回调(Input 没有静态 is_key_just_pressed)
	if event is InputEventKey and event.pressed and not event.is_echo():
		match event.physical_keycode:
			KEY_P:
				_start_calibration("pitch")
			KEY_R:
				_start_calibration("roll")
			KEY_Y:
				_start_calibration("yaw")
			KEY_T:
				_start_calibration("throttle")
			KEY_F:
				_flip_last()
			KEY_D:
				_delete_profile()


func _start_calibration(pair: String) -> void:
	_cal_key = pair
	_cal_left = 60
	for i in 12:
		_cal_min[i] = INF
		_cal_max[i] = -INF


func _delete_profile() -> void:
	if FileAccess.file_exists(AxisMap.PROFILE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(AxisMap.PROFILE_PATH))
	_last_pair = ""


func _process(_delta: float) -> void:
	if Input.is_action_just_pressed("pause"):
		get_tree().quit()
		return
	if Input.is_key_pressed(KEY_V):
		for pad in Input.get_connected_joypads():
			Input.start_joy_vibration(pad, 0.3, 0.8, 0.4)
	if _cal_key != "" and _cal_left > 0:
		for a in 12:
			var v := Input.get_joy_axis(_active_pad(), a) if Input.get_connected_joypads().size() > 0 else 0.0
			_cal_min[a] = minf(_cal_min[a], v)
			_cal_max[a] = maxf(_cal_max[a], v)
		_cal_left -= 1
		if _cal_left == 0:
			_finish_calibration()
	_out.text = "\n".join(_build_lines())


func _active_pad() -> int:
	var pads := Input.get_connected_joypads()
	return pads[0] if pads.size() > 0 else -1


func _finish_calibration() -> void:
	var best := -1
	var best_range := 0.0
	for a in 12:
		var r: float = _cal_max[a] - _cal_min[a]
		if r > best_range:
			best_range = r
			best = a
	if best < 0 or best_range < 0.3:
		push_warning("校准失败:60 帧内轴变化太小(%.2f)——确认动了正确的杆" % best_range)
		_cal_key = ""
		return
	var prof := AxisMap._load_override()
	if prof.is_empty():
		prof = {"match": AxisMap.BUILTIN_FSI6["match"],
				"pairs": AxisMap.BUILTIN_FSI6["pairs"].duplicate(true)}
	# 把正在校准的设备名加进 match,保证 profile 一定命中它(修 match 盲区)
	var pads := Input.get_connected_joypads()
	if pads.size() > 0:
		var dev := Input.get_joy_name(pads[0]).to_lower()
		if dev != "" and not prof["match"].has(dev):
			prof["match"] = prof["match"].duplicate()
			prof["match"].append(dev)
	if _cal_key == "throttle":
		prof["pairs"]["throttle"] = {"axis": best, "absolute": true,
				"low": _cal_min[best], "high": _cal_max[best]}
	else:
		prof["pairs"][_cal_key] = {"axis": best, "pos": POS_NEG[_cal_key][0],
				"neg": POS_NEG[_cal_key][1], "deadzone": 0.04}
	var f := FileAccess.open(AxisMap.PROFILE_PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify(prof, "  "))
	_last_pair = _cal_key
	_cal_key = ""


func _flip_last() -> void:
	var prof := AxisMap._load_override()
	if prof.is_empty() or not prof["pairs"].has(_last_pair):
		return
	var p: Dictionary = prof["pairs"][_last_pair]
	if p.get("absolute", false):
		var lo: float = p["low"]
		p["low"] = p["high"]
		p["high"] = lo
	else:
		p["polarity"] = -float(p.get("polarity", 1.0))
	var f := FileAccess.open(AxisMap.PROFILE_PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify(prof, "  "))


func _build_lines() -> Array[String]:
	var lines: Array[String] = []
	lines.append("[b]KÁRMÁN LINE · 轴探测 + 校准[/b] — P/R/Y/T=校准四通道 · F=翻转极性 · D=删 profile · V=震动 · Esc=退出")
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
	var binding: Variant = AxisMap.active_binding()
	if binding == null:
		lines.append("[color=#66ffbf]无遥控 profile 命中 — 走标准 InputMap(手柄/键鼠)[/color]")
	else:
		var prof: Dictionary = binding["profile"]
		var c := AxisMap.axis_contributions(prof, binding["raw"])
		lines.append("[color=#ffcf8a]profile 命中:[/color] %s(来自 %s)" %
				[prof.get("match", ["?"]), "user://axis_map.json" if FileAccess.file_exists(AxisMap.PROFILE_PATH) else "内置"])
		for k in ["pitch", "roll", "yaw"]:
			var p: Dictionary = prof["pairs"].get(k, {})
			lines.append("  %-7s 轴%s  贡献 %+.2f%s" % [k, p.get("axis", "?"), c.get(k, 0.0),
					("  [color=#ffb547]◀ 校准中[/color]" if _cal_key == k else "")])
		var tv: Variant = AxisMap.throttle_value(prof, binding["raw"])
		if tv != null:
			lines.append("  油门(绝对) 轴%s  %.0f%%  量程[%+.2f, %+.2f]" %
					[prof["pairs"]["throttle"]["axis"], tv * 100.0,
					prof["pairs"]["throttle"]["low"], prof["pairs"]["throttle"]["high"]])
	lines.append("")
	if _cal_key != "":
		lines.append("[color=#ffcf8a]校准 %s:现在把对应杆动满全程(%d 帧后自动抓取)[/color]" % [_cal_key, _cal_left])
	elif _last_pair != "":
		lines.append("已绑定 %s(方向反了按 F 翻转)" % _last_pair)
	lines.append("")
	for a in ACTIONS:
		var strength := Input.get_action_strength(a)
		var mark := " [color=#ffb547]◀[/color]" if strength > 0.01 else ""
		lines.append("%-13s %+.2f%s" % [a, strength, mark])
	return lines
