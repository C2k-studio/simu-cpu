# Changelog

## Unreleased
* **Added: `machine list`, `machine info NAME`, `machine use NAME`** (`simucli/machine.j`, step 1.7 first part): the prompt (`/machine ...`) and the command line (`simucli machine ...`) read the profiles `machine/*.machine` (format: `machine/README.md`). `list` shows the name, the state (works / partial / planned) and what it is, with `*` on the one chosen; `info` writes the whole profile by sections; `use` chooses one: the setting `machine` is stored, and for a profile of the kind `arm64` the settings `target` (virt) and `ram` are made from it, for a `pc` the board is `pc`; a **planned** profile says that it is not built yet and changes nothing. The folder `machine/` is found next to the program, one folder above it (a clone), in `./machine`, in the folder of the settings, or by `SIMUCLI_MACHINES=FOLDER`. New setting `machine` (default `none`).
* **Added: `simu-core/host.j`, the Host** (step S0 of docs: the engine is separate from the front end): `host_name`, `host_env`, `host_prefix()`, `host_option(NAME)`. The engine files `simu-x86/x86.j`, `simu-x86/pc.j`, `siwin-x86/win.j`, `siwin-x86/win_th.j` no longer contain the name of the front end: their messages are written as `host_prefix() << ...` (before: the literal "simucli: " in 49 places, "simucli pc: " in 4) and their options are read with `host_option("NAME")` (before: `Env::get("SIMUCLI_NAME")` in 9 places: `PCTRACE`, `PCWATCH`, `KEYS`, `SCREENSHOT`). `simucli/simucli.jex` sets `host_name = "simucli"` and `host_env = "SIMUCLI_"` at the start of `main`, so the messages and the variables are the same as before (tested: the PC images, the messages of an error, `SIMUCLI_PCTRACE`). A front end of another name (simugui, a test) gives its own.
* **Changed: `mkinc.sh` links `simu-core/*.j` too.**
* Not yet in the Host: the console (`jout` and the standard input are still used by the engine), the keys, the files, the clock, the signals; the engine `simu-arm64/simu.j` (its own copy of the texts and 8 reads of the standard input) is not changed yet.
* **Changed: the repository is split into folders, one for each part, with a README each (nothing is merged into one `simu`)**: `simu-arm64/` (the ARM64 engine, `simu.j`; stands alone; its own tests, examples, licence and changelog), `simu-x86/` (`x86.j` the x86-64 core, `pc.j` the PC, `docs/pc-boot.md`), `siwin-x86/` (`win.j`, `win_th.j`, `win_font.j`: the Windows layer), `simucli/` (`simucli.jex`, `s86_line.j`, `s86_dis.j`, `s86_px.j`, and the old README), `simugui/` (the window front end: `gui0.jex`, `build-one.sh`, `simucli_gui_one.part`), `simu-arm32/` (a README only: **there is no ARM32 core yet**), `machine/` (the machine profiles). The root README is now the overview of the parts and their state. Moved with `git mv` (the history follows).
* **Added: `mkinc.sh`**: the compiler takes one `-I` folder, so the script links the sources of the folders into `_out/inc` and prints the path; `build.sh`, `release.sh`, `build-all.sh` and `simugui/build-one.sh` use it. (A later compiler takes several `-I` folders.)
* **Added: `machine/`**: `README.md` (the format of a machine profile) and the profiles `virt-arm64` (works), `virt-arm32` (planned: no ARM32 core), `pc-x86` (works to the boot loader of a CD), `pc-x86-uefi` (planned). Nothing reads them yet (step 1.7 of the plan).
* **Fixed (texts): the README and the title said "ARM32"**: there is no ARM32 core; now it says "ARM64 and x86-64; ARM32 is planned".
* **Changed: `tests/all.sh`** sorts the lists before `comm` (the output of `comm` was wrong with an unsorted list) and does not compare the graphics programs `t24x` of the kit (a clock or a random number in the picture: the output changes from run to run).
* **Added: `tests/all.sh [SIMUCLI]`**, the safety net of the restructure (plan R0). It runs: `test.sh` (the engine tests), `test_x86.sh` (the x86 and PC tests), the seven PC images (boot sectors 1-6 and the CD test: each must print its exact text), the programs of the x86 test kit through simucli (`KIT=folder`, default `$HOME/Jcmp/_out/x86kit`; every 7th program, `FULL=1` for all): Linux programs on the x86-64 user mode core, Windows programs on the Windows layer, each compared with its expected output; and the speed of each core (the time for 20,000,000 instructions). `JCMP=compiler` chooses the compiler.
* **Added: `tests/golden/kit_linux.pass` and `tests/golden/kit_win.pass`**: the programs of the kit that passed on 2026-12-21 (52 and 52 of the sample); a later run fails if one of them does not pass any more. **`tests/golden/speed.txt`**: the baseline of the speed: x86-64 core 14.7 million instructions a second, ARM64 core 23.4 million, PC core 6.1 million.
* **Found (not fixed): 6 of the 58 sampled Linux programs of the kit give another output on the x86-64 user mode core of simucli than on qemu** (the Windows sample: 0 different). The list is in `_out/all/kit_linux.pass` (the programs that pass); the 6 are to be looked at one by one.

## 0.6.15 (2026-12-21)
* **`simucli pc`: rings and page rights.** The CPU now has a privilege level (from CS): ring 3 code runs with the rights of a program. Pages have rights (read only with CR0.WP, user / supervisor, no-execute with EFER.NXE) and a failure is a page fault with the right error code; `ltr` and the TSS (the stack RSP0 and the IST stacks), an interrupt from ring 3 changes the stack, the DPL of an INT gate is checked, privileged instructions at ring 3 give #GP, `swapgs` and the GS base work, and 32-bit (2 level, 4 MiB) paging is there. An instruction that faults is undone (registers and flags) and runs again after the handler. New test: tests/mk_boot6.py.
* **`simucli pc` boots a CD (El Torito, no emulation).** The BIOS reads the boot catalog of an ISO 9660 image and loads the boot image at 0000:7C00; INT 13h reads 2048 byte sectors (AH=42h, 48h, 4Bh), the A20 line (port 92h and the keyboard controller), INT 15h AH=87h (copy above 1 MiB), a real vector table (every vector points to F000:10nn, so a guest can chain to the BIOS), the BIOS data area, the timer tick counter, a key buffer (a pipe or a file on the standard input; Enter and Escape have scan codes). The core has the 16/32 bit instructions that a boot loader uses (push/pop of segment registers, cmps/scas, setcc/cmovcc, imul, bt, bsf, shld, cmpxchg, xadd, bswap, lss/lfs/lgs, leave, rcl/rcr ...). **The Alpine Linux CD (alpine-virt 3.25) boots up to the prompt of its boot loader (ISOLINUX 6.04, `boot:`); the Linux kernel does not start yet.** `SIMUCLI_PCTRACE=1` prints each instruction with the registers, `SIMUCLI_PCWATCH=ADDR` each write to an address (hex). New test: tests/mk_iso1.py.

## 0.6.14 (2026-12-21)
* **Added: `simucli pc BOOTSECTOR|DISK.img [LIMIT]`, the first steps of a PC (docs: simu/docs/pc-boot.md, stages P1 to P3).** A 16-bit real-mode core runs a boot sector at 0000:7C00: the integer instructions, shifts, mul / div, string instructions with rep, `pushf`/`popf`, far call/return, `0F` jumps and movzx/movsx, real interrupts (IVT, `iret`, `cli`/`sti`, `hlt`), the PIC (IRQ0) and the PIT timer, port I/O (the serial port 3F8h prints), and the text screen at B8000h (shown when the program ends). The BIOS is native: INT 10h text, 13h disk (CHS and LBA, from the image file), 15h memory map (E820), 16h keyboard, 1Ah time. Then protected mode (GDT, 32-bit code with SIB, IDT gates, `iretd`) and long mode with 4 level paging (`#PF`, 64-bit gates, `iretq`, `wrmsr`, `syscall` / `sysretq`, `cpuid`). `SIMUCLI_PCTRACE=1` prints the address of each instruction. Not yet: ISO boot and a Linux guest (stages P6 and P7).
* New tests: tests/mk_boot1.py to mk_boot5.py in test_x86.sh.

## 0.6.13 (2026-12-20)
* **Ctrl-C stops a run** (owner: "when it hangs, Ctrl-C to stop"): the terminal keeps the signal on while a program runs; `/run` and `simucli run` stop at the next check (every 1024 instructions) with `[stopped with Ctrl-C]` (exit code 130 on the command line) and simucli stays; a kernel that waits for a key ends with the code 130. Before, the key reached the machine as a letter and nothing stopped.
* **The window of a Windows program is shown (owner: "use the popup of cmf" and "show pictures").** Inside the terminal of cmf (`CMF` is set, stdin is a terminal) the virtual window opens the screen window of the app (`7777;gfx;open`), draws the text of `TextOutW` with an 8 x 16 font and the pictures of `SetDIBitsToDevice` (24 or 32 bits, bottom-up or top-down) into it, and takes the keys of the person (letters, Enter, Backspace, Up / Down, Esc or Ctrl-C to end). Elsewhere nothing is shown, but `SIMUCLI_SCREENSHOT=FILE` writes the window as a PPM file when the program ends. `tests/popup_app.py` plays the app in a pseudo terminal (slow: about 2 minutes); `tests/win_image.jex` is checked by `test.sh`.
* **Fixed: the machine looked hung on a terminal**: what a kernel had printed stayed in the buffer while it waited for a key; it is flushed first now.

## 0.6.12 (2026-12-20)
* **Added: `simucli_wingui.exe` again** (it was left out of 0.6.10 and 0.6.11 by mistake; four files now): the window app for Windows is built by `release.sh` from the friend's source, now kept in `gui/` (`simucli_gui_one.part`, `build-one.sh`). It is built with the compiler of the day; **not tried on a real Windows**.
* **Added to the Windows layer (owner: "run it on simucli"): threads, pipes, a virtual window.** `CreateThread` (threads take turns: one gives the machine away when it waits on an empty pipe, `Sleep`, a poll of the messages, `SwitchToThread`, `WaitForSingleObject`; a deadlock is told and stops with 124), `CreatePipe` with `ReadFile` / `WriteFile` on it, `SetHandleInformation`, `GetExitCodeProcess`, and USER32 / GDI32 (`CreateWindowExW`, `PeekMessageW`, `TextOutW`, `IsWindow`, ... answered by a virtual window; the keys come from the variable `SIMUCLI_KEYS`, `\n` is Enter). `simucli run simucli_wingui.exe` now shows the window app answering `version`. Still missing: `CreateProcessW`, sockets.

## 0.6.11 (2026-12-20)
* **Added (owner, 2026-12-20): the cache of builds and `/fload`.** A `.jex` that was built once is kept in `~/.config/simucli/cache/` (key = hash of the source, the `.j` files beside it and the compiler version): the next `/load` of the same source starts at once. `/recent` lists the last 20 loads, `/fload [N|NAME]` loads one again, `/save NAME` names the loaded program and typing `NAME` alone at the prompt loads it, `distro NAME` and `load NAME` bring in a saved name too; `/cache` counts and `/cache clear` empties, `/set cache off` builds every time.

## 0.6.10 (2026-12-20)
* **Three versions of the program** (owner, 2026-12-20: "simu in all three versions"): `simucli` (Linux ARM64), `simucli-linux-x86_64` and `simucli-windows-x86_64.exe`. `release.sh` builds the three from any machine (the compiler writes the programs of the other machines), runs the ARM64 one, the x86-64 one under qemu-x86_64 (`--version` and a program: fib(27) = 196418) and the Windows one on simucli itself (the Windows layer: it ran `--version` and a program). Not tried on a real Windows.
* **The guest has 2 GiB of address space** (it was 1 GiB: a program image had to be below 512 MB): the compiler built for Windows (an image of 542 MB) loads and says its version.
* **Added: `GetModuleFileNameW`** (the path of the program, for a program that looks for its files next to itself).

## 0.6.9 (2026-12-20)
* **Windows layer, measured (owner, 2026-12-20: "finish Windows and Linux first"):** the 353 programs of the compiler built with `-target win64` and run here: **311 give the right output** (310 before `BCryptGenRandom`), 41 do not. The 7 programs of `test/win_list.txt` all pass (5 before).
* **Added functions:** `GetFileInformationByHandle`, `GetFileInformationByHandleEx` (the entries of a folder, FileIdBothDirectoryInfo), `SwitchToThread`, `VirtualProtect`, `GetCurrentProcessId`, `GetCurrentDirectoryW`, `SetCurrentDirectoryW`, `BCryptGenRandom` (bcrypt.dll), and the console questions answer "not a console".
* **Fixed:** `GetLastError` after a failed open or folder call told an old number; it says now 183 (it is there), 145 (folder not empty), 3 (no path), 5 (refused), 80 (the file is there), 2 (not found).
* **Still missing, by the number of programs:** `CreateThread` 9, sockets (`WSAStartup` ...) 7, `CreatePipe` 5, `CreateProcessW` 2, the instruction `66 0F 38 02` 1, and about 14 programs whose output differs without a message (to be looked at).

## 0.6.8 (2026-12-20)
* **Faster (owner, 2026-12-20: "upgrade speed and capability, always"):** a read or a write of 4 or 8 bytes of the memory of the machine is one load or store (the host is little endian like x86), and the fetch of an instruction byte reads the memory directly. `fib(27)` built for x86-64 (21,762,268 instructions): 1.69 s -> 1.47 s, about 13% (measured side by side on the phone; the output is the same). The profile that found it was made with our own `prof` (x86_step 41%, x86_fetch8 17%, x86_modrm 15%): the next step is a cache of decoded instructions.
* **Added x86-64 instructions:** `roundsd` and `roundss` (SSE4.1, the four modes, ties to even, the zero keeps its sign), `pmulld`, `pmovsxbw`, `pmovzxbw` (66 0F 38), `popcnt` (F3 0F B8) and `rdtsc` (the clock of the host in nanoseconds). The programs that the compiler builds for x86-64 use them for floor, ceil, rounding and counting bits.
* **Added system calls of the Linux layer:** `mkdir` (83), `mkdirat` (258), `rmdir` (84), `unlink` (87), `unlinkat` (263), `rename` (82), `renameat` (264) and `sched_yield` (24).
* **Result (measured, tools/x64_simucli.sh of Jcmp, 353 x86-64 programs):** the programs whose output is the same as on ARM64: **290 -> 321**; no program that was right before is wrong now (the 32 that differ are a subset of the 63 that differed). Still missing: threads (`clone`), sockets, `kill`, more of `0F 38` and `0F 3A`.

## 0.6.7 (2026-12-15)
* **Added: `/menu`** at the prompt: a palette of the commands (type to find: the letters in order, the best first; Enter). A command that needs nothing more runs at once, the others say how to type them. Uses the library `menu` (CLI-STANDARD section 12). The build needs it: `jex lib install menu`.

## 0.6.6 (2026-12-14)
* **Changed: Enter on a row of the command list runs it at once** (`/pw` + Enter runs `/pwd`), as the list of Claude Code does. A command that takes a value (`/ram`, `/video` ...) still opens the list of its values first. Before, Enter only typed the command and a second Enter ran it.

## 0.6.5 (2026-12-13)
The friend's work, reviewed and merged by the assistant.
* **Added: `/step` on an x86-64 program shows the instruction as text** (`0x401000  48 89 e5   mov rbp, rsp`), not only its bytes (new part `s86_dis.j`: the integer set that jexcmp writes, shifts, mul / div, jumps, calls, setcc / cmov, movzx / movsx, the string operations and the common SSE / SSE2 moves and arithmetic; an unknown opcode says "(not disassembled)"). Checked against objdump on 129 different instructions of a real program: 0 different.
* **Added: `/set` alone is a guided mode** of 10 steps (cpu, model, os, board, ram, disk, boot, graphics, audio, net), each a picker filtered by the earlier answers, saved at once, Esc stops, a summary at the end; `/set cpu` jumps to one step. **`/video fps`** (the frame rate lock): a picker 24 30 60 90 120 and your own value. **`/distro`** alone is a picker: terminal | graphics. Honest limits: the new settings are only stored for now (the engine does not use model / os / board / graphics / audio / net yet); RAM stays in MB (the core limit is 1024); `/distro` graphics has no popup yet.
* **Changed: the window app (`simucli_wingui.exe`)** follows the prompt rules: a picker in the window is a numbered list answered by a line (arrows in the window come with the window panels).

## 0.6.4 (2026-12-13)
Everything in this version is the friend's work (reviewed and merged by the assistant).
* **Added: the prompt follows the CLI standard** (section 9): `/NAME` alone on a terminal opens a **picker** (arrows or j / k, Enter, Esc leaves, a letter jumps; `*` marks the present value; one line of meaning for each value); without a terminal the choices are told in one line and the exit code is 2; `simucli -c "/target arm64"` works.
* **Added: first run, one root folder, safe uninstall.** On a terminal the first run asks the tone (dark / light / mono / contrast), shows the notice (type `accept`) and asks the folder; nothing is saved before the last answer. `simucli setup` asks again, `simucli home` shows the folder, `SIMUCLI_HOME=FOLDER`, `SIMUCLI_NOSETUP=1` for scripts. The folder is marked `.simucli-root`; a new program file finds it, so the settings, history and distros stay. `simucli uninstall [--yes]` removes only the files that simucli made there (it refuses a folder without the mark, a short path, `..` or the home folder; it never follows a link; it leaves other files and says so; it never removes the program itself).
* **Added: `simucli update`** (the person types it): asks `releases/latest` of this repository with **jurl** (curl only when jurl is missing), takes the file for this system and `SHA256SUMS`, checks the checksum, keeps the old program as `simucli.old` until the next start; a failure changes nothing. Once a week at most, on a terminal, one line says that a newer version is out; `/set update off` or `SIMUCLI_NOSETUP=1` turns it off. Tested on Linux x86-64; the rename of a running program on Windows and the ARM files are not tested.

## 0.6.3 (2026-12-13)
* **Added: `simucli_wingui.exe`**, the window app for Windows (the prompt in a window of its own, no console window; the source of the friend, `gui/simucli_gui_one.part`). It needs the compiler of Jexcmp after 1.2.49.1 (a PE that calls USER32 / GDI32 is a window program). Built, not run on Windows by the builder; the friend ran the same source on Windows 11.
* The files of 0.6.2 are built again with the new compiler (heap tables by a function: about 1.7 KB smaller programs).

## 0.6.2 (2026-12-13)
* **Added:** the prompt works on x86-64 and Windows programs: `/load`, `/step`, `/regs`, `/mem`, `/break`, `/run`, `/reset`, `/info` (new part `s86_px.j`, over the x86-64 core and siwin). Before, `/load` of a Windows or x86-64 file said "not a program (ELF)".

## 0.6.1 (2026-12-12)
* **Added: the file for Windows 10 / 11** (`simucli-win10_11.exe`, `-target win64`) in the release, next to ARM64, ARM32 and x86-64 Linux. Checked on Windows by the owner.

## 0.6.0 (2026-12-12)
* **Added: `distro`**: `distro list | add (folder, tar, busybox) | login | remove`, and `login DIR`: the shell of a Linux folder inside the simulator (the calls busybox needs: dup, poll, ids, time, fork, vfork, clone, execve, wait4, pipe, dup2).
* **Added: help in the shape of `gh`**: `simucli help CMD`, `simucli CMD --help`; **a wrong word is marked** (`^^^^`) and the nearest command, subcommand or flag is offered.
* **Added: a prompt like a command line**: menu of commands and values, `/target`, `/ram`, `/ext`; Tab completes file names, the history is kept, the cursor stands in its place (it was one column left); the reason when a load fails.
* **Added: Windows programs of Jexcmp run** (PE files, `info` shows PE / ARM64 EFI kernels; time, folders, files, arguments; `.c` and `.s` through the C compiler); on a Windows host the files open again.
* **Added: `run --root DIR`**, file calls of the x86 core on an x86-64 machine; `--ram MB --limit N --regs --stats --boot`.
* **Fixed:** the x86 core took `0x90` with REX.B (`xchg rax, r8`) for a nop (a variable in busybox `sh` crashed); `pinsrw`, `pextrw`; the arguments of a Windows program were freed too early.
* **Fixed:** in exshell the installer asks `ex` to install (a copy into the folder of the system asks for root).

## 0.5.1 (2026-12-10)
* **Fixed: `/load` of a source said nothing when the compiler was missing or the build failed.**
* **Added: Tab completes file names after `/load`, `/boot`, `/dir`; the history is kept (~/.config/simucli/history); Ctrl-W, Ctrl-K, Ctrl-L.**
* **Changed:** the repository is called `simu-cpu` (the project; a name that people can find, `simulator` is the name of thousands of projects); the program is still `simucli` and the engine folder is still `simu/`. The old addresses `github.com/C2k-studio/simu86`, `.../simucli` and `.../simulator` lead here.

## 0.5.0 (2026-12-09)
* **Added: `build-all.sh` and an ARM32 build.** One compiler makes `simucli` (ARM64), `simucli-linux-arm32` and `simucli-linux-x86_64` and checks each (`version`; ARM64 and ARM32 under qemu-user on an x86-64 PC). Seen: the ARM64 and the ARM32 builds boot the `pl011` and `gic` examples with the same output as the x86-64 build and as QEMU. `install.sh` picks `simucli-linux-arm32` on a 32-bit ARM Linux (not run on such a machine). Windows: `simucli-win10_11.exe` waits for the Windows target of the compiler.
* **Added: simucli installs and runs on Linux x86-64 (also WSL).** `install.sh` takes `x86_64` / `amd64` (the release file is `simucli-linux-x86_64`), `release.sh` names the file by the machine of the build, and `test.sh` runs whole (45 / 0) on x86-64: it builds `simucli` with the compiler of the machine (x86-64 compiler: x86-64 program). It still runs ARM64 programs, and x86-64 Linux and Windows programs, as before. A release has to be built once on each machine (the lines go to one `SHA256SUMS`).
* **Added (M2): GICv2 as QEMU `virt` has it** (one core, at 0x08000000 distributor and 0x08010000 cpu interface): enable, priority, mask, IAR / EOIR for the virtual timer (INTID 27); TYPER, IIDR and the id registers read as on QEMU. While the distributor is off, the timer interrupt goes straight to the core as before (the old programs are not changed). `examples/gic.jex` (a kernel with a vector table, `wfi`, the handler reads IAR) prints the same line on `qemu-system-aarch64 -M virt` and on simucli. Not yet: other interrupt sources, SGIs, several cores, the priority drop and the binary point rules, level/edge configuration.
* **Added (M1 of the machine plan): the PL011 serial port as QEMU `virt` has it:** the registers IBRD, FBRD, LCR_H, CR (0x300 after reset), IFLS (0x12), IMSC, RIS, MIS and the identification (PL011 r1p5, PrimeCell) keep or give their values; `examples/pl011.jex` prints them and the output is the same as on `qemu-system-aarch64 -M virt`. Not yet: the interrupt itself (needs the GIC, M2), the receive FIFO flags other than what exists.
* **Renamed: the tool is now `simucli`** (it will hold the x86 / x86-64 and the ARM64 / ARM32 machines in one tool). The command, the source file (`simucli.jex`), the messages, the help, the docs, the tests and `install.sh` use the new name. The GitHub repository keeps its name for now.
* **Compatible:** the command `simu86` still works for a few releases (`install.sh` makes a link; it prints one line that the name changed, then does the same); the settings of `~/.config/simu86/config` are still read when the new folder has none (they are saved under `~/.config/simucli` at the next `/set`).

## 0.4.1 (2026-12-08)
* **Added: `/set NAME` with no value** shows a numbered list to choose from (`ram`: 64, 128, 256, 512, 1024 MB; `cpu`, `regs`, `base`, `color`, `report`): type a number, or a value of your own, or nothing to keep it. `/set NAME VALUE` works as before.
* **Added:** `examples/get.jex`: a program for the empty machine that reads the keyboard (`input` line of the `#target` block and `Console::get()` of the library `<os>` 0.2.0); the test sends keys to it.
## 0.4.0 (2026-12-07)
* **Added: the memory map:** `/map` at the prompt and `simu86 map` show where the RAM and each device of the empty machine are, with the registers of every device (serial port, exit device, disk, screen, touch and time, accelerator) and where the timer is (system registers).
* **Added: a Windows layer** (`simu/win.j`, its own part of the engine): `simu86 run PROG.exe` runs a 64-bit Windows program (a PE file with an image base below 512 MB, such as the programs of `tests/make_pe.py`) on the x86-64 core. The loader reads the import table and answers the calls to `kernel32.dll` itself: `ExitProcess`, `TerminateProcess`, `GetStdHandle`, `WriteFile`, `ReadFile`, `GetLastError`, `VirtualAlloc`, `VirtualFree`. A function that is not provided stops the program with a message that names it (exit code 127). `simu86 info PROG.exe` tells what it is. A small "wine" of our own, to test the Windows target of jexcmp before it can run on a real PC; relocation, DLLs and the rest of Windows are not done. Tests: a program made by `tests/make_pe.py`.
* **Tests:** `tests/t8_mixed.c` (copies, 128-bit multiply and divide, shifts, conditional moves, atomics) runs the same as in qemu at the five optimisation levels (45 runs in all).

## 0.3.0
* **Added:** the x86-64 core of the old tool `jx86` is in the engine now (`simu/x86.j`): `simu86 run | stats | trace PROG` run a static x86-64 Linux program (the file tells the CPU), `simu86 info FILE`, `simu86 cpus`. The integer instructions, the string instructions, SSE and SSE2 and the Linux system calls are the same as in jx86 0.7; the tests are the same too: 8 programs of C at 5 levels of optimisation give the same output and exit code as qemu-x86_64 (40 runs, `test_x86.sh`).
* **Added:** `trace` of an x86-64 program prints the address and the first bytes of each instruction (jx86 did not).
* **Changed:** `/set cpu x86-64` is accepted (the file decides the CPU anyway). The prompt (`/load`, `/step` ...) works with ARM64 programs; an x86-64 program is run from the command line.

## 0.2.3
* **Added:** `--help` ends with examples.
## 0.2.2
* **Fixed:** a kernel built for the RAM of the machine (`#target virt`) lost its own code after its first write far up in the RAM (a heap): "the instruction 0x0000000000000000 is not simulated".
* **Added:** a write just past the RAM says where the RAM ends.

## 0.2.1
* **Fixed:** moving the cursor in the typed line made the letters on its right disappear (also when Enter was pressed there).

## 0.2.0
* **Added:** the engine simu 0.2.0: the vector (NEON) instructions that compilers use, `rev16` / `rev32`, more system calls (files, folders, pipes, sockets), so many more programs run.
* **Added:** `install.sh` and releases in this repository.

## 0.1.2
* **Added:** `boot` (`/boot FILE`, `simu86 boot KERNEL.elf`); engine `Simu::force_board`.
* **Fixed:** a raw kernel (`#!library`) was run as a Linux program ("no memory", "msr daifclr is not simulated"): it now runs on the empty machine.

## 0.1.1
* **Added:** `/dir` (also `/ls`), `/cd` and `/pwd` at the prompt, so that a program can be found without leaving; the drive names of the shell (`~/ :/ f:/ 0:/ r:/`) work in them and in `/load`.

## 0.1.0
* **Added:** the first release: the prompt with `/` commands (load, run, step, regs, mem, break, stats, reset, info, demo, config, set, defaults), the same words as commands, settings; the engine `simu` 0.1.0 (ARM64 Linux programs with floating point, the empty `virt` machine, a report of the instructions in words, a fault told in words).
