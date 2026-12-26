# res://tests/test_radar_logic.gd
## 导航小图 / 航向的左右约定(hud/radar_logic.gd)。真实世界的右 = 前 × 上;机体 +X 是左翼、右翼在 −X。
## 以前雷达是镜像的(右翼一侧的目标画在左边、正前方的画在下方),航向读数右转时变小。

extends RefCounted
const Harness = preload("res://tests/test_harness.gd")
const RadarLogic = preload("res://scripts/hud/radar_logic.gd")

const FWD_Z := Vector3(0, 0, 1)        # 机头朝世界 +Z:此时右翼一侧是 −X


func test_ahead_is_up_and_right_is_right() -> void:
	var a: Vector2 = RadarLogic.project(Vector3(0, 0, 2250), FWD_Z)
	Harness.assert_almost_eq(a.x, 0.0, 0.001, "正前方的目标不偏左右")
	Harness.assert_true(a.y > 0.45, "正前方的目标在中心上方(半程 y = %.2f)" % a.y)
	var r: Vector2 = RadarLogic.project(Vector3(-2250, 0, 0), FWD_Z)
	Harness.assert_true(r.x > 0.45, "右翼一侧(−X)的目标画在右侧(半程 x = %.2f)" % r.x)
	Harness.assert_almost_eq(r.y, 0.0, 0.001, "正侧方的目标不偏上下")
	var behind: Vector2 = RadarLogic.project(Vector3(0, 0, -2250), FWD_Z)
	Harness.assert_true(behind.y < -0.45, "正后方的目标在下方(本机朝上)")


func test_projection_follows_the_heading() -> void:
	var fwd := Vector3(-1, 0, 0)         # 机头朝世界的右方(−X):此时它的右侧是 −Z
	var a: Vector2 = RadarLogic.project(Vector3(-1000, 0, 0), fwd)
	Harness.assert_true(a.y > 0.2 and absf(a.x) < 0.01, "机头方向的 target 在正上方(%.2f, %.2f)" % [a.x, a.y])
	var r: Vector2 = RadarLogic.project(Vector3(0, 0, -1000), fwd)
	Harness.assert_true(r.x > 0.2 and absf(r.y) < 0.01, "右侧(此时是 −Z)的 target 在右(%.2f, %.2f)" % [r.x, r.y])


func test_out_of_range_is_dropped() -> void:
	Harness.assert_true(not RadarLogic.project(Vector3(0, 0, 9000), FWD_Z).is_finite(), "超出量程的不画")
	Harness.assert_true(not RadarLogic.project(Vector3.ZERO, FWD_Z).is_finite(), "距离为 0 的不画")
	Harness.assert_true(RadarLogic.project(Vector3(0, 0, 4400), FWD_Z).is_finite(), "量程内的要画")


func test_heading_increases_when_turning_right() -> void:
	Harness.assert_almost_eq(RadarLogic.heading_deg(FWD_Z), 0.0, 0.01, "朝 +Z = 000")
	Harness.assert_almost_eq(RadarLogic.heading_deg(Vector3(-1, 0, 0)), 90.0, 0.01, "右转 90°(−X)= 090")
	Harness.assert_almost_eq(RadarLogic.heading_deg(Vector3(0, 0, -1)), 180.0, 0.01, "掉头 = 180")
	Harness.assert_almost_eq(RadarLogic.heading_deg(Vector3(1, 0, 0)), 270.0, 0.01, "左转 90°(+X)= 270")
