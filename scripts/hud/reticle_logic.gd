# res://scripts/hud/reticle_logic.gd
## 中央圆环的状态与配色(纯逻辑,可无头单测)。用户 2026-12-20 定的规则:
##   默认蓝色;即将锁定敌机时橙色;锁定后红色;被锁定(敌机在锁定我 / 敌机导弹追着我)时红色闪烁;
##   导弹没打中(诱饵弹成功)变绿 2 秒,然后变回蓝色。
## 几种情况同时成立时的优先级:导弹在追我 > 刚脱险的绿 > 敌机在锁定我 > 我已锁定 > 我在锁定 > 默认。
##   "敌机在重新锁定我"排在绿色的后面:敌机发射后只要还咬着尾就会重新开始锁定,
##   要让它压过绿色,导弹脱靶后的绿 2 秒就永远显示不出来。新发射的导弹(在追我)仍然盖过绿色。

class_name ReticleLogic
extends RefCounted

const Threat = preload("res://scripts/combat/threat.gd")

enum State { IDLE, LOCKING, LOCKED, FLASH, MISS }

const MISS_HOLD := Threat.MISS_QUIET   # s:导弹脱靶后圆环保持绿色多久
const FLASH_HZ := 6.0             # 被锁定时的闪烁频率

const BLUE := Color(0.29, 0.72, 1.0)        # #4AB8FF
const ORANGE := Color(1.0, 0.6, 0.1)        # #FF991A
const RED := Color(1.0, 0.2, 0.16)          # FF3319
const GREEN := Color(0.3, 1.0, 0.45)        # #4CFF73

## own_progress:我方导弹锁定进度 0..1;own_can_fire:我方导弹已经可以发射(锁定阶段)
## inbound:正在追我的敌机导弹数;being_locked:还有敌机在锁定我(Threat.being_locked)
## since_miss:距上一次敌机导弹脱靶的秒数(没有就传很大的数)
static func decide(own_progress: float, own_can_fire: bool, inbound: int, being_locked: bool, since_miss: float) -> State:
	if inbound > 0:
		return State.FLASH
	if since_miss >= 0.0 and since_miss < MISS_HOLD:
		return State.MISS
	if being_locked:
		return State.FLASH
	if own_can_fire or own_progress >= 1.0:
		return State.LOCKED
	if own_progress > 0.0:
		return State.LOCKING
	return State.IDLE


## 某一时刻圆环的颜色(含闪烁 / 淡出)。time_s:任意单调递增的时间(秒)
static func color_of(state: State, time_s: float) -> Color:
	match state:
		State.IDLE:
			return BLUE
		State.LOCKING:
			return ORANGE
		State.LOCKED:
			return RED
		State.FLASH:
			var on: bool = fmod(time_s, 1.0 / FLASH_HZ) < 0.5 / FLASH_HZ
			return Color(RED.r, RED.g, RED.b, 1.0 if on else 0.4)    # 暗相也留 4 成亮度:圆环始终看得见
		State.MISS:
			return GREEN
	return BLUE


## 绿色快结束时淡出(最后 0.4 秒)
static func miss_alpha(since_miss: float) -> float:
	return clampf((MISS_HOLD - since_miss) / 0.4, 0.0, 1.0)
