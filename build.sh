#!/bin/sh
# builds simu86 into _out/simu86 (needs jexcmp 1.2.41.11 or newer: https://github.com/C2k-studio/Jexcmp ; JCMP=path chooses the compiler)
set -eu
cd "$(dirname "$0")"
mkdir -p _out
# the engine is the folder simu/ (it stands alone: it can be copied into another project); SIMU=folder for another copy
SIMU="${SIMU:-simu}"
"${JCMP:-jexcmp}" -I "$SIMU" simu86.jex -o _out/simu86
echo "built _out/simu86"
