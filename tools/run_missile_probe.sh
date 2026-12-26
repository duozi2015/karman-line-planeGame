#!/usr/bin/env bash
# 导弹数值探针(无头、纯逻辑):每种弹的锁定时间、飞行时间、速度和转弯半径,打成表。
# 调 scripts/core/missile_defs.gd 里的参数后跑一遍,对照 docs/combat-acceptance.md 里记的数。
# 用法:bash tools/run_missile_probe.sh
# 退出码不可信:脚本解析失败时 Godot 照样返回 0。所以调用方要在输出里看到 "PROBE: DONE"。
set -uo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.."
exec "$GODOT" --headless --path . --script res://tools/missile_probe.gd ++ --no-mcp 2>&1 | grep -a "^PROBE\|SCRIPT ERROR\|Parse Error"
