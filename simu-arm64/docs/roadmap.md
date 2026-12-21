# The plan of simu (the engine)
| step | what | state |
|---|---|---|
| 1 | one file with an interface (`struct Simu`), ARM64 programs and the empty `virt` machine | done (0.1.0) |
| 2 | an instruction as text (a disassembler) for the tools around it | next |
| 3 | all vector instructions that compilers use | |
| 4 | speed: decode a block once, then translate it to the machine code of the host (as QEMU does) | |
| 5 | several machines at once (the state in a value, not in globals) | |
| 6 | x86-64 (also the test bed of the x86-64 back end of Jex) | |
| 7 | a CPU from a description file (simulator and assembler) | |
| 8 | the devices of a PC | later |
