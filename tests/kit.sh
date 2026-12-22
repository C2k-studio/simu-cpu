#!/bin/sh
# tests/kit.sh [linux|windows|both] -- runs EVERY program of the x86 test kit through simucli, one at a time (60 s each at most), and writes _out/kit-DATE.txt:
#   PASS name | DIFF name (what differs: "no message" or the first line of stderr) | TIMEOUT name | ERROR name (first line of the message)
# A program is PASS when its output equals KIT/expect/NAME.out; DIFF when it ran and the output differs (with the first line of stderr, if there is one);
# ERROR when simucli printed no output but a message on stderr (it did not run the program); TIMEOUT when it did not end in 60 s.
# Totals at the end, per system, per class: PASS / DIFF (no message) / DIFF (message) / TIMEOUT / ERROR.
# tests/golden/kit-baseline.txt lists "linux NAME" / "windows NAME" that passed on the day of the baseline: the run exits 1 when one of them does not pass now.
# KIT_BASELINE=file chooses another baseline file (tests/kit_test.sh uses it). A baseline only grows: write a new one with   KIT_WRITE_BASELINE=1 sh tests/kit.sh  (it keeps the old lines and adds the programs that pass).
#   S=path of simucli (default _out/simucli)   KIT=folder of the kit (default $HOME/x86kit, else $HOME/Jcmp/_out/x86kit)   KIT_TIMEOUT=seconds per program (default 60)
#   Programs run in a scratch folder that has test -> the test folder of the compiler (TESTDIR, default $HOME/Jcmp/test), a LICENSE and an empty _test_out, as in the repository where the
#   native run was made (the programs open test/... files and write to _test_out/): without it 4 programs fail only because of the folder.
cd "$(dirname "$0")/.." || exit 1
S=${S:-_out/simucli}; KIT=${KIT:-$HOME/x86kit}; [ -d "$KIT/linux" ] || KIT=$HOME/Jcmp/_out/x86kit
TO=${KIT_TIMEOUT:-60}; TESTDIR=${TESTDIR:-$HOME/Jcmp/test}
WHAT=${1:-both}
mkdir -p _out
OUT=_out/kit-$(date +%Y-%m-%d)-$WHAT.txt
: > "$OUT"
TMPD=$(mktemp -d "${TMPDIR:-/tmp}/kit.XXXXXX") || exit 1
trap 'rm -rf "$TMPD"' EXIT
PROJ=$TMPD/proj; mkdir -p "$PROJ/_test_out"
[ -d "$TESTDIR" ] && ln -s "$TESTDIR" "$PROJ/test"
[ -f "$(dirname "$TESTDIR")/LICENSE" ] && cp "$(dirname "$TESTDIR")/LICENSE" "$PROJ/LICENSE"
S=$(cd "$(dirname "$S")" && pwd)/$(basename "$S")
run_one() { # system name -> prints one line, appends to $TMPD/$1.res
    sys=$1; p=$2
    if [ "$sys" = linux ]; then ( cd "$PROJ" && timeout "$TO" "$S" run "$KIT/linux/$p" < /dev/null > "$TMPD/o" 2> "$TMPD/e" ); rc=$?
    else ( cd "$PROJ" && timeout "$TO" "$S" run "$KIT/win/$p.exe" < /dev/null > "$TMPD/o" 2> "$TMPD/e" ); rc=$?; fi
    msg=$(awk 'NF{print; exit}' "$TMPD/e" | cut -c1-160)
    if [ $rc -eq 124 ]; then echo "TIMEOUT $p"; echo timeout >> "$TMPD/$sys.res"
    elif cmp -s "$TMPD/o" "$KIT/expect/$p.out"; then echo "PASS $p"; echo pass >> "$TMPD/$sys.res"; echo "$sys $p" >> "$TMPD/$sys.pass"
    elif [ ! -s "$TMPD/o" ] && [ -n "$msg" ]; then echo "ERROR $p ($msg)"; echo error >> "$TMPD/$sys.res"
    elif [ -n "$msg" ]; then echo "DIFF $p ($msg)"; echo diffmsg >> "$TMPD/$sys.res"
    else echo "DIFF $p (no message)"; echo diff >> "$TMPD/$sys.res"; fi
}
for sys in linux windows; do
    case "$WHAT" in both|$sys) ;; *) continue;; esac
    dir=$sys; [ $sys = windows ] && dir=win
    : > "$TMPD/$sys.res"; : > "$TMPD/$sys.pass"
    echo "== $sys: $(wc -l < "$KIT/$dir/list.txt") programs ($(date))" | tee -a "$OUT"
    for p in $(cat "$KIT/$dir/list.txt"); do run_one $sys "$p" | tee -a "$OUT"; done
    t=$(wc -l < "$TMPD/$sys.res")
    cnt() { awk -v k="$1" '$0==k{n++} END{print n+0}' "$TMPD/$sys.res"; }
    echo "totals $sys: $t programs: PASS $(cnt pass), DIFF (no message) $(cnt diff), DIFF (message) $(cnt diffmsg), TIMEOUT $(cnt timeout), ERROR $(cnt error)" | tee -a "$OUT"
done
cat "$TMPD"/*.pass > "$TMPD/all.pass" 2>/dev/null
B=${KIT_BASELINE:-tests/golden/kit-baseline.txt}
if [ -f "$B" ]; then
    miss=$(sort "$B" | comm -23 - "$(sort "$TMPD/all.pass" > "$TMPD/s.pass"; echo "$TMPD/s.pass")" | while read -r sy nm; do
        case "$WHAT" in both|$sy) echo "$sy $nm";; esac; done)
    if [ -n "$miss" ]; then echo "REGRESSION: in the baseline but not passing now:" | tee -a "$OUT"; echo "$miss" | tee -a "$OUT"; REG=1; fi
fi
if [ "${KIT_WRITE_BASELINE:-0}" = 1 ]; then
    { [ -f "$B" ] && cat "$B"; cat "$TMPD/all.pass"; } | sort -u > "$TMPD/b.new"; cp "$TMPD/b.new" "$B"; echo "baseline: $(wc -l < "$B") programs" | tee -a "$OUT"
fi
echo "written: $OUT"
[ -z "${REG:-}" ]
