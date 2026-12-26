#!/usr/bin/env bash
# 导弹分型的 HUD 截图(带窗口):左下角弹种面板的五种弹种、ATM-02N 的"保持锁定 / 引导已丢失"提示。
# 按条件抓图,不靠猜帧数。无头模式出不了画面,所以必须带窗口;窗口不抢焦点。
# 用法:bash tools/run_missile_shots.sh --shot=msl --type=ATM-02N --out=/abs/x.png
#      bash tools/run_missile_shots.sh --shot=msl --type=SPA-01P --space --out=/abs/x.png
# 退出码不可信:脚本解析失败时 Godot 照样返回 0。所以调用方要在输出里看到 "SHOT: OK"。
set -uo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.."
export SHOT_RES="${SHOT_RES:-1280x720}"
exec "$GODOT" --path . --windowed --resolution "$SHOT_RES" --audio-driver Dummy \
	--script res://tools/missile_shots.gd ++ "$@"
