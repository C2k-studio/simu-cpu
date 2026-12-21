#!/bin/sh
# build-one.sh COMPILER: simucli_one.exe = simucli (its main renamed simucli_main) + the window (simugui/simucli_gui_one.part), one program for Windows.
# Run in the root of the repository with the folder simugui as $GUI.
GUI=${GUI:-simugui}; CC=${1:-jexcmp}
{ echo '#import <stdlib>'; echo 'using stdlib;'; echo '#import <cpu>'; echo 'using cpu::thread;'; sed 's/^i64 main()/i64 simucli_main()/' simucli/simucli.jex; echo '#allow syscall'; cat $GUI/simucli_gui_one.part; } > _one.jex
$CC -target win64 -I "$(sh ./mkinc.sh)" _one.jex -o simucli_one.exe
