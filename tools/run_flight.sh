#!/usr/bin/env bash
# 跑飞行测试场景(手柄/遥控器试飞)。
# 用法:
#   bash tools/run_flight.sh                      大气出生(2000m 配平巡航)
#   bash tools/run_flight.sh --space              直接刷在太空:300km 近地轨道,带轨道速度,不刷敌机(观景)
#   bash tools/run_flight.sh --space 800          同上,高度自定(km);>400km 即 DEEP SPACE
#   bash tools/run_flight.sh --space ring         同步轨道大圆环旁(离地约 38320km):机头正对 0 号枢纽站,
#                                                 沿环以同步轨道速度朝它飞;地球在画面左缘
# 其余参数原样透传给 Godot(-- 之后为用户参数)。
set -euo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.."
exec "$GODOT" --path . scenes/flight_test.tscn -- "$@"
