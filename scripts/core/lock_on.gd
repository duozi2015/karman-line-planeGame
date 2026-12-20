# res://scripts/core/lock_on.gd
## 敌机对玩家的导弹锁定(纯逻辑,可无头单测)。
## 条件:敌机在玩家尾后(玩家机尾方向 ↔ 玩家到敌机的方向,夹角 ≤ TAIL_FOV),且敌机机头对着玩家
## (≤ NOSE_FOV),距离在 LOCK_RANGE 内 —— 也就是"被咬尾了才会被锁定"。
## 满足时进度按距离增长:近(NEAR_DIST 以内)LOCK_NEAR 秒,最远 LOCK_FAR 秒;不满足时衰减;
## 已经锁定的,进度跌破 DROP 才放掉。
## 注意:敌机节点自己的位置在浮动原点挪动后会和 master 坐标差一个偏移,所以这里两边都传节点坐标。

class_name LockOn
extends RefCounted

const LOCK_RANGE := 3200.0      # m
const NEAR_DIST := 800.0        # m:这个距离内锁定最快
const NOSE_FOV_DEG := 22.0      # 敌机机头到玩家的夹角上限
const TAIL_FOV_DEG := 35.0      # 敌机偏离玩家正后方的角度上限
const LOCK_NEAR := 2.0          # s:近距锁定用时
const LOCK_FAR := 4.5           # s:最远处的锁定用时
const DROP := 0.4               # 已锁定的进度跌破它才算丢锁
const DECAY := 1.2              # 条件不满足时每秒掉的进度

var progress := 0.0             # 0..1
var locked := false


## 推进一步。self_* / target_* 都是节点坐标。返回这一步是否满足锁定条件
func update(delta: float, self_pos: Vector3, self_fwd: Vector3, target_pos: Vector3, target_fwd: Vector3) -> bool:
	var to_t := target_pos - self_pos
	var dist := to_t.length()
	var in_zone := false
	if dist > 60.0 and dist < LOCK_RANGE and self_fwd.length_squared() > 1.0e-8 and target_fwd.length_squared() > 1.0e-8:
		var nose: float = rad_to_deg(self_fwd.normalized().angle_to(to_t / dist))
		var tail: float = rad_to_deg((-target_fwd.normalized()).angle_to(-to_t / dist))
		in_zone = nose <= NOSE_FOV_DEG and tail <= TAIL_FOV_DEG
	if in_zone:
		var k := clampf((dist - NEAR_DIST) / (LOCK_RANGE - NEAR_DIST), 0.0, 1.0)
		progress = minf(progress + delta / lerpf(LOCK_NEAR, LOCK_FAR, k), 1.0)
		locked = progress >= 1.0
	else:
		progress = maxf(progress - DECAY * delta, 0.0)
		if locked and progress < DROP:
			locked = false
	return in_zone


## 发射之后:从零重新积累(发射间隔由敌机的发射冷却管)
func break_lock() -> void:
	locked = false
	progress = 0.0


func reset() -> void:
	locked = false
	progress = 0.0
