# res://tests/test_adi.gd
## 姿态球数学测试。

extends RefCounted

const Harness = preload("res://tests/test_harness.gd")
const ADI = preload("res://scripts/core/adi.gd")   # headless 类缓存:必须 preload


func test_level_horizon() -> void:
	var l = ADI.layout(0.0, 0.0, 90.0)
	var a: Vector2 = l["line"][0]
	var b: Vector2 = l["line"][1]
	Harness.assert_almost_eq(a.y, 0.0, 0.5, "平飞地平线过球心")
	Harness.assert_true(absf(a.y - b.y) < 0.6, "地平线水平")


func test_pitch_up_moves_horizon_down() -> void:
	var l = ADI.layout(15.0, 0.0, 90.0)
	var a: Vector2 = l["line"][0]
	Harness.assert_true(a.y > 20.0, "抬头 15° 地平线下移(实际 %.1f)" % a.y)


func test_roll_rotates_line() -> void:
	var l = ADI.layout(0.0, 90.0, 90.0)
	var a: Vector2 = l["line"][0]
	var b: Vector2 = l["line"][1]
	# 90° 滚转 → 地平线竖直(两端 x 相近、y 相差 2r)
	Harness.assert_true(absf(absf(a.x - b.x)) < 6.0, "90° 滚转地平线近竖直")
	Harness.assert_almost_eq(absf(a.y - b.y), 180.0, 4.0, "竖直跨度 ≈ 直径")


func test_marks_inside_ball() -> void:
	var l = ADI.layout(0.0, 0.0, 90.0)
	for m in l["marks"]:
		Harness.assert_true(absf(m["y"]) < 90.0 * 0.92, "刻度在球内")
