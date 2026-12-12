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
    if win_same(fn, "CloseHandle") { return true; }
    return false;
}
bool win_zero(String fn) {
    if win_same(fn, "GetConsoleMode") { return true; }
    if win_same(fn, "GetEnvironmentVariableW") { return true; }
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
        if fd < 0 || fd > 2 || a2 < 0 || a2 + want > x86_gsize { ret = 0; }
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
    } else if win_same(fn, "GetLastError") { ret = 0; } else if win_same(fn, "VirtualAlloc") {                        // (address, size, type, protection): fresh zero memory
        i64 len = (a2 + 4095) & ~4095;
        if len <= 0 || x86_mmap_next + len > x86_gsize - 0x1000000 { ret = 0; }
        else { ret = x86_mmap_next; x86_mmap_next += len; }
    } else if win_same(fn, "VirtualFree") { ret = 1; }
    else if win_one(fn) { ret = 1; }                              // the start of a program of jexcmp: nothing to set up here
    else if win_zero(fn) { ret = 0; }
    else if win_same(fn, "GetEnvironmentStringsW") {                // no variables: two zeros
        i64 at = x86_mmap_next; x86_mmap_next += 4096;
        x86_wr(at, 4, 0);
        ret = at;
    }
    else if win_same(fn, "GetCommandLineW") {                      // the name of the program only (UTF-16), in a page of its own
        i64 at = x86_mmap_next; x86_mmap_next += 4096;
        x86_wr(at, 2, 'a'); x86_wr(at + 2, 2, 0);
        ret = at;
    } else {
        jerr << "simucli: the program calls " << name << ": not provided yet (simucli answers ExitProcess, GetStdHandle, WriteFile, ReadFile, GetLastError, VirtualAlloc, VirtualFree)\n";
        x86_running = 0; x86_exit_code = 127; return;
    }
    x86_r[0] = ret;
    x86_rip = x86_rd(sp, 8);                                      // return to the caller
    x86_r[4] = sp + 8;
}
