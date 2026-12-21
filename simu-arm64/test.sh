#!/bin/sh
# the tests of the engine (needs jexcmp: JCMP=path): the example host runs a guest, and the interface answers as documented
set -eu
cd "$(dirname "$0")"
JCMP="${JCMP:-jexcmp}"
D="$PWD"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
bad() { echo "simu test: $1"; [ -f "$T/o" ] && cat "$T/o"; exit 1; }
"$JCMP" -I "$D" examples/embed.jex -o "$T/embed" >/dev/null 2>"$T/o" || bad "the host does not build"
"$JCMP" -target arm64 examples/guest.jex -o "$T/guest" >/dev/null 2>"$T/o" || bad "the guest does not build"
"$T/embed" "$T/guest" > "$T/o" 2>&1 || bad "the host fails"
grep -q "an empty machine: true" "$T/o" && grep -q "after 100 instructions" "$T/o" && grep -q "guest says: 5050" "$T/o" && grep -q "ended: true, code 0" "$T/o" || bad "output of the example"
# the interface: errors as text, break points, registers, memory, a fault that stops the machine and not the host, names that do not clash
cat > "$T/t.jex" <<'JEX'
#import <stdlib>
#import "simu-arm64"
String pc;                       // the host may use any name: the engine's own names begin with sm_
fnv check(bool ok, String what) { if !ok { jout << "FAIL " << what << "\n"; Sys::exit(1); } }
fnv main() {
    String[] a = Env::args();
    Simu::init();
    check(Simu::load("/nowhere", a, 64).contains("cannot read"), "a missing file");
    check(!Simu::loaded() && !Simu::step() && Simu::run(0) == 0, "nothing loaded");
    check(Simu::load(a[1] + "", a, 64).len == 0, "load");
    i64 entry = Simu::pc();
    check(Simu::word(entry) >= 0, "the instruction at the entry");
    check(Simu::byte(entry) >= 0 && Simu::byte(12345) == 0 - 1, "memory");
    check(Simu::step() && Simu::count() == 1, "one step");
    Simu::add_break(entry);
    check(Simu::is_break(entry) && Simu::breaks() == 1, "break points");
    Simu::clear_breaks();
    Simu::set_reg(5, 77); check(Simu::reg(5) == 77, "registers");
    check(Simu::reload().len == 0 && Simu::count() == 0 && Simu::pc() == entry, "reload");
    Simu::run(0);
    check(Simu::ended() && Simu::exit_code() == 0 && !Simu::faulted(), "the end");
    check(Simu::load(a[2] + "", a, 64).len == 0, "load another");
    Simu::run(0);
    check(Simu::faulted() && Simu::exit_code() == 139, "a fault stops the machine only");
    pc = "the host goes on";
    jout << pc << "\n";
}
JEX
printf '#import <stdlib>\nfnv main() { int^ p = (int^)12345678; p[0] = 1; }\n' > "$T/fault.jex"
"$JCMP" -I "$D" "$T/t.jex" -o "$T/t" >/dev/null 2>"$T/o" || bad "the interface test does not build"
"$JCMP" -target arm64 "$T/fault.jex" -o "$T/fault" >/dev/null 2>"$T/o" || bad "fault program"
"$T/t" "$T/guest" "$T/fault" > "$T/o" 2>&1 || bad "interface"
grep -q "the host goes on" "$T/o" || bad "the host must go on after a fault"
# vector (NEON) and byte order instructions: the same answer as the real machine
"$JCMP" examples/vectors.jex -o "$T/vec" >/dev/null 2>"$T/o" || bad "the vector program does not build"
cat > "$T/h.jex" <<'JEX'
#import <stdlib>
#import "simu-arm64"
fnv main() { Simu::init(); String[] a = Env::args(); String w = Simu::load(a[1] + "", a, 64); if w.len > 0 { jout << w << "\n"; Sys::exit(2); } Simu::run(0); Sys::exit((int)Simu::exit_code()); }
JEX
"$JCMP" -I "$D" "$T/h.jex" -o "$T/h" >/dev/null 2>"$T/o" || bad "the runner does not build"
if [ "$(uname -m)" = aarch64 ]; then
    "$T/vec" > "$T/real" 2>&1; "$T/h" "$T/vec" > "$T/o" 2>&1 || bad "vector instructions"
    cmp -s "$T/o" "$T/real" || bad "vector results differ from the real machine: $(cat "$T/real")"
fi
echo "simu tests: ok"
