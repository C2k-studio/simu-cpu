#!/bin/sh
# tests/kit_test.sh -- the exit code of tests/kit.sh: 0 when every program of the baseline passes, 1 when one does not (and the line REGRESSION names it).
# It needs no simulator and no kit: a small fake kit of three programs and a fake "simucli" (a shell script that prints "ok" for the program a and the program c, "bad" for b).
# Expected (written by hand): kit a b c with expect "ok" for all three -> a and c PASS, b DIFF.
cd "$(dirname "$0")/.." || exit 1
T=$(mktemp -d "${TMPDIR:-/tmp}/kittest.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/kit/linux" "$T/kit/win" "$T/kit/expect"
printf 'a\nb\nc\n' > "$T/kit/linux/list.txt"; : > "$T/kit/win/list.txt"
for n in a b c; do : > "$T/kit/linux/$n"; echo ok > "$T/kit/expect/$n.out"; done
cat > "$T/fake" <<'EOS'
#!/bin/sh
case "$2" in */b) echo bad;; *) echo ok;; esac
EOS
chmod +x "$T/fake"
bad=0
t() { # name wanted-exit baseline-lines...
    name=$1; want=$2; shift 2
    : > "$T/base"; for l in "$@"; do echo "$l" >> "$T/base"; done
    S="$T/fake" KIT="$T/kit" TESTDIR="$T/none" KIT_BASELINE="$T/base" sh tests/kit.sh linux > "$T/out" 2>&1; got=$?
    if [ "$got" = "$want" ]; then echo "PASS  $name (exit $got)"; else echo "FAIL  $name: exit $got, wanted $want"; sed 's/^/      /' "$T/out" | tail -6; bad=1; fi
}
t "baseline a c (both pass): exit 0" 0 "linux a" "linux c"
t "baseline a b c (b does not pass): exit 1" 1 "linux a" "linux b" "linux c"
t "an empty baseline: exit 0" 0
t "a baseline line of the other system is not asked: exit 0" 0 "windows b" "linux a"
# the totals and the line REGRESSION
: > "$T/base"; echo "linux b" >> "$T/base"
S="$T/fake" KIT="$T/kit" TESTDIR="$T/none" KIT_BASELINE="$T/base" sh tests/kit.sh linux > "$T/out" 2>&1
if awk '/^totals linux: 3 programs: PASS 2, DIFF \(no message\) 1, DIFF \(message\) 0, TIMEOUT 0, ERROR 0/{f=1} END{exit !f}' "$T/out"; then echo "PASS  totals: 3 programs: PASS 2, DIFF 1"; else echo "FAIL  totals line"; bad=1; fi
if awk '/^REGRESSION/{r=1} /^linux b$/{b=1} END{exit !(r && b)}' "$T/out"; then echo "PASS  REGRESSION names linux b"; else echo "FAIL  REGRESSION line"; bad=1; fi
[ "$bad" = 0 ] && echo "kit_test: all PASS"
exit $bad
