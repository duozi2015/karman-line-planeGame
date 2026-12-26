# res://scripts/core/weapon_system.gd
## 玩家武器系统（纯逻辑可测）：机炮热量 / 弹量、按弹种的导弹备弹与锁定、导弹发射、热焰 / 铝箔。
## 命中判定在场景层做射线 / 命中体；在途导弹的推进也在场景层（挂载），这里只管发射之前。
## 目标以 Dictionary 传入：{position: Vector3, velocity: Vector3, alive: bool}
##
## 导弹分型（用户 2026-12-26 指定，型号表在 missile_defs.gd）：
##   大气层 ATM-01N / ATM-01P / ATM-02N，太空 SPA-01N / SPA-01P，各自只能在自己的战场用；
##   P 键（action "missile_next"）在本战场的弹种之间循环。锁定锥、射程、备弹、锁定时间都按弹种走。
##   "射程"一个数管三件事：锁定距离上限、发射时目标必须在这个距离内、导弹最多飞这么远。
##   ATM-02N 发射后必须保持锁定：在途时由挂载每一步调 in_lock_zone() 问"目标还在不在锥内"，不在就断引导。

class_name WeaponSystem
extends RefCounted

const MissileState = preload("res://scripts/core/missile.gd")
const MissileDefs = preload("res://scripts/core/missile_defs.gd")

enum LockPhase { NONE, SEARCHING, LOCKED }

const GUN_RATE := 15.0        # 发/秒
const GUN_HEAT_PER_SHOT := 0.05
const GUN_HEAT_COOL := 0.25   # 冷却速率 /s
const GUN_OVERHEAT := 1.0     # 过热阈值
const GUN_RESET := 0.6        # 过热后冷却到此值才可再射
const LOCK_MIN_DIST := 10.0   # m：比这更近的不算锁定（目标在自己身上 / 刚出膛）
const LOCK_EDGE_SLOWDOWN := 0.35   # 目标在射程边时锁定速度降到 (1 − 这个数)
const LOCK_LOSE_RATE := 0.9   # 出了锁定范围后锁定进度每秒衰减多少（相对该弹种的锁定时间）
const CM_COOLDOWN := 1.5      # 干扰弹共用冷却 s

var gun_ammo := 3000
var gun_heat := 0.0
var gun_overheated := false
var gun_shot_timer := 0.0

var ammo: Dictionary = {}             # 弹种名 → 剩余。各弹种独立记账，换战场再回来还是那些
var current := ""                    # 当前弹种名
var lock_phase := LockPhase.NONE
var lock_progress := 0.0
var missiles: Array = []              # 发射出来的导弹在这里交接：挂载取走它去推进 / 画

var space := false                    # 当前在太空（挂载每帧按飞行模型设置）：决定可选弹种，并让导弹继承本机速度
var missile_frame: Vector3 = Vector3.ZERO   # 发射者的速度：太空里的导弹继承它

var flare_count := 30
var chaff_count := 20
var cm_cooldown := 0.0


func _init() -> void:
	for mn in MissileDefs.DEFS:
		ammo[mn] = int(MissileDefs.DEFS[mn]["ammo"])
	current = MissileDefs.ORDER[MissileDefs.REGIME_ATMO][0]


func regime() -> String:
	return MissileDefs.REGIME_SPACE if space else MissileDefs.REGIME_ATMO


## 按所在战场切换（每帧由挂载调用）。太空里记住发射者速度，发射时交给导弹继承；
## 当前弹种在这个战场用不了（跨过卡门线了）就换成这边第一种还有弹的
func set_regime(in_space: bool, launcher_vel: Vector3) -> void:
	var changed := in_space != space
	space = in_space
	missile_frame = launcher_vel if in_space else Vector3.ZERO
	if changed or not MissileDefs.available(current, regime()):
		_select_first_loaded(regime())


func current_def() -> Dictionary:
	return MissileDefs.get_def(current)


## 目标此刻在不在"机头前方的锁定锥 + 射程"里。锁定用它，ATM-02N 在途时保持引导也用它（静态：挂载按导弹自己的参数问）
static func in_lock_zone(pos: Vector3, fwd: Vector3, target: Dictionary, fov_deg: float, rng: float) -> bool:
	if not bool(target.get("alive", false)):
		return false
	var to_t: Vector3 = (target.get("position", pos) as Vector3) - pos
	var dist := to_t.length()
	if dist <= LOCK_MIN_DIST or dist > rng or fwd.length_squared() < 1.0e-12:
		return false
	return rad_to_deg(fwd.normalized().angle_to(to_t / dist)) <= fov_deg


func update(delta: float, launcher_pos: Vector3, launcher_fwd: Vector3, target: Dictionary) -> void:
	gun_shot_timer = maxf(gun_shot_timer - delta, 0.0)
	if gun_heat > 0.0:
		gun_heat = maxf(gun_heat - GUN_HEAT_COOL * delta, 0.0)
		if gun_overheated and gun_heat <= GUN_RESET:
			gun_overheated = false
	cm_cooldown = maxf(cm_cooldown - delta, 0.0)

	_update_lock(delta, launcher_pos, launcher_fwd, target)


## 锁定进度按当前弹种算。目标在锥内：锥心、贴脸锁得最快（= 这个弹种的 lock_time），
## 越靠锥边、越接近射程越慢（锥边 50%、射程边 65%，最差约为标称时间的 3 倍）。出了锥 / 射程：进度衰减到 0 就丢锁定。
func _update_lock(delta: float, pos: Vector3, fwd: Vector3, target: Dictionary) -> void:
	var d := current_def()
	if d.is_empty():
		lock_progress = 0.0
		lock_phase = LockPhase.NONE
		return
	var rng := float(d["range"])
	var fov := float(d["fov_deg"])
	var lock_time := float(d["lock_time"])
	var to_t: Vector3 = (target.get("position", pos) as Vector3) - pos
	var dist := to_t.length()
	var rate: float
	if in_lock_zone(pos, fwd, target, fov, rng):
		var angle_deg := rad_to_deg(fwd.normalized().angle_to(to_t / dist))
		# 偏离机头线性变慢:锥边 50%(第一版用平方根,偏离 38° 的中距弹要 7 秒多才锁上,等于锥角写了 40° 却用不上)
		rate = (1.0 - 0.5 * angle_deg / fov) * (1.0 - LOCK_EDGE_SLOWDOWN * dist / rng) / lock_time
	else:
		rate = -LOCK_LOSE_RATE / lock_time
	lock_progress = clampf(lock_progress + rate * delta, 0.0, 1.0)
	if lock_progress >= 1.0:
		lock_phase = LockPhase.LOCKED
	elif lock_progress <= 0.0:
		lock_phase = LockPhase.NONE
	else:
		lock_phase = LockPhase.SEARCHING


func can_fire_guns() -> bool:
	return not gun_overheated and gun_ammo > 0 and gun_shot_timer <= 0.0


func try_fire_guns() -> bool:
	if not can_fire_guns():
		return false
	gun_ammo -= 1
	gun_heat += GUN_HEAT_PER_SHOT
	if gun_heat >= GUN_OVERHEAT:
		gun_heat = GUN_OVERHEAT
		gun_overheated = true
	gun_shot_timer = 1.0 / GUN_RATE
	return true


func is_locked() -> bool:
	return lock_phase == LockPhase.LOCKED


func ammo_left(name: String = "") -> int:
	return int(ammo.get(name if name != "" else current, 0))


## 本战场的导弹总数（HUD 左上角的 MSL）
func total_ammo() -> int:
	var n := 0
	for mn in MissileDefs.ORDER[regime()]:
		n += int(ammo[mn])
	return n


## P 键：换到本战场的下一种还有弹的导弹。都打光了就不换。返回换完之后的弹种
func cycle_missile() -> String:
	var order: Array = MissileDefs.ORDER[regime()]
	var i := order.find(current)
	if i < 0:
		i = 0
	for k in range(1, order.size() + 1):
		var cand: String = order[(i + k) % order.size()]
		if int(ammo[cand]) > 0:
			_select(cand)
			return current
	return current


## 只能在锁定后发射。消耗当前弹种的一发；打光了下一次发射前自动换到下一种还有弹的
func try_fire_missile(from: Vector3, dir: Vector3) -> bool:
	if current == "" or not is_locked() or ammo_left() <= 0:
		return false
	ammo[current] = int(ammo[current]) - 1
	var m = MissileState.new()
	m.launch(from, dir, missile_frame if space else Vector3.ZERO, MissileDefs.flight_profile(current))
	missiles.append(m)
	if ammo_left() <= 0:
		_select_first_loaded(regime())
	return true


func _select(name: String) -> void:
	if name == current:
		return
	current = name
	lock_progress = 0.0            # 换了导引头，锁定从头来
	lock_phase = LockPhase.NONE


## 选这个战场里第一种还有弹的；都没有就选第一种（显示 0 发）
func _select_first_loaded(reg: String) -> void:
	for cand in MissileDefs.ORDER[reg]:
		if int(ammo[cand]) > 0:
			_select(cand)
			return
	_select(MissileDefs.ORDER[reg][0])


func deploy_flare() -> bool:
	if flare_count <= 0 or cm_cooldown > 0.0:
		return false
	flare_count -= 1
	cm_cooldown = CM_COOLDOWN
	return true


func deploy_chaff() -> bool:
	if chaff_count <= 0 or cm_cooldown > 0.0:
		return false
	chaff_count -= 1
	cm_cooldown = CM_COOLDOWN
	return true


## 本战场各弹种的一览（HUD 左下角的弹种面板用）
func missile_rows() -> Array:
	var rows: Array = []
	for mn in MissileDefs.ORDER[regime()]:
		var d := MissileDefs.get_def(mn)
		rows.append({
			"name": mn,
			"current": mn == current,
			"ammo": int(ammo[mn]),
			"max": int(d["ammo"]),
			"role": str(d["role"]),
			"range": float(d["range"]),
			"fov": float(d["fov_deg"]),
			"keep_lock": bool(d["keep_lock"]),
		})
	return rows


func get_state() -> Dictionary:
	return {
		"gun_ammo": gun_ammo,
		"gun_heat": gun_heat,
		"gun_overheated": gun_overheated,
		"missiles": total_ammo(),
		"missile": current,
		"missile_rows": missile_rows(),
		"lock_phase": lock_phase,
		"lock_progress": lock_progress,
		"flares": flare_count,
		"chaff": chaff_count,
		"missiles_in_flight": missiles.size(),
	}
