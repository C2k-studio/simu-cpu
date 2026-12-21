# simu-x86 — the x86-64 core and the PC

* `simu-x86.j`: the x86-64 core. It runs static Linux programs one instruction at a time: integer, SSE and SSE2 (float and vectors), the Linux system calls, paging with a TLB (`x86_xlate`: R/W, user / supervisor, no-execute), `#PF`. Not yet: AVX, x87.
* `simu-pc.j`: the PC. A 16/32 bit core (real and protected mode) and the long mode of `simu-x86.j`; the BIOS inside the program (INT 10h, 13h, 15h, 16h, 1Ah; a vector table whose entries point into the BIOS), PIC, PIT, A20, keyboard controller, serial port, VGA text, the ATA / CD disk (boot sector and El Torito), GDT / IDT / TSS, rings, `syscall`, `cpuid`, MSRs.
* `docs/pc-boot.md`: the stages P1-P9 and what each does not do yet.
State: the Alpine CD reaches the boot loader (ISOLINUX `boot:`); the Linux kernel does not start yet. Tests: `tests/mk_boot1.py` to `mk_boot6.py`, `tests/mk_iso1.py` (run by `test_x86.sh`).
It is used through `simucli` (`simucli pc IMAGE`, `simucli run PROGRAM`). Debug switches: `SIMUCLI_PCTRACE=1`, `SIMUCLI_PCWATCH=ADDRESS` (they become `trace` and `watch`).
