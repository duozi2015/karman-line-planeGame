#!/usr/bin/env bash
# 太空战的真实渲染截图(带窗口,几秒一个镜头)。每个镜头等条件成立才抓图,不靠猜帧数。
# 无头模式只有 dummy 渲染器出不了画面,所以必须带窗口;窗口不抢焦点。
# 用法:bash tools/run_space_combat_shots.sh --shot=entry --out=/abs/x.png
#   SHOT_RES=1920x1080 bash tools/run_space_combat_shots.sh ...   改分辨率
# 退出码不可信:脚本解析失败时 Godot 照样返回 0。所以调用方要在输出里看到 "SHOT: OK"。
set -uo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.."
export SHOT_RES="${SHOT_RES:-1280x720}"
exec "$GODOT" --path . --windowed --resolution "$SHOT_RES" --audio-driver Dummy \
	--script res://tools/space_combat_shots.gd ++ "$@"
