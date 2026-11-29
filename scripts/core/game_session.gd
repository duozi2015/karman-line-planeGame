# res://scripts/core/game_session.gd
## 会话单例(autoload):机型选择 / 设置项(音量/俯仰反转),ConfigFile 持久化。

extends Node

const CFG_PATH := "user://settings.cfg"

var selected_model := "f16"
var invert_pitch := false
var master_volume := 0.85


func _ready() -> void:
	load_cfg()
	apply_volume()


func set_model(id: String) -> void:
	if AircraftCatalog.has(id):
		selected_model = id
		save_cfg()


func set_volume(v: float) -> void:
	master_volume = clampf(v, 0.0, 1.0)
	apply_volume()
	save_cfg()


func apply_volume() -> void:
	var idx := AudioServer.get_bus_index("Master")
	AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(master_volume, 0.001)))
	AudioServer.set_bus_mute(idx, master_volume <= 0.001)


func save_cfg() -> void:
	var cf := ConfigFile.new()
	cf.set_value("game", "selected_model", selected_model)
	cf.set_value("game", "invert_pitch", invert_pitch)
	cf.set_value("audio", "master_volume", master_volume)
	cf.save(CFG_PATH)


func load_cfg() -> void:
	var cf := ConfigFile.new()
	if cf.load(CFG_PATH) != OK:
		return
	selected_model = cf.get_value("game", "selected_model", "f16")
	invert_pitch = cf.get_value("game", "invert_pitch", false)
	master_volume = cf.get_value("audio", "master_volume", 0.85)
