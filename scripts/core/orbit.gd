# res://scripts/core/orbit.gd
## 太空底座数学(纯逻辑):牛顿重力、密度混合比、卡门线分区。
## 行星中心 C = (0, -R, 0)——地表 y≈0 与地形图自洽(重力方向出生点正下)。

class_name Orbit

const PLANET_C := Vector3(0.0, -6371000.0, 0.0)
const PLANET_R := 6371000.0
const GM := 3.986e14          # m³/s²(地球)
const KARMAN := 100000.0      # 卡门线 100km

## 牛顿重力矢量:地表 ≈ 9.82 m/s²,100km 处 ≈ 9.50(缓慢衰减)
static func gravity_at(pos: Vector3) -> Vector3:
	var r_vec: Vector3 = pos - PLANET_C
	var r: float = maxf(r_vec.length(), PLANET_R * 0.5)
	return r_vec * (-GM / (r * r * r))


## 离地高度 = 到地心的距离 − 行星半径。**全程 double**:Vector3 的运算是 float32,
## (R + y)² ≈ 4e16 在 float32 里 ulp 有 ±0.25m,贴地判定会抖;这里 HUD / 相机远面 / 动压 / 坠地判定全都靠它。
static func altitude(pos: Vector3) -> float:
	var dx := float(pos.x)
	var dy := float(pos.y) + PLANET_R
	var dz := float(pos.z)
	return sqrt(dx * dx + dy * dy + dz * dz) - PLANET_R


## 大气作用比(1=全气动,0=真空):密度比 ρ/ρ0
static func density_ratio(pos: Vector3) -> float:
	return clampf(exp(-altitude(pos) / 8400.0), 0.0, 1.0)


## 飞行区段名(HUD 遥测,earth-migration 风格)
static func region_name(pos: Vector3) -> String:
	var a := altitude(pos)
	if a < 12000.0:
		return "TROPOSPHERE"
	elif a < 50000.0:
		return "STRATOSPHERE"
	elif a < KARMAN:
		return "MESOSPHERE"
	elif a < 120000.0:
		return "KARMAN LINE"
	elif a < 400000.0:
		return "LOW ORBIT"
	return "DEEP SPACE"
