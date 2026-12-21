#!/bin/sh
# simucli test: the x86-64 core. Every test program (freestanding C, built for x86_64 with clang at five optimisation levels) must give the
# same output and the same exit code in simucli as in qemu-x86_64; then the commands (cpus, info, run, stats, trace, the limit).
# Needs clang with lld and qemu-x86_64 (pkg install qemu-user-x86-64); without them the test says so and passes nothing it cannot check.
set -eu
cd "$(dirname "$0")"; sh build.sh >/dev/null
S="$PWD/_out/simucli"
cc() { if clang --version >/dev/null 2>&1; then clang "$@"; else LD_LIBRARY_PATH="${PREFIX:-/data/data/com.termux/files/usr}/lib" clang "$@"; fi; }
if ! cc --version >/dev/null 2>&1 || ! command -v qemu-x86_64 >/dev/null 2>&1; then echo "simucli x86-64 test: skipped (needs clang and qemu-x86_64)"; exit 0; fi
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
ok=0; bad=0
for src in tests/t*.c tests/f*.c; do
    name=$(basename "$src" .c)
    case $name in t5*|t6*|t7*) nosse="";; *) nosse="-mno-sse -mno-mmx";; esac
    for opt in -O0 -O1 -O2 -O3 -Os; do
        cc --target=x86_64-linux-gnu -ffreestanding -fno-builtin -fno-stack-protector -fno-pic $nosse -mno-avx -nostdlib -static -fuse-ld=lld $opt -Itests "$src" -o "$T/p" 2>"$T/cc.err" || { echo "FAIL  $name $opt: clang: $(head -1 "$T/cc.err")"; bad=$((bad+1)); continue; }
        e=0; qemu-x86_64 "$T/p" > "$T/q.out" 2>/dev/null || e=$?
        g=0; timeout 120 "$S" run "$T/p" > "$T/j.out" 2> "$T/j.err" || g=$?
        if [ "$e" = "$g" ] && cmp -s "$T/q.out" "$T/j.out"; then ok=$((ok+1)); echo "PASS  $name $opt ($(wc -l < "$T/q.out") lines, exit $e)"
        else bad=$((bad+1)); echo "FAIL  $name $opt: qemu exit $e, simucli exit $g"; diff "$T/q.out" "$T/j.out" | head -3; head -2 "$T/j.err"; fi
    done
done
# the commands
cc --target=x86_64-linux-gnu -ffreestanding -fno-builtin -fno-stack-protector -fno-pic -mno-sse -mno-mmx -mno-avx -nostdlib -static -fuse-ld=lld -O1 -Itests tests/t2_calls.c -o "$T/cli" 2>/dev/null || { echo "FAIL  cannot build the program of the commands"; exit 1; }
fail() { echo "simucli x86-64 test: $1"; exit 1; }
"$S" cpus | grep -q "^x86-64" && "$S" cpus | grep -q "^arm64" || fail "cpus names both CPUs"
"$S" info "$T/cli" | grep -q "cpu       x86-64" && "$S" info "$T/cli" | grep -q "can run   yes" || fail "info of an x86-64 program"
[ "$("$S" run "$T/cli" | head -1)" = "$("$S" "$T/cli" | head -1)" ] || fail "run is the same as the plain form"
"$S" stats "$T/cli" 2>&1 >/dev/null | grep -q "instructions in" || fail "stats says the speed"
"$S" stats "$T/cli" 2>&1 >/dev/null | grep -q "what the program did" || fail "stats says the kinds in words"
[ "$("$S" trace "$T/cli" 3 2>&1 | wc -l | tr -d ' ')" = 3 ] || fail "trace N prints N lines"
rc=0; "$S" run --limit 100 "$T/cli" >/dev/null 2>"$T/lim.err" || rc=$?; [ "$rc" = 124 ] && grep -q "limit of 100" "$T/lim.err" || fail "the limit stops a program with 124 ($rc)"
rc=0; "$S" run --limit 0 "$T/cli" >/dev/null 2>&1 || rc=$?; [ "$rc" = 2 ] || fail "--limit 0 is refused ($rc)"
rc=0; "$S" info tests/rt.h >/dev/null || rc=$?; [ "$rc" = 1 ] || fail "info of a file that is not a program is 1"
[ -x /system/bin/sh ] && { "$S" info /system/bin/sh | grep -q "can run   no" || fail "a dynamic program: can run no"; }
# the prompt over the x86-64 core: /load /step /regs /run /break /mem /reset
printf '/load %s\n/step 2\n/regs\n/break 0\n/mem 0x400000 8\n/run\n/reset\n/exit\n' "$T/cli" | "$S" >"$T/px.out" 2>&1
grep -q "an x86-64 Linux program" "$T/px.out" || fail "prompt: /load of an x86-64 program"
grep -q "^rip 0x" "$T/px.out" || fail "prompt: /regs of an x86-64 program"
grep -q "ended with the code" "$T/px.out" || fail "prompt: /run of an x86-64 program"
grep -q "break point 0x0" "$T/px.out" || fail "prompt: /break of an x86-64 program"
# the PC board, stage P1: a real-mode boot sector prints with INT 10h
python3 tests/mk_boot1.py "$T/boot1.bin"
[ "$("$S" pc "$T/boot1.bin" 2>&1)" = "Hello, PC" ] || fail "pc: the boot sector does not print Hello, PC"
# stage P2: mul, shl, div, INT 13h read of a second sector, INT 15h E820
python3 tests/mk_boot2.py "$T/boot2.img"
[ "$("$S" pc "$T/boot2.img" 2>&1)" = "OK" ] || fail "pc: the BIOS test sector (mul div shl INT 13h E820) does not print OK"
# stage P3: interrupt vector, PIT timer interrupts, hlt, iret, the VGA text screen
python3 tests/mk_boot3.py "$T/boot3.bin"
[ "$("$S" pc "$T/boot3.bin" 2>&1)" = "TICK" ] || fail "pc: the timer interrupt test does not show TICK"
# stage P4: protected mode (lgdt, cr0, far jump), 32-bit code, an IDT gate, INT 80h, iretd
python3 tests/mk_boot4.py "$T/boot4.bin"
[ "$("$S" pc "$T/boot4.bin" 2>&1)" = "OKPM" ] || fail "pc: the protected mode test does not show OKPM"
# stage P5: long mode, 4 level paging (the high half), wrmsr, syscall / sysretq, a page fault with a 64-bit IDT gate and iretq
python3 tests/mk_boot5.py "$T/boot5.bin"
[ "$("$S" pc "$T/boot5.bin" 2>&1)" = "LMS!FW" ] || fail "pc: the long mode test does not show LMS!FW"
# stage P5b: ring 3, a TSS stack switch, page rights (read only, supervisor, no-execute), #GP at ring 3
python3 tests/mk_boot6.py "$T/boot6.bin"
[ "$("$S" pc "$T/boot6.bin" 2>&1)" = "ABCDG" ] || fail "pc: the ring 3 test does not show ABCDG"
# stage P6: a CD (ISO 9660 + El Torito, no emulation) boots; INT 13h reads 2048 byte sectors
python3 tests/mk_iso1.py "$T/iso1.iso"
[ "$("$S" pc "$T/iso1.iso" 2>&1)" = "CDOK" ] || fail "pc: the El Torito CD test does not show CDOK"
echo "passed $ok, failed $bad"; [ $bad = 0 ]
echo "simucli x86-64 tests: ok"
