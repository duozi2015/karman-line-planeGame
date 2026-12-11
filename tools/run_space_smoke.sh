#!/usr/bin/env bash
# 太空出生冒烟:--space / --space ring 两条出生链 + 浮动原点锚定切换 + 轨道设施显隐。用法:bash tools/run_space_smoke.sh
set -euo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.."
exec "$GODOT" --headless --path . --script res://tools/space_smoke.gd ++ --no-mcp
