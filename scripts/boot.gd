# res://scripts/boot.gd
## T1 占位启动场景:验证工程配置与输入 action 加载正常(T5 接入飞行主场景后替换)。

extends Control


func _ready() -> void:
	var axes := ["pitch_up", "pitch_down", "roll_left", "roll_right", "yaw_left", "yaw_right",
			"throttle_up", "throttle_down", "afterburner", "gun", "missile", "flare",
			"target_next", "view_toggle", "pause", "reset_flight"]
	var missing: Array[String] = []
	for a in axes:
		if not InputMap.has_action(a):
			missing.append(a)
	var lbl := Label.new()
	lbl.text = "KÁRMÁN LINE · T1 scaffold OK\nactions %d/16 registered" % (axes.size() - missing.size())
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(lbl)
