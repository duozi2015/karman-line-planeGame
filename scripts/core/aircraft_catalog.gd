# res://scripts/core/aircraft_catalog.gd
## 机型目录:真机 GLB(flygame 项目资产,用户授权复用)+ 真实长度(米)+ 双发标记。
## kitbash 机型(mig25/racer)保留为离线兜底,不在本表。

class_name AircraftCatalog

const JETS := {
	"f16": {"path": "res://assets/models/jets/f-16.glb", "len": 15.03, "twin": false},
	"f22": {"path": "res://assets/models/jets/f-22.glb", "len": 18.9, "twin": true},
	"f14b": {"path": "res://assets/models/jets/f-14b.glb", "len": 19.1, "twin": true},
	"mirage2000": {"path": "res://assets/models/jets/mirage-2000.glb", "len": 14.36, "twin": false},
	"f15c": {"path": "res://assets/models/jets/f-15c.glb", "len": 19.43, "twin": true},
	"f35b": {"path": "res://assets/models/jets/f-35b.glb", "len": 15.7, "twin": false},
	"missile": {"path": "res://assets/models/jets/missile.glb", "len": 2.4, "twin": false},
}


static func has(id: String) -> bool:
	return JETS.has(id)


static func get_cfg(id: String) -> Dictionary:
	return JETS.get(id, {})
