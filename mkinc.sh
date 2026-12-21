#!/bin/sh
# mkinc.sh: the parts of simu-cpu are separate folders (simu-arm64, simu-x86, siwin-x86, simucli); the compiler of today takes one -I folder, so this makes
# _out/inc with a link to each source file and prints its path:   jexcmp -I "$(sh mkinc.sh)" simucli/simucli.jex -o _out/simucli
cd "$(dirname "$0")"
rm -rf _out/inc; mkdir -p _out/inc
for f in simu-core/*.j simu-arm64/*.j simu-x86/*.j siwin-x86/*.j simucli/*.j; do ln -sf "$PWD/$f" "_out/inc/$(basename "$f")"; done
echo "$PWD/_out/inc"
