#!/usr/bin/env bash
# 一键全量回归:语法 / 编译闸门 → 单测 → 飞行 / 太空 / 壳体 / 配乐 / 威胁 / 太空战 六个冒烟 → 飞行包线探针。
# 任何一步失败就停,返回非 0。退出码不可信(脚本解析失败时 Godot 也可能返回 0),
# 所以每一步都要求在输出里看到它自己的通过标记;单测那一步另外要求日志里没有 SCRIPT ERROR。
# 用法:bash tools/run_all.sh          每步的完整日志在 /tmp/kl_run_*.log
set -u
cd "$(dirname "$0")/.."

run() { # $1 = 运行器文件名  $2 = 通过标记(扩展正则)
	local s="$1" re="$2" log="/tmp/kl_${1%.sh}.log"
	echo "=== $s"
	if ! bash "tools/$s" > "$log" 2>&1 || ! grep -aqE "$re" "$log"; then
		echo "ALL: FAIL at $s(完整日志 $log)"
		grep -aE "FAIL|SCRIPT ERROR|Parse Error" "$log" | head -8
		tail -5 "$log"
		exit 1
	fi
	grep -aE "$re" "$log" | tail -2
}

run run_check.sh "^CHECK OK"
run run_tests.sh "^TESTS: ALL GREEN"
if grep -aq "SCRIPT ERROR" /tmp/kl_run_tests.log; then
	echo "ALL: FAIL 单测日志里有 SCRIPT ERROR(测试照样算过,但代码在中途中断了)"
	grep -aA4 "SCRIPT ERROR" /tmp/kl_run_tests.log | head -20
	exit 1
fi
run run_flight_smoke.sh "^SMOKE: PASS"
run run_space_smoke.sh "^SMOKE: PASS"
run run_solid_smoke.sh "^SMOKE: PASS"
run run_music_smoke.sh "^SMOKE: (PASS|SKIP)"
run run_threat_smoke.sh "^SMOKE: PASS"
run run_space_combat_smoke.sh "^SMOKE: PASS"
if grep -aq "SCRIPT ERROR" /tmp/kl_run_space_combat_smoke.log; then
	echo "ALL: FAIL 太空战冒烟日志里有 SCRIPT ERROR(段落的检查项可能照样算过)"
	grep -aA4 "SCRIPT ERROR" /tmp/kl_run_space_combat_smoke.log | head -20
	exit 1
fi
run run_flight_probe.sh "^PROBE: DONE"
echo "ALL: PASS"
