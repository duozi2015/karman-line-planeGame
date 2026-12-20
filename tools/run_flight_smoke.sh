#!/usr/bin/env bash
# T5 飞行集成冒烟(真实场景 + 脚本输入:方向契约 / 撞地坠毁 / 重生 / 爆炸)。用法:bash tools/run_flight_smoke.sh
# 退出码不可信:脚本解析失败时 Godot 照样返回 0。所以这里必须在输出里看到通过标记才算过。
set -uo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.."
LOG="$(mktemp -t kl_smoke)"
"$GODOT" --headless --path . --script res://tools/flight_smoke.gd ++ --no-mcp 2>&1 | tee "$LOG"
CODE=${PIPESTATUS[0]}
if [ "$CODE" -ne 0 ] || ! grep -aqE "SMOKE: PASS" "$LOG"; then
	echo "SMOKE RUNNER FAIL: exit $CODE, 没看到通过标记(SMOKE: PASS)"
	exit 1
fi
