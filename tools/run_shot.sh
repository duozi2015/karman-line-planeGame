#!/usr/bin/env bash
# 开发截图(真渲染器):小窗静音跑 N 帧存一张 PNG 后自动退出。
# 无头模式只有 dummy 渲染器出不了画面,所以必须带窗口;窗口只出现 1-2 秒。
# 用法:bash tools/run_shot.sh [--space [km|ring]] [--teleport=高度m] [--pos=x,y,z] [--cam=yaw,pitch] [--frames=45]
#            [--out=/abs/x.png] [--hud=0] [--probe] [--hide=a,b]
#   SHOT_RES=1920x1080 bash tools/run_shot.sh ...   改分辨率
set -euo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.."
export SHOT_RES="${SHOT_RES:-1280x720}"
exec "$GODOT" --path . --windowed --resolution "$SHOT_RES" --audio-driver Dummy \
	--script res://tools/shot.gd ++ "$@"
