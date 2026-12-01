#!/bin/sh
# release.sh [COMPILER]: test, build dist/simu86 and write SHA256SUMS
set -eu
cd "$(dirname "$0")"
export JCMP=${1:-${JCMP:-jexcmp}}
sh ./test.sh
rm -rf dist; mkdir dist
cp _out/simu86 dist/simu86
( cd dist && sha256sum simu86 > SHA256SUMS && ls -l )
