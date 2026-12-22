#!/bin/sh
# tests/distro_remember_test.sh [SIMUCLI] -- the distro that was logged in last is remembered: "simucli login" with no name goes there again, "distro list" marks it, the only distro is taken when none was used.
# The distro is a folder whose bin/sh is a small static x86-64 program (tests/t1_arith.c built with clang as in test_x86.sh); without clang the test says so and passes.
cd "$(dirname "$0")/.." || exit 1
S=${1:-_out/simucli}
cc() { if clang --version >/dev/null 2>&1; then clang "$@"; else LD_LIBRARY_PATH="${PREFIX:-/data/data/com.termux/files/usr}/lib" clang "$@"; fi; }
if ! cc --version >/dev/null 2>&1; then echo "distro_remember_test: skipped (needs clang)"; exit 0; fi
T=$(mktemp -d "${TMPDIR:-/tmp}/dremem.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/src/bin"
cc --target=x86_64-linux-gnu -ffreestanding -fno-builtin -fno-stack-protector -fno-pic -mno-sse -mno-mmx -mno-avx -nostdlib -static -fuse-ld=lld -O1 -Itests tests/t1_arith.c -o "$T/src/bin/sh" 2>"$T/cc.err" || { echo "FAIL  cannot build the program"; cat "$T/cc.err"; exit 1; }
export SIMUCLI_HOME="$T/home"
bad=0
ok() { if [ "$2" = "0" ]; then echo "PASS  $1"; else echo "FAIL  $1"; bad=1; fi; }
"$S" distro add one "$T/src" > /dev/null 2>&1; "$S" distro add two "$T/src" > /dev/null 2>&1
"$S" login < /dev/null > "$T/o1" 2> "$T/e1"; r=$?
[ "$r" = 2 ] && awk '/needs a distro/{f=1} END{exit !f}' "$T/e1"; ok "login with no name and two distros, none used: an error that says what to do (exit 2)" $?
"$S" login two < /dev/null > "$T/o2" 2>&1; r=$?
[ -s "$T/o2" ]; ok "login two runs its bin/sh (it prints; its exit code is the program's own)" $?
"$S" distro list > "$T/l1" 2>&1
awk '$1 == "two" && /the last one/ {f=1} END{exit !f}' "$T/l1"; ok "distro list marks two as the last one" $?
awk '$1 == "one" && /the last one/ {f=1} END{exit f}' "$T/l1"; ok "distro list does not mark one" $?
"$S" login < /dev/null > "$T/o3" 2> "$T/e3"; r=$?
awk '/login two \(the last one\)/{f=1} END{exit !f}' "$T/e3"; ok "login with no name goes to two again" $?
cmp -s "$T/o2" "$T/o3"; ok "... and runs the same program (the output is the same)" $?
"$S" distro remove two > /dev/null 2>&1
"$S" login < /dev/null > "$T/o4" 2> "$T/e4"; r=$?
awk '/login one \(the last one\)/{f=1} END{exit !f}' "$T/e4"; ok "two is removed: the only distro left, one, is taken" $?
[ -f "$T/home/last-distro" ] && [ "$(awk 'NR==1' "$T/home/last-distro")" = "one" ]; ok "the file last-distro keeps the name of the last login (one)" $?
[ "$bad" = 0 ] && echo "distro_remember_test: all PASS"
exit $bad
