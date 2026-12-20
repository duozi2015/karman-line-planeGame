#!/usr/bin/env bash
# 语法 / 编译闸门:逐个加载 scripts / tests / tools 下的全部 .gd。用法:bash tools/run_check.sh
# 两头都查:输出里不能有脚本 / 着色器错误,而且必须看到 "CHECK OK"(退出码不可信:脚本解析失败时 Godot 也可能返回 0)。
set -uo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.."
LOG="$(mktemp -t kl_check)"
"$GODOT" --headless --path . --script res://tools/check.gd ++ --no-mcp 2>&1 | tee "$LOG"
CODE=${PIPESTATUS[0]}
if [ "$CODE" -ne 0 ] || grep -aqE "SCRIPT ERROR|Parse Error|SHADER ERROR|Shader compilation failed|CHECK FAILED" "$LOG" || ! grep -aq "^CHECK OK" "$LOG"; then
	echo "CHECK FAILED: exit $CODE(条件:退出码为 0、输出里没有错误、且看到 CHECK OK)"
	exit 1
fi
