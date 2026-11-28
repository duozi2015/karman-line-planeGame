#!/usr/bin/env bash
# 跑飞行测试场景(手柄/遥控器试飞)。用法:bash tools/run_flight.sh
set -euo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.."
exec "$GODOT" --path . scenes/flight_test.tscn
