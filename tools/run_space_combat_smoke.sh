#!/usr/bin/env bash
# 太空战冒烟(无头):太空波次 / 敌机接战 / 玩家导弹 / 诱饵弹 / 原点挪动 / 重新包抄 / 太空重生 / 冲刺甩导弹。
# 用法:bash tools/run_space_combat_smoke.sh
# 退出码不可信:脚本解析失败时 Godot 照样返回 0。所以这里必须在输出里看到通过标记才算过。
set -uo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.."
LOG="$(mktemp -t kl_smoke)"
"$GODOT" --headless --path . --script res://tools/space_combat_smoke.gd ++ --no-mcp 2>&1 | tee "$LOG"
CODE=${PIPESTATUS[0]}
if [ "$CODE" -ne 0 ] || ! grep -aqE "SMOKE: PASS" "$LOG"; then
	echo "SMOKE RUNNER FAIL: exit $CODE, 没看到通过标记(SMOKE: PASS)"
	exit 1
fi
