# The interface of simu

`#import "simu"`, and give the compiler the folder: `jexcmp -I path/to/simu program.jex`. One machine at a time. Only `struct Simu` is the interface;
every other name in `simu-arm64.j` begins with `sm_` and may change in any version.

## Start and load
| call | gives | what it does |
|---|---|---|
| `Simu::init()` | | call once, first |
| `Simu::version()` | `String` | the version of the engine |
| `Simu::load(path, args, ram_mb)` | `String` | load a static ARM64 program; `args` are what a Linux program receives, `ram_mb` (1..1024) the memory of an empty machine. `""`, or what is wrong |
| `Simu::force_board(true)` | | before `load`: run the program on the empty machine even when it is linked at a low address (a raw `#!library` kernel) |
| `Simu::reload()` | `String` | start the same program again |
| `Simu::loaded()` | `bool` | is a program loaded |
| `Simu::board()` | `bool` | an empty machine (a `#target` program), else a Linux program |

## Run
| call | gives | what it does |
|---|---|---|
| `Simu::step()` | `bool` | one instruction; false when the machine has stopped |
| `Simu::run(limit)` | `i64` | run to the end (0), to a break point (1) or for `limit` instructions (2); `limit` 0: no limit |
| `Simu::ended()` | `bool` | has it stopped |
| `Simu::faulted()` | `bool` | stopped by a bad address or an instruction that is not simulated |
| `Simu::exit_code()` | `i64` | the code of the program (139 bad address, 132 unknown instruction) |
| `Simu::count()` | `i64` | instructions run since the load |

## Break points
`add_break(address)`, `clear_breaks()`, `breaks()` (how many), `break_at(i)`, `is_break(address)`.

## Registers
`pc()`, `sp()`, `reg(0..30)`, `set_reg(i, value)`, `set_pc(value)`, `flag_n()`, `flag_z()`, `flag_c()`, `flag_v()`, `level()` (exception level), `vbar()`.

## Memory
| call | gives | what it does |
|---|---|---|
| `Simu::byte(address)` | `i64` | the byte (0..255), -1 when there is no memory there |
| `Simu::set_byte(address, value)` | `bool` | write a byte; false when there is no memory |
| `Simu::word(address)` | `i64` | the instruction word, -1 when it cannot be read |

Addresses are physical; with the MMU of the simulated kernel on, `word` gives -1.

## What the program does
`count_kinds(true)` before a run, then `kinds()` (how many kinds), `kind_count(k)`, `kind_name(k)`; `kind_of(word)` gives the kind of one instruction.
`Simu::hex(v)` writes a number as 16 hex digits.

## Rules
* What the simulated program writes appears on the output of your program.
* On an empty machine `run` puts the terminal in raw mode (keys go to the machine) and restores it afterwards.
* A fault stops the machine; it never ends your program.
