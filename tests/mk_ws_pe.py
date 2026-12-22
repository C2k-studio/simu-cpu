#!/usr/bin/env python3
"""mk_ws_pe.py OUT: writes a 64-bit Windows program (a PE file) that calls WinSock (ws2_32) and prints the results of its calls as 16 numbers of 8 bytes on the standard output.
tests/winsock_test.py runs it with simucli and compares the numbers with what Windows documents (MSDN). Like tests/make_pe.py: no compiler of Windows is needed.
The calls (slot = the place of the result): 0 WSAStartup, 1 socket TCP, 2 ioctlsocket FIONBIO, 3 recv on a socket that is not connected, 4 WSAGetLastError, 5 socket UDP,
6 ioctlsocket FIONBIO, 7 bind 127.0.0.1:0, 8 recvfrom that has nothing, 9 WSAGetLastError, 10 select for reading (nothing there), 11 select for writing (ready),
12 getaddrinfo("127.0.0.1", "80"), 13 ai_family and ai_socktype of the answer, 14 the first 8 bytes of its address, 15 getaddrinfo("localhost", "http") -> the same 8 bytes."""
import struct, sys
out = sys.argv[1]
TEXT, DATA = 0x1000, 0x2000
imports = [("KERNEL32.dll", ["GetStdHandle", "WriteFile", "ExitProcess"]),
           ("WS2_32.dll", ["WSAStartup", "socket", "ioctlsocket", "recv", "WSAGetLastError", "bind", "recvfrom", "select", "getaddrinfo", "freeaddrinfo"])]
# the import tables
nd = len(imports) + 1
desc_off = 0
pos = nd * 20
ilt = {}; iat = {}
for dll, fs in imports:
    ilt[dll] = pos; pos += 8 * (len(fs) + 1)
iat_start = pos
for dll, fs in imports:
    iat[dll] = pos; pos += 8 * (len(fs) + 1)
iat_end = pos
names_off = pos
blob = bytearray()
name_rva = {}
for dll, fs in imports:
    for f in fs:
        name_rva[f] = DATA + names_off + len(blob)
        e = struct.pack("<H", 0) + f.encode() + b"\0"
        if len(e) % 2: e += b"\0"
        blob += e
dll_rva = {}
for dll, fs in imports:
    dll_rva[dll] = DATA + names_off + len(blob)
    blob += dll.encode() + b"\0"
    if len(blob) % 2: blob += b"\0"
while (names_off + len(blob)) % 16: blob += b"\0"
user = names_off + len(blob)                 # the data of the program starts here
# the data of the program (offsets from `user`)
O_WSADATA = 0; O_ONE = 512; O_SOCKADDR = 528; O_BUF = 560; O_FDR = 592; O_FDW = 608; O_TV0 = 624; O_RES = 640; O_RESP = 768; O_RESP2 = 776; O_TMP = 784
O_STR_NODE1 = 800; O_STR_SERV1 = 816; O_STR_LOCAL = 832; O_STR_HTTP = 848; O_SIZE = 1024
prog = bytearray(O_SIZE)
struct.pack_into("<I", prog, O_ONE, 1)
prog[O_SOCKADDR:O_SOCKADDR + 8] = bytes([2, 0, 0, 0, 127, 0, 0, 1])
struct.pack_into("<I", prog, O_FDR, 1); struct.pack_into("<I", prog, O_FDW, 1)
prog[O_STR_NODE1:O_STR_NODE1 + 10] = b"127.0.0.1\0"; prog[O_STR_SERV1:O_STR_SERV1 + 3] = b"80\0"
prog[O_STR_LOCAL:O_STR_LOCAL + 10] = b"localhost\0"; prog[O_STR_HTTP:O_STR_HTTP + 5] = b"http\0"
data = bytearray(names_off) + blob + prog
for i, (dll, fs) in enumerate(imports):
    struct.pack_into("<IIIII", data, i * 20, DATA + ilt[dll], 0, 0, dll_rva[dll], DATA + iat[dll])
    for j, f in enumerate(fs):
        struct.pack_into("<Q", data, ilt[dll] + 8 * j, name_rva[f]); struct.pack_into("<Q", data, iat[dll] + 8 * j, name_rva[f])
iatfn = {}
for dll, fs in imports:
    for j, f in enumerate(fs): iatfn[f] = DATA + iat[dll] + 8 * j
code = bytearray()
def rva_here(): return TEXT + len(code)
def rip(opbytes, target_rva, tail=0):
    """emits opbytes + disp32 (relative to the end of the instruction)"""
    global code
    code += opbytes
    end = TEXT + len(code) + 4 + tail
    code += struct.pack("<i", target_rva - end)
def D(off): return DATA + user + off
REGS = [(b"\x48\xb9", b"\x48\x8d\x0d", b"\x48\x8b\x0d"), (b"\x48\xba", b"\x48\x8d\x15", b"\x48\x8b\x15"), (b"\x49\xb8", b"\x4c\x8d\x05", b"\x4c\x8b\x05"), (b"\x49\xb9", b"\x4c\x8d\x0d", b"\x4c\x8b\x0d")]
def arg(i, a):
    kind, v = a
    global code
    if i < 4:
        imm, lea, mov = REGS[i]
        if kind == "imm": code += imm + struct.pack("<Q", v & 0xffffffffffffffff)
        elif kind == "d": rip(lea, D(v))
        elif kind == "m": rip(mov, D(v))           # the 8 bytes at the place
    else:
        if kind == "imm": code += b"\x48\xb8" + struct.pack("<Q", v & 0xffffffffffffffff)
        elif kind == "d": rip(b"\x48\x8d\x05", D(v))
        elif kind == "m": rip(b"\x48\x8b\x05", D(v))
        code += b"\x48\x89\x44\x24" + bytes([0x20 + 8 * (i - 4)])      # mov [rsp + 0x20 + ...], rax
NCALL = [0]
LIMIT = int(sys.argv[2]) if len(sys.argv) > 2 else 999
def call(fn, args=(), slot=None, also=None):
    global code
    if fn not in ("GetStdHandle", "WriteFile", "ExitProcess"):
        NCALL[0] += 1
        if NCALL[0] > LIMIT: return
    for i, a in enumerate(args): arg(i, a)
    rip(b"\xff\x15", iatfn[fn])
    if slot is not None: rip(b"\x48\x89\x05", D(O_RES + 8 * slot))     # mov [slot], rax
    if also is not None: rip(b"\x48\x89\x05", D(also))
def deref(slot, base, d1, d2=None):
    """slot = the 8 bytes at [[base] + d1] (or [[[base] + d1] + d2])"""
    global code
    if NCALL[0] > LIMIT: return
    rip(b"\x48\x8b\x05", D(base))
    code += b"\x48\x8b\x80" + struct.pack("<i", d1)
    if d2 is not None: code += b"\x48\x8b\x80" + struct.pack("<i", d2)
    rip(b"\x48\x89\x05", D(O_RES + 8 * slot))
imm = lambda v: ("imm", v); d = lambda o: ("d", o)
code += b"\x48\x83\xec\x58"                                              # sub rsp, 0x58
call("WSAStartup", [imm(0x202), d(O_WSADATA)], 0)
call("socket", [imm(2), imm(1), imm(0)], 1)
call("ioctlsocket", [("m", O_RES + 8), imm(0x8004667E), d(O_ONE)], 2)
call("recv", [("m", O_RES + 8), d(O_BUF), imm(8), imm(0)], 3)
call("WSAGetLastError", [], 4)
call("socket", [imm(2), imm(2), imm(0)], 5, also=O_FDR + 8)
rip(b"\x48\x8b\x05", D(O_RES + 40)); rip(b"\x48\x89\x05", D(O_FDW + 8))       # the same handle in the set for writing
call("ioctlsocket", [("m", O_RES + 40), imm(0x8004667E), d(O_ONE)], 6)
call("bind", [("m", O_RES + 40), d(O_SOCKADDR), imm(16)], 7)
call("recvfrom", [("m", O_RES + 40), d(O_BUF), imm(8), imm(0), imm(0), imm(0)], 8)
call("WSAGetLastError", [], 9)
call("select", [imm(0), d(O_FDR), imm(0), imm(0), d(O_TV0)], 10)
call("select", [imm(0), imm(0), d(O_FDW), imm(0), d(O_TV0)], 11)
call("getaddrinfo", [d(O_STR_NODE1), d(O_STR_SERV1), imm(0), d(O_RESP)], 12)
deref(13, O_RESP, 4)                                                       # ai_family (4 bytes) and ai_socktype (4 bytes)
deref(14, O_RESP, 32, 0)                                                   # ai_addr: the first 8 bytes of the sockaddr
call("getaddrinfo", [d(O_STR_LOCAL), d(O_STR_HTTP), imm(0), d(O_RESP2)], 15)
# print the 16 results: WriteFile(GetStdHandle(-11), results, 128, &tmp, 0)
call("GetStdHandle", [imm(-11)])
code += b"\x48\x89\xc1"                                                    # mov rcx, rax
code += REGS[1][1] and b""
rip(b"\x48\x8d\x15", D(O_RES))                                             # lea rdx, results
code += b"\x41\xb8" + struct.pack("<I", 128)                              # mov r8d, 128
rip(b"\x4c\x8d\x0d", D(O_TMP))                                             # lea r9, tmp
code += b"\x48\xc7\x44\x24\x20\x00\x00\x00\x00"                           # the 5th argument 0
rip(b"\xff\x15", iatfn["WriteFile"])
code += b"\x31\xc9"                                                        # xor ecx, ecx
rip(b"\xff\x15", iatfn["ExitProcess"])
def pad(b, n): return bytes(b) + b"\0" * ((-len(b)) % n)
text_raw, data_raw = pad(code, 0x200), pad(data, 0x200)
size_image = 0x3000
dos = pad(b"MZ" + b"\0" * 58 + struct.pack("<I", 0x80), 0x80)
coff = struct.pack("<HHIIIHH", 0x8664, 2, 0, 0, 0, 240, 0x22)
opt = struct.pack("<HBBIIIIIQIIHHHHHHIIIIHHQQQQII", 0x20b, 14, 0, len(text_raw), len(data_raw), 0, TEXT, TEXT, 0x400000, 0x1000, 0x200, 6, 0, 0, 0, 6, 0, 0, size_image, 0x200, 0, 3, 0, 0x100000, 0x1000, 0x100000, 0x1000, 0, 16)
dirs = bytearray(128)
struct.pack_into("<II", dirs, 8, DATA, nd * 20)
struct.pack_into("<II", dirs, 12 * 8, DATA + iat_start, iat_end - iat_start)
sec = lambda n, vs, va, rs, ro, ch: n.ljust(8, b"\0") + struct.pack("<IIIIIIHHI", vs, va, rs, ro, 0, 0, 0, 0, ch)
sections = sec(b".text", len(code), TEXT, len(text_raw), 0x200, 0x60000020) + sec(b".idata", len(data), DATA, len(data_raw), 0x200 + len(text_raw), 0xC0000040)
headers = pad(dos + b"PE\0\0" + coff + opt + bytes(dirs) + sections, 0x200)
assert len(headers) == 0x200, len(headers)
open(out, "wb").write(headers + text_raw + data_raw)
