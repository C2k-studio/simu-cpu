// win -- the Windows layer of simucli: a small "wine" of our own.   (license: MPL-2.0)
// It loads a 64-bit Windows program (a PE file) into the guest memory of the x86-64 core, and answers the calls the program makes to
// kernel32.dll itself, one function at a time (a table by name, no DLL is loaded). It is its own part of the engine: it is taken out by
// deleting this file and the three lines that call win_* in x86.j. The functions are added as programs need them.
// The program is found by the import table: each imported function gets a place in the "hook" page; a call that lands there is answered here.

i64 win_on;                     // 1 when the program that runs is a Windows program
String[] win_names;             // the imported functions, by number (the hook address of function k is win_hook() + 16 * k)

i64 win_hook() { return 0x3ff00000; }                  // the page of the hooks, near the top of the guest memory (the stack is above it)

i64 win_u16(String f, i64 o) { return (f[o] & 255) | ((f[o + 1] & 255) << 8); }
i64 win_u32(String f, i64 o) { return win_u16(f, o) | (win_u16(f, o + 2) << 16); }
i64 win_u64(String f, i64 o) { return win_u32(f, o) | (win_u32(f, o + 4) << 32); }

// the guest memory
i64 win_g32(i64 a) { return x86_rd(a, 4); }
String win_gstring(i64 a) {
    String s = "";
    i64 n = 0;
    while x86_gm[a + n] != 0 && n < 256 { s = s + x86_gm[a + n]; n += 1; }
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
i64 win_load(String path, String f) {
    i64 pe = win_u32(f, 0x3c);
    i64 opt = pe + 24;
    if win_u16(f, opt) != 0x20b { jerr << "simucli: " << path << " is not a PE32+ program\n"; return 0; }
    i64 entry = win_u32(f, opt + 16);
    i64 base = win_u64(f, opt + 24);
    i64 size_image = win_u32(f, opt + 56);
    i64 size_headers = win_u32(f, opt + 60);
    i64 dll = win_u16(f, pe + 22) & 0x2000;
    if dll != 0 { jerr << "simucli: " << path << " is a DLL; simucli runs programs (.exe)\n"; return 0; }
    if base < 0x10000 || base + size_image > x86_gsize / 2 {
        jerr << "simucli: the image of " << path << " is at 0x" << tohex(base) << " (" << size_image << " bytes): simucli loads programs whose base is below 0x" << tohex(x86_gsize / 2) << " (a program of jexcmp has 0x400000); relocation is not done yet\n";
        return 0;
    }
    i64 hn = size_headers;
    if hn > f.len { hn = f.len; }
    for i = 0 < hn; i++ { x86_gm[base + i] = f[i]; }
    i64 nsec = win_u16(f, pe + 6);
    i64 optsize = win_u16(f, pe + 20);
    i64 sec = pe + 24 + optsize;
    for i = 0 < nsec; i++ {
        i64 s = sec + i * 40;
        i64 va = win_u32(f, s + 12);
        i64 rawsize = win_u32(f, s + 16);
        i64 raw = win_u32(f, s + 20);
        if raw + rawsize > f.len { jerr << "simucli: a section of " << path << " is cut off\n"; return 0; }
        for k = 0 < rawsize; k++ { x86_gm[base + va + k] = f[raw + k]; }
    }
    // the import table: every function gets a hook; the slot of the import address table (IAT) holds its address
    win_names = arr(16);
    win_names.push("<return of the entry>");                      // hook 0: the entry function returned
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
                x86_wr(base + ft + k * 8, 8, hook);
                k += 1;
            }
            d += 20;
        }
    }
    // the stack: a return address (hook 0) so that a return from the entry ends the program; rsp + 8 is a multiple of 16, as after a call
    i64 sp = ((x86_gsize - 4096) & ~15) - 8;
    x86_wr(sp, 8, win_hook());
    x86_r[4] = sp;
    x86_rip = base + entry;
    x86_brk_start = (base + size_image + 4095) & ~4095;
    x86_brk_cur = x86_brk_start;
    x86_mmap_next = x86_gsize / 2;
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
    if win_same(fn, "GetEnvironmentVariableW") { return true; }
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
    while n < 1024 && a >= 0 && a + 2 * n + 4 < x86_gsize {
        i64 c = x86_rd(a + 2 * n, 2);
        if c == 0 { break; }
        n += 1;
        if c >= 0xd800 && c < 0xdc00 { c = 0x10000 + ((c - 0xd800) << 10) + (x86_rd(a + 2 * n, 2) - 0xdc00); n += 1; }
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
    char^ cp = path.c();                     // kept in a variable: with a temporary the Windows build passed an empty name
    i64 fd = Sys::open(cp, flags, 420);
    if fd < 0 { return -1; }
    if fd >= 1024 { Sys::close(fd); return -1; }
    win_fd[fd] = true;
    return 0x100 + fd;
}

// the command line (UTF-16, bytes as they are): the program, then the words after it, each in quotes
i64 win_cmdline() {
    i64 at = x86_mmap_next; x86_mmap_next += 65536;
    i64 n = 0;
    x86_wr(at, 2, 'a'); n = 1;
    for i = 0 < win_args.len; i++ {
        String a = win_args[i] + "";
        if n + a.len + 4 > 32000 { break; }
        x86_wr(at + 2 * n, 2, ' '); n += 1;
        x86_wr(at + 2 * n, 2, '"'); n += 1;
        for k = 0 < a.len; k++ { x86_wr(at + 2 * n, 2, a[k] & 255); n += 1; }
        x86_wr(at + 2 * n, 2, '"'); n += 1;
    }
    x86_wr(at + 2 * n, 2, 0);
    return at;
}

// MultiByteToWideChar (UTF-8): (code page, flags, source, bytes or -1, dest, room in units) -> units; room 0: only count
i64 win_widen(i64 src, i64 len, i64 dst, i64 room) {
    len = len & 0xffffffff; room = room & 0xffffffff;
    if len == 0xffffffff { len = 0; while src + len < x86_gsize && x86_gm[src + len] != 0 { len += 1; } len += 1; }
    if src < 0 || src + len > x86_gsize || dst < 0 || dst + 2 * room > x86_gsize { return 0; }
    i64 n = 0;
    i64 i = 0;
    while i < len {
        i64 c = x86_gm[src + i] & 255;
        i64 more = 0;
        if c >= 0xf0 { c = c & 7; more = 3; } else if c >= 0xe0 { c = c & 15; more = 2; } else if c >= 0xc0 { c = c & 31; more = 1; }
        i += 1;
        for k = 0 < more; k++ { if i < len { c = (c << 6) | (x86_gm[src + i] & 63); i += 1; } }
        if c >= 0x10000 {
            if room != 0 { if n + 2 > room { return 0; } x86_wr(dst + 2 * n, 2, 0xd800 + ((c - 0x10000) >> 10)); x86_wr(dst + 2 * n + 2, 2, 0xdc00 + ((c - 0x10000) & 1023)); }
            n += 2;
        } else {
            if room != 0 { if n + 1 > room { return 0; } x86_wr(dst + 2 * n, 2, c); }
            n += 1;
        }
    }
    return n;
}

// WideCharToMultiByte (UTF-8): (source, units or -1, dest, room in bytes) -> bytes; room 0: only count
i64 win_narrow(i64 src, i64 len, i64 dst, i64 room) {
    len = len & 0xffffffff; room = room & 0xffffffff;
    if len == 0xffffffff { len = 0; while src + 2 * len + 2 <= x86_gsize && x86_rd(src + 2 * len, 2) != 0 { len += 1; } len += 1; }
    if src < 0 || src + 2 * len > x86_gsize || dst < 0 || dst + room > x86_gsize { return 0; }
    i64 n = 0;
    i64 i = 0;
    while i < len {
        i64 c = x86_rd(src + 2 * i, 2);
        i += 1;
        if c >= 0xd800 && c < 0xdc00 && i < len { c = 0x10000 + ((c - 0xd800) << 10) + (x86_rd(src + 2 * i, 2) - 0xdc00); i += 1; }
        i64 k = 1;
        if c >= 0x10000 { k = 4; } else if c >= 0x800 { k = 3; } else if c >= 128 { k = 2; }
        if room != 0 {
            if n + k > room { return 0; }
            if k == 1 { x86_gm[dst + n] = c; }
            else {
                i64 lead = 0xc0; if k == 3 { lead = 0xe0; } if k == 4 { lead = 0xf0; }
                x86_gm[dst + n] = lead | (c >> (6 * (k - 1)));
                for j = 1 < k; j++ { x86_gm[dst + n + j] = 0x80 | ((c >> (6 * (k - 1 - j))) & 63); }
            }
        }
        n += k;
    }
    return n;
}

// times and folders. A time of Windows (FILETIME) counts 100 ns from the year 1601.
i64 win_lasterr;

i64 win_filetime() { return Time::now_ms() * 10000 + 116444736000000000; }

// GetFileAttributesExW(name, level, data): attributes at 0, three times, the size (high at 28, low at 32)
i64 win_attr(i64 name, i64 data) {
    String path = win_wpath(name);
    if data < 0 || data + 40 > x86_gsize { return 0; }
    for i = 0 < 40; i++ { x86_gm[data + i] = 0; }
    if Dir::exists(path + "") { x86_wr(data, 4, 16); return 1; }
    i64 fd = Sys::open((char^)(path + ""), 0, 0);                 // the same way the program opens it
    if fd < 0 { win_lasterr = 2; return 0; }
    i64 size = Sys::lseek(fd, 0, 2);
    Sys::close(fd);
    if size < 0 { size = 0; }
    x86_wr(data, 4, 128);
    x86_wr(data + 20, 8, win_filetime());
    x86_wr(data + 28, 4, size >> 32);
    x86_wr(data + 32, 4, size);
    return 1;
}

i64 win_done(bool ok) { if ok { return 1; } win_lasterr = 2; return 0; }

// the calls for time and folders, apart from win_call: true when fn is one of them, the result in win_tfr
i64 win_tfr;
bool win_tf(String fn, i64 a1, i64 a2, i64 a3) {
    win_tfr = 0;
    if win_same(fn, "GetSystemTimeAsFileTime") { if a1 >= 0 && a1 + 8 <= x86_gsize { x86_wr(a1, 8, win_filetime()); } return true; }
    if win_same(fn, "QueryPerformanceCounter") { win_tfr = 0; if a1 >= 0 && a1 + 8 <= x86_gsize { x86_wr(a1, 8, Time::now_ms() * 10000); win_tfr = 1; } return true; }
    if win_same(fn, "QueryPerformanceFrequency") { win_tfr = 0; if a1 >= 0 && a1 + 8 <= x86_gsize { x86_wr(a1, 8, 10000000); win_tfr = 1; } return true; }
    if win_same(fn, "Sleep") { Time::sleep_ms(a1 & 0xffffffff); return true; }
    if win_same(fn, "GetFileAttributesExW") { win_tfr = win_attr(a1, a3); return true; }
    if win_same(fn, "CreateDirectoryW") { win_tfr = win_done(Dir::make(win_wpath(a1)).is_ok()); return true; }
    if win_same(fn, "RemoveDirectoryW") { win_tfr = win_done(Dir::remove(win_wpath(a1)).is_ok()); return true; }
    if win_same(fn, "MoveFileExW") { win_tfr = win_done(Fs::rename(win_wpath(a1), win_wpath(a2)).is_ok()); return true; }
    return false;
}

// the program called a function through the import table: answer it, then return to the caller (the way of `ret`)
void win_call() {
    i64 k = (x86_rip - win_hook()) / 16;
    String name = "?";
    if k >= 0 && k < win_names.len { name = win_names[k]; }
    i64 a1 = x86_r[1]; i64 a2 = x86_r[2]; i64 a3 = x86_r[8]; i64 a4 = x86_r[9];      // rcx rdx r8 r9
    i64 sp = x86_r[4];
    i64 ret = 0;
    if k == 0 {                                                   // the entry function returned: its result is the exit code
        x86_running = 0;
        x86_exit_code = x86_r[0] & 255;
        return;
    }
    i64 bang = name.find("!");
    String fn = name.slice(bang + 1, name.len);
    String dll = name.slice(0, bang);
    bool ws_close = win_same(dll, "ws2_32.dll");                  // jexcmp's close() asks first whether it is a socket
    if ws_close { ws_close = win_same(fn, "closesocket"); }
    if ws_close {
        x86_r[0] = 0xFFFF_FFFF;                                    // SOCKET_ERROR: it is not, CloseHandle comes next
        x86_rip = x86_rd(sp, 8);
        x86_r[4] = sp + 8;
        return;
    }
    if !win_same(dll, "kernel32.dll") {
        jerr << "simucli: the program calls " << name << " (a function of " << dll << "): only kernel32 is provided\n";
        x86_running = 0; x86_exit_code = 127; return;
    }
    bool f_exit = win_same(fn, "ExitProcess");
    bool f_term = win_same(fn, "TerminateProcess");
    bool f_write = win_same(fn, "WriteFile");
    bool f_read = win_same(fn, "ReadFile");
    if f_exit || f_term {
        x86_running = 0;
        x86_exit_code = a1 & 255;
        if f_term { x86_exit_code = a2 & 255; }
        return;
    } else if win_same(fn, "GetStdHandle") {                        // -10 input, -11 output, -12 error: 0x100 + the descriptor
        i64 n = a1 & 0xffffffff;
        if n == 0xfffffff6 { ret = 0x100; }
        else if n == 0xfffffff5 { ret = 0x101; }
        else if n == 0xfffffff4 { ret = 0x102; }
        else { ret = -1; }
    } else if f_write || f_read {   // (handle, buffer, count, &done, overlapped)
        i64 fd = a1 - 0x100;
        i64 want = a3 & 0xffffffff;
        if !win_may(fd) || a2 < 0 || a2 + want > x86_gsize { ret = 0; }
        else {
            i64 got = 0;
            if f_write { got = Sys::write(fd, (void^)(x86_gm + a2), want); }
            else { got = Sys::read(fd, (void^)(x86_gm + a2), want); }
            if got < 0 { ret = 0; }
            else {
                ret = 1;
                if a4 != 0 { x86_wr(a4, 4, got); }
            }
        }
    } else if win_same(fn, "GetLastError") { ret = win_lasterr; } else if win_same(fn, "VirtualAlloc") {                        // (address, size, type, protection): fresh zero memory
        i64 len = (a2 + 4095) & ~4095;
        if len <= 0 || x86_mmap_next + len > x86_gsize - 0x1000000 { ret = 0; }
        else { ret = x86_mmap_next; x86_mmap_next += len; }
    } else if win_same(fn, "VirtualFree") { ret = 1; }
    else if win_same(fn, "CloseHandle") {
        i64 fd = a1 - 0x100;
        if fd > 2 && win_may(fd) { Sys::close(fd); win_fd[fd] = false; }
        ret = 1;
    }
    else if win_one(fn) { ret = 1; }                              // the start of a program of jexcmp: nothing to set up here
    else if win_zero(fn) { ret = 0; }
    else if win_same(fn, "GetEnvironmentStringsW") {                // no variables: two zeros
        i64 at = x86_mmap_next; x86_mmap_next += 4096;
        x86_wr(at, 4, 0);
        ret = at;
    }
    else if win_same(fn, "GetCommandLineW") { ret = win_cmdline(); }
    else if win_same(fn, "MultiByteToWideChar") { ret = win_widen(a3, a4, x86_rd(sp + 40, 8), x86_rd(sp + 48, 8)); }
    else if win_same(fn, "WideCharToMultiByte") { ret = win_narrow(a3, a4, x86_rd(sp + 40, 8), x86_rd(sp + 48, 8)); }
    else if win_tf(fn, a1, a2, a3) { ret = win_tfr; }          // time and folders
    else if win_same(fn, "CreateFile2") { ret = win_open(a1, a2, a4); }
    else if win_same(fn, "SetFilePointerEx") {                      // (handle, offset, &position, whence)
        i64 fd = a1 - 0x100;
        ret = 0;
        if fd > 2 && win_may(fd) {
            i64 p = Sys::lseek(fd, a2, a4 & 0xffffffff);
            if p >= 0 { ret = 1; if a3 != 0 { x86_wr(a3, 8, p); } }
        }
    }
    else if win_same(fn, "DeleteFileW") { ret = 0; if Fs::remove(win_wpath(a1)).is_ok() { ret = 1; } }
    else {
        jerr << "simucli: the program calls " << name << ": not provided yet (simucli answers ExitProcess, GetStdHandle, WriteFile, ReadFile, GetLastError, VirtualAlloc, VirtualFree)\n";
        x86_running = 0; x86_exit_code = 127; return;
    }
    x86_r[0] = ret;
    x86_rip = x86_rd(sp, 8);                                      // return to the caller
    x86_r[4] = sp + 8;
}
