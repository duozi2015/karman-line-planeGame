# res://scripts/hud/hud.gd
## T10 玻璃 HUD v1(design.md §7 画风):冰蓝=状态 · 琥珀=警告 · 红=威胁。
##   左下:IAS 大数字 + 油门条 + 加力标签 | 右下:ALT/HDG/G + 雷达小图
##   左上:评分与余弹 | 顶部中央:STALL/MISSILE 告警 | 中央:准星/目标框/锁定环
##   底部:无线电文本行
## 性能纪律:文本 diff 后才写(≤10Hz),动画只用 transform;绘制层每帧 queue_redraw。

extends CanvasLayer

const ScoreScript = preload("res://scripts/core/score.gd")
const FlareVisualScript = preload("res://scripts/fx/flare_visual.gd")

const ICE := Color(0.624, 0.847, 1.0)          # #9fd8ff
const ICE_DIM := Color(0.624, 0.847, 1.0, 0.6)
const AMBER := Color(1.0, 0.71, 0.28)          # #ffb547
const RED := Color(1.0, 0.32, 0.25)
const GLASS_BG := Color(0.047, 0.086, 0.157, 0.34)
const GLASS_LINE := Color(0.665, 0.843, 1.0, 0.2)

const F_ORBITRON := preload("res://assets/fonts/Orbitron.ttf")
const F_MONO := preload("res://assets/fonts/JetBrainsMono.ttf")
const F_RAJDHANI := preload("res://assets/fonts/Rajdhani-SemiBold.ttf")

@export var player_path: NodePath
@export var weapons_path: NodePath

var _player: Node3D
var _weapons: Node
var _score: ScoreScript = ScoreScript.new()

var _ias: Label
var _alt: Label
var _hdg: Label
var _gforce: Label
var _score_lb: Label
var _ammo_lb: Label
var _warn_lb: Label
var _radio_lb: Label
var _afb_tag: Label
var _thr_bar: ColorRect
var _thr_bg: ColorRect
var _reticle: Control      # 中央绘制层(准星/目标框/锁定环/命中标记)
var _radar: Control        # 雷达小图
var _hit_t := 0.0
var _hit_big := false
var _radio_t := 0.0
var _text_t := 0.0
var _cache := {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS   # 暂停时仍能显示与解除
	_player = get_node_or_null(player_path) as Node3D
	_weapons = get_node_or_null(weapons_path) as Node
	if _weapons != null and _weapons.has_signal("target_hit"):
		_weapons.target_hit.connect(_on_target_hit)
		_weapons.target_killed.connect(_on_target_killed)
		_weapons.fired_missile.connect(_on_missile)
		_weapons.flare_deployed.connect(_on_flare)
	_build_ui()


func _on_target_hit(_node: Node, _amount: float) -> void:
	_score.register_hit(true)
	_hit_big = false
	_hit_t = 0.35
	_reticle.queue_redraw()


func _on_target_killed(node: Node) -> void:
	var by_gun := false
	_score.register_kill(by_gun)
	_hit_big = true
	_hit_t = 0.6
	# 无线电链路:HUD 不直接写播报,统一走 radio 队列(冷却/打断由它管)
	get_tree().call_group("radio", "say", "SPLASH ONE!", true)
	if node is Node3D:
		get_tree().call_group("cam", "kick", 0.2)
	_reticle.queue_redraw()


func _on_missile(_node: Node) -> void:
	_score.register_missile()
	get_tree().call_group("radio", "say", "FOX 2")


## T11:干扰弹视觉(核心诱饵逻辑在 WeaponSystem,这里只做表现)
func _on_flare() -> void:
	_score.register_flare()
	if _player == null:
		return
	var back := -_player.global_basis.z
	for i in 4:
		var side := Vector3(randf_range(-2.5, 2.5), randf_range(-1.0, 0.5), 0.0)
		FlareVisualScript.spawn(get_tree(), _player.global_position + Vector3.UP * -1.0,
				back * randf_range(25.0, 45.0) + side)
	if _radio_lb != null:
		_set_text(_radio_lb, "FLARES AWAY")
		_radio_t = 1.5


## 无线电队列下发入口(radio.gd 每条消息调用)
func radio_text(text: String) -> void:
	_set_text(_radio_lb, text)
	_radio_t = 3.0


## 波次导演结算:常驻横幅
func mission_complete(text: String) -> void:
	_set_text(_radio_lb, text)
	_radio_t = 3600.0
	get_tree().call_group("cam", "kick", 0.5)


# ---------- UI 构建 ----------

func _glass() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = GLASS_BG
	sb.border_color = GLASS_LINE
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(10)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	return sb


func _label(parent: Control, size: int, color: Color, font: FontFile = F_RAJDHANI) -> Label:
	var l := Label.new()
	l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	parent.add_child(l)
	return l


func _panel(pos_anchor: int, offset: Vector2, min_size: Vector2) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", _glass())
	p.set_anchors_preset(pos_anchor)
	p.position = offset
	p.custom_minimum_size = min_size
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	(p.get_parent() if p.get_parent() != null else root_control()).add_child(p)
	return p


func root_control() -> Control:
	return get_node("Root") as Control


func _build_ui() -> void:
	var root := Control.new()
	root.name = "Root"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	# 中央绘制层(准星/目标框/锁定环/命中标记)
	_reticle = Control.new()
	_reticle.set_anchors_preset(Control.PRESET_FULL_RECT)
	_reticle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_reticle.draw.connect(_draw_reticle)
	root.add_child(_reticle)
	# 左下:速度 + 油门
	var p_speed := _panel(Control.PRESET_BOTTOM_LEFT, Vector2(26, -26), Vector2(190, 96))
	var v1 := VBoxContainer.new()
	v1.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p_speed.add_child(v1)
	_ias = _label(v1, 40, Color.WHITE, F_ORBITRON)
	var thr_row := HBoxContainer.new()
	thr_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v1.add_child(thr_row)
	_thr_bg = ColorRect.new()
	_thr_bg.custom_minimum_size = Vector2(120, 6)
	_thr_bg.color = Color(ICE.r, ICE.g, ICE.b, 0.14)
	thr_row.add_child(_thr_bg)
	_thr_bar = ColorRect.new()
	_thr_bar.custom_minimum_size = Vector2(0, 6)
	_thr_bar.color = ICE
	_thr_bar.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	_thr_bg.add_child(_thr_bar)
	_afb_tag = _label(thr_row, 11, AMBER, F_MONO)
	_afb_tag.text = ""
	# 右下:高度/航向/G
	var p_nav := _panel(Control.PRESET_BOTTOM_RIGHT, Vector2(-26, -26), Vector2(200, 110))
	var v2 := VBoxContainer.new()
	v2.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p_nav.add_child(v2)
	_alt = _label(v2, 26, Color.WHITE, F_ORBITRON)
	var row2 := HBoxContainer.new()
	row2.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v2.add_child(row2)
	_hdg = _label(row2, 14, ICE_DIM, F_MONO)
	_gforce = _label(row2, 14, ICE_DIM, F_MONO)
	# 左上:评分与余弹
	var p_score := _panel(Control.PRESET_TOP_LEFT, Vector2(26, 26), Vector2(230, 92))
	var v3 := VBoxContainer.new()
	v3.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p_score.add_child(v3)
	_score_lb = _label(v3, 15, ICE, F_MONO)
	_ammo_lb = _label(v3, 13, ICE_DIM, F_MONO)
	# 顶部中央:告警
	var p_warn := _panel(Control.PRESET_CENTER_TOP, Vector2(-90, 20), Vector2(180, 44))
	_warn_lb = _label(p_warn, 16, AMBER, F_ORBITRON)
	_warn_lb.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	# 底部中央:无线电文本
	var p_radio := _panel(Control.PRESET_CENTER_BOTTOM, Vector2(-140, -150), Vector2(280, 38))
	_radio_lb = _label(p_radio, 14, Color.WHITE, F_MONO)
	_radio_lb.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	# 雷达小图(右下面板内追加)
	_radar = Control.new()
	_radar.custom_minimum_size = Vector2(150, 150)
	_radar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_radar.draw.connect(_draw_radar)
	root.add_child(_radar)
	_radar.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_radar.position = Vector2(-200, -170)
	# kbd 提示
	var hint := _label(root, 11, ICE_DIM, F_MONO)
	hint.text = "CLICK gun · RCLICK missile · F flare · TAB target · V view · ESC pause"
	hint.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	hint.position = Vector2(-210, -46)


# ---------- 绘制 ----------

func _draw_reticle() -> void:
	if _reticle == null:
		return
	var c := _reticle.size / 2.0
	# 准星:冰蓝四段括号
	var col := Color.WHITE if _hit_t > 0.0 else ICE
	if _hit_t > 0.0:
		col = RED if _hit_big else Color(1.0, 0.9, 0.5)
	_reticle.draw_arc(c, 10.0, 0, TAU, 24, col, 1.4)
	_reticle.draw_arc(c, 22.0, 0, TAU, 32, Color(col.r, col.g, col.b, 0.35), 1.0)
	# 目标框 + 锁定环
	if _weapons == null:
		return
	var tgt: Node3D = _weapons.get_target()
	var cam := get_viewport().get_camera_3d()
	if tgt == null or cam == null:
		return
	var tp := tgt.global_position
	if cam.is_position_behind(tp):
		return
	var sp := cam.unproject_position(tp)
	var d := _player.global_position.distance_to(tp) if _player != null else 0.0
	var box := clampf(2600.0 / maxf(d, 1.0), 14.0, 64.0)
	var locked: bool = _weapons.get_state().get("lock_progress", 0.0) >= 1.0
	var bcol := AMBER if not locked else RED
	_reticle.draw_rect(Rect2(sp - Vector2(box, box) / 2.0, Vector2(box, box)), bcol, false, 1.4)
	# 角括号
	var corners := [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]
	for k in 4:
		var dir: Vector2 = Vector2(corners[k].x, corners[k].y).normalized()
		var corner := sp + dir * box * 0.5
		_reticle.draw_line(corner, corner - dir * box * 0.3, bcol, 1.6)
	# 距离标签
	_reticle.draw_string(F_MONO, sp + Vector2(box * 0.6, 0), "%d m" % int(d),
			HORIZONTAL_ALIGNMENT_LEFT, 80, 11, ICE_DIM)


func _draw_radar() -> void:
	if _radar == null or _player == null:
		return
	var c := _radar.size / 2.0
	var r := minf(c.x, c.y) - 4.0
	_radar.draw_arc(c, r, 0, TAU, 40, GLASS_LINE, 1.0)
	_radar.draw_arc(c, r * 0.5, 0, TAU, 32, Color(GLASS_LINE.r, GLASS_LINE.g, GLASS_LINE.b, 0.5), 1.0)
	# 本机朝上:把世界相对位置绕玩家航向旋转
	var fwd: Vector3 = _player.global_basis.z
	var ang := atan2(fwd.x, fwd.z)
	for e in get_tree().get_nodes_in_group("enemies"):
		if not is_instance_valid(e) or (e.has_method("is_dead") and e.is_dead()):
			continue
		var rel: Vector3 = e.global_position - _player.global_position
		var rx := rel.x * cos(-ang) - rel.z * sin(-ang)
		var rz := rel.x * sin(-ang) + rel.z * cos(-ang)
		var d := Vector2(rx, rz).length()
		if d > 4500.0:
			continue
		var p := c + Vector2(rx, rz).normalized() * (d / 4500.0) * r
		var col := AMBER if (e == _weapons.get_target() if _weapons != null else false) else ICE_DIM
		_radar.draw_circle(p, 3.0, col)
	# 本机点
	_radar.draw_circle(c, 3.0, Color.WHITE)


# ---------- 每帧更新 ----------

func _set_text(lb: Label, s: String) -> void:
	if lb != null and lb.text != s:
		lb.text = s


func _process(delta: float) -> void:
	if Input.is_action_just_pressed("pause"):
		var p := not get_tree().paused
		get_tree().paused = p
	if _reticle != null:
		_reticle.queue_redraw()
	if _radar != null:
		_radar.queue_redraw()
	_hit_t = maxf(_hit_t - delta, 0.0)
	_radio_t = maxf(_radio_t - delta, 0.0)
	if _radio_lb != null and _radio_t <= 0.0 and _radio_lb.text != "":
		_set_text(_radio_lb, "")
	_text_t += delta
	if _text_t < 0.1:
		return
	_text_t = 0.0
	if _player == null or not _player.has_method("get_snapshot"):
		return
	var snap: Dictionary = _player.get_snapshot()
	_set_text(_ias, "%d KT" % int(snap.get("ias_ms", 0.0) * 1.94384))
	_set_text(_alt, "%d FT" % int(snap.get("altitude_m", 0.0) * 3.28084))
	var fwd: Vector3 = _player.global_basis.z
	_set_text(_hdg, "HDG %03d" % int(wrapf(rad_to_deg(atan2(fwd.x, fwd.z)), 0.0, 360.0)))
	_set_text(_gforce, "%.1f G" % snap.get("load_factor", 1.0))
	_set_text(_score_lb, _score.banner())
	var st: Dictionary = _weapons.get_state() if _weapons != null else {}
	_set_text(_ammo_lb, "GUN %d  MSL %d  FLR %d" % [st.get("gun_ammo", 0), st.get("missiles", 0), st.get("flares", 0)])
	var thr: float = snap.get("throttle", 0.0)
	var bw := _thr_bg.size.x * clampf(thr, 0.0, 1.0)
	if absf(_thr_bar.size.x - bw) > 0.6:
		_thr_bar.size = Vector2(bw, 6)
	_set_text(_afb_tag, "AFB" if snap.get("afterburner", false) else "")
	# 告警优先级:MISSILE > STALL
	var missile_warn := false
	for e in get_tree().get_nodes_in_group("enemies"):
		if is_instance_valid(e) and e.get("missile_incoming"):
			missile_warn = true
			break
	if get_tree().paused:
		_set_text(_warn_lb, "PAUSED")
		_warn_lb.add_theme_color_override("font_color", ICE)
	elif missile_warn:
		_set_text(_warn_lb, "MISSILE")
		_warn_lb.add_theme_color_override("font_color", RED)
	elif snap.get("stall", false):
		_set_text(_warn_lb, "STALL")
		_warn_lb.add_theme_color_override("font_color", AMBER)
	else:
		_set_text(_warn_lb, "")
