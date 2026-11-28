# res://scripts/core/radio_queue.gd
## 无线电消息队列(纯逻辑,T8):优先级打断 + 冷却 + 去重。
## 广播纪律:击杀/告警立即播,普通播报排队;同一文案冷却期内不重复。

class_name RadioQueue
extends RefCounted

const COOLDOWN := 0.9  # 两条播报最小间隔(秒)

var _queue: Array[String] = []
var _since_last := 0.0
var _last_text := ""


func push(text: String, interrupt := false) -> void:
	if interrupt:
		_queue.clear()
	if text == _last_text or _queue.has(text):
		return
	_queue.append(text)


## 每帧推进:返回应播报的文案(空串=安静)
func tick(delta: float) -> String:
	_since_last += delta
	if _queue.is_empty() or _since_last < COOLDOWN:
		return ""
	_last_text = _queue.pop_front()
	_since_last = 0.0
	return _last_text


func pending() -> int:
	return _queue.size()
