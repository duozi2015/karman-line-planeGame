#!/usr/bin/env bash
# 卡门线头测试运行器(plan.md T2)。用法:bash tools/run_tests.sh
set -euo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.."
exec "$GODOT" --headless --path . --script res://tests/run_tests.gd ++ --no-mcp
