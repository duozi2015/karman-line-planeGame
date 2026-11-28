# res://tests/test_score.gd
## T9 评分纯逻辑测试。

extends RefCounted

const Harness = preload("res://tests/test_harness.gd")


func test_kill_counters() -> void:
	var s = Score.new()
	s.register_kill(true)
	s.register_kill(true)
	s.register_kill(false)
	Harness.assert_eq(s.kills, 3, "总击杀 3")
	Harness.assert_eq(s.gun_kills, 2, "机炮杀 2")


func test_grade_thresholds() -> void:
	var s = Score.new()
	Harness.assert_eq(s.grade(), "—", "零杀无级")
	for i in 2:
		s.register_kill(false)
	Harness.assert_eq(s.grade(), "B", "两杀 B")
	s.register_kill(false)
	s.register_kill(false)
	Harness.assert_eq(s.grade(), "A", "四杀 A")
	s.register_kill(true)
	s.register_kill(true)
	s.register_kill(true)
	Harness.assert_eq(s.grade(), "S", "六杀+机炮杀 S")


func test_banner_format() -> void:
	var s = Score.new()
	s.register_kill(false)
	Harness.assert_true(s.banner().contains("1 KILLS"), "banner 含击杀数")
	Harness.assert_true(s.banner().contains("GRADE C"), "banner 含评级")
