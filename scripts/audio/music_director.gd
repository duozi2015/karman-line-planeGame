# res://scripts/audio/music_director.gd
## 配乐导演(autoload):按"在哪 / 打没打起来"选曲,曲子之间交叉淡化,从主菜单到再回主菜单从不断开。
##   主菜单 → Positive Outlook(大气层内没在交战时也继续放它,所以从菜单起飞不用切)
##   过卡门线(100km)→ Into The Sun;400km 以上 → The Awakened
##   交战中(波次导演报告这一波还有敌机活着)→ Liberators,压过上面所有
## 过渡:环境曲之间 6s 等功率交叉淡化。战斗曲淡入时环境曲等功率退下去,战斗曲淡出时再回来 ——
## 环境曲在交战期间只是被压到静音,并没有停,所以打完回来接得上。暂停时整体压低 4dB。
## 曲子文件在 assets/audio/music/(见那里的 README);文件缺失时不出声、不报错。
## 纯逻辑(选曲 / 滞回 / 增益曲线)在 scripts/core/music_state.gd,可以单测。

extends Node

const State = preload("res://scripts/core/music_state.gd")
const OrbitS = preload("res://scripts/core/orbit.gd")
const BUS := "Music"
const BASE_DB := -9.0      # 整体配乐电平:四首已拉齐到 −15dBFS 上下,再整体压这么多,给音效留位置

var _amb: Array[AudioStreamPlayer] = []
var _track_of: Array[int] = []            # 两个环境曲槽各自放的是哪一首
var _amb_idx := 0                         # 新槽(正在淡入 / 已满);1 − _amb_idx 是正在退场的旧槽
var _amb_track: int = State.Track.NONE    # 现在的环境曲
var _amb_xf := 1.0                        # 环境曲交叉淡化进度:0 = 旧槽满,1 = 新槽满
var _switches := 0                        # 环境曲换过几次(冒烟断言"从菜单起飞不用切")
var _combat: AudioStreamPlayer
var _combat_level := 0.0                  # 战斗曲的开度 0…1(环境曲按等功率补足 1 − 它)
var _combat_on := false
var _start_level := 0.0                   # 启动淡入
var _duck_db := 0.0                       # 暂停压低
var _flight: State.Latch
var _combat_latch: State.Latch
var _has_music := false
var _alt := 0.0
var _streams: Dictionary = {}
## 测试 / 截图用:时间倍率(>1 = 过渡按比例变快);KL_MUSIC=0 整个关掉
var time_scale := 1.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS   # 暂停时淡入淡出照常走,音乐不断
	if OS.get_environment("KL_MUSIC") == "0":
		set_process(false)
		return
	_flight = State.Latch.new(State.FLIGHT_OFF_DELAY)
	_combat_latch = State.Latch.new(State.COMBAT_OFF_DELAY)
	var streams: Dictionary = {}
	for t in State.TRACKS:
		var path: String = State.DIR + State.TRACKS[t]["file"]
		var s := (load(path) as AudioStreamMP3) if ResourceLoader.exists(path) else null
		if s == null:
			print("MusicDirector: 没有配乐文件 %s —— 不出声(放什么文件见 assets/audio/music/README.md)" % path)
			set_process(false)
			return
		s.loop = true
		s.loop_offset = float(State.TRACKS[t]["loop"])
		streams[t] = s
	_ensure_bus()
	for i in 2:
		var p := AudioStreamPlayer.new()
		p.bus = BUS
		p.volume_db = -80.0
		add_child(p)
		_amb.append(p)
		_track_of.append(State.Track.NONE)
	_combat = AudioStreamPlayer.new()
	_combat.bus = BUS
	_combat.stream = streams[State.Track.COMBAT]
	_combat.volume_db = -80.0
	add_child(_combat)
	_streams = streams
	_has_music = true


## 每帧读游戏状态,再交给 update()(与场景无关,冒烟可以直接喂)
func _process(delta: float) -> void:
	var tree := get_tree()
	var dt: float = delta * maxf(time_scale, 0.01)
	var pl: Node = tree.get_first_node_in_group("player")
	var present: bool = pl != null and is_instance_valid(pl) and pl.has_method("get_master_position")
	var in_flight: bool = _flight.tick(present, dt)
	if present:
		_alt = OrbitS.altitude(pl.get_master_position())
	var wd: Node = tree.get_first_node_in_group("wave_director")
	var engaged: bool = wd != null and is_instance_valid(wd) and wd.has_method("is_engaged") and wd.is_engaged()
	var combat: bool = _combat_latch.tick(engaged, dt)
	update(dt, in_flight, _alt, combat, tree.paused)


func update(delta: float, in_flight: bool, alt: float, combat: bool, paused: bool) -> void:
	if not _has_music:
		return
	# 环境曲该换了吗
	var want := State.ambient_track(alt, in_flight, _amb_track)
	if want != _amb_track:
		_switch_ambient(want)
	# 环境曲交叉淡化推进;走完就停掉旧槽
	if _amb_xf < 1.0:
		_amb_xf = minf(_amb_xf + delta / State.ZONE_XF, 1.0)
		if _amb_xf >= 1.0:
			_amb[1 - _amb_idx].stop()
	# 战斗曲:开打就从头起播;还在淡出时又开打,直接把淡化掉头(接得上,不重来)
	if combat != _combat_on:
		_combat_on = combat
		if combat and not _combat.playing:
			_combat.volume_db = -80.0
			_combat.play(float(State.TRACKS[State.Track.COMBAT]["start"]))
	_combat_level = State.approach(_combat_level, 1.0 if combat else 0.0, delta,
			State.COMBAT_IN_TAU if combat else State.COMBAT_OUT_TAU)
	if not combat and _combat_level < 0.002 and _combat.playing:
		_combat.stop()
	_start_level = State.approach(_start_level, 1.0, delta, State.START_TAU)
	_duck_db = State.approach(_duck_db, State.PAUSE_DUCK_DB if paused else 0.0, delta, State.PAUSE_TAU)
	_apply_volumes()


func _switch_ambient(want: int) -> void:
	_switches += 1
	var old_i := _amb_idx
	_amb_idx = 1 - _amb_idx
	var p := _amb[_amb_idx]
	p.stream = _streams[want]
	_track_of[_amb_idx] = want
	p.volume_db = -80.0
	p.play(float(State.TRACKS[want]["start"]))
	if _amb_track == State.Track.NONE:
		_amb_xf = 1.0          # 一开局:没有旧曲可淡出,直接由启动淡入接手
	else:
		_amb_xf = 0.0
	_amb_track = want


func _apply_volumes() -> void:
	var ac := State.crossfade_gains(_combat_level)     # x = 环境曲, y = 战斗曲
	var og := State.crossfade_gains(_amb_xf)           # x = 旧槽,  y = 新槽
	var master: float = _start_level * db_to_linear(_duck_db)
	_amb[_amb_idx].volume_db = _trim(_amb_idx) + State.gain_db(ac.x * og.y * master)
	var old_i := 1 - _amb_idx
	if _amb[old_i].playing:
		_amb[old_i].volume_db = _trim(old_i) + State.gain_db(ac.x * og.x * master)
	if _combat.playing:
		_combat.volume_db = _trim(-1) + State.gain_db(ac.y * master)


func _trim(slot: int) -> float:
	var t: int = State.Track.COMBAT if slot < 0 else _track_of[slot]
	return BASE_DB + float(State.TRACKS[t]["gain_db"])


## Music 总线:default_bus_layout.tres 里有;万一没有(老工程 / 测试)就现建一条
func _ensure_bus() -> void:
	if AudioServer.get_bus_index(BUS) >= 0:
		return
	AudioServer.add_bus()
	var idx := AudioServer.bus_count - 1
	AudioServer.set_bus_name(idx, BUS)
	AudioServer.set_bus_send(idx, "Master")


# ---- 给冒烟 / 截图看的 ----

func has_music() -> bool:
	return _has_music


func ambient_track() -> int:
	return _amb_track


## 现在主要听到的是哪一首
func audible_track() -> int:
	return State.Track.COMBAT if _combat_level > 0.5 else _amb_track


## (环境曲, 战斗曲) 的当前线性增益,不含电平修正;两者平方和恒为 1
func gains() -> Vector2:
	return State.crossfade_gains(_combat_level)


func combat_level() -> float:
	return _combat_level


func combat_playing() -> bool:
	return _combat.playing


## 当前环境曲播到第几秒 / 环境曲换过几次
func ambient_position() -> float:
	return _amb[_amb_idx].get_playback_position() if _amb[_amb_idx].playing else -1.0


func switches() -> int:
	return _switches


## 还在淡入淡出的途中
func is_transitioning() -> bool:
	return _amb_xf < 1.0 or (_combat_level > 0.002 and _combat_level < 0.998)
