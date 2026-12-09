#!/bin/sh
# release.sh [COMPILER]: test, build dist/simucli and write SHA256SUMS
set -eu
cd "$(dirname "$0")"
export JCMP=${1:-${JCMP:-jexcmp}}
sh ./test.sh
rm -rf dist; mkdir dist
cp _out/simucli dist/simucli
( cd dist && sha256sum simucli > SHA256SUMS && ls -l )
