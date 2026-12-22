#!/bin/sh
# CPUID / XGETBV flags: build tests/g_cpuid.c (clang, freestanding), run it in simucli, compare with tests/golden/g_cpuid.txt (written from the Intel SDM).
# Usage: sh tests/cpuid_test.sh [SIMUCLI]    (needs clang; says so and passes when it is missing)
cd "$(dirname "$0")/.." || exit 1
S=${1:-_out/simucli}
cc() { LD_LIBRARY_PATH=/data/data/com.termux/files/usr/lib clang "$@"; }
if ! cc --version >/dev/null 2>&1; then echo "cpuid_test: skipped (needs clang)"; exit 0; fi
T=$(mktemp -d "${TMPDIR:-$PWD/scratch}/cpuid.XXXXXX") || exit 1
cc --target=x86_64-linux-gnu -ffreestanding -fno-builtin -fno-stack-protector -fno-pic -mno-sse -nostdlib -static -fuse-ld=lld -O1 -Itests tests/g_cpuid.c -o "$T/p" || { echo "cpuid_test: FAILED (build)"; exit 1; }
"$S" run "$T/p" > "$T/out" 2>&1
if diff "$T/out" tests/golden/g_cpuid.txt; then echo "cpuid_test: PASS"; rm -rf "$T"; exit 0; fi
echo "cpuid_test: FAILED"; exit 1
