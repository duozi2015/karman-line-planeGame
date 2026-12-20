# res://scripts/combat/threat.gd
## "我被谁盯上了"的唯一事实来源。HUD 的告警文字、中央圆环的红闪、告警音都从这里读。
## (以前 HUD 和音效读的是敌机的 missile_incoming —— 那是"玩家的导弹在追敌机",方向正好反了:
##   自己发射导弹时座舱里响告警,真被敌机导弹追着反而没声。)
##
## 两种情况都算"被锁定":有敌机正在对玩家建立锁定(还没发射),或有敌机导弹正在追踪玩家。

class_name Threat
extends RefCounted

const MISS_QUIET := 2.0          # s:导弹脱靶后这么久之内,敌机"正在重新锁定"不算新的告警(圆环的绿 2 秒)

## 距上一次敌机导弹脱靶过了几秒;没发生过返回很大的数
static func since_miss(tree: SceneTree) -> float:
	var n: Node = tree.get_first_node_in_group("enemy_missiles")
	if n == null or not n.has_method("time_since_miss"):
		return 1.0e9
	return float(n.call("time_since_miss"))


## 正在追踪玩家、还没被诱饵弹骗走的敌机导弹数
static func inbound_count(tree: SceneTree) -> int:
	var n: Node = tree.get_first_node_in_group("enemy_missiles")
	if n == null or not n.has_method("inbound_count"):
		return 0
	return int(n.call("inbound_count"))


## 正在对玩家建立锁定的敌机数(进度大于 0)
static func lockers(tree: SceneTree) -> int:
	var count := 0
	for e in tree.get_nodes_in_group("enemies"):
		if not is_instance_valid(e):
			continue
		if e.has_method("is_dead") and e.is_dead():
			continue
		var lock = e.get("lock")
		if lock != null and float(lock.progress) > 0.0:
			count += 1
	return count


## 敌机在锁定我,或敌机导弹在追我
static func being_locked(tree: SceneTree) -> bool:
	return inbound_count(tree) > 0 or lockers(tree) > 0


## 该不该响告警:导弹在追我一定响;只是被敌机锁定(还没发射)时,导弹刚脱靶的那 2 秒不响 ——
## 和中央圆环的规则一致(绿 2 秒是"脱险了"的反馈,不能马上又被警报盖掉)
static func alarm(tree: SceneTree) -> bool:
	if inbound_count(tree) > 0:
		return true
	return lockers(tree) > 0 and since_miss(tree) >= MISS_QUIET
