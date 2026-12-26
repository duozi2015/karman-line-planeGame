# res://scripts/hud/hud.gd
## T10 玻璃 HUD v1(design.md §7 画风):冰蓝=状态 · 琥珀=警告 · 红=威胁。
##   左下:IAS 大数字 + 油门条 + 加力标签,右侧是导弹弹种面板(当前弹种 / 备弹 / 其余弹种;2026-12-26 导弹分型)
##   右下:ALT/HDG/G + 雷达小图
##   左上:评分与余弹 | 顶部中央:STALL/LOCK/MISSILE 告警 | 中央:大空心圆(状态色,见 reticle_logic.gd)/目标框
##   "被锁定 / 导弹来袭"只从 combat/threat.gd 读(以前读的是敌机的 missile_incoming,方向反了)
##   底部:无线电文本行
## 性能纪律:文本 diff 后才写(≤10Hz),动画只用 transform;绘制层每帧 queue_redraw。

extends CanvasLayer

const ScoreScript = preload("res://scripts/core/score.gd")
const ADIScript = preload("res://scripts/core/adi.gd")
const RadarLogic = preload("res://scripts/hud/radar_logic.gd")
const BodyKin = preload("res://scripts/combat/body_kin.gd")
const OrbitS = preload("res://scripts/core/orbit.gd")
const FlareVisualScript = preload("res://scripts/fx/flare_visual.gd")
const Threat = preload("res://scripts/combat/threat.gd")
const ReticleLogic = preload("res://scripts/hud/reticle_logic.gd")
const MissileDefs = preload("res://scripts/core/missile_defs.gd")

const RETICLE_R := 64.0           # 中央圆环半径(720p 基准,直径 128;按分辨率等比缩放)

# 左下角导弹弹种面板(像素,和其余面板一样不随分辨率缩放;版式重做在 M3)
const MSL_PANEL_X := 226.0        # 紧挨速度面板(26 + 190)右边留 10px
const MSL_PANEL_W := 270.0        # 右边到 496:不压到底部中央的无线电面板(从 500 起)
const MSL_PANEL_H := 96.0         # 和速度面板同高
const MSL_BG := Color(0.03, 0.06, 0.11, 0.58)   # 比其余面板更暗:小字压在明亮的地形 / 云上也要读得出
const MSL_MARGIN := 26.0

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
var _adi: Control          # 姿态球(底部中央)
var _alt_tape: Control     # 左高度带
var _spd_tape: Control     # 右速度带
var _region_lb: Label      # 区段/马赫
var _msl: Control          # 左下角导弹弹种面板
var _hit_t := 0.0
var _hit_big := false
var _radio_t := 0.0
var _text_t := 0.0
var _cache := {}
var _q_held_at_pause := false     # 暂停那一刻 Q 已经被按着(它是偏航键):这一次按住不算"退回主菜单"
var _space_hinted := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS   # 暂停时仍能显示与解除
	add_to_group("hud")                        # 无线电播报、结算广播都是 call_group("hud", …):
	                                          # 以前没进分组,"FOX 2""SPLASH ONE" 这些从来没上过屏
	_player = get_node_or_null(player_path) as Node3D
	_weapons = get_node_or_null(weapons_path) as Node
	if _weapons != null and _weapons.has_signal("target_hit"):
		_weapons.target_hit.connect(_on_target_hit)
		_weapons.target_killed.connect(_on_target_killed)
		_weapons.fired_missile.connect(_on_missile)
		_weapons.flare_deployed.connect(_on_flare)
		if _weapons.has_signal("missile_selected"):
			_weapons.missile_selected.connect(_on_missile_selected)
			_weapons.missile_guidance_lost.connect(_on_guidance_lost)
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


## msl = 发射的弹种。发射后不用管的(红外)是 FOX 2;ATM-02N 要保持锁定到命中(FOX 1 · HOLD LOCK)
func _on_missile(_node: Node, msl: String) -> void:
	_score.register_missile()
	if bool(MissileDefs.get_def(msl).get("keep_lock", false)):
		get_tree().call_group("radio", "say", "FOX 1 - HOLD LOCK")
	else:
		get_tree().call_group("radio", "say", "FOX 2")


func _on_missile_selected(msl: String) -> void:
	get_tree().call_group("radio", "say", "MSL " + msl)


## 需要保持锁定的导弹出了锁定范围:打断播报(之后它只直飞,不会再接上)
func _on_guidance_lost(_msl_name: String) -> void:
	get_tree().call_group("radio", "say", "GUIDANCE LOST", true)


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
	# 锚在下边的面板向上生长、锚在右边的向左生长。以前一律向右下生长:左下 / 右下两个面板的位置只留了 26px 边距,
	# 面板本体整个长到屏幕外(左下角的速度面板只露出顶上一截,右下角的高度 / 航向面板完全看不见)
	if pos_anchor == Control.PRESET_BOTTOM_LEFT or pos_anchor == Control.PRESET_BOTTOM_RIGHT:
		p.grow_vertical = Control.GROW_DIRECTION_BEGIN
	if pos_anchor == Control.PRESET_BOTTOM_RIGHT:
		p.grow_horizontal = Control.GROW_DIRECTION_BEGIN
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
	# 左下、速度面板右侧:导弹弹种面板(P 键切换的当前弹种)
	_msl = Control.new()
	_msl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_msl.draw.connect(_draw_missiles)
	root.add_child(_msl)
	_msl.anchor_left = 0.0
	_msl.anchor_right = 0.0
	_msl.anchor_top = 1.0
	_msl.anchor_bottom = 1.0
	_msl.offset_left = MSL_PANEL_X
	_msl.offset_right = MSL_PANEL_X + MSL_PANEL_W
	_msl.offset_top = -MSL_MARGIN - MSL_PANEL_H
	_msl.offset_bottom = -MSL_MARGIN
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
	# —— 姿态球(底部中央):显式锚点+偏移,不用 position(语义易踩坑) ——
	_adi = Control.new()
	_adi.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_adi.draw.connect(_draw_adi)
	root.add_child(_adi)
	_adi.anchor_left = 0.5
	_adi.anchor_right = 0.5
	_adi.anchor_top = 1.0
	_adi.anchor_bottom = 1.0
	_adi.offset_left = -110
	_adi.offset_right = 110
	_adi.offset_top = -270
	_adi.offset_bottom = -50
	# —— 左高度带 / 右速度带(垂直居中) ——
	_alt_tape = Control.new()
	_alt_tape.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_alt_tape.draw.connect(_draw_alt_tape)
	root.add_child(_alt_tape)
	_alt_tape.anchor_top = 0.5
	_alt_tape.anchor_bottom = 0.5
	_alt_tape.anchor_left = 0.0
	_alt_tape.anchor_right = 0.0
	_alt_tape.offset_left = 28
	_alt_tape.offset_right = 120
	_alt_tape.offset_top = -170
	_alt_tape.offset_bottom = 170
	_spd_tape = Control.new()
	_spd_tape.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_spd_tape.draw.connect(_draw_spd_tape)
	root.add_child(_spd_tape)
	_spd_tape.anchor_left = 1.0
	_spd_tape.anchor_right = 1.0
	_spd_tape.anchor_top = 0.5
	_spd_tape.anchor_bottom = 0.5
	_spd_tape.offset_left = -122
	_spd_tape.offset_right = -10
	_spd_tape.offset_top = -170
	_spd_tape.offset_bottom = 170
	# —— 区段/马赫(右速度带下方) ——
	_region_lb = _label(root, 12, AMBER, F_MONO)
	_region_lb.anchor_left = 1.0
	_region_lb.anchor_right = 1.0
	_region_lb.anchor_top = 0.5
	_region_lb.anchor_bottom = 0.5
	_region_lb.offset_left = -180
	_region_lb.offset_right = -20
	_region_lb.offset_top = 178
	_region_lb.offset_bottom = 220
	_region_lb.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT


# ---------- 绘制 ----------

func _draw_reticle() -> void:
	if _reticle == null:
		return
	var c := _reticle.size / 2.0
	# 中央大空心圆:默认蓝 · 锁定中橙(弧长 = 锁定进度) · 锁定后红 · 被锁定红闪 · 导弹脱靶绿 2 秒
	var ui := minf(_reticle.size.x, _reticle.size.y) / 720.0        # 以 720p 为基准等比缩放
	var state := _reticle_state()
	var col := ReticleLogic.color_of(state, Time.get_ticks_msec() / 1000.0)
	if state == ReticleLogic.State.MISS:
		col.a *= ReticleLogic.miss_alpha(_since_miss())
	var r := RETICLE_R * ui
	var w := 3.5 * ui
	if state == ReticleLogic.State.FLASH:
		w *= 1.25                          # 被锁定时加粗
	if _hit_t > 0.0:
		# 命中 / 击杀反馈:圆环闪白(击杀更粗)。红色只留给锁定和威胁
		col = Color.WHITE
		if _hit_big:
			w *= 1.8
	_reticle.draw_arc(c, r, 0.0, TAU, 96, Color(col.r, col.g, col.b, col.a * 0.28), w)
	if state == ReticleLogic.State.LOCKING:
		# 从正上方顺时针扫过 progress 那么长的一段
		var sweep: float = TAU * clampf(_own_lock_progress(), 0.0, 1.0)
		_reticle.draw_arc(c, r, -PI / 2.0, -PI / 2.0 + sweep, 96, col, w + 1.5 * ui)
	else:
		_reticle.draw_arc(c, r, 0.0, TAU, 96, col, w)
	# 目标框 + 锁定环
	if _weapons == null:
		return
	var tgt: Node3D = _weapons.get_target()
	var cam := get_viewport().get_camera_3d()
	if tgt == null or cam == null:
		return
	var tp := tgt.global_position
	var d := _player.global_position.distance_to(tp) if _player != null else 0.0
	var box := clampf(2600.0 / maxf(d, 1.0), 14.0, 64.0)
	var locked: bool = _weapons.get_state().get("lock_progress", 0.0) >= 1.0
	var bcol := AMBER if not locked else RED
	var dist_txt: String = ("%d m" % int(d)) if d < 10000.0 else ("%.1f km" % (d / 1000.0))
	# 接近速度:相对速度沿视线的分量(正 = 在接近)。太空里敌我都是几 km/s 的轨道速度,只有相对速度有意义
	var vc := 0.0
	if _player != null:
		var to_t: Vector3 = tp - _player.global_position
		if to_t.length_squared() > 1.0:
			vc = (BodyKin.velocity_of(tgt) - BodyKin.velocity_of(_player)).dot(to_t.normalized())
	var sp := cam.unproject_position(tp)
	var vs: Vector2 = _reticle.size
	if cam.is_position_behind(tp) or sp.x < 0.0 or sp.y < 0.0 or sp.x > vs.x or sp.y > vs.y:
		_draw_target_arrow(tp, bcol, dist_txt, ui)      # 目标在画面外 / 身后:贴边箭头(以前直接不画)
		return
	_reticle.draw_rect(Rect2(sp - Vector2(box, box) / 2.0, Vector2(box, box)), bcol, false, 1.4)
	# 角括号
	var corners := [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]
	for k in 4:
		var dir: Vector2 = Vector2(corners[k].x, corners[k].y).normalized()
		var corner := sp + dir * box * 0.5
		_reticle.draw_line(corner, corner - dir * box * 0.3, bcol, 1.6)
	# 距离 + 接近速度
	_reticle.draw_string(F_MONO, sp + Vector2(box * 0.6, 0), dist_txt,
			HORIZONTAL_ALIGNMENT_LEFT, 110, 11, ICE_DIM)
	_reticle.draw_string(F_MONO, sp + Vector2(box * 0.6, 13), "VC %+d" % int(vc),
			HORIZONTAL_ALIGNMENT_LEFT, 110, 11, ICE_DIM)


## 目标在画面外(或在身后):贴着屏幕边画一个箭头指向它,旁边标距离。
## 太空里是六自由度、目标多半不在视野里 —— 以前遇到这种情况什么都不画,掉个头就找不到人了
func _draw_target_arrow(tp: Vector3, col: Color, txt: String, ui: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	# 目标在相机坐标系里的方向:相机看 −Z,屏幕右 = 相机 +X,屏幕下 = 相机 −Y
	var rel: Vector3 = cam.global_basis.transposed() * (tp - cam.global_position)
	var a := Vector2(rel.x, -rel.y)
	if a.length_squared() < 1.0e-6:
		a = Vector2(0.0, 1.0)                      # 正后方:箭头朝下(拉杆 / 推杆掉头)
	a = a.normalized()
	var vs: Vector2 = _reticle.size
	var half: Vector2 = vs / 2.0 - Vector2(54.0 * ui, 54.0 * ui)
	var kx: float = half.x / absf(a.x) if absf(a.x) > 1.0e-4 else INF
	var ky: float = half.y / absf(a.y) if absf(a.y) > 1.0e-4 else INF
	var p: Vector2 = vs / 2.0 + a * minf(kx, ky)
	var tip: Vector2 = p + a * (14.0 * ui)
	var side: Vector2 = Vector2(-a.y, a.x) * (9.0 * ui)
	var back: Vector2 = p - a * (6.0 * ui)
	_reticle.draw_colored_polygon(PackedVector2Array([tip, back + side, back - side]), col)
	_reticle.draw_string(F_MONO, p - a * (13.0 * ui) + Vector2(-40.0, 16.0 * ui), txt,
			HORIZONTAL_ALIGNMENT_CENTER, 80.0, 11, ICE_DIM)


func _own_lock_progress() -> float:
	if _weapons == null:
		return 0.0
	return float(_weapons.get_state().get("lock_progress", 0.0))


func _since_miss() -> float:
	return Threat.since_miss(get_tree())


func _reticle_state() -> int:
	var can_fire := false
	if _weapons != null:
		can_fire = int(_weapons.get_state().get("lock_phase", 0)) == 2      # WeaponSystem.LockPhase.LOCKED
	return ReticleLogic.decide(_own_lock_progress(), can_fire, Threat.inbound_count(get_tree()),
			Threat.being_locked(get_tree()), _since_miss())


## 当前圆环状态(ReticleLogic.State):冒烟 / 截图工具读
func reticle_state() -> int:
	return _reticle_state()


func _draw_radar() -> void:
	if _radar == null or _player == null:
		return
	var c := _radar.size / 2.0
	var r := minf(c.x, c.y) - 4.0
	_radar.draw_arc(c, r, 0, TAU, 40, GLASS_LINE, 1.0)
	_radar.draw_arc(c, r * 0.5, 0, TAU, 32, Color(GLASS_LINE.r, GLASS_LINE.g, GLASS_LINE.b, 0.5), 1.0)
	# 本机朝上、右在右。(以前是镜像的:右翼一侧的目标画在左边,正前方的画在下方)
	var fwd: Vector3 = _player.global_basis.z
	for e in get_tree().get_nodes_in_group("enemies"):
		if not is_instance_valid(e) or (e.has_method("is_dead") and e.is_dead()):
			continue
		var rel: Vector3 = e.global_position - _player.global_position
		var b: Vector2 = RadarLogic.project(rel, fwd, RadarLogic.RANGE_M)
		if not b.is_finite():
			continue
		var p := c + Vector2(b.x, -b.y) * r          # 小图坐标 y 向上,屏幕 y 向下
		var col := AMBER if (e == _weapons.get_target() if _weapons != null else false) else ICE_DIM
		_radar.draw_circle(p, 3.0, col)
	# 本机点
	_radar.draw_circle(c, 3.0, Color.WHITE)


## 左下角导弹弹种面板:大字是当前弹种,右边一格一发(实心 = 还在,空心 = 打掉了),下面一行是定位 / 射程 / 锁定锥,
## 再下面是按 P 能换到的其余弹种和它们的余量。在途的 ATM-02N 在最下面提示"保持锁定 / 引导已丢失"。
## 备弹用实心 / 空心区分而不只靠颜色;当前弹种用亮色 + 白字,其余的压暗。
func _draw_missiles() -> void:
	var bg := _glass()
	bg.bg_color = MSL_BG
	_msl.draw_style_box(bg, Rect2(Vector2.ZERO, _msl.size))
	var st: Dictionary = _weapons.get_state() if _weapons != null else {}
	var rows: Array = st.get("missile_rows", [])
	var x := 14.0
	var cur: Dictionary = {}
	for r in rows:
		if bool(r["current"]):
			cur = r
	var lost := false
	var guiding := false
	for f in st.get("msl_inflight", []):
		if bool(f.get("keep_lock", false)):
			if bool(f.get("lost", false)):
				lost = true
			else:
				guiding = true
	if not cur.is_empty():
		var name: String = str(cur["name"])
		# 左侧的亮色竖条:这一行是当前弹种
		_msl.draw_rect(Rect2(0.0, 10.0, 3.0, 26.0), ICE)
		_msl.draw_string(F_ORBITRON, Vector2(x, 30.0), name, HORIZONTAL_ALIGNMENT_LEFT, 170, 20, Color.WHITE)
		var maxn := int(cur["max"])
		var left := int(cur["ammo"])
		var px: float = _msl.size.x - 14.0 - maxn * 17.0
		for i in maxn:
			var rect := Rect2(px + i * 17.0, 13.0, 12.0, 17.0)
			if i < left:
				_msl.draw_rect(rect, ICE)
			else:
				_msl.draw_rect(rect, ICE_DIM, false, 1.0)
		# 定位 · 射程 · 锁定锥(· 要保持锁定)
		var detail: String = "%s  RNG %s  %d deg" % [str(cur["role"]), MissileDefs.range_text(name), int(cur["fov"])]
		if bool(cur["keep_lock"]):
			detail += "  HOLD LOCK"
		_msl.draw_string(F_MONO, Vector2(x, 48.0), detail, HORIZONTAL_ALIGNMENT_LEFT, 244, 12, ICE)
	var others := ""
	for r in rows:
		if not bool(r["current"]):
			others += "%s x%d   " % [str(r["name"]), int(r["ammo"])]
	if others == "":
		others = "NO OTHER TYPE"
	_msl.draw_string(F_MONO, Vector2(x, 65.0), "P>NEXT  " + others.strip_edges(), HORIZONTAL_ALIGNMENT_LEFT, 244, 12, ICE_DIM)
	# 在途的、需要保持锁定的导弹:引导中 / 已丢失(丢了就只直飞,不会再接上)
	if lost:
		_msl.draw_string(F_MONO, Vector2(x, 83.0), "GUIDANCE LOST", HORIZONTAL_ALIGNMENT_LEFT, 244, 12, RED)
	elif guiding:
		_msl.draw_string(F_MONO, Vector2(x, 83.0), "GUIDING - KEEP TARGET IN CONE", HORIZONTAL_ALIGNMENT_LEFT, 244, 12, ICE)


# ---------- 每帧更新 ----------

func _set_text(lb: Label, s: String) -> void:
	if lb != null and lb.text != s:
		lb.text = s


func _process(delta: float) -> void:
	if Input.is_action_just_pressed("pause"):
		var p := not get_tree().paused
		get_tree().paused = p
		_q_held_at_pause = Input.is_key_pressed(KEY_Q)
	# Q 现在是偏航键(2026-12-26):按着 Q 转头时按下暂停,不能被当成"退回主菜单" —— 只认暂停之后才按下的 Q
	if get_tree().paused and Input.is_key_pressed(KEY_Q) and not _q_held_at_pause:
		get_tree().paused = false
		get_tree().change_scene_to_file("res://scenes/main_menu.tscn")
		return
	if _reticle != null:
		_reticle.queue_redraw()
	if _radar != null:
		_radar.queue_redraw()
	if _adi != null:
		_adi.queue_redraw()
	if _alt_tape != null:
		_alt_tape.queue_redraw()
	if _spd_tape != null:
		_spd_tape.queue_redraw()
	if _msl != null:
		_msl.queue_redraw()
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
	var alt_m: float = snap.get("altitude_m", 0.0)
	var spd_now: float = snap.get("speed_ms", 0.0)
	var in_space: bool = bool(snap.get("space", false))
	if in_space:
		# 太空:大数字是机动速度(真正由你控制的那个,0 ~ 800m/s),高度用 km。
		# 以前这里报的是表速(太空里恒为 0)和英尺(同步轨道是 1.2 亿英尺)
		_set_text(_ias, "%d M/S" % int(snap.get("maneuver_speed_ms", 0.0)))
		_set_text(_alt, "%d KM" % int(alt_m / 1000.0))
	else:
		_set_text(_ias, "%d KT" % int(snap.get("ias_ms", 0.0) * 1.94384))
		_set_text(_alt, ("%d KM" % int(alt_m / 1000.0)) if alt_m >= 20000.0 else ("%d FT" % int(alt_m * 3.28084)))
	var fwd: Vector3 = _player.global_basis.z
	_set_text(_hdg, "HDG %03d" % int(RadarLogic.heading_deg(fwd)))
	_set_text(_gforce, "%.1f G" % snap.get("load_factor", 1.0))
	_set_text(_score_lb, _score.banner())
	var st: Dictionary = _weapons.get_state() if _weapons != null else {}
	if _region_lb != null:
		if in_space:
			_set_text(_region_lb, "%s\nORB %.2f KM/S" % [OrbitS.region_name(Vector3(0, alt_m, 0)),
					snap.get("orbital_speed_ms", 0.0) / 1000.0])
		else:
			_set_text(_region_lb, "%s\n%s" % [OrbitS.region_name(Vector3(0, alt_m, 0)),
					("M%.2f" % (spd_now / 340.0)) if alt_m < 20000.0 else ("VAC %.2fkm" % (alt_m / 1000.0))])
	if in_space and not _space_hinted:
		_space_hinted = true
		get_tree().call_group("radio", "say", "ORBIT MODE: Q/E YAW, X BRAKE", true)
	_set_text(_ammo_lb, "GUN %d  MSL %d  FLR %d" % [st.get("gun_ammo", 0), st.get("missiles", 0), st.get("flares", 0)])
	var thr: float = snap.get("throttle", 0.0)
	var bw := _thr_bg.size.x * clampf(thr, 0.0, 1.0)
	if absf(_thr_bar.size.x - bw) > 0.6:
		_thr_bar.size = Vector2(bw, 6)
	_set_text(_afb_tag, "SPRINT" if snap.get("sprint", false) else ("AFB" if snap.get("afterburner", false) else ""))
	# 告警优先级:MISSILE(导弹在追我) > LOCK(有敌机在锁定我) > STALL
	# 以前查的是敌机的 missile_incoming —— 那是"我的导弹在追敌机":自己一发射,座舱里就亮"MISSILE"
	var inbound := Threat.inbound_count(get_tree())
	if get_tree().paused:
		_set_text(_warn_lb, "PAUSED")
		_warn_lb.add_theme_color_override("font_color", ICE)
	elif inbound > 0:
		_set_text(_warn_lb, "MISSILE")
		_warn_lb.add_theme_color_override("font_color", RED)
	elif Threat.alarm(get_tree()):
		_set_text(_warn_lb, "LOCK")
		_warn_lb.add_theme_color_override("font_color", RED)
	elif snap.get("stall", false):
		_set_text(_warn_lb, "STALL")
		_warn_lb.add_theme_color_override("font_color", AMBER)
	else:
		_set_text(_warn_lb, "")


# ---------- T-space:姿态球 / 高度带 / 速度带 ----------

func _draw_adi() -> void:
	if _adi == null or _player == null:
		return
	var r := 92.0
	var c := _adi.size / 2.0
	var fwd: Vector3 = _player.global_basis.z
	var up := Vector3.UP
	var pitch := rad_to_deg(asin(clampf(fwd.dot(up), -1, 1)))
	# 右翼矢量 = −basis.x(机体是右手系:+Z 机头、+Y 朝上,右翼在 −X;以前把 +X 当成了右翼)
	var right: Vector3 = -_player.global_basis.x
	var flat_f := Vector3(fwd.x, 0, fwd.z).normalized()
	var flat_r := Vector3(right.x, 0, right.z).normalized()
	# 这里的 roll 是姿态球内容的屏幕旋转角(顺时针为正):右坡度时看到的地平线是逆时针的("/"),
	# 所以 roll = asin(右翼·上) 在右坡度为负。数值和以前的写法完全一样,只是不再依赖"+X 是右翼"。
	var roll := rad_to_deg(asin(clampf(right.dot(up), -1.0, 1.0)))
	var L: Dictionary = ADIScript.layout(pitch, roll, r)
	# 外壳
	_adi.draw_arc(c, r + 4, 0, TAU, 48, GLASS_LINE, 2.0)
	# 球内容随滚转旋转
	_adi.draw_set_transform(c, deg_to_rad(roll), Vector2.ONE)
	var H: float = L["H"]
	# 天空/地面半区(裁到圆):近似用大矩形+圆弧遮罩不可行,改画扇形拼接
	var ga: Array = L["ground_arc"]
	if ga.is_empty():
		var all_ground: bool = absf(H) >= r
		var gcol := Color(0.42, 0.31, 0.17, 0.9)
		var scol := Color(0.52, 0.72, 0.95, 0.85)
		# draw_set_transform 已把坐标系平移到球心,之后的顶点都以球心为原点 —— 再加 c 就画到球外去了
		# (曾表现为屏幕底部偏右多出一个棕色半圆,球里却没有地面区)
		_adi.draw_circle(Vector2.ZERO, r, gcol if all_ground and H > 0 else scol)
	else:
		var a0: float = ga[0]
		var a1: float = ga[1]
		var pts := PackedVector2Array()
		pts.append(Vector2.ZERO)   # 球心即原点(见上)
		var steps := 40
		for k in steps + 1:
			var a: float = a0 + (a1 - a0) * k / steps
			pts.append(Vector2(cos(a), sin(a)) * r)
		_adi.draw_colored_polygon(pts, Color(0.42, 0.31, 0.17, 0.9))
	# 地平线 + 俯仰梯(球系,随滚转)
	_adi.draw_line(L["line"][0], L["line"][1], Color.WHITE, 2.0)
	for m in L["marks"]:
		var y: float = float(m["y"])
		var w := 26.0 if int(m["deg"]) % 20 == 10 else 40.0
		_adi.draw_line(Vector2(-w, y), Vector2(w, y), Color(1, 1, 1, 0.75), 1.2)
		_adi.draw_string(F_MONO, Vector2(w + 4, y + 4), str(absi(int(m["deg"]))), HORIZONTAL_ALIGNMENT_LEFT, 30, 10, Color(1, 1, 1, 0.6))
	_adi.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# 固定机翼符号(琥珀)
	_adi.draw_line(c + Vector2(-34, 0), c + Vector2(-10, 0), AMBER, 3.0)
	_adi.draw_line(c + Vector2(10, 0), c + Vector2(34, 0), AMBER, 3.0)
	_adi.draw_circle(c + Vector2(0, 0), 3.5, AMBER)
	# 滚转刻度(顶部弧)
	for tick in [-60.0, -45.0, -30.0, -15.0, 0.0, 15.0, 30.0, 45.0, 60.0]:
		var a2 := deg_to_rad(tick) - PI / 2.0
		var p0 := c + Vector2(cos(a2), sin(a2)) * (r - 2)
		var p1 := c + Vector2(cos(a2), sin(a2)) * (r - (12 if absi(int(tick)) % 45 == 0 else 7))
		_adi.draw_line(p0, p1, ICE_DIM, 1.4)


func _draw_alt_tape() -> void:
	if _alt_tape == null or _player == null:
		return
	var sz := _alt_tape.size
	var cx := 54.0
	var mid := sz.y / 2.0
	var px_per_km := 30.0
	var snap_a: Dictionary = _player.get_snapshot()
	var alt_km: float = float(snap_a.get("altitude_m", _player.global_position.y)) / 1000.0   # master 高度(rebase 安全)
	# 刻度单位:万公里级(月球以远)切到 Mm,否则 6 位标签塞不进刻度带
	var unit_km := 1000.0 if alt_km >= 10000.0 else 1.0
	var shown: float = alt_km / unit_km
	_alt_tape.draw_line(Vector2(cx, 0), Vector2(cx, sz.y), GLASS_LINE, 1.2)
	var first := int(floor(shown - sz.y / 2.0 / px_per_km))
	var last := int(ceil(shown + sz.y / 2.0 / px_per_km))
	for k in range(first, last + 1):
		if k < 0:
			continue
		var y: float = mid + (float(k) - shown) * px_per_km
		var major := k % 5 == 0
		_alt_tape.draw_line(Vector2(cx - (12 if major else 6), y), Vector2(cx, y), ICE_DIM, 1.2)
		# 整刻度标签不许压到当前值框上(高度恰好过整刻度时曾叠成 "30 300.0")
		if major and absf(y - mid) > 14.0:
			_alt_tape.draw_string(F_MONO, Vector2(cx - 66, y + 4), "%d" % k, HORIZONTAL_ALIGNMENT_LEFT, 44, 11, ICE_DIM)
	# 卡门线标记(100km)
	var ky := mid + (100.0 / unit_km - shown) * px_per_km
	if ky > -20 and ky < sz.y + 20:
		_alt_tape.draw_line(Vector2(cx - 46, ky), Vector2(cx + 12, ky), AMBER, 1.6)
		_alt_tape.draw_string(F_MONO, Vector2(cx - 46, ky - 5), "KARMAN 100", HORIZONTAL_ALIGNMENT_LEFT, 100, 10, AMBER)
	# 当前值框
	_alt_tape.draw_polygon(
		PackedVector2Array([Vector2(cx - 56, mid - 12), Vector2(cx + 6, mid - 12), Vector2(cx + 6, mid + 12), Vector2(cx - 56, mid + 12)]),
		PackedColorArray([GLASS_BG]))
	_alt_tape.draw_string(F_ORBITRON, Vector2(cx - 50, mid + 5), "%4.1f" % shown, HORIZONTAL_ALIGNMENT_LEFT, 60, 15, Color.WHITE)


func _draw_spd_tape() -> void:
	if _spd_tape == null or _player == null:
		return
	var snap: Dictionary = _player.get_snapshot()
	var spd: float = snap.get("speed_ms", 0.0)
	var sz := _spd_tape.size
	var cx := 56.0
	var mid := sz.y / 2.0
	# 4km/s 以上(太空冲刺)改用 km/s:1km/s = 40px、每 1km/s 一格;否则 50m/s 一格的刻度会糊成一片、数字有五六位
	var ks := spd >= 4000.0
	var shown := spd / 1000.0 if ks else spd
	var px_per := 40.0 if ks else 0.26   # 每单位像素(m/s 或 km/s)
	var n_step := 1 if ks else 50
	var major_every := 2 if ks else 100
	var half := sz.y / 2.0 / px_per
	_spd_tape.draw_line(Vector2(cx, 0), Vector2(cx, sz.y), GLASS_LINE, 1.2)
	var first := int(floor((shown - half) / float(n_step)) * n_step)
	var last := int(ceil((shown + half) / float(n_step)) * n_step)
	var k := first
	while k <= last:
		var y: float = mid + (float(k) - shown) * px_per
		var major := k % major_every == 0
		_spd_tape.draw_line(Vector2(cx, y), Vector2(cx + (12 if major else 6), y), ICE_DIM, 1.2)
		if major:
			_spd_tape.draw_string(F_MONO, Vector2(cx + 16, y + 4), str(k), HORIZONTAL_ALIGNMENT_LEFT, 44, 11, ICE_DIM)
		k += n_step
	# 当前值框
	var box := 64.0 if ks else 60.0
	_spd_tape.draw_polygon(
		PackedVector2Array([Vector2(cx - 6, mid - 12), Vector2(cx + box, mid - 12), Vector2(cx + box, mid + 12), Vector2(cx - 6, mid + 12)]),
		PackedColorArray([GLASS_BG]))
	if ks:
		_spd_tape.draw_string(F_ORBITRON, Vector2(cx, mid + 5), "%3.1f" % shown, HORIZONTAL_ALIGNMENT_LEFT, box, 15, Color.WHITE)
		_spd_tape.draw_string(F_MONO, Vector2(cx, mid + 25), "KM/S", HORIZONTAL_ALIGNMENT_LEFT, 44, 10, ICE_DIM)
	else:
		_spd_tape.draw_string(F_ORBITRON, Vector2(cx, mid + 5), "%4.0f" % spd, HORIZONTAL_ALIGNMENT_LEFT, box, 15, Color.WHITE)
