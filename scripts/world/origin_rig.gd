# res://scripts/world/origin_rig.gd
## 浮动原点(earth-migration 蒸馏):master 世界坐标(GDScript double)全链路,
## 仅节点变换走 float32。
##
## 锚定切换(Terrain3D 钉死在世界原点、不可移动 —— 实测连父节点移动它都会无视):
##   · 离地形坪 ≤ REBASE_DIST:原点 = 地形坪(origin_offset = 0)。整个大气层 + 近地轨道段
##     节点坐标就是真实坐标,地形/靶机/高度雾天然正确,不发生任何 rebase。
##   · 超过 REBASE_DIST:原点 = 玩家(每次离上一次锚点 > REBASE_DIST 移一次)。
##     此时地形坪必然已隐藏(45km 以上由地球球体贴图接替,见 space_rig)。
##   · 回到 REANCHOR_DIST 以内:原点归位到地形坪(带迟滞,避免边界抖动)。
## float32 在 500km 处 ulp≈3cm(30m 外的机体 <1px 抖动),足够安全。

extends Node

const OriginRigS = preload("res://scripts/world/origin_rig.gd")   # 自引用供静态访问

## 原点离"当前锚点"超过此距离 → 把原点移到玩家
const REBASE_DIST := 500000.0
## 离地形坪回到此距离内 → 原点归位到地形坪
const REANCHOR_DIST := 300000.0
## 世界锚定组:节点位置按 master 坐标解释,场景内 = master − origin 偏移(靶机等固定物)
const ANCHOR_GROUPS := ["world_anchor"]

static var instance: Node = null

## 原点挪了:所有"记在内存里的节点坐标"(在途导弹、诱饵点…)都要加上参数 delta(= 旧偏移 − 新偏移)。
## 节点位置 = master − 偏移,所以偏移一变,同一个东西的节点坐标就跳这么多;自己换算位置的节点(玩家、敌机)
## 下一步就会归位,但纯逻辑对象里的位置不会 —— 2026-12-26 做太空战时补的(以前在太空里发射的导弹一挪原点就瞬移)。
signal origin_shifted(delta: Vector3)

var origin_offset := Vector3.ZERO   # 双精度
var _player: Node = null


func _ready() -> void:
	instance = self
	add_to_group("origin_rig")


## master 世界坐标 → 场景局部坐标
static func to_local(p_master: Vector3) -> Vector3:
	return p_master - (instance.origin_offset if instance != null else Vector3.ZERO)


## 原点是否钉在地形坪上(此时 Terrain3D 才画在正确位置)
static func is_terrain_anchored() -> bool:
	return instance == null or instance.origin_offset == Vector3.ZERO


func _set_offset(new_offset: Vector3) -> void:
	if new_offset == origin_offset:
		return
	var delta: Vector3 = origin_offset - new_offset
	origin_offset = new_offset
	origin_shifted.emit(delta)


func _process(_d: float) -> void:
	if _player == null or not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player")
	if _player == null or not _player.has_method("get_master_position"):
		return
	var mp: Vector3 = _player.get_master_position()
	if origin_offset == Vector3.ZERO:
		if mp.length() > REBASE_DIST:
			_set_offset(mp)                         # 离家:原点跟玩家
	elif mp.length() < REANCHOR_DIST:
		_set_offset(Vector3.ZERO)                 # 回家:原点归位到地形坪
	elif (mp - origin_offset).length() > REBASE_DIST:
		_set_offset(mp)                           # 远航中:再次把原点移到玩家
	# 世界锚定节点(靶机等):位置按 master 坐标解释
	for g in ANCHOR_GROUPS:
		for n in get_tree().get_nodes_in_group(g):
			var n3 := n as Node3D
			if n3 == null:
				continue
			if not n3.has_meta("master_pos"):
				n3.set_meta("master_pos", n3.position + origin_offset)
			n3.position = (n3.get_meta("master_pos") as Vector3) - origin_offset
