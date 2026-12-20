#!/usr/bin/env bash
# 配乐冒烟(没有曲子文件时打印 SKIP,也算通过)。用法:bash tools/run_music_smoke.sh
# 退出码不可信:脚本解析失败时 Godot 照样返回 0。所以这里必须在输出里看到通过标记才算过。
set -uo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.."
LOG="$(mktemp -t kl_smoke)"
"$GODOT" --headless --path . --script res://tools/music_smoke.gd ++ --no-mcp 2>&1 | tee "$LOG"
CODE=${PIPESTATUS[0]}
if [ "$CODE" -ne 0 ] || ! grep -aqE "SMOKE: (PASS|SKIP)" "$LOG"; then
	echo "SMOKE RUNNER FAIL: exit $CODE, 没看到通过标记(SMOKE: (PASS|SKIP))"
	exit 1
fi
