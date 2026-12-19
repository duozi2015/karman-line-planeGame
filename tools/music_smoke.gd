# res://tools/music_smoke.gd
## 配乐冒烟(集成级,无头):真放四首曲子,验"什么时候放哪一首"和过渡走不走得到位。
## 运行:Godot --headless --path . --script res://tools/music_smoke.gd ++ --no-mcp      bash tools/run_music_smoke.sh
## 没有曲子文件时(公开仓库的克隆)打印 SKIP,以 0 退出。
##
## 按真实时间走(配乐的时间倍率调成 10,过渡按比例加速):
##    开局          主菜单场景 → 放菜单曲,启动淡入到位
##    +1.0s         走真实的"出击":change_scene_to_file 进飞行场景(大气出生;波次导演自己开打)
##    +1.5s         从菜单到飞行曲子没有重启;交战中 → 战斗曲满,环境曲被压下去;然后强制停掉波次导演
##    +1.5s         战斗曲淡出并停掉,环境曲(菜单曲)回来;瞬移到 300km
##    +1.2s         环境曲换成轨道曲;瞬移到 3000km
##    +1.2s         深空曲;释放飞行场景
##    +1.2s         回到菜单曲
## 全程抓 Music 总线的实际输出:不能是静音。

extends SceneTree

const OrbitS = preload("res://scripts/core/orbit.gd")
const MS = preload("res://scripts/core/music_state.gd")
const TIME_SCALE := 10.0

var _t := 0.0
var _next_t := 0.0
var _step := 0
var _world: Node
var _player: Node3D
var _md: Node
var _pos_before := 0.0
var _switches_before := 0
var _wall_before := 0
var _cap: AudioEffectCapture
var _fails := 0
var _sq := 0.0
var _n := 0
var _peak := 0.0
var _max_jump := 0.0
var _last := Vector2.ZERO


func _check(ok: bool, what: String) -> void:
	if ok:
		print("SMOKE:   ok  %s" % what)
	else:
		_fails += 1
		printerr("SMOKE FAIL: %s" % what)


func _begin() -> void:
	_md = root.get_node_or_null("MusicDirector")
	if _md == null or not _md.has_method("has_music") or not _md.has_music():
		print("SMOKE: SKIP (没有配乐文件;放什么见 assets/audio/music/README.md)")
		quit(0)
		return
	_md.set("time_scale", TIME_SCALE)
	# 抓 Music 总线的输出。总线音量是用户设置(可能是 0),这里强制打开 —— 抓的是总线推子之前的信号
	var idx := AudioServer.get_bus_index("Music")
	var eff := AudioEffectCapture.new()
	eff.buffer_length = 1.0
	AudioServer.add_bus_effect(idx, eff, 0)
	AudioServer.set_bus_mute(idx, false)
	_cap = AudioServer.get_bus_effect(idx, 0) as AudioEffectCapture
	var menu: Node = (load("res://scenes/main_menu.tscn") as PackedScene).instantiate()
	root.add_child(menu)
	current_scene = menu
	_next_t = _t + 1.0
	_step = 1


func _drain() -> void:
	if _cap == null:
		return
	while _cap.get_frames_available() > 0:
		var buf: PackedVector2Array = _cap.get_buffer(mini(_cap.get_frames_available(), 4096))
		for v in buf:
			var a := maxf(absf(v.x), absf(v.y))
			_sq += v.x * v.x + v.y * v.y
			_n += 1
			_peak = maxf(_peak, a)
			_max_jump = maxf(_max_jump, maxf(absf(v.x - _last.x), absf(v.y - _last.y)))
			_last = v


func _teleport(alt: float) -> void:
	_player.model.state.position = Vector3(0, alt, 0)
	_player.model.state.velocity = Vector3(0, 0, sqrt(OrbitS.GM / (OrbitS.PLANET_R + alt)))


func _process(delta: float) -> bool:
	_t += delta
	_drain()
	if _step == 0:
		_begin()
		return false
	if _t < _next_t:
		return false
	var ambient: int = _md.call("ambient_track")
	var g: Vector2 = _md.call("gains")
	match _step:
		1:
			_check(ambient == MS.Track.MENU, "开局(主菜单):放菜单曲")
			_check(g.x > 0.95, "启动淡入到位(环境曲增益 %.2f)" % g.x)
			_check(not _md.call("is_transitioning"), "开局 1s 后不在过渡中")
			_pos_before = float(_md.call("ambient_position"))
			_switches_before = int(_md.call("switches"))
			_wall_before = Time.get_ticks_usec()
			change_scene_to_file("res://scenes/flight_test.tscn")   # 与菜单上"出击"按钮同一条路径
			_next_t = _t + 1.5
		2:
			_world = current_scene
			_player = _world.get_node("Player")
			var pos_now: float = float(_md.call("ambient_position"))
			# 按"真实过去的时间"判,不按 _t:加载飞行场景那一帧会卡住(机器负载高时好几秒),_t 按帧累加跟不上,
			# 而音频线程照样在放。接着放 = 进度前进的量和真实时间对得上;从头来 = 进度掉回小数字
			var wall := float(Time.get_ticks_usec() - _wall_before) / 1.0e6
			_check(int(_md.call("switches")) == _switches_before, "从菜单出击:环境曲没有换过")
			_check(absf(pos_now - _pos_before - wall) < 0.75, "同一首曲子接着放,没有从头来(进度 %.1fs → %.1fs,真实过去 %.1fs)" % [_pos_before, pos_now, wall])
			var wd: Node = get_first_node_in_group("wave_director")
			_check(wd != null and wd.call("is_engaged"), "飞行场景加载后波次已开打")
			_check(_md.call("audible_track") == MS.Track.COMBAT, "交战中:主要听到的是战斗曲")
			_check(g.y > 0.95 and g.x < 0.1, "战斗曲满、环境曲被压下去(环境 %.2f / 战斗 %.2f)" % [g.x, g.y])
			if wd != null:
				wd.set("_running", false)   # 模拟这一波打完
			_next_t = _t + 1.5
		3:
			_check(not _md.call("combat_playing"), "交战结束:战斗曲淡出并停掉")
			_check(g.x > 0.95 and float(_md.call("combat_level")) < 0.01, "环境曲(菜单曲)回来了(增益 %.2f)" % g.x)
			_check(ambient == MS.Track.MENU, "大气层内没交战:仍是菜单曲")
			_teleport(300000.0)
			_next_t = _t + 1.2
		4:
			_check(ambient == MS.Track.ORBIT, "过卡门线(300km):环境曲换成轨道曲")
			_check(g.x > 0.95 and not _md.call("is_transitioning"), "交叉淡化走完(增益 %.2f)" % g.x)
			_teleport(3000000.0)
			_next_t = _t + 1.2
		5:
			_check(ambient == MS.Track.DEEP, "400km 以上(3000km):深空曲")
			_world.free()
			_world = null
			_player = null
			_next_t = _t + 1.2
		6:
			_check(ambient == MS.Track.MENU, "释放飞行场景:回到菜单曲")
			_check(g.x > 0.95 and not _md.call("combat_playing"), "只剩环境曲(增益 %.2f)" % g.x)
			_drain()
			var rms := sqrt(_sq / maxf(float(_n), 1.0))
			_check(_n > 1000 and rms > 0.001, "Music 总线确实出了声(%d 帧,RMS %.4f ≈ %.1f dBFS,峰值 %.3f)" % [_n, rms, linear_to_db(rms), _peak])
			_check(_peak < 1.0, "总线上的信号没有削顶(峰值 %.3f)" % _peak)
			_check(_max_jump < 0.9, "没有整幅度的硬跳(相邻样本最大跳变 %.3f;过渡是渐进的)" % _max_jump)
			if _fails == 0:
				print("SMOKE: PASS (music)")
				quit(0)
			else:
				printerr("SMOKE: FAILED (%d)" % _fails)
				quit(1)
			return true
	_step += 1
	return false
