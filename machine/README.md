# machine/ — the machine profiles

A **profile** describes a whole machine in one small text file: the CPU, the memory, the devices and where they are, the firmware, how it boots, the console, the speed and the network. The user chooses a machine by its name and does not need to know how each device is made:

```
simucli> machine list
simucli> machine use pc-x86
simucli> attach cd alpine.iso
simucli> run
```
(`machine use NAME` is made in step 1.7 of the plan; until then `simucli pc FILE` and `simucli FILE` choose by the kind of the file. The files here are the contract that step reads; the same names will be the presets of `machine new`.)

| Profile | What | State today |
|---|---|---|
| `virt-arm64` | the empty ARM64 machine (the board `virt` of qemu: RAM at 0x40000000, a serial port, an exit device, a disk, a screen, touch and time, an accelerator register) | **works** (the engine `simu-arm64`) |
| `virt-arm32` | the same board with an ARM32 CPU | **not built**: there is no ARM32 core in simucli yet (planned: `simu-arm32`) |
| `pc-x86` | a PC with a BIOS: real, protected and long mode, paging, rings, PIC, PIT, PS/2, CMOS, VGA text, serial port, ATA / CD disk (El Torito boot), A20 | **works up to the boot loader of a CD** (the Alpine kernel does not start yet); engine `simu-x86` |
| `pc-x86-uefi` | the same PC with UEFI firmware (a GPT disk, `BOOTX64.EFI`) | **not built** (stage P9 of `simu-x86/docs/pc-boot.md`) |

## The format of a profile
A line is `name = value`; `#` starts a comment; a section is `[name]`. Numbers may be hex (`0x09000000`) or have a unit (`64M`, `1G`).
```
name      = pc-x86
kind      = pc                    # the engine kind: arm64 | arm32 | x86-64 | pc
state     = works                 # works | partial | planned: simucli says it when the machine is chosen
about     = a PC with a BIOS
[cpu]
cpu       = x86-64                # the CPU model
modes     = real protected long
[memory]
ram       = 64M                   # the default; min and max for the setting
ram.min   = 4M
ram.max   = 1G
[firmware]
firmware  = bios-native           # none | bios-native | uefi
[boot]
boot      = cd disk               # the order of boot
[devices]                         # name = address size (a device without an address is on a port)
serial    = port 0x3f8
pic       = port 0x20
pit       = port 0x40
vga-text  = 0xb8000 4K
[console]
console   = serial vga-text       # what is shown in the terminal
[speed]
clock     = max                   # max | a number of MHz (a throttle of the instructions per second)
[net]
net       = none                  # none | user (the guest goes out through the host; forward tcp H G)
```
**Machine, memory, speed, correctness:** a profile fixes the machine and its memory (`ram` and its limits are checked by `config ram`); `clock` is the speed (a limit, or `max`); the correctness of the language is checked by `check` (compile with the compiler for the CPU of the profile, run on the machine, compare with the expected output).
