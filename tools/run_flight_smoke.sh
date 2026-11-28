#!/usr/bin/env bash
# T5 飞行集成冒烟。用法:bash tools/run_flight_smoke.sh
set -euo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.."
exec "$GODOT" --headless --path . --script res://tools/flight_smoke.gd ++ --no-mcp
