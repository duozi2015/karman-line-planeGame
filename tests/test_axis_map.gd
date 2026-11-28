# res://tests/test_axis_map.gd
## 轴映射纯逻辑测试(T3/FS-i6 profile)。

extends RefCounted

const Harness = preload("res://tests/test_harness.gd")


func test_builtin_fsi6_matches_by_name() -> void:
	var prof: Dictionary = AxisMap.profile_for_name("FlySky FS-i6 USB Simulator")
	Harness.assert_true(not prof.is_empty(), "FS-i6 名称应命中内置 profile")
	Harness.assert_eq(int(prof["pairs"]["pitch"]["axis"]), 1, "pitch=轴1(CH2,用户实测正常)")
	Harness.assert_eq(int(prof["pairs"]["roll"]["axis"]), 0, "roll=轴0(CH1)")
	Harness.assert_eq(int(prof["pairs"]["yaw"]["axis"]), 3, "yaw=轴3(CH4)")
	Harness.assert_eq(int(prof["pairs"]["throttle"]["axis"]), 2, "油门=轴2(CH3,绝对模式)")


func test_builtin_not_match_xbox() -> void:
	Harness.assert_true(AxisMap.profile_for_name("Xbox 360 Controller").is_empty(),
			"标准手柄不应命中遥控 profile(走 InputMap)")


func test_contributions_direction_contract() -> void:
	# 原始轴:roll(0)=+0.5 右滚,pitch(1)=+0.5 拉杆,yaw(3)=+0.8 右舵
	var raw: Array[float] = [0.5, 0.5, 0.0, 0.8, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
	var prof: Dictionary = AxisMap.profile_for_name("FlySky FS-i6")
	var c := AxisMap.axis_contributions(prof, raw)
	Harness.assert_true(c["pitch"] > 0.0, "右杆纵轴 +1 = pitch_up 方向")
	Harness.assert_true(c["roll"] > 0.0, "右杆横轴 +1 = roll_right 方向")
	Harness.assert_true(c["yaw"] > 0.0, "左杆横轴 +1 = yaw_right 方向")
	Harness.assert_true(absf(c["pitch"]) < 0.5, "死区+幂曲线压低中段增益")


func test_contributions_polarity_flip() -> void:
	var raw: Array[float] = [0.0, 0.0, 0.0, -0.8, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
	var prof: Dictionary = AxisMap.profile_for_name("FlySky FS-i6")
	var c := AxisMap.axis_contributions(prof, raw)
	Harness.assert_true(c["yaw"] < 0.0, "yaw 轴 -0.8 应给出 yaw_left(负贡献)")


func test_throttle_absolute() -> void:
	var prof: Dictionary = AxisMap.profile_for_name("FlySky FS-i6")
	var raw_low: Array[float] = [0, 0, -1.0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
	var raw_high: Array[float] = [0, 0, 1.0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
	var raw_mid: Array[float] = [0, 0, 0.0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
	Harness.assert_almost_eq(AxisMap.throttle_value(prof, raw_low), 0.0, 0.001, "油门杆最低=0")
	Harness.assert_almost_eq(AxisMap.throttle_value(prof, raw_high), 1.0, 0.001, "油门杆最高=1")
	Harness.assert_almost_eq(AxisMap.throttle_value(prof, raw_mid), 0.5, 0.001, "油门杆中位=0.5")


func test_no_throttle_profile_returns_null() -> void:
	var prof := {"pairs": {"pitch": {"axis": 1, "pos": "pitch_up", "neg": "pitch_down"}}}
	var raw: Array[float] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
	Harness.assert_true(AxisMap.throttle_value(prof, raw) == null, "非绝对油门 profile 返回 null")
