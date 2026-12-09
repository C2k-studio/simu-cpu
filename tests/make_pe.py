#!/usr/bin/env python3
"""make_pe.py OUT [MESSAGE [EXITCODE]]: writes a small 64-bit Windows program (a PE file) that prints MESSAGE through kernel32
(GetStdHandle, WriteFile) and ends with ExitProcess(EXITCODE). No compiler of Windows is needed: this is how simucli tests its Windows layer
until jexcmp writes PE files itself. The file has a real import table (one descriptor, kernel32.dll), image base 0x400000."""
import struct, sys

out = sys.argv[1]
msg = (sys.argv[2] if len(sys.argv) > 2 else "hello from a windows program\n").encode().decode("unicode_escape").encode()
code_exit = int(sys.argv[3]) if len(sys.argv) > 3 else 42

TEXT_RVA, DATA_RVA = 0x1000, 0x2000
funcs = ["GetStdHandle", "WriteFile", "ExitProcess"]
# the data section: descriptors, ILT, IAT, names, dll name, message
desc_off = 0
ilt_off = 40
iat_off = ilt_off + 8 * (len(funcs) + 1)
names_off = iat_off + 8 * (len(funcs) + 1)
name_rvas = []
blob = b""
for f in funcs:
    name_rvas.append(DATA_RVA + names_off + len(blob))
    e = struct.pack("<H", 0) + f.encode() + b"\0"
    if len(e) % 2: e += b"\0"
    blob += e
dll_off = names_off + len(blob)
blob += b"KERNEL32.dll\0"
if len(blob) % 2: blob += b"\0"
msg_off = names_off + len(blob)
blob += msg
data = bytearray(names_off) + blob
struct.pack_into("<IIIII", data, desc_off, DATA_RVA + ilt_off, 0, 0, DATA_RVA + dll_off, DATA_RVA + iat_off)
for i, r in enumerate(name_rvas):
    struct.pack_into("<Q", data, ilt_off + 8 * i, r)
    struct.pack_into("<Q", data, iat_off + 8 * i, r)
iat = {f: DATA_RVA + iat_off + 8 * i for i, f in enumerate(funcs)}

code = bytearray()
def call_iat(name):
    global code
    end = TEXT_RVA + len(code) + 6
    code += b"\xff\x15" + struct.pack("<i", iat[name] - end)
code += b"\x48\x83\xec\x38"                         # sub rsp, 0x38     (shadow space 32, the 5th argument, alignment)
code += b"\xb9\xf5\xff\xff\xff"                     # mov ecx, -11      (STD_OUTPUT_HANDLE)
call_iat("GetStdHandle")
code += b"\x48\x89\xc1"                             # mov rcx, rax
end = TEXT_RVA + len(code) + 7
code += b"\x48\x8d\x15" + struct.pack("<i", DATA_RVA + msg_off - end)   # lea rdx, [rip + message]
code += b"\x41\xb8" + struct.pack("<I", len(msg))   # mov r8d, length
code += b"\x4c\x8d\x4c\x24\x30"                     # lea r9, [rsp + 0x30]   (where WriteFile says how many bytes)
code += b"\x48\xc7\x44\x24\x20\x00\x00\x00\x00"     # mov qword [rsp + 0x20], 0   (the 5th argument: no overlapped)
call_iat("WriteFile")
code += b"\xb9" + struct.pack("<I", code_exit)      # mov ecx, exit code
call_iat("ExitProcess")

def pad(b, n):
    return bytes(b) + b"\0" * ((-len(b)) % n)
text_raw, data_raw = pad(code, 0x200), pad(data, 0x200)
size_image = 0x3000
dos = b"MZ" + b"\0" * 58 + struct.pack("<I", 0x80)
dos = pad(dos, 0x80)
coff = struct.pack("<HHIIIHH", 0x8664, 2, 0, 0, 0, 240, 0x22)
opt = struct.pack("<HBBIIIIIQIIHHHHHHIIIIHHQQQQII", 0x20b, 14, 0, len(text_raw), len(data_raw), 0, TEXT_RVA, TEXT_RVA,
                  0x400000, 0x1000, 0x200, 6, 0, 0, 0, 6, 0, 0, size_image, 0x200, 0, 3, 0, 0x100000, 0x1000, 0x100000, 0x1000, 0, 16)
dirs = bytearray(128)
struct.pack_into("<II", dirs, 8, DATA_RVA, 40)                       # the import directory
struct.pack_into("<II", dirs, 12 * 8, DATA_RVA + iat_off, 8 * (len(funcs) + 1))   # the import address table
sec = lambda n, vs, va, rs, ro, ch: n.ljust(8, b"\0") + struct.pack("<IIIIIIHHI", vs, va, rs, ro, 0, 0, 0, 0, ch)
sections = sec(b".text", len(code), TEXT_RVA, len(text_raw), 0x200, 0x60000020) + sec(b".idata", len(data), DATA_RVA, len(data_raw), 0x400, 0xC0000040)
headers = pad(dos + b"PE\0\0" + coff + opt + bytes(dirs) + sections, 0x200)
assert len(headers) == 0x200, len(headers)
open(out, "wb").write(headers + text_raw + data_raw)
