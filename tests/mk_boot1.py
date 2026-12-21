# writes a boot sector that prints "Hello, PC" with INT 10h and stops (test of simucli pc)
import sys
code = bytes([0xB4,0x0E, 0xBE,0x0F,0x7C, 0xAC, 0x08,0xC0, 0x74,0x04, 0xCD,0x10, 0xEB,0xF7, 0xF4])
msg = b"Hello, PC\n\0"
sec = (code + msg).ljust(510, b"\0") + b"\x55\xaa"
open(sys.argv[1], "wb").write(sec)
