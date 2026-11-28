# res://scripts/core/score.gd
## T9 评分(纯逻辑):击杀/机炮杀/命中/用弹,分级 banner 供 HUD。
## 分级口径(简版,M1 接伤害受创):全机炮杀加成。

class_name Score
extends RefCounted

var kills := 0
var gun_kills := 0
var hits := 0
var missiles_used := 0
var flares_used := 0


func register_hit(_by_gun: bool) -> void:
	hits += 1  # M0 命中不分来源;机炮杀单独计 gun_kills


func register_kill(by_gun: bool) -> void:
	kills += 1
	if by_gun:
		gun_kills += 1


func register_missile() -> void:
	missiles_used += 1


func register_flare() -> void:
	flares_used += 1


## M0 简版:击杀数定级;机炮杀提升评价
func grade() -> String:
	if kills >= 6 and gun_kills >= 2:
		return "S"
	if kills >= 4:
		return "A"
	if kills >= 2:
		return "B"
	if kills >= 1:
		return "C"
	return "—"


func banner() -> String:
	return "%d KILLS · %d GUN · GRADE %s" % [kills, gun_kills, grade()]
