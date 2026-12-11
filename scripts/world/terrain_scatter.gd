# res://scripts/world/terrain_scatter.gd
## T14 地面细节:溪流 ribbon + 树木/石头 MultiMesh(earth-migration 纪律:实例化,个位数 draw call)。
## 走廊公式与 tools/gen_terrain.py 保持一致:canyon_x(z) = 600*sin(z*0.0009) + 380*sin(z*0.00031+1.7)。
## 挂在 Terrain3D 节点下。

extends Node

const SPAN := 18432.0
const HALF := 9216.0
const TREE_COUNT := 1300
const STONE_COUNT := 600

var _terrain: Terrain3D
var _td: Terrain3DData
var _stream_mat: ShaderMaterial


func _ready() -> void:
	add_to_group("terrain_scatter")   # 高空(>12km)由 space_rig 隐藏:亚像素闪点
	_terrain = get_parent() as Terrain3D
	if _terrain == null:
		push_error("TerrainScatter 必须挂在 Terrain3D 下")
		return
	_td = _terrain.get_data()
	_build_stream()
	_build_trees()
	_build_stones()


func canyon_x(z: float) -> float:
	return 600.0 * sin(z * 0.0009) + 380.0 * sin(z * 0.00031 + 1.7) \
			+ 260.0 * sin(z * 0.0021 + 0.6)


func height_at(x: float, z: float) -> float:
	return _td.get_height(Vector3(x, 0, z))


## 溪流:沿峡谷底的可发光窄带,UV 流动
func _build_stream() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	_stream_mat = ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
void fragment() {
	vec3 deep = vec3(0.10, 0.34, 0.62);
	vec3 bright = vec3(0.45, 0.72, 0.95);
	float flow = sin(UV.y * 90.0 - TIME * 5.0) * 0.5 + 0.5;
	ALBEDO = mix(deep, bright, flow * 0.5);
	EMISSION = mix(deep, bright, flow) * 0.55;
	ROUGHNESS = 0.12;
	METALLIC = 0.1;
}
"""
	_stream_mat.shader = sh
	var u := 0.0
	var z := -HALF + 60.0
	while z < HALF - 60.0:
		var cx := canyon_x(z)
		var y := height_at(cx, z) + 1.4
		var side := Vector3(14.0, 0, 0)
		var a := Vector3(cx - side.x, height_at(cx - 14.0, z) + 1.2, z)
		var b := Vector3(cx + 14.0, height_at(cx + 14.0, z) + 1.2, z)
		st.set_uv(Vector2(0, u))
		st.add_vertex(a)
		st.set_uv(Vector2(1, u))
		st.add_vertex(b)
		u += 0.12
		z += 80.0
	st.set_material(_stream_mat)
	var mesh := st.commit()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _stream_mat
	add_child(mi)


## 树:单 ArrayMesh(干棕+冠绿顶点色)→ MultiMesh,一次 draw call
func _tree_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# 干(八棱柱简化:细长盒 4 面)
	var vm := StandardMaterial3D.new()
	vm.vertex_color_use_as_albedo = true
	vm.roughness = 0.85
	st.set_material(vm)
	var trunk_c := Color(0.32, 0.22, 0.14)
	var leaf_c := Color(0.16, 0.34, 0.16)
	var top_c := Color(0.20, 0.42, 0.18)
	for i in 4:
		var a0 := float(i) / 4.0 * TAU
		var a1 := float(i + 1) / 4.0 * TAU
		var r := 0.9
		var p0 := Vector3(cos(a0) * r, 0, sin(a0) * r)
		var p1 := Vector3(cos(a1) * r, 0, sin(a1) * r)
		for tri in [[p0, p1, Vector3(p1.x, 7.0, p1.z)], [p0, Vector3(p1.x, 7.0, p1.z), Vector3(p0.x, 7.0, p0.z)]]:
			for v in tri:
				st.set_color(trunk_c)
				st.set_normal(Vector3(v.x, 0, v.z).normalized())
				st.add_vertex(v)
	# 冠:三层锥(每层 6 边)
	var layers := [[7.0, 4.6, 3.6], [10.5, 3.4, 2.8], [13.5, 2.2, 2.0]]
	for li_i in layers.size():
		var li: Array = layers[li_i]
		var y0: float = li[0]
		var rr: float = li[1]
		var hh: float = li[2]
		for i in 6:
			var a0 := float(i) / 6.0 * TAU
			var a1 := float(i + 1) / 6.0 * TAU
			var p0 := Vector3(cos(a0) * rr, y0, sin(a0) * rr)
			var p1 := Vector3(cos(a1) * rr, y0, sin(a1) * rr)
			var tip := Vector3(0, y0 + hh, 0)
			var n := Vector3(cos((a0 + a1) / 2.0), 0.6, sin((a0 + a1) / 2.0)).normalized()
			for v in [p0, p1, tip]:
				st.set_color(top_c if li_i == 2 else leaf_c)
				st.set_normal(n)
				st.add_vertex(v)
	return st.commit()


func _build_trees() -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mv_mesh(mm)
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	add_child(mmi)


func mv_mesh(mm: MultiMesh) -> void:
	mm.mesh = _tree_mesh()
	mm.instance_count = TREE_COUNT   # 先分配容量,否则 set_instance_transform 全部越界
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261128
	var placed := 0
	var guard := 0
	while placed < TREE_COUNT and guard < TREE_COUNT * 8:
		guard += 1
		var x := rng.randf_range(-HALF + 100, HALF - 100)
		var z := rng.randf_range(-HALF + 100, HALF - 100)
		var dc := absf(x - canyon_x(z))
		if dc < 300.0:
			continue   # 峡谷内不种树(躲弹走廊要干净)
		var h := height_at(x, z)
		if h > 560.0 or h < 80.0:
			continue   # 林线以上/水下不种
		var h2 := height_at(x + 12.0, z)
		var h3 := height_at(x, z + 12.0)
		if absf(h2 - h) > 30.0 or absf(h3 - h) > 30.0:
			continue   # 陡坡不种
		var xf := Transform3D(Basis(Vector3.UP, rng.randf_range(0, TAU)).scaled(
				Vector3.ONE * rng.randf_range(0.8, 1.7)), Vector3(x, h - 0.4, z))
		mm.set_instance_transform(placed, xf)
		placed += 1
	mm.instance_count = placed   # 截断实际放置数


func _build_stones() -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var mesh := ArrayMesh.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var mesh_src := SphereMesh.new()
	mesh_src.radius = 1.0
	mesh_src.height = 2.0
	mesh_src.radial_segments = 6
	mesh_src.rings = 3
	var arrays := mesh_src.get_mesh_arrays()
	st.append_from(mesh_src, 0, Transform3D.IDENTITY)
	mesh = st.commit()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.38, 0.38, 0.36)
	mat.roughness = 0.9
	mm.mesh = mesh
	mm.instance_count = STONE_COUNT   # 先分配容量
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = mat
	add_child(mmi)
	var rng := RandomNumberGenerator.new()
	rng.seed = 777
	var placed := 0
	var guard := 0
	while placed < STONE_COUNT and guard < STONE_COUNT * 8:
		guard += 1
		var x := rng.randf_range(-HALF + 60, HALF - 60)
		var z := rng.randf_range(-HALF + 60, HALF - 60)
		var h := height_at(x, z)
		if h < 60.0:
			continue
		var xf := Transform3D(Basis(Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized(),
				rng.randf_range(0, TAU)).scaled(Vector3.ONE * rng.randf_range(0.5, 2.6)),
				Vector3(x, h + 0.2, z))
		mm.set_instance_transform(placed, xf)
		placed += 1
	mm.instance_count = placed
