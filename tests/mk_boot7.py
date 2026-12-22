# writes a boot sector that waits for a key with INT 16h AH=0 (BIOS: AL = the character), prints "key=" and the character with INT 10h, and stops (test of the keys of the prompt)
import sys
code = bytes([
    0xB4,0x00, 0xCD,0x16,            # mov ah,0 ; int 16h      -> AL = the key
    0x50,                            # push ax
    0xB4,0x0E, 0xBE,0x15,0x7C,       # mov ah,0Eh ; mov si,msg
    0xAC, 0x08,0xC0, 0x74,0x04, 0xCD,0x10, 0xEB,0xF7,   # print the text "key=" (lodsb ; or al,al ; jz ; int 10h ; jmp)
    0x58,                            # pop ax (AL = the key)
    0xB4,0x0E, 0xCD,0x10,            # print the key
    0xF4])                           # hlt
# the text starts at 0x7C00 + 0x15 = 0x7C15 ?  compute after the code is known
msg = b"key=\0"
off = 0x7C00 + len(code)
code = code.replace(bytes([0xBE,0x15,0x7C]), bytes([0xBE, off & 255, off >> 8]))
sec = (code + msg).ljust(510, b"\0") + b"\x55\xaa"
open(sys.argv[1], "wb").write(sec)
