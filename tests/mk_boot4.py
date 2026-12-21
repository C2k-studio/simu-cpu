# stage P4: a boot sector enters protected mode (lgdt, cr0, far jump), sets an IDT gate for INT 80h, calls it (iretd);
# the handler writes OK and the kernel writes PM to the text screen. simucli pc shows "OKPM".
import sys, struct
BASE = 0x7c00
c = bytearray()
def b(*x): c.extend(x)
def w16(v): c.extend(struct.pack("<H", v & 0xffff))
def w32(v): c.extend(struct.pack("<I", v & 0xffffffff))
fix = {}
def ref(name, kind):                     # a place that needs the address of a label later
    fix.setdefault(name, []).append((len(c), kind)); w32(0) if kind == 32 else w16(0)
b(0xFA, 0x31,0xC0, 0x8E,0xD8)                      # cli; xor ax,ax; mov ds,ax
b(0x0F,0x01,0x16); ref("gdtr", 16)                 # lgdt [gdtr]
b(0x0F,0x20,0xC0, 0x66,0x83,0xC8,0x01, 0x0F,0x22,0xC0)   # mov eax,cr0; or eax,1; mov cr0,eax
b(0x66,0xEA); ref("pm", 32); w16(8)                # jmp far 08:pm
pm = len(c)
b(0xB8); w32(0x10); b(0x8E,0xD8, 0x8E,0xC0, 0x8E,0xD0)   # mov eax,10h; mov ds,ax; mov es,ax; mov ss,ax
b(0xBC); w32(0x90000)                              # mov esp,90000h
# the gate of INT 80h at IDT 0x1000 + 0x80 * 8: offset low, selector 8, type 8Eh, offset high
b(0xC7,0x05); w32(0x1400); c.extend(b""); fix.setdefault("gate_lo", []).append((len(c), "gl")); w32(0)
b(0xC7,0x05); w32(0x1404); fix.setdefault("gate_hi", []).append((len(c), "gh")); w32(0)
b(0x0F,0x01,0x1D); ref("idtr", 32)                 # lidt [idtr]
b(0xCD,0x80)                                       # int 80h
b(0xC6,0x05); w32(0xB8004); b(ord('P'))            # mov byte [B8004h],'P'
b(0xC6,0x05); w32(0xB8006); b(ord('M'))
b(0xFA, 0xF4)
handler = len(c)
b(0xC6,0x05); w32(0xB8000); b(ord('O'))
b(0xC6,0x05); w32(0xB8002); b(ord('K'))
b(0xCF)                                            # iretd
gdt = len(c)
c.extend(bytes(8))                                 # the null descriptor
c.extend(bytes([0xFF,0xFF,0,0,0,0x9A,0xCF,0]))      # 08: code, base 0, 4 GiB, 32 bit
c.extend(bytes([0xFF,0xFF,0,0,0,0x92,0xCF,0]))      # 10: data
gdtr = len(c); w16(23); w32(BASE + gdt); w16(0)
idtr = len(c); w16(0x7ff); w32(0x1000); w16(0)
lab = {"gdtr": BASE + gdtr, "pm": BASE + pm, "idtr": BASE + idtr}
for name, places in fix.items():
    for at, kind in places:
        if kind == 16: c[at:at+2] = struct.pack("<H", lab[name])
        elif kind == 32: c[at:at+4] = struct.pack("<I", lab[name])
        elif kind == "gl": c[at:at+4] = struct.pack("<I", (8 << 16) | ((BASE + handler) & 0xffff))
        elif kind == "gh": c[at:at+4] = struct.pack("<I", (((BASE + handler) >> 16) << 16) | 0x8E00)
open(sys.argv[1], "wb").write(bytes(c).ljust(510, b"\0") + b"\x55\xaa")
