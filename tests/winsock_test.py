# SM-4 item 2: WinSock in the Windows layer. tests/mk_ws_pe.py makes a Windows program that calls ws2_32 and prints 16 numbers (8 bytes each); this test runs it with simucli
# and compares each number with what Windows documents (MSDN, WinSock): the working of each is in the head of mk_ws_pe.py. (python3 -I tests/winsock_test.py [SIMUCLI])
import os, struct, subprocess, sys, tempfile
here = os.path.dirname(os.path.abspath(__file__))
S = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(here, "..", "_out", "simucli"))
tmp = tempfile.mkdtemp(prefix="wstest")
exe = os.path.join(tmp, "ws.exe")
subprocess.check_call([sys.executable, "-I", os.path.join(here, "mk_ws_pe.py"), exe])
r = subprocess.run([S, "run", exe], capture_output=True, cwd=tmp, timeout=60)
bad = 0
def check(name, ok, got=None):
    global bad
    print(("PASS  " if ok else "FAIL  ") + name + ("" if ok else "   got: %r" % (got,)))
    if not ok: bad += 1
check("the program prints 16 numbers of 8 bytes", len(r.stdout) == 128, (len(r.stdout), r.stderr[:200]))
if len(r.stdout) == 128:
    v = struct.unpack("<16q", r.stdout)
    INVALID = -1
    check("WSAStartup(0x202) = 0", v[0] == 0, v[0])
    check("socket(AF_INET, SOCK_STREAM, 0) is a socket (not INVALID_SOCKET)", v[1] not in (0, INVALID), v[1])
    check("ioctlsocket(FIONBIO, 1) = 0", v[2] == 0, v[2])
    check("recv on a socket that is not connected = SOCKET_ERROR (-1)", v[3] == -1, v[3])
    check("... and WSAGetLastError = WSAENOTCONN (10057)", v[4] == 10057, v[4])
    check("socket(AF_INET, SOCK_DGRAM, 0) is a socket", v[5] not in (0, INVALID), v[5])
    check("ioctlsocket(FIONBIO, 1) on it = 0", v[6] == 0, v[6])
    check("bind to 127.0.0.1 port 0 = 0", v[7] == 0, v[7])
    check("recvfrom on a non-blocking socket with nothing = SOCKET_ERROR", v[8] == -1, v[8])
    check("... and WSAGetLastError = WSAEWOULDBLOCK (10035)", v[9] == 10035, v[9])
    check("select for reading, time 0, nothing to read = 0", v[10] == 0, v[10])
    check("select for writing, time 0: the UDP socket is ready = 1", v[11] == 1, v[11])
    check("getaddrinfo(\"127.0.0.1\", \"80\") = 0", v[12] == 0, v[12])
    check("ai_family = AF_INET (2) and ai_socktype = SOCK_STREAM (1)", v[13] == (1 << 32) | 2, hex(v[13] & 0xffffffffffffffff))
    # sockaddr_in: family 2 (2 bytes), the port 80 in network order (00 50), the address 127.0.0.1 (7f 00 00 01): the first 8 bytes read as a number
    check("ai_addr is AF_INET, port 80, 127.0.0.1", v[14] == 0x0100007f50000002, hex(v[14] & 0xffffffffffffffff))
    check("getaddrinfo(\"localhost\", \"http\") = 0", v[15] == 0, v[15])
print("winsock_test: " + ("all PASS" if bad == 0 else "FAILED %d" % bad))
sys.exit(1 if bad else 0)
