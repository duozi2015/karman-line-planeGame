#!/usr/bin/env bash
# 运行轴探测场景(外设手测)。用法:bash tools/run_axis_probe.sh
set -euo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.."
exec "$GODOT" --path . scenes/axis_probe.tscn
