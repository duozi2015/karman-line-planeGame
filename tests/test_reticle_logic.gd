# res://tests/test_reticle_logic.gd
## 中央圆环的状态(hud/reticle_logic.gd)。用户 2026-12-20 定的规则:
## 默认蓝;锁定敌机时橙;锁定后红;被锁定时红闪;导弹未击中(诱饵弹成功)绿 2 秒,然后变回蓝。
## 同时成立的优先级:导弹在追我 > 刚脱险的绿 > 敌机在重新锁定我 > 我已锁定 > 我在锁定 > 默认。

extends RefCounted
const Harness = preload("res://tests/test_harness.gd")
const ReticleLogic = preload("res://scripts/hud/reticle_logic.gd")

const NEVER := 1.0e9
const MISS := 2.0                   # 绿色持续的秒数


func test_default_is_idle() -> void:
	Harness.assert_eq(int(ReticleLogic.decide(0.0, false, 0, false, NEVER)), int(ReticleLogic.State.IDLE), "没有目标:默认(蓝)")


func test_locking_then_locked() -> void:
	Harness.assert_eq(int(ReticleLogic.decide(0.4, false, 0, false, NEVER)), int(ReticleLogic.State.LOCKING), "锁定进度 0.4:锁定中(橙)")
	Harness.assert_eq(int(ReticleLogic.decide(0.6, true, 0, false, NEVER)), int(ReticleLogic.State.LOCKED), "可以发射了:已锁定(红)")
	Harness.assert_eq(int(ReticleLogic.decide(1.0, false, 0, false, NEVER)), int(ReticleLogic.State.LOCKED), "进度满了:已锁定(红)")
	Harness.assert_eq(int(ReticleLogic.decide(0.0, false, 0, false, 1.0)), int(ReticleLogic.State.MISS), "没有目标但刚脱靶:绿")


func test_inbound_missile_wins_over_everything() -> void:
	Harness.assert_eq(int(ReticleLogic.decide(1.0, true, 1, true, 0.5)), int(ReticleLogic.State.FLASH), "导弹在追我:压过我已锁定、也压过刚脱险的绿")
	Harness.assert_eq(int(ReticleLogic.decide(0.0, false, 2, true, NEVER)), int(ReticleLogic.State.FLASH), "两枚导弹在追我:红闪")


func test_miss_is_green_for_two_seconds_even_if_re_locking() -> void:
	# 敌机发射后还咬着尾、正在重新锁定:导弹刚脱靶的 2 秒里,圆环必须是绿(否则绿色永远显示不出来)
	Harness.assert_eq(int(ReticleLogic.decide(0.0, false, 0, true, 0.0)), int(ReticleLogic.State.MISS), "刚脱靶(0s):绿")
	Harness.assert_eq(int(ReticleLogic.decide(0.0, false, 0, true, MISS * 0.5)), int(ReticleLogic.State.MISS), "脱靶 1s:绿")
	Harness.assert_eq(int(ReticleLogic.decide(0.0, false, 0, true, MISS)), int(ReticleLogic.State.FLASH), "脱靶满 2s、敌机还在锁定我:回到红闪")
	Harness.assert_eq(int(ReticleLogic.decide(0.0, false, 0, false, MISS)), int(ReticleLogic.State.IDLE), "脱靶满 2s、没人锁定我:变回蓝(默认)")


func test_being_locked_without_missile_flashes() -> void:
	Harness.assert_eq(int(ReticleLogic.decide(0.5, false, 0, true, NEVER)), int(ReticleLogic.State.FLASH), "敌机在锁定我(还没发射):红闪,压过我自己的锁定进度")


func test_flash_really_blinks_and_miss_fades() -> void:
	var bright := false
	var dim := false
	for i in 60:                                          # 一秒钟里的 60 个采样点
		var c: Color = ReticleLogic.color_of(ReticleLogic.State.FLASH, float(i) / 60.0)
		bright = bright or c.a > 0.9
		dim = dim or c.a < 0.6                 # 暗相是 40% 亮度(看得见圆环还在这儿)
	Harness.assert_true(bright and dim, "红闪在一秒内有亮有暗(亮 %s 暗 %s)" % [str(bright), str(dim)])
	var cold: Color = ReticleLogic.color_of(ReticleLogic.State.FLASH, 0.0)
	Harness.assert_true(cold.r > 0.8 and cold.g < 0.35, "闪烁用的是红色(%.2f, %.2f, %.2f)" % [cold.r, cold.g, cold.b])
	var green: Color = ReticleLogic.color_of(ReticleLogic.State.MISS, 0.0)
	Harness.assert_true(green.g > 0.8 and green.r < 0.5, "脱靶用的是绿色")
	Harness.assert_true(ReticleLogic.miss_alpha(MISS - 0.1) < 0.5 and ReticleLogic.miss_alpha(0.2) > 0.99, "绿在最后 0.4s 淡出")
