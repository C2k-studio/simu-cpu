# stage P6: a tiny CD (ISO 9660 + El Torito, no emulation): the boot image reads sector 22 of the CD with INT 13h AH=42 (2048 byte
# sectors, drive E0h) and prints CDOK if its first byte is Z. simucli pc shows "CDOK".
import sys, struct
S = 2048
code = bytearray()
def b(*x): code.extend(x)
b(0xBE); dap_at = len(code); b(0, 0)                         # mov si,dap
b(0xB4,0x42, 0xCD,0x13)                                       # mov ah,42h; int 13h
b(0x72, 0); j1 = len(code) - 1                                # jc fail
b(0x80,0x3E,0x00,0x80,ord('Z'))                               # cmp byte [8000h],'Z'
b(0x75, 0); j2 = len(code) - 1                                # jne fail
b(0xB4,0x0E)
for ch in b"CDOK\n": b(0xB0, ch, 0xCD, 0x10)
b(0xF4)
fail = len(code)
b(0xB4,0x0E, 0xB0,ord('F'), 0xCD,0x10, 0xF4)
code[j1] = fail - (j1 + 1); code[j2] = fail - (j2 + 1)
dap = len(code); code.extend(struct.pack("<BBHHHQ", 16, 0, 1, 0x8000, 0, 22))
code[dap_at:dap_at+2] = struct.pack("<H", 0x7c00 + dap)
img = bytearray(24 * S)
img[16*S] = 1; img[16*S+1:16*S+6] = b"CD001"; img[16*S+6] = 1
img[17*S] = 0; img[17*S+1:17*S+6] = b"CD001"; img[17*S+6] = 1; img[17*S+7:17*S+30] = b"EL TORITO SPECIFICATION"
img[17*S+0x47:17*S+0x4b] = struct.pack("<I", 20)
cat = 20 * S
img[cat] = 1; img[cat+30] = 0x55; img[cat+31] = 0xaa                  # the validation entry
img[cat+32] = 0x88; img[cat+34:cat+36] = struct.pack("<H", 0); img[cat+38:cat+40] = struct.pack("<H", 1); img[cat+40:cat+44] = struct.pack("<I", 21)
img[21*S:21*S+len(code)] = code
img[22*S] = ord('Z')
open(sys.argv[1], "wb").write(bytes(img))
