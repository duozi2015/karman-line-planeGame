#!/usr/bin/env bash
# M1 飞行包线探针(无头):转向率 / 持续转弯 / 加力 / 刹车 / 横滚 / 低速 的验收数字。用法:bash tools/run_flight_probe.sh
set -euo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.."
exec "$GODOT" --headless --path . --script res://tools/flight_probe.gd ++ --no-mcp
