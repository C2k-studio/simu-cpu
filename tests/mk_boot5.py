# stage P5: real mode -> protected mode -> long mode with paging (identity map + the high half 0xFFFF800000000000 on the same
# 2 MiB page), CPUID-free; 64-bit code writes to the screen through the HIGH address, uses wrmsr and SYSCALL / SYSRET.
# simucli pc shows "LMS!".
import sys, struct
BASE = 0x7c00
c = bytearray()
def b(*x): c.extend(x)
def w16(v): c.extend(struct.pack("<H", v & 0xffff))
def w32(v): c.extend(struct.pack("<I", v & 0xffffffff))
def w64(v): c.extend(struct.pack("<Q", v & 0xffffffffffffffff))
fix = {}
def ref(name, kind):
    fix.setdefault(name, []).append((len(c), kind)); w32(0) if kind == 32 else w16(0)
b(0xFA, 0x31,0xC0, 0x8E,0xD8)                              # cli; xor ax,ax; mov ds,ax
b(0x0F,0x01,0x16); ref("gdtr", 16)                         # lgdt [gdtr]
b(0x0F,0x20,0xC0, 0x66,0x83,0xC8,0x01, 0x0F,0x22,0xC0)     # cr0 |= 1
b(0x66,0xEA); ref("pm", 32); w16(8)                        # far jmp 08:pm
pm = len(c)
b(0xB8); w32(0x10); b(0x8E,0xD8, 0x8E,0xC0, 0x8E,0xD0)     # data selectors
b(0xBC); w32(0x90000)
for addr, val in ((0x1000, 0x2003), (0x1000 + 256 * 8, 0x2003), (0x2000, 0x3003), (0x3000, 0x83)):
    b(0xC7,0x05); w32(addr); w32(val)                      # the page tables: PML4[0] and PML4[256] -> PDPT -> PD -> 2 MiB page at 0
b(0xB8); w32(0x1000); b(0x0F,0x22,0xD8)                    # mov cr3,eax
b(0x0F,0x20,0xE0, 0x0D); w32(0x20); b(0x0F,0x22,0xE0)      # cr4 |= PAE
b(0xB9); w32(0xC0000080); b(0x0F,0x32, 0x0D); w32(0x100); b(0x0F,0x30)   # EFER |= LME
b(0x0F,0x20,0xC0, 0x0D); w32(0x80000000); b(0x0F,0x22,0xC0)           # cr0 |= PG
b(0xEA); ref("lm", 32); w16(0x18)                          # far jmp 18:lm (the 64-bit code segment)
lm = len(c)
b(0x48,0xB8); w64(0xFFFF8000000B8000)                      # mov rax, 0xFFFF8000000B8000 (the screen, high half)
b(0xC6,0x00,ord('L'), 0xC6,0x40,0x02,ord('M'))             # mov byte [rax],'L'; mov byte [rax+2],'M'
b(0xB9); w32(0xC0000082); b(0xBA); w32(0); b(0xB8); fix.setdefault("sys", []).append((len(c), 32)); w32(0); b(0x0F,0x30)   # LSTAR
b(0xB9); w32(0xC0000081); b(0xBA); w32(0x00080018); b(0x31,0xC0, 0x0F,0x30)    # STAR: syscall CS 18h, sysret base 08h
b(0x48,0xB8); w64(0xFFFF8000000B8000)                      # rax again (wrmsr used it)
b(0x0F,0x05)                                               # syscall
b(0xC6,0x40,0x06,ord('!'))                                 # after sysret: '!'
# a page fault: IDT at 5000h with a 64-bit gate for vector 14; 0x400000 is not mapped (the PD has only entry 0)
b(0xC7,0x04,0x25); w32(0x50E0); fix.setdefault("pfgate_lo", []).append((len(c), 32)); w32(0)
b(0xC7,0x04,0x25); w32(0x50E4); fix.setdefault("pfgate_hi", []).append((len(c), 32)); w32(0)
b(0x0F,0x01,0x1D); fix.setdefault("idtr", []).append((len(c), "rel")); w32(0)      # lidt [rip+idtr]
b(0xC6,0x04,0x25); w32(0x400000); b(ord('W'))               # mov byte [400000h],'W'  -> #PF, the handler maps it, the instruction runs again
b(0x8A,0x14,0x25); w32(0x400000); b(0x88,0x50,0x0A)         # mov dl,[400000h]; mov [rax+10],dl
b(0xFA, 0xF4)
pfh = len(c)
b(0xC6,0x40,0x08,ord('F'))                                  # the handler: 'F'
b(0x48,0xC7,0x04,0x25); w32(0x3010); w32(0x400083)           # PD[2] = 2 MiB page at 400000h
b(0x48,0x83,0xC4,0x08)                                      # add rsp,8 (the error code)
b(0x48,0xCF)                                                # iretq
sysh = len(c)
b(0xC6,0x40,0x04,ord('S'))                                 # the handler: 'S'
b(0xFF,0xE1)                                                # jmp rcx (a real sysretq goes to ring 3: see mk_boot6.py)
gdt = len(c)
c.extend(bytes(8))
c.extend(bytes([0xFF,0xFF,0,0,0,0x9A,0xCF,0]))              # 08: code 32
c.extend(bytes([0xFF,0xFF,0,0,0,0x92,0xCF,0]))              # 10: data
c.extend(bytes([0xFF,0xFF,0,0,0,0x9A,0xAF,0]))              # 18: code 64 (L bit)
gdtr = len(c); w16(31); w32(BASE + gdt); w16(0)
idtr = len(c); w16(0x0fff); w64(0x5000); w16(0)
lab = {"idtr": BASE + idtr, "pfgate_lo": (0x18 << 16) | ((BASE + pfh) & 0xffff), "pfgate_hi": (((BASE + pfh) >> 16) << 16) | 0x8E00, "gdtr": BASE + gdtr, "pm": BASE + pm, "lm": BASE + lm, "sys": BASE + sysh}
for name, places in fix.items():
    for at, kind in places:
        if kind == "rel": c[at:at+4] = struct.pack("<i", (BASE + idtr) - (BASE + at + 4))
        elif kind == 16: c[at:at+2] = struct.pack("<H", lab[name])
        else: c[at:at+4] = struct.pack("<I", lab[name])
open(sys.argv[1], "wb").write(bytes(c).ljust(510, b"\0") + b"\x55\xaa")
