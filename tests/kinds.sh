#!/bin/sh
# tests/kinds.sh [SIMUCLI]: the standard command layer (R1): the same commands on every kind of program, compared with tests/golden/kinds_*.txt
#   kinds: ARM64 (the demo), a PC boot sector, a PC boot CD; x86-64 Linux and Windows when the x86 kit is there (KIT=folder, default $HOME/Jcmp/_out/x86kit)
#   KINDS_UPDATE=1 writes the golden files (only after a look: a change of a word is a change of the standard)
S=${1:-_out/simucli}
KIT=${KIT:-$HOME/Jcmp/_out/x86kit}
mkdir -p _out/kinds
fail=0
clean() { sed 's/[0-9][0-9]* ms\]/N ms]/; s/pid [0-9]*/pid N/' ; }
one() {   # name, the commands (with \n)
    name="$1"; cmds="$2"
    printf "$cmds" | env -i HOME=/tmp PATH=/usr/bin:/bin timeout 120 "$S" 2>&1 | clean > _out/kinds/$name.txt
    if [ "${KINDS_UPDATE:-0}" = 1 ]; then cp _out/kinds/$name.txt tests/golden/kinds_$name.txt; echo "written  $name"; return; fi
    if [ ! -f tests/golden/kinds_$name.txt ]; then echo "NO GOLDEN $name"; fail=1; return; fi
    if cmp -s _out/kinds/$name.txt tests/golden/kinds_$name.txt; then echo "PASS  kinds: $name"; else echo "FAIL  kinds: $name (diff _out/kinds/$name.txt tests/golden/kinds_$name.txt)"; fail=1; fi
}
one arm64 '/demo\n/info\n/step 2\n/regs\n/mem 0x40000000 16\n/map\n/break 0x40000b70\n/break\n/run\n/reset\n/break off\n/run\n/stats\n/exit\n'
if [ -f _out/all/boot1.bin ]; then
    one pc_boot '/load _out/all/boot1.bin\n/info\n/regs\n/step 2\n/map\n/break 0x7c05\n/run\n/break off\n/reset\n/run\n/stats\n/exit\n'
fi
if [ -f _out/all/iso1.iso ]; then
    one pc_cd '/load _out/all/iso1.iso\n/info\n/regs\n/run\n/exit\n'
fi
if [ -f "$KIT/linux/t114_struct_ctor" ]; then
    one x86_linux "/load $KIT/linux/t114_struct_ctor\n/info\n/step 2\n/regs\n/mem 0x401000 16\n/map\n/break 0x42a5b0\n/run\n/reset\n/break off\n/run\n/stats\n/exit\n" 
fi
if [ -f "$KIT/win/t114_struct_ctor.exe" ]; then
    one windows "/load $KIT/win/t114_struct_ctor.exe\n/info\n/step 2\n/regs\n/run\n/exit\n"
fi
exit $fail
