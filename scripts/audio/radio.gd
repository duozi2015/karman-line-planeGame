# res://scripts/audio/radio.gd
## T8 无线电播报:队列(纯逻辑 RadioQueue)+ 双音 chirp + 文本下发 HUD。
## 挂在场景任意处(自动加载式使用:get_tree().call_group("radio", "say", ...))。

class_name Radio
extends Node

const RadioQueueScript = preload("res://scripts/core/radio_queue.gd")

var queue = RadioQueueScript.new()
var _chirp: AudioStreamPlayer


static func _chirp_wav() -> AudioStreamWAV:
	# 两音上扬 chirp(600→900Hz,各 60ms),无线电感
	var sr := 22050
	var data := PackedByteArray()
	var n := int(sr * 0.12)
	data.resize(n * 2)
	for i in n:
		var f := 600.0 if i < n / 2 else 900.0
		var env := 1.0 - float(i) / n
		var s := int(sin(TAU * f * i / sr) * env * 20000.0)
		data.encode_s16(i * 2, s)
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = sr
	w.stereo = false
	w.data = data
	return w


func _ready() -> void:
	add_to_group("radio")
	_chirp = AudioStreamPlayer.new()
	_chirp.stream = _chirp_wav()
	_chirp.volume_db = -12.0
	add_child(_chirp)


## say("SPLASH ONE", true)=打断式
func say(text: String, interrupt := false) -> void:
	queue.push(text, interrupt)


func _process(delta: float) -> void:
	var text := queue.tick(delta)
	if text != "":
		_chirp.play()
		get_tree().call_group("hud", "radio_text", text)
