# res://scripts/core/input_curve.gd
## 输入整形(纯逻辑):死区重缩放 + 非线性响应曲线(中心细腻、边缘迅猛)。
## 不依赖场景节点,可被无头测试直接驱动(design.md §12 输入方案)。

class_name InputCurve
extends RefCounted

const DEFAULT_DEADZONE := 0.15
const DEFAULT_EXPONENT := 1.6


## 对称死区:|v| <= dz 归零,其余把 [dz, 1] 线性重缩放到 [0, 1],保留符号。
static func apply_deadzone(v: float, dz: float = DEFAULT_DEADZONE) -> float:
	var a := absf(v)
	if a <= dz:
		return 0.0
	return signf(v) * (a - dz) / (1.0 - dz)


## 幂曲线:指数 > 1 时中心增益低、边缘增益高;保留符号。
static func apply_curve(v: float, exponent: float = DEFAULT_EXPONENT) -> float:
	return signf(v) * pow(absf(v), exponent)


## 组合整形:原始轴值 → 死区 → 曲线,输出 [-1, 1]。
static func shape(raw: float, dz: float = DEFAULT_DEADZONE, exponent: float = DEFAULT_EXPONENT) -> float:
	return apply_curve(apply_deadzone(raw, dz), exponent)
