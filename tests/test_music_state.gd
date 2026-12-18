# res://tests/test_music_state.gd
## 配乐选曲的纯逻辑测试:场景选曲 / 过界滞回 / 战斗优先 / 等功率交叉淡化 / 迟滞开关。

extends RefCounted

const Harness = preload("res://tests/test_harness.gd")
const MS = preload("res://scripts/core/music_state.gd")
const Orbit = preload("res://scripts/core/orbit.gd")


func test_track_table_has_four_distinct_files() -> void:
	Harness.assert_eq(MS.TRACKS.size(), 4, "四首曲子")
	var files := {}
	for t in MS.TRACKS:
		var tr: Dictionary = MS.TRACKS[t]
		Harness.assert_true(String(tr["file"]).ends_with(".mp3"), "%s 是 mp3" % tr["file"])
		Harness.assert_true(not files.has(tr["file"]), "文件名不重复:%s" % tr["file"])
		files[tr["file"]] = true
		Harness.assert_true(float(tr["gain_db"]) > -6.0 and float(tr["gain_db"]) < 6.0, "%s 的电平修正在 ±6dB 内" % tr["file"])
		Harness.assert_true(float(tr["loop"]) >= float(tr["start"]), "%s 的循环点不早于起播点" % tr["file"])


func test_zone_boundaries_match_the_hud_regions() -> void:
	# 与 Orbit.region_name 的口径一致:100km 卡门线,400km 以上深空
	Harness.assert_almost_eq(MS.KARMAN, Orbit.KARMAN, 1.0, "卡门线 = Orbit.KARMAN")
	Harness.assert_eq(MS.ambient_track(0.0, true, MS.Track.MENU), MS.Track.MENU, "大气层内:继续菜单曲")
	Harness.assert_eq(MS.ambient_track(99000.0, true, MS.Track.MENU), MS.Track.MENU, "99km:还在卡门线内")
	Harness.assert_eq(MS.ambient_track(100000.0, true, MS.Track.MENU), MS.Track.ORBIT, "100km:过线 → 轨道曲")
	Harness.assert_eq(MS.ambient_track(399000.0, true, MS.Track.ORBIT), MS.Track.ORBIT, "399km:仍是轨道曲")
	Harness.assert_eq(MS.ambient_track(400000.0, true, MS.Track.ORBIT), MS.Track.DEEP, "400km → 深空曲")
	Harness.assert_eq(MS.ambient_track(400000.0, true, MS.Track.MENU), MS.Track.DEEP, "直接刷在深空(--space ring)也是深空曲")


func test_altitude_hysteresis_near_boundaries() -> void:
	Harness.assert_eq(MS.ambient_track(97000.0, true, MS.Track.ORBIT), MS.Track.ORBIT, "轨道曲要跌破 95km 才切回菜单曲")
	Harness.assert_eq(MS.ambient_track(94000.0, true, MS.Track.ORBIT), MS.Track.MENU, "94km:切回")
	Harness.assert_eq(MS.ambient_track(397000.0, true, MS.Track.DEEP), MS.Track.DEEP, "深空曲要跌破 395km 才降回轨道曲")
	Harness.assert_eq(MS.ambient_track(393000.0, true, MS.Track.DEEP), MS.Track.ORBIT, "393km:降回轨道曲")


func test_leaving_flight_returns_to_the_menu_track() -> void:
	Harness.assert_eq(MS.ambient_track(300000.0, false, MS.Track.DEEP), MS.Track.MENU, "回主菜单:菜单曲")
	Harness.assert_eq(MS.ambient_track(300000.0, false, MS.Track.ORBIT), MS.Track.MENU, "不管之前放的是哪一首")


func test_combat_overrides_everything() -> void:
	for alt in [0.0, 100000.0, 1000000.0]:
		Harness.assert_eq(MS.wanted_track(true, float(alt), true, MS.Track.MENU), MS.Track.COMBAT, "交战中(%dm):战斗曲" % int(alt))
	Harness.assert_eq(MS.wanted_track(false, 300000.0, true, MS.Track.MENU), MS.Track.ORBIT, "没交战:按高度")
	Harness.assert_eq(MS.wanted_track(true, 300000.0, false, MS.Track.MENU), MS.Track.COMBAT, "切场景的空档里仍在交战:战斗曲优先")


func test_crossfade_is_equal_power() -> void:
	var g0 := MS.crossfade_gains(0.0)
	Harness.assert_almost_eq(g0.x, 1.0, 1e-6, "u=0:旧曲满")
	Harness.assert_almost_eq(g0.y, 0.0, 1e-6, "u=0:新曲还没声")
	var g1 := MS.crossfade_gains(1.0)
	Harness.assert_almost_eq(g1.x, 0.0, 1e-6, "u=1:旧曲退完")
	Harness.assert_almost_eq(g1.y, 1.0, 1e-6, "u=1:新曲满")
	for u in [0.25, 0.5, 0.75]:
		var g := MS.crossfade_gains(float(u))
		Harness.assert_almost_eq(g.x * g.x + g.y * g.y, 1.0, 1e-6, "u=%.2f:两首不相关的曲子叠加,功率不变" % u)
	var mid := MS.crossfade_gains(0.5)
	Harness.assert_almost_eq(mid.x, mid.y, 1e-6, "中点两边一样响")
	Harness.assert_true(mid.x > 0.7, "中点是 −3dB(线性淡化会掉到 −6dB)")


func test_gain_db_is_monotonic_with_a_floor() -> void:
	Harness.assert_almost_eq(MS.gain_db(1.0), 0.0, 1e-6, "满 = 0dB")
	Harness.assert_true(MS.gain_db(0.0) <= -79.0 and MS.gain_db(0.0) > -80.1, "0 = 下限 −80dB,不是 −inf")
	Harness.assert_true(MS.gain_db(0.5) < 0.0 and MS.gain_db(0.5) > MS.gain_db(0.1), "越小越轻")


func test_latch_turns_on_at_once_and_off_after_the_delay() -> void:
	var l = MS.Latch.new(0.5)
	Harness.assert_true(not l.tick(false, 1.0), "一开始不在")
	Harness.assert_true(l.tick(true, 0.016), "一出现立刻算在")
	Harness.assert_true(l.tick(false, 0.3), "消失 0.3s:还在(切场景的空档)")
	Harness.assert_true(l.tick(true, 0.016), "又出现:计时清零")
	Harness.assert_true(l.tick(false, 0.3), "再消失 0.3s:还在")
	Harness.assert_true(not l.tick(false, 0.3), "连续消失满 0.5s:才算不在")
	Harness.assert_true(not l.tick(false, 1.0), "之后保持不在")
	Harness.assert_true(l.tick(true, 0.016), "再出现立刻算在")
