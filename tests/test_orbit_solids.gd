# res://tests/test_orbit_solids.gd
## 轨道设施的"实体"(纯逻辑):图元 → 形状、圆环 / 长缆 / 车削件的逼近、体素化、
## 有符号距离(判陷得多深)、撞击响应、开普勒角速度、最近的 k 个。

extends RefCounted

const Harness = preload("res://tests/test_harness.gd")
const Solids = preload("res://scripts/core/orbit_solids.gd")
const Orb = preload("res://scripts/core/orbit_structures.gd")


func test_unit_box_becomes_a_box_in_metres() -> void:
	var rot := Basis.from_euler(Vector3(0.0, 0.7, 0.0), EULER_ORDER_XYZ)
	var xf := Transform3D(rot.scaled_local(Vector3(2.0, 3.0, 4.0)), Vector3(1.0, 0.0, 0.0))
	var m := Solids.to_metres(xf)
	Harness.assert_vec_almost_eq(m.origin, Vector3(Orb.UNIT, 0.0, 0.0), 0.01, "图元平移 × UNIT")
	Harness.assert_true(m.basis.orthonormalized().is_equal_approx(rot), "图元旋转原样保留")
	var s: Dictionary = Solids.prim_box(m)
	Harness.assert_eq(s["type"], Solids.T_BOX, "单位盒 → 长方体")
	Harness.assert_vec_almost_eq(s["half"], Vector3(1.0, 1.5, 2.0) * Orb.UNIT, 0.5, "半长 = 尺寸的一半(米)")
	Harness.assert_true((s["xf"].basis as Basis).is_equal_approx(rot), "实体的基不带缩放")
	var r2 := Solids.rigid_to_metres(Transform3D(rot, Vector3(0.0, 184.8, 0.0)))
	Harness.assert_almost_eq(r2.origin.y, 184.8 * Orb.UNIT, 1.0, "子节点的摆放:平移 × UNIT")


func test_torus_chain_hugs_the_circle_within_the_sag() -> void:
	var ring_r := 16.0 * Orb.UNIT          # 枢纽站居住轮的主环
	var tube := 2.4 * Orb.UNIT
	var chain: Array = Solids.torus_chain(ring_r, tube, Transform3D.IDENTITY)
	Harness.assert_eq(chain.size(), Solids.chain_count(ring_r), "胶囊节数 = chain_count")
	Harness.assert_true(chain.size() > 400, "弦高 ≤ 16m 要五百节上下(实际 %d)" % chain.size())
	var tol := Solids.SAG / 2.0 + 0.5      # 碰撞面允许的误差:±弦高的一半(float32 留 0.5m)
	var worst := 0.0
	for i in chain.size():
		var s: Dictionary = chain[i]
		Harness.assert_eq(s["type"], Solids.T_CAPSULE, "圆环 → 胶囊")
		var xf: Transform3D = s["xf"]
		var axis := xf.basis.y
		var tip := xf.origin + axis * float(s["hh"])          # 这一节的尾 = 下一节的头(顶点)
		var nx: Transform3D = (chain[(i + 1) % chain.size()] as Dictionary)["xf"]
		var a := nx.origin - nx.basis.y * float(chain[(i + 1) % chain.size()]["hh"])
		Harness.assert_true(tip.distance_to(a) < 1.0, "第 %d 节的尾 = 下一节的头(差 %.1fm)" % [i, tip.distance_to(a)])
		# 顶点处(胶囊端头的球心)在圆周外弦高的四分之一以内
		worst = maxf(worst, tip.length() - ring_r)
		Harness.assert_true(tip.length() - ring_r < Solids.SAG / 4.0 + 0.5, "第 %d 节的顶点不鼓出圆外 sag/4(偏 %.1fm)" % [i, tip.length() - ring_r])
		# 碰撞面 = 球心往外一个胶囊半径:顶点处和边中点处都贴着真实环面
		Harness.assert_true(absf(tip.length() + float(s["r"]) - (ring_r + tube)) < tol, "第 %d 节顶点处的碰撞面贴着真实环面(偏 %.1fm)" % [i, tip.length() + float(s["r"]) - (ring_r + tube)])
		var mid_err: float = xf.origin.length() + float(s["r"]) - (ring_r + tube)
		Harness.assert_true(absf(mid_err) < tol, "第 %d 节中点处的碰撞面贴着真实环面(偏 %.1fm)" % [i, mid_err])
		Harness.assert_true(float(s["r"]) >= tube, "胶囊不比环体细")
		Harness.assert_almost_eq(absf(axis.dot(xf.origin.normalized())), 0.0, 1e-4, "胶囊轴沿切线")
	Harness.assert_true(worst <= Solids.SAG / 4.0 + 0.5, "顶点最多鼓出 %.1fm" % worst)
	var big := Solids.torus_chain(Orb.GEO * Orb.UNIT, Orb.RING_TUBE * Orb.UNIT, Transform3D.IDENTITY)
	Harness.assert_true(big.size() > 3000 and big.size() < 4500, "同步轨道大圆环三千多节(实际 %d)" % big.size())
	var rail := Solids.torus_chain(Orb.GEO * Orb.UNIT, 0.45 * Orb.UNIT, Transform3D.IDENTITY, Solids.SAG_COARSE)
	Harness.assert_true(rail.size() > 800 and rail.size() < 1100, "细轨放宽弦高后一千节上下(实际 %d)" % rail.size())


func test_rod_chain_covers_the_whole_cable() -> void:
	var short: Array = Solids.rod_chain(1000.0, 200000.0, Transform3D.IDENTITY)
	Harness.assert_eq(short.size(), 1, "不超过 MAX_LEN 的圆柱就一个形状")
	Harness.assert_eq(short[0]["type"], Solids.T_CYLINDER, "短缆是圆柱")
	var h := 690.0 * Orb.UNIT                 # 电梯缆索:地表到 790 单位
	var long: Array = Solids.rod_chain(1000.0, h, Transform3D.IDENTITY)
	Harness.assert_eq(long.size(), int(ceil(h / Solids.MAX_LEN)), "长缆切成 ceil(h / MAX_LEN) 节")
	var top := -1e30
	var bottom := 1e30
	var last := long.size() - 1
	for i in long.size():
		var s: Dictionary = long[i]
		Harness.assert_eq(s["type"], Solids.T_CYLINDER if i == 0 or i == last else Solids.T_CAPSULE,
			"第 %d 节:首尾是圆柱(平端面),中间是胶囊" % i)
		var xf: Transform3D = s["xf"]
		bottom = minf(bottom, xf.origin.y - float(s["hh"]))
		top = maxf(top, xf.origin.y + float(s["hh"]))
	Harness.assert_almost_eq(bottom, -h * 0.5, 1.0, "从缆索底端开始")
	Harness.assert_almost_eq(top, h * 0.5, 1.0, "到缆索顶端结束")
	# 两端是平的:端面外侧、离轴半个半径的点不在任何一节里(全用胶囊时这里被半球头罩着,枢纽轴杆上就是 191km)
	var beyond := Vector3(500.0, h * 0.5 + 500.0, 0.0)
	for s in long:
		Harness.assert_true(float(Solids.signed_distance(s, s["xf"], beyond)["d"]) > 0.0, "端面外侧(离轴 500m、超出 500m)不在缆索里")
		Harness.assert_true(float(Solids.signed_distance(s, s["xf"], Vector3(500.0, -h * 0.5 - 500.0, 0.0))["d"]) > 0.0, "另一端同理")
	# 端面内侧同样的点在首 / 尾那一节里
	Harness.assert_true(float(Solids.signed_distance(long[0], long[0]["xf"], Vector3(500.0, -h * 0.5 + 500.0, 0.0))["d"]) < 0.0, "端面内侧在圆柱里")
	Harness.assert_true(float(Solids.signed_distance(long[last], long[last]["xf"], Vector3(500.0, h * 0.5 - 500.0, 0.0))["d"]) < 0.0, "另一端内侧在圆柱里")


func test_lathe_solid_is_stacked_cylinders_and_shell_keeps_the_bowl_open() -> void:
	var prof := PackedVector2Array([Vector2(0.0, 0.0), Vector2(600.0, 0.0), Vector2(200.0, 900.0), Vector2(0.0, 900.0)])
	var solid: Array = Solids.lathe(prof, Transform3D.IDENTITY, false)
	Harness.assert_eq(solid.size(), 3, "车削件每段折线一个圆柱")
	Harness.assert_eq(solid[1]["r"], 600.0, "圆台取两头里大的半径")
	var xf: Transform3D = solid[1]["xf"]
	Harness.assert_almost_eq(xf.origin.y, 450.0, 0.01, "圆柱段在中点高度")
	# 薄壳:碟口朝上的一圈,凹面里不该有实体
	var dish := PackedVector2Array([Vector2(200.0, 0.0), Vector2(300.0, -5.0)])
	var shell: Array = Solids.lathe(dish, Transform3D.IDENTITY, true, 100.0)
	Harness.assert_true(shell.size() >= 8, "薄壳段铺成一圈胶囊(实际 %d)" % shell.size())
	var hit_shell := false
	var in_bowl := false
	for s in shell:
		hit_shell = hit_shell or float(Solids.signed_distance(s, s["xf"], Vector3(250.0, 0.0, 0.0))["d"]) < 0.0
		in_bowl = in_bowl or float(Solids.signed_distance(s, s["xf"], Vector3(250.0, 200.0, 0.0))["d"]) < 0.0
	Harness.assert_true(hit_shell, "壳面上有实体")
	Harness.assert_true(not in_bowl, "凹面上方 200m 处是空的(壳厚只有一段折线的一半)")
	var tiny := Solids.lathe(PackedVector2Array([Vector2(0.0, -3000.0), Vector2(500.0, -2990.0)]), Transform3D.IDENTITY, true)
	Harness.assert_eq(tiny.size(), 1, "贴着轴的一小段 → 一个球")
	Harness.assert_eq(tiny[0]["type"], Solids.T_SPHERE, "贴着轴的一小段 → 球")


func test_voxel_boxes_follow_a_flat_quad() -> void:
	var verts := PackedVector3Array([Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(1, 0, 1), Vector3(0, 0, 1)])
	var idx := PackedInt32Array([0, 1, 2, 0, 2, 3])
	var job := Solids.voxel_begin(verts, idx, 8, AABB(Vector3.ZERO, Vector3(1, 0, 1)))
	Harness.assert_true(not (Solids.voxel_step(job, 1)), "一块只扫一个三角形,还没扫完")
	Harness.assert_true(Solids.voxel_step(job, 1), "两块扫完")
	var boxes: Array = Solids.voxel_finish(job, 1000.0)
	Harness.assert_eq(boxes.size(), 8, "8 格宽、1 格厚的面 → 8 条(实际 %d)" % boxes.size())
	var covered := 0.0
	for b in boxes:
		var half: Vector3 = b["half"]
		var c: Vector3 = (b["xf"] as Transform3D).origin
		Harness.assert_almost_eq(half.y, 62.5, 0.01, "体素盒只有一格厚(125m / 2)")
		Harness.assert_true(c.x - half.x > -1.0 and c.x + half.x < 1001.0, "条不越出网格")
		covered += half.x * 2.0
	Harness.assert_almost_eq(covered, 8000.0, 1.0, "每一行沿 X 都铺满(8 行 × 1000m)")
	# 网格外(包围盒之外)的三角形被夹到边上的格子,不会越界
	var far := Solids.voxel_begin(PackedVector3Array([Vector3(5, 5, 5), Vector3(6, 5, 5), Vector3(6, 6, 5)]), PackedInt32Array([0, 1, 2]),
			4, AABB(Vector3.ZERO, Vector3(1, 1, 1)))
	Solids.voxel_step(far, 10)
	Harness.assert_eq(Solids.voxel_finish(far, 1.0).size(), 1, "越界的面被夹进角落那一格")


func test_signed_distance_knows_inside_outside_and_the_way_out() -> void:
	var half := Vector3(100.0, 200.0, 300.0)
	var box := Solids.mk(Solids.T_BOX, Transform3D.IDENTITY, 0.0, 0.0, half)
	var sd: Dictionary = Solids.signed_distance(box, box["xf"], Vector3(0.0, 0.0, 350.0))
	Harness.assert_almost_eq(sd["d"], 50.0, 0.001, "长方体外面:到面的距离")
	Harness.assert_vec_almost_eq(sd["n"], Vector3(0, 0, 1), 1e-6, "外面朝外的法线")
	sd = Solids.signed_distance(box, box["xf"], Vector3(90.0, 0.0, 0.0))
	Harness.assert_almost_eq(sd["d"], -10.0, 0.001, "长方体里面:负的深度")
	Harness.assert_vec_almost_eq(sd["n"], Vector3(1, 0, 0), 1e-6, "离 +X 面最近就从 +X 出去")
	sd = Solids.signed_distance(box, box["xf"], Vector3(0.0, -150.0, -295.0))
	Harness.assert_almost_eq(sd["d"], -5.0, 0.001, "里面:最近面的深度")
	Harness.assert_vec_almost_eq(sd["n"], Vector3(0, 0, -1), 1e-6, "−Z 面最近")
	sd = Solids.signed_distance(box, box["xf"], Vector3(130.0, 0.0, 340.0))
	Harness.assert_true(absf(sd["d"] - 50.0) < 0.001, "棱角外面:到棱的距离(勾股)")
	Harness.assert_vec_almost_eq(sd["n"], Vector3(0.6, 0.0, 0.8), 1e-5, "棱角处法线是斜的")
	# 变换:旋转 90° 绕 Y 再平移 —— 世界系里量出来还是一样的距离和法线
	var moved := Solids.mk(Solids.T_SPHERE, Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(1000.0, 0.0, 0.0)), 10.0)
	sd = Solids.signed_distance(moved, moved["xf"], Vector3(1015.0, 0.0, 0.0))
	Harness.assert_almost_eq(sd["d"], 5.0, 0.001, "球:半径外 5m")
	Harness.assert_vec_almost_eq(sd["n"], Vector3(1, 0, 0), 1e-6, "球的法线从球心指出去")
	# 胶囊:轴 = 本地 Y;端头之外按到端点的距离算
	var cap := Solids.mk(Solids.T_CAPSULE, Transform3D.IDENTITY, 5.0, 100.0)
	sd = Solids.signed_distance(cap, cap["xf"], Vector3(0.0, 103.0, 4.0))
	Harness.assert_almost_eq(sd["d"], 0.0, 0.001, "胶囊端头是半球")
	sd = Solids.signed_distance(cap, cap["xf"], Vector3(0.0, 0.0, -3.0))
	Harness.assert_almost_eq(sd["d"], -2.0, 0.001, "胶囊内部负距离")
	Harness.assert_vec_almost_eq(sd["n"], Vector3(0, 0, -1), 1e-6, "胶囊内部朝外的法线")
	# 圆柱:侧面 / 端面
	var cyl := Solids.mk(Solids.T_CYLINDER, Transform3D.IDENTITY, 50.0, 100.0)
	sd = Solids.signed_distance(cyl, cyl["xf"], Vector3(30.0, 0.0, 40.0))
	Harness.assert_almost_eq(sd["d"], 0.0, 0.001, "圆柱侧面")
	sd = Solids.signed_distance(cyl, cyl["xf"], Vector3(0.0, 95.0, 0.0))
	Harness.assert_almost_eq(sd["d"], -5.0, 0.001, "圆柱里面靠端面")
	Harness.assert_vec_almost_eq(sd["n"], Vector3(0, 1, 0), 1e-6, "离端面最近就从端面出去")
	sd = Solids.signed_distance(cyl, cyl["xf"], Vector3(45.0, 0.0, 0.0))
	Harness.assert_vec_almost_eq(sd["n"], Vector3(1, 0, 0), 1e-6, "靠侧面就从侧面出去")
	Harness.assert_almost_eq(sd["d"], -5.0, 0.001, "圆柱里面靠侧面")
	# 正好在中心 / 面心上:法线也必须是单位向量(被转动的部件顶到的那条判定靠它算闭合速度)
	for s in [box, cap, cyl, Solids.mk(Solids.T_SPHERE, Transform3D.IDENTITY, 10.0)]:
		sd = Solids.signed_distance(s, s["xf"], Vector3.ZERO)
		Harness.assert_true(float(sd["d"]) < 0.0, "中心在实体里")
		Harness.assert_almost_eq((sd["n"] as Vector3).length(), 1.0, 1e-6, "中心的法线是单位向量")
	sd = Solids.signed_distance(box, box["xf"], Vector3(0.0, 0.0, 300.0))
	Harness.assert_almost_eq(float(sd["d"]), 0.0, 0.001, "正好在面上:距离为 0")
	Harness.assert_almost_eq((sd["n"] as Vector3).length(), 1.0, 1e-6, "正好在面上:法线也是单位向量")


func test_contact_response_slides_bounces_and_hurts_by_closing_speed() -> void:
	var wall := Vector3(0.0, 0.0, 1.0)       # 表面外法线朝 +Z
	var r: Dictionary = Solids.contact_response(Vector3(0, 0, 200.0), wall)
	Harness.assert_almost_eq(r["damage"], 0.0, 1e-9, "离开表面:什么都不发生")
	Harness.assert_vec_almost_eq(r["vel"], Vector3(0, 0, 200), 1e-6, "速度原样")
	# 贴着壳体蹭过去:切向 3km/s 保留,法向 10m/s 抵消,不掉血
	r = Solids.contact_response(Vector3(3000.0, 0.0, -10.0), wall)
	Harness.assert_vec_almost_eq(r["vel"], Vector3(3000.0, 0.0, 0.0), 1e-4, "慢:只消掉法向分量")
	Harness.assert_almost_eq(r["damage"], 0.0, 1e-9, "闭合 10m/s 不掉血")
	# 正着撞上去 3km/s:必死,法向按恢复系数弹回
	r = Solids.contact_response(Vector3(0, 0, -3000.0), wall)
	Harness.assert_almost_eq(r["damage"], 100.0, 1e-6, "闭合 3km/s 坠毁")
	Harness.assert_almost_eq(r["vel"].z, 3000.0 * Solids.RESTITUTION, 1e-3, "法向弹回")
	# 45°:闭合 100m/s → (100−40)/(150−40)×100
	var v := Vector3(100.0, 0.0, -100.0)
	r = Solids.contact_response(v, wall)
	Harness.assert_almost_eq(r["damage"], 100.0 * 60.0 / 110.0, 1e-6, "闭合 100m/s 掉 54.5 血")
	Harness.assert_almost_eq(r["vel"].x, 100.0 * Solids.TANGENT_KEEP, 1e-6, "撞上去:切向打折")
	Harness.assert_almost_eq(r["vel"].z, 100.0 * Solids.RESTITUTION, 1e-6, "法向弹回")
	# 被转动的轮辐扫到:表面自己以 50m/s 朝 +Z 推过来,机体原本不动
	r = Solids.contact_response(Vector3.ZERO, wall, Vector3(0, 0, 50.0))
	Harness.assert_almost_eq(r["closing"], 50.0, 1e-9, "闭合速度按相对表面算")
	Harness.assert_almost_eq(r["damage"], 100.0 * 10.0 / 110.0, 1e-9, "被 50m/s 的轮辐推到掉一点血")
	Harness.assert_true(r["vel"].z > 50.0, "机体跟着表面走并稍微弹开")
	# 静止的结构上,表面速度为零 → 闭合速度就是机体自己的法向速度
	Harness.assert_almost_eq(Solids.impact_damage(Solids.SLIDE_SPEED), 0.0, 1e-9, "SLIDE_SPEED 处刚好不掉血")
	Harness.assert_almost_eq(Solids.impact_damage(Solids.KILL_SPEED), 100.0, 1e-9, "KILL_SPEED 处必死")
	Harness.assert_almost_eq(Solids.impact_damage(9000.0), 100.0, 1e-9, "伤害封顶 100")


func test_shallow_means_pushed_in_by_a_moving_structure() -> void:
	Harness.assert_true(Solids.is_shallow(0.0), "刚碰到")
	Harness.assert_true(Solids.is_shallow(500.0), "被卫星推进来 500m:照常碰撞")
	Harness.assert_true(not (Solids.is_shallow(50000.0)), "陷入 50km:是传送进去了,放行")


func test_orbit_omega_is_keplerian() -> void:
	var r := Orb.UNIT * 100.0
	var period := TAU / Solids.orbit_omega(r)
	Harness.assert_true(period > 4980.0 and period < 5150.0, "地表高度的圆轨道一圈 ≈84 分钟(实际 %.0fs)" % period)
	var geo := TAU / Solids.orbit_omega(42164000.0)
	Harness.assert_true(geo > 85800.0 and geo < 86400.0, "真实同步轨道一圈 ≈23.9 小时(实际 %.0fs)" % geo)
	Harness.assert_true(Solids.orbit_omega(2.0 * r) < Solids.orbit_omega(r) * 0.36, "越高越慢(开普勒第三定律)")


func test_wheel_spin_gives_one_g_at_the_rim() -> void:
	var w := Solids.wheel_omega()
	var rim := Solids.WHEEL_R * Orb.UNIT
	Harness.assert_almost_eq(w * w * rim, 9.81, 0.02, "居住轮轮缘向心加速度 ≈ 1 g")
	var period := TAU / w
	Harness.assert_true(period > 2000.0 and period < 2200.0, "两千公里直径的轮子一圈 ≈35 分钟(实际 %.0fs)" % period)
	Harness.assert_true(w * rim > 2800.0 and w * rim < 3400.0, "轮缘速度与同步轨道速度同量级(%.0f m/s)" % (w * rim))


func test_orbit_pos_matches_the_satellite_shader_formula() -> void:
	var r := 110.0
	var phase := 1.3
	var inc := 0.4
	var node := 2.1
	# 着色器:rot_y(rot_x(rot_y((r,0,0), phase), inc), node),rot_x / rot_y 的定义见 space_satellites.gdshader
	var p := Vector3(r, 0.0, 0.0).rotated(Vector3.UP, phase).rotated(Vector3.RIGHT, inc).rotated(Vector3.UP, node)
	Harness.assert_vec_almost_eq(Solids.orbit_pos(r, phase, inc, node), p, 1e-4, "位置公式与着色器逐项相同")
	Harness.assert_almost_eq(p.length(), r, 1e-4, "在圆轨道上")
	var t := Solids.orbit_tangent(r, phase, inc, node)
	Harness.assert_almost_eq(t.normalized().dot(p.normalized()), 0.0, 1e-5, "切线垂直于向径")
	var dq := (Solids.orbit_pos(r, phase + 0.01, inc, node) - Solids.orbit_pos(r, phase - 0.01, inc, node)) / 0.02
	Harness.assert_vec_almost_eq(dq, t, 0.02, "方向导数 = 位置的导数(中心差分,步长 0.01rad)")


func test_nearest_returns_the_k_closest_sorted() -> void:
	var pts := PackedVector3Array([Vector3(10, 0, 0), Vector3(1, 0, 0), Vector3(3, 0, 0), Vector3(100, 0, 0), Vector3(2, 0, 0)])
	var got: PackedInt32Array = Solids.nearest(pts, Vector3.ZERO, 3, 1000.0)
	Harness.assert_eq(got.size(), 3, "要 3 个给 3 个")
	Harness.assert_eq(Array(got), [1, 4, 2], "由近到远:下标 1(1m)、4(2m)、2(3m)")
	Harness.assert_eq(Solids.nearest(pts, Vector3.ZERO, 3, 2.5).size(), 2, "超出 max_d 的不要")
	Harness.assert_eq(Solids.nearest(pts, Vector3.ZERO, 10, 1000.0).size(), 5, "不够 k 个就都给")
	Harness.assert_eq(Solids.nearest(pts, Vector3(500, 0, 0), 3, 10.0).size(), 0, "一个都不近")


func test_xform_and_scale_rebuild_every_solid() -> void:
	var pre := Transform3D(Basis(Vector3.UP, 0.5), Vector3(0.0, 100.0, 0.0))
	var one: Array = [Solids.mk(Solids.T_BOX, Transform3D(Basis.IDENTITY, Vector3(1.0, 2.0, 3.0)), 0.0, 0.0, Vector3(1, 1, 1))]
	var moved: Array = Solids.xform(one, pre)
	Harness.assert_eq(one[0]["xf"].origin, Vector3(1.0, 2.0, 3.0), "xform 不改原来的")
	Harness.assert_vec_almost_eq(moved[0]["xf"].origin, pre * Vector3(1.0, 2.0, 3.0), 1e-5, "xform 把实体挂到父变换下")
	var big: Array = Solids.scale_solids(one, 3.0)
	Harness.assert_vec_almost_eq(big[0]["half"], Vector3(3, 3, 3), 1e-6, "缩放:半长 ×k")
	Harness.assert_vec_almost_eq(big[0]["xf"].origin, Vector3(3.0, 6.0, 9.0), 1e-6, "缩放:位置 ×k")


func test_grid_finds_the_solids_around_a_point() -> void:
	var far := 42048600.0                      # 同步轨道环:离刚体原点 4.2e7m
	var solids: Array = Solids.torus_chain(far, 95565.0, Transform3D.IDENTITY)
	Harness.assert_true(solids.size() > 3000, "环的胶囊链(实际 %d 节)" % solids.size())
	var grid: Dictionary = Solids.build_grid(solids)
	var near: Dictionary = solids[100]
	var inside: Vector3 = (near["xf"] as Transform3D).origin          # 第 100 节的球心:一定在它里面
	var found: Array = Solids.grid_cell(grid, inside)
	Harness.assert_true(found.has(100), "点所在的格子里登记着罩住它的那一节")
	Harness.assert_true(found.size() < 12, "一格里只有邻近的几节(实际 %d)" % found.size())
	var way_off := inside + Vector3(0.0, 3000000.0, 0.0)             # 离环面 3000km
	Harness.assert_true(Solids.grid_cell(grid, way_off).is_empty(), "远离环面的格子是空的")
	# 盒子 + 球 + 胶囊 + 圆柱混在一起,各自的中点都能被找到;包围球也包得住
	var mix: Array = [
		Solids.mk(Solids.T_BOX, Transform3D(Basis.IDENTITY, Vector3(1000.0, 0.0, 0.0)), 0.0, 0.0, Vector3(10, 20, 30)),
		Solids.mk(Solids.T_SPHERE, Transform3D(Basis.IDENTITY, Vector3(5000.0, 0.0, 0.0)), 50.0),
		Solids.mk(Solids.T_CAPSULE, Transform3D(Basis.IDENTITY, Vector3(9000.0, 0.0, 0.0)), 5.0, 400.0),
		Solids.mk(Solids.T_CYLINDER, Transform3D(Basis.IDENTITY, Vector3(20000.0, 0.0, 0.0)), 30.0, 600.0),
	]
	var g2: Dictionary = Solids.build_grid(mix)
	for i in mix.size():
		var c: Vector3 = (mix[i]["xf"] as Transform3D).origin
		Harness.assert_true(Solids.grid_cell(g2, c).has(i), "第 %d 个实体的中点能查到它自己" % i)
		var sd: Dictionary = Solids.signed_distance(mix[i], mix[i]["xf"], c)
		Harness.assert_true(float(sd["d"]) < 0.0, "第 %d 个实体的中点在它里面(有符号距离 %.1f)" % [i, sd["d"]])
	for i in mix.size():
		var c: Vector3 = (mix[i]["xf"] as Transform3D).origin
		Harness.assert_true(c.distance_to(g2["c"]) + Solids.solid_radius(mix[i]) <= float(g2["r"]) + 1.0, "第 %d 个实体在粗网格的包围球里" % i)
	# 一个实体沾到的格子数不超过 8(格子边长 = 最大包围球的 2 倍)
	var per: Dictionary = {}
	for key in (g2["cells"] as Dictionary):
		for j in (g2["cells"] as Dictionary)[key]:
			per[j] = int(per.get(j, 0)) + 1
	for i in mix.size():
		# 登记时包围球外扩了 CLEAR_MARGIN:一轴上最多 1 + ceil(余量 / 最大包围半径) 个格子(这里 1 + 4 = 5)
		# (这一组里最大的包围半径是第 3 个圆柱的;一格边长 = 它的 2 倍)
		var most: int = int(floor(2.0 * (Solids.solid_radius(mix[3]) + Solids.CLEAR_MARGIN) / float(g2["cell"]))) + 2
		Harness.assert_true(int(per.get(i, 0)) <= most * most * most, "第 %d 个实体登记进 %d 个格子(≤%d)" % [i, int(per.get(i, 0)), most * most * most])
	# 外扩登记之后:离实体 3km 的格子是空的、1km 内的格子不空 —— "格子空 = CLEAR_MARGIN 以内没有任何实体"
	var beside: Transform3D = mix[0]["xf"]
	var far3: Vector3 = beside.origin - Vector3(10.0 + Solids.CLEAR_MARGIN + 1500.0, 0.0, 0.0)
	var near1: Vector3 = beside.origin - Vector3(10.0 + Solids.CLEAR_MARGIN - 1000.0, 0.0, 0.0)
	Harness.assert_true(Solids.grid_cell(g2, far3).is_empty(), "离盒子 3.5km:格子是空的")
	Harness.assert_true(not Solids.grid_cell(g2, near1).is_empty(), "离盒子 1km:格子不空(实体登记到了这里)")
	# 包围球是圆的、格子是方的:格子不空不等于真有东西在附近。再按线段到包围球的距离算一遍
	var aside: Vector3 = beside.origin - Vector3(10.0 + 2300.0, 0.0, 0.0)
	Harness.assert_true(not Solids.segment_reaches(mix, g2, aside, aside + Vector3(0.0, 50.0, 0.0), 64.0), "离盒子 2.3km 走 50m:够不着")
	Harness.assert_true(not Solids.segment_reaches(mix, g2, near1, near1 + Vector3(0.0, 50.0, 0.0), 64.0), "离盒子 1km 走 50m:够不着(格子不空,但按包围球算是空的)")
	var close: Vector3 = beside.origin - Vector3(60.0, 0.0, 0.0)
	Harness.assert_true(Solids.segment_reaches(mix, g2, close, close + Vector3(0.0, 50.0, 0.0), 64.0), "离盒子 50m:够得着")
	var mid: Vector3 = Vector3(1500.0, 0.0, 0.0)
	Harness.assert_true(not Solids.segment_reaches(mix, g2, mid, mid + Vector3(50.0, 0.0, 0.0), 64.0), "盒子 500m 外:够不着")
	# 这一步跨到隔壁格子:隔壁的候选没查,按够得着算
	var edge: Vector3 = Vector3(float(g2["lo"].x) + float(g2["cell"]) - 20.0, 0.0, 0.0)    # 第 0 格的右边界里侧 20m
	Harness.assert_true(Solids.segment_reaches(mix, g2, edge, edge + Vector3(50.0, 0.0, 0.0), 64.0), "跨到隔壁格子:保守算够得着")


func test_point_inside_sieves_the_cell_by_bounding_sphere() -> void:
	var solids: Array = Solids.torus_chain(42048600.0, 95565.0, Transform3D.IDENTITY)
	var near: Transform3D = solids[100]["xf"]
	# 掺一根 500km 长的梁(轨道环上就是这样):格子被它撑到 500km,一格里登记着十来节胶囊
	solids.append(Solids.mk(Solids.T_BOX, near, 0.0, 0.0, Vector3(800.0, 250000.0, 800.0)))
	var grid: Dictionary = Solids.build_grid(solids)
	var radial: Vector3 = near.origin.normalized()      # 环在刚体本地 XY 平面上,圆心在原点
	var tube: float = float(solids[100]["r"])
	# 离轴 200km:在 95.6km 粗的管子外面。格子里的候选有十来个,包围球罩得住它的只有那根梁(它也不包住这个点)
	var out_p: Vector3 = near.origin + radial * 200000.0
	var cand: Array = Solids.grid_cell(grid, out_p)
	var sieved := 0
	for i in cand:
		if out_p.distance_to((solids[i]["xf"] as Transform3D).origin) <= Solids.solid_radius(solids[i]) + 64.0:
			sieved += 1
	Harness.assert_true(cand.size() >= 10, "格子够大,候选够多(实际 %d)" % cand.size())
	Harness.assert_true(sieved * 10 <= cand.size(), "包围球粗筛后只剩零星几个(候选 %d → %d)" % [cand.size(), sieved])
	Harness.assert_true(Solids.point_inside(solids, grid, Transform3D.IDENTITY, out_p, cand, out_p).is_empty(), "管子外面的点不在任何实体里")
	# 离轴 1km:在管子里。报的是真正包住它的那几节,陷深 = 半径 − 1km(float32 在 4.2e7 米上一步就是 4 米,留 8 米余量),法线朝外
	var in_p: Vector3 = near.origin + radial * 1000.0
	var hits: Array = Solids.point_inside(solids, grid, Transform3D.IDENTITY, in_p, Solids.grid_cell(grid, in_p), in_p)
	var found := {}
	for h in hits:
		found[int(h["i"])] = h
	Harness.assert_true(found.has(100), "第 100 节包住了这个点")
	for i in found:
		Harness.assert_true(float(found[i]["depth"]) > 0.0, "第 %d 节:陷深为正" % i)
	Harness.assert_almost_eq(float(found[100]["depth"]), tube - 1000.0, 8.0, "陷深 = 半径 − 离轴距离")
	Harness.assert_true((found[100]["n"] as Vector3).dot(radial) > 0.99, "法线沿径向朝外")
	# 刚体摆到别处(平移 + 旋转):本地点换成它的世界点,结果一样
	var body_xf := Transform3D(Basis(Vector3.UP, 0.7), Vector3(1.0e6, -2.0e6, 3.0e6))
	var moved: Array = Solids.point_inside(solids, grid, body_xf, in_p, Solids.grid_cell(grid, in_p), body_xf * in_p)
	Harness.assert_eq(moved.size(), hits.size(), "刚体变换不改变结果")
	# 查询点不在任何格子里(远离这一片):空
	var away: Vector3 = near.origin + radial * 9000000.0
	Harness.assert_true(Solids.point_inside(solids, grid, Transform3D.IDENTITY, away, Solids.grid_cell(grid, away), away).is_empty(), "远离环面的点是空的")


func test_solid_radius_covers_every_type() -> void:
	Harness.assert_almost_eq(Solids.solid_radius(Solids.mk(Solids.T_BOX, Transform3D.IDENTITY, 0.0, 0.0, Vector3(3, 4, 0))), 5.0, 1e-6, "盒:半长的对角线")
	Harness.assert_almost_eq(Solids.solid_radius(Solids.mk(Solids.T_SPHERE, Transform3D.IDENTITY, 7.0)), 7.0, 1e-6, "球:半径")
	Harness.assert_almost_eq(Solids.solid_radius(Solids.mk(Solids.T_CAPSULE, Transform3D.IDENTITY, 2.0, 10.0)), 12.0, 1e-6, "胶囊:r + 半直段")
	Harness.assert_almost_eq(Solids.solid_radius(Solids.mk(Solids.T_CYLINDER, Transform3D.IDENTITY, 3.0, 4.0)), 5.0, 1e-6, "圆柱:sqrt(r² + hh²)")
