# res://tools/space_smoke.gd
## 太空出生冒烟(集成级,无头):--space / --space ring 两条出生链 + 浮动原点锚定切换 + 轨道设施与地形的显隐。
## 运行:Godot --headless --path . --script res://tools/space_smoke.gd ++ --no-mcp
##   bash tools/run_space_smoke.sh
##
## 时间线(帧):
##    1      以 --space(300km 近地轨道)出生
##  120      断言:轨道高度 / 轨道速度保持;500km 以内原点仍钉在地形坪;地形坪不画;轨道设施在画
##  120      瞬移到 2500km(换该高度的圆轨道速度)
##  160      断言:离家 >500km,原点跟到玩家
##  161      瞬移到 1000km
##  200      断言:原点仍跟着玩家(节点坐标远小于 500km)
##  201      瞬移回 100km
##  280      断言:原点归位到地形坪(offset = 0),节点坐标 = master 坐标
##  281      瞬移到 2km
##  340      断言:轨道设施不再画,地形坪重新画
##  341      换 --space ring 重新出生(同步轨道环旁)
##  440      断言:高度 ≈ 38320km、速度保持 3079m/s(机头与速度一致,惯性阻尼不吃速度)

extends SceneTree

const OrbitS = preload("res://scripts/core/orbit.gd")
const Orb = preload("res://scripts/core/orbit_structures.gd")
const OriginRigS = preload("res://scripts/world/origin_rig.gd")

var _f := 0
var _world: Node
var _player: Node3D
var _fails := 0


func _check(ok: bool, what: String) -> void:
	if ok:
		print("SMOKE:   ok  %s" % what)
	else:
		_fails += 1
		printerr("SMOKE FAIL: %s" % what)


func _spawn(ring: bool) -> void:
	# 先把旧场景同步释放,再建新场景(两个场景并存时,空间层要处理"引用别的场景节点"的竞态)
	if _world != null:
		_world.free()
		_world = null
		_player = null
	var gs: Node = root.get_node_or_null("GameSession")
	gs.set("spawn_space", true)
	gs.set("spawn_ring", ring)
	gs.set("spawn_alt_km", 0.0)
	var scn: PackedScene = load("res://scenes/flight_test.tscn")
	_world = scn.instantiate()
	root.add_child(_world)
	# 只测飞行(环边直线飞行、沿轨道飞 5 分钟):波次导演关掉。太空战开始刷波次之后,
	# 敌机会追上来开火,玩家站桩不到 10 秒就会被击落,和这里要量的事无关。start() 是延迟调用的,置真 _running 它就直接返回
	_world.get_node_or_null("WaveDirector").set("_running", true)
	_player = _world.get_node("Player")


## 瞬移到地形坪正上方 alt 米处。太空里给该高度的圆轨道速度;大气层内(speed > 0)给指定的平飞速度
func _teleport(alt: float, speed: float = 0.0) -> void:
	_player.model.state.position = Vector3(0, alt, 0)
	var v: float = speed if speed > 0.0 else sqrt(OrbitS.GM / (OrbitS.PLANET_R + alt))
	_player.model.state.velocity = Vector3(0, 0, v)


func _origin() -> Vector3:
	var ors: Node = get_first_node_in_group("origin_rig")
	return ors.origin_offset if ors != null else Vector3.ZERO


func _yard_visible() -> bool:
	var yard: Node = _world.get_node_or_null("SpaceRig/OrbitYard")
	return yard != null and (yard.get_node("YardRoot") as Node3D).visible


func _terrain_visible() -> bool:
	var t: Node3D = _world.get_node_or_null("TerrainAnchor/Terrain")
	return t != null and t.visible


func _process(_delta: float) -> bool:
	_f += 1
	if _f == 1:
		_spawn(false)
		return false
	if _player == null or not is_instance_valid(_player):
		return false
	var mp: Vector3 = _player.get_master_position()
	var alt: float = OrbitS.altitude(mp)
	var speed: float = _player.model.state.velocity.length()
	match _f:
		120:
			_check(absf(alt - 300000.0) < 6000.0, "300km 出生:120 帧后轨道高度保持(实际 %.1fkm)" % (alt / 1000.0))
			_check(absf(speed - 7730.0) < 40.0, "圆轨道速度保持(实际 %.0fm/s)" % speed)
			_check(_origin() == Vector3.ZERO, "300km 在 500km 以内:原点仍钉在地形坪(offset=%s)" % str(_origin()))
			_check(_player.global_position.distance_to(mp) < 1.0, "此时节点坐标 = master 坐标(实际 %s)" % str(_player.global_position))
			_teleport(2500000.0)
		160:
			_check(_origin() != Vector3.ZERO, "瞬移到 2500km(离家 >500km):原点跟玩家(offset=%.0fkm)" % (_origin().length() / 1000.0))
			_check(_player.global_position.length() < 2000.0, "rebase 当帧玩家节点坐标贴着原点(实际 %s)" % str(_player.global_position))
			_teleport(1000000.0)
			_check(not _terrain_visible(), "300km:地形坪不画(交给地球球体)")
			_check(_yard_visible(), "300km:轨道设施在画")
			_teleport(1000000.0)
		200:
			_check(absf(alt - 1000000.0) < 20000.0, "瞬移 1000km 后高度正确(实际 %.1fkm)" % (alt / 1000.0))
			_check(_player.global_position.length() < 50000.0, "原点跟着玩家(节点坐标离原点 %s,远小于 500km 的再 rebase 距离)" % str(_player.global_position))
			_check(_yard_visible(), "1000km:轨道设施仍在画")
			_teleport(100000.0)
		280:
			_check(_origin() == Vector3.ZERO, "回到 100km:原点归位到地形坪(offset=%s)" % str(_origin()))
			_check(_player.global_position.distance_to(mp) < 1.0, "归位后节点坐标 = master 坐标")
			_check(not _terrain_visible(), "100km:地形坪仍不画(≥45km)")
			_teleport(2000.0, 250.0)
		340:
			_check(absf(alt - 2000.0) < 400.0, "回到 2km(实际 %.2fkm)" % (alt / 1000.0))
			_check(_origin() == Vector3.ZERO, "回到 2km:原点仍钉在地形坪")
			_check(_terrain_visible(), "2km:地形坪重新画")
			_check(not _yard_visible(), "2km:轨道设施不画(大气层内)")
			_spawn(true)
		440:
			var want: float = OrbitS.altitude(Orb.ring_spawn_master().origin)
			_check(absf(alt - want) < 20000.0, "--space ring:出生高度 ≈ 同步轨道环旁(实际 %.1fkm,期望 %.1fkm)" % [alt / 1000.0, want / 1000.0])
			_check(absf(speed - Orb.ring_speed()) < 10.0, "--space ring:速度保持同步轨道速度(实际 %.0fm/s)" % speed)
			_check(_yard_visible(), "环边:轨道设施在画")
			var to_hub: Vector3 = (Orb.hub_master(0) - mp).normalized()
			_check(_player.model.state.basis.z.dot(to_hub) > 0.99, "环边:机头正对 0 号枢纽站")
			_check(absf(speed - Orb.ring_speed()) < 10.0 and _player.model.state.velocity.normalized().dot(_player.model.state.basis.z) > 0.99,
					"环边:速度沿机头保持(惯性阻尼没有吃掉速度)")
	if _f == 440:
		if _fails == 0:
			print("SMOKE: PASS (space spawn)")
			quit(0)
		else:
			printerr("SMOKE: FAILED (%d)" % _fails)
			quit(1)
		return true
	return false
