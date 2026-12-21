# PC boot: running an x86 PC image (ISO) in simucli (plan, 2026-12-21)

Owner order 2026-12-21: boot a full PC from an ISO (e.g. alpine-virt x86_64), in parallel with the language work.
CBF format stays open and is not touched here. Today simu-x86.j runs user-mode x86-64 only (1783 lines; no system instructions,
no segments, no paging, no interrupts). Every stage below ends with a test in tests/ and a commit.

## Stages
| Stage | What | Proof |
|---|---|---|
| P0 | Machine model: a `pc` board next to `virt` (RAM map, port I/O space, MMIO hole, device list); `simucli map` shows it | map test |
| P1 | CPU state of a PC: all registers + segment regs, RFLAGS, CR0/2/3/4, EFER, GDTR/IDTR, CPL; real-mode 16-bit decode (prefixes 66/67, seg:off) | hand-made boot sector prints a char |
| P2 | BIOS in simucli (not a real BIOS image): INT 10h (text), 13h (disk, LBA ext), 15h (E820 memory map), 16h (keyboard), 1Ah (time); IVT at 0 | 512-byte boot sector from a raw disk image runs |
| P3 | Devices: 8259 PIC, 8253 PIT, 8042 + PS/2 keyboard, CMOS RTC, serial 16550 (stdio), VGA text mode 0xB8000 -> terminal | timer interrupt test, serial echo |
| P4 | Protected mode + interrupts: lgdt/lidt/ltr, mov cr, far jmp/call, iret, int/exceptions, 32-bit decode | tiny 32-bit kernel (ours) runs |
| P5 | Long mode + paging: EFER.LME, 4-level page walk with TLB, #PF, syscall/sysret, MSRs, CPUID, rdtsc, cli/sti/hlt, rep string ops, I/O ports | our own 64-bit kernel (Chemora) boots |
| P6 | Disk and ISO: raw image file as IDE/ATA PIO disk (then AHCI if a guest needs it); ISO9660 + El Torito (no-emulation) boot via BIOS INT 13h CD | boots an ISO to its bootloader (syslinux / GRUB) |
| P7 | Linux guest: bzImage boot protocol, initrd, serial console, APIC/IOAPIC or `noapic`, ACPI-less boot flags | alpine-virt reaches a shell on serial |
| P8 | Speed: block cache of decoded instructions, soft TLB, device timing | boot < 1 minute on the phone |
| P9 | UEFI (OVMF-like services) — only if the owner wants it after P7 | later |

## Decisions (technical, AI, adjustable)
* Own small BIOS in the simulator (INT handlers done natively), not a firmware image: fewer parts, we see every call.
* Console = the terminal (serial + VGA text); no pixel screen before P7 (the cmf popup can take VGA later).
* The user-mode x86 engine stays; system features are added to the same decoder behind a `pc` mode flag.

## Status
* P1 done (2026-12-21): `simucli pc BOOTSECTOR` runs a real-mode boot sector (tests/mk_boot1.py).
* P2 mostly done: INT 10h/13h (CHS + LBA)/15h E820/16h/1Ah, shifts, mul/div, pushf/popf, retf, 0F jcc/movzx/movsx (tests/mk_boot2.py). Missing: iret and a real interrupt table, cmps/scas, rcl/rcr, 64-bit div.

* P3 started (2026-12-21): IVT + iret + cli/sti, PIC (IRQ0, mask, EOI), PIT channel 0 (1 tick = 4 instructions), generic in/out, serial 3F8, VGA text dump at the end (tests/mk_boot3.py). Missing: keyboard IRQ1 + PS/2, RTC/CMOS values, IRQ routing beyond IRQ0, slave PIC.
* P4 started (2026-12-21): protected mode 32-bit: GDT descriptors (base, D/B bits), 32-bit ModRM+SIB, operand/address size from CS.D and 66/67, lgdt/lidt, mov crN, far jmp/call/ret, IDT gates, iretd, pushad/popad, PIC remap (ICW2) (tests/mk_boot4.py). Missing: limits and rights checks, rings and TSS, LDT, more 0F instructions, paging (P5).
* P5 done (2026-12-21): long mode: CR3/CR4/EFER, 4 level page walk (4 KiB, 2 MiB, 1 GiB pages) with a TLB in simu-x86.j (x86_xlate: every read and write of the 64-bit core goes through it when paging is on), #PF with CR2 and the error code, 64-bit IDT gates, iretq, syscall/sysretq, wrmsr/rdmsr, cpuid, rdtsc, lgdt/lidt in 64-bit; the ordinary instructions run in the existing 64-bit core (tests/mk_boot5.py; SIMUCLI_PCTRACE=1 prints each address). Missing: PCID, 32-bit PAE paging, APIC, I/O permission bitmap, segment limits and rights in compatibility mode.

* P5b done (2026-12-21): page rights (R/W with CR0.WP, U/S, NX with EFER.NXE) in x86_xlate; CPL from CS; ltr + TSS (RSP0, IST), a stack switch on an interrupt from ring 3; the DPL of an INT gate (#GP); #GP(0) for privileged instructions at ring 3; swapgs, GS base and KERNEL_GS_BASE; 32-bit (2 level) paging with 4 MiB pages; the first fault of an instruction counts and the registers are given back, so the instruction can run again (tests/mk_boot6.py). The SSE instructions go through the same translation (x86_rd / x86_wr): the worry in the first text of P5 was wrong; only the Linux system call emulation and the loader touch the memory directly.

* P6 in progress (2026-12-21): El Torito boot, INT 13h CD (2048 byte sectors), A20, INT 15h AH=87, IVT with BIOS stubs at F000:10nn (a guest chains to them), BDA, key buffer; many 16/32 bit instructions. The Alpine CD reaches the ISOLINUX prompt `boot:`; after Enter it loops (not understood yet; use SIMUCLI_PCTRACE=1). Test: tests/mk_iso1.py (a tiny CD).

## Next
P6 disk + ISO (El Torito), then P3 rest: devices (PIC, PIT, PS/2, RTC, serial, VGA text) and real interrupts (IVT, iret).
