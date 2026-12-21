// a small disassembler of x86-64 for /step: the instructions that jexcmp, the C compilers and the libc use most. An instruction it does not know
// is shown as "(not disassembled)"; the length is then 1.
i64 dis_at; i64 dis_rex; i64 dis_p66; i64 dis_f2; i64 dis_f3;
i64 dis_mod; i64 dis_reg; i64 dis_rm; String dis_mem; i64 dis_len;

i64 dis_u8() { i64 v = x86_gm[dis_at] & 255; dis_at += 1; return v; }
i64 dis_s8() { i64 v = dis_u8(); if v >= 128 { v -= 256; } return v; }
i64 dis_s32() { i64 v = dis_u8(); v = v | (dis_u8() << 8); v = v | (dis_u8() << 16); v = v | (dis_u8() << 24); if v >= 2147483648 { v -= 4294967296; } return v; }
i64 dis_s16() { i64 v = dis_u8(); v = v | (dis_u8() << 8); if v >= 32768 { v -= 65536; } return v; }
i64 dis_s64() { i64 lo = dis_s32() & 4294967295; i64 hi = dis_s32(); return lo | (hi << 32); }

String dis_num(i64 v) { if v < 0 { return "-0x" + tohex(0 - v); } return "0x" + tohex(v); }

String dis_reg_name(i64 n, i64 sz) {
    String r64 = "rax rcx rdx rbx rsp rbp rsi rdi r8 r9 r10 r11 r12 r13 r14 r15";
    String r32 = "eax ecx edx ebx esp ebp esi edi r8d r9d r10d r11d r12d r13d r14d r15d";
    String r16 = "ax cx dx bx sp bp si di r8w r9w r10w r11w r12w r13w r14w r15w";
    String r8 = "al cl dl bl spl bpl sil dil r8b r9b r10b r11b r12b r13b r14b r15b";
    String r8o = "al cl dl bl ah ch dh bh";
    String list = r64;
    if sz == 4 { list = r32; } else if sz == 2 { list = r16; } else if sz == 1 { list = r8; if dis_rex == 0 && n < 8 { list = r8o; } }
    String[] w = list.split(" ");
    return w[n] + "";
}

String dis_size_word(i64 sz) {
    if sz == 1 { return "byte"; }
    if sz == 2 { return "word"; }
    if sz == 4 { return "dword"; }
    if sz == 16 { return "xmmword"; }
    return "qword";
}

// the ModRM byte (and the SIB, the displacement): dis_reg, dis_rm, dis_mod; dis_mem is the memory operand in text, "" for a register
void dis_modrm() {
    i64 m = dis_u8();
    dis_mod = m >> 6;
    dis_reg = ((m >> 3) & 7) | ((dis_rex & 4) << 1);
    i64 rm = m & 7;
    dis_mem = "";
    if dis_mod == 3 { dis_rm = rm | ((dis_rex & 1) << 3); return; }
    String base = "";
    String index = "";
    i64 scale = 1;
    bool rip = false;
    if rm == 4 {
        i64 sib = dis_u8();
        scale = 1 << (sib >> 6);
        i64 ix = ((sib >> 3) & 7) | ((dis_rex & 2) << 2);
        i64 bs = (sib & 7) | ((dis_rex & 1) << 3);
        if ix != 4 { index = dis_reg_name(ix, 8); }
        if (sib & 7) == 5 && dis_mod == 0 { base = ""; dis_mod = 4; } else { base = dis_reg_name(bs, 8); }
    } else if rm == 5 && dis_mod == 0 { rip = true; }
    else { base = dis_reg_name(rm | ((dis_rex & 1) << 3), 8); }
    i64 disp = 0;
    bool hasd = false;
    if dis_mod == 1 { disp = dis_s8(); hasd = true; }
    else if dis_mod == 2 || dis_mod == 4 || rip { disp = dis_s32(); hasd = true; }
    String t = base;
    if rip { t = "rip"; }
    if index.len > 0 { if t.len > 0 { t = t + "+"; } t = t + index; if scale > 1 { t = t + "*" + stg(scale); } }
    if hasd {
        if disp < 0 { t = t + "-" + dis_num(0 - disp); }
        else if disp > 0 || t.len == 0 { if t.len > 0 { t = t + "+"; } t = t + dis_num(disp); }
    }
    dis_mem = "[" + t + "]";
}

String dis_rmtxt(i64 sz) { if dis_mem.len > 0 { return dis_size_word(sz) + " " + dis_mem; } return dis_reg_name(dis_rm, sz); }
String dis_xmm(i64 n) { return "xmm" + stg(n); }
String dis_xrm() { if dis_mem.len > 0 { return dis_mem; } return dis_xmm(dis_rm); }

String dis_cc(i64 c) {
    String[] w = "o no b ae e ne be a s ns p np l ge le g".split(" ");
    return w[c & 15] + "";
}

String dis_0f(i64 sz) {
    i64 o2 = dis_u8();
    String r = "";
    if o2 == 0x05 { return "syscall"; }
    if o2 == 0x0b { return "ud2"; }
    if o2 == 0xa2 { return "cpuid"; }
    if o2 == 0x1f { dis_modrm(); return "nop " + dis_rmtxt(sz); }
    if o2 >= 0x80 && o2 <= 0x8f { i64 d = dis_s32(); return "j" + dis_cc(o2) + " " + dis_num(dis_at + d); }
    if o2 >= 0x90 && o2 <= 0x9f { dis_modrm(); return "set" + dis_cc(o2) + " " + dis_rmtxt(1); }
    if o2 >= 0x40 && o2 <= 0x4f { dis_modrm(); return "cmov" + dis_cc(o2) + " " + dis_reg_name(dis_reg, sz) + ", " + dis_rmtxt(sz); }
    if o2 == 0xaf { dis_modrm(); return "imul " + dis_reg_name(dis_reg, sz) + ", " + dis_rmtxt(sz); }
    if o2 == 0xb6 || o2 == 0xb7 || o2 == 0xbe || o2 == 0xbf {
        i64 ss = 1;
        if (o2 & 1) == 1 { ss = 2; }
        dis_modrm();
        String nm = "movzx";
        if o2 >= 0xbe { nm = "movsx"; }
        return nm + " " + dis_reg_name(dis_reg, sz) + ", " + dis_rmtxt(ss);
    }
    if o2 == 0x10 || o2 == 0x11 || o2 == 0x28 || o2 == 0x29 {
        dis_modrm();
        String nm = "movups";
        if o2 < 0x20 {
            if dis_f3 == 1 { nm = "movss"; } else if dis_f2 == 1 { nm = "movsd"; } else if dis_p66 == 1 { nm = "movupd"; }
        } else {
            nm = "movaps";
            if dis_p66 == 1 { nm = "movapd"; }
        }
        if (o2 & 1) == 0 { return nm + " " + dis_xmm(dis_reg) + ", " + dis_xrm(); }
        return nm + " " + dis_xrm() + ", " + dis_xmm(dis_reg);
    }
    if o2 == 0x2a { dis_modrm(); String nm = "cvtsi2sd"; if dis_f3 == 1 { nm = "cvtsi2ss"; } return nm + " " + dis_xmm(dis_reg) + ", " + dis_rmtxt(sz); }
    if o2 == 0x2c || o2 == 0x2d {
        dis_modrm();
        String nm = "cvttsd2si";
        if dis_f3 == 1 { nm = "cvttss2si"; }
        if o2 == 0x2d { nm = "cvtsd2si"; }
        return nm + " " + dis_reg_name(dis_reg, sz) + ", " + dis_xrm();
    }
    if o2 == 0x2e || o2 == 0x2f {
        dis_modrm();
        String nm = "ucomiss";
        if o2 == 0x2f { nm = "comiss"; }
        if dis_p66 == 1 { if o2 == 0x2f { nm = "comisd"; } else { nm = "ucomisd"; } }
        return nm + " " + dis_xmm(dis_reg) + ", " + dis_xrm();
    }
    if o2 == 0x51 || o2 == 0x54 || o2 == 0x57 || o2 == 0x58 || o2 == 0x59 || o2 == 0x5c || o2 == 0x5d || o2 == 0x5e || o2 == 0x5f {
        dis_modrm();
        String base = "sqrt";
        if o2 == 0x54 { base = "and"; } else if o2 == 0x57 { base = "xor"; } else if o2 == 0x58 { base = "add"; } else if o2 == 0x59 { base = "mul"; }
        else if o2 == 0x5c { base = "sub"; } else if o2 == 0x5d { base = "min"; } else if o2 == 0x5e { base = "div"; } else if o2 == 0x5f { base = "max"; }
        String sfx = "ps";
        if dis_f3 == 1 { sfx = "ss"; } else if dis_f2 == 1 { sfx = "sd"; } else if dis_p66 == 1 { sfx = "pd"; }
        return base + sfx + " " + dis_xmm(dis_reg) + ", " + dis_xrm();
    }
    if o2 == 0x6e { dis_modrm(); String nm = "movd"; if sz == 8 { nm = "movq"; } return nm + " " + dis_xmm(dis_reg) + ", " + dis_rmtxt(sz); }
    if o2 == 0x7e {
        dis_modrm();
        if dis_f3 == 1 { return "movq " + dis_xmm(dis_reg) + ", " + dis_xrm(); }
        String nm = "movd";
        if sz == 8 { nm = "movq"; }
        return nm + " " + dis_rmtxt(sz) + ", " + dis_xmm(dis_reg);
    }
    if o2 == 0xd6 { dis_modrm(); return "movq " + dis_xrm() + ", " + dis_xmm(dis_reg); }
    if o2 == 0xef { dis_modrm(); return "pxor " + dis_xmm(dis_reg) + ", " + dis_xrm(); }
    return r;
}

// the text of the instruction at `at`; dis_len is its length in bytes
String x86_dis(i64 at) {
    dis_at = at; dis_rex = 0; dis_p66 = 0; dis_f2 = 0; dis_f3 = 0;
    i64 op = dis_u8();
    while op == 0x66 || op == 0xf2 || op == 0xf3 || op == 0x2e || op == 0x3e || op == 0x64 || op == 0x65 {
        if op == 0x66 { dis_p66 = 1; } else if op == 0xf2 { dis_f2 = 1; } else if op == 0xf3 { dis_f3 = 1; }
        op = dis_u8();
    }
    if op >= 0x40 && op <= 0x4f { dis_rex = op; op = dis_u8(); }
    i64 sz = 4;
    if (dis_rex & 8) != 0 { sz = 8; } else if dis_p66 == 1 { sz = 2; }
    String r = "";
    String[] alu = "add or adc sbb and sub xor cmp".split(" ");
    if op < 0x40 && (op & 7) < 4 {
        i64 s = sz;
        if (op & 1) == 0 { s = 1; }
        dis_modrm();
        if (op & 2) == 0 { r = alu[op >> 3] + " " + dis_rmtxt(s) + ", " + dis_reg_name(dis_reg, s); }
        else { r = alu[op >> 3] + " " + dis_reg_name(dis_reg, s) + ", " + dis_rmtxt(s); }
    }
    else if op < 0x40 && (op & 7) == 4 { r = alu[op >> 3] + " al, " + dis_num(dis_s8()); }
    else if op < 0x40 && (op & 7) == 5 { i64 im = dis_s32(); r = alu[op >> 3] + " " + dis_reg_name(0, sz) + ", " + dis_num(im); }
    else if op >= 0x50 && op <= 0x57 { r = "push " + dis_reg_name((op & 7) | ((dis_rex & 1) << 3), 8); }
    else if op >= 0x58 && op <= 0x5f { r = "pop " + dis_reg_name((op & 7) | ((dis_rex & 1) << 3), 8); }
    else if op == 0x63 { dis_modrm(); r = "movsxd " + dis_reg_name(dis_reg, sz) + ", " + dis_rmtxt(4); }
    else if op == 0x68 { r = "push " + dis_num(dis_s32()); }
    else if op == 0x6a { r = "push " + dis_num(dis_s8()); }
    else if op == 0x69 || op == 0x6b {
        dis_modrm();
        i64 im = 0;
        if op == 0x69 { im = dis_s32(); } else { im = dis_s8(); }
        r = "imul " + dis_reg_name(dis_reg, sz) + ", " + dis_rmtxt(sz) + ", " + dis_num(im);
    }
    else if op >= 0x70 && op <= 0x7f { i64 d = dis_s8(); r = "j" + dis_cc(op) + " " + dis_num(dis_at + d); }
    else if op == 0x80 || op == 0x81 || op == 0x83 {
        i64 s = sz;
        if op == 0x80 { s = 1; }
        dis_modrm();
        i64 im = 0;
        if op == 0x81 { im = dis_s32(); } else { im = dis_s8(); }
        r = alu[dis_reg & 7] + " " + dis_rmtxt(s) + ", " + dis_num(im);
    }
    else if op == 0x84 || op == 0x85 { i64 s = sz; if op == 0x84 { s = 1; } dis_modrm(); r = "test " + dis_rmtxt(s) + ", " + dis_reg_name(dis_reg, s); }
    else if op == 0x86 || op == 0x87 { i64 s = sz; if op == 0x86 { s = 1; } dis_modrm(); r = "xchg " + dis_rmtxt(s) + ", " + dis_reg_name(dis_reg, s); }
    else if op >= 0x88 && op <= 0x8b {
        i64 s = sz;
        if (op & 1) == 0 { s = 1; }
        dis_modrm();
        if op < 0x8a { r = "mov " + dis_rmtxt(s) + ", " + dis_reg_name(dis_reg, s); } else { r = "mov " + dis_reg_name(dis_reg, s) + ", " + dis_rmtxt(s); }
    }
    else if op == 0x8d { dis_modrm(); r = "lea " + dis_reg_name(dis_reg, sz) + ", " + dis_mem; }
    else if op == 0x90 { r = "nop"; }
    else if op == 0x98 { if sz == 8 { r = "cdqe"; } else { r = "cwde"; } }
    else if op == 0x99 { if sz == 8 { r = "cqo"; } else { r = "cdq"; } }
    else if op >= 0xb0 && op <= 0xb7 { r = "mov " + dis_reg_name((op & 7) | ((dis_rex & 1) << 3), 1) + ", " + dis_num(dis_s8()); }
    else if op >= 0xb8 && op <= 0xbf {
        i64 rg = (op & 7) | ((dis_rex & 1) << 3);
        if sz == 8 { r = "mov " + dis_reg_name(rg, 8) + ", " + dis_num(dis_s64()); } else { r = "mov " + dis_reg_name(rg, sz) + ", " + dis_num(dis_s32()); }
    }
    else if op == 0xc0 || op == 0xc1 || op == 0xd0 || op == 0xd1 || op == 0xd2 || op == 0xd3 {
        i64 s = sz;
        if (op & 1) == 0 { s = 1; }
        dis_modrm();
        String[] sh = "rol ror rcl rcr shl shr sal sar".split(" ");
        String cnt = "1";
        if op == 0xc0 || op == 0xc1 { cnt = dis_num(dis_u8()); } else if op >= 0xd2 { cnt = "cl"; }
        r = sh[dis_reg & 7] + " " + dis_rmtxt(s) + ", " + cnt;
    }
    else if op == 0xc3 { r = "ret"; }
    else if op == 0xc9 { r = "leave"; }
    else if op == 0xcc { r = "int3"; }
    else if op == 0xc6 || op == 0xc7 {
        i64 s = sz;
        if op == 0xc6 { s = 1; }
        dis_modrm();
        i64 im = 0;
        if op == 0xc6 { im = dis_s8(); } else if sz == 2 { im = dis_s16(); } else { im = dis_s32(); }
        r = "mov " + dis_rmtxt(s) + ", " + dis_num(im);
    }
    else if op == 0xe8 { i64 d = dis_s32(); r = "call " + dis_num(dis_at + d); }
    else if op == 0xe9 { i64 d = dis_s32(); r = "jmp " + dis_num(dis_at + d); }
    else if op == 0xeb { i64 d = dis_s8(); r = "jmp " + dis_num(dis_at + d); }
    else if op == 0xf6 || op == 0xf7 {
        i64 s = sz;
        if op == 0xf6 { s = 1; }
        dis_modrm();
        String[] g = "test test not neg mul imul div idiv".split(" ");
        r = g[dis_reg & 7] + " " + dis_rmtxt(s);
        if (dis_reg & 7) < 2 {
            i64 im = 0;
            if s == 1 { im = dis_s8(); } else { im = dis_s32(); }
            r = r + ", " + dis_num(im);
        }
    }
    else if op == 0xfe || op == 0xff {
        i64 s = sz;
        if op == 0xfe { s = 1; }
        dis_modrm();
        i64 g = dis_reg & 7;
        if g == 0 { r = "inc " + dis_rmtxt(s); }
        else if g == 1 { r = "dec " + dis_rmtxt(s); }
        else if g == 2 { r = "call " + dis_rmtxt(8); }
        else if g == 4 { r = "jmp " + dis_rmtxt(8); }
        else if g == 6 { r = "push " + dis_rmtxt(8); }
    }
    else if op == 0x0f { r = dis_0f(sz); }
    else if op == 0xa4 || op == 0xa5 || op == 0xaa || op == 0xab {
        String nm = "movs";
        if op >= 0xaa { nm = "stos"; }
        String w = "b";
        if (op & 1) == 1 { w = "d"; if sz == 8 { w = "q"; } else if sz == 2 { w = "w"; } }
        String rep = "";
        if dis_f3 == 1 { rep = "rep "; }
        r = rep + nm + w;
    }
    if r.len == 0 { dis_len = 1; return "(not disassembled)"; }
    dis_len = dis_at - at;
    return r;
}
