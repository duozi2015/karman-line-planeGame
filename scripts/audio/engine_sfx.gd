# res://scripts/audio/engine_sfx.gd
## T8 程序合成引擎声(无音频文件):布朗噪声(漏积分器)双循环层 + 告警蜂鸣。
## 纯逻辑 calc_levels 可头测;节点层只做应用。
## 挂在 Player 下,每帧 _read_inputs 后由 flight_controller 调 update_from_snapshot()。

class_name EngineSfx
extends Node

const SR := 22050
const NOISE_SEC := 2.0
const OrbitS = preload("res://scripts/core/orbit.gd")
const Threat = preload("res://scripts/combat/threat.gd")

var _rumble: AudioStreamPlayer
var _afb: AudioStreamPlayer
var _alarm: AudioStreamPlayer
var _gun: AudioStreamPlayer
var _msl: AudioStreamPlayer
var _shimmer: AudioStreamPlayer
var _boom: AudioStreamPlayer          # 爆炸(一次性,音量随距离)
var _alarm_cd := 0.0


static func calc_levels(throttle: float, g_abs: float, afb: bool, stall: float) -> Dictionary:
	# 音量 dB / 音高倍率:油门抬升,加力叠 boost,G 载荷加一点进气噪声
	var t := clampf(throttle, 0.0, 1.0)
	var vol_db := lerpf(-38.0, -7.0, t)
	var pitch := lerpf(0.7, 1.12, t)
	if afb:
		vol_db += 6.0
		pitch += 0.15
	vol_db += clampf(g_abs - 1.0, 0.0, 4.0) * 0.8
	pitch += clampf(g_abs - 1.0, 0.0, 4.0) * 0.02
	if stall > 0.0:
		vol_db += stall * 3.0
	return {"vol_db": vol_db, "pitch": pitch}


static func _brown_noise_wav() -> AudioStreamWAV:
	var n := int(SR * NOISE_SEC)
	var data := PackedByteArray()
	data.resize(n * 2)
	var last := 0.0
	for i in n:
		last = (last + 0.02 * (randf() * 2.0 - 1.0)) / 1.02
		var s := int(clampf(last * 3.5, -1.0, 1.0) * 32000.0)
		data.encode_s16(i * 2, s)
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = SR
	w.stereo = false
	w.data = data
	w.loop_mode = AudioStreamWAV.LOOP_FORWARD
	w.loop_begin = 0
	w.loop_end = n
	return w


static func _blip_wav(freq: float, sec: float) -> AudioStreamWAV:
	var n := int(SR * sec)
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var env := 1.0 - float(i) / n
		var s := int(sin(TAU * freq * i / SR) * env * 24000.0)
		data.encode_s16(i * 2, s)
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = SR
	w.stereo = false
	w.data = data
	return w


func _ready() -> void:
	add_to_group("engine_sfx")
	_rumble = _mk_player(_brown_noise_wav(), -30.0)
	_afb = _mk_player(_brown_noise_wav(), -60.0)
	_afb.pitch_scale = 1.7
	_alarm = _mk_player(_blip_wav(880.0, 0.09), -12.0)     # 被锁定 / 导弹来袭的告警蜂鸣(建在 -60dB 上就永远听不见)
	_gun = _mk_player(_gun_wav(), -60.0)
	_msl = _mk_player(_blip_wav(220.0, 0.35), -60.0)
	# 深空 shimmer(earth-migration audio.js 蒸馏:880/1318/1760/2637Hz 正弦簇)
	_shimmer = AudioStreamPlayer.new()
	_shimmer.stream = _shimmer_wav()
	_shimmer.volume_db = -60.0
	add_child(_shimmer)
	_shimmer.play()
	_boom = _mk_player(_boom_wav(), -60.0)


## 机炮 bursts:短噪声脉冲(每发调用一次,武器脚本经 engine_sfx 组触发)
func gun_burst() -> void:
	if _gun != null:
		_gun.play()


## 导弹发射:低频下沉滑音
func missile_launch() -> void:
	if _msl != null:
		_msl.play()


## 爆炸:一次性播放,音量随爆点到本机的距离衰减(50m 内基本满音量,2.5km 外约 -32dB)。pos 是节点坐标
func explosion_at(pos: Vector3, big: bool) -> void:
	if _boom == null:
		return
	var body := get_parent() as Node3D
	var dist := 0.0
	if body != null:
		dist = body.global_position.distance_to(pos)
	_boom.volume_db = lerpf(-1.0, -33.0, clampf(dist / 2500.0, 0.0, 1.0)) + (5.0 if big else 0.0)
	_boom.pitch_scale = (0.82 if big else 1.0) * randf_range(0.94, 1.06)
	_boom.play()


## 爆炸声:低频轰(90Hz 扫到 30Hz)+ 一层很快散掉的白噪 + 棕噪声尾,共 1.8s
static func _boom_wav() -> AudioStreamWAV:
	var n := int(SR * 1.8)
	var data := PackedByteArray()
	data.resize(n * 2)
	var last := 0.0
	var phase := 0.0
	for i in n:
		var t := float(i) / SR
		var env := exp(-t / 0.5)
		phase += TAU * (30.0 + 60.0 * exp(-t / 0.12)) / SR
		var thump := sin(phase) * env
		last = (last + 0.08 * (randf() * 2.0 - 1.0)) / 1.08
		var noise := (randf() * 2.0 - 1.0) * 0.5 * exp(-t / 0.1) + last * 2.4 * env
		var s := thump * 0.95 + noise * 0.7
		data.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 30000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = SR
	w.stereo = false
	w.data = data
	return w


## 预生成机炮声:30ms 白噪 × 快速衰减 × 两次叠加(闷响+脆响)
static func _gun_wav() -> AudioStreamWAV:
	var sr := 22050
	var n := int(sr * 0.07)
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var env := pow(1.0 - float(i) / n, 2.5)
		var noise := randf() * 2.0 - 1.0
		var thump := sin(TAU * 110.0 * i / sr) * 0.7
		var s := int((noise * 0.55 + thump) * env * 28000.0)
		data.encode_s16(i * 2, clampi(s, -32000, 32000))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = sr
	w.stereo = false
	w.data = data
	return w


## 深空微光音:四正弦叠加循环
static func _shimmer_wav() -> AudioStreamWAV:
	var n := int(SR * 4.0)
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var t := float(i) / SR
		var s := 0.0
		for f in [880.0, 1318.5, 1760.0, 2637.0]:
			s += sin(TAU * f * t + f) * 0.25
		data.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 16000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = SR
	w.stereo = false
	w.data = data
	w.loop_mode = AudioStreamWAV.LOOP_FORWARD
	w.loop_begin = 0
	w.loop_end = n
	return w


func _mk_player(wav: AudioStreamWAV, db: float) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.stream = wav
	p.volume_db = db
	add_child(p)
	p.play()
	return p


## 自驱动:挂在 Player 下,每帧取飞行快照应用
func _process(_delta: float) -> void:
	var body := get_parent()
	if body == null or not body.has_method("get_snapshot"):
		return
	# 被锁定(敌机在锁定我 / 敌机导弹在追我)才响。以前查的是敌机的 missile_incoming,方向反了
	var missile_warn: bool = Threat.alarm(get_tree())
	var snap: Dictionary = body.get_snapshot()
	update_from_snapshot(snap, missile_warn)
	# 太空混合:大气稀薄 → 引擎声收敛为舱内嗡鸣 + 深空微光上浮
	var dr: float = OrbitS.density_ratio(body.get_master_position() if body.has_method("get_master_position") else Vector3(0, 0, 0))
	var space := clampf(1.0 - dr, 0.0, 1.0)
	_shimmer.volume_db = lerpf(-60.0, -14.0, space)
	_rumble.volume_db = _rumble.volume_db * lerpf(1.0, 0.45, space)


## 每帧应用;missile_warning=true 时告警蜂鸣(频率随威胁)
func update_from_snapshot(snap: Dictionary, missile_warning := false) -> void:
	var lv := calc_levels(snap.get("throttle", 0.3), absf(snap.get("load_factor", 1.0)),
			bool(snap.get("afterburner", false)), snap.get("stall_intensity", 0.0))
	var stall: float = snap.get("stall_intensity", 0.0)
	_rumble.volume_db = lv["vol_db"] - (stall * 2.0)   # afb 层接管 boost 部分
	_rumble.pitch_scale = lv["pitch"]
	_afb.volume_db = lv["vol_db"] + (5.0 if bool(snap.get("afterburner", false)) else -60.0)
	# 告警蜂鸣:2.2Hz
	_alarm_cd -= get_process_delta_time()
	if missile_warning:
		if _alarm_cd <= 0.0:
			_alarm.play()
			_alarm_cd = 0.45
	elif _alarm_cd < -0.5:
		_alarm_cd = 0.0
