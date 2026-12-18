#!/usr/bin/env bash
# 配乐冒烟。用法:bash tools/run_music_smoke.sh(没有曲子文件时打印 SKIP)
set -euo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.."
exec "$GODOT" --headless --path . --script res://tools/music_smoke.gd ++ --no-mcp
