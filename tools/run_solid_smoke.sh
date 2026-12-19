#!/usr/bin/env bash
# 轨道设施实体冒烟:碰撞体、撞击响应、穿越、运动学碰撞体、显隐与原点重摆。用法:bash tools/run_solid_smoke.sh
set -euo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.."
exec "$GODOT" --headless --path . --script res://tools/solid_smoke.gd ++ --no-mcp
