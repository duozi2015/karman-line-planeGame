# res://scripts/world/solid_field.gd
## 轨道设施的碰撞体 + 玩家的撞击响应。直接走 PhysicsServer3D(不建节点):一个设施(或一个会动的部件)
## 一个刚体,解析形状按米逐个挂上去;刚体变换永远不带缩放,所以几万公里长的环、缆索也能有精确的碰撞。
##
## 为什么不直接让物理引擎去撞:玩家刚体每一步都被飞行模型整体改写位置和速度(见 flight_controller),
## 解算器的接触对它不起作用;而且 Jolt 对"一开始就陷在形状里"的恢复只推出去八成多,深埋时会瞬移。
## 所以这里自己做:先按解析的有符号距离判"陷得多深"(浅 = 照常碰,深 = 放行),再对这一步想走的
## 位移做扫掠(body_test_motion,不会高速穿透薄板),撞上就停下、沿表面滑、按闭合速度掉血。

const Solids = preload("res://scripts/core/orbit_solids.gd")

const QUERY_LAYER := 4           # 专用查询替身所在的层(没有任何别的东西在这一层)
const MASK := 1 | QUERY_LAYER    # 玩家 / 敌机所在的层 + 查询层

var _space := RID()
var _query := RID()              # 玩家形状的查询替身:只认设施层
var _bodies: Dictionary = {}     # RID -> { name, solids, xf, lin_v, ang_v }
var _shapes: Dictionary = {}     # 形状缓存:同规格的形状共用一个 RID(环上几百节胶囊只是一份形状)
var _params: PhysicsTestMotionParameters3D = null
var _last := {}                  # 上一个形状的规格与 RID:圆环 / 缆索上相邻的形状规格全一样,直接复用
var resolve_us := 0              # 上一次 resolve 花的微秒(排查用)


func setup(space: RID) -> void:
	_space = space
	_params = PhysicsTestMotionParameters3D.new()


## 用一组实体(刚体本地坐标,米)建刚体。建好时不在物理空间里,set_active 才进去
func add_body(body_name: String, solids: Array, kinematic: bool = false) -> RID:
	var body := PhysicsServer3D.body_create()
	PhysicsServer3D.body_set_mode(body, PhysicsServer3D.BODY_MODE_KINEMATIC if kinematic else PhysicsServer3D.BODY_MODE_STATIC)
	PhysicsServer3D.body_set_collision_layer(body, Solids.LAYER)
	# 掩码必须含查询那一层:Jolt 对运动学体的扫掠 / 射线按"双向都要匹配"过滤,掩码为 0 的运动学体谁都看不见
	# (实测:居住轮 / 卫星 / 航天器的碰撞体全都扫不到)。设施之间不会互相碰 —— 静止 / 运动学体之间本来就没有解算
	PhysicsServer3D.body_set_collision_mask(body, MASK)
	for s in solids:
		PhysicsServer3D.body_add_shape(body, _shape(s), (s["xf"] as Transform3D))
	_bodies[body] = {
		"name": body_name, "solids": solids, "grid": Solids.build_grid(solids), "on": false,
		"xf": Transform3D.IDENTITY, "lin_v": Vector3.ZERO, "ang_v": Vector3.ZERO,
	}
	return body


func remove_all() -> void:
	for body in _bodies:
		PhysicsServer3D.body_set_space(body, RID())
		PhysicsServer3D.body_clear_shapes(body)
		PhysicsServer3D.free_rid(body)
	_bodies.clear()
	if _query.is_valid():
		PhysicsServer3D.body_set_space(_query, RID())
		PhysicsServer3D.body_clear_shapes(_query)
		PhysicsServer3D.free_rid(_query)
		_query = RID()
	for key in _shapes:
		PhysicsServer3D.free_rid(_shapes[key])
	_shapes.clear()


func body_count() -> int:
	return _bodies.size()


func shape_count() -> int:
	var n := 0
	for body in _bodies:
		n += PhysicsServer3D.body_get_shape_count(body)
	return n


## 进 / 出物理空间(设施只在离地 55km 以上画,碰撞体跟着一起出现和消失)。
## 不在空间里的刚体 contains_point 也不算:卫星池里没用上的那几个停在节点原点没摆位,而原点一 rebase 就是玩家脚下
func set_active(body: RID, on: bool) -> void:
	(_bodies[body] as Dictionary)["on"] = on
	PhysicsServer3D.body_set_space(body, _space if on else RID())


## 静止的设施:直接摆到节点坐标 tf
func place(body: RID, tf: Transform3D) -> void:
	(_bodies[body] as Dictionary)["xf"] = tf
	PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM, tf)


## 会动的部件(自转的居住轮、追光的太阳翼、航天器、卫星):摆过去。
## 速度由调用方按运动规律解析地给(不用前后两步的差分:画面节点按渲染帧转,逐物理帧差出来的角速度是抖的)。
## 撞击响应要用"相对于表面"的闭合速度 —— 被轮辐扫到和被静止的墙挡住不是一回事。
func move(body: RID, tf: Transform3D, lin_v: Vector3 = Vector3.ZERO, ang_v: Vector3 = Vector3.ZERO) -> void:
	var rec: Dictionary = _bodies[body]
	rec["xf"] = tf
	rec["lin_v"] = lin_v
	rec["ang_v"] = ang_v
	PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM, tf)


func body_transform(body: RID) -> Transform3D:
	return _bodies[body]["xf"]


## 表面上一点 p(节点坐标)自己的速度
func surface_velocity(body: RID, p: Vector3) -> Vector3:
	var rec: Dictionary = _bodies[body]
	return (rec["lin_v"] as Vector3) + (rec["ang_v"] as Vector3).cross(p - (rec["xf"] as Transform3D).origin)


## p 点落在哪些实体里面:[{ body, name, depth, normal }]。
## 不问引擎:Jolt 的点查询对这些超大形状不可靠(环体内部 95km 深处查不出来)。
## 走自己的粗网格(每个刚体一份)找到点附近的那几个实体,再用解析的有符号距离量它陷了多深。
var dbg_contains := 0
var dbg_sweep := 0
var dbg_sweeps := 0
var dbg_skip := 0
var dbg_surfv := 0

func contains_point(p: Vector3) -> Array:
	return _probe(p, Vector3.ZERO)["inside"]


## 一遍循环回答两件事(都是"这个点离哪些实体近"):
##   inside  点陷在哪些实体里(同 contains_point)
##   clear   这一步想走的 motion 够不着任何实体 —— 点在每个刚体里所在的粗网格格子都是空的。
##           格子按"包围球外扩 CLEAR_MARGIN"登记,格子空 = 那么远以内没有实体;会动的部件(卫星 7km/s、
##           轮辐 3km/s)一步最多走 120m,远小于这个余量。离设施远的时候据此跳过引擎的扫掠:
##           它在物理步内调用一次要 ~1ms(同样的调用在步外只要 ~0.15ms,原因没查到),是设施在场时每一步最大的开销。
func _probe(p: Vector3, motion: Vector3) -> Dictionary:
	var out: Array = []
	var clear := motion.length() + 64.0 < Solids.CLEAR_MARGIN      # 64m = 机体自己的大小
	if not _space.is_valid():
		return {"inside": out, "clear": false}
	for body in _bodies:
		var rec: Dictionary = _bodies[body]
		if not rec["on"]:
			continue
		var xf: Transform3D = rec["xf"]
		var lp: Vector3 = xf.basis.transposed() * (p - xf.origin)     # 刚体本地
		var grid: Dictionary = rec["grid"]
		var reach: float = float(grid["r"]) + (Solids.CLEAR_MARGIN if clear else 0.0)
		if lp.distance_to(grid["c"]) > reach:
			continue
		var cand: Array = Solids.grid_cell(grid, lp)
		if clear and Solids.segment_reaches(rec["solids"], grid, lp, lp + xf.basis.transposed() * motion, 64.0):
			clear = false
		if lp.distance_to(grid["c"]) > float(grid["r"]):
			continue
		dbg_contains += 1
		for inside in Solids.point_inside(rec["solids"], grid, xf, lp, cand, p):
			out.append({"body": body, "name": rec["name"], "depth": inside["depth"], "normal": inside["n"]})
	return {"inside": out, "clear": clear}


## 查询替身:一个形状和玩家机体一样的静止刚体,掩码只有设施层,放在没人用的一层上。
## 不直接拿玩家刚体去扫掠,是因为玩家的掩码里还有地形 / 敌机那一层 —— Terrain3D 在节点坐标原点留着一个
## 碰撞刚体(64 个空高度图),浮动原点挪到玩家脚下之后它就在玩家旁边,扫掠会撞上这个"幻影地形"。
func _query_for(player: RID) -> RID:
	if _query.is_valid():
		return _query
	_query = PhysicsServer3D.body_create()
	PhysicsServer3D.body_set_mode(_query, PhysicsServer3D.BODY_MODE_STATIC)
	PhysicsServer3D.body_set_collision_layer(_query, QUERY_LAYER)
	PhysicsServer3D.body_set_collision_mask(_query, Solids.LAYER)
	for i in PhysicsServer3D.body_get_shape_count(player):
		PhysicsServer3D.body_add_shape(_query, PhysicsServer3D.body_get_shape(player, i), PhysicsServer3D.body_get_shape_transform(player, i))
	PhysicsServer3D.body_set_state(_query, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D.IDENTITY)
	PhysicsServer3D.body_set_space(_query, _space)
	return _query


## 玩家机体(player 刚体的形状)从 from 出发、这一步想走 motion。返回:
##   moved   实际位移(节点坐标)· vel 撞后的速度 · damage 掉多少血 · closing 法向闭合速度 · hit 撞到了什么
##   rid / point  那一下撞上的刚体和碰撞点(排查用)。hit = "?" 表示撞的不是这里管的设施(敌机、子弹……)。
## 没撞上时 moved == motion、vel 原样返回。
func resolve(from: Transform3D, motion: Vector3, vel: Vector3, player: RID) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var probe: Dictionary = _probe(from.origin, motion)
	var exclude: Array = []
	var pushed := {}                         # 会动的部件转进机体里的那一下(扫掠只看机体自己的位移,看不见它)
	for c in probe["inside"]:
		var surf: Vector3 = surface_velocity(c["body"], from.origin)
		var rec: Dictionary = _bodies[c["body"]]
		var moving: bool = (rec["lin_v"] as Vector3).length_squared() > 0.0 or (rec["ang_v"] as Vector3).length_squared() > 0.0
		if (vel - surf).dot(c["normal"]) > 0.0:
			exclude.append(c["body"])        # 在里面、正朝外飞:放行(否则从深处往外飞、快到壳面时会被当成撞上)
		elif not Solids.is_shallow(c["depth"]):
			exclude.append(c["body"])        # 陷在结构深处:这一步当它不存在,让它自己飞出来
		elif moving and (pushed.is_empty() or float(c["depth"]) < float(pushed["depth"])):
			# 浅、相对表面朝里:是部件扫进来了(悬停的飞机被转过来的轮辐打中)。单独算,不让扫掠再处理一次
			exclude.append(c["body"])
			pushed = {"body": c["body"], "name": c["name"], "depth": c["depth"], "n": c["normal"], "surf": surf}
	var moved := Vector3.ZERO
	var rem := motion
	var damage := 0.0
	var closing := 0.0
	var hit := ""
	var hit_rid := RID()
	var hit_point := Vector3.ZERO
	if probe["clear"]:                        # 离任何实体都还有 CLEAR_MARGIN 远:这一步不用扫掠
		dbg_skip += 1
		resolve_us = Time.get_ticks_usec() - t0
		return {"moved": motion, "vel": vel, "damage": 0.0, "closing": 0.0, "hit": "", "rid": RID(), "point": Vector3.ZERO}
	var query := _query_for(player)
	for _i in 3:                             # 撞上之后把剩下的位移投影到表面上继续走(棱角处可能再撞一次)
		if rem.length_squared() < 1.0e-8:
			break
		_params.from = Transform3D(from.basis, from.origin + moved)
		_params.motion = rem
		_params.exclude_bodies = exclude
		var r := PhysicsTestMotionResult3D.new()
		var ts := Time.get_ticks_usec()
		var got := PhysicsServer3D.body_test_motion(query, _params, r)
		dbg_sweep += Time.get_ticks_usec() - ts
		dbg_sweeps += 1
		if not got:
			moved += rem
			break
		moved += r.get_travel()
		rem = r.get_remainder()
		if r.get_collision_count() == 0:
			continue
		var n := r.get_collision_normal(0)
		var rid := r.get_collider_rid(0)
		var surf: Vector3 = surface_velocity(rid, r.get_collision_point(0)) if _bodies.has(rid) else Vector3.ZERO
		var cr: Dictionary = Solids.contact_response(vel, n, surf)
		vel = cr["vel"]
		damage = maxf(damage, cr["damage"])
		if cr["closing"] >= closing:
			closing = cr["closing"]
			hit = (_bodies[rid]["name"] as String) if _bodies.has(rid) else "?"
			hit_rid = rid
			hit_point = r.get_collision_point(0)
		rem = rem - n * rem.dot(n)
	if hit == "" and not pushed.is_empty():
		var n: Vector3 = pushed["n"]
		var cr: Dictionary = Solids.contact_response(vel, n, pushed["surf"])
		if float(cr["closing"]) > 0.0:
			vel = cr["vel"]
			damage = cr["damage"]
			closing = cr["closing"]
			hit = pushed["name"]
			hit_rid = pushed["body"]
			hit_point = from.origin
			# 顶回表面上:慢结构一步只推一点;快结构(轮辐 1.8km/s)这一下就是坠毁,推多远无所谓
			moved += n * minf(float(pushed["depth"]), closing / 15.0)
	resolve_us = Time.get_ticks_usec() - t0
	return {"moved": moved, "vel": vel, "damage": damage, "closing": closing, "hit": hit,
		"rid": hit_rid, "point": hit_point}


func _shape(s: Dictionary) -> RID:
	var type := int(s["type"])
	var r := float(s["r"])
	var hh := float(s["hh"])
	var half: Vector3 = s["half"]
	if type == Solids.T_CAPSULE and hh <= 0.0:
		type = Solids.T_SPHERE
	# 快路径:和上一个形状同规格(圆环 / 缆索 / 桁架上成百上千个形状规格都一样)
	if type == int(_last.get("type", -1)) and is_equal_approx(r, float(_last.get("r", -1.0))) \
			and is_equal_approx(hh, float(_last.get("hh", -1.0))) and (half as Vector3).is_equal_approx(_last.get("half", Vector3.INF)):
		return _last["rid"]
	# 同规格的形状共用(尺寸归到厘米)
	var key := "%d|%s|%s|%s|%s|%s" % [type, _q(r), _q(hh), _q(half.x), _q(half.y), _q(half.z)]
	if _shapes.has(key):
		_last = {"type": type, "r": r, "hh": hh, "half": half, "rid": _shapes[key]}
		return _shapes[key]
	var rid: RID
	match type:
		Solids.T_BOX:
			rid = PhysicsServer3D.box_shape_create()
			# 盒子的数据是"半长",不是全长(4.7.1 实测:节点上 size=1 的 BoxShape3D 在服务器上存的是 (0.5,0.5,0.5))。
			# 曾经按全长传进去,所有盒子都大了一倍 —— 太阳翼挡住了轮辐之间的窗口,ISS 的体素粘成一团
			PhysicsServer3D.shape_set_data(rid, half)
		Solids.T_SPHERE:
			rid = PhysicsServer3D.sphere_shape_create()
			PhysicsServer3D.shape_set_data(rid, maxf(r, 0.01))
		Solids.T_CAPSULE:
			rid = PhysicsServer3D.capsule_shape_create()
			PhysicsServer3D.shape_set_data(rid, {"radius": maxf(r, 0.01), "height": hh * 2.0 + r * 2.0})
		_:
			rid = PhysicsServer3D.cylinder_shape_create()
			PhysicsServer3D.shape_set_data(rid, {"radius": maxf(r, 0.01), "height": hh * 2.0})
	_shapes[key] = rid
	_last = {"type": type, "r": r, "hh": hh, "half": half, "rid": rid}
	return rid


static func _q(v: float) -> String:
	return "%.2f" % v
