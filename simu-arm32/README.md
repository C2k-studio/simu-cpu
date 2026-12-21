# simu-arm32 — the ARM32 core (NOT BUILT)

Nothing is written yet. ARM32 programs of Jex run today on a phone that can run 32 bit ARM code, not in simucli. Plan: an A32 core (integer, VFP, the conditional execution, Thumb later) with the same machine interface as `simu-arm64`,
the Linux user mode first, then the board `virt-arm32` (`machine/virt-arm32.machine`). Why it matters: the tests of the compiler for ARM32 then need no real machine.
