# res://scripts/core/game_session.gd
## 会话单例(autoload):机型选择 / 设置项(音量/俯仰反转),ConfigFile 持久化。

extends Node

const CFG_PATH := "user://settings.cfg"

var selected_model := "f16"
var invert_pitch := false
var master_volume := 0.85
var music_volume := 0.85
## 鼠标操纵(可选,默认关 —— design.md §12 定的是键盘四轴):相对位移推一个弹簧回中的虚拟摇杆,飞行中捕获鼠标。
## 先用启动参数 --mouse-steer 打开,菜单里的开关随 HUD 重做一起加
var mouse_steer := false

## 出生预设(启动参数,一次性):bash tools/run_flight.sh --space [高度km | ring]
## → 首次进飞行场景直接刷在轨道上(默认 300km 近地轨道;ring = 同步轨道大圆环旁,正对 0 号枢纽站);
## 回主菜单即清除(clear_spawn_override)。
var spawn_space := false
var spawn_alt_km := 0.0
var spawn_ring := false


func _ready() -> void:
	_parse_spawn_args()
	load_cfg()
	apply_volume()


func _parse_spawn_args() -> void:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		var a: String = args[i]
		if a == "--space" or a.begins_with("--space="):
			spawn_space = true
			var v := a.trim_prefix("--space=")
			if a == "--space":
				v = ""   # 光杆 --space 的高度在下一个参数里;trim_prefix 对它不起作用(旧实现把 "--space" 当高度 → 永远是默认值)
			if v == "" and i + 1 < args.size():
				v = args[i + 1]
			spawn_ring = v == "ring"
			spawn_alt_km = 0.0 if spawn_ring else maxf(float(v), 0.0)
		elif a == "--mouse-steer":
			mouse_steer = true


## 回到主菜单时调用:出生预设只对启动后的第一次出击生效
func clear_spawn_override() -> void:
	spawn_space = false
	spawn_alt_km = 0.0
	spawn_ring = false


func set_model(id: String) -> void:
	if AircraftCatalog.has(id):
		selected_model = id
		save_cfg()


func set_volume(v: float) -> void:
	master_volume = clampf(v, 0.0, 1.0)
	apply_volume()
	save_cfg()


func set_music_volume(v: float) -> void:
	music_volume = clampf(v, 0.0, 1.0)
	apply_volume()
	save_cfg()


func apply_volume() -> void:
	_apply_bus_volume("Master", master_volume)
	_apply_bus_volume("Music", music_volume)


## 总线音量:线性 0…1 → dB;拉到 0 就整条静音
func _apply_bus_volume(bus: String, v: float) -> void:
	var idx := AudioServer.get_bus_index(bus)
	if idx < 0:
		return
	AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(v, 0.001)))
	AudioServer.set_bus_mute(idx, v <= 0.001)


func save_cfg() -> void:
	var cf := ConfigFile.new()
	cf.set_value("game", "selected_model", selected_model)
	cf.set_value("game", "invert_pitch", invert_pitch)
	cf.set_value("audio", "master_volume", master_volume)
	cf.set_value("audio", "music_volume", music_volume)
	cf.save(CFG_PATH)


func load_cfg() -> void:
	var cf := ConfigFile.new()
	if cf.load(CFG_PATH) != OK:
		return
	selected_model = cf.get_value("game", "selected_model", "f16")
	invert_pitch = cf.get_value("game", "invert_pitch", false)
	master_volume = cf.get_value("audio", "master_volume", 0.85)
	music_volume = cf.get_value("audio", "music_volume", 0.85)
