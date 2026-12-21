#!/bin/sh
# the tests of simucli (needs jexcmp: JCMP=path; the ARM64 programs are built here and run inside simucli)
set -eu
cd "$(dirname "$0")"
export JCMP="${JCMP:-jexcmp}"
export SIMUCLI_NOSETUP=1                 # the first-run questions are for people
# examples/get.jex imports the library <os> (jex install os, or a folder of the libraries here)
[ -n "${J2K_PATH:-}" ] || { [ -d "$HOME/Jcmp-libs/libs" ] && export J2K_PATH="$HOME/Jcmp-libs/libs"; } || true
sh build.sh >/dev/null
sh simu-arm64/test.sh                       # the engine alone
S="$PWD/_out/simucli"
E="$PWD/examples"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export HOME="$T" TMPDIR="$T"
cd "$T"
bad() { echo "simucli test: $1"; [ -f o ] && cat o; exit 1; }
run() { "$S" "$@" > o 2>&1; }
P() { printf "$1" | "$S" > o 2>&1 || true; }
"$S" set compiler "$JCMP" > o || bad "set compiler"
[ "$("$S" version)" = "simucli $(cat "$OLDPWD/VERSION")" ] || bad "version differs from VERSION"
rc=0; "$S" run --ram 2>/dev/null || rc=$?; [ $rc = 2 ] || bad "--ram without a number"
rc=0; "$S" run --nope x 2>/dev/null || rc=$?; [ $rc = 2 ] || bad "an unknown option"
"$S" demo --regs 2>/dev/null | grep -q "x30" || bad "demo --regs shows the registers"
"$S" help | grep -q "^Examples" && "$S" help | grep -q "simucli demo" || bad "help has examples"
[ "$("$S" help | awk 'length($0) > 40' | wc -l | tr -d ' ')" = 0 ] || bad "a line of help is too long for a phone"
"$S" map > o 2>&1; grep -q "0x09000000    serial port" o && grep -q "0x40000000    RAM" o && grep -q "0x0A000000    disk" o || bad "the memory map (simucli map)"
P '/set ram 256\n/set cpu arm64\n/exit\n'; grep -q "ram = 256" o && grep -q "cpu = arm64" o || bad "/set NAME VALUE"
rc=0; "$S" -c "/target" > o 2> e || rc=$?; [ $rc -eq 2 ] && grep -q "target needs a value: auto | virt" e || bad "a picker without a terminal: the choices in one line, exit 2"
P '/set ram 64\n/exit\n'; grep -q "ram = 64" o || bad "/set ram VALUE"
run "$E/hello.jex" || bad "bare hello"; grep -q "hello, machine" o && grep -qx "42" o || bad "bare hello: output"
printf '12 5\n' | "$S" "$E/get.jex" > o 2>&1 || true; grep -q "bye" o && [ "$(grep -c wellcome o)" = 4 ] || bad "Console::get reads the input line (examples/get.jex)"
run "$E/uart.jex" || bad "uart"; grep -q "bytes to the hardware" o || bad "uart: output"
run "$E/pl011.jex" || bad "pl011"; printf '00000300 00000012 00000000 00000020 00000000 \n0000000d 00000001 00000070 00000050 00000301 \n00000011 00000010 00000014 00000000 \n0000000d 000000f0 00000005 000000b1 \n00000000 00000020 \n' > want; cmp -s o want || bad "pl011: the registers differ from QEMU virt"; rm -f want
run "$E/gic.jex" || bad "gic"; printf '0x43b 0x2b 0x8 0x0 0x3ff 0x1b 0x3ff\n' > want; cmp -s o want || bad "gic: the output differs from QEMU virt"; rm -f want
run demo || bad "demo"; grep -q "= 55" o && grep -q "branch (if)" o || bad "demo: output and report"
printf '#import <stdlib>\nfnv main() { String[] a = Env::args(); double d = 1.5; jout << a[1] << " " << d * 2.0 << "\\n"; }\n' > p.jex
run p.jex word || bad "a Linux program"; grep -qx "word 3.000000" o || bad "a Linux program: arguments and floating point"
run stats "$E/hello.jex" || bad "stats"; grep -q "share of its instructions" o || bad "stats: report"
printf '#import <stdlib>\nint main() { return 7; }\n' > c.jex
rc=0; run c.jex || rc=$?; [ "$rc" = 7 ] || bad "the exit code of the program ($rc)"
printf '#import <stdlib>\nfnv main() { int^ p = (int^)12345678; p[0] = 1; }\n' > f.jex
rc=0; run f.jex || rc=$?; [ "$rc" = 139 ] && grep -q "no memory" o || bad "a bad address is told ($rc)"
P "/load $E/hello.jex\n/step 3\n/regs\n/mem 0x40000000 8\n/info\n/exit\n"; grep -q "empty machine" o && grep -q "x28=" o && grep -q "pc " o && grep -q "7f 45 4c 46" o || bad "load, step, regs, mem"
first=$(grep -m1 -o '0x400000b0' o || true); [ -n "$first" ] || bad "the entry address"
P "/load $E/hello.jex\n/break 0x400000b0\n/step\n/reset\n/run\n/run\n/exit\n"; grep -q "ended with the code 0" o && grep -q "hello, machine" o || bad "run after a step"
P "/load f.jex\n/run\n/regs\n/info\n/exit\n"; grep -q "stopped on a fault" o && grep -q "pc " o || bad "the prompt stays after a fault"
P "/set ram 128\n/set ram 0\n/set cpu x86-64\n/set nothing 1\n/config\n/exit\n"; grep -q "ram = 128" o && grep -q "1 to 1024" o && grep -q "cpu = x86-64" o && grep -q "no setting nothing" o || bad "settings"
grep -qx "ram 128" "$T/.config/simucli/config" || bad "the settings are saved"
P "/defaults\n/bogus\n/run\n/exit\n"; grep -q 'unknown command "/bogus"' o && grep -q "nothing is loaded" o || bad "defaults, unknown command, run without a program"
printf 'not a program\n' > n.txt; rc=0; run n.txt || rc=$?; [ "$rc" = 2 ] || bad "a file that is no program"
"$S" set compiler "$JCMP" > o || bad "set compiler again"
mkdir -p "$T/proj/sub"; cp "$E/hello.jex" "$T/proj/h.jex"; printf 'x' > "$T/proj/.hid"
P "/pwd\n/dir proj\n/cd proj\n/pwd\n/dir\n/load h.jex\n/run\n/cd ~\n/dir :/proj\n/dir f:/proj/sub\n/cd nowhere\n/ls proj/h.jex\n/exit\n"
grep -q "  sub/" o && grep -q '^\* h.jex' o && grep -q "1 hidden names" o && grep -q "(empty)" o && grep -q "hello, machine" o && grep -q "there is no folder nowhere" o && grep -q "(a file: /load" o || bad "dir, cd, pwd and the drives"
grep -q "/proj$" o || bad "pwd after cd"
# a raw kernel (#!library) linked low runs on the empty machine: its own start code, an exit device, interrupts
cat > "$T/k.jex" <<'K'
#!library
naked void start() {
    x28 = 0x4010_0000;
    x0 = 0x4020_0000;
    sp = x0;
    Sys::daifclr = 2;
    call kmain;
}
char uart @ 0x09000000;
i64 exit_dev @ 0x09100000;
void kmain() { uart = 'K'; uart = '!'; uart = 10; exit_dev = 0; }
K
run "$T/k.jex" || bad "a raw kernel"; grep -qx "K!" o || bad "a raw kernel: output"
"$JCMP" -target arm64 "$T/k.jex" -o "$T/k.elf" >/dev/null 2>&1 && run boot "$T/k.elf" && grep -qx "K!" o || bad "boot of a built kernel"
ls "$T" | grep -q "simucli_prog_" && bad "a built program must be deleted"
# a kernel linked in the RAM of the machine (#target virt): after it writes far up in the RAM it must still run its own code
cat > "$T/h.jex" <<'K'
#target virt {
    entry 0x40000000;
    ram 0x40100000 32M;
    stack 64K;
    console 0x09000000;
    exit 0x09100000;
}
char uart @ 0x09000000;
void main() {
    i64^ far = (i64^)0x41F00000;
    far^ = 7;
    if far^ == 7 { uart = 'O'; uart = 'K'; uart = 10; }
}
K
"$JCMP" -target arm64 "$T/h.jex" -o "$T/h.elf" >/dev/null 2>&1 || bad "build of a kernel in the RAM"
run boot "$T/h.elf" && grep -qx "OK" o || bad "a kernel in the RAM that writes far up"
printf '#target virt {\n    entry 0x40000000;\n    ram 0x40100000 64M;\n    stack 64K;\n    console 0x09000000;\n    exit 0x09100000;\n}\nvoid main() { i64^ end = (i64^)0x44000000; end^ = 1; }\n' > "$T/p.jex"
"$JCMP" -target arm64 "$T/p.jex" -o "$T/p.elf" >/dev/null 2>&1 || bad "build of p"; run boot "$T/p.elf" || true; grep -q "the RAM of the machine ends" o || bad "a write past the RAM says where it ends"
# the install script: from a folder that stands for a release, with the checksum; a wrong checksum installs nothing
A=simucli; case "$(uname -m)" in x86_64|amd64) A=simucli-linux-x86_64 ;; esac      # the file of the release for this machine
R="$T/rel"; mkdir -p "$R"; cp "$S" "$R/$A"; ( cd "$R" && sha256sum "$A" > SHA256SUMS )
SIMU86_BASE="file://$R" sh "$OLDPWD/install.sh" --dir "$T/bin" > o 2>&1 || bad "install.sh"; [ "$("$T/bin/simucli" version)" = "simucli $(cat "$OLDPWD/VERSION")" ] || bad "the installed program"
echo "0000000000000000000000000000000000000000000000000000000000000000  $A" > "$R/SHA256SUMS"
SIMU86_BASE="file://$R" sh "$OLDPWD/install.sh" --dir "$T/bin2" > o 2>&1 && bad "a wrong checksum must be refused"; [ ! -e "$T/bin2/simucli" ] || bad "nothing may be installed"
# the line editor on a real screen: moving the cursor must not take letters away
command -v python3 >/dev/null 2>&1 && { python3 "$OLDPWD/linetest.py" "$S" "simucli>" || bad "the line editor"; }
# a Windows program (a PE file with an import table of kernel32): the Windows layer answers the calls
if command -v python3 >/dev/null 2>&1; then
    python3 "$OLDPWD/tests/make_pe.py" "$T/w.exe" 'hello from a windows program\n' 42 || bad "make_pe"
    "$S" run "$T/w.exe" > o 2>&1 && bad "the exit code of ExitProcess(42) must reach the shell"
    grep -qx "hello from a windows program" o || bad "a windows program: output"
    "$S" run "$T/w.exe" > /dev/null 2>&1 || [ $? -eq 42 ] || bad "a windows program: exit code"
    python3 "$OLDPWD/tests/make_pe.py" "$T/w0.exe" 'ok\n' 0 && "$S" run "$T/w0.exe" > o 2>&1 && grep -qx "ok" o || bad "a windows program that ends with 0"
    "$S" info "$T/w.exe" > o 2>&1; grep -q "x86-64" o || bad "info of a windows program"
    printf '#import <stdlib>\nfn main() { jout << "hi " << 6*7 << "\\n"; return 3; }\n' > h.jex; rc=0; "$JCMP" -target win64 h.jex -o h.exe && { "$S" run h.exe > o 2>&1 || rc=$?; }; [ $rc = 3 ] && grep -q "hi 42" o || bad "a program of jexcmp for Windows runs"
    # files and arguments of a Windows program
    printf '#import <stdlib>\nfn main() { for i = 1 < argc(); i++ { jout << (char^)arg(i) << "|"; } if Fs::write_text("t.txt", "line one\\n").is_err() { return 1; } Result<String, Error> r = Fs::read_text("t.txt"); if r.is_ok() { jout << r.unwrap(); } return 0; }\n' > f.jex; "$JCMP" -target win64 f.jex -o f.exe && "$S" run f.exe aa "b c" > o 2>&1; grep -qx "aa|b c|line one" o || bad "files and arguments of a program for Windows"
    "$JCMP" -target win64 "$OLDPWD/tests/win_dirs.jex" -o d.exe && "$S" run d.exe > o 2>&1; grep -qx "slept dir exists 3 removed" o || bad "time and folders of a program for Windows"
fi
cd "$OLDPWD" 2>/dev/null || true
# processes: fork, a pipe, wait and execve inside the x86-64 core
if [ "$(uname -m)" = x86_64 ]; then
    mkdir -p "$T/f/bin"
    "$JCMP" -target x64 "$(dirname "$0")/tests/fork.jex" -o "$T/f/bin/t" && "$S" run --root "$T/f" /bin/t > "$T/o" 2>/dev/null; grep -qx "child code 3" "$T/o" && grep -qx "second program got hello" "$T/o" && grep -qx "second code 7" "$T/o" || { echo "simucli test: processes"; exit 1; }
fi
# login: the shell of a folder that holds a static busybox (skipped when this machine has none)
if [ "$(uname -m)" = x86_64 ] && [ -x /usr/bin/busybox ] && ! ldd /usr/bin/busybox >/dev/null 2>&1; then
    mkdir -p "$T/l/bin" "$T/l/etc"; for a in sh ls cat; do cp /usr/bin/busybox "$T/l/bin/$a"; done; echo in-login > "$T/l/etc/msg"
    printf "cat /etc/msg\necho bye | cat\nexit 3\n" | { rc=0; "$S" login "$T/l" > "$T/o" 2>/dev/null || rc=$?; echo "code $rc" >> "$T/o"; }; grep -qx "in-login" "$T/o" && grep -qx "bye" "$T/o" && grep -qx "code 3" "$T/o" || { cat "$T/o"; echo "simucli test: login"; exit 1; }
fi
# distro: add, list, login, remove (HOME is the scratch folder of the tests)
if [ "$(uname -m)" = x86_64 ] && [ -x /usr/bin/busybox ] && ! ldd /usr/bin/busybox >/dev/null 2>&1; then
    "$S" distro add tiny busybox >/dev/null && [ "$("$S" distro list)" = tiny ] && [ "$("$S" login tiny -c 'x=5; echo $((x*x))' 2>/dev/null)" = 25 ] && [ "$(echo uname | "$S" distro login tiny 2>/dev/null)" = Linux ] && "$S" distro remove tiny >/dev/null && [ -z "$("$S" distro list 2>/dev/null)" ] || { echo "simucli test: distro"; exit 1; }
fi
# --root: the program sees the folder as /
if [ "$(uname -m)" = x86_64 ]; then
    mkdir -p "$T/r/etc" "$T/r/bin"; echo inside-the-root > "$T/r/etc/os-release"
    "$JCMP" -target x64 "$(dirname "$0")/tests/root.jex" -o "$T/r/bin/t" && "$S" run --root "$T/r" /bin/t > "$T/o" 2>/dev/null; grep -qx "inside-the-root" "$T/o" && grep -qx "list=os-release" "$T/o" && grep -qx "up=false etc=true" "$T/o" || { echo "simucli test: --root"; exit 1; }
fi
# the cache of builds, /recent, /save and the saved name
SIMUCLI_HOME="$T/h" "$S" set compiler "$JCMP" >/dev/null 2>&1
printf '/load %s\n/save t1\n/load %s\nt1\ndistro t1\nload t1\ndistro list\n/exit\n' "$(dirname "$0")/examples/hello.jex" "$(dirname "$0")/examples/hello.jex" | SIMUCLI_HOME="$T/h" "$S" > "$T/o" 2>&1; grep -q "is in the cache" "$T/o" && grep -q "saved as t1" "$T/o" && [ "$(grep -c "is in the cache" "$T/o")" -ge 3 ] && grep -q "saved names" "$T/o" || bad "the cache / save"
# the window app runs on simucli itself (threads, pipes, a virtual window; the keys come from SIMUCLI_KEYS)
GUI="$(dirname "$0")/simugui" sh "$(dirname "$0")/simugui/build-one.sh" "$JCMP" >/dev/null 2>&1 && mv simucli_one.exe "$T/wg.exe" && rm -f _one.jex
SIMUCLI_KEYS='version\n/exit\n' timeout 600 "$S" run "$T/wg.exe" > "$T/o" 2>&1; grep -q "simucli $(cat "$(dirname "$0")/VERSION")" "$T/o" || bad "the window app on simucli"
# a Windows program shows a picture and a text in its (virtual) window: SIMUCLI_SCREENSHOT writes the window as a PPM file; the dots are looked at
"$JCMP" -target win64 "$(dirname "$0")/tests/win_image.jex" -o "$T/wi.exe" 2>/dev/null && SIMUCLI_SCREENSHOT="$T/wi.ppm" timeout 120 "$S" run "$T/wi.exe" >/dev/null 2>&1
HL=$(printf 'P6\n640 400\n255\n' | wc -c)
[ "$(od -An -tu1 -j $((HL + (55 * 640 + 105) * 3)) -N3 "$T/wi.ppm" 2>/dev/null | tr -s ' ')" = " 255 0 0" ] && [ "$(od -An -tu1 -j $((HL + (55 * 640 + 125) * 3)) -N3 "$T/wi.ppm" 2>/dev/null | tr -s ' ')" = " 0 0 255" ] || bad "the picture in the window"
sh "$(dirname "$0")/test_x86.sh" || bad "the x86-64 core"
echo "simucli tests: ok"
