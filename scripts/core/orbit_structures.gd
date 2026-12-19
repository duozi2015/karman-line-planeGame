# res://scripts/core/orbit_structures.gd
## 轨道设施几何(纯逻辑,无场景依赖)—— 移植自 earth-migration(MIT)的同步轨道环 / 枢纽站 / 太空电梯,
## 真实比例。L0 单位 = 地球半径 / 100 ≈ 63.71km(参考里 R = 100、同步轨道环 GEO = 660、电梯顶 TOP = 790)。
##
## 地理系:原点 = 地心,+Y = 北极,+Z = 经度 0°,+X = 东经 90°。世界系 = geo_basis() 把地形坪
## (46°N / 10°E)转到世界 +Y —— 所以世界 +Z 基本正对赤道经度 0°,电梯 0 号和它的枢纽站就在默认机头方向。

const Orbit = preload("res://scripts/core/orbit.gd")

const UNIT := Orbit.PLANET_R * 0.01    # 米 / 单位 ≈ 63710
const R := 100.0                        # 地球半径(单位)
const GEO := 660.0                      # 同步轨道环半径(单位):离地约 35758km
const TOP := 790.0                      # 太空电梯顶端(单位)
const RING_TUBE := 1.5                  # 环体截面半径(单位)≈ 96km
const HUB_COUNT := 6
const ELEV_COUNT := 3
## 电梯所在的赤道方位(参考值 0 / 2.1 / 4.2 rad);换算成本坐标系的经度 = -角度
const ELEV_ANGLES: Array[float] = [0.0, 2.1, 4.2]
const EARTH_LAT_DEG := 46.0              # 地形坪(世界原点)对应的地球贴图坐标:阿尔卑斯
const EARTH_LON_DEG := 10.0


static func unit_m() -> float:
	return UNIT


## 地理系 → 世界系的旋转:地形坪 (LAT, LON) 落到世界 +Y
static func geo_basis() -> Basis:
	var lat := deg_to_rad(EARTH_LAT_DEG)
	var lon := deg_to_rad(EARTH_LON_DEG)
	var d := Vector3(cos(lat) * sin(lon), sin(lat), cos(lat) * cos(lon))
	return Basis(Quaternion(d, Vector3.UP))


## 地理系方向(纬度 / 经度,弧度)
static func geo_dir(lat: float, lon: float) -> Vector3:
	return Vector3(cos(lat) * sin(lon), sin(lat), cos(lat) * cos(lon))


## 地理系坐标(单位)→ master 世界坐标(米)
static func geo_to_master(v: Vector3) -> Vector3:
	return Orbit.PLANET_C + geo_basis() * (v * UNIT)


## 同步轨道的圆轨道速度(m/s)。GEO 是离地心的距离(6.6 个地球半径),不要再加一次行星半径。
static func ring_speed() -> float:
	return sqrt(Orbit.GM / (GEO * UNIT))


## —— 枢纽站:前 3 个在电梯顶端,另 3 个夹在中间(各差 60°) ——
## 第 i 个枢纽站的经度(弧度)
static func hub_lon(i: int) -> float:
	var k := i % ELEV_COUNT
	var lon := -ELEV_ANGLES[k]
	if i >= ELEV_COUNT:
		lon += PI / 3.0
	return lon


## 地理系里的单位方向
static func hub_geo(i: int) -> Vector3:
	return geo_dir(0.0, hub_lon(i))


## 枢纽站自身朝向(地理系):+X = 径向向外(背对地球),+Y = 北极(环的法线),+Z = 环切线(经度减小的一侧)。
## 与参考 hubKit 约定一致:轮子在 XY 平面里转,轴杆沿环切线,太阳翼朝环的两侧展开。
## Z 取 X×Y:三个轴必须构成右手系,否则模型被镜像(行列式 -1)。
static func hub_basis_geo(i: int) -> Basis:
	var d := hub_geo(i)
	var north := Vector3.UP
	return Basis(d, north, d.cross(north))


static func hub_master(i: int) -> Vector3:
	return geo_to_master(hub_geo(i) * GEO)


static func hub_basis_master(i: int) -> Basis:
	return geo_basis() * hub_basis_geo(i)


## —— 太空电梯:赤道上 3 部,缆索从地表 (R) 到 TOP ——
static func elevator_geo(k: int) -> Vector3:
	return geo_dir(0.0, -ELEV_ANGLES[k])


## 电梯自身朝向(地理系):+Y 沿缆索向外(从地表指向 TOP)
static func elevator_basis_geo(k: int) -> Basis:
	var y := elevator_geo(k)
	var x := Vector3.UP.cross(y)
	return Basis(x, y, x.cross(y))


static func elevator_master(k: int) -> Vector3:
	return geo_to_master(elevator_geo(k) * R)


## —— 出生点:--space ring ——
## 站在 0 号枢纽站斜外侧、离枢纽中心 2000km(轮子半径 1019km → 占画面约 1/3):沿环向东 23.65 单位、再背离地心 20.57 单位,
## 机头精确指向枢纽中心。圆环是一道穿过画面的弧线,地心在机头左侧约 49°。
## 曾经在 3880km 外(46 / 40 单位):轮子只有 15° 大,以 3km/s 要 21 分钟才到,飞半天看不出画面在变。
## 站在环上本身看枢纽是不行的:环上一点看地心正好在侧面 90°,画面里只有环没有地球。
const RING_SPAWN_ALONG := 23.65
const RING_SPAWN_OUT := 20.57

static func ring_spawn_master() -> Transform3D:
	var hb := hub_basis_master(0)
	var outward := hb.x          # 径向向外(背离地心)
	var east := -hb.z            # 环切线、经度增大的一侧(枢纽 +Z 指向经度减小的一侧)
	var hub: Vector3 = hub_master(0)
	var origin: Vector3 = hub + outward * (RING_SPAWN_OUT * UNIT) + east * (RING_SPAWN_ALONG * UNIT)
	var fwd: Vector3 = (hub - origin).normalized()
	# 追尾相机以世界 UP 为滚转基准 → 出生时的"上"取世界 UP 在垂直于机头的平面上的投影,机体一开始就是平的
	var up: Vector3 = (Vector3.UP - fwd * fwd.dot(Vector3.UP)).normalized()
	return Transform3D(Basis(up.cross(fwd), up, fwd), origin)


## --space ring 出生时的速度(世界系):沿机头、以同步轨道速度朝枢纽飞。
## 必须沿机头 —— 太空里飞行计算机会把速度矢量掰到机头方向(flight_model 的惯性阻尼,"指向即飞行"),
## 出生时速度和机头不一致的话,垂直分量会当场被当成侧漂吃掉(实测 3079 → 2340m/s)。
static func ring_spawn_velocity() -> Vector3:
	var tf := ring_spawn_master()
	return tf.basis.z * ring_speed()
