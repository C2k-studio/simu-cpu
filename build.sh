#!/bin/sh
# builds simucli into _out/simucli (needs jexcmp 1.2.41.11 or newer: https://github.com/C2k-studio/Jexcmp ; JCMP=path chooses the compiler)
set -eu
export J2K_PATH="${J2K_PATH:-$HOME/Jcmp-libs/libs}"        # the library menu (jex lib install menu)
cd "$(dirname "$0")"
mkdir -p _out
# the engine is the folder simu/ (it stands alone: it can be copied into another project); SIMU=folder for another copy
SIMU="${SIMU:-simu}"
"${JCMP:-jexcmp}" -I "$SIMU" simucli.jex -o _out/simucli
echo "built _out/simucli"
