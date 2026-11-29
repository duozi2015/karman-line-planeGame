# res://scripts/world/terrain_rig.gd
## T14 运行时地形装配:载入预生成数据目录 + 材质/贴图 + 碰撞模式。
## 挂在 Terrain3D 节点下。数据由 tools/terrain_build.gd 无头生成。

extends Node

const DATA_DIR := "res://assets/terrain_data"


func _ready() -> void:
	var terrain := get_parent() as Terrain3D
	get_parent().add_to_group("terrain_anchor")
	if terrain == null:
		push_error("TerrainRig 必须挂在 Terrain3D 下")
		return
	terrain.set_data_directory(DATA_DIR)
	terrain.set_vertex_spacing(6.0)   # spacing 不随数据持久化,必须显式重设
	var mat: Resource = load("res://assets/terrain_material.tres")
	if mat != null:
		mat.set_auto_shader(true)
		mat.set_show_checkered(false)
		mat.set_show_grey(false)
		mat.set_show_colormap(false)
		mat.set_show_control_texture(false)
		terrain.set_material(mat)
	var assets: Resource = load("res://assets/terrain_assets.tres")
	if assets != null:
		var tl: Array = assets.get_texture_list()
		for i in tl.size():
			(tl[i] as Terrain3DTextureAsset).set_id(i)   # 断言 id 与列表序一致,防棋盘格缺纹理
		terrain.set_assets(assets)
	# 碰撞:1=静态体(数值实测,若该枚举无效退回默认)
	if terrain.get_collision_mode() == 0:
		terrain.set_collision_mode(1)
	print("TerrainRig: regions=", terrain.get_data().get_region_count(),
			" collision_mode=", terrain.get_collision_mode())
