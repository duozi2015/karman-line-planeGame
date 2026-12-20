# res://scripts/fx/explosion.gd
## 爆炸反馈:火球 + 烟 + 火花 + 球形冲击波 + 光闪,外加相机震动和音效。一次性生成,约 3s 后自动回收。
## 用法:Explosion.spawn(parent_node, pos, big)     pos 用节点坐标(浮动原点挪动后不等于 master 坐标)
##
## 为什么旧版是一团白:无光照 + 叠加混合 + 自发光 ×3,36 个粒子叠在一起 HDR 值冲到 10 以上,
## 过色调映射后全部饱和成纯白。新版:
##   - 火球、烟用普通混合、都不受光,颜色随粒子寿命走(火:黄 → 橙 → 暗红;烟:被火映暖 → 灰),
##     靠一个小 shader 按球面朝向做软边(球心实、边缘渐隐),不是硬邦邦的球
##   - 只有火花用叠加(细亮条,过曝成白黄是对的)
##   - "冲击感"来自光闪把周围地形照亮,而不是把粒子烧白。大气层内没开泛光,亮度要靠光
##   - 烟不受光是有意的:爆炸的光就在烟团中心,受光的烟会被照成纯白盖住火球
##   - 烟比火球晚 SMOKE_DELAY 秒才冒:两者都是透明混合、粒子之间不排序,同时出生会互相叠

class_name Explosion
extends RefCounted

const FREE_AFTER := 3.4          # s:烟散得差不多后回收
const RING_SEC := 0.42           # s:球形冲击波扩散用时
const SMOKE_DELAY := 0.12         # s:烟比火球晚多久冒出来
const SHAKE_RANGE := 900.0       # m:超出这个距离的爆炸不震镜头
const SHAKE_BIG := 0.9           # 镜头震动强度(0..1):近处的玩家坠毁
const SHAKE_SMALL := 0.5         # 近处的敌机爆炸

const SOFT_UNLIT := "
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, unshaded;
// 粒子颜色 = 生命曲线;球心实、边缘按朝向渐隐 → 一团团软边火球,不是硬邦邦的球
void fragment() {
	float ndv = clamp(abs(dot(normalize(NORMAL), normalize(VIEW))), 0.0, 1.0);
	ALBEDO = COLOR.rgb;
	ALPHA = COLOR.a * pow(ndv, 0.75);
}
"


const SHOCKWAVE := "
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_back, unshaded;
uniform float fade = 1.0;
// 只画正对视线掠射的那一圈薄边:指数越高环越细
void fragment() {
	float rim = 1.0 - clamp(abs(dot(normalize(NORMAL), normalize(VIEW))), 0.0, 1.0);
	ALBEDO = vec3(1.0, 0.72, 0.42);
	ALPHA = pow(rim, 12.0) * fade;
}
"

static func spawn(parent: Node, pos: Vector3, big := false) -> void:
	if parent == null or not is_instance_valid(parent):
		return
	var k := 1.7 if big else 1.0              # 尺度倍率:玩家坠毁 / 大目标
	var root := Node3D.new()
	root.name = "Explosion"
	parent.add_child(root)
	root.global_position = pos
	_fire(root, k)
	var smoke := _smoke(root, k)
	var td := parent.get_tree().create_timer(SMOKE_DELAY)
	td.timeout.connect(func() -> void:
		if is_instance_valid(smoke):
			smoke.emitting = true)
	_sparks(root, k)
	_shockwave(root, k)
	_flash(root, k)
	_shake(parent, pos, SHAKE_BIG if big else SHAKE_SMALL)
	parent.get_tree().call_group("engine_sfx", "explosion_at", pos, big)
	var t := parent.get_tree().create_timer(FREE_AFTER)
	t.timeout.connect(root.queue_free)


## 火球:一次全放出来,先胀后缩,0.9s 内从黄白烧到暗红并透明
static func _fire(root: Node3D, k: float) -> void:
	var gp := GPUParticles3D.new()
	gp.amount = 30
	gp.lifetime = 0.9
	gp.one_shot = true
	gp.explosiveness = 1.0
	gp.local_coords = false
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 180.0
	pm.initial_velocity_min = 7.0 * k
	pm.initial_velocity_max = 24.0 * k
	pm.damping_min = 4.0
	pm.damping_max = 9.0
	pm.gravity = Vector3(0, 2.0, 0)
	pm.scale_min = 0.55
	pm.scale_max = 1.0
	pm.scale_curve = _curve([0.0, 0.22, 0.6, 1.0], [0.35, 1.0, 0.85, 0.3])
	pm.color_ramp = _ramp([
		[0.0, Color(1.0, 0.9, 0.55, 0.0)],
		[0.05, Color(1.0, 0.72, 0.28, 1.0)],
		[0.22, Color(1.0, 0.42, 0.08, 1.0)],
		[0.5, Color(0.82, 0.2, 0.03, 0.9)],
		[0.78, Color(0.3, 0.08, 0.02, 0.5)],
		[1.0, Color(0.2, 0.07, 0.03, 0.0)],
	])
	pm.color_initial_ramp = _ramp([[0.0, Color(0.8, 0.8, 0.8)], [1.0, Color(1.15, 1.1, 1.0)]])
	gp.process_material = pm
	var mesh := SphereMesh.new()
	mesh.radius = 3.0 * k
	mesh.height = 6.0 * k
	mesh.radial_segments = 12
	mesh.rings = 6
	gp.draw_pass_1 = mesh
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = SOFT_UNLIT
	gp.material_override = mat
	root.add_child(gp)
	gp.emitting = true


## 烟:由 spawn 延迟 SMOKE_DELAY 后点燃(返回发射器)。边漂边胀,2.4s 内散掉。不受光,颜色自带
static func _smoke(root: Node3D, k: float) -> GPUParticles3D:
	var gp := GPUParticles3D.new()
	gp.amount = 34
	gp.lifetime = 2.6
	gp.one_shot = true
	gp.explosiveness = 0.8           # 八成立刻出来,两成在头 0.5s 里跟着冒
	gp.local_coords = false
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 180.0
	pm.initial_velocity_min = 2.0 * k     # 散得慢:球要互相叠在一起才是一片云(散快了像一串气球)
	pm.initial_velocity_max = 8.0 * k
	pm.damping_min = 1.0
	pm.damping_max = 2.5
	pm.gravity = Vector3(0, 2.0, 0)
	pm.scale_min = 0.75
	pm.scale_max = 1.0
	pm.scale_curve = _curve([0.0, 0.15, 0.5, 1.0], [0.55, 1.1, 1.6, 2.2])
	pm.color_ramp = _ramp([
		[0.0, Color(0.5, 0.32, 0.2, 0.0)],         # 刚冒出来:被火映暖
		[0.1, Color(0.3, 0.26, 0.24, 0.9)],        # 很快转成深灰
		[0.45, Color(0.32, 0.32, 0.32, 0.85)],
		[1.0, Color(0.62, 0.62, 0.62, 0.0)],       # 越散越淡、越浅
	])
	gp.process_material = pm
	var mesh := SphereMesh.new()
	mesh.radius = 4.0 * k
	mesh.height = 8.0 * k
	mesh.radial_segments = 12
	mesh.rings = 6
	gp.draw_pass_1 = mesh
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = SOFT_UNLIT
	gp.material_override = mat
	root.add_child(gp)
	return gp


## 火花 / 碎片:细亮条沿速度方向飞出去,受重力下坠
static func _sparks(root: Node3D, k: float) -> void:
	var gp := GPUParticles3D.new()
	gp.amount = 34
	gp.lifetime = 1.0
	gp.one_shot = true
	gp.explosiveness = 1.0
	gp.local_coords = false
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 180.0
	pm.initial_velocity_min = 28.0 * k
	pm.initial_velocity_max = 75.0 * k
	pm.damping_min = 0.8
	pm.damping_max = 1.6
	pm.gravity = Vector3(0, -28.0, 0)
	pm.scale_min = 0.5
	pm.scale_max = 1.0
	pm.particle_flag_align_y = true          # 长边顺着速度 → 拉成条
	pm.color_ramp = _ramp([
		[0.0, Color(1.0, 0.85, 0.5, 1.0)],
		[0.35, Color(1.0, 0.55, 0.15, 1.0)],
		[0.7, Color(0.7, 0.25, 0.05, 0.8)],
		[1.0, Color(0.4, 0.12, 0.02, 0.0)],
	])
	gp.process_material = pm
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.22, 1.7, 0.22)
	gp.draw_pass_1 = mesh
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.vertex_color_use_as_albedo = true
	mat.disable_receive_shadows = true
	gp.material_override = mat
	root.add_child(gp)
	gp.emitting = true


## 球形冲击波:一个迅速胀大的透明球,只画掠射视线的那一圈薄边(菲涅尔),0.42s 内淡出。
## 从哪个角度看都是细环。曾经是个水平的面包圈:斜着看是一条粗带,叠在亮背景上还是粉色的
static func _shockwave(root: Node3D, k: float) -> void:
	var mi := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 2.0
	sphere.radial_segments = 32
	sphere.rings = 16
	mi.mesh = sphere
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = SHOCKWAVE
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.scale = Vector3.ONE * 4.0
	root.add_child(mi)
	var tw := root.create_tween().set_parallel(true)
	# 玩家坠毁(k > 1)时相机就在 50m 外:环再按 k 放大会占满整个画面,所以只给 15m
	var r := 52.0 if k <= 1.0 else 15.0
	tw.tween_property(mi, "scale", Vector3.ONE * r, RING_SEC).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	# 着色器参数可能还没注册,tween_property 找不到属性会返回空;用方法插值直接写参数
	mat.set_shader_parameter("fade", 1.0)
	tw.tween_method(func(v: float) -> void: mat.set_shader_parameter("fade", v), 1.0, 0.0, RING_SEC)


## 光闪:一下很亮的暖光(照亮周围地形)+ 一秒左右渐灭的火光(让近处地面泛红)。
## Godot 4 的点光源按距离平方衰减(单位是米):旧特效的能量 14 在 50m 外只剩 0.006,等于没开。
## 但也不能往上报:实测能量上万时,暗处地形上会出满屏单像素噪点(排除实验:只关光源噪点就没了;
## 单个 3000 的灯是干净的)。推测是高光项冲过了 16 位浮点缓冲的上限。所以定在"50m 处约 1"这个量级
static func _flash(root: Node3D, k: float) -> void:
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.74, 0.45)
	light.light_energy = 1800.0 * k          # 50m 处约 1.2、150m 处约 0.14
	light.omni_range = 320.0                # 照射范围只到坠毁点周围:更远的背光坡面处在掠射角上,会出颗粒
	# 光放在爆点上方较高处,不贴着地面:贴地的点光源对周围地形是掠射,法线贴图会让每个像素的受光
	# 正负随机翻转 —— 在背光的黑坡上就是满屏单像素噪点(实拍 + 排除实验确认)。抬得越高入射越陡、颗粒越少。
	# 这是效果上的取舍,不是物理位置:爆炸没有影子,没人看得出光从哪儿来
	light.position = Vector3(0, 34.0 * k, 0)
	root.add_child(light)
	var tw := light.create_tween()
	tw.tween_property(light, "light_energy", 0.0, 0.28).set_ease(Tween.EASE_OUT)
	tw.tween_callback(light.queue_free)
	var glow := OmniLight3D.new()
	glow.light_color = Color(1.0, 0.42, 0.1)
	glow.light_energy = 700.0 * k            # 20m 处约 3:近处地面泛红(烟不受光,由自己的颜色曲线负责)
	glow.omni_range = 110.0
	glow.position = Vector3(0, 20.0 * k, 0)
	root.add_child(glow)
	var tw2 := glow.create_tween()
	tw2.tween_property(glow, "light_energy", 0.0, 1.1).set_ease(Tween.EASE_IN)
	tw2.tween_callback(glow.queue_free)


## 镜头震动:按距离衰减(近处才震);"cam" 分组里的相机要有 kick(strength)
static func _shake(parent: Node, pos: Vector3, amount: float) -> void:
	for cam in parent.get_tree().get_nodes_in_group("cam"):
		if cam is Node3D and cam.has_method("kick"):
			var d: float = (cam as Node3D).global_position.distance_to(pos)
			var s: float = amount * clampf(1.0 - d / SHAKE_RANGE, 0.0, 1.0)
			if s > 0.01:
				cam.kick(s)


## ParticleProcessMaterial 的曲线 / 渐变要的是贴图(CurveTexture / GradientTexture1D),不能直接给 Curve / Gradient
static func _curve(xs: Array, ys: Array) -> CurveTexture:
	var c := Curve.new()
	for i in xs.size():
		c.add_point(Vector2(float(xs[i]), float(ys[i])))
	var tex := CurveTexture.new()
	tex.curve = c
	return tex


static func _ramp(points: Array) -> GradientTexture1D:
	# 新建的 Gradient 自带两个默认点(0 黑、1 白),整体赋值把它们换掉,别按索引删。
	# 上面写的颜色是 sRGB(所见即所得);粒子颜色在线性空间里用,不转的话橙色会变成奶白
	var g := Gradient.new()
	var offs := PackedFloat32Array()
	var cols := PackedColorArray()
	for p in points:
		offs.append(float((p as Array)[0]))
		cols.append(((p as Array)[1] as Color).srgb_to_linear())
	g.offsets = offs
	g.colors = cols
	var tex := GradientTexture1D.new()
	tex.gradient = g
	return tex
