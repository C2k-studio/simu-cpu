#!/bin/sh
# tests/trace_syscalls_test.sh [SIMUCLI] -- simucli run --trace-syscalls writes one line on stderr for each system call: [name(a1, a2, a3, a4, a5, a6) = result].
# The program is tests/t9_signals.c built with clang (like test_x86.sh); without clang the test says so and passes. The lines asked for are the calls that the program makes
# by its source (rt_sigaction, kill, rt_sigprocmask, write, rt_sigreturn, exit_group), and the program's own output must be the same as without the flag.
cd "$(dirname "$0")/.." || exit 1
S=${1:-_out/simucli}
cc() { if clang --version >/dev/null 2>&1; then clang "$@"; else LD_LIBRARY_PATH="${PREFIX:-/data/data/com.termux/files/usr}/lib" clang "$@"; fi; }
if ! cc --version >/dev/null 2>&1; then echo "trace_syscalls_test: skipped (needs clang)"; exit 0; fi
T=$(mktemp -d "${TMPDIR:-/tmp}/tsys.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
cc --target=x86_64-linux-gnu -ffreestanding -fno-builtin -fno-stack-protector -fno-pic -mno-sse -mno-mmx -mno-avx -nostdlib -static -fuse-ld=lld -O1 -Itests tests/t9_signals.c -o "$T/p" 2>"$T/cc.err" || { echo "FAIL  cannot build the program"; cat "$T/cc.err"; exit 1; }
"$S" run "$T/p" > "$T/plain.out" 2> "$T/plain.err"
"$S" run --trace-syscalls "$T/p" > "$T/traced.out" 2> "$T/traced.err"
bad=0
t() { if awk -v pat="$2" 'index($0, pat) == 1 {f=1} END{exit !f}' "$T/traced.err"; then echo "PASS  $1"; else echo "FAIL  $1"; sed -n 1,5p "$T/traced.err"; bad=1; fi; }
# a line begins with  [name(  and the first argument comes after it: the calls of the program by its source
t "rt_sigaction (13): the signal 10 is the first argument" '[rt_sigaction(10, '
t "kill (62) of the program with the signal 10 as the second argument: the line begins [kill(" '[kill('
t "rt_sigprocmask (14) with BLOCK (0) first" '[rt_sigprocmask(0, '
t "write (1) to the standard output (1)" '[write(1, '
t "rt_sigreturn (15) after a handler" '[rt_sigreturn('
t "exit (60) with the code 0 first" '[exit(0, '
# the result is the last thing of a line:  = N]
if awk 'index($0, "[write(1, ") == 1 && $NF ~ /]$/ && $(NF-1) == "=" {f=1} END{exit !f}' "$T/traced.err"; then echo "PASS  a line ends with = RESULT]"; else echo "FAIL  the end of a line"; bad=1; fi
if awk 'index($0, "[kill(") == 1 {n=split($0, p, ", "); if (p[2] == "10") f=1} END{exit !f}' "$T/traced.err"; then echo "PASS  the kill line has the signal 10 second"; else echo "FAIL  kill signal"; bad=1; fi
if cmp -s "$T/plain.out" "$T/traced.out"; then echo "PASS  the output of the program is the same with the flag"; else echo "FAIL  the output differs with the flag"; bad=1; fi
n=$(awk '/^\[/{c++} END{print c+0}' "$T/traced.err")
if [ "$n" -gt 40 ]; then echo "PASS  $n lines (more than 40 for this program)"; else echo "FAIL  only $n lines"; bad=1; fi
[ "$bad" = 0 ] && echo "trace_syscalls_test: all PASS"
exit $bad
