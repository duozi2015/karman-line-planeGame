# res://scripts/audio/engine_sfx.gd
## T8 程序合成引擎声(无音频文件):布朗噪声(漏积分器)双循环层 + 告警蜂鸣。
## 纯逻辑 calc_levels 可头测;节点层只做应用。
## 挂在 Player 下,每帧 _read_inputs 后由 flight_controller 调 update_from_snapshot()。

class_name EngineSfx
extends Node

const SR := 22050
const NOISE_SEC := 2.0

var _rumble: AudioStreamPlayer
var _afb: AudioStreamPlayer
var _alarm: AudioStreamPlayer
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
	_rumble = _mk_player(_brown_noise_wav(), -30.0)
	_afb = _mk_player(_brown_noise_wav(), -60.0)
	_afb.pitch_scale = 1.7
	_alarm = _mk_player(_blip_wav(880.0, 0.09), -60.0)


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
	var missile_warn := false
	for e in get_tree().get_nodes_in_group("enemies"):
		if is_instance_valid(e) and e.get("missile_incoming"):
			missile_warn = true
			break
	update_from_snapshot(body.get_snapshot(), missile_warn)


## 每帧应用;missile_warning=true 时告警蜂鸣(频率随威胁)
func update_from_snapshot(snap: Dictionary, missile_warning := false) -> void:	var lv := calc_levels(snap.get("throttle", 0.3), absf(snap.get("load_factor", 1.0)),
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
