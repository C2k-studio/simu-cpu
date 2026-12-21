#!/bin/sh
# build-all.sh: simucli for every Linux machine, with ONE compiler (it makes programs for the other machines with -target): dist/simucli (ARM64),
# dist/simucli-linux-arm32, dist/simucli-linux-x86_64, each checked by running `version` (ARM64 and ARM32 under qemu-user when this machine is not
# that machine), and one SHA256SUMS. JCMP=path chooses the compiler. The Windows file (simucli-win10_11.exe, -target win64) is built but not run here.
set -eu
cd "$(dirname "$0")"
JCMP="${JCMP:-jexcmp}"
V="$(cat VERSION)"
rm -rf dist; mkdir dist
for t in arm64:simucli:aarch64 arm32:simucli-linux-arm32:arm x64:simucli-linux-x86_64:x86_64 win64:simucli-win10_11.exe:windows; do
    tgt="${t%%:*}"; rest="${t#*:}"; name="${rest%%:*}"; q="${rest#*:}"
    "$JCMP" -target "$tgt" -I "$(sh ./mkinc.sh)" simucli/simucli.jex -o "dist/$name" >/dev/null 2>&1 || { echo "build-all: $name did not build"; exit 1; }
    if [ "$q" = windows ]; then echo "build-all: $name built (run on Windows by hand)"; continue; fi
    if [ "$(uname -m)" = "$q" ]; then r=""; elif command -v "qemu-$q" >/dev/null 2>&1; then r="qemu-$q"; else r=skip; fi
    if [ "$r" = skip ]; then echo "build-all: $name built, NOT checked (no qemu-$q)"; continue; fi
    [ "$($r "dist/$name" version)" = "simucli $V" ] || { echo "build-all: $name prints a wrong version"; exit 1; }
    echo "build-all: $name ok"
done
( cd dist && sha256sum simucli simucli-linux-arm32 simucli-linux-x86_64 simucli-win10_11.exe > SHA256SUMS && ls -l )
