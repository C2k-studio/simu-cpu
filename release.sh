#!/bin/sh
# release.sh [COMPILER]: test, build dist/simucli and write SHA256SUMS
set -eu
cd "$(dirname "$0")"
export JCMP=${1:-${JCMP:-jexcmp}}
sh ./test.sh
rm -rf dist; mkdir dist
# the file name says the machine of the build: simucli (ARM64) or simucli-linux-x86_64 (a release is made once on each machine; the lines are added to one SHA256SUMS)
case "$(uname -m)" in x86_64|amd64) NAME=simucli-linux-x86_64 ;; *) NAME=simucli ;; esac
cp _out/simucli "dist/$NAME"
( cd dist && sha256sum "$NAME" > SHA256SUMS && ls -l )
