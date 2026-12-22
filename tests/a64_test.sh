#!/bin/sh
# ARM64 tests (also tests/a64_neon.c: the second part of NEON, 196 checks) built with clang (aarch64, freestanding) and run in simucli: tests/a64_vls.c (NEON structure loads / stores, self-checking, at -O0 and -O1: "PASS n/n")
# and tests/a64_tb.S (tbz / tbnz: exit code 11). Usage: sh tests/a64_test.sh [SIMUCLI]    (needs clang; says so and passes when it is missing)
cd "$(dirname "$0")/.." || exit 1
S=${1:-_out/simucli}
cc() { LD_LIBRARY_PATH=/data/data/com.termux/files/usr/lib clang "$@"; }
if ! cc --version >/dev/null 2>&1; then echo "a64_test: skipped (needs clang)"; exit 0; fi
T=$(mktemp -d "${TMPDIR:-$PWD/scratch}/a64.XXXXXX") || exit 1
bad=0
for t in a64_vls a64_neon a64_neon2 a64_fp a64_lse a64_crc a64_aes a64_sha a64_base a64_sys; do for o in -O0 -O1; do
  cc --target=aarch64-linux-gnu -march=armv8.4-a+crc+crypto+fp16+lse+rcpc -ffreestanding -fno-builtin -fno-stack-protector -nostdlib -static -fuse-ld=lld $o tests/$t.c -o "$T/v" || { echo "FAIL $t $o (build)"; bad=$((bad+1)); continue; }
  r=$("$S" run "$T/v" 2>&1 | tail -1)
  case "$r" in PASS*) echo "PASS  $t $o: $r";; *) echo "FAIL  $t $o: $r"; bad=$((bad+1));; esac
done; done
cc --target=aarch64-linux-gnu -nostdlib -static -fuse-ld=lld tests/a64_tb.S -o "$T/t" || { echo "FAIL a64_tb (build)"; bad=$((bad+1)); }
"$S" run "$T/t" >/dev/null 2>&1; rc=$?
if [ "$rc" = 11 ]; then echo "PASS  a64_tb: exit code 11"; else echo "FAIL  a64_tb: exit code $rc (want 11)"; bad=$((bad+1)); fi
rm -rf "$T"
if [ "$bad" = 0 ]; then echo "a64_test: PASS"; exit 0; fi
echo "a64_test: FAILED $bad"; exit 1
