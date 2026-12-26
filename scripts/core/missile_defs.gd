# res://scripts/core/missile_defs.gd
## 导弹型号表(用户 2026-12-26 指定)。所有参数集中在这一个文件里,要调哪个直接改这里。
##
## 命名:N = 基本型(备弹多、射程近)· P = 改进型(更快、更远、锁定锥更宽、备弹少)· 02N = 中距(射程最远,发射后必须保持锁定)
##   大气层:ATM-01N / ATM-01P / ATM-02N        太空:SPA-01N / SPA-01P
##   两边各自只能在自己的战场用;P 键在本战场的弹种之间循环切换。
##
## 【指定】= 用户原话给的参数。【默认】= 用户没说、我按同一命名规律定的,改之前先问用户。
##
## "射程"一个数管三件事:锁定距离的上限、发射时目标必须在这个距离内、导弹自己最多飞这么远(相对发射者的路程)。
## "锁定范围前 30°" = 目标在机头前方、偏离机头不超过 30° 的圆锥里才能锁定。

class_name MissileDefs

const REGIME_ATMO := "atmo"       # 大气层
const REGIME_SPACE := "space"     # 太空

## 各战场里 P 键的循环顺序
const ORDER := {
	REGIME_ATMO: ["ATM-01N", "ATM-01P", "ATM-02N"],
	REGIME_SPACE: ["SPA-01N", "SPA-01P"],
}

## role:SR = 近距(short range)· MR = 中距(medium range)
const DEFS := {
	"ATM-01N": {
		"regime": REGIME_ATMO, "role": "SR",
		"fov_deg": 30.0,          # 【指定】锁定范围前 30°
		"range": 1500.0,          # 【指定】射程 1500m
		"ammo": 4,                # 【指定】带 4 发
		"lock_time": 0.9,         # 【默认】锥心、贴脸时的锁定时间(沿用分型前大气层的值)
		"keep_lock": false,
		# 飞行参数沿用分型前的大气层导弹
		"init": 120.0, "accel": 800.0, "max": 620.0, "turn": 2.4, "hit_r": 9.0, "lead": false,
	},
	"ATM-01P": {
		"regime": REGIME_ATMO, "role": "SR",
		"fov_deg": 35.0,          # 【指定】锁定角度 35°
		"range": 2200.0,          # 【指定】射程从 1500m 拉到 2200m
		"ammo": 2,                # 【指定】2 发
		"lock_time": 1.0,         # 【默认】
		"keep_lock": false,
		# 【默认】比 01N 快一点(改进型);用户只对太空的 P 型明说了"更快",大气层按同一规律
		"init": 140.0, "accel": 950.0, "max": 760.0, "turn": 2.4, "hit_r": 9.0, "lead": true,
	},
	"ATM-02N": {
		"regime": REGIME_ATMO, "role": "MR",
		"fov_deg": 40.0,          # 【指定】锁定角度 40°
		"range": 5000.0,          # 【指定】射程 5000m
		"ammo": 2,                # 【指定】带 2 发
		"lock_time": 1.4,         # 【默认】中距弹更重,锁得慢一些
		"keep_lock": true,        # 【指定】发射后必须保持在锁定范围内直到命中;出了范围就沿当前弹道直飞到 5000m 为止,中途回到范围里也不重锁
		"init": 150.0, "accel": 700.0, "max": 720.0, "turn": 2.0, "hit_r": 10.0, "lead": true,   # 【默认】
	},
	"SPA-01N": {
		"regime": REGIME_SPACE, "role": "SR",
		"fov_deg": 30.0,          # 【指定】锁定范围前 30°
		"range": 5000.0,          # 【指定】射程 5000m
		"ammo": 2,                # 【指定】带 2 发;仅太空可用
		"lock_time": 1.2,         # 【默认】沿用分型前太空的值
		"keep_lock": false,
		# 飞行参数沿用分型前的太空导弹(继承发射者速度,这里是它自己的相对速度)
		"init": 200.0, "accel": 700.0, "max": 1000.0, "turn": 2.4, "hit_r": 12.0, "lead": true,
	},
	"SPA-01P": {
		"regime": REGIME_SPACE, "role": "SR",
		"fov_deg": 35.0,          # 【默认】用户只说了"速度比 SPA-01N 更快、可适应太空飞行";锁定锥、射程、备弹按大气层 N → P 的规律
		"range": 7500.0,          # 【默认】
		"ammo": 2,                # 【默认】
		"lock_time": 1.2,         # 【默认】
		"keep_lock": false,
		# 【指定】速度比 SPA-01N 更快:出膛 300 → 1500m/s(SPA-01N 是 200 → 1000)
		"init": 300.0, "accel": 1200.0, "max": 1500.0, "turn": 2.2, "hit_r": 12.0, "lead": true,
	},
}


static func get_def(name: String) -> Dictionary:
	return DEFS.get(name, {})


static func regime_of(name: String) -> String:
	return String(get_def(name).get("regime", ""))


## 这个弹种在这个战场能不能用(用户:SPA 型仅太空可用,ATM 型在大气层内使用)
static func available(name: String, regime: String) -> bool:
	return regime_of(name) == regime


## 交给 MissileState 的飞行参数(去掉型号表里的战术字段)
static func flight_profile(name: String) -> Dictionary:
	var d := get_def(name)
	var p := {}
	for k in ["init", "accel", "max", "turn", "hit_r", "lead", "keep_lock", "range"]:
		if d.has(k):
			p[k] = d[k]
	return p


## 射程写成 HUD 用的短文本:1500 → "1.5KM",5000 → "5.0KM"
static func range_text(name: String) -> String:
	return "%.1fKM" % (float(get_def(name).get("range", 0.0)) / 1000.0)
