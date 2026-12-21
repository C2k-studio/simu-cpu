# stage P5b: ring 3 and page rights. Long mode as in mk_boot5; the kernel loads a TSS (RSP0), maps user pages, and enters ring 3 with iretq.
# User code: int 80h (a gate for ring 3: the stack changes to RSP0, handler prints A), a write to a read-only user page (#PF code 7: B),
# a read of a supervisor page (#PF code 5: C), a jump to a no-execute page (#PF code 15h: D), and hlt (#GP at ring 3: G).
# simucli pc shows "ABCDG".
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
def mem32(addr, val): b(0xC7,0x04,0x25); w32(addr); w32(val)          # mov dword [addr], val   (64-bit code)
b(0xFA, 0x31,0xC0, 0x8E,0xD8)
b(0x0F,0x01,0x16); ref("gdtr", 16)
b(0x0F,0x20,0xC0, 0x66,0x83,0xC8,0x01, 0x0F,0x22,0xC0)
b(0x66,0xEA); ref("pm", 32); w16(8)
pm = len(c)
b(0xB8); w32(0x10); b(0x8E,0xD8, 0x8E,0xC0, 0x8E,0xD0)
b(0xBC); w32(0x90000)
def pm32(addr, val): b(0xC7,0x05); w32(addr); w32(val)                  # mov dword [addr], val   (32-bit code)
pm32(0x1000, 0x2007); pm32(0x2000, 0x3007)                             # PML4[0], PDPT[0]: present, writable, user
pm32(0x3000, 0x83)                                                      # PD[0]: 2 MiB supervisor page at 0 (kernel, screen, tables)
pm32(0x3008, 0x200087)                                                  # PD[1]: user page 2 MiB writable (user code and stack)
pm32(0x3010, 0x400085)                                                  # PD[2]: user page, READ ONLY
pm32(0x3018, 0x600085); pm32(0x301C, 0x80000000)                        # PD[3]: user page, NO EXECUTE
b(0xB8); w32(0x1000); b(0x0F,0x22,0xD8)
b(0x0F,0x20,0xE0, 0x0D); w32(0x20); b(0x0F,0x22,0xE0)
b(0xB9); w32(0xC0000080); b(0x0F,0x32, 0x0D); w32(0x900); b(0x0F,0x30)   # EFER |= LME | NXE
b(0x0F,0x20,0xC0, 0x0D); w32(0x80010000); b(0x0F,0x22,0xC0)            # cr0 |= PG | WP
b(0xEA); ref("lm", 32); w16(0x18)
lm = len(c)
b(0x66,0xB8,0x38,0x00, 0x0F,0x00,0xD8)                                  # mov ax,38h; ltr ax
mem32(0x6004, 0x9F000)                                                  # TSS.RSP0
b(0x0F,0x01,0x1D); fix.setdefault("idtr", []).append((len(c), "rel")); w32(0)   # lidt [rip+idtr]
for vec, name, typ in ((0x80, "h80", 0xEE00), (14, "hpf", 0x8E00), (13, "hgp", 0x8E00)):
    g = 0x5000 + vec * 16
    mem32(g, 0); fix.setdefault(name + "_lo", []).append((len(c) - 4, 32))
    mem32(g + 4, 0); fix.setdefault(name + "_hi", []).append((len(c) - 4, "hi%d" % typ))
b(0xBE); fix.setdefault("user", []).append((len(c), 32)); w32(0)        # mov esi, user code (in the boot sector)
b(0xBF); w32(0x200000); b(0xB9); fix.setdefault("ulen", []).append((len(c), 32)); w32(0)
b(0xF3,0xA4)                                                            # rep movsb
b(0x6A,0x2B); b(0xB8); w32(0x3FF000); b(0x50); b(0x6A,0x02); b(0x6A,0x33)   # push ss, rsp, rflags, cs
b(0xB8); w32(0x200000); b(0x50); b(0x48,0xCF)                           # push rip; iretq  -> ring 3
user = len(c)
U = 0x200000; ub = bytearray()
def u(*x): ub.extend(x)
u(0xCD,0x80)                                                            # int 80h
u(0xBB); r1 = len(ub); u(0,0,0,0); u(0xC6,0x04,0x25,0,0,0x40,0,1)       # mov ebx,resume1; mov byte [400000h],1  (read only)
ub[r1:r1+4] = struct.pack("<I", U + len(ub))
u(0xBB); r2 = len(ub); u(0,0,0,0); u(0x8A,0x04,0x25,0,0,0x10,0)         # mov ebx,resume2; mov al,[100000h]  (supervisor page)
ub[r2:r2+4] = struct.pack("<I", U + len(ub))
u(0xBB); r3 = len(ub); u(0,0,0,0); u(0xB8,0,0,0x60,0, 0xFF,0xE0)        # mov ebx,resume3; mov eax,600000h; jmp rax  (no execute)
ub[r3:r3+4] = struct.pack("<I", U + len(ub))
u(0xF4)                                                                 # hlt at ring 3: #GP
c.extend(ub)
h80 = len(c)
b(0xC6,0x04,0x25); w32(0xB8000); b(0x41, 0x48,0xCF)                     # mov byte [B8000h],'A'; iretq
hpf = len(c)
b(0x58)                                                                 # pop rax (the error code)
b(0x48,0x8B,0x3C,0x25); w32(0x7000)                                     # mov rdi,[7000h]  (how many faults so far)
b(0xB2,0x3F, 0x3C,0x07, 0x75,0x02, 0xB2,0x42, 0x3C,0x05, 0x75,0x02, 0xB2,0x43, 0x3C,0x15, 0x75,0x02, 0xB2,0x44)   # dl = ?, B, C, D
b(0x88,0x14,0x7D); w32(0xB8002)                                         # mov [rdi*2+B8002h],dl
b(0x48,0xFF,0x04,0x25); w32(0x7000)                                     # inc qword [7000h]
b(0x48,0x89,0x1C,0x24, 0x48,0xCF)                                       # mov [rsp],rbx (resume there); iretq
hgp = len(c)
b(0xC6,0x04,0x25); w32(0xB8008); b(0x47, 0xFA, 0xF4)                    # 'G', cli, hlt (ring 0)
gdt = len(c)
c.extend(bytes(8))
c.extend(bytes([0xFF,0xFF,0,0,0,0x9A,0xCF,0]))      # 08 code 32
c.extend(bytes([0xFF,0xFF,0,0,0,0x92,0xCF,0]))      # 10 data
c.extend(bytes([0xFF,0xFF,0,0,0,0x9A,0xAF,0]))      # 18 code 64, ring 0
c.extend(bytes([0xFF,0xFF,0,0,0,0x92,0xCF,0]))      # 20 data ring 0
c.extend(bytes([0xFF,0xFF,0,0,0,0xF2,0xCF,0]))      # 28 data ring 3
c.extend(bytes([0xFF,0xFF,0,0,0,0xFA,0xAF,0]))      # 30 code 64, ring 3
c.extend(bytes([0x67,0,0x00,0x60,0,0x89,0,0]) + bytes(8))   # 38 TSS at 6000h (16 bytes)
gdtr = len(c); w16(8 * 9 - 1); w32(BASE + gdt); w16(0)
idtr = len(c); w16(0x0fff); w64(0x5000); w16(0)
lab = {"gdtr": BASE + gdtr, "pm": BASE + pm, "lm": BASE + lm, "user": BASE + user, "ulen": len(ub), "idtr": BASE + idtr}
for n, h in (("h80", h80), ("hpf", hpf), ("hgp", hgp)):
    lab[n + "_lo"] = (0x18 << 16) | ((BASE + h) & 0xffff)
for name, places in fix.items():
    for at, kind in places:
        if name.endswith("_hi"):
            typ = int(kind[2:]); h = {"h80": h80, "hpf": hpf, "hgp": hgp}[name[:-3]]
            c[at:at+4] = struct.pack("<I", ((((BASE + h) >> 16) << 16) | typ))
        elif kind == "rel": c[at:at+4] = struct.pack("<i", (BASE + idtr) - (BASE + at + 4))
        elif kind == 16: c[at:at+2] = struct.pack("<H", lab[name])
        else: c[at:at+4] = struct.pack("<I", lab[name])
open(sys.argv[1], "wb").write(bytes(c).ljust(510, b"\0") + b"\x55\xaa")
