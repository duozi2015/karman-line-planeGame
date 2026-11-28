# res://tests/test_radio_queue.gd
## T8 无线电队列纯逻辑测试。

extends RefCounted

const Harness = preload("res://tests/test_harness.gd")


func test_fifo_order() -> void:
	var q = RadioQueue.new()
	q.push("A")
	q.push("B")
	var t1 := q.tick(1.0)
	var t2 := q.tick(1.0)
	Harness.assert_eq(t1, "A", "先入先播")
	Harness.assert_eq(t2, "B", "次序保持")


func test_cooldown() -> void:
	var q = RadioQueue.new()
	q.push("A")
	Harness.assert_eq(q.tick(0.1), "", "冷却期内静默")
	Harness.assert_eq(q.tick(1.0), "A", "冷却后放行")


func test_dedup() -> void:
	var q = RadioQueue.new()
	q.push("A")
	q.tick(1.0)
	q.push("A")
	Harness.assert_eq(q.tick(1.0), "", "刚播过的文案不再重复")


func test_interrupt() -> void:
	var q = RadioQueue.new()
	q.push("A")
	q.push("B")
	q.push("SPLASH", true)
	var t := q.tick(1.0)
	Harness.assert_eq(t, "SPLASH", "打断式清空队列")
	Harness.assert_eq(q.pending(), 0, "打断后无残留")
