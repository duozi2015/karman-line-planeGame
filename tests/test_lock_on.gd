# res://tests/test_lock_on.gd
## 敌机对玩家的导弹锁定(core/lock_on.gd):咬尾才锁、迎头不锁、机头没对准不锁、太远不锁、
## 近的比远的锁得快、发射后从零再积累、条件丢了会衰减并放掉锁定。

extends RefCounted
const Harness = preload("res://tests/test_harness.gd")
const LockOn = preload("res://scripts/core/lock_on.gd")
const DT := 1.0 / 60.0
const P := Vector3(0, 2000, 0)       # 玩家位置
const FWD := Vector3(0, 0, 1)        # 玩家机头(也是敌机咬尾时的机头方向)


func _run(lock: RefCounted, self_pos: Vector3, self_fwd: Vector3, seconds: float) -> void:
	for i in int(round(seconds / DT)):
		lock.update(DT, self_pos, self_fwd, P, FWD)


func test_locks_when_on_the_players_tail() -> void:
	var lock = LockOn.new()
	_run(lock, P - FWD * 700.0, FWD, 2.2)
	Harness.assert_true(bool(lock.locked), "正后方 700m、机头对着玩家:2.2s 内锁定(进度 %.2f)" % float(lock.progress))


func test_no_lock_head_on() -> void:
	var lock = LockOn.new()
	_run(lock, P + FWD * 700.0, -FWD, 6.0)             # 迎头:机头对着玩家,但不在玩家尾后
	Harness.assert_true(float(lock.progress) == 0.0, "迎头不是咬尾:不锁定(进度 %.2f)" % float(lock.progress))


func test_no_lock_when_nose_is_off_target() -> void:
	var lock = LockOn.new()
	_run(lock, P - FWD * 700.0, Vector3(1, 0, 0), 6.0)   # 在玩家正后方,但机头朝侧面
	Harness.assert_true(float(lock.progress) == 0.0, "机头没对着玩家:不锁定(进度 %.2f)" % float(lock.progress))


func test_no_lock_beyond_range() -> void:
	var lock = LockOn.new()
	_run(lock, P - FWD * (float(LockOn.LOCK_RANGE) + 200.0), FWD, 8.0)
	Harness.assert_true(float(lock.progress) == 0.0, "超出锁定距离:不锁定(进度 %.2f)" % float(lock.progress))


func test_near_locks_faster_than_far() -> void:
	var near = LockOn.new()
	var far = LockOn.new()
	_run(near, P - FWD * 700.0, FWD, 2.1)
	_run(far, P - FWD * 2900.0, FWD, 2.1)
	Harness.assert_true(bool(near.locked), "700m:2.1s 锁定(设计值 2.0s)")
	Harness.assert_true(not bool(far.locked) and float(far.progress) > 0.3, "2900m:2.1s 还没锁定,但在积累(进度 %.2f)" % float(far.progress))


func test_break_lock_restarts_from_zero() -> void:
	var lock = LockOn.new()
	_run(lock, P - FWD * 700.0, FWD, 2.2)
	lock.break_lock()
	Harness.assert_true(not bool(lock.locked) and float(lock.progress) == 0.0, "发射后锁定清零(进度 %.2f)" % float(lock.progress))


func test_lock_decays_and_drops_when_condition_is_lost() -> void:
	var lock = LockOn.new()
	_run(lock, P - FWD * 700.0, FWD, 2.2)
	Harness.assert_true(bool(lock.locked), "前提:已锁定")
	_run(lock, P + FWD * 700.0, -FWD, 0.6)             # 飞到迎头位置:条件没了
	Harness.assert_true(not bool(lock.locked), "条件丢失 0.6s 后放掉锁定(进度 %.2f)" % float(lock.progress))
	_run(lock, P + FWD * 700.0, -FWD, 1.0)
	Harness.assert_true(float(lock.progress) == 0.0, "继续丢失则进度衰减到 0(进度 %.2f)" % float(lock.progress))
