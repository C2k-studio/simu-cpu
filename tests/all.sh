#!/bin/sh
# tests/all.sh [SIMUCLI] -- the safety net of the restructure of simucli (plan R0): runs the engine tests, the x86 tests, the PC images, the programs of the
# x86 test kit through simucli, and prints the speed of each core (instructions per second). It prints PASS / FAIL for each part and the numbers.
#   JCMP=path  the compiler (default: jexcmp)       KIT=folder  the x86 test kit (default: $HOME/Jcmp/_out/x86kit if it exists)
#   FULL=1     every program of the kit (default: every 7th)       tests/golden/*.pass : the programs that passed on the day of the baseline
cd "$(dirname "$0")/.."
S=${1:-_out/simucli}
JCMP=${JCMP:-jexcmp}
KIT=${KIT:-$HOME/Jcmp/_out/x86kit}
STEP=7; [ "${FULL:-0}" = 1 ] && STEP=1
ok=0; bad=0
mkdir -p _out/all
res() { if [ "$1" = 0 ]; then echo "PASS  $2"; ok=$((ok+1)); else echo "FAIL  $2"; bad=$((bad+1)); fi; }
python3 tools/check_layers.py > _out/all/layers.log 2>&1; res $? "layers: no part uses another part that it must not (tools/check_layers.py)"
sh tests/kinds.sh "$S" > _out/all/kinds.log 2>&1; res $? "the standard commands on every kind of program (tests/kinds.sh)"
JCMP=$JCMP sh ./test.sh > _out/all/test.log 2>&1; res $? "engine tests (test.sh)"
JCMP=$JCMP sh ./test_x86.sh > _out/all/test_x86.log 2>&1; res $? "x86 and PC tests (test_x86.sh)"
# the boot images: the exact text that each must print
for t in "mk_boot1.py boot1.bin 'Hello, PC'" "mk_boot2.py boot2.img OK" "mk_boot3.py boot3.bin TICK" "mk_boot4.py boot4.bin OKPM" "mk_boot5.py boot5.bin LMS!FW" "mk_boot6.py boot6.bin ABCDG" "mk_iso1.py iso1.iso CDOK"; do
    eval set -- $t
    python3 tests/$1 _out/all/$2 && [ "$("$S" pc _out/all/$2 2>&1)" = "$3" ]; res $? "PC image $2 prints $3"
done
python3 -I tests/pty_pc_key_test.py "$S" > _out/all/pckey.log 2>&1; res $? "a key typed at the prompt reaches a PC program (tests/pty_pc_key_test.py, SM-6)"
sh tests/cpuid_test.sh "$S" > _out/all/cpuid.log 2>&1; res $? "CPUID and XGETBV flags (tests/cpuid_test.sh)"
sh tests/a64_test.sh "$S" > _out/all/a64.log 2>&1; res $? "ARM64 NEON structure loads and stores, tbz/tbnz (tests/a64_test.sh)"
sh tests/trace_syscalls_test.sh "$S" > _out/all/tsys.log 2>&1; res $? "simucli run --trace-syscalls writes the system calls (tests/trace_syscalls_test.sh, SM-5)"
sh tests/distro_remember_test.sh "$S" > _out/all/dremem.log 2>&1; res $? "the distro of the last login is remembered (tests/distro_remember_test.sh)"
python3 -I tests/winsock_test.py "$S" > _out/all/winsock.log 2>&1; res $? "WinSock in the Windows layer: ioctlsocket, select, getaddrinfo, the error numbers (tests/winsock_test.py, SM-4)"
# the graphics programs t24x (a clock or a random number in the picture) are not compared: their output changes from run to run
# the programs of the kit through simucli: Linux x86-64 (the user mode core) and Windows (the Windows layer)
if [ -d "$KIT/linux" ]; then
    n=0; good=0; badk=0; : > _out/all/kit_linux.pass; : > _out/all/kit_linux.tried
    for p in $(cat "$KIT/linux/list.txt"); do
        n=$((n+1)); [ $((n % STEP)) -eq 0 ] || continue
        echo "$p" >> _out/all/kit_linux.tried
        if timeout 60 "$S" run "$KIT/linux/$p" < /dev/null 2>/dev/null | cmp -s - "$KIT/expect/$p.out"; then good=$((good+1)); echo "$p" >> _out/all/kit_linux.pass; else badk=$((badk+1)); fi
    done
    echo "kit Linux through simucli: $good passed, $badk different (every ${STEP}th program)"
    if [ -f tests/golden/kit_linux.pass ]; then
        sort -o _out/all/kit_linux.pass _out/all/kit_linux.pass; sort -o _out/all/kit_linux.tried _out/all/kit_linux.tried; miss=$(comm -23 tests/golden/kit_linux.pass _out/all/kit_linux.pass | comm -12 - _out/all/kit_linux.tried | grep -v "^t24[0-9]_" | head -3 | tr '\n' ' ')
        [ -z "$miss" ]; res $? "kit Linux: nothing that passed in the baseline fails now ${miss:+(first: $miss)}"
    else cp _out/all/kit_linux.pass tests/golden/kit_linux.pass; echo "baseline written: tests/golden/kit_linux.pass"; fi
    n=0; good=0; badk=0; : > _out/all/kit_win.pass; : > _out/all/kit_win.tried
    for p in $(cat "$KIT/win/list.txt"); do
        n=$((n+1)); [ $((n % STEP)) -eq 0 ] || continue
        echo "$p" >> _out/all/kit_win.tried
        if ( cd "$KIT/win" && timeout 60 "$OLDPWD/$S" run "./$p.exe" < /dev/null 2>/dev/null ) | cmp -s - "$KIT/expect/$p.out"; then good=$((good+1)); echo "$p" >> _out/all/kit_win.pass; else badk=$((badk+1)); fi
    done
    echo "kit Windows through simucli: $good passed, $badk different (every ${STEP}th program)"
    if [ -f tests/golden/kit_win.pass ]; then
        sort -o _out/all/kit_win.pass _out/all/kit_win.pass; sort -o _out/all/kit_win.tried _out/all/kit_win.tried; miss=$(comm -23 tests/golden/kit_win.pass _out/all/kit_win.pass | comm -12 - _out/all/kit_win.tried | grep -v "^t24[0-9]_" | head -3 | tr '\n' ' ')
        [ -z "$miss" ]; res $? "kit Windows: nothing that passed in the baseline fails now ${miss:+(first: $miss)}"
    else cp _out/all/kit_win.pass tests/golden/kit_win.pass; echo "baseline written: tests/golden/kit_win.pass"; fi
else echo "kit: not found ($KIT): the programs of the kit are not run (KIT=folder)"; fi
# the speed of each core: instructions per second over a fixed number of instructions
ips() { s=$(date +%s%N); "$@" > /dev/null 2>&1; e=$(date +%s%N); ms=$(( (e - s) / 1000000 )); echo "$ms"; }
N=20000000
echo "speed (time for $N instructions, ms; lower is faster):"
[ -f "$KIT/bench/linux/fib" ] && echo "  x86-64 core    $(ips "$S" run --limit $N "$KIT/bench/linux/fib")"
if [ -f tools-bench-fib.jex ] || [ -f "$HOME/Jcmp/tools/bench/fib.jex" ]; then
    "$JCMP" "$HOME/Jcmp/tools/bench/fib.jex" -o _out/all/fib_a64 > /dev/null 2>&1 && echo "  ARM64 core     $(ips "$S" run --limit $N _out/all/fib_a64)"
fi
python3 tests/mk_iso1.py _out/all/iso1.iso; echo "  PC core (CD)   $(ips "$S" pc _out/all/iso1.iso)  (a short boot; the Alpine CD: $(ips "$S" pc /sdcard/Download/alpine-virt-3.25.0-x86_64.iso 10000000) ms for 10000000)"
echo "tests/all.sh: $ok passed, $bad failed"
[ "$bad" = 0 ]
