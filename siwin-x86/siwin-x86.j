// siwin -- the Windows layer of simucli (the file is siwin-x86.j).   (license: MPL-2.0)
// It loads a 64-bit Windows program (a PE file) into the guest memory of the x86-64 core, and answers the calls the program makes to
// kernel32.dll itself, one function at a time (a table by name, no DLL is loaded). It is its own part of the engine: it is taken out by
// not installing it (the front end calls x86_set_os: the core does not know this file). The functions are added as programs need them.
// The program is found by the import table: each imported function gets a place in the "hook" page; a call that lands there is answered here.

#import "simu-guest"            // GuestState and Personality: the place where the core and this layer meet (simu-core)
#import "simu-host"             // the name of the program and its options, for a message (simu-core)

// WHAT THE CORE LENDS (a GuestState, taken by win_bind): pointers into the core, so that the layer reads and writes the real cells. The layer knows no name of the core.
char^ wmem;                     // the guest memory: the guest address a is wmem[a]
i64 wsize;                      // its size in bytes
i64^ wregs;                     // rax rcx rdx rbx rsp rbp rsi rdi r8 .. r15
i64^ wrip;
i64^ wfs;                       // the base of FS
i64^ wrun;                      // 1 while the program runs
i64^ wexit;                     // the exit code
i64^ wbrk0;                     // the heap: its start and its end
i64^ wbrk;
i64^ wmmap;
i64 wv_at[64]; i64 wv_len[64]; i64 wv_n;                // the places that VirtualAlloc gave from the top (to give them back)
void wv_zero(i64 at, i64 len) {
    if len <= 0 || at < 0 || at + len > wsize { return; }
    if (at & 4095) == 0 && (len & 4095) == 0 && len >= 65536 { Sys::call(233, (i64)(wmem + at), len, 4, 0, 0, 0); return; }     // madvise(MADV_DONTNEED): the host gives the pages back, they read as zero
    for i in 0..len { wmem[at + i] = 0; }
}
void wv_note(i64 at, i64 len) { if wv_n < 64 { wv_at[wv_n] = at; wv_len[wv_n] = len; wv_n += 1; } }
void wv_release(i64 at) {
    for k in 0..wv_n {
        if wv_at[k] == at {
            wv_zero(at, wv_len[k]);
            if at + wv_len[k] == wmmap[0] { wmmap[0] = at; }          // the top: the place is free for the next call (a place in the middle stays used)
            wv_n -= 1; wv_at[k] = wv_at[wv_n]; wv_len[k] = wv_len[wv_n];
            return;
        }
    }
}
void wv_decommit(i64 at, i64 len) { wv_zero(at, (len + 4095) & ~4095); }                     // the next free address for a map

void win_bind(GuestState^ g) {
    wmem = g^.mem; wsize = g^.size; wregs = g^.regs; wrip = g^.rip; wfs = g^.fsbase;
    wrun = g^.running; wexit = g^.exit_code; wbrk0 = g^.brk_start; wbrk = g^.brk_cur; wmmap = g^.mmap_next;
}

// a fault of the program: the message, the program stops with the code 139 (the same words as the core says for its own faults)
void win_fault(String msg) {
    jerr << host_prefix() << msg << " at rip=0x" << tohex(wrip[0]) << "\n";
    wrun[0] = 0;
    wexit[0] = 139;
}

// the memory of the guest: flat (a Windows program runs without paging), a reading or a writing outside it is a fault
i64 win_rd(i64 a, i64 sz) {
    if a < 4096 || a + sz > wsize { win_fault("read outside the memory (" + tohex(a) + ")"); return 0; }
    if sz == 8 { i64^ p = (i64^)@wmem[a]; return p[0]; }
    if sz == 4 { int^ q = (int^)@wmem[a]; return q[0] & 4294967295; }
    i64 v = 0;
    i64 i = sz - 1;
    while i >= 0 { v = (v << 8) | (wmem[a + i] & 255); i -= 1; }
    return v;
}

void win_wr(i64 a, i64 sz, i64 v) {
    if a < 4096 || a + sz > wsize { win_fault("write outside the memory (" + tohex(a) + ")"); return; }
    if sz == 8 { i64^ p = (i64^)@wmem[a]; p[0] = v; return; }
    if sz == 4 { int^ q = (int^)@wmem[a]; q[0] = (int)(v & 4294967295); return; }
    for i in 0..sz { wmem[a + i] = (char)(v & 255); v = v >> 8; }
}

i64 win_ws_err;                 // the last error of a WinSock call (WSAGetLastError)
i64 win_on;                     // 1 when the program that runs is a Windows program
String[] win_names;             // the imported functions, by number (the hook address of function k is win_hook() + 16 * k)

i64 win_hook() { return 0x3ff00000; }                  // the page of the hooks, near the top of the guest memory (the stack is above it)

i64 win_u16(String f, i64 o) { return (f[o] & 255) | ((f[o + 1] & 255) << 8); }
i64 win_u32(String f, i64 o) { return win_u16(f, o) | (win_u16(f, o + 2) << 16); }
i64 win_u64(String f, i64 o) { return win_u32(f, o) | (win_u32(f, o + 4) << 32); }

// the guest memory
i64 win_g32(i64 a) { return win_rd(a, 4); }
String win_gstring(i64 a) {
    String s = "";
    i64 n = 0;
    while wmem[a + n] != 0 && n < 256 { s = s + wmem[a + n]; n += 1; }
    return s;
}

// a name from the file at an offset (a zero ends it)
String win_fstring(String f, i64 o) {
    String s = "";
    i64 n = 0;
    while o + n < f.len && f[o + n] != 0 && n < 256 { s = s + f[o + n]; n += 1; }
    return s;
}

// the two names are the same, whatever the case of the letters (KERNEL32.dll = kernel32.DLL)
bool win_same(String a, String lit) {
    if a.len != lit.len { return false; }
    for i = 0 < a.len; i++ { if (a[i] | 32) != (lit[i] | 32) { return false; } }
    return true;
}

// 1 when the bytes are a PE file of a 64-bit x86 program
// true when the name is one of the two
bool win_either(String fn, String x, String y) {
    if win_same(fn, x) { return true; }
    return win_same(fn, y);
}

bool win_is_pe64(String f) {
    if f.len < 0x100 || f[0] != 'M' || f[1] != 'Z' { return false; }
    i64 pe = win_u32(f, 0x3c);
    if pe < 0 || pe + 24 > f.len { return false; }
    if f[pe] != 'P' || f[pe + 1] != 'E' || f[pe + 2] != 0 || f[pe + 3] != 0 { return false; }
    return win_u16(f, pe + 4) == 0x8664;
}

// the RVA of an address inside a section of the file -> the offset in the file (the headers are taken as one section)
i64 win_rva_to_off(String f, i64 rva) {
    i64 pe = win_u32(f, 0x3c);
    i64 nsec = win_u16(f, pe + 6);
    i64 optsize = win_u16(f, pe + 20);
    i64 sec = pe + 24 + optsize;
    for i = 0 < nsec; i++ {
        i64 s = sec + i * 40;
        i64 vsize = win_u32(f, s + 8);
        i64 va = win_u32(f, s + 12);
        i64 raw = win_u32(f, s + 20);
        if rva >= va && rva < va + vsize { return raw + (rva - va); }
    }
    return rva;                                                    // the headers: the file and the image agree
}

// load a PE file: 1 when it is ready to run (the reason is said when it is not)
String win_exe_path;                                             // the program as the host sees it (absolute), for GetModuleFileNameW

i64 win_load(String path, String f) {
    win_exe_path = path + "";
    if win_exe_path.len > 0 && win_exe_path[0] != '/' {
        char cwb[1024];
        i64 cn = Sys::call(SYS_GETCWD, (i64)@cwb, 1000, 0, 0, 0, 0);
        if cn > 1 { String cw = ""; for q = 0 < cn - 1; q++ { cw.push(cwb[q]); } win_exe_path = cw + "/" + path; }
    }
    i64 pe = win_u32(f, 0x3c);
    i64 opt = pe + 24;
    if win_u16(f, opt) != 0x20b { jerr << host_prefix() << path << " is not a PE32+ program\n"; return 0; }
    i64 entry = win_u32(f, opt + 16);
    i64 base = win_u64(f, opt + 24);
    i64 size_image = win_u32(f, opt + 56);
    i64 size_headers = win_u32(f, opt + 60);
    i64 dll = win_u16(f, pe + 22) & 0x2000;
    if dll != 0 { jerr << host_prefix() << path << " is a DLL; simucli runs programs (.exe)\n"; return 0; }
    if base < 0x10000 || base + size_image > wsize / 2 {
        jerr << host_prefix() << "the image of " << path << " is at 0x" << tohex(base) << " (" << size_image << " bytes): simucli loads programs whose base is below 0x" << tohex(wsize / 2) << " (a program of jexcmp has 0x400000); relocation is not done yet\n";
        return 0;
    }
    i64 hn = size_headers;
    if hn > f.len { hn = f.len; }
    for i = 0 < hn; i++ { wmem[base + i] = f[i]; }
    i64 nsec = win_u16(f, pe + 6);
    i64 optsize = win_u16(f, pe + 20);
    i64 sec = pe + 24 + optsize;
    for i = 0 < nsec; i++ {
        i64 s = sec + i * 40;
        i64 va = win_u32(f, s + 12);
        i64 rawsize = win_u32(f, s + 16);
        i64 raw = win_u32(f, s + 20);
        if raw + rawsize > f.len { jerr << host_prefix() << "a section of " << path << " is cut off\n"; return 0; }
        for k = 0 < rawsize; k++ { wmem[base + va + k] = f[raw + k]; }
    }
    // the import table: every function gets a hook; the slot of the import address table (IAT) holds its address
    win_names = arr(16);
    win_names.push("<return of the entry>");                      // hook 0: the entry function returned
    win_names.push("<return of a thread>");                       // hook 1: a thread function returned
    wt_init();
    i64 imp_rva = win_u32(f, opt + 112 + 8);
    if imp_rva != 0 {
        i64 d = win_rva_to_off(f, imp_rva);
        while win_u32(f, d + 12) != 0 {
            String dllname = win_fstring(f, win_rva_to_off(f, win_u32(f, d + 12)));
            i64 oft = win_u32(f, d);                              // OriginalFirstThunk (the names)
            i64 ft = win_u32(f, d + 16);                          // FirstThunk (the IAT: where the addresses go)
            if oft == 0 { oft = ft; }
            i64 k = 0;
            while true {
                i64 th = win_u64(f, win_rva_to_off(f, oft) + k * 8);
                if th == 0 { break; }
                String fname = "";
                if (th >> 63) != 0 { fname = "#" + stg(th & 0xffff); }
                else { fname = win_fstring(f, win_rva_to_off(f, th & 0x7fffffff) + 2); }
                win_names.push(dllname + "!" + fname);
                i64 hook = win_hook() + 16 * (win_names.len - 1);
                win_wr(base + ft + k * 8, 8, hook);
                k += 1;
            }
            d += 20;
        }
    }
    // the stack: a return address (hook 0) so that a return from the entry ends the program; rsp + 8 is a multiple of 16, as after a call
    i64 sp = ((wsize - 4096) & ~15) - 8;
    win_wr(sp, 8, win_hook());
    wregs[4] = sp;
    wrip[0] = base + entry;
    wbrk0[0] = (base + size_image + 4095) & ~4095;
    wbrk[0] = wbrk0[0];
    wmmap[0] = wsize / 2;
    win_on = 1;
    return 1;
}

// functions that only have to answer: yes (1), or nothing (0)
bool win_one(String fn) {
    if win_same(fn, "SetThreadStackGuarantee") { return true; }
    if win_same(fn, "AddVectoredExceptionHandler") { return true; }
    if win_same(fn, "SetConsoleOutputCP") { return true; }
    if win_same(fn, "SetConsoleMode") { return true; }
    return false;
}
bool win_zero(String fn) {
    if win_same(fn, "GetConsoleMode") { return true; }
    if win_same(fn, "GetConsoleScreenBufferInfo") { return true; }          // not a console
    if win_same(fn, "GetNumberOfConsoleInputEvents") { return true; }
    return false;
}

// the files the program opened (only these may be read, written and closed by it) and the words after the program
bool win_fd[1024];
String[] win_args;                     // copies of the words after the program (not the array of the caller, which may be freed)

bool win_may(i64 fd) { if fd >= 0 && fd <= 2 { return true; } if fd < 0 || fd >= 1024 { return false; } return win_fd[fd]; }

// a UTF-16 path of the guest -> UTF-8, with '/' for '\'
String win_wpath(i64 a) {
    String s = "";
    i64 n = 0;
    while n < 1024 && a >= 0 && a + 2 * n + 4 < wsize {
        i64 c = win_rd(a + 2 * n, 2);
        if c == 0 { break; }
        n += 1;
        if c >= 0xd800 && c < 0xdc00 { c = 0x10000 + ((c - 0xd800) << 10) + (win_rd(a + 2 * n, 2) - 0xdc00); n += 1; }
        if c == 92 { c = '/'; }
        char b = 0;
        if c < 128 { b = c; s.push(b); }
        else if c < 0x800 { b = 0xc0 | (c >> 6); s.push(b); b = 0x80 | (c & 63); s.push(b); }
        else if c < 0x10000 { b = 0xe0 | (c >> 12); s.push(b); b = 0x80 | ((c >> 6) & 63); s.push(b); b = 0x80 | (c & 63); s.push(b); }
        else { b = 0xf0 | (c >> 18); s.push(b); b = 0x80 | ((c >> 12) & 63); s.push(b); b = 0x80 | ((c >> 6) & 63); s.push(b); b = 0x80 | (c & 63); s.push(b); }
    }
    return s;
}

// CreateFile2(name, access, share, disposition): the flags of open
i64 win_lasterr;
i64 win_tfr;
#import "win_font"
#import "siwin-x86-threads"                                                 // GetLastError

i64 win_open(i64 name, i64 access, i64 how) {
    i64 flags = 0;
    bool w = (access & 0x40000000) != 0 || (access & 4) != 0;
    bool r = (access & 0x80000000) != 0;
    if w { flags = 1; }
    if w && r { flags = 2; }
    if (access & 4) != 0 { flags = flags | 1024; }
    how = how & 0xffffffff;
    if how == 1 { flags = flags | 64 | 128; }
    if how == 2 { flags = flags | 64 | 512; }
    if how == 4 { flags = flags | 64; }
    if how == 5 { flags = flags | 512; }
    String path = win_wpath(name);
    char^ cp = path.c();                     // .c(): (char^) of a String is the address of the String itself, not of its text
    i64 fd = Sys::open(cp, flags, 420);
    if fd < 0 {                                                      // GetLastError says why (the number of Windows for the error of the host): 2 not found, 3 no path, 5 refused, 80 it is there
        win_lasterr = 2;
        if fd == -20 { win_lasterr = 3; }
        if fd == -13 || fd == -21 { win_lasterr = 5; }
        if fd == -17 { win_lasterr = 80; }
        return -1;
    }
    if fd >= 1024 { Sys::close(fd); return -1; }
    win_fd[fd] = true;
    return 0x100 + fd;
}

// the command line (UTF-16, bytes as they are): the program, then the words after it, each in quotes
i64 win_cmdline() {
    i64 at = wmmap[0]; wmmap[0] += 65536;
    i64 n = 0;
    win_wr(at, 2, 'a'); n = 1;
    for i = 0 < win_args.len; i++ {
        String a = win_args[i] + "";
        if n + a.len + 4 > 32000 { break; }
        win_wr(at + 2 * n, 2, ' '); n += 1;
        win_wr(at + 2 * n, 2, '"'); n += 1;
        i64 bs = 0;
        for k = 0 < a.len; k++ {
            i64 ch = a[k] & 255;
            if ch == 92 { bs += 1; }
            else {
                if ch == '"' { for q = 0 < bs + 1; q++ { win_wr(at + 2 * n, 2, 92); n += 1; } }
                bs = 0;
            }
            if ch == 92 { win_wr(at + 2 * n, 2, 92); n += 1; } else { win_wr(at + 2 * n, 2, ch); n += 1; }
        }
        for q = 0 < bs; q++ { win_wr(at + 2 * n, 2, 92); n += 1; }
        win_wr(at + 2 * n, 2, '"'); n += 1;
    }
    win_wr(at + 2 * n, 2, 0);
    return at;
}

// MultiByteToWideChar (UTF-8): (code page, flags, source, bytes or -1, dest, room in units) -> units; room 0: only count
i64 win_widen(i64 src, i64 len, i64 dst, i64 room) {
    len = len & 0xffffffff; room = room & 0xffffffff;
    if len == 0xffffffff { len = 0; while src + len < wsize && wmem[src + len] != 0 { len += 1; } len += 1; }
    if src < 0 || src + len > wsize || dst < 0 || dst + 2 * room > wsize { return 0; }
    i64 n = 0;
    i64 i = 0;
    while i < len {
        i64 c = wmem[src + i] & 255;
        i64 more = 0;
        if c >= 0xf0 { c = c & 7; more = 3; } else if c >= 0xe0 { c = c & 15; more = 2; } else if c >= 0xc0 { c = c & 31; more = 1; }
        i += 1;
        for k = 0 < more; k++ { if i < len { c = (c << 6) | (wmem[src + i] & 63); i += 1; } }
        if c >= 0x10000 {
            if room != 0 { if n + 2 > room { return 0; } win_wr(dst + 2 * n, 2, 0xd800 + ((c - 0x10000) >> 10)); win_wr(dst + 2 * n + 2, 2, 0xdc00 + ((c - 0x10000) & 1023)); }
            n += 2;
        } else {
            if room != 0 { if n + 1 > room { return 0; } win_wr(dst + 2 * n, 2, c); }
            n += 1;
        }
    }
    return n;
}

// WideCharToMultiByte (UTF-8): (source, units or -1, dest, room in bytes) -> bytes; room 0: only count
i64 win_narrow(i64 src, i64 len, i64 dst, i64 room) {
    len = len & 0xffffffff; room = room & 0xffffffff;
    if len == 0xffffffff { len = 0; while src + 2 * len + 2 <= wsize && win_rd(src + 2 * len, 2) != 0 { len += 1; } len += 1; }
    if src < 0 || src + 2 * len > wsize || dst < 0 || dst + room > wsize { return 0; }
    i64 n = 0;
    i64 i = 0;
    while i < len {
        i64 c = win_rd(src + 2 * i, 2);
        i += 1;
        if c >= 0xd800 && c < 0xdc00 && i < len { c = 0x10000 + ((c - 0xd800) << 10) + (win_rd(src + 2 * i, 2) - 0xdc00); i += 1; }
        i64 k = 1;
        if c >= 0x10000 { k = 4; } else if c >= 0x800 { k = 3; } else if c >= 128 { k = 2; }
        if room != 0 {
            if n + k > room { return 0; }
            if k == 1 { wmem[dst + n] = c; }
            else {
                i64 lead = 0xc0; if k == 3 { lead = 0xe0; } if k == 4 { lead = 0xf0; }
                wmem[dst + n] = lead | (c >> (6 * (k - 1)));
                for j = 1 < k; j++ { wmem[dst + n + j] = 0x80 | ((c >> (6 * (k - 1 - j))) & 63); }
            }
        }
        n += k;
    }
    return n;
}

// times and folders. A time of Windows (FILETIME) counts 100 ns from the year 1601.

i64 win_filetime() { return Time::now_ms() * 10000 + 116444736000000000; }

// GetFileAttributesExW(name, level, data): attributes at 0, three times, the size (high at 28, low at 32)
i64 win_attr(i64 name, i64 data) {
    String path = win_wpath(name);
    if data < 0 || data + 40 > wsize { return 0; }
    for i = 0 < 40; i++ { wmem[data + i] = 0; }
    if Dir::exists(path + "") { win_wr(data, 4, 16); return 1; }
    i64 fd = Sys::open(path.c(), 0, 0);                 // the same way the program opens it
    if fd < 0 { win_lasterr = 2; return 0; }
    i64 size = Sys::lseek(fd, 0, 2);
    Sys::close(fd);
    if size < 0 { size = 0; }
    win_wr(data, 4, 128);
    win_wr(data + 20, 8, win_filetime());
    win_wr(data + 28, 4, size >> 32);
    win_wr(data + 32, 4, size);
    return 1;
}

i64 win_done(bool ok) { if ok { return 1; } win_lasterr = 2; return 0; }

// WinSock: the error of this machine (a negative errno of the call) as the number of WSAGetLastError
i64 win_ws_map(i64 r) {
    i64 e = 0 - r;
    if e == 11 { return 10035; }          // EAGAIN: WSAEWOULDBLOCK
    if e == 115 || e == 114 { return 10036; }     // EINPROGRESS: WSAEINPROGRESS
    if e == 111 { return 10061; }         // ECONNREFUSED
    if e == 110 { return 10060; }         // ETIMEDOUT
    if e == 104 { return 10054; }         // ECONNRESET
    if e == 107 { return 10057; }         // ENOTCONN
    if e == 98 { return 10048; }          // EADDRINUSE
    if e == 99 { return 10049; }          // EADDRNOTAVAIL
    if e == 101 { return 10051; }         // ENETUNREACH
    if e == 113 { return 10065; }         // EHOSTUNREACH
    if e == 32 { return 10053; }          // EPIPE: WSAECONNABORTED
    if e == 9 || e == 88 { return 10038; }       // EBADF / ENOTSOCK
    if e == 22 { return 10022; }          // EINVAL
    if e == 97 { return 10047; }          // EAFNOSUPPORT
    if e == 106 { return 10056; }         // EISCONN
    return 10022;
}
// the text of an ANSI string of the guest (for getaddrinfo)
String win_astr(i64 a) {
    String s = "";
    i64 n = 0;
    while n < 1024 && a > 0 && a + n < wsize && wmem[a + n] != 0 { s.push(wmem[a + n]); n += 1; }
    return s;
}
i64 win_service_port(String sv) {
    if sv.len == 0 { return 0; }
    if sv[0] >= '0' && sv[0] <= '9' { return sv.to_int() & 0xffff; }
    if sv == "http" { return 80; }
    if sv == "https" { return 443; }
    if sv == "ftp" { return 21; }
    if sv == "ssh" { return 22; }
    if sv == "smtp" { return 25; }
    if sv == "domain" { return 53; }
    return 0 - 1;
}
// getaddrinfo(node, service, hints, &result): one entry (IPv4). 0 or a WSA error number
i64 win_getaddrinfo(i64 node, i64 service, i64 hints, i64 resp) {
    if resp <= 0 || resp + 8 > wsize { return 10014; }
    String host = "";
    if node != 0 { host = win_astr(node); }
    String sv = "";
    if service != 0 { sv = win_astr(service); }
    i64 port = win_service_port(sv);
    if port < 0 { return 11001; }                                         // WSAHOST_NOT_FOUND (a service name that is not known)
    i64 socktype = 0; i64 flags = 0; i64 family = 0;
    if hints != 0 && hints + 16 <= wsize { flags = win_rd(hints, 4); family = win_rd(hints + 4, 4); socktype = win_rd(hints + 8, 4); }
    if family != 0 && family != 2 { return 10047; }                          // only IPv4
    i64 ip[4];
    for k in 0..4 { ip[k] = 0; }
    String hcopy = host + "";
    if host.len == 0 { if (flags & 1) == 0 { ip[0] = 127; ip[3] = 1; } }       // no name: the loopback, or any address with AI_PASSIVE (1)
    else if Net::parse_ip(hcopy, @ip[0]) { }
    else if host == "localhost" { ip[0] = 127; ip[3] = 1; }
    else {
        String found = "";
        switch Net::dns_try_lookup(host + "") { Result::Ok(a): { found = a + ""; } Result::Err(e): { found = ""; } }
        if found.len == 0 { return 11001; }
        String fcopy = found + "";
        if !Net::parse_ip(fcopy, @ip[0]) { return 11001; }
    }
    if socktype == 0 { socktype = 1; }
    i64 at = wmmap[0]; wmmap[0] += 4096;                                    // the entry and its address are in the guest memory (freeaddrinfo gives nothing back)
    for k in 0..80 { wmem[at + k] = 0; }
    win_wr(at, 4, 0); win_wr(at + 4, 4, 2); win_wr(at + 8, 4, socktype);
    if socktype == 1 { win_wr(at + 12, 4, 6); } else if socktype == 2 { win_wr(at + 12, 4, 17); }
    win_wr(at + 16, 8, 16);                                                 // ai_addrlen
    win_wr(at + 32, 8, at + 64);                                            // ai_addr
    win_wr(at + 64, 2, 2);                                                  // sockaddr_in: AF_INET
    win_wr(at + 66, 1, (port >> 8) & 255); win_wr(at + 67, 1, port & 255);   // the port in network order
    for k in 0..4 { win_wr(at + 68 + k, 1, ip[k]); }
    win_wr(resp, 8, at);
    return 0;
}
// select(nfds, readfds, writefds, exceptfds, timeout): the sets are { u_int fd_count; SOCKET fd_array[64] }, the time is { long sec; long usec } (32 bits each)
i64 win_select(i64 rs, i64 ws, i64 es, i64 tv) {
    i64 pfd[200];
    i64 set_of[200];
    i64 n = 0;
    for kind in 0..3 {
        i64 setp = rs;
        i64 ev = 1;
        if kind == 1 { setp = ws; ev = 4; }
        if kind == 2 { setp = es; ev = 2; }
        if setp > 0 && setp + 8 <= wsize {
            i64 cnt = win_rd(setp, 4);
            if cnt > 64 { cnt = 64; }
            for i in 0..cnt {
                i64 h = win_rd(setp + 8 + 8 * i, 8);
                pfd[n] = ((h - 0x100) & 0xffffffff) | (ev << 32);
                set_of[n] = kind;
                n += 1;
            }
        }
    }
    i64 ts[2];
    void^ tp = null;
    if tv > 0 && tv + 8 <= wsize { ts[0] = win_rd(tv, 4); ts[1] = win_rd(tv + 4, 4) * 1000; tp = (void^)@ts; }
    if n == 0 {                                                              // no socket: only the wait
        if tp != null { Time::sleep_ms(ts[0] * 1000 + ts[1] / 1000000); }
        return 0;
    }
    i64 r = Sys::ppoll((void^)@pfd, n, tp);
    if r < 0 { win_ws_err = win_ws_map(r); return 0 - 1; }
    i64 ready = 0;
    i64 outn[3];
    for k in 0..3 { outn[k] = 0; }
    for i in 0..n {
        i64 rev = (pfd[i] >> 48) & 0xffff;
        i64 kind = set_of[i];
        bool hit = false;
        if kind == 0 { hit = (rev & (1 | 8 | 16)) != 0; }
        if kind == 1 { hit = (rev & (4 | 8)) != 0; }
        if kind == 2 { hit = (rev & 2) != 0; }
        i64 setp = rs;
        if kind == 1 { setp = ws; }
        if kind == 2 { setp = es; }
        if hit {
            // the sockets that are ready are written back in the same order (the ones before the position i of this set have been written already)
            i64 h = (pfd[i] & 0xffffffff) + 0x100;
            win_wr(setp + 8 + 8 * outn[kind], 8, h);
            outn[kind] += 1;
            ready += 1;
        }
    }
    if rs > 0 && rs + 8 <= wsize { win_wr(rs, 4, outn[0]); }
    if ws > 0 && ws + 8 <= wsize { win_wr(ws, 4, outn[1]); }
    if es > 0 && es + 8 <= wsize { win_wr(es, 4, outn[2]); }
    return ready;
}
// ioctlsocket(s, command, &argument): FIONBIO (0x8004667E) makes the socket wait or not, FIONREAD (0x4004667F) says how many bytes are waiting
i64 win_ioctlsocket(i64 h, i64 cmd, i64 argp) {
    i64 fd = h - 0x100;
    i64 c = cmd & 0xffffffff;
    if c == 0x8004667E {
        if argp <= 0 || argp + 4 > wsize { win_ws_err = 10014; return 0 - 1; }
        i64 on = win_rd(argp, 4);
        i64 fl = Sys::call(25, fd, 3, 0, 0, 0, 0);                            // fcntl(F_GETFL)
        if fl < 0 { win_ws_err = 10038; return 0 - 1; }
        if on != 0 { fl = fl | 2048; } else { fl = fl & ~2048; }              // O_NONBLOCK on this machine
        Sys::call(25, fd, 4, fl, 0, 0, 0);
        return 0;
    }
    if c == 0x4004667F {
        if argp <= 0 || argp + 4 > wsize { win_ws_err = 10014; return 0 - 1; }
        i32 cnt[1];
        cnt[0] = 0;
        Sys::ioctl(fd, 0x541B, (void^)@cnt);                                    // FIONREAD
        win_wr(argp, 4, cnt[0]);
        return 0;
    }
    return 0;
}

i64 win_tfr;
bool win_tf(String fn, i64 a1, i64 a2, i64 a3) {
    win_tfr = 0;
    if win_same(fn, "GetSystemTimeAsFileTime") { if a1 >= 0 && a1 + 8 <= wsize { win_wr(a1, 8, win_filetime()); } return true; }
    if win_same(fn, "QueryPerformanceCounter") { win_tfr = 0; if a1 >= 0 && a1 + 8 <= wsize { win_wr(a1, 8, Time::now_ms() * 10000); win_tfr = 1; } return true; }
    if win_same(fn, "QueryPerformanceFrequency") { win_tfr = 0; if a1 >= 0 && a1 + 8 <= wsize { win_wr(a1, 8, 10000000); win_tfr = 1; } return true; }
    if win_same(fn, "Sleep") { Time::sleep_ms(a1 & 0xffffffff); return true; }
    if win_same(fn, "GetFileAttributesExW") { win_tfr = win_attr(a1, a3); return true; }
    if win_same(fn, "CreateDirectoryW") {                           // the error says why: 183 it is there already, 3 the path is not there
        String dp = win_wpath(a1);
        if Dir::exists(dp + "") { win_lasterr = 183; win_tfr = 0; return true; }
        if Dir::make(dp).is_ok() { win_tfr = 1; } else { win_lasterr = 3; win_tfr = 0; }
        return true;
    }
    if win_same(fn, "RemoveDirectoryW") {                           // 145 the folder is not empty, 3 it is not there
        String rp = win_wpath(a1);
        if Dir::remove(rp).is_ok() { win_tfr = 1; return true; }
        win_tfr = 0;
        if Dir::exists(rp + "") { win_lasterr = 145; } else { win_lasterr = 3; }
        return true;
    }
    if win_same(fn, "MoveFileExW") { win_tfr = win_done(Fs::rename(win_wpath(a1), win_wpath(a2)).is_ok()); return true; }
    return false;
}

// a String as UTF-16 (the bytes below 128 as they are) at dst, with the closing zero; the number of units without it
i64 win_put_wide(i64 dst, String s) {
    for i = 0 < s.len; i++ { win_wr(dst + i * 2, 2, s[i] & 255); }
    win_wr(dst + s.len * 2, 2, 0);
    return s.len;
}

// the call for the folder of the program, the process number and the protection of memory (upgrade 2026-12-20): true when fn is one of them, the result in win_tfr
bool win_misc(String fn, i64 a1, i64 a2, i64 a3) {
    win_tfr = 0;
    if win_same(fn, "VirtualProtect") { win_tfr = 1; return true; }
    if win_same(fn, "GetEnvironmentVariableW") {                       // (name, buffer, size in characters): the variables of the host; not found: 0 and the error 203
        Option<String> v = Env::get(win_wpath(a1));
        if v.is_none() { win_lasterr = 203; win_tfr = 0; return true; }
        String val = v.unwrap();
        if a3 <= val.len { win_tfr = val.len + 1; return true; }          // the buffer is too small: the size that is needed, with the end mark
        win_tfr = win_put_wide(a2, val);
        return true;
    }
    if win_same(fn, "GetCurrentProcessId") { win_tfr = Sys::getpid(); return true; }
    if win_same(fn, "SetCurrentDirectoryW") {
        String p = win_wpath(a1);
        i64 rc = Sys::call(SYS_CHDIR, (i64)p.c(), 0, 0, 0, 0, 0);
        if rc < 0 { win_lasterr = 3; win_tfr = 0; } else { win_tfr = 1; }
        return true;
    }
    if win_same(fn, "GetModuleFileNameW") {                          // (module, buffer, size in units): the path of the program (the Library next to it is found from here)
        i64 cap = a3 & 0xffffffff;
        if a2 >= 0 && cap > 0 && a2 + cap * 2 <= wsize {
            String ep = win_exe_path + "";
            if ep.len + 1 > cap { ep = ep.slice(0, cap - 1) + ""; }
            win_tfr = win_put_wide(a2, ep);
        }
        return true;
    }
    if win_same(fn, "GetCurrentDirectoryW") {                       // (size in units, buffer): the length without the zero; when the buffer is too small, the length with it
        char cb[1024];
        i64 n = Sys::call(SYS_GETCWD, (i64)@cb, 1000, 0, 0, 0, 0);
        if n <= 0 { win_lasterr = 3; win_tfr = 0; return true; }
        String d = "";
        for i = 0 < n - 1; i++ { d.push(cb[i]); }
        i64 cap = a1 & 0xffffffff;
        if cap < d.len + 1 { win_tfr = d.len + 1; return true; }
        if a2 >= 0 && a2 + (d.len + 1) * 2 <= wsize { win_tfr = win_put_wide(a2, d); }
        return true;
    }
    return false;
}

// the program called a function through the import table: answer it, then return to the caller (the way of `ret`)
void win_call() {
    i64 k = (wrip[0] - win_hook()) / 16;
    String name = "?";
    if k >= 0 && k < win_names.len { name = win_names[k]; }
    i64 a1 = wregs[1]; i64 a2 = wregs[2]; i64 a3 = wregs[8]; i64 a4 = wregs[9];      // rcx rdx r8 r9
    i64 sp = wregs[4];
    i64 ret = 0;
    if k == 0 {                                                   // the entry function returned: its result is the exit code
        gp_close();
        wrun[0] = 0;
        wexit[0] = wregs[0] & 255;
        return;
    }
    if k == 1 { wt_end(); return; }
    i64 bang = name.find("!");
    String fn = name.slice(bang + 1, name.len);
    String dll = name.slice(0, bang);
    bool is_gui = win_same(dll, "user32.dll");
    if !is_gui { is_gui = win_same(dll, "gdi32.dll"); }
    if is_gui {
        if win_gui(fn, a1, a2, a3, a4, sp) {
            wregs[0] = win_tfr;
            wrip[0] = win_rd(sp, 8);
            wregs[4] = sp + 8;
            wt_idle = 0;
            if win_same(fn, "PeekMessageW") { wt_yield(); }
            return;
        }
    }
    bool ws_close = win_same(dll, "ws2_32.dll");                  // jexcmp's close() asks first whether it is a socket
    if ws_close { ws_close = win_same(fn, "closesocket"); }
    if ws_close {
        wregs[0] = 0xFFFF_FFFF;                                    // SOCKET_ERROR: it is not, CloseHandle comes next
        wrip[0] = win_rd(sp, 8);
        wregs[4] = sp + 8;
        return;
    }
    bool is_bcr = win_same(dll, "bcrypt.dll");
    if is_bcr { is_bcr = win_same(fn, "BCryptGenRandom"); }
    if is_bcr {      // (algorithm, buffer, size, flags): random bytes of the host (upgrade 2026-12-20); 0 = STATUS_SUCCESS
        i64 want = a3 & 0xffffffff;
        if a2 >= 0 && a2 + want <= wsize && want > 0 { Sys::random((void^)(wmem + a2), want); }
        wregs[0] = 0;
        wrip[0] = win_rd(sp, 8);
        wregs[4] = sp + 8;
        return;
    }
    if win_same(dll, "ws2_32.dll") {                                                    // WinSock: the sockets of this machine (a SOCKET is the number of the descriptor); IPv4, stream and datagram
        i64 wr = 0;
        bool known = true;
        bool wst = false;
        switch host_option("WSTRACE") { Option::Some(v): { if v.len > 0 { wst = true; } } Option::None: { } }
        if win_same(fn, "WSAStartup") { if a2 > 0 && a2 + 408 <= wsize { for k in 0..408 { wmem[a2 + k] = 0; } win_wr(a2, 2, 0x0202); win_wr(a2 + 2, 2, 0x0202); } wr = 0; }
        else if win_same(fn, "WSACleanup") { wr = 0; }
        else if win_same(fn, "WSAGetLastError") { wr = win_ws_err; }
        else if win_same(fn, "WSASetLastError") { win_ws_err = a1 & 0xffffffff; wr = 0; }
        else if win_either(fn, "socket", "WSASocketW") {
            wr = 0 - 1;
            i64 kind = a2 & 0xffffffff;
            if (a1 & 0xffffffff) == 2 && kind == 1 { wr = Sys::socket_tcp(); }
            else if (a1 & 0xffffffff) == 2 && kind == 2 { wr = Sys::socket_udp(); }
            if wr < 0 { win_ws_err = 10047; wr = 0 - 1; } else { win_fd[wr] = true; wr = wr + 0x100; }           // WSAEAFNOSUPPORT / the handle: 0x100 + the descriptor
        }
        else if win_same(fn, "closesocket") { i64 cfd = a1 - 0x100; if cfd > 2 && win_may(cfd) { Sys::close(cfd); win_fd[cfd] = false; } wr = 0; }
        else if win_same(fn, "shutdown") { wr = Sys::shutdown(a1 - 0x100, a2 & 0xffffffff); if wr < 0 { wr = 0 - 1; } }
        else if win_either(fn, "bind", "connect") {
            wr = 0 - 1;
            i64 alen = a3 & 0xffffffff;
            if a2 > 0 && alen >= 8 && a2 + alen <= wsize {
                i64 r = 0;
                if win_same(fn, "bind") { r = Sys::bind(a1 - 0x100, (void^)(wmem + a2), alen); } else { r = Sys::connect(a1 - 0x100, (void^)(wmem + a2), alen); }
                if r >= 0 { wr = 0; } else { win_ws_err = win_ws_map(r); }                    // the error of the call as WSAGetLastError says it (a connect that is refused: WSAECONNREFUSED 10061)
            }
        }
        else if win_same(fn, "listen") { wr = Sys::listen(a1 - 0x100, a2 & 0xffffffff); if wr < 0 { win_ws_err = win_ws_map(wr); wr = 0 - 1; } }
        else if win_same(fn, "accept") { wr = Sys::accept(a1 - 0x100); if wr < 0 { win_ws_err = win_ws_map(wr); wr = 0 - 1; } else { win_fd[wr] = true; wr = wr + 0x100; } }
        else if win_either(fn, "send", "sendto") {
            wr = 0 - 1;
            i64 n = a3 & 0xffffffff;
            if n == 0 || (a2 > 0 && a2 + n <= wsize) { wr = Sys::sendto(a1 - 0x100, (void^)(wmem + a2), n, 0, null, 0); if wr < 0 { win_ws_err = win_ws_map(wr); wr = 0 - 1; } }
        }
        else if win_either(fn, "recv", "recvfrom") {
            wr = 0 - 1;
            i64 n = a3 & 0xffffffff;
            if a2 > 0 && a2 + n <= wsize { wr = Sys::recvfrom(a1 - 0x100, (void^)(wmem + a2), n, 0, null, null); if wr < 0 { win_ws_err = win_ws_map(wr); wr = 0 - 1; } }
        }
        else if win_same(fn, "getsockname") {
            wr = 0 - 1;
            i64 lp = a3;
            if a2 > 0 && lp > 0 && a2 + 16 <= wsize && lp + 4 <= wsize {
                char sab[16];                                                          // the answer goes to a buffer of this program first and is copied into the memory of the guest
                i64 sal = 16;
                wr = Sys::getsockname(a1 - 0x100, @sab, @sal);
                if wr < 0 { wr = 0 - 1; } else { for k in 0..16 { wmem[a2 + k] = sab[k]; } win_wr(lp, 4, sal); wr = 0; }
            }
        }
        else if win_same(fn, "ioctlsocket") { wr = win_ioctlsocket(a1, a2, a3); }
        else if win_same(fn, "setsockopt") { wr = 0; }                          // the numbers of the options are not the ones of this machine: nothing is changed
        else if win_same(fn, "select") { wr = win_select(a2, a3, a4, win_rd(sp + 40, 8)); }
        else if win_same(fn, "getaddrinfo") { i64 ge = win_getaddrinfo(a1, a2, a3, a4); if ge != 0 { win_ws_err = ge; } wr = ge; }
        else if win_same(fn, "freeaddrinfo") { wr = 0; }
        else if win_either(fn, "htons", "ntohs") { i64 v = a1 & 0xffff; wr = ((v & 255) << 8) | (v >> 8); }
        else if win_either(fn, "htonl", "ntohl") { i64 v = a1 & 0xffffffff; wr = ((v & 255) << 24) | ((v & 0xff00) << 8) | ((v >> 8) & 0xff00) | ((v >> 24) & 255); }
        else { known = false; }
        if wst { jerr << host_prefix() << "ws2_32 " << fn << "(" << a1 << ", " << a2 << ", " << a3 << ") = " << wr << "\n"; }
        bool wsa = win_either(fn, "connect", "bind");
        if !wsa { wsa = win_same(fn, "getsockname"); }
        if wst && wsa && a2 > 0 && a2 + 16 <= wsize { jerr << host_prefix() << "   address bytes:"; for k in 0..16 { jerr << " " << (wmem[a2 + k] & 255); } jerr << "\n"; }
        if known {
            wregs[0] = wr;
            wrip[0] = win_rd(sp, 8);
            wregs[4] = sp + 8;
            return;
        }
    }
    if !win_same(dll, "kernel32.dll") {
        jerr << host_prefix() << "the program calls " << name << " (a function of " << dll << "): only kernel32 is provided\n";
        wrun[0] = 0; wexit[0] = 127; return;
    }
    bool f_exit = win_same(fn, "ExitProcess");
    bool f_term = win_same(fn, "TerminateProcess");
    bool f_write = win_same(fn, "WriteFile");
    bool f_read = win_same(fn, "ReadFile");
    if f_exit || f_term {
        gp_close();
        wrun[0] = 0;
        wexit[0] = a1 & 255;
        if f_term { wexit[0] = a2 & 255; }
        return;
    } else if win_same(fn, "GetStdHandle") {                        // -10 input, -11 output, -12 error: 0x100 + the descriptor
        i64 n = a1 & 0xffffffff;
        if n == 0xfffffff6 { ret = 0x100; }
        else if n == 0xfffffff5 { ret = 0x101; }
        else if n == 0xfffffff4 { ret = 0x102; }
        else { ret = -1; }
    } else if (f_write || f_read) && wp_is(a1) {                    // a pipe (the window app): waits when it is empty or full
        i64 pr = wp_io(f_write, a1, a2, a3 & 0xffffffff, a4);
        if pr == 2 { wt_block(); return; }
        ret = pr;
    } else if f_write || f_read {   // (handle, buffer, count, &done, overlapped)
        i64 fd = a1 - 0x100;
        i64 want = a3 & 0xffffffff;
        if !win_may(fd) || a2 < 0 || a2 + want > wsize { ret = 0; }
        else {
            i64 got = 0;
            if f_write { got = Sys::write(fd, (void^)(wmem + a2), want); }
            else { got = Sys::read(fd, (void^)(wmem + a2), want); }
            if got < 0 { ret = 0; }
            else {
                ret = 1;
                if a4 != 0 { win_wr(a4, 4, got); }
            }
        }
    } else if win_same(fn, "GetLastError") { ret = win_lasterr; } else if win_same(fn, "VirtualAlloc") {                        // (address, size, type, protection): fresh zero memory
        i64 len = (a2 + 4095) & ~4095;
        if len <= 0 || wmmap[0] + len > wsize - 0x1000000 { ret = 0; }
        else if a1 != 0 && (a1 & 4095) == 0 && a1 >= 4096 && a1 + len <= wsize - 0x1000000 { ret = a1; wv_zero(a1, len); }      // the place that the program asks for
        else if (a3 & 0x2000) == 0 && a1 == 0 { ret = 0; }                                                                       // a commit with no address and no reserve: nothing to commit
        else { ret = wmmap[0]; wv_note(ret, len); wmmap[0] += len; }
    } else if win_same(fn, "VirtualFree") {                                                                                      // (address, size, type): MEM_RELEASE gives the place back
        ret = 1;
        if (a3 & 0x8000) != 0 { wv_release(a1); } else if (a3 & 0x4000) != 0 { wv_decommit(a1, a2); }
    }
    else if win_same(fn, "CloseHandle") {
        i64 fd = a1 - 0x100;
        if a1 >= 0x300 && a1 < 0x340 { wt_closed[a1 - 0x300] = 1; }                         // the handle of a thread: when the thread has ended, its place can be used again
        if fd > 2 && win_may(fd) { Sys::close(fd); win_fd[fd] = false; }
        ret = 1;
    }
    else if win_same(fn, "CreatePipe") { ret = wp_make(a1, a2); }
    else if win_same(fn, "CreateThread") { ret = wt_create(a3, a4, win_rd(sp + 48, 8)); }
    else if win_same(fn, "WaitForSingleObject") {
        i64 th = a1 - 0x300;
        i64 pk = a1 - 0x500;
        if th >= 0 && th < wt_n && wt_state[th] != 2 { wt_block(); return; }
        if pk >= 0 && pk < wproc_n && wproc_done[pk] == 0 {                 // a process that this program made: wait for it (the other threads run meanwhile)
            if wproc_poll(pk, wt_n < 2) == 0 { Time::sleep_ms(1); wt_idle = 0; wt_yield(); return; }
        }
        ret = 0;
    }
    else if win_same(fn, "Sleep") && wt_n > 1 && gp_on == 0 {                                                                 // another thread may run: the thread waits for its own time and the others go on
        i64 ms = a1 & 0xffffffff;
        if wt_wake[wt_cur] == 0 { wt_wake[wt_cur] = Time::now_ms() + ms; }
        i64 left = wt_wake[wt_cur] - Time::now_ms();
        if left > 0 {
            i64 others = 0;
            for t = 0 < wt_n; t++ { if t != wt_cur && wt_state[t] == 1 && wt_wake[t] == 0 { others = 1; } }
            if others == 0 { i64 nap = left; if nap > 5 { nap = 5; } Time::sleep_ms(nap); }                                                           // every thread sleeps: do not spin
            wt_idle = 0;
            wt_yield();
            return;                                                                                                          // the call is tried again (the instruction pointer stays on its hook)
        }
        wt_wake[wt_cur] = 0;
        ret = 0;
    }
    else if win_same(fn, "Sleep") && wt_n > 1 { ret = 0; if gp_on == 1 { Time::sleep_ms(a1 & 0xffff); } }
    else if win_same(fn, "SetHandleInformation") { ret = 1; }
    else if win_same(fn, "CreateProcessW") { ret = wproc_create(a1, a2, win_rd(sp + 72, 8), win_rd(sp + 80, 8)); }
    else if win_same(fn, "GetExitCodeProcess") {
        i64 k = a1 - 0x500;
        ret = 0;
        if k >= 0 && k < wproc_n {
            i64 e = 259;                                              // STILL_ACTIVE
            if wproc_poll(k, false) == 1 { e = wproc_code[k]; }
            if a2 > 0 && a2 + 4 <= wsize { win_wr(a2, 4, e); }
            ret = 1;
        }
    }
    else if win_one(fn) { ret = 1; }                              // the start of a program of jexcmp: nothing to set up here
    else if win_zero(fn) { ret = 0; }
    else if win_same(fn, "GetEnvironmentStringsW") {                // no variables: two zeros
        i64 at = wmmap[0]; wmmap[0] += 4096;
        win_wr(at, 4, 0);
        ret = at;
    }
    else if win_same(fn, "GetCommandLineW") { ret = win_cmdline(); }
    else if win_same(fn, "MultiByteToWideChar") { ret = win_widen(a3, a4, win_rd(sp + 40, 8), win_rd(sp + 48, 8)); }
    else if win_same(fn, "WideCharToMultiByte") { ret = win_narrow(a3, a4, win_rd(sp + 40, 8), win_rd(sp + 48, 8)); }
    else if win_tf(fn, a1, a2, a3) { ret = win_tfr; }          // time and folders
    else if win_misc(fn, a1, a2, a3) { ret = win_tfr; }
    else if win_same(fn, "CreateFile2") { ret = win_open(a1, a2, a4); }
    else if win_same(fn, "SetFilePointerEx") {                      // (handle, offset, &position, whence)
        i64 fd = a1 - 0x100;
        ret = 0;
        if fd > 2 && win_may(fd) {
            i64 p = Sys::lseek(fd, a2, a4 & 0xffffffff);
            if p >= 0 { ret = 1; if a3 != 0 { win_wr(a3, 8, p); } }
        }
    }
    else if win_same(fn, "GetFileInformationByHandleEx") {          // (handle, class, buffer, size): the entries of a folder, class 10 and 11 = FileIdBothDirectoryInfo (upgrade 2026-12-20)
        i64 fd = a1 - 0x100;
        i64 cls = a2 & 0xffffffff;
        i64 outp = a3; i64 outn = a4 & 0xffffffff;
        ret = 0;
        if fd > 2 && win_may(fd) && (cls == 10 || cls == 11) && outp >= 0 && outp + outn <= wsize && outn >= 112 {
            i64 hn = outn / 6;
            if hn > 4096 { hn = 4096; }
            char^ hb = (char^)Mem::alloc(hn + 8);
            i64 got = Sys::getdents(fd, (void^)hb, hn);
            if got <= 0 { win_lasterr = 18; }                    // no more files
            else {
                i64 at = 0; i64 o = 0; i64 last = 0 - 1;
                while at < got {
                    i64 reclen = (hb[at + 16] & 255) | ((hb[at + 17] & 255) << 8);
                    i64 dtype = hb[at + 18] & 255;
                    i64 nl = 0;
                    while hb[at + 19 + nl] != 0 { nl += 1; }
                    i64 rec = (104 + nl * 2 + 7) / 8 * 8;
                    if o + rec > outn { break; }
                    for i = 0 < rec; i++ { wmem[outp + o + i] = 0; }
                    i64 ft = win_filetime();
                    win_wr(outp + o + 8, 8, ft); win_wr(outp + o + 16, 8, ft); win_wr(outp + o + 24, 8, ft); win_wr(outp + o + 32, 8, ft);
                    i64 attr = 128;
                    if dtype == 4 { attr = 16; }
                    win_wr(outp + o + 56, 4, attr);
                    win_wr(outp + o + 60, 4, nl * 2);
                    for i = 0 < nl; i++ { wmem[outp + o + 104 + i * 2] = hb[at + 19 + i]; }
                    for i = 0 < 8; i++ { wmem[outp + o + 96 + i] = hb[at + i]; }
                    if last >= 0 { win_wr(outp + last, 4, o - last); }
                    last = o;
                    o += rec;
                    at += reclen;
                }
                if o > 0 { ret = 1; } else { win_lasterr = 24; }
            }
            Mem::free((void^)hb);
        } else { win_lasterr = 87; }
    }
    else if win_same(fn, "SwitchToThread") { ret = 0; }             // no other thread is ready on this machine
    else if win_same(fn, "GetFileInformationByHandle") {            // (handle, &info of 52 bytes): attributes, three times, volume, size (high, low), links, index (upgrade 2026-12-20)
        i64 fd = a1 - 0x100;
        ret = 0;
        if fd > 2 && win_may(fd) && a2 >= 0 && a2 + 52 <= wsize {
            i64 here = Sys::lseek(fd, 0, 1);
            i64 size = Sys::lseek(fd, 0, 2);
            Sys::lseek(fd, here, 0);
            if size < 0 { size = 0; }
            for i = 0 < 52; i++ { wmem[a2 + i] = 0; }
            win_wr(a2, 4, 128);
            i64 ft = win_filetime();
            win_wr(a2 + 4, 8, ft); win_wr(a2 + 12, 8, ft); win_wr(a2 + 20, 8, ft);
            win_wr(a2 + 28, 4, 1);
            win_wr(a2 + 32, 4, size >> 32); win_wr(a2 + 36, 4, size);
            win_wr(a2 + 40, 4, 1);
            ret = 1;
        } else { win_lasterr = 6; }
    }
    else if win_same(fn, "DeleteFileW") { ret = 0; if Fs::remove(win_wpath(a1)).is_ok() { ret = 1; } }
    else {
        jerr << host_prefix() << "the program calls " << name << ": not provided yet (simucli answers ExitProcess, GetStdHandle, WriteFile, ReadFile, GetLastError, VirtualAlloc, VirtualFree)\n";
        wrun[0] = 0; wexit[0] = 127; return;
    }
    wregs[0] = ret;
    wrip[0] = win_rd(sp, 8);                                      // return to the caller
    wregs[4] = sp + 8;
    wt_idle = 0;
    bool y1 = win_same(fn, "Sleep");
    if !y1 { y1 = win_same(fn, "SwitchToThread"); }
    if y1 { wt_yield(); }
}

// THE LAYER AS THE CORE SEES IT (simu-guest.j): the front end installs one of these in the core (x86_set_os)
struct SiwinPersonality impl Personality {
    fnv init(self) { }
    bool recognises(self, String data) { return win_is_pe64(data); }
    fnv bind(self, GuestState^ g) { win_bind(g); }
    fnv set_args(self, String[] args) {
        win_args = arr(8);
        for i in 0..args.len { win_args.push(args[i] + ""); }
    }
    i64 load(self, String path, String data) { return win_load(path, data); }
    bool active(self) { return win_on == 1; }
    i64 hook_address(self) { return win_hook(); }
    fnv call(self) { win_call(); }
}
SiwinPersonality siwin_personality;
