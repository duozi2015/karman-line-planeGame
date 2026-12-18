# res://scripts/core/music_state.gd
## 配乐的纯逻辑(无节点、无音频):什么时候该放哪一首、过渡用多长、交叉淡化两边的增益。
## 曲目文件见 assets/audio/music/README.md;节点层见 scripts/audio/music_director.gd。

class_name MusicState
extends RefCounted

enum Track { NONE, MENU, ORBIT, DEEP, COMBAT }

const DIR := "res://assets/audio/music/"
## 曲目表:文件、起播位置(秒)、循环回到的位置(秒)、电平修正(dB)。
## 电平修正:四首母带的 RMS 从 −20.7 到 −10.8 dBFS,相差 9dB —— 拉齐到 −15dBFS 上下(战斗曲略响一点),
## 不修的话从菜单进战斗会猛地亮 9dB。
## 起播位置跳过曲子开头的静音:交叉淡化时新曲要先有声,否则过渡像断了一下。
const TRACKS := {
	Track.MENU: {"file": "menu_positive_outlook.mp3", "start": 1.5, "loop": 1.5, "gain_db": 4.0},
	Track.ORBIT: {"file": "orbit_into_the_sun.mp3", "start": 2.5, "loop": 2.5, "gain_db": -4.0},
	Track.DEEP: {"file": "deep_the_awakened.mp3", "start": 0.0, "loop": 0.0, "gain_db": 0.0},
	Track.COMBAT: {"file": "combat_liberators.mp3", "start": 0.0, "loop": 0.0, "gain_db": -2.0},
}

const KARMAN := 100000.0          # 过线即太空(与 Orbit.KARMAN 一致)
const DEEP_ALT := 400000.0        # LOW ORBIT / DEEP SPACE 的分界(与 Orbit.region_name 一致)
const HYST := 5000.0              # 过界滞回:贴着界线飞时不来回切

const ZONE_XF := 6.0              # 环境曲之间的交叉淡化(秒)。爬升本来就慢,切得也慢
const COMBAT_IN_TAU := 0.7        # 战斗曲淡入的时间常数(约 2s 到位)
const COMBAT_OUT_TAU := 1.0       # 战斗曲淡出
const START_TAU := 0.7            # 启动淡入
const PAUSE_TAU := 0.25
const PAUSE_DUCK_DB := -4.0       # 暂停时音乐继续响,只是退后一点
const FLIGHT_OFF_DELAY := 0.5     # 切场景时会有一两帧找不到玩家,不算离开飞行
const COMBAT_OFF_DELAY := 1.5     # 两波之间 / 敌机刚被击落的空档,不算交战结束
const FLOOR := 0.0001             # −80dB,再低没有意义


## 此刻该放的环境曲(没在交战时):主菜单 → 菜单曲;大气层内继续放菜单曲(从菜单起飞不用切);
## 过卡门线 → 轨道曲;400km 以上 → 深空曲。current 是现在放着的环境曲,用来做过界滞回
static func ambient_track(alt_m: float, in_flight: bool, current: int) -> int:
	if not in_flight:
		return Track.MENU
	if alt_m >= (DEEP_ALT if current != Track.DEEP else DEEP_ALT - HYST):
		return Track.DEEP
	if alt_m >= (KARMAN if current == Track.MENU else KARMAN - HYST):
		return Track.ORBIT
	return Track.MENU


## 此刻该放的曲子:交战优先
static func wanted_track(in_combat: bool, alt_m: float, in_flight: bool, current: int) -> int:
	return Track.COMBAT if in_combat else ambient_track(alt_m, in_flight, current)


## 等功率交叉淡化:u = 0 时 (1, 0),u = 1 时 (0, 1)。两首不同的曲子互不相关,
## 用线性淡化中段会掉 3dB(听得出"陷下去"),等功率才是平的
static func crossfade_gains(u: float) -> Vector2:
	var k := clampf(u, 0.0, 1.0) * PI * 0.5
	return Vector2(cos(k), sin(k))


## 线性增益 → dB(带下限)
static func gain_db(level: float) -> float:
	return linear_to_db(maxf(level, FLOOR))


## 指数逼近:delta 秒后从 cur 向 target 走了多少(tau = 时间常数,每过一个 tau 剩余差值缩到 37%)
static func approach(cur: float, target: float, delta: float, tau: float) -> float:
	return target + (cur - target) * exp(-delta / maxf(tau, 1e-3))


## 迟滞开关:一出现立刻算"在",要连续消失 off_delay 秒才算"不在"
class Latch extends RefCounted:
	var on := false
	var _off_delay: float
	var _off_t := 0.0

	func _init(off_delay: float) -> void:
		_off_delay = off_delay

	func tick(present: bool, delta: float) -> bool:
		if present:
			on = true
			_off_t = 0.0
		elif on:
			_off_t += delta
			if _off_t >= _off_delay:
				on = false
		return on
