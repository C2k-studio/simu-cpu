# simu-cpu — simulators of CPUs and machines, for testing Jex and for learning

Each part is its own folder with its own README. Nothing is merged into one `simu`.

```
machine/      the machine profiles: virt-arm64, virt-arm32, pc-x86, pc-x86-uefi  (choose a machine by name)
simu-arm64/   the ARM64 core and the engine (it stands alone: it can be copied into your own program)
simu-arm32/   the ARM32 core                (NOT BUILT yet: planned)
simu-x86/     the x86-64 core, and the PC (BIOS, real / protected / long mode, devices, CD boot)
siwin-x86/    the Windows layer on x86-64: runs a Windows .exe (a subset of kernel32, user32)
simucli/      the terminal front end: the prompt, the commands, the machine profiles, the tests
simugui/      the window front end (Windows now; Linux desktop planned)
```
| Part | State today (2026-12-21) |
|---|---|
| simu-arm64 | works: Linux programs (static), the bare `virt` board (serial, disk, screen, timer, MMU) |
| simu-arm32 | **not built**. (Earlier texts said ARM32: that was a plan.) |
| simu-x86 | x86-64 Linux programs (integer, SSE, SSE2; no AVX, x87), the PC to the boot loader of a CD; the Linux kernel of Alpine does not start yet |
| siwin-x86 | a subset of the Windows API: console programs and a virtual window; real Windows not tried |
| simucli | 0.6.17 released; the new prompt (22 commands like the QEMU monitor) and machine profiles are in the plan |
| simugui | the Windows window app only |

## The rule: no mixing (owner 2026-12-21: "separate the cores, do not mix, in layers")
| Part | Is | Must NOT contain |
|---|---|---|
| the engine (`simu-core`, the cores, `simu-dev`, `simu-fw`, `siwin-x86`, `simu-linux`, `machine/`) | the simulator itself; it builds and tests alone | a prompt, a window, text for a person |
| `simucli` | the terminal front end | CPU, device or window code |
| `simugui` | the window front end | CPU or device code; the commands (it takes them from the same command layer as simucli) |
A CPU core imports only `simu-core`; a front end never imports the other front end; the engine never imports a front end. **`python3 tools/check_layers.py`** checks it (also in `tests/all.sh`). Measured today: 4 couplings (the Windows layer and the x86 core call each other: `win_...` 9 names, `x86_...` 188 names), written to `tools/layers-baseline.txt` as the debt; the ARM64 core is clean.

## The layers
```
 the user:        simucli (terminal)   simugui (window)   tests / CI (no person)
 the interface:   CLI | monitor | GUI | debugger | profiler | snapshot | test runner | automated test
 the machine:     machine/ profile  ->  devices (serial, disk, screen, timer, net ...)
 the CPU cores:   simu-arm64   simu-arm32   simu-x86 (and the PC)   siwin-x86 (the Windows layer)
```
**Simulator Interface** (what the user uses; the owner's list): see `simucli/README.md` and the plan (`docs/plan-simu-interface.md` of the Jex project): CLI, interactive monitor, GUI, debugger, profiler, snapshot, test runner, automated test.

## Build and test
`sh build.sh` builds `_out/simucli` (needs `jexcmp`; `JCMP=path`); `sh mkinc.sh` links the sources of the folders for the compiler (it takes one `-I` folder today);
`sh test.sh` and `sh test_x86.sh` are the tests; `sh tests/all.sh` is the whole safety net (engine, x86, PC images, the x86 kit, the speed).
`sh release.sh` makes `dist/` (ARM64, x86-64 Linux, Windows, Windows window).
Licence: see each folder (the engine `simu-arm64` is MPL-2.0).
