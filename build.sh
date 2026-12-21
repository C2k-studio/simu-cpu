#!/bin/sh
# builds simucli into _out/simucli (needs jexcmp 1.2.41.11 or newer: https://github.com/C2k-studio/Jexcmp ; JCMP=path chooses the compiler)
set -eu
export J2K_PATH="${J2K_PATH:-$HOME/Jcmp-libs/libs}"        # the library menu (jex lib install menu)
cd "$(dirname "$0")"
mkdir -p _out
# the parts are separate folders: simu-arm64 (the engine of ARM64, it stands alone), simu-x86 (the x86-64 core and the PC), siwin-x86 (the Windows layer), simucli (the terminal)
"${JCMP:-jexcmp}" -I "$(sh ./mkinc.sh)" simucli/simucli.jex -o _out/simucli
echo "built _out/simucli"
