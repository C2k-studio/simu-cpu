# simu

**A machine simulator that you can put into your own program.** Load an ARM64 program, run it or step it, read the registers and the memory, set
break points, count what it does. It runs static Linux programs and **bare programs for an empty machine** (the `virt` board: exceptions, timer,
MMU, serial port, disk, screen), so it can carry an operating system you write. One file, [`simu-arm64.j`](simu-arm64.j), written in
[Jex](https://github.com/C2k-studio/Jexcmp).

This folder is the engine of [simucli](../README.md) (the command line tool around it). It uses nothing outside the folder: copy it into your project.

## Use it
```jex
#import <stdlib>
#import "simu"

fnv main() {
    Simu::init();
    String[] args = arr(1); args.push("kernel");
    String why = Simu::load("kernel", args, 64);        // "" or what is wrong
    if why.len > 0 { jout << why << "\n"; return; }
    while Simu::step() { }                              // or Simu::run(0)
    jout << Simu::exit_code() << " after " << Simu::count() << " instructions\n";
}
```
Build: `jexcmp -I path/to/simu program.jex -o program`. Every call: [docs/API.md](docs/API.md). A whole example: [examples/embed.jex](examples/embed.jex).

## What is simulated
| CPU | state |
|---|---|
| ARM64 | integer instructions, scalar floating point, Linux system calls of static programs; the empty machine: EL0/EL1, vectors, `eret`, timer, MMU, UART, exit, disk, screen. Many vector instructions are still missing |
| x86-64 | planned |

## The engine
It decodes and does one instruction at a time. The next steps for speed: keep decoded blocks, then translate them to the machine code of the host.
Plan: [docs/roadmap.md](docs/roadmap.md). To help: [CONTRIBUTING.md](CONTRIBUTING.md).

Test: `sh test.sh` (needs `jexcmp`; `JCMP=path` chooses it).

It comes from the emulator `jemu` of the Jaric project (same author). License: [Mozilla Public License 2.0](LICENSE).
