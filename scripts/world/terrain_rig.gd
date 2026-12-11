# res://scripts/world/terrain_rig.gd
## T14 运行时地形装配:载入预生成数据目录 + 碰撞模式。
## 挂在 Terrain3D 节点下。数据由 tools/terrain_build.gd 无头生成。
## 材质/资产不在这里 set,而是作为 Terrain3D 节点属性写在场景里(flight_test.tscn)。

extends Node

const DATA_DIR := "res://assets/terrain_data"


func _ready() -> void:
	var terrain := get_parent() as Terrain3D
	# 注意:Terrain3D 钉死在世界原点且不可移动(实测连父节点移动它都无视)。所以不做"移动地形",
	# 而是让浮动原点在地形坪附近始终锚定在地形坪(origin_rig.gd 锚定切换),远离时由 space_rig 隐藏地形。
	if terrain == null:
		push_error("TerrainRig 必须挂在 Terrain3D 下")
		return
	# 纪律:运行时绝不"替换"Terrain3D 的材质(set_material 传一个不同的资源)。
	# 节点进树时会自动建一份空白材质,区域实例的网格表面记着它的 RID;运行时换成另一份,旧 RID 被释放
	# 而表面引用不清 → 引擎每次刷新这些实例都报 "Parameter material is null"(一次启动刷 576 条)。
	# 所以材质/资产在场景属性里就位(实例化即生效,空白材质从不产生),这里只负责载数据。
	# 实测:只调 set_data_directory / set_assets / 同一材质再 set 一次 → 0 条;set 一个新材质 → 576 条。
	if terrain.get_material() == null:
		push_warning("Terrain3D 未配置材质:请在场景属性里设置 material / assets,不要在运行时 set_material")
	terrain.set_data_directory(DATA_DIR)
	terrain.set_vertex_spacing(6.0)   # spacing 不随数据持久化,必须显式重设
	# 碰撞:1=静态体(数值实测,若该枚举无效退回默认)
	if terrain.get_collision_mode() == 0:
		terrain.set_collision_mode(1)
	print("TerrainRig: regions=", terrain.get_data().get_region_count(),
			" collision_mode=", terrain.get_collision_mode())
