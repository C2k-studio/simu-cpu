// program.j -- THE STANDARD COMMAND LAYER, step R1 of docs/plan-simucli-refactor.md (owner, 2026-12-21: "the functions like /load must be standard").
// One table of functions for a loaded program of any kind: the prompt calls ONLY this table, never a function of one CPU. A kind is one struct that implements
// `Program` (it fills the table by calling the functions of its own core); a new CPU or kind is one more struct. Every command answers in the same words for every
// kind; a kind that cannot do a command says so in the same words ("not for this kind: ..."), never with another message and never with silence.
// The kinds: Arm64Program (ARM64 Linux programs and bare programs, the engine simu-arm64), X86Program (x86-64 Linux programs and, through the Windows layer, Windows
// programs: simu-x86 + siwin-x86), PcProgram (a PC boot sector or a boot CD: the core of simu-pc).
itf Program {
    // the line that says what was loaded:  loaded FILE: <kind>, starts at <address>
    fnv describe(self);
    // run until the end, a break point, the limit or Ctrl-C; false when it stopped before the end
    bool run(self);
    // n instructions, each shown
    fnv steps(self, i64 n);
    // the registers (the names and the layout of the CPU)
    fnv regs(self);
    // n bytes of the memory from the address a, as hex and text
    fnv mem(self, i64 a, i64 n);
    // what the loaded program is, where it is now, the break points
    fnv info(self);
    // /break: the words after it ("off", an address, or nothing: the list)
    fnv brk(self, String[] w);
    // start the program again from its first instruction
    bool reset(self);
    // the memory map of this kind of machine
    fnv map(self);
    // true when the program has ended
    bool ended(self);
}

// the standard answer of a command that this kind cannot do
fnv not_for_kind(String what, String why) { jout << "not for this kind (" << what << "): " << why << "\n"; }

// ---------------------------------------------------------------------------------------------------------------- ARM64
struct Arm64Program impl Program {
    fnv init(self) { }
    fnv describe(self) { arm64_describe(); }
    bool run(self) { return arm64_go_run(); }
    fnv steps(self, i64 n) { arm64_steps(n); }
    fnv regs(self) { arm64_regs(); }
    fnv mem(self, i64 a, i64 n) { arm64_mem(a, n); }
    fnv info(self) { arm64_info(); }
    fnv brk(self, String[] w) { arm64_brk(w); }
    bool reset(self) { return arm64_reset(); }
    fnv map(self) { arm64_map(); }
    bool ended(self) { return Simu::ended(); }
}

// ------------------------------------------------------------------------------------------------ x86-64 (Linux, Windows)
String px_kind_text() {
    if px_windows() { return "a Windows program (siwin)"; }
    return "an x86-64 Linux program";
}

bool px_go_run() {
    if px_ended() { jout << "the program has ended; /reset starts it again\n"; return true; }
    bool okp = false;
    i64 lim = number_of(cfg("limit"), @okp);
    i64 t1 = Time::now_ms();
    flush_out();
    i64 wy = px_run(lim);
    i64 ms1 = Time::now_ms() - t1;
    if wy == 1 { jout << "\n[stopped at the break point 0x" << tohex(x86_rip) << " after " << x86_icount << " instructions]\n"; return false; }
    if wy == 3 { jout << "\n[stopped with Ctrl-C]\n"; return false; }
    if wy == 2 { jout << "\n[stopped: the limit of " << lim << " instructions (/set limit 0 for none)]\n"; return false; }
    jout << dim("[ended with the code " + stg(x86_exit_code) + ": " + stg(x86_icount) + " instructions, " + stg(ms1) + " ms]") << "\n";
    return true;
}

fnv px_info() {
    jout << m_source << ": " << px_kind_text() << "\n";
    jout << "now at 0x" << tohex(x86_rip) << ", " << x86_icount << " instructions run\n";
    if px_ended() { jout << "it has ended (code " << x86_exit_code << "); /reset starts again\n"; }
    for i in 0..px_nbreak { jout << "break point 0x" << tohex(px_break[i]) << "\n"; }
}

fnv px_brk(String[] w) {
    if w.len > 1 && w[1] == "off" { px_nbreak = 0; jout << "no break points\n"; return; }
    if w.len < 2 { for i in 0..px_nbreak { jout << "0x" << tohex(px_break[i]) << "\n"; } if px_nbreak == 0 { jout << "/break ADDRESS\n"; } return; }
    bool okx = false;
    i64 ax = number_of(w[1] + "", @okx);
    if !okx { jout << "/break ADDRESS    /break 0x401000\n"; return; }
    if px_nbreak < 32 { px_break[px_nbreak] = ax; px_nbreak += 1; }
    jout << "break point 0x" << tohex(ax) << "\n";
}

struct X86Program impl Program {
    fnv init(self) { }
    fnv describe(self) { jout << "loaded " << m_source << ": " << px_kind_text() << ", starts at 0x" << tohex(x86_rip) << "\n"; }
    bool run(self) { return px_go_run(); }
    fnv steps(self, i64 n) { px_steps(n); }
    fnv regs(self) { px_regs(); }
    fnv mem(self, i64 a, i64 n) { px_mem(a, n); }
    fnv info(self) { px_info(); }
    fnv brk(self, String[] w) { px_brk(w); }
    bool reset(self) { return px_open(px_path + "", px_args); }
    fnv map(self) { not_for_kind("/map", "an x86-64 program has no fixed map: its memory is flat from 0 up (/mem shows it; the stack is near the top)"); }
    bool ended(self) { return px_ended(); }
}

// ---------------------------------------------------------------------------------------------------------- PC (boot sector, CD)
bool pc_on;                          // true when the loaded program is a PC image
String pc_path;                      // the file that was opened (for /reset)
i64 pcb_at[32];                      // the break points (linear addresses)
i64 pcb_n;

// opens an image of the PC for the prompt (the keys are the prompt's: none are read from the input now)
bool pcp_open(String path) {
    pc_path = path + "";
    pc_on = false;
    if pc_open(path, false) != 0 { return false; }
    pc_on = true;
    return true;
}

// the mode of the CPU in words
String pcp_mode() {
    if pc_lma == 1 && pc_cs64 == 1 { return "long mode (64 bit)"; }
    if pc_lma == 1 { return "long mode (compatibility)"; }
    if pc_pe == 1 { return "protected mode"; }
    return "real mode";
}

String pcp_hex(i64 v, i64 digits) {
    String h = tohex(v);
    while h.len < digits { h = "0" + h; }
    return h;
}

// where the next instruction is (the linear address)
i64 pcp_here() { return pc_lin(1, x86_rip); }

bool pcp_has_break(i64 a) {
    for i in 0..pcb_n { if pcb_at[i] == a { return true; } }
    return false;
}

// 0 ended, 1 break point, 2 limit, 3 Ctrl-C
i64 pcp_run(i64 limit) {
    i64 n = 0;
    Signal::watch(2);
    while !pc_ended() {
        if limit > 0 && n >= limit { return 2; }
        if (n & 1023) == 0 && std_sig_seen[2] == 1 { return 3; }
        pc_one();
        n += 1;
        if pcb_n > 0 && !pc_ended() && pcp_has_break(pcp_here()) { return 1; }
    }
    return 0;
}

struct PcProgram impl Program {
    fnv init(self) { }
    fnv describe(self) {
        String what = "a PC boot sector";
        if pc_is_cd == 1 { what = "a PC boot CD (El Torito)"; }
        jout << "loaded " << m_source << ": " << what << " (" << pcp_mode() << "), starts at " << pcp_hex(pc_seg[1], 4) << ":" << pcp_hex(x86_rip, 4) << "\n";
    }
    bool run(self) {
        if pc_ended() { jout << "the program has ended; /reset starts it again\n"; return true; }
        bool okp = false;
        i64 lim = number_of(cfg("limit"), @okp);
        i64 t1 = Time::now_ms();
        flush_out();
        bool rawk = false;
        if Sys::isatty(0) == 0 { rawk = Term::raw_keys(); pc_tty_keys = 1; }       // (Sys::isatty is 0 for a terminal)      // the keys that are typed while the program runs go to it, one at a time (Ctrl-C still stops it)
        i64 wy = pcp_run(lim);
        if rawk { Term::raw_off(); }
        pc_tty_keys = 0;
        i64 ms1 = Time::now_ms() - t1;
        flush_out();
        if wy == 1 { jout << "\n[stopped at the break point 0x" << tohex(pcp_here()) << " after " << pc_n << " instructions]\n"; return false; }
        if wy == 3 { jout << "\n[stopped with Ctrl-C]\n"; return false; }
        if wy == 2 { jout << "\n[stopped: the limit of " << lim << " instructions (/set limit 0 for none)]\n"; return false; }
        pc_vga_dump();
        jout << dim("[ended with the code " + stg(x86_exit_code) + ": " + stg(pc_n) + " instructions, " + stg(ms1) + " ms]") << "\n";
        return true;
    }
    fnv steps(self, i64 n) {
        String[] names = "eax ecx edx ebx esp ebp esi edi".split(" ");
        i64 old[8];
        for k in 0..n {
            if pc_ended() { jout << "the program has ended; /reset starts it again\n"; return; }
            for i in 0..8 { old[i] = x86_r[i]; }
            i64 la = pcp_here();
            String raw = "";
            String hx = "0123456789abcdef";
            for b in 0..8 { i64 v = x86_rd8(la + b); raw = raw + hx.slice(v >> 4, (v >> 4) + 1) + hx.slice(v & 15, (v & 15) + 1) + " "; }
            jout << pcp_hex(pc_seg[1], 4) << ":" << pcp_hex(x86_rip, 4) << "  " << raw << "\n";
            flush_out();
            pc_one();
            flush_out();
            String changed = "";
            for i in 0..8 { if x86_r[i] != old[i] { changed = changed + "  " + names[i] + "=0x" + tohex(x86_r[i] & 0xffffffff); } }
            if changed.len > 0 { jout << dim("   " + changed) << "\n"; }
        }
    }
    fnv regs(self) {
        String[] names = "eax ecx edx ebx esp ebp esi edi".split(" ");
        String line = "";
        for i in 0..8 {
            line = line + right_pad(names[i] + "", 4) + right_pad("0x" + pcp_hex(x86_r[i] & 0xffffffff, 8), 14);
            if i % 2 == 1 { jout << line << "\n"; line = ""; }
        }
        jout << "cs:ip " << pcp_hex(pc_seg[1], 4) << ":" << pcp_hex(x86_rip, 4) << "   flags 0x" << tohex(pc_flags()) << "   " << pcp_mode() << "\n";
        jout << "es " << pcp_hex(pc_seg[0], 4) << "  ss " << pcp_hex(pc_seg[2], 4) << "  ds " << pcp_hex(pc_seg[3], 4) << "  fs " << pcp_hex(pc_seg[4], 4) << "  gs " << pcp_hex(pc_seg[5], 4) << "\n";
    }
    fnv mem(self, i64 a, i64 n) { px_mem(a, n); }
    fnv info(self) {
        String what = "a PC boot sector";
        if pc_is_cd == 1 { what = "a PC boot CD (El Torito)"; }
        jout << m_source << ": " << what << "\n";
        jout << "now at " << pcp_hex(pc_seg[1], 4) << ":" << pcp_hex(x86_rip, 4) << " (linear 0x" << tohex(pcp_here()) << "), " << pc_n << " instructions run, " << pcp_mode() << "\n";
        if pc_ended() { jout << "it has ended (code " << x86_exit_code << "); /reset starts again\n"; }
        for i in 0..pcb_n { jout << "break point 0x" << tohex(pcb_at[i]) << "\n"; }
    }
    fnv brk(self, String[] w) {
        if w.len > 1 && w[1] == "off" { pcb_n = 0; jout << "no break points\n"; return; }
        if w.len < 2 { for i in 0..pcb_n { jout << "0x" << tohex(pcb_at[i]) << "\n"; } if pcb_n == 0 { jout << "/break ADDRESS    (the linear address: 0x7c00 is the boot sector)\n"; } return; }
        bool okx = false;
        i64 ax = number_of(w[1] + "", @okx);
        if !okx { jout << "/break ADDRESS    /break 0x7c00\n"; return; }
        if pcb_n < 32 { pcb_at[pcb_n] = ax; pcb_n += 1; }
        jout << "break point 0x" << tohex(ax) << "\n";
    }
    bool reset(self) { return pcp_open(pc_path + ""); }
    fnv map(self) {
        jout << "the memory map of the PC machine (64 MiB of RAM; real mode sees the first 1 MiB):\n";
        jout << "  address       what\n";
        jout << "  0x00000000    the table of the 256 interrupt vectors (4 bytes each: offset, segment); the BIOS answers them natively\n";
        jout << "  0x00000400    the data area of the BIOS (the ports of the serial lines, the memory size 640 KB, the video mode, 80 x 25 text)\n";
        jout << "  0x00007C00    the boot sector is loaded here (a CD: the boot image, at the segment of its entry)\n";
        jout << "  0x000B8000    the text screen (80 x 25, a character and a colour for each place); it is shown when the program ends\n";
        jout << "  0x00100000    above 1 MiB: reached after the A20 line is on (protected and long mode)\n";
        jout << "ports: 0x3F8 the serial port, 0x20 / 0xA0 the interrupt controllers, 0x40 the timer, 0x60 / 0x64 the keyboard. The disk is the file that was loaded.\n";
    }
    bool ended(self) { return pc_ended(); }
}

Arm64Program prog_arm64;
X86Program prog_x86;
PcProgram prog_pc;

// the table of the kind that is loaded now
Program^ prog_now() {
    if pc_on { return @prog_pc; }
    if px_on { return @prog_x86; }
    return @prog_arm64;
}
