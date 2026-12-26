# res://scripts/hud/radar_logic.gd
## 导航小图 / 航向的纯数学(无节点,可无头单测)。
## 约定:右手系,世界 +Y 朝上。
## - "右" = 前 × 上。机体 +Z 是机头,所以机体的 +X 是左翼、右翼在 −X —— 全游戏判左右都按这一条
##   (2026-12-20 之前飞行模型 / HUD / 雷达 / 航向都把 +X 当成右,整套左右是镜像的)
## - 航向:0° = 世界 +Z,向右转数值增大(90° = 世界 −X)

class_name RadarLogic

const RANGE_M := 4500.0


## 目标的相对位置 → 小图坐标:本机朝上、右在右;以中心为原点,半径 1 = range_m。
## 正前方 → (0, 1),正右方 → (1, 0)。量程之外(或距离为 0)返回 (INF, INF)。
static func project(rel: Vector3, fwd: Vector3, range_m: float = RANGE_M) -> Vector2:
	var f := Vector3(fwd.x, 0.0, fwd.z)          # 只取水平分量:小图是俯视图
	if f.length_squared() < 1.0e-8:
		f = Vector3(0.0, 0.0, 1.0)
	f = f.normalized()
	var right := f.cross(Vector3.UP)             # 前 × 上 = 右
	var b := Vector2(rel.dot(right), rel.dot(f))
	if b.length() < 1.0e-6 or b.length() > range_m:
		return Vector2(INF, INF)
	return b / range_m


## 航向角(度,0–360):0° = 世界 +Z,右转增大
static func heading_deg(fwd: Vector3) -> float:
	return wrapf(rad_to_deg(atan2(-fwd.x, fwd.z)), 0.0, 360.0)
