# res://tools/missile_probe.gd
## 导弹数值探针(无头,纯逻辑,不加载场景):把 scripts/core/missile_defs.gd 里每一种弹的
##   锁定时间(锥心·贴脸 / 锥心·射程边 / 半锥角·射程中 / 半锥角·射程边)和
##   飞行时间(静止目标在射程的 1/3、2/3、射程边)
## 打成表,方便调参时对照。实跑:bash tools/run_missile_probe.sh
extends SceneTree

const MissileDefs = preload("res://scripts/core/missile_defs.gd")
const MissileState = preload("res://scripts/core/missile.gd")
const WeaponSystem = preload("res://scripts/core/weapon_system.gd")

const DT := 1.0 / 60.0
var _ran := false


func _lock_time(regime_space: bool, type: String, angle_deg: float, dist: float) -> float:
	var ws = WeaponSystem.new()
	ws.set_regime(regime_space, Vector3.ZERO)
	if ws.current != type:
		ws._select(type)
	var a := deg_to_rad(angle_deg)
	var target := {"position": Vector3(sin(a), 0, cos(a)) * dist, "velocity": Vector3.ZERO, "alive": true}
	for i in 1200:
		ws.update(DT, Vector3.ZERO, Vector3(0, 0, 1), target)
		if ws.is_locked():
			return float(i + 1) * DT
	return -1.0


## 导弹从发射到命中 / 熄火用了多久(命中返回秒数;没打中返回 -1)
func _flight_time(type: String, dist: float, frame: Vector3, tgt_vel: Vector3) -> float:
	var m = MissileState.new()
	m.launch(Vector3.ZERO, Vector3(0, 0, 1), frame, MissileDefs.flight_profile(type))
	var tp := Vector3(0, 0, dist)
	for i in 1800:
		tp += tgt_vel * DT
		m.update(DT, {"position": tp, "velocity": tgt_vel, "alive": true}, true)
		if m.is_done():
			return float(i + 1) * DT if m.hit else -1.0
	return -2.0


func _process(_delta: float) -> bool:
	if _ran:
		return true
	_ran = true
	print("PROBE: 导弹数值 —— 型号表 scripts/core/missile_defs.gd(时间单位 s;-1 = 锁不上 / 打不到)")
	print("PROBE: 锁定四列 = 实测锁定时间:锥心·贴脸 / 锥心·射程边 / 偏离半个锥角·射程中 / 偏离近一个锥角·射程边(包线内应是同一个数);飞行三列 = 静止目标在射程的 1/3 / 2/3 / 边上")
	for regime in [MissileDefs.REGIME_ATMO, MissileDefs.REGIME_SPACE]:
		var space: bool = regime == MissileDefs.REGIME_SPACE
		print("PROBE: [%s]" % ("太空:速度和路程都是相对发射者的" if space else "大气层"))
		print("PROBE: 弹种      定位 锥角  射程 备弹 伤害 速度  锁定 | 实测锁定时间                          | 飞行到命中")
		print("PROBE:                                                |  锥心贴脸 锥心边上 半锥中  半锥边上 |  1/3   2/3   边上")
		for mn in MissileDefs.ORDER[regime]:
			var d := MissileDefs.get_def(mn)
			var rng := float(d["range"])
			var fov := float(d["fov_deg"])
			var frame := Vector3(0, 0, 7730.0) if space else Vector3.ZERO
			var tv := Vector3(0, 0, 7730.0) if space else Vector3.ZERO
			print("PROBE: %-9s %-4s %3.0f° %5.0fm %3d %4.0f %4.2fx %4.1fs | %7.2f  %7.2f  %6.2f  %7.2f | %5.2f %5.2f %5.2f" % [
				mn, str(d["role"]), fov, rng, int(d["ammo"]), float(d["damage"]), float(d["speed_mult"]), float(d["lock_time"]),
				_lock_time(space, mn, 0.0, rng * 0.05), _lock_time(space, mn, 0.0, rng * 0.98),
				_lock_time(space, mn, fov * 0.5, rng * 0.5), _lock_time(space, mn, fov * 0.98, rng * 0.98),
				_flight_time(mn, rng / 3.0, frame, tv), _flight_time(mn, rng * 2.0 / 3.0, frame, tv), _flight_time(mn, rng * 0.98, frame, tv)])
	print("PROBE: 速度(沿直线飞到熄火;巡航 = 标准速度 × 倍数,大气层 x = %.0fm/s,太空 x = %.0fm/s)" % [
		MissileDefs.STANDARD_SPEED[MissileDefs.REGIME_ATMO], MissileDefs.STANDARD_SPEED[MissileDefs.REGIME_SPACE]])
	print("PROBE: 弹种      伤害 倍数  出膛→巡航 m/s  加满用时  转向 rad/s  巡航转弯半径  飞到熄火")
	for mn in MissileDefs.DEFS:
		var d := MissileDefs.get_def(mn)
		var m = MissileState.new()
		m.launch(Vector3.ZERO, Vector3(0, 0, 1), Vector3.ZERO, MissileDefs.flight_profile(mn))
		var far := {"position": Vector3(0, 0, 900000.0), "velocity": Vector3.ZERO, "alive": true}
		var top := -1.0
		var steps := 0
		for i in 1800:
			m.update(DT, far, true)
			steps = i + 1
			if top < 0.0 and m.rel_velocity().length() >= MissileDefs.max_speed(mn) - 1.0:
				top = float(i + 1) * DT
			if m.is_done():
				break
		var vmax := MissileDefs.max_speed(mn)
		print("PROBE: %-9s %4.0f %4.2fx %6.0f → %-6.0f %8.1fs %9.1f %11.0fm %7.1fs / %.0fm" % [
			mn, float(d["damage"]), float(d["speed_mult"]), float(d["init"]), vmax, top, float(d["turn"]), vmax / float(d["turn"]), float(steps) * DT, m.flown])
	print("PROBE: DONE (missiles)")
	quit(0)
	return true
