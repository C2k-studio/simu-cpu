# stage P3: a boot sector sets an interrupt vector, programs the PIT, sleeps with hlt until 3 timer interrupts came,
# then writes TICK to the text screen (B8000h); simucli pc shows the screen at the end
import sys
code = bytearray()
def b(*x): code.extend(x)
b(0x31,0xC0, 0x8E,0xD8)                                    # xor ax,ax; mov ds,ax
b(0xC7,0x06,0x20,0x00); hfix = len(code); b(0,0)           # mov word [20h], handler
b(0xC7,0x06,0x22,0x00,0,0)                                 # mov word [22h], 0
b(0xB0,0x34, 0xE6,0x43, 0xB0,50, 0xE6,0x40, 0x30,0xC0, 0xE6,0x40)   # PIT channel 0, reload 50
b(0xFB)                                                    # sti
loop = len(code)
b(0xF4, 0x80,0x3E,0x00,0x05,3, 0x72, (loop - (len(code) + 8)) & 255)  # hlt; cmp byte [500h],3; jb loop
b(0xB8,0x00,0xB8, 0x8E,0xC0, 0x31,0xFF)                    # es = B800h; di = 0
for ch in b"TICK": b(0xB0,ch, 0xAA, 0xB0,7, 0xAA)          # stosb char, stosb attribute
b(0xFA, 0xF4)
h = len(code)
b(0xFE,0x06,0x00,0x05, 0xB0,0x20, 0xE6,0x20, 0xCF)         # inc byte [500h]; EOI; iret
code[hfix] = (0x7c00 + h) & 255; code[hfix + 1] = (0x7c00 + h) >> 8
open(sys.argv[1], "wb").write(bytes(code).ljust(510, b"\0") + b"\x55\xaa")
