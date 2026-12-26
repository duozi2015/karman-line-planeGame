# res://scripts/ui/main_menu.gd
## 主菜单(earth-migration 风格玻璃 UI):LAUNCH / 机型选择 / 设置 / 退出。

extends Control

const MODEL_ORDER := ["f16", "f22", "f14b", "mirage2000", "f15c", "f35b"]

var _model_idx := 0
var _model_lb: Label
var _msub: Label


func _ready() -> void:
	GameSession.clear_spawn_override()   # --space 等出生预设只对启动后第一次出击生效
	_model_idx = maxi(MODEL_ORDER.find(GameSession.selected_model), 0)
	var bg := ColorRect.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.color = Color(0.004, 0.008, 0.02)
	add_child(bg)
	var glow := ColorRect.new()
	glow.set_anchors_preset(Control.PRESET_FULL_RECT)
	glow.color = Color(0.05, 0.10, 0.20, 0.6)
	add_child(glow)
	var vb := VBoxContainer.new()
	vb.set_anchors_preset(Control.PRESET_CENTER)
	vb.position = Vector2(-260, -240)
	vb.custom_minimum_size = Vector2(520, 480)
	vb.add_theme_constant_override("separation", 18)
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	add_child(vb)
	var kicker := Label.new()
	kicker.text = "UNITED EARTH GOVERNMENT · FLIGHT OPS"
	kicker.add_theme_font_override("font", preload("res://assets/fonts/JetBrainsMono.ttf"))
	kicker.add_theme_font_size_override("font_size", 11)
	kicker.add_theme_color_override("font_color", Color(0.624, 0.847, 1.0, 0.6))
	kicker.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(kicker)
	var title := Label.new()
	title.text = "KÁRMÁN LINE"
	title.add_theme_font_override("font", preload("res://assets/fonts/Orbitron.ttf"))
	title.add_theme_font_size_override("font_size", 52)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_color_override("font_color", Color.WHITE)
	vb.add_child(title)
	var sub := Label.new()
	sub.text = "FROM RUNWAY ATMOSPHERE TO THE SEA OF STARS"
	sub.add_theme_font_override("font", preload("res://assets/fonts/JetBrainsMono.ttf"))
	sub.add_theme_font_size_override("font_size", 12)
	sub.add_theme_color_override("font_color", Color(0.624, 0.847, 1.0, 0.75))
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(sub)
	var sp1 := Control.new()
	sp1.custom_minimum_size = Vector2(0, 26)
	vb.add_child(sp1)
	var launch := _cta("▶  LAUNCH · 出击", true)
	launch.pressed.connect(func() -> void: get_tree().change_scene_to_file("res://scenes/flight_test.tscn"))
	vb.add_child(launch)
	# 轨道出击(2026-12-26 太空战):刷在同步轨道环旁,和启动参数 --space ring 是同一个出生点,带太空波次。
	# 以前只能从命令行带 --space 进太空,而且那是观景模式、不刷敌机
	var orbit := _cta("ORBIT · 轨道出击", false)
	orbit.pressed.connect(func() -> void:
		GameSession.spawn_space = true
		GameSession.spawn_ring = true
		GameSession.spawn_alt_km = 0.0
		get_tree().change_scene_to_file("res://scenes/flight_test.tscn"))
	vb.add_child(orbit)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 14)
	vb.add_child(row)
	var prev := _mini_btn("◀")
	prev.pressed.connect(func() -> void: _cycle_model(-1))
	row.add_child(prev)
	_model_lb = Label.new()
	_model_lb.add_theme_font_override("font", preload("res://assets/fonts/Orbitron.ttf"))
	_model_lb.add_theme_font_size_override("font_size", 22)
	_model_lb.add_theme_color_override("font_color", Color(1.0, 0.71, 0.28))
	_model_lb.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_model_lb.custom_minimum_size = Vector2(220, 0)
	row.add_child(_model_lb)
	var next := _mini_btn("▶")
	next.pressed.connect(func() -> void: _cycle_model(1))
	row.add_child(next)
	_msub = Label.new()
	_msub.add_theme_font_override("font", preload("res://assets/fonts/JetBrainsMono.ttf"))
	_msub.add_theme_font_size_override("font_size", 11)
	_msub.add_theme_color_override("font_color", Color(0.624, 0.847, 1.0, 0.6))
	_msub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(_msub)
	var sv_row := HBoxContainer.new()
	sv_row.alignment = BoxContainer.ALIGNMENT_CENTER
	sv_row.add_theme_constant_override("separation", 12)
	vb.add_child(sv_row)
	sv_row.add_child(_slider_label("VOL"))
	sv_row.add_child(_volume_slider(GameSession.master_volume, func(v: float) -> void: GameSession.set_volume(v)))
	sv_row.add_child(_slider_label("BGM"))
	sv_row.add_child(_volume_slider(GameSession.music_volume, func(v: float) -> void: GameSession.set_music_volume(v)))
	var inv := CheckButton.new()
	inv.text = "INVERT PITCH"
	inv.button_pressed = GameSession.invert_pitch
	inv.add_theme_font_override("font", preload("res://assets/fonts/JetBrainsMono.ttf"))
	inv.add_theme_font_size_override("font_size", 12)
	inv.toggled.connect(func(on: bool) -> void:
		GameSession.invert_pitch = on
		GameSession.save_cfg())
	vb.add_child(inv)
	var sp2 := Control.new()
	sp2.custom_minimum_size = Vector2(0, 12)
	vb.add_child(sp2)
	var quit := _cta("✕  QUIT", false)
	quit.pressed.connect(func() -> void: get_tree().quit())
	vb.add_child(quit)
	_refresh_model()


func _slider_label(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", preload("res://assets/fonts/JetBrainsMono.ttf"))
	l.add_theme_font_size_override("font_size", 12)
	l.add_theme_color_override("font_color", Color(0.624, 0.847, 1.0, 0.7))
	return l


## 音量滑块(总音量 / 配乐共用)。先设初值再接信号,免得一建出来就触发一次保存
func _volume_slider(value: float, on_change: Callable) -> HSlider:
	var slider := HSlider.new()
	slider.min_value = 0.0
	slider.max_value = 1.0
	slider.step = 0.05
	slider.value = value
	slider.custom_minimum_size = Vector2(180, 20)
	slider.value_changed.connect(on_change)
	return slider


func _spacer(h: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0, h)
	return c


func _cta(text: String, primary: bool) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(520, 54)
	b.add_theme_font_override("font", preload("res://assets/fonts/Orbitron.ttf"))
	b.add_theme_font_size_override("font_size", 17)
	if primary:
		b.add_theme_color_override("font_color", Color.WHITE)
	else:
		b.add_theme_color_override("font_color", Color(0.624, 0.847, 1.0, 0.8))
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.10, 0.20, 0.8) if primary else Color(0.02, 0.05, 0.10, 0.6)
	sb.border_color = Color(0.624, 0.847, 1.0, 0.5 if primary else 0.25)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(999)
	sb.content_margin_top = 12
	sb.content_margin_bottom = 12
	b.add_theme_stylebox_override("normal", sb)
	var sh: StyleBoxFlat = sb.duplicate()
	sh.bg_color = Color(0.10, 0.18, 0.32, 0.9)
	b.add_theme_stylebox_override("hover", sh)
	return b


func _mini_btn(t: String) -> Button:
	var b := Button.new()
	b.text = t
	b.custom_minimum_size = Vector2(44, 44)
	b.add_theme_font_size_override("font_size", 16)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.10, 0.20, 0.7)
	sb.border_color = Color(0.624, 0.847, 1.0, 0.3)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	b.add_theme_stylebox_override("normal", sb)
	return b


func _cycle_model(d: int) -> void:
	_model_idx = wrapi(_model_idx + d, 0, MODEL_ORDER.size())
	GameSession.set_model(MODEL_ORDER[_model_idx])
	_refresh_model()


func _refresh_model() -> void:
	_model_idx = maxi(MODEL_ORDER.find(GameSession.selected_model), 0)
	if _model_lb != null:
		_model_lb.text = GameSession.selected_model.to_upper()
	if _msub != null:
		_msub.text = _model_stats(GameSession.selected_model)


func _model_stats(id: String) -> String:
	match id:
		"f16": return "AGILE · 单发 · 拦截犬斗首选"
		"f22": return "BALANCED · 双发 · 隐身全能"
		"f14b": return "FAST · 双发可变翼 · 高速截击"
		"mirage2000": return "DELTA · 单发 · 能量机动"
		"f15c": return "HEAVY · 双发 · 高推重比"
		"f35b": return "STEALTH · 单发 · 多用途"
	return ""
