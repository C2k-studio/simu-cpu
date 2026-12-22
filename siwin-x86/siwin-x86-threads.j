// siwin-x86-threads.j -- threads, pipes and a virtual window for the Windows layer (siwin), added 2026-12-20 (owner: "run simucli_wingui.exe on simucli").
// Threads are taken in turns (no two run at once): a thread gives the machine away when it must wait (an empty pipe, Sleep, a poll of the
// messages, SwitchToThread, WaitForSingleObject). A call that cannot finish is tried again later: the instruction pointer stays on its hook.
// The window is virtual: a window handle, a queue of keys (the variable SIMUCLI_KEYS, with \n for Enter), the text drawn by TextOutW is counted.

i64 wp_n;
i64 gp_on;
i64 gp_ready;
i64 gp_shot_done;
i64 gui_open;
i64 gui_polls;
i64 gui_keypos;
i64 gui_text;
String gui_keys;
bool gui_keys_read;
i64 wt_n;                      // threads made so far, the main one included
i64 wt_cur;
i64 wt_regs[1024];             // 64 threads x 16 registers
i64 wt_rip[64];
i64 wt_fs[64];
i64 wt_state[64];              // 1 runs, 2 ended
i64 wt_stk[64];                // the top of the stack of each thread (a slot of an ended thread whose handle is closed is used again, with its stack)
i64 wt_wake[64];               // the time (ms) at which a thread that is in Sleep goes on (0: not sleeping)
i64 wt_closed[64];             // 1 when CloseHandle was called on the handle of the thread
i64 wt_idle;                   // blocked tries in a row: a deadlock when it gets big

void wt_init() {
    wt_n = 1; wt_cur = 0; wt_state[0] = 1; wt_idle = 0;
    wp_n = 0; gp_on = 0; gp_ready = 0; gp_shot_done = 0; gui_open = 0; gui_polls = 0; gui_keypos = 0; gui_text = 0; gui_keys = ""; gui_keys_read = false;
}

void wt_save() {
    for i = 0 < 16; i++ { wt_regs[wt_cur * 16 + i] = wregs[i]; }
    wt_rip[wt_cur] = wrip[0];
    wt_fs[wt_cur] = wfs[0];
}
void wt_load(i64 t) {
    for i = 0 < 16; i++ { wregs[i] = wt_regs[t * 16 + i]; }
    wrip[0] = wt_rip[t];
    wfs[0] = wt_fs[t];
    wt_cur = t;
}
// give the machine to the next thread that runs; stays when there is none
void wt_yield() {
    if wt_n < 2 { return; }
    for k = 1 < wt_n + 1; k++ {
        i64 t = (wt_cur + k) % wt_n;
        if t != wt_cur && wt_state[t] == 1 { wt_save(); wt_load(t); return; }
    }
}
// the call cannot finish now: leave the instruction pointer on the hook and let the others run
void wt_block() {
    wt_idle += 1;
    if wt_idle > 300000 {
        jerr << host_prefix() << "every thread waits (a deadlock): the program is stopped\n";
        wrun[0] = 0; wexit[0] = 124; return;
    }
    wt_yield();
}
// a thread function returned (hook 1)
void wt_end() {
    wt_state[wt_cur] = 2;
    wt_idle = 0;
    wt_save();
    for t = 0 < wt_n; t++ { if wt_state[t] == 1 { wt_load(t); return; } }
    wrun[0] = 0; wexit[0] = 0;
}
// CreateThread(attributes, stack size, start, parameter, flags, &id): the handle
i64 wt_create(i64 start, i64 param, i64 idp) {
    i64 t = 0 - 1;
    for k = 1 < wt_n; k++ { if wt_state[k] == 2 && wt_closed[k] == 1 { t = k; break; } }          // an ended thread whose handle is closed: its place is free
    i64 top = 0;
    if t >= 0 { top = wt_stk[t]; }
    else {
        if wt_n >= 64 { win_lasterr = 8; return 0; }
        t = wt_n;
        i64 size = 1048576;
        if wmmap[0] + size > wsize - 0x1000000 { win_lasterr = 8; return 0; }
        top = wmmap[0] + size;
        wmmap[0] += size;
        wt_n += 1;
        wt_stk[t] = top;
    }
    wt_closed[t] = 0;
    i64 sp = top - 72;                                       // as after a call: sp + 8 is a multiple of 16, with the shadow space above
    win_wr(sp, 8, win_hook() + 16);                          // hook 1: the return of a thread
    for i = 0 < 16; i++ { wt_regs[t * 16 + i] = 0; }
    wt_regs[t * 16 + 1] = param;                             // rcx
    wt_regs[t * 16 + 4] = sp;
    wt_rip[t] = start;
    wt_fs[t] = wfs[0];
    wt_state[t] = 1;
    if idp != 0 { win_wr(idp, 4, 1000 + t); }
    return 0x300 + t;
}

// ---------------------------------------------------------------- pipes: handle 0x1000 + 2 * p reads, + 1 writes
char^ wp_buf;                  // 8 pipes of 64 KB
i64 wp_rdn[8];
i64 wp_wrn[8];
i64 wp_hfd[8];                  // the read end of a host pipe when a program of the host (CreateProcessW) writes to this pipe, else 0 (a descriptor is never 0 here: 0 is the input)
// the processes that this program made (CreateProcessW): the handle 0x500 + k is the process, 0x600 + k its first thread
i64 wproc_pid[16]; i64 wproc_done[16]; i64 wproc_code[16]; i64 wproc_n;
bool wp_is(i64 h) { return h >= 0x1000 && h < 0x1000 + 2 * wp_n; }
i64 wp_make(i64 hr_at, i64 hw_at) {
    if wp_n >= 8 { win_lasterr = 8; return 0; }
    if wp_buf == null { wp_buf = (char^)Mem::alloc(8 * 65536); }
    i64 p = wp_n;
    wp_n += 1;
    wp_rdn[p] = 0; wp_wrn[p] = 0; wp_hfd[p] = 0;
    win_wr(hr_at, 8, 0x1000 + 2 * p);
    win_wr(hw_at, 8, 0x1001 + 2 * p);
    return 1;
}
// ReadFile / WriteFile on a pipe: 1 done, 0 failed, 2 must wait
i64 wp_io(bool write, i64 h, i64 buf, i64 n, i64 donep) {
    i64 p = (h - 0x1000) / 2;
    bool is_write_end = ((h - 0x1000) & 1) == 1;
    if write != is_write_end || buf < 0 || buf + n > wsize { win_lasterr = 6; return 0; }
    i64 have = wp_wrn[p] - wp_rdn[p];
    i64 got = 0;
    if write {
        i64 room = 65536 - have;
        if room == 0 && n > 0 { return 2; }
        got = n; if got > room { got = room; }
        for i = 0 < got; i++ { wp_buf[p * 65536 + ((wp_wrn[p] + i) & 65535)] = wmem[buf + i]; }
        wp_wrn[p] += got;
    } else {
        if wp_hfd[p] != 0 && n > 0 {                                 // a program of the host writes here: read the host pipe (the end of its output is the end of the file)
            i64 r = Sys::read(wp_hfd[p], (void^)(wmem + buf), n);
            if r <= 0 { win_lasterr = 109; return 0; }               // ERROR_BROKEN_PIPE
            if donep != 0 { win_wr(donep, 4, r); }
            return 1;
        }
        if have == 0 && n > 0 { return 2; }
        got = n; if got > have { got = have; }
        for i = 0 < got; i++ { wmem[buf + i] = wp_buf[p * 65536 + ((wp_rdn[p] + i) & 65535)]; }
        wp_rdn[p] += got;
    }
    if donep != 0 { win_wr(donep, 4, got); }
    return 1;
}


// ---------------------------------------------------------------- the popup of cmf: the picture of the window goes to the screen window of the app
// (the same messages as <popupcanvas>: ESC ] 7777 ; gfx ; open ; W ; H ; PATH BEL, present, close; the keys of the person come on the standard input)
char^ gp_px;                   // 640 x 400 dots, blue green red alpha
char^ gp_glyph;                // 95 letters x 16 rows
i64 gp_fd;
String gp_path;
char gp_tio[64];

i64 gp_hexval(i64 c) { if c >= 'a' { return c - 'a' + 10; } if c >= 'A' { return c - 'A' + 10; } return c - '0'; }

bool gp_available() {
    Option<String> e = Env::get("CMF");
    if e.is_none() { return false; }
    return Sys::isatty(0) == 0;
}
void gp_buffers() {
    if gp_ready == 1 { return; }
    gp_ready = 1;
    gp_px = (char^)Mem::alloc(640 * 400 * 4 + 16);
    for i in 0..640 * 400 { gp_px[i * 4] = (char)255; gp_px[i * 4 + 1] = (char)255; gp_px[i * 4 + 2] = (char)255; gp_px[i * 4 + 3] = (char)255; }
    String hx = gui_fonthex();
    gp_glyph = (char^)Mem::alloc(95 * 16 + 8);
    for i in 0..95 * 16 { gp_glyph[i] = (char)(gp_hexval(hx[2 * i]) * 16 + gp_hexval(hx[2 * i + 1])); }
}
void gp_open() {
    gp_buffers();
    if gp_on == 1 || !gp_available() { return; }
    String tmp = "/data/local/tmp";
    Option<String> t = Env::get("TMPDIR");
    if t.is_some() { tmp = t.unwrap(); }
    gp_path = tmp + "/simucli-gfx-" + stg(Sys::getpid());
    gp_fd = Sys::open_write(gp_path.c());
    if gp_fd < 0 { return; }
    Sys::write(gp_fd, gp_px, 640 * 400 * 4);
    Sys::tty_get(0, @gp_tio);
    char r[64];
    for i in 0..64 { r[i] = gp_tio[i]; }
    r[12] = r[12] & 244;                                   // the keys come one by one: no echo, no line editing, no signals
    Sys::tty_set(0, @r);
    jout << "\e]7777;gfx;open;640;400;" << gp_path << "\a";
    __flush();
    gp_on = 1;
}
// SIMUCLI_SCREENSHOT=FILE: the picture of the virtual window is written as a PPM file when the window ends (a test reads it)
void gp_shot() {
    if gp_ready != 1 { return; }
    switch host_option("SCREENSHOT") {
        Option::Some(f): {
            if f.len == 0 { return; }
            String head = "P6\n640 400\n255\n";
            i64 n = head.len + 640 * 400 * 3;
            char^ o = (char^)Mem::alloc(n + 8);
            for i in 0..head.len { o[i] = (char)head[i]; }
            for p in 0..640 * 400 {
                o[head.len + p * 3] = gp_px[p * 4 + 2]; o[head.len + p * 3 + 1] = gp_px[p * 4 + 1]; o[head.len + p * 3 + 2] = gp_px[p * 4];
            }
            i64 fd = Sys::open_write((f + "").c());
            if fd >= 0 { Sys::write(fd, o, n); Sys::close(fd); }
            Mem::free((void^)o);
        }
        Option::None: { }
    }
}
void gp_close() {
    if gp_shot_done == 0 { gp_shot_done = 1; gp_shot(); }
    if gp_on != 1 { return; }
    gp_on = 0;
    jout << "\e]7777;gfx;close\a";
    __flush();
    Sys::tty_set(0, @gp_tio);
    Sys::close(gp_fd);
    Fs::remove(gp_path + "");
}
void gp_present() {
    if gp_on != 1 { return; }
    Sys::lseek(gp_fd, 0, 0);
    Sys::write(gp_fd, gp_px, 640 * 400 * 4);
    jout << "\e]7777;gfx;present\a";
    __flush();
}
// TextOutW(dc, x, y, text, length): every letter is a block of 8 x 16 dots, black on white
void gp_text(i64 x, i64 y, i64 str, i64 n) {
    if gp_ready != 1 || str < 0 || str + 2 * n > wsize { return; }
    for i in 0..n {
        i64 c = win_rd(str + 2 * i, 2);
        if c < 32 || c > 126 { c = '?'; }
        for row in 0..16 {
            i64 bits = gp_glyph[(c - 32) * 16 + row] & 255;
            for col in 0..8 {
                i64 px = x + 8 * i + col;
                i64 py = y + row;
                if px < 0 || px >= 640 || py < 0 || py >= 400 { continue; }
                i64 v = 255;
                if (bits >> (7 - col)) & 1 == 1 { v = 0; }
                i64 at = (py * 640 + px) * 4;
                gp_px[at] = (char)v; gp_px[at + 1] = (char)v; gp_px[at + 2] = (char)v;
            }
        }
    }
}
// SetDIBitsToDevice(dc, xDest, yDest, w, h, xSrc, ySrc, startScan, lines, bits, bitmapinfo, colourUse): a picture of 24 or 32 bits goes to the window
void gp_dib(i64 dx, i64 dy, i64 w, i64 sp) {
    if gp_ready != 1 { return; }
    i64 xs = win_rd(sp + 48, 8); i64 ys = win_rd(sp + 56, 8);          // the 5th argument (the height) is at sp + 40, after the return address and the shadow space
    i64 lines = win_rd(sp + 72, 8) & 0xffffffff;
    i64 bits = win_rd(sp + 80, 8); i64 bmi = win_rd(sp + 88, 8);
    if bmi < 0 || bmi + 40 > wsize || bits < 0 { return; }
    i64 bw = win_rd(bmi + 4, 4);
    i64 bh = win_rd(bmi + 8, 4); bool up = true;               // a positive height: the first line in the memory is the bottom one
    if bh >= 0x80000000 { bh = 0x100000000 - bh; up = false; }
    i64 bpp = win_rd(bmi + 14, 2);
    if (bpp != 24 && bpp != 32) || bw <= 0 || bh <= 0 { return; }
    i64 stride = ((bw * bpp + 31) / 32) * 4;
    if bits + stride * bh > wsize { return; }
    for r in 0..lines {
        i64 sy = ys + r;
        if sy < 0 || sy >= bh { continue; }
        i64 mem_row = sy; if up { mem_row = bh - 1 - sy; }
        for c in 0..w {
            i64 sx = xs + c;
            i64 px = dx + c; i64 py = dy + r;
            if sx < 0 || sx >= bw || px < 0 || px >= 640 || py < 0 || py >= 400 { continue; }
            i64 at = bits + mem_row * stride + sx * (bpp / 8);
            i64 o = (py * 640 + px) * 4;
            gp_px[o] = wmem[at]; gp_px[o + 1] = wmem[at + 1]; gp_px[o + 2] = wmem[at + 2];
        }
    }
    gp_present();
}
// the next byte of the keyboard within ms: -1 none
i64 gp_byte(i64 ms) {
    if !Input::ready(ms) { return 0 - 1; }
    char b[2];
    i64 n = Sys::read(0, @b, 1);
    if n <= 0 { return 0 - 1; }
    return b[0] & 255;
}
// what the person did: letters go to the queue of keys (1 = Up, 2 = Down for the history); a closed window or Esc / Ctrl-C ends the window
void gp_poll() {
    while gp_on == 1 {
        i64 c = gp_byte(0);
        if c < 0 { return; }
        if c == 3 || c == 4 { gp_close(); gui_open = 0; return; }
        if c == 127 { c = 8; }
        if c == 10 { c = 13; }                                  // Enter may come as a new line
        if c != 27 { gui_keys.push((char)c); continue; }
        i64 d = gp_byte(80);
        if d < 0 { gp_close(); gui_open = 0; return; }        // Esc alone
        if d == '[' {
            i64 e = gp_byte(80);
            if e == 'A' { gui_keys.push((char)1); } else if e == 'B' { gui_keys.push((char)2); }
            continue;
        }
        if d == ']' {
            String m = "";
            while m.len < 200 { i64 x = gp_byte(500); if x < 0 || x == 7 { break; } m.push((char)x); }
            if m.starts_with("7777;gfx-closed") || m.starts_with("7777;gfx-error") { gp_on = 0; gui_open = 0; Sys::tty_set(0, @gp_tio); return; }
        }
    }
}

// ---------------------------------------------------------------- the virtual window (USER32, GDI32)

void gui_load_keys() {
    gui_keys_read = true;
    gui_keys = "";
    switch host_option("KEYS") {
        Option::Some(v): {
            i64 i = 0;
            while i < v.len {
                if v[i] == '\\' && i + 1 < v.len && v[i + 1] == 'n' { gui_keys.push(13); i += 2; }
                else { gui_keys.push(v[i]); i += 1; }
            }
        }
        Option::None: { }
    }
}
// the functions of USER32 and GDI32: true when it was answered, the result in win_tfr
bool win_gui(String fn, i64 a1, i64 a2, i64 a3, i64 a4, i64 sp) {
    win_tfr = 1;
    if win_same(fn, "CreateWindowExW") { gui_open = 1; win_tfr = 0x5000; gp_open(); return true; }
    if win_same(fn, "PeekMessageW") {                        // (&msg, window, min, max, remove): the keys of SIMUCLI_KEYS, then nothing
        if !gui_keys_read { gui_load_keys(); }
        if gp_on == 1 { gp_poll(); }
        if gui_keypos < gui_keys.len && a1 >= 0 && a1 + 48 <= wsize {
            for i = 0 < 48; i++ { wmem[a1 + i] = 0; }
            i64 kc = gui_keys[gui_keypos] & 255;
            if kc == 1 || kc == 2 { win_wr(a1 + 8, 4, 0x100); win_wr(a1 + 16, 8, 38 + 2 * (kc - 1)); }   // WM_KEYDOWN: Up 38, Down 40
            else { win_wr(a1 + 8, 4, 0x102); win_wr(a1 + 16, 8, kc); }                                  // WM_CHAR
            gui_keypos += 1; gui_polls = 0;
            return true;
        }
        gui_polls += 1;
        win_tfr = 0;
        return true;
    }
    if win_same(fn, "IsWindow") { win_tfr = 1; if gui_open == 0 || (gui_polls > 20000 && gp_on != 1) { win_tfr = 0; } return true; }
    if win_same(fn, "DestroyWindow") { gui_open = 0; gp_close(); return true; }
    if win_same(fn, "GetDC") { win_tfr = 0x6000; return true; }
    if win_same(fn, "TextOutW") { gui_text += 1; gp_text(a2, a3, a4, win_rd(sp + 40, 8) & 0xffffffff); return true; }
    if win_same(fn, "GetClientRect") {
        if a2 >= 0 && a2 + 16 <= wsize { win_wr(a2, 4, 0); win_wr(a2 + 4, 4, 0); win_wr(a2 + 8, 4, 640); win_wr(a2 + 12, 4, 400); }
        return true;
    }
    if win_same(fn, "GetWindowTextW") { win_tfr = 0; return true; }
    if win_same(fn, "ReleaseDC") { gp_present(); return true; }
    if win_same(fn, "SetDIBitsToDevice") { gp_dib(a2, a3, a4, sp); return true; }
    String quiet = " TranslateMessage DispatchMessageW ReleaseDC SetTextColor SetBkColor SelectObject SetWindowTextW GetStockObject CreateFontW SendMessageW ShowWindow ";
    if quiet.contains(" " + fn + " ") { return true; }
    return false;
}

// ---------------------------------------------------------------- CreateProcessW: another program, started on the host (a child of simucli)
// the text of a UTF-16 string of the guest (no change of the slashes)
String win_wtext(i64 a) {
    String s = "";
    i64 n = 0;
    while n < 4096 && a >= 0 && a + 2 * n + 4 < wsize {
        i64 c = win_rd(a + 2 * n, 2);
        if c == 0 { break; }
        n += 1;
        if c >= 0xd800 && c < 0xdc00 { c = 0x10000 + ((c - 0xd800) << 10) + (win_rd(a + 2 * n, 2) - 0xdc00); n += 1; }
        char b = 0;
        if c < 128 { b = c; s.push(b); }
        else if c < 0x800 { b = 0xc0 | (c >> 6); s.push(b); b = 0x80 | (c & 63); s.push(b); }
        else if c < 0x10000 { b = 0xe0 | (c >> 12); s.push(b); b = 0x80 | ((c >> 6) & 63); s.push(b); b = 0x80 | (c & 63); s.push(b); }
        else { b = 0xf0 | (c >> 18); s.push(b); b = 0x80 | ((c >> 12) & 63); s.push(b); b = 0x80 | ((c >> 6) & 63); s.push(b); b = 0x80 | (c & 63); s.push(b); }
    }
    return s;
}
// a command line cut into words by the rules of Windows (CommandLineToArgvW): spaces split, "..." groups, 2n backslashes before a quote are n, 2n+1 are n and a quote
String[] win_split_line(String line) {
    String[] out = arr(8);
    String cur = "";
    bool inq = false;
    bool have = false;
    i64 i = 0;
    while i < line.len {
        char c = line[i];
        if c == '\\' {
            i64 nb = 0;
            while i < line.len && line[i] == '\\' { nb += 1; i += 1; }
            if i < line.len && line[i] == '"' {
                for k in 0..nb / 2 { cur.push('\\'); }
                if nb % 2 == 1 { cur.push('"'); i += 1; }
            } else { for k in 0..nb { cur.push('\\'); } }
            have = true;
            continue;
        }
        if c == '"' { inq = !inq; have = true; i += 1; continue; }
        if (c == ' ' || c == '\t') && !inq { if have { out.push(cur + ""); cur = ""; have = false; } i += 1; continue; }
        cur.push(c); have = true; i += 1;
    }
    if have { out.push(cur + ""); }
    return out;
}
// the path of a program as the host sees it: "C:\\x\\a.exe" is "/x/a.exe" inside the folder of the program (the same cut as the files)
bool win_is_file(String path) { return Fs::exists(path); }
// CreateProcessW(application, command line, security 1, security 2, inherit, flags, environment, folder, startup info, process information): 1, or 0 and the error
i64 wproc_create(i64 app, i64 cmd, i64 sinfo, i64 pinfo) {
    if wproc_n >= 16 { win_lasterr = 8; return 0; }
    String line = win_wtext(cmd);
    String[] words = win_split_line(line);
    String name = "";
    if app != 0 { name = win_wtext(app); } else if words.len > 0 { name = words[0] + ""; }
    if name.len == 0 { win_lasterr = 87; return 0; }
    String[] rest = arr(8);
    for i in 1..words.len { rest.push(words[i] + ""); }
    // where does its output go: a pipe of the guest that a program of the host writes to (a host pipe), or where ours goes
    i64 wfd = 0 - 1;
    i64 rfd = 0;
    if sinfo > 0 && (win_rd(sinfo + 60, 4) & 0x100) != 0 {
        i64 ho = win_rd(sinfo + 88, 8);
        if wp_is(ho) && ((ho - 0x1000) & 1) == 1 {
            i32 hp[2];
            if Sys::pipe(@hp) == 0 { rfd = hp[0]; wfd = hp[1]; }
        }
    }
    // a program of the guest (a PE file that is there) is run by simucli itself; any other name is a program of the host (looked for in PATH)
    String path = name.replace("\\", "/");
    if path.len > 2 && path[1] == ':' { path = path.slice(2, path.len) + ""; }
    String file = "";
    if win_is_file(path) { file = path + ""; } else if win_is_file(path + ".exe") { file = path + ".exe"; }
    __flush();
    i64 pid = 0 - 1;
    if file.len > 0 {
        Result<String, Error> rr = Fs::read_bytes(file);
        if rr.is_ok() {
            String head = rr.unwrap();
            if head.len > 2 && head[0] == 'M' && head[1] == 'Z' {
                String[] a2 = arr(8);
                a2.push("run"); a2.push(file + "");
                for i in 0..rest.len { a2.push(rest[i] + ""); }
                pid = Proc::launch("/proc/self/exe", a2, wfd);
            }
        }
    }
    if pid < 0 {
        String host = path + "";
        if host.len > 4 {
            String tail = host.slice(host.len - 4, host.len) + "";
            if tail == ".exe" { host = host.slice(0, host.len - 4) + ""; }
        }
        pid = Proc::launch(host, rest, wfd);
    }
    if wfd >= 0 { Sys::close(wfd); }
    if pid < 0 { if rfd != 0 { Sys::close(rfd); } win_lasterr = 2; return 0; }
    if rfd != 0 { i64 ho = win_rd(sinfo + 88, 8); wp_hfd[(ho - 0x1000) / 2] = rfd; }
    i64 k = wproc_n;
    wproc_n += 1;
    wproc_pid[k] = pid; wproc_done[k] = 0; wproc_code[k] = 0;
    if pinfo > 0 {
        win_wr(pinfo, 8, 0x500 + k);
        win_wr(pinfo + 8, 8, 0x600 + k);
        win_wr(pinfo + 16, 4, pid);
        win_wr(pinfo + 20, 4, pid);
    }
    return 1;
}
// has the process ended? wait: wait for it (only when no other thread must run). 1 ended (the code is kept), 0 still running
i64 wproc_poll(i64 k, bool wait) {
    if wproc_done[k] == 1 { return 1; }
    i64 st = 0;
    i64 r = Sys::try_wait(wproc_pid[k], @st);
    if r == 0 && wait { r = Sys::wait(wproc_pid[k], @st); }
    if r <= 0 { return 0; }
    i64 sig = st & 127;
    wproc_code[k] = (st >> 8) & 255;
    if sig != 0 { wproc_code[k] = 128 + sig; }
    wproc_done[k] = 1;
    return 1;
}
