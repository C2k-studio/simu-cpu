#!/bin/sh
# release.sh [COMPILER]: test, then build THE THREE VERSIONS from any machine (the compiler writes the other machines' programs) and write SHA256SUMS:
#   dist/simucli                      Linux ARM64 (a phone, Termux, cmf)
#   dist/simucli-linux-x86_64         Linux x86-64 (a PC, WSL)
#   dist/simucli-windows-x86_64.exe   Windows x86-64 (no WSL needed)
#   dist/simucli_wingui.exe           Windows window app (the same simucli in a window, no console)
# Each one is tried: ARM64 here (the machine of the tests); x86-64 under qemu-x86_64 when it is there; the Windows one by simucli itself (the Windows layer).
set -eu
cd "$(dirname "$0")"
export JCMP=${1:-${JCMP:-jexcmp}}
INC="$(sh ./mkinc.sh)"
sh ./test.sh
rm -rf dist; mkdir dist
"$JCMP" -target arm64 -I "$INC" simucli/simucli.jex -o dist/simucli
"$JCMP" -target x64 -I "$INC" simucli/simucli.jex -o dist/simucli-linux-x86_64
"$JCMP" -target win64 -I "$INC" simucli/simucli.jex -o dist/simucli-windows-x86_64.exe
# the window app for Windows (simugui/simucli_gui_one.part: simucli runs as a thread, the window shows its text; no console window)
GUI=simugui sh simugui/build-one.sh "$JCMP" >/dev/null 2>&1 && mv simucli_one.exe dist/simucli_wingui.exe && rm -f _one.jex || { echo "release: the window app does not build"; exit 1; }
V=$(cat VERSION)
case "$(uname -m)" in
    aarch64|arm64)
        [ "$(dist/simucli --version)" = "simucli $V" ] || { echo "release: the ARM64 version says another number"; exit 1; }
        [ "$(dist/simucli run dist/simucli-windows-x86_64.exe --version 2>&1)" = "simucli $V" ] || { echo "release: the Windows version does not run on simucli"; exit 1; }
        ;;
esac
if command -v qemu-x86_64 >/dev/null 2>&1; then
    [ "$(qemu-x86_64 dist/simucli-linux-x86_64 --version)" = "simucli $V" ] || { echo "release: the x86-64 version does not run (qemu)"; exit 1; }
else echo "release: the x86-64 version was not run (no qemu-x86_64)"; fi
( cd dist && sha256sum simucli simucli-linux-x86_64 simucli-windows-x86_64.exe simucli_wingui.exe > SHA256SUMS && ls -l )
