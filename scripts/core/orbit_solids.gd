# res://scripts/core/orbit_solids.gd
## 轨道设施的"实体"(纯逻辑,无场景 / 物理依赖):图元 → 碰撞形状、圆环 / 车削件 / 长缆的逼近、
## 网格的体素化、解析的有符号距离(判"机体中心是不是陷在结构里")、撞击响应、圆轨道角速度。
##
## 形状只有四种,都是有符号距离有闭式解的解析体:
##   T_BOX 长方体(半长 half)· T_SPHERE 球(半径 r)· T_CAPSULE 胶囊(轴 = 本地 Y,r + 半直段 hh)
##   T_CYLINDER 圆柱(轴 = 本地 Y,r + 半高 hh)
## 一个实体 = { type, half, r, hh, xf },xf = 它在所属刚体坐标系里的位姿(米,不带缩放)。

class_name OrbitSolids
extends RefCounted

const Orb := preload("res://scripts/core/orbit_structures.gd")
const OrbitS := preload("res://scripts/core/orbit.gd")

enum { T_BOX, T_SPHERE, T_CAPSULE, T_CYLINDER }

const LAYER := 2                   # 物理层:轨道设施(玩家掩码要含它;机炮 / 敌机射线默认全含 → 打不穿)
const SAG := 16.0                  # 环体 / 居住轮这类会被贴着飞的圆环:胶囊链的弦高(米),碰撞面与真实环面差 ±SAG/2 = ±8m
                                   # (机体才 12m 长;最初定 1km,实机会先钻进可见的壳里才被拦住)
const SAG_COARSE := 240.0          # 两侧细轨:弦高 ±120m(细轨截面半径 28.7km,看不出来)
const SAG_SHELL := 2400.0          # 薄壳车削件(碟形天线):壳本身就有 ~28km 厚,±1.2km 无所谓
const MAX_LEN := 500000.0          # 单个形状的最大长度(米):更长的缆索切成胶囊链
const CLEAR_MARGIN := 2000.0       # 粗网格登记时包围球外扩这么多(米):玩家所在的格子是空的 = 这一步够不着任何实体
const MIN_DIM := 0.0               # 图元最小边(单位)不到它就不算实体;0 = 全算,细杆和贴面小盒用 solid = false 明确排除
const SHALLOW := 1000.0            # 机体中心陷入不超过这个深度 = 被运动着的结构推进来的,照常碰撞;
                                   # 更深 = 传送 / 出生在结构里面了 → 放行,让它自己飞出来(不能卡死)
const SLIDE_SPEED := 40.0          # 法向闭合速度低于它:只滑不跳、不掉血(贴着壳体蹭过去)
const KILL_SPEED := 150.0          # 法向闭合速度到它:坠毁
const RESTITUTION := 0.15
const TANGENT_KEEP := 0.7
const G := 9.81
const WHEEL_R := 16.0              # 枢纽站居住轮的主环半径(单位,与 orbit_yard 的 add_torus 一致)


# ---------------------------------------------------------------- 实体构造

static func mk(type: int, xf: Transform3D, r: float = 0.0, hh: float = 0.0, half: Vector3 = Vector3.ZERO) -> Dictionary:
	return {"type": type, "half": half, "r": r, "hh": hh, "xf": xf}


## 单位坐标系的图元变换(尺寸写在缩放里)→ 米。旋转保留,缩放与平移各乘 UNIT
static func to_metres(xf_unit: Transform3D) -> Transform3D:
	var s := xf_unit.basis.get_scale()
	return Transform3D(xf_unit.basis.orthonormalized().scaled_local(s * Orb.UNIT), xf_unit.origin * Orb.UNIT)


## 只含旋转和平移的单位变换 → 米(设施根下子节点的摆放)
static func rigid_to_metres(xf_unit: Transform3D) -> Transform3D:
	return Transform3D(xf_unit.basis.orthonormalized(), xf_unit.origin * Orb.UNIT)


## 单位盒(尺寸 = 缩放)→ 长方体。xf 已是米
static func prim_box(xf_m: Transform3D) -> Dictionary:
	var size := xf_m.basis.get_scale()
	return mk(T_BOX, Transform3D(xf_m.basis.orthonormalized(), xf_m.origin), 0.0, 0.0, size * 0.5)


## 圆柱 / 圆台:圆台取大的一头
static func prim_cyl(xf_m: Transform3D, r_top: float, r_bot: float, h: float) -> Dictionary:
	return cylinder(xf_m, maxf(r_top, r_bot), h)


static func cylinder(xf_m: Transform3D, r: float, h: float) -> Dictionary:
	return mk(T_CYLINDER, xf_m, r, h * 0.5)


static func sphere(xf_m: Transform3D, r: float) -> Dictionary:
	return mk(T_SPHERE, xf_m, r)


static func capsule(xf_m: Transform3D, r: float, hh: float) -> Dictionary:
	return mk(T_CAPSULE, xf_m, r, hh)


## 把本地 Y 轴转到 dir 的旋转
static func y_to(dir: Vector3) -> Basis:
	var d := dir.normalized()
	var axis := Vector3.UP.cross(d)
	if axis.length_squared() < 1e-12:
		return Basis.IDENTITY if d.y > 0.0 else Basis(Vector3.RIGHT, PI)
	return Basis(axis.normalized(), atan2(axis.length(), Vector3.UP.dot(d)))


## 一圈半径 ring_r(米)的圆,用弦长多长的一圈胶囊逼近:弦高 ≤ sag
static func chain_count(ring_r: float, sag: float = SAG) -> int:
	return maxi(8, int(ceil(TAU * sqrt(maxf(ring_r, 1.0) / (8.0 * sag)))))


## 圆环(主环在本地 XY 平面)→ 一圈首尾相接的胶囊(正 n 边形的边,顶点在圆周上)。
## 弦在弧内:边中点比圆周靠里一个弦高 s = R(1−cos(π/n))。把每节胶囊加粗 s/4、往外挪 s/4,
## 碰撞面在顶点处鼓出圆外 s/2、在边中点陷进圆内 s/2 —— 误差对称,都在 ±sag/2 以内,且首尾仍然相接。
static func torus_chain(ring_r: float, tube_r: float, xf_m: Transform3D, sag: float = SAG) -> Array:
	var n := chain_count(ring_r, sag)
	var step := TAU / float(n)
	var half := PI / float(n)
	var chord := 2.0 * ring_r * sin(half)            # 正多边形的边长
	var drop := ring_r * (1.0 - cos(half))          # 实际弦高(≤ sag)
	var pad := drop * 0.25
	var out: Array = []
	for i in n:
		var mid := (float(i) + 0.5) * step
		var pos := Vector3(cos(mid), sin(mid), 0.0) * (ring_r * cos(half) + pad)
		var tangent := Vector3(-sin(mid), cos(mid), 0.0)
		out.append(capsule(xf_m * Transform3D(y_to(tangent), pos), tube_r + pad, chord * 0.5))
	return out


## 沿本地 Y 的长圆柱 / 缆索:不超过 MAX_LEN 的用圆柱,更长的切成首尾相接的一串。
## 中间是胶囊(半球端头落在相邻一节内部,接缝处是光滑的圆管);首尾两节是圆柱 —— 两端必须是平的,跟看得见的
## 圆柱端面一致。全用胶囊的话两头的半球会比端面多伸出一个半径:枢纽轴杆那里多出 191km,从端部旁边飞过会撞上看不见的墙。
## 圆柱挨着胶囊的地方,胶囊的半球头整个落在圆柱内部,接缝同样是光滑的。
static func rod_chain(r: float, h: float, xf_m: Transform3D) -> Array:
	var n := maxi(1, int(ceil(h / MAX_LEN)))
	var seg := h / float(n)
	var out: Array = []
	for i in n:
		var yc := (float(i) + 0.5) * seg - h * 0.5
		var xf := xf_m * Transform3D(Basis.IDENTITY, Vector3(0.0, yc, 0.0))
		out.append(cylinder(xf, r, seg) if i == 0 or i == n - 1 else capsule(xf, r, seg * 0.5))
	return out


## 车削件(profile = (半径, 高度) 折线,米,绕本地 Y 旋转):
##   shell = false:从轴心填实,每段取两头里大的半径当一个圆柱(锚定塔这类实心件;里面本来就进不去)
##   shell = true :薄壳,每段折线用一圈胶囊铺出来(碟形天线:凹面要留着能飞进去)
static func lathe(profile: PackedVector2Array, xf_m: Transform3D, shell: bool, sag: float = SAG_SHELL) -> Array:
	var out: Array = []
	for j in range(profile.size() - 1):
		var p0 := profile[j]
		var p1 := profile[j + 1]
		var yc := (p0.y + p1.y) * 0.5
		var at := xf_m * Transform3D(Basis.IDENTITY, Vector3(0.0, yc, 0.0))
		if shell:
			var tube := p0.distance_to(p1) * 0.5
			var rm := (p0.x + p1.x) * 0.5
			if rm < tube * 1.05:
				out.append(sphere(at, tube))
			else:
				out.append_array(torus_chain(rm, tube, at, sag))
		else:
			var r := maxf(p0.x, p1.x)
			if r < 1.0:
				continue
			out.append(cylinder(at, r, maxf(absf(p1.y - p0.y), 1.0)))
	return out


## 批量前置一个刚体变换(xf 在外)
static func xform(solids: Array, xf: Transform3D) -> Array:
	var out: Array = []
	for s in solids:
		var d: Dictionary = s.duplicate()
		d["xf"] = xf * (d["xf"] as Transform3D)
		out.append(d)
	return out


## 批量缩放(刚体变换不带缩放,所以尺寸和位置一起乘)
static func scale_solids(solids: Array, k: float) -> Array:
	var out: Array = []
	for s in solids:
		var d: Dictionary = s.duplicate()
		d["half"] = (d["half"] as Vector3) * k
		d["r"] = float(d["r"]) * k
		d["hh"] = float(d["hh"]) * k
		var xf: Transform3D = d["xf"]
		d["xf"] = Transform3D(xf.basis, xf.origin * k)
		out.append(d)
	return out


# ---------------------------------------------------------------- 网格 → 体素长方体

## 归一化网格(最长边 = 1,资产已归好;包围盒由调用方给)按最长边分 cells 格。分块执行:每块处理
## tris 个三角形,voxel_step 返回 true 表示扫完了;voxel_finish 把占用的格子沿 X 合并成条,再按 k 放大成米。
## ISS 有 17 万个三角形,一次做完要小半秒 —— 拆到多个物理帧里做,场景加载和爬升都不卡。
static func voxel_begin(verts: PackedVector3Array, indices: PackedInt32Array, cells: int, aabb: AABB) -> Dictionary:
	var ext := aabb.size
	return {
		"verts": verts, "idx": indices, "lo": aabb.position, "n": cells,
		"cs": maxf(maxf(ext.x, ext.y), maxf(ext.z, 1e-6)) / float(cells),
		"grid": PackedByteArray(), "next": 0,
	}


static func voxel_step(job: Dictionary, tris: int) -> bool:
	var verts: PackedVector3Array = job["verts"]
	var idx: PackedInt32Array = job["idx"]
	# Packed 数组是写时复用:从字典里取出来改了要写回去,否则改的只是一份副本
	var grid: PackedByteArray = job["grid"]
	var n: int = job["n"]
	if grid.is_empty():
		grid.resize(n * n * n)
	var lo: Vector3 = job["lo"]
	var inv := 1.0 / float(job["cs"])
	var end := mini(int(job["next"]) + tris * 3, idx.size())
	var i := int(job["next"])
	while i < end:
		var a := verts[idx[i]]
		var b := verts[idx[i + 1]]
		var c := verts[idx[i + 2]]
		var mn := a.min(b).min(c)
		var mx := a.max(b).max(c)
		var x0 := clampi(int((mn.x - lo.x) * inv), 0, n - 1)
		var x1 := clampi(int((mx.x - lo.x) * inv), 0, n - 1)
		var y0 := clampi(int((mn.y - lo.y) * inv), 0, n - 1)
		var y1 := clampi(int((mx.y - lo.y) * inv), 0, n - 1)
		var z0 := clampi(int((mn.z - lo.z) * inv), 0, n - 1)
		var z1 := clampi(int((mx.z - lo.z) * inv), 0, n - 1)
		for z in range(z0, z1 + 1):
			var zo := (z * n) * n
			for y in range(y0, y1 + 1):
				var yo := zo + y * n
				for x in range(x0, x1 + 1):
					grid[yo + x] = 1
		i += 3
	job["grid"] = grid
	job["next"] = end
	return end >= idx.size()


static func voxel_finish(job: Dictionary, k: float) -> Array:
	var grid: PackedByteArray = job["grid"]
	var n: int = job["n"]
	var lo: Vector3 = job["lo"]
	var cs: float = float(job["cs"]) * k
	var base := lo * k
	var out: Array = []
	for z in n:
		for y in n:
			var row := (z * n + y) * n
			var x := 0
			while x < n:
				if grid[row + x] == 0:
					x += 1
					continue
				var x0 := x
				while x < n and grid[row + x] != 0:
					x += 1
				var run := float(x - x0)
				out.append(mk(T_BOX, Transform3D(Basis.IDENTITY, base
						+ Vector3((float(x0) + run * 0.5) * cs, (float(y) + 0.5) * cs, (float(z) + 0.5) * cs)),
						0.0, 0.0, Vector3(run * cs * 0.5, cs * 0.5, cs * 0.5)))
	return out


# ---------------------------------------------------------------- 粗网格索引

## 实体的包围球半径
static func solid_radius(s: Dictionary) -> float:
	match int(s["type"]):
		T_BOX:
			return (s["half"] as Vector3).length()
		T_SPHERE:
			return float(s["r"])
		T_CAPSULE:
			return float(s["r"]) + float(s["hh"])
		_:
			return sqrt(float(s["r"]) * float(s["r"]) + float(s["hh"]) * float(s["hh"]))


## 一组实体的粗网格(判"一个点在不在其中某个实体里面"用):每个实体按包围球登记进所有沾边的格子,
## 查一个点时只看它所在的那一格。格子边长取最大包围球的 2 倍,所以一个实体最多沾 2×2×2 个格子。
## 一个设施几千个实体,逐个算有符号距离太慢;这个索引让每次查询只算几个。
## 格子被最长的实体撑着(轨道梁一节 500km → 格子 459km),所以一格里仍可能登记着几百个:
## cc / br 是每个实体的球心和包围半径(按实体下标),查询时先用它们粗筛,见 point_inside。
## 登记时包围球外扩 CLEAR_MARGIN,所以"玩家所在的格子是空的" = CLEAR_MARGIN 以内没有任何实体:
## 离设施远的那大部分飞行时间,碰撞场据此直接跳过引擎的扫掠(在物理步内调用一次要 ~1ms)。
static func build_grid(solids: Array) -> Dictionary:
	var lo := Vector3.INF
	var hi := Vector3(-INF, -INF, -INF)
	var ext := 0.0
	var cc := PackedVector3Array()
	var br := PackedFloat32Array()
	cc.resize(solids.size())
	br.resize(solids.size())
	for i in solids.size():
		var s: Dictionary = solids[i]
		var rs := solid_radius(s)
		var c: Vector3 = (s["xf"] as Transform3D).origin
		cc[i] = c
		br[i] = rs
		lo = lo.min(c - Vector3.ONE * rs)
		hi = hi.max(c + Vector3.ONE * rs)
		ext = maxf(ext, rs)
	var cell := maxf(ext * 2.0, 1.0)
	var cells: Dictionary = {}
	for i in solids.size():
		var rs: float = br[i] + CLEAR_MARGIN
		var c: Vector3 = cc[i]
		var c0 := Vector3i(((c - Vector3.ONE * rs - lo) / cell).floor())
		var c1 := Vector3i(((c + Vector3.ONE * rs - lo) / cell).floor())
		for gx in range(c0.x, c1.x + 1):
			for gy in range(c0.y, c1.y + 1):
				for gz in range(c0.z, c1.z + 1):
					var key := Vector3i(gx, gy, gz)
					if cells.has(key):
						(cells[key] as Array).append(i)
					else:
						cells[key] = [i]
	return {"lo": lo, "cell": cell, "cells": cells, "c": (lo + hi) * 0.5, "r": (hi - lo).length() * 0.5, "cc": cc, "br": br}


## 点 lp(刚体本地坐标)所在的格子
static func cell_key(grid: Dictionary, lp: Vector3) -> Vector3i:
	return Vector3i(((lp - (grid["lo"] as Vector3)) / float(grid["cell"])).floor())


## 点 lp(刚体本地坐标)所在格子里的实体下标(空数组 = 这一片一个实体都没有)
static func grid_cell(grid: Dictionary, lp: Vector3) -> Array:
	return (grid["cells"] as Dictionary).get(cell_key(grid, lp), [])


## 这一步的位移 lp0 → lp1(刚体本地坐标),机体再往外算 pad,够不够得着附近任何一个实体(按包围球算)。
## 格子不空只说明有大个头的包围球沾到这一格(环体胶囊的包围球半径 104km);这里按线段到各个包围球的距离再筛一遍。
## 线段上任何一点到较近的那个端点都不超过半长,所以"两端到球面的距离的较小值 − 半长"是它离线段距离的下界。
## 没登记进这个格子的实体,包围球离这个格子还有 CLEAR_MARGIN 远(登记时外扩过)—— 所以调用方只在
## 位移 + pad < CLEAR_MARGIN 时用它;位移跨到隔壁格子时隔壁的候选没查,一律按够得着算。
static func segment_reaches(solids: Array, grid: Dictionary, lp0: Vector3, lp1: Vector3, pad: float) -> bool:
	var key0 := cell_key(grid, lp0)
	if key0 != cell_key(grid, lp1):
		return true
	var half := lp0.distance_to(lp1) * 0.5
	var cc: PackedVector3Array = grid["cc"]
	var br: PackedFloat32Array = grid["br"]
	for i_v in (grid["cells"] as Dictionary).get(key0, []):
		var i: int = i_v
		if minf((lp0 - cc[i]).length(), (lp1 - cc[i]).length()) - br[i] - half <= pad:
			return true
	return false


## 点 p(刚体本地坐标 lp)落在哪些实体里面:[{ i, depth, n }],i 是 solids 里的下标,depth / n 是世界系的陷深和朝外的法线。
## cand = lp 所在格子里的实体下标(grid_cell);空数组直接返回。
## 先按包围球粗筛 —— 一次只是几步减法和乘法;过了的才去算有符号距离(贵一个数量级)。
## 余量 64m:float32 在 4 万公里外一格就是 4 米,球心、查询点各自都有舍入。
static func point_inside(solids: Array, grid: Dictionary, body_xf: Transform3D, lp: Vector3, cand: Array, p: Vector3) -> Array:
	var out: Array = []
	var cc: PackedVector3Array = grid["cc"]
	var br: PackedFloat32Array = grid["br"]
	for i_v in cand:
		var i: int = i_v
		var rs: float = br[i] + 64.0
		if (lp - cc[i]).length_squared() > rs * rs:
			continue
		var solid: Dictionary = solids[i]
		var sd: Dictionary = signed_distance(solid, body_xf * (solid["xf"] as Transform3D), p)
		if float(sd["d"]) < 0.0:
			out.append({"i": i, "depth": -float(sd["d"]), "n": sd["n"]})
	return out


# ---------------------------------------------------------------- 有符号距离

## 点 p 到实体的带符号距离(负 = 在内部)与外法线,都在世界(节点)系。xf = 实体的世界位姿
## 法线永远是非零单位向量:点正好在轴心 / 面心上时朝 +X / +Y(被转动的部件顶到的那条判定要拿它算闭合速度)
static func signed_distance(solid: Dictionary, xf: Transform3D, p: Vector3) -> Dictionary:
	var lp: Vector3 = xf.basis.transposed() * (p - xf.origin)     # xf 的基是正交的
	var d := 0.0
	var n := Vector3.ZERO
	match int(solid["type"]):
		T_BOX:
			var q := lp.abs() - (solid["half"] as Vector3)
			var out := Vector3(maxf(q.x, 0.0), maxf(q.y, 0.0), maxf(q.z, 0.0))
			d = out.length() + minf(maxf(q.x, maxf(q.y, q.z)), 0.0)
			if d < 0.0:
				# 离哪一面最近就从哪面出去;法线指向实体外
				if q.x >= q.y and q.x >= q.z:
					n = Vector3(_sgn(lp.x), 0.0, 0.0)
				elif q.y >= q.z:
					n = Vector3(0.0, _sgn(lp.y), 0.0)
				else:
					n = Vector3(0.0, 0.0, _sgn(lp.z))
			elif out.length_squared() > 0.0:
				# 外面:从最近的面点指过来(棱角处是斜的)
				n = Vector3(_sgn(lp.x) * out.x, _sgn(lp.y) * out.y, _sgn(lp.z) * out.z)
		T_SPHERE:
			var l := lp.length()
			d = l - float(solid["r"])
			n = lp / l if l > 0.0 else Vector3.UP
		T_CAPSULE:
			var q := lp - Vector3(0.0, clampf(lp.y, -float(solid["hh"]), float(solid["hh"])), 0.0)
			var l := q.length()
			d = l - float(solid["r"])
			n = q / l if l > 0.0 else Vector3.UP
		T_CYLINDER:
			var dr := sqrt(lp.x * lp.x + lp.z * lp.z) - float(solid["r"])
			var dy := absf(lp.y) - float(solid["hh"])
			d = minf(maxf(dr, dy), 0.0) + Vector2(maxf(dr, 0.0), maxf(dy, 0.0)).length()
			var rr := sqrt(lp.x * lp.x + lp.z * lp.z)
			if d < 0.0:
				if dr >= dy:
					n = Vector3(lp.x / rr, 0.0, lp.z / rr) if rr > 0.0 else Vector3(1.0, 0.0, 0.0)
				else:
					n = Vector3(0.0, _sgn(lp.y), 0.0)
			else:
				# 外面:侧面和端面各自的方向叠加(棱上是斜的)
					n = Vector3(lp.x / rr * maxf(signf(dr), 0.0), _sgn(lp.y) * maxf(signf(dy), 0.0), lp.z / rr * maxf(signf(dr), 0.0)) \
						if rr > 0.0 else Vector3(0.0, _sgn(lp.y), 0.0)
	if n.is_zero_approx():                  # 正好落在面上(d = 0):随便给一个确定的
		n = Vector3.UP
	return {"d": d, "n": (xf.basis * n).normalized()}


## 带符号的 +1 / −1(0 算 +1)
static func _sgn(v: float) -> float:
	return -1.0 if v < 0.0 else 1.0


# ---------------------------------------------------------------- 撞击响应

## 法向闭合速度 → 伤害(0..100)。SLIDE_SPEED 以下不掉血,KILL_SPEED 起必死
static func impact_damage(closing: float) -> float:
	return clampf((closing - SLIDE_SPEED) / (KILL_SPEED - SLIDE_SPEED), 0.0, 1.0) * 100.0


## 撞上外法线为 n 的表面。n / vel / surf_v 同一坐标系,surf_v = 表面那一点自己的速度(转动的轮辐、
## 飞过来的卫星;静止结构传 ZERO)。
##   慢慢贴上去(闭合速度 < SLIDE_SPEED):只消掉法向分量,切向原样保留 → 沿着壳体滑
##   撞上去:法向按恢复系数弹回、切向打折,并按闭合速度掉血
static func contact_response(vel: Vector3, n: Vector3, surf_v: Vector3 = Vector3.ZERO) -> Dictionary:
	var rel := vel - surf_v
	var vn := rel.dot(n)
	if vn >= 0.0:
		return {"vel": vel, "damage": 0.0, "closing": 0.0}
	var closing := -vn
	var hard := closing > SLIDE_SPEED
	var rel_n := n * vn
	var rel_t := rel - rel_n
	var rel_new := rel_t * (TANGENT_KEEP if hard else 1.0) - rel_n * (RESTITUTION if hard else 0.0)
	return {"vel": surf_v + rel_new, "damage": impact_damage(closing), "closing": closing}


## 中心陷入 depth(米)要不要当成"撞上了"。浅 = 被运动着的结构推进来的(卫星 7km/s 一步 120m,
## 轮辐 3km/s 一步 50m),照常碰撞;深 = 出生 / 传送进了结构内部,放行,否则永远出不来
static func is_shallow(depth: float) -> bool:
	return depth <= SHALLOW


# ---------------------------------------------------------------- 轨道运动

## 圆轨道角速度(开普勒):近地一圈约 85 分钟。ISS / 哈勃 / 卫星都按它走,才能追上去交会
static func orbit_omega(r_m: float) -> float:
	return sqrt(OrbitS.GM / (r_m * r_m * r_m))


## 枢纽站居住轮的自转:轮缘正好 1 个 g(直径两千公里的轮子,一圈约 35 分钟;轮缘速度约 3km/s,
## 和同步轨道速度同一量级 —— 想从两根轮辐之间穿过去,得跟在辐条后面择机进)
static func wheel_omega() -> float:
	return sqrt(G / (WHEEL_R * Orb.UNIT))


## 圆轨道上的位置(地理系,单位):赤道圆 → 按倾角绕 X 倾斜 → 绕北极转升交点。
## 与 shaders/space_satellites.gdshader 顶点着色器里的 rot_y(rot_x(rot_y(…))) 是同一套。
static func orbit_pos(r: float, phase: float, inc: float, node: float) -> Vector3:
	return Vector3(r * cos(phase), 0.0, -r * sin(phase)).rotated(Vector3.RIGHT, inc).rotated(Vector3.UP, node)


## 圆轨道上 a 处的方向导数(未归一化,地理系单位)
static func orbit_tangent(r: float, phase: float, inc: float, node: float) -> Vector3:
	return Vector3(-r * sin(phase), 0.0, -r * cos(phase)).rotated(Vector3.RIGHT, inc).rotated(Vector3.UP, node)


## points 里离 p 最近的 k 个(距离不超过 max_d),按由近到远返回下标
static func nearest(points: PackedVector3Array, p: Vector3, k: int, max_d: float) -> PackedInt32Array:
	var best_d: Array[float] = []
	var best_i: Array[int] = []
	var limit := max_d * max_d
	for i in points.size():
		var dsq := points[i].distance_squared_to(p)
		if dsq > limit:
			continue
		if best_i.size() == k and dsq >= best_d[k - 1]:
			continue
		var at := best_i.size()     # 插进有序表
		while at > 0 and best_d[at - 1] > dsq:
			at -= 1
		best_d.insert(at, dsq)
		best_i.insert(at, i)
		if best_i.size() > k:
			best_d.remove_at(k)
			best_i.remove_at(k)
	return PackedInt32Array(best_i)
