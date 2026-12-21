# simucli — the terminal front end of simu-cpu (a CPU simulator for ARM64 and x86-64; ARM32 is planned)

*Also known as simu86 and simucli (the old names of the project). Keywords: CPU simulator, emulator, ARM64 / AArch64, ARM32, x86-64, bare metal, kernel and OS development, command line, Termux, Android, Windows PE, Jex.*

> **Learn:** every lesson of the project is on one page, [the learn hub](https://github.com/C2k-studio/Jexcmp/blob/main/docs/LEARN_HUB.md) (one section for each part: the language, the machine and the kernel, the libraries, the tools and the app) · [ศูนย์สารบัญภาษาไทย](https://github.com/C2k-studio/Jexcmp/blob/main/docs/LEARN_HUB.th.md) · [the teaching map](https://github.com/C2k-studio/Jexcmp/blob/main/docs/learn/MAP.md)

**Run a program on a simulated CPU and look inside.** simucli is a command line tool and its engine [**simu**](simu/README.md): step one instruction, read the registers
and the memory, stop at an address, see in words what a program did, and boot a program on an **empty machine** with no operating system, which is
the start of writing your own OS. Written in [Jex](https://github.com/C2k-studio/Jexcmp). It runs on an ARM64 Linux system (a phone with Termux or cmf works) and on Linux x86-64 (also WSL).

| CPU | now | next |
|---|---|---|
| ARM64 | Linux programs (static) and the bare `virt` board: integer, scalar floating point, exceptions, timer, MMU, serial port, disk, screen | more of the vector instructions, a faster engine |
| x86-64 | Windows programs (a PE file; `kernel32` only, see below) and Linux programs (static): integer, SSE and SSE2 (floating point and vectors), a part of SSE4.1 (`roundsd`, `roundss`, `pmulld`, `pmovsxbw`, `pmovzxbw`), `popcnt`, `rdtsc`, the usual system calls (files, folders, `rename`, `unlink` ...): `simucli run`, `stats`, `trace`, `info` (the core came from the tool jx86) | a bare machine for an operating system, AVX, threads |

## Try it
```
simucli run prog-x86      # a static x86-64 Linux program (the file tells the CPU): run it
simucli stats prog-x86    # run it and say what kinds of instructions it did, and how fast
simucli trace prog-x86 20 # the address and the bytes of the first 20 instructions
simucli info FILE         # what a program file is, and whether simucli can run it
simucli map               # the memory map of the empty machine: RAM, the devices and their registers
simucli pc BOOT.img        # run a PC boot sector (real mode, BIOS in the simulator; the first steps of a PC)
simucli cpus              # what each CPU can do
simucli demo                     # a small machine is built, run and explained
simucli examples/hello.jex       # build and run a program for the empty machine
simucli stats my.jex             # run it and say what kinds of instructions it did
simucli                          # the prompt: type / to see the commands
```

## The prompt
```
simucli> /load examples/hello.jex
loaded examples/hello.jex: a bare ARM64 program on the empty machine (RAM 64 MB), starts at 0x400000b0
simucli> /step 3
0x400000b0  140000e6  jump
...
simucli> /regs
simucli> /mem 0x40100000 64
simucli> /break 0x40000448
simucli> /run
```

| command | what it does |
|---|---|
| `/dir [FOLDER]`, `/cd FOLDER`, `/pwd` | look for files (folders end with `/`, `*` marks a `.jex`); `~/` `:/` `f:/` are home, `0:/` the phone storage |
| `/boot FILE` | load it on the empty machine (a raw kernel linked at a low address; a source with `#target` or `#!library` is recognised by itself) |
| `/load FILE [ARGS]` | a `.jex` source (built with `jexcmp`) or a static ARM64 program |
| `/recent`, `/fload [N\|NAME]`, `/save NAME`, `/cache [clear]` | the last loads, load one again, give the loaded program a name (type the name to load it), the cache of builds (`/set cache off` stops it) |
| `/run` | run to the end, to a break point or to the limit |
| `/step [N]` | one instruction (or N): address, instruction word, its kind, the registers that changed |
| `/regs` | x0..x30, sp, pc, the flags (and the exception level on the empty machine) |
| `/mem ADDRESS [BYTES]` | memory as bytes and letters |
| `/break ADDRESS`, `/break off` | stop there; forget the stops |
| `/stats` | run and report the share of every kind of instruction |
| `/reset` | start the program again |
| `/info` | what is loaded and where it is |
| `/demo` | a small empty-machine program |
| `/config`, `/set NAME [VALUE]`, `/defaults` | the settings (`/set ram` alone gives a list to choose from) |
| `/menu` | a palette of the commands: type to find, Enter (library `menu`) |
| `/help`, `/exit` | |

The same words work as commands: `simucli [run] PROGRAM [ARGS]`, `simucli boot KERNEL`, `simucli stats PROGRAM`, `simucli demo`, `simucli config`, `simucli set NAME VALUE`, `simucli help`.
The exit code is the one of the program (139: it used an address with no memory; 132: an instruction that is not simulated yet; 124: the limit).

## Linux folders (distros) and help
`simucli distro add tiny busybox` makes a small Linux folder (or give a folder or a `.tar` / `.tar.gz` of one), `simucli login tiny` opens its
shell inside the simulator (x86-64 programs, busybox `sh`), `distro list` shows them, `distro remove tiny` deletes one.
Help is in the shape of `gh`: `simucli help` lists the commands, `simucli help distro` (or `simucli distro --help`) is the page of one command.
A wrong word is marked and the nearest command or flag is offered (`simucli distro lsit` → did you mean `list`).

## Settings
Kept in `~/.config/simucli/config` (a text file).

| name | values (the first is the usual one) | meaning |
|---|---|---|
| `cpu` | auto, arm64, x86-64 | the CPU (auto: the file tells) |
| `ram` | 64 | MB of the empty machine, 1..1024 |
| `limit` | 0 | stop after so many instructions (0: no limit) |
| `regs` | changed, all | what `/step` shows |
| `base` | hex, dec | how numbers are shown |
| `color` | on, off | |
| `report` | off, on | the report after every run |
| `compiler` | jexcmp | what builds a `.jex` file |

## The empty machine
A program with a `#target virt` block has no operating system under it: it starts at `entry`, its memory is the `ram` you name, the byte register
`console` is the serial port and writing to `exit` stops the machine. See `examples/` and the guide
[BARE.md of Jex](https://github.com/C2k-studio/Jexcmp/blob/main/docs/BARE.md) (vectors, interrupts, the timer, the MMU).

## Build and test
```
sh build.sh      # _out/simucli   (needs jexcmp; JCMP=path chooses it)
sh test.sh
```

## Install
In cmf: `cnf install simucli`. Anywhere on Linux ARM64 (a phone with Termux too) or Linux x86-64 (a PC, **WSL on Windows** too), from the releases of this repository (the script picks `simucli` or `simucli-linux-x86_64`):
```
curl -fsSL https://raw.githubusercontent.com/C2k-studio/simu-cpu/main/install.sh | sh
```
`wget -qO-` or `cgate -fsSL` work in the place of `curl -fsSL`. Options after `sh -s --`: `--dir FOLDER`, `--version 0.2.2`.
**Three versions** (from 0.6.10, all built and tried by `release.sh`): `simucli` (Linux ARM64), `simucli-linux-x86_64` (Linux x86-64) and `simucli-windows-x86_64.exe` (Windows x86-64, no WSL needed). The Windows one was tried here by running it on simucli itself (the Windows layer), not on a real Windows: tell us if something fails there.

The program is also on the [releases page](https://github.com/C2k-studio/simu-cpu/releases) with its SHA-256.
To build a `.jex` source you need the compiler [Jexcmp](https://github.com/C2k-studio/Jexcmp) (`jexcmp`).

## A short lesson
1. `simucli demo` and read the program and the report.
2. `simucli`, then `/load examples/uart.jex`, `/step 5`, `/regs`.
3. Change the text in `examples/uart.jex`, `/load` it again and `/run`.

## Files
| file or folder | what is in it |
|---|---|
| `simucli.jex` | the command line: commands, settings, building a source, reports |
| `s86_line.j` | the line editor of the prompt (from the tool `ascode`) |
| [`simu/`](simu/README.md) | **the engine**: the CPU, the system calls, the machine and its devices. It has its own interface, documents and tests and uses nothing outside its folder: copy the folder into your project and `#import "simu"` |

How to help: [CONTRIBUTING.md](CONTRIBUTING.md). The plan: [simu/docs/roadmap.md](simu/docs/roadmap.md).
License: [Mozilla Public License 2.0](LICENSE).

## Windows programs (a small wine of our own)
`simucli run prog.exe` runs a 64-bit Windows program on the x86-64 core. The file is read as a PE file; its import table says which functions of `kernel32.dll` it calls, and simucli answers each one itself (no DLL is loaded): `ExitProcess`, `GetStdHandle`, `WriteFile`, `ReadFile`, `GetLastError`, `VirtualAlloc`, `VirtualFree`. A call to any other function stops the program and names it. Only programs whose image base is below 512 MB load (relocation is not done yet). `tests/make_pe.py OUT MESSAGE EXITCODE` writes a small program for trying it. This part is the file `simu/win.j` and can be left out.

## One set of commands for every kind of program (R1)
`/load FILE` finds out what the file is **from its content** and every command below works the same way for every kind; a command that a kind cannot do says `not for this kind (/command): why`.

| Kind (what `/load` says) | The file | `/run` `/step` `/regs` `/mem` `/break` `/reset` `/info` | `/map` | `/stats` |
|---|---|---|---|---|
| a Linux ARM64 program, or a bare ARM64 program | an ELF, a `.jex` source | yes | the map of the empty machine | yes |
| an x86-64 Linux program | an ELF | yes | not for this kind | not for this kind |
| a Windows program (siwin) | a PE (`.exe`) | yes | not for this kind | not for this kind |
| a PC boot sector (real mode, protected, long) | 512 bytes or more ending `55 AA` | yes (`/break` takes a linear address: `0x7c00` is the boot sector) | the map of the PC machine | not for this kind |
| a PC boot CD (El Torito) | an `.iso` with a boot entry | yes | the map of the PC machine | not for this kind |

`simucli pc FILE` stays as a short way to run an image to its end. The keys of a PC program at the prompt: none are given to it yet (the keyboard is the prompt's); from the command line a pipe gives the keys. Tested by `tests/kinds.sh` (the same commands on every kind, compared with `tests/golden/kinds_*.txt`).

## Install from the catalog cnf-pkg

In cmf: `cnf install simucli`. Anywhere on Linux ARM64 (a phone with Termux too) or Linux x86-64 (a PC, **WSL on Windows** too):

```
curl -fsSL https://raw.githubusercontent.com/C2k-studio/cnf-pkg/main/install.sh | sh -s -- simucli
```
`wget -qO-` works in the place of `curl -fsSL`. Options after `sh -s --`: `--dir FOLDER`, `--version 0.6.17`.
