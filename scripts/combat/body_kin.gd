# res://scripts/combat/body_kin.gd
## 取机体真实的速度。为什么不能直接读 RigidBody3D.linear_velocity:
## 物理引擎(Jolt)对刚体速度有 500m/s 的上限 —— 轨道上 3 ~ 7.7km/s 的机体读回来只有 500。
## 位置不受影响(每一步都由飞行模型整体改写),但凡是拿速度做的计算(导弹继承发射者速度、前置量、接近速度)
## 都会错。2026-12-26 做太空战时靠冒烟量出来的:环边玩家 model 速度 3079、刚体速度 500。
## 大气层里(250m/s)两者相等,所以以前没人发现。

class_name BodyKin


## 机体速度:有飞行模型的读模型状态,否则读刚体速度(靶机之类)
static func velocity_of(n: Node) -> Vector3:
	if n == null:
		return Vector3.ZERO
	var m = n.get("model")
	if m != null:
		return m.state.velocity
	if n is RigidBody3D:
		return (n as RigidBody3D).linear_velocity
	return Vector3.ZERO
