// win_th.j -- threads, pipes and a virtual window for the Windows layer (siwin), added 2026-12-20 (owner: "run simucli_wingui.exe on simucli").
// Threads are taken in turns (no two run at once): a thread gives the machine away when it must wait (an empty pipe, Sleep, a poll of the
// messages, SwitchToThread, WaitForSingleObject). A call that cannot finish is tried again later: the instruction pointer stays on its hook.
// The window is virtual: a window handle, a queue of keys (the variable SIMUCLI_KEYS, with \n for Enter), the text drawn by TextOutW is counted.

i64 wp_n;
i64 gui_open;
i64 gui_polls;
i64 gui_keypos;
i64 gui_text;
String gui_keys;
bool gui_keys_read;
i64 wt_n;                      // threads made so far, the main one included
i64 wt_cur;
i64 wt_regs[128];              // 8 threads x 16 registers
i64 wt_rip[8];
i64 wt_fs[8];
i64 wt_state[8];               // 1 runs, 2 ended
i64 wt_idle;                   // blocked tries in a row: a deadlock when it gets big

void wt_init() {
    wt_n = 1; wt_cur = 0; wt_state[0] = 1; wt_idle = 0;
    wp_n = 0; gui_open = 0; gui_polls = 0; gui_keypos = 0; gui_text = 0; gui_keys = ""; gui_keys_read = false;
}

void wt_save() {
    for i = 0 < 16; i++ { wt_regs[wt_cur * 16 + i] = x86_r[i]; }
    wt_rip[wt_cur] = x86_rip;
    wt_fs[wt_cur] = x86_fsbase;
}
void wt_load(i64 t) {
    for i = 0 < 16; i++ { x86_r[i] = wt_regs[t * 16 + i]; }
    x86_rip = wt_rip[t];
    x86_fsbase = wt_fs[t];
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
        jerr << "simucli: every thread waits (a deadlock): the program is stopped\n";
        x86_running = 0; x86_exit_code = 124; return;
    }
    wt_yield();
}
// a thread function returned (hook 1)
void wt_end() {
    wt_state[wt_cur] = 2;
    wt_idle = 0;
    wt_save();
    for t = 0 < wt_n; t++ { if wt_state[t] == 1 { wt_load(t); return; } }
    x86_running = 0; x86_exit_code = 0;
}
// CreateThread(attributes, stack size, start, parameter, flags, &id): the handle
i64 wt_create(i64 start, i64 param, i64 idp) {
    if wt_n >= 8 { win_lasterr = 8; return 0; }
    i64 t = wt_n;
    i64 size = 1048576;
    if x86_mmap_next + size > x86_gsize - 0x1000000 { win_lasterr = 8; return 0; }
    i64 top = x86_mmap_next + size;
    x86_mmap_next += size;
    i64 sp = top - 72;                                       // as after a call: sp + 8 is a multiple of 16, with the shadow space above
    x86_wr(sp, 8, win_hook() + 16);                          // hook 1: the return of a thread
    for i = 0 < 16; i++ { wt_regs[t * 16 + i] = 0; }
    wt_regs[t * 16 + 1] = param;                             // rcx
    wt_regs[t * 16 + 4] = sp;
    wt_rip[t] = start;
    wt_fs[t] = x86_fsbase;
    wt_state[t] = 1;
    wt_n += 1;
    if idp != 0 { x86_wr(idp, 4, 1000 + t); }
    return 0x300 + t;
}

// ---------------------------------------------------------------- pipes: handle 0x1000 + 2 * p reads, + 1 writes
char^ wp_buf;                  // 8 pipes of 64 KB
i64 wp_rdn[8];
i64 wp_wrn[8];
bool wp_is(i64 h) { return h >= 0x1000 && h < 0x1000 + 2 * wp_n; }
i64 wp_make(i64 hr_at, i64 hw_at) {
    if wp_n >= 8 { win_lasterr = 8; return 0; }
    if wp_buf == null { wp_buf = (char^)Mem::alloc(8 * 65536); }
    i64 p = wp_n;
    wp_n += 1;
    wp_rdn[p] = 0; wp_wrn[p] = 0;
    x86_wr(hr_at, 8, 0x1000 + 2 * p);
    x86_wr(hw_at, 8, 0x1001 + 2 * p);
    return 1;
}
// ReadFile / WriteFile on a pipe: 1 done, 0 failed, 2 must wait
i64 wp_io(bool write, i64 h, i64 buf, i64 n, i64 donep) {
    i64 p = (h - 0x1000) / 2;
    bool is_write_end = ((h - 0x1000) & 1) == 1;
    if write != is_write_end || buf < 0 || buf + n > x86_gsize { win_lasterr = 6; return 0; }
    i64 have = wp_wrn[p] - wp_rdn[p];
    i64 got = 0;
    if write {
        i64 room = 65536 - have;
        if room == 0 && n > 0 { return 2; }
        got = n; if got > room { got = room; }
        for i = 0 < got; i++ { wp_buf[p * 65536 + ((wp_wrn[p] + i) & 65535)] = x86_gm[buf + i]; }
        wp_wrn[p] += got;
    } else {
        if have == 0 && n > 0 { return 2; }
        got = n; if got > have { got = have; }
        for i = 0 < got; i++ { x86_gm[buf + i] = wp_buf[p * 65536 + ((wp_rdn[p] + i) & 65535)]; }
        wp_rdn[p] += got;
    }
    if donep != 0 { x86_wr(donep, 4, got); }
    return 1;
}

// ---------------------------------------------------------------- the virtual window (USER32, GDI32)

void gui_load_keys() {
    gui_keys_read = true;
    gui_keys = "";
    switch Env::get("SIMUCLI_KEYS") {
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
    if win_same(fn, "CreateWindowExW") { gui_open = 1; win_tfr = 0x5000; return true; }
    if win_same(fn, "PeekMessageW") {                        // (&msg, window, min, max, remove): the keys of SIMUCLI_KEYS, then nothing
        if !gui_keys_read { gui_load_keys(); }
        if gui_keypos < gui_keys.len && a1 >= 0 && a1 + 48 <= x86_gsize {
            for i = 0 < 48; i++ { x86_gm[a1 + i] = 0; }
            x86_wr(a1 + 8, 4, 0x102);                        // WM_CHAR
            x86_wr(a1 + 16, 8, gui_keys[gui_keypos] & 255);
            gui_keypos += 1; gui_polls = 0;
            return true;
        }
        gui_polls += 1;
        win_tfr = 0;
        return true;
    }
    if win_same(fn, "IsWindow") { win_tfr = 1; if gui_open == 0 || gui_polls > 20000 { win_tfr = 0; } return true; }
    if win_same(fn, "DestroyWindow") { gui_open = 0; return true; }
    if win_same(fn, "GetDC") { win_tfr = 0x6000; return true; }
    if win_same(fn, "TextOutW") { gui_text += 1; return true; }
    if win_same(fn, "GetClientRect") {
        if a2 >= 0 && a2 + 16 <= x86_gsize { x86_wr(a2, 4, 0); x86_wr(a2 + 4, 4, 0); x86_wr(a2 + 8, 4, 640); x86_wr(a2 + 12, 4, 400); }
        return true;
    }
    if win_same(fn, "GetWindowTextW") { win_tfr = 0; return true; }
    String quiet = " TranslateMessage DispatchMessageW ReleaseDC SetTextColor SetBkColor SelectObject SetWindowTextW GetStockObject CreateFontW SetDIBitsToDevice SendMessageW ShowWindow ";
    if quiet.contains(" " + fn + " ") { return true; }
    return false;
}
