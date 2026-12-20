#!/usr/bin/env bash
# M1 飞行包线探针(无头):转向率 / 持续转弯 / 加力 / 刹车 / 横滚 / 低速 / G 效应 的验收数字。用法:bash tools/run_flight_probe.sh
# 退出码不可信:脚本解析失败时 Godot 照样返回 0。所以这里必须在输出里看到通过标记才算过。
set -uo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.."
LOG="$(mktemp -t kl_smoke)"
"$GODOT" --headless --path . --script res://tools/flight_probe.gd ++ --no-mcp 2>&1 | tee "$LOG"
CODE=${PIPESTATUS[0]}
if [ "$CODE" -ne 0 ] || ! grep -aqE "PROBE: DONE" "$LOG"; then
	echo "PROBE RUNNER FAIL: exit $CODE, 没看到通过标记(PROBE: DONE)"
	exit 1
fi
