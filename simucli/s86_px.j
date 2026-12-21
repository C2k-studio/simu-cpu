// the prompt over the x86-64 core and siwin: /load /run /step /regs /mem /break /reset /info for an x86-64 program (a Linux ELF or a Windows PE)
// (the ARM64 program of the prompt is the engine simu-arm64/simu.j; this part is the other core, simu-x86/x86.j, and siwin, siwin-x86/win.j)

bool px_on;                         // the loaded program is x86-64 (or Windows)
i64 px_break[32];
i64 px_nbreak;
String px_path;
String[] px_args;

// 1 when the file is an x86-64 program (ELF or PE) that this part runs
bool px_is(String path) { return x86_machine_of(path) == 0x3e; }

bool px_open(String path, String[] args) {
    px_path = path + "";
    px_args = args;
    x86_icount = 0;
    x86_rip = 0;
    for i in 0..16 { x86_r[i] = 0; }
    if x86_open(path, args, 0, true, 0, false, false) == 0 { return false; }
    px_on = true;
    return true;
}

bool px_ended() { return x86_running == 0; }
bool px_windows() { return x86_os_on == 1; }

// one instruction (a call into siwin counts as one)
void px_one() {
    if x86_os_on == 1 && x86_rip >= x86_os_hook && x86_rip < x86_os_hook + 4096 { x86_os^.call(); } else { x86_step(); }
    x86_icount += 1;
    if xt_n > 1 { x86_thr_tick(); }
}

bool px_has_break(i64 a) {
    for i in 0..px_nbreak { if px_break[i] == a { return true; } }
    return false;
}

// 0: the program ended, 1: a break point, 2: the limit
i64 px_run(i64 limit) {
    i64 n = 0;
    while x86_running == 1 {
        px_one();
        n += 1;
        if limit > 0 && n >= limit { return 2; }
        if px_nbreak > 0 && x86_running == 1 && px_has_break(x86_rip) { return 1; }
    }
    return 0;
}

String px_hex16(i64 v) {
    String h = tohex(v);
    while h.len < 16 { h = "0" + h; }
    return h;
}

void px_regs() {
    String[] names = "rax rcx rdx rbx rsp rbp rsi rdi r8 r9 r10 r11 r12 r13 r14 r15".split(" ");
    String line = "";
    for i in 0..16 {
        line = line + right_pad(names[i] + "", 4) + right_pad("0x" + px_hex16(x86_r[i]), 20);
        if i % 2 == 1 { jout << line << "\n"; line = ""; }
    }
    jout << "rip 0x" << px_hex16(x86_rip) << "   flags C=" << x86_cf << " Z=" << x86_zf << " S=" << x86_sf << " O=" << x86_of << " P=" << x86_pf << "\n";
}

// the bytes of the instruction that comes next (the first 8) as hex
String px_next_bytes() {
    if x86_rip < 0 || x86_rip + 8 > x86_gsize { return ""; }
    String hex = "0123456789abcdef";
    String out = "";
    for k in 0..8 {
        i64 b = x86_gm[x86_rip + k] & 255;
        out = out + hex.slice(b >> 4, (b >> 4) + 1) + hex.slice(b & 15, (b & 15) + 1) + " ";
    }
    return out;
}

void px_steps(i64 n) {
    i64 old[16];
    for k in 0..n {
        if x86_running == 0 { jout << "the program has ended; /reset starts it again\n"; return; }
        for i in 0..16 { old[i] = x86_r[i]; }
        String ins = x86_dis(x86_rip);
        String raw = "";
        String hx = "0123456789abcdef";
        for b in 0..dis_len { i64 v = x86_gm[x86_rip + b] & 255; raw = raw + hx.slice(v >> 4, (v >> 4) + 1) + hx.slice(v & 15, (v & 15) + 1) + " "; }
        while raw.len < 30 { raw = raw + " "; }
        jout << "0x" << px_hex16(x86_rip) << "  " << raw << ins << "\n";
        flush_out();
        px_one();
        flush_out();
        String[] names = "rax rcx rdx rbx rsp rbp rsi rdi r8 r9 r10 r11 r12 r13 r14 r15".split(" ");
        String changed = "";
        for i in 0..16 { if x86_r[i] != old[i] { changed = changed + "  " + names[i] + "=0x" + tohex(x86_r[i]); } }
        if changed.len > 0 { jout << dim("   " + changed) << "\n"; }
    }
}

void px_mem(i64 a, i64 n) {
    if n < 1 { n = 64; }
    if n > 4096 { n = 4096; }
    i64 at = a;
    while at < a + n {
        String bytes = "";
        String text = "";
        String hex = "0123456789abcdef";
        for i in 0..8 {
            i64 p = at + i;
            if p < 0 || p >= x86_gsize { bytes = bytes + ".. "; text.push(' '); continue; }
            i64 v = x86_gm[p] & 255;
            bytes = bytes + hex.slice(v >> 4, (v >> 4) + 1) + hex.slice(v & 15, (v & 15) + 1) + " ";
            if v >= 32 && v < 127 { text.push((char)v); } else { text.push('.'); }
        }
        jout << left_pad("0x" + tohex(at), 12) << "  " << bytes << text << "\n";
        at += 8;
    }
}
