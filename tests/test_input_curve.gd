# res://tests/test_input_curve.gd
## 输入整形纯逻辑测试(T1)。

extends RefCounted

const Harness = preload("res://tests/test_harness.gd")
const IC = preload("res://scripts/core/input_curve.gd")


func test_deadzone_zero_inside() -> void:
	Harness.assert_almost_eq(IC.apply_deadzone(0.1, 0.15), 0.0, 0.0001, "死区内应归零")


func test_deadzone_rescale_hits_one() -> void:
	Harness.assert_almost_eq(IC.apply_deadzone(1.0, 0.15), 1.0, 0.0001, "满偏映射为 1")


func test_deadzone_rescale_midpoint() -> void:
	# dz=0.15 时输入 0.575 -> (0.575-0.15)/0.85 = 0.5
	Harness.assert_almost_eq(IC.apply_deadzone(0.575, 0.15), 0.5, 0.0001, "死区外线性重缩放")


func test_deadzone_preserves_sign() -> void:
	Harness.assert_true(IC.apply_deadzone(-0.5, 0.15) < 0.0, "负输入保持符号")


func test_curve_center_finer_than_edge() -> void:
	var low := absf(IC.apply_curve(0.08)) / 0.08
	var high := absf(IC.apply_curve(0.95)) / 0.95
	Harness.assert_true(high > low, "边缘增益大于中心(中心细腻)")


func test_shape_full_range() -> void:
	Harness.assert_almost_eq(IC.shape(1.0), 1.0, 0.0001, "满偏输出 1")
	Harness.assert_almost_eq(IC.shape(0.0), 0.0, 0.0001, "中位输出 0")
	Harness.assert_almost_eq(IC.shape(-1.0), -1.0, 0.0001, "负满偏输出 -1")
	Harness.assert_true(absf(IC.shape(0.05)) < 0.05, "死区+曲线压低微小输入")
