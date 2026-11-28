# res://scripts/core/axis_map.gd
## 轴映射方案(design.md §12):把"设备原始轴"翻译成飞行输入。
## 键盘/标准手柄走 project.godot InputMap;遥控器类设备(FS-i6 等)走 profile:
##   - pairs:物理轴索引 + 极性 → action 对(pos/neg)
##   - throttle 可为绝对模式(油门杆不回中,轴值直接映射油门 0..1)
## profile 可被 user://axis_map.json 覆盖(轴探测场景的可视化校准写这里)。
## 方向契约与 ControlInputs 一致:pitch/roll/yaw 贡献 +1 = up/right/right。

class_name AxisMap
extends RefCounted

const PROFILE_PATH := "user://axis_map.json"

## 内置 FS-i6 profile(Mode 2 通道序,用户确认:CH1 横滚 · CH2 俯仰 · CH3 油门 · CH4 偏航):
## 假设转接器按通道序把 CH1-4 映到轴 0-3 —— 右杆 pitch/roll 用户实测正常(轴 1/0)✓;
## 左杆油门=轴2(绝对模式,不回中)、偏航=轴3。若轴序不同,轴探测场景校准一键修正。
const BUILTIN_FSI6 := {
	"match": ["flysky", "fs-i6", "fsi6", "ia6b", "i6x", "simulator"],
	"pairs": {
		"pitch": {"axis": 1, "pos": "pitch_up", "neg": "pitch_down", "deadzone": 0.04},
		"roll": {"axis": 0, "pos": "roll_right", "neg": "roll_left", "deadzone": 0.04},
		"yaw": {"axis": 3, "pos": "yaw_right", "neg": "yaw_left", "deadzone": 0.04},
		"throttle": {"axis": 2, "absolute": true, "low": -1.0, "high": 1.0},
	},
}


static func _load_override() -> Dictionary:
	if not FileAccess.file_exists(PROFILE_PATH):
		return {}
	var f := FileAccess.open(PROFILE_PATH, FileAccess.READ)
	if f == null:
		return {}
	var data: Variant = JSON.parse_string(f.get_as_text())
	return data if data is Dictionary else {}


static func profile_for_name(device_name: String) -> Dictionary:
	var lower := device_name.to_lower()
	var ov := _load_override()
	if not ov.is_empty():
		for m in ov.get("match", []):
			if lower.find(String(m).to_lower()) >= 0:
				return ov
	for m in BUILTIN_FSI6["match"]:
		if lower.find(m) >= 0:
			return BUILTIN_FSI6
	return {}


## 找到第一个命中 profile 的已连接手柄,返回 null 或
## {device: int, profile: Dictionary, raw: Array[float]}(raw 为轴 0-11 原始值)。
static func active_binding() -> Variant:
	for pad in Input.get_connected_joypads():
		var prof := profile_for_name(Input.get_joy_name(pad))
		if prof.is_empty():
			continue
		var raw: Array[float] = []
		for a in 12:
			raw.append(Input.get_joy_axis(pad, a))
		return {"device": pad, "profile": prof, "raw": raw}
	return null


## pairs(pitch/roll/yaw)贡献值:+1 = pos 方向(pitch_up/roll_right/yaw_right)。
static func axis_contributions(profile: Dictionary, raw: Array) -> Dictionary:
	var out := {}
	var pairs: Dictionary = profile.get("pairs", {})
	for key in ["pitch", "roll", "yaw"]:
		var p: Dictionary = pairs.get(key, {})
		if p.is_empty() or raw.is_empty():
			continue
		var idx := clampi(int(p.get("axis", 0)), 0, raw.size() - 1)
		var v: float = raw[idx] * float(p.get("polarity", 1.0))
		out[key] = InputCurve.shape(v, float(p.get("deadzone", 0.04)))
	return out


## 绝对油门:返回 0..1;无绝对油门定义时返回 null(调用方走增量逻辑)。
static func throttle_value(profile: Dictionary, raw: Array) -> Variant:
	var p: Dictionary = profile.get("pairs", {}).get("throttle", {})
	if p.is_empty() or raw.is_empty() or not bool(p.get("absolute", false)):
		return null
	var idx := clampi(int(p.get("axis", 0)), 0, raw.size() - 1)
	var lo: float = float(p.get("low", -1.0))
	var hi: float = float(p.get("high", 1.0))
	if hi <= lo:
		return 0.0
	return clampf((raw[idx] - lo) / (hi - lo), 0.0, 1.0)
