# res://scripts/core/adi.gd
## 姿态球数学(纯逻辑):roll/pitch → 地平线端点/俯仰梯/滚转刻度。
## 屏幕约定(y 向下为正):拉杆抬头(pitch+)→ 地平线下移;右滚(roll+)→
## 地平线绕中心顺时针旋转(地面区转向右侧)。

class_name ADI

const PPD_FACTOR := 1.0 / 45.0   # 半径 spans 45°

## 返回 {line: [Vector2, Vector2], marks: [{y, deg}], ground_arc: [a1, a2](弧度), ppd: float}
## 坐标系:球心为原点,r 为半径。
static func layout(pitch_deg: float, roll_deg: float, r: float) -> Dictionary:
	var ppd := r * PPD_FACTOR
	var pitch := clampf(pitch_deg, -80.0, 80.0)
	var roll := deg_to_rad(roll_deg)
	# 地平线:球内水平线,沿滚转旋转,中心随俯仰下移
	var H := pitch * ppd   # 球坐标系地平线 y(旋转前)
	# 旋转后的线方向(世界/表壳系)
	var dir := Vector2.RIGHT.rotated(roll)
	var off := Vector2(0, 1).rotated(roll) * H
	# 线与圆的交点:|t*dir + off| = r → 解二次
	var b := off.dot(dir)
	var c := off.length_squared() - r * r
	var disc := b * b - c
	var line := []
	if disc >= 0.0:
		var sq := sqrt(disc)
		line = [off - dir * (-b + sq), off - dir * (-b - sq)]
		# 顺序:左端(x 小)在前
		if line[0].x > (line[1] as Vector2).x:
			line = [line[1], line[0]]
	else:
		line = [Vector2.ZERO, Vector2.ZERO]
	# 地面扇区角:球系 y_ball = H 处的地平线;表壳角 a 处 y_ball = r*sin(a - roll)
	var ground_arc := []
	var sn := clampf(H / r, -1.0, 1.0)
	if absf(sn) <= 1.0:
		# 球系 y = r*sin(a + roll);地面(y>H)扇区在表壳角 a∈(asin(sn)-roll, PI-asin(sn)-roll)
		var a0 := asin(sn) - roll
		var a1 := PI - asin(sn) - roll
		ground_arc = [a0, a1]
	else:
		ground_arc = []   # 全天/全地
	# 俯仰梯刻度(±30 内每 10°,球系绘制)
	var marks := []
	for m in [-30.0, -20.0, -10.0, 10.0, 20.0, 30.0]:
		var y: float = H - m * ppd
		if absf(y) < r * 0.92:
			marks.append({"y": y, "deg": m})
	return {"line": line, "marks": marks, "ground_arc": ground_arc, "ppd": ppd, "H": H}
