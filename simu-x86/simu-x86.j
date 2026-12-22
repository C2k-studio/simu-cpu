// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
// distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
#import <math>
// simu: the x86-64 core. It runs a static x86-64 Linux program one instruction at a time: the integer instructions that compilers write, the
// string instructions with rep, SSE and SSE2 (floating point and integer vectors), and the Linux system calls that a program without a library
// needs. It came from the tool jx86 (step E1 to E3 of docs/design/29 and 40) and was moved here so that one tool, simucli, has both CPUs.
// The state is in globals with the prefix x86_ (as the ARM64 core has sm_); the functions at the end, x86_open / x86_go / x86_report, are what
// simucli calls. Not yet: AVX, x87, threads, a dynamic loader, a bare (no operating system) machine.

// ---------- the guest: memory, registers, flags
char^ x86_gm;                       // the guest memory: guest address a is gm[a]
i64 x86_gsize;                      // its size in bytes
i64 x86_r[16];                      // rax rcx rdx rbx rsp rbp rsi rdi r8 .. r15
i64 x86_rip;
i64 x86_sa_h[65]; i64 x86_sa_f[65]; i64 x86_sa_r[65]; i64 x86_sa_m[65];     // sigaction of each signal: handler (0 default, 1 ignore), flags, restorer, mask
i64 x86_sig_blocked; i64 x86_sig_pending;                                  // bit n - 1 is signal n
i64 x86_sig_watch;                                                         // the signals that the program handles: simucli watches them (a `kill` from another process)
i64 x86_fault_sig; i64 x86_fault_addr;                                     // a fault that the program may handle: the signal, the address
i64 x86_glim;                       // the limit that every access is compared with: the size of the memory, or 0 while some page has a mark (then every access takes the slow way, x86_chk)
i64 x86_nullpage;                    // 1 for a user program (Linux, Windows): the first page is never there, a pointer that is null is a fault (SIGSEGV on a real machine); 0 for a PC, where address 0 is the table of the vectors
i64 x86_cf; i64 x86_zf; i64 x86_sf; i64 x86_of; i64 x86_pf; i64 x86_af; i64 x86_df;
i64 x86_fsbase; i64 x86_gsbase;
i64 x86_running;
i64 x86_exit_code;
i64 x86_g_min;                      // the top bit: unsigned comparison = signed comparison of (a xor g_min)
i64 x86_brk_start; i64 x86_brk_cur;
i64 x86_mmap_next;
i64 x86_mmap_base;                  // where the area of mmap starts (a hole that munmap leaves below x86_mmap_next is on the free list)
i64 x86_fr_at[64]; i64 x86_fr_len[64]; i64 x86_fr_n;       // the holes of the mmap area (a munmap in the middle)
i64 x86_rs_at[16]; i64 x86_rs_len[16]; i64 x86_rs_n;       // the places that a MAP_FIXED took above x86_mmap_next: the next mmap goes round them
i64 x86_icount;
i64 x86_ilimit;
i64 x86_want_count;
i64 x86_ops[512];                   // how many times each opcode ran (0..255, and 256 + the second byte of 0F xx)
i64 x86_trace;
bool x86_rooted;
String x86_root;                      // --root DIR: the program sees DIR as "/" ("" : the whole machine). It is not a sandbox: a link can lead out.
char x86_hbuf[8192];
bool x86_pass_env;                   // the variables of this machine go to the program (--no-env: none)
i64 x86_xl[16];                      // the registers xmm0..xmm15: the low and the high 64 bits
i64 x86_xh[16];
#import "simu-host"                     // the Host of the front end (simu-core)
#import "simu-guest"                    // GuestState and Personality: where the core and an OS layer meet (simu-core); the OS layer itself is installed by the front end

// THE OS LAYER (a Personality, simu-guest.j), installed by the front end with x86_set_os; null: only Linux programs run
Personality^ x86_os;
i64 x86_os_on;                       // 1 when the program that runs is run by the layer (read for every instruction: a plain cell, not a call)
i64 x86_os_hook;                     // the address of the page of hooks of the layer
GuestState x86_guest;                // what is lent to the layer: pointers to the cells of this core

void x86_set_os(Personality^ p) { x86_os = p; x86_os_on = 0; }

// the cells that the layer reads and writes (the memory is mapped before this is called)
void x86_guest_fill() {
    x86_guest.mem = x86_gm;
    x86_guest.size = x86_gsize;
    x86_guest.regs = (i64^)@x86_r[0];
    x86_guest.rip = (i64^)@x86_rip;
    x86_guest.fsbase = (i64^)@x86_fsbase;
    x86_guest.running = (i64^)@x86_running;
    x86_guest.exit_code = (i64^)@x86_exit_code;
    x86_guest.brk_start = (i64^)@x86_brk_start;
    x86_guest.brk_cur = (i64^)@x86_brk_cur;
    x86_guest.mmap_next = (i64^)@x86_mmap_next;
}

// true when the installed layer says that the bytes are a program for it
bool x86_os_knows(String data) { return x86_os != null && x86_os^.recognises(data); }

void x86_fault(String msg) {
    if x86_nullpage == 1 && x86_sa_h[11] > 1 && x86_fault_sig == 0 && ((x86_sig_blocked >> 10) & 1) == 0 {      // the program has a SIGSEGV handler: the fault is a signal
        x86_fault_sig = 11;
        x86_running = 0;
        x86_fault_throw();
        return;
    }
    jerr << host_prefix() << msg << " at rip=0x" << tohex(x86_rip) << "\n";
    x86_running = 0;
    x86_exit_code = 139;
}

bool x86_ult(i64 a, i64 b) { return (a xor x86_g_min) < (b xor x86_g_min); }

i64 x86_mask_of(i64 sz) {
    if sz == 8 { return -1; }
    return (1 << (sz * 8)) - 1;
}

i64 x86_sign_of(i64 sz) { return 1 << (sz * 8 - 1); }

i64 x86_shr(i64 x, i64 n) {
    if n <= 0 { return x; }
    if n >= 64 { return 0; }
    return (x >> n) & ((1 << (64 - n)) - 1);
}

// ---------- paging (simucli pc): 4 level (long mode) or 2 level (32 bit); the permissions (R/W, U/S, NX) are checked; a failure sets x86_pf_flag
// and the caller gives up the access (simucli pc then delivers #PF with CR2 and the error code)
i64 x86_rd_phys4(i64 pa) { int^ q = (int^)@x86_gm[pa]; return q[0] & 4294967295; }
i64 x86_pg;                         // 0: addresses are physical, 1: 4 level paging, 2: 32 bit paging
i64 x86_cr3; i64 x86_cr2; i64 x86_pf_flag; i64 x86_pf_err;
i64 x86_cpl;                        // the privilege level of the code (0 or 3)
i64 x86_wp; i64 x86_nxe; i64 x86_pse;   // CR0.WP, EFER.NXE, CR4.PSE
i64 x86_tlbv[256]; i64 x86_tlbp[256]; i64 x86_tlbf[256];   // the flags: 1 writable, 2 user, 4 no-execute
void x86_tlb_flush() { for i in 0..256 { x86_tlbv[i] = 0; } }
i64 x86_pf(i64 a, i64 kind, i64 present) {
    if x86_pf_flag == 1 { return -1; }                              // the first fault of an instruction is the one that counts
    x86_pf_flag = 1; x86_cr2 = a;
    if x86_trace == 1 { jerr << "page fault: address " << tohex(a) << " kind " << tohex(kind) << " present " << tohex(present) << " cpl " << tohex(x86_cpl) << "\n"; }
    i64 e = present;
    if kind == 1 { e = e | 2; }
    if x86_cpl == 3 { e = e | 4; }
    if kind == 2 { e = e | 16; }
    x86_pf_err = e;
    return -1;
}
// kind: 0 read, 1 write, 2 instruction fetch
i64 x86_xlate(i64 a, i64 kind) {
    if x86_pg == 2 { a = a & 0xffffffff; }
    i64 vpn = (a >> 12) & 0xfffffffff;
    i64 slot = vpn & 255;
    i64 phys = 0; i64 fl = 0;
    if x86_tlbv[slot] == vpn + 1 { phys = x86_tlbp[slot] | (a & 4095); fl = x86_tlbf[slot]; }
    else {
        i64 w = 1; i64 u = 1; i64 nx = 0;
        i64 span = 4096; i64 base = 0;
        if x86_pg == 2 {
            i64 pa = (x86_cr3 & 0xfffff000) + ((a >> 22) & 1023) * 4;
            if pa < 0 || pa + 4 > x86_gsize { return x86_pf(a, kind, 0); }
            i64 pde = x86_rd_phys4(pa);
            if (pde & 1) == 0 { return x86_pf(a, kind, 0); }
            w = (pde >> 1) & 1; u = (pde >> 2) & 1;
            if (pde & 128) != 0 && x86_pse == 1 { span = 1 << 22; base = pde & 0xffc00000; }
            else {
                i64 qa = (pde & 0xfffff000) + ((a >> 12) & 1023) * 4;
                if qa < 0 || qa + 4 > x86_gsize { return x86_pf(a, kind, 0); }
                i64 pte = x86_rd_phys4(qa);
                if (pte & 1) == 0 { return x86_pf(a, kind, 0); }
                w = w & ((pte >> 1) & 1); u = u & ((pte >> 2) & 1);
                base = pte & 0xfffff000;
            }
        } else {
            i64 e = x86_cr3 & 0x000ffffffffff000;
            i64 lvl = 3;
            bool done = false;
            while !done {
                i64 pa = e + ((a >> (12 + 9 * lvl)) & 511) * 8;
                if pa < 0 || pa + 8 > x86_gsize { return x86_pf(a, kind, 0); }
                i64^ pp = (i64^)@x86_gm[pa];
                i64 ent = pp[0];
                if (ent & 1) == 0 { return x86_pf(a, kind, 0); }
                w = w & ((ent >> 1) & 1); u = u & ((ent >> 2) & 1);
                if ent < 0 { nx = 1; }
                if lvl == 0 { base = ent & 0x000ffffffffff000; done = true; }
                else if lvl <= 2 && (ent & 128) != 0 { span = 1 << (12 + 9 * lvl); base = ent & 0x000fffffffffffff & ~(span - 1); done = true; }
                else { e = ent & 0x000ffffffffff000; lvl -= 1; }
            }
        }
        phys = base + (a & (span - 1));
        fl = w | (u << 1) | (nx << 2);
        x86_tlbv[slot] = vpn + 1; x86_tlbp[slot] = phys & ~4095; x86_tlbf[slot] = fl;
    }
    if x86_cpl == 3 {
        if (fl & 2) == 0 { return x86_pf(a, kind, 1); }
        if kind == 1 && (fl & 1) == 0 { return x86_pf(a, kind, 1); }
    } else if kind == 1 && (fl & 1) == 0 && x86_wp == 1 { return x86_pf(a, kind, 1); }
    if kind == 2 && (fl & 4) != 0 && x86_nxe == 1 { return x86_pf(a, kind, 1); }
    return phys;
}

// ---------- memory
i64 x86_rd8(i64 a) {
    if x86_pg != 0 { a = x86_xlate(a, 0); if x86_pf_flag == 1 { return 0; } }
    if a < 0 || a >= x86_glim || (a < 4096 && x86_nullpage == 1) { return x86_rd8_slow(a); }
    return x86_gm[a] & 255;
}

void x86_wr8(i64 a, i64 v) {
    if x86_pg != 0 { a = x86_xlate(a, 1); if x86_pf_flag == 1 { return; } }
    if a < 0 || a >= x86_glim || (a < 4096 && x86_nullpage == 1) { x86_wr8_slow(a, v); return; }
    x86_gm[a] = (char)(v & 255);
}

i64 x86_rd(i64 a, i64 sz) {
    if x86_pg != 0 {
        if (a & 4095) + sz > 4096 { i64 v = 0; i64 i = sz - 1; while i >= 0 { v = (v << 8) | x86_rd8(a + i); i -= 1; } return v; }
        a = x86_xlate(a, 0); if x86_pf_flag == 1 { return 0; }
    }
    if a < 0 || a + sz > x86_glim || (a < 4096 && x86_nullpage == 1) { return x86_rd_slow(a, sz); }
    if sz == 8 { i64^ p = (i64^)@x86_gm[a]; return p[0]; }                          // the host is little endian like x86: one load (speed 2026-12-20)
    if sz == 4 { int^ q = (int^)@x86_gm[a]; return q[0] & 4294967295; }
    i64 v = 0;
    i64 i = sz - 1;
    while i >= 0 { v = (v << 8) | (x86_gm[a + i] & 255); i -= 1; }
    return v;
}

void x86_wr(i64 a, i64 sz, i64 v) {
    if x86_pg != 0 {
        if (a & 4095) + sz > 4096 { for i in 0..sz { x86_wr8(a + i, v & 255); v = v >> 8; } return; }
        a = x86_xlate(a, 1); if x86_pf_flag == 1 { return; }
    }
    if a < 0 || a + sz > x86_glim || (a < 4096 && x86_nullpage == 1) { x86_wr_slow(a, sz, v); return; }
    if sz == 8 { i64^ p = (i64^)@x86_gm[a]; p[0] = v; return; }
    if sz == 4 { int^ q = (int^)@x86_gm[a]; q[0] = (int)(v & 4294967295); return; }
    for i in 0..sz { x86_gm[a + i] = (char)(v & 255); v = v >> 8; }
}

// ---------- registers by size
i64 x86_getr(i64 n, i64 sz, i64 x86_rex) {
    if sz == 8 { return x86_r[n]; }
    if sz == 4 { return x86_r[n] & 0xffffffff; }
    if sz == 2 { return x86_r[n] & 0xffff; }
    if x86_rex == 0 && n >= 4 && n < 8 { return (x86_r[n - 4] >> 8) & 255; }
    return x86_r[n] & 255;
}

void x86_setr(i64 n, i64 sz, i64 v, i64 x86_rex) {
    if sz == 8 { x86_r[n] = v; return; }
    if sz == 4 { x86_r[n] = v & 0xffffffff; return; }
    if sz == 2 { x86_r[n] = (x86_r[n] & ~0xffff) | (v & 0xffff); return; }
    if x86_rex == 0 && n >= 4 && n < 8 { x86_r[n - 4] = (x86_r[n - 4] & ~0xff00) | ((v & 255) << 8); return; }
    x86_r[n] = (x86_r[n] & ~0xff) | (v & 255);
}

// the value v of size sz, as a signed number
i64 x86_sx(i64 v, i64 sz) {
    if sz == 8 { return v; }
    i64 s = x86_sign_of(sz);
    v = v & x86_mask_of(sz);
    if (v & s) != 0 { return v - (s << 1); }
    return v;
}

// ---------- flags
i64 x86_parity(i64 v) {
    i64 b = v & 255;
    i64 c = 0;
    while b != 0 { c += b & 1; b = b >> 1; }
    if (c & 1) == 0 { return 1; }
    return 0;
}

void x86_flags_zsp(i64 res, i64 sz) {
    i64 m = x86_mask_of(sz);
    i64 v = res & m;
    x86_zf = 0; if v == 0 { x86_zf = 1; }
    x86_sf = 0; if (v & x86_sign_of(sz)) != 0 { x86_sf = 1; }
    x86_pf = x86_parity(v);
}

// the ALU: 0 add 1 or 2 adc 3 sbb 4 and 5 sub 6 xor 7 cmp; returns the result (cmp: the difference)
i64 x86_alu(i64 op, i64 a, i64 b, i64 sz) {
    i64 m = x86_mask_of(sz);
    i64 s = x86_sign_of(sz);
    a = a & m;
    b = b & m;
    i64 res = 0;
    if op == 0 || op == 2 {
        i64 c = 0;
        if op == 2 { c = x86_cf; }
        res = (a + b + c) & m;
        x86_cf = 0;
        if sz == 8 { if x86_ult(res, a) || (c == 1 && res == a) { x86_cf = 1; } }
        else { if (a + b + c) > m { x86_cf = 1; } }
        x86_of = 0; if (((a xor res) & (b xor res) & s) != 0) { x86_of = 1; }
        x86_af = 0; if (((a xor b xor res) & 16) != 0) { x86_af = 1; }
    } else if op == 5 || op == 7 || op == 3 {
        i64 c = 0;
        if op == 3 { c = x86_cf; }
        res = (a - b - c) & m;
        x86_cf = 0;
        if sz == 8 { if x86_ult(a, b) || (c == 1 && a == b) { x86_cf = 1; } }
        else { if a < b + c { x86_cf = 1; } }
        x86_of = 0; if (((a xor b) & (a xor res) & s) != 0) { x86_of = 1; }
        x86_af = 0; if (((a xor b xor res) & 16) != 0) { x86_af = 1; }
    } else {
        if op == 1 { res = a | b; }
        if op == 4 { res = a & b; }
        if op == 6 { res = a xor b; }
        x86_cf = 0; x86_of = 0; x86_af = 0;
    }
    x86_flags_zsp(res, sz);
    return res;
}

bool x86_cond(i64 cc) {
    i64 v = 0;
    i64 c = cc >> 1;
    if c == 0 { v = x86_of; }
    else if c == 1 { v = x86_cf; }
    else if c == 2 { v = x86_zf; }
    else if c == 3 { v = x86_cf | x86_zf; }
    else if c == 4 { v = x86_sf; }
    else if c == 5 { v = x86_pf; }
    else if c == 6 { if x86_sf != x86_of { v = 1; } }
    else { if x86_zf == 1 || x86_sf != x86_of { v = 1; } }
    if (cc & 1) == 1 { return v == 0; }
    return v == 1;
}

// ---------- decoding
i64 x86_pc;                         // the byte being read
i64 x86_pfx66; i64 x86_pfxf2; i64 x86_pfxf3; i64 x86_seg;
i64 x86_rex; i64 x86_rexw; i64 x86_rexr; i64 x86_rexx; i64 x86_rexb;
i64 x86_mdmod; i64 x86_mdreg; i64 x86_mdrm; i64 x86_ea; i64 x86_ismem;

i64 x86_fetch8() {
    i64 a = x86_pc;
    if x86_pg != 0 {
        x86_pc = a + 1;
        i64 pa = x86_xlate(a, 2);
        if x86_pf_flag == 1 { return 0; }
        if pa < 0 || pa >= x86_gsize { x86_fault("read outside the memory (" + tohex(pa) + ")"); return 0; }
        return x86_gm[pa] & 255;
    }
    if a < 0 || a >= x86_gsize { x86_fault_addr = a; x86_fault("read outside the memory (" + tohex(a) + ")"); return 0; }
    x86_pc = a + 1;
    return x86_gm[a] & 255;
}
i64 x86_fetch16() { i64 v = x86_rd(x86_pc, 2); x86_pc += 2; return v; }
i64 x86_fetch32() { i64 v = x86_rd(x86_pc, 4); x86_pc += 4; return v; }
i64 x86_fetch64() { i64 v = x86_rd(x86_pc, 8); x86_pc += 8; return v; }
i64 x86_fetch_imm(i64 sz) {
    if sz == 1 { return x86_sx(x86_fetch8(), 1); }
    if sz == 2 { return x86_sx(x86_fetch16(), 2); }
    return x86_sx(x86_fetch32(), 4);                                  // 4 and 8: a 32 bit immediate, sign extended
}

// reads the ModRM byte (and SIB, displacement); immsz is the number of bytes of immediate that follow (the base of a rip relative address)
void x86_modrm(i64 immsz) {
    i64 b = x86_fetch8();
    x86_mdmod = b >> 6;
    x86_mdreg = ((b >> 3) & 7) | (x86_rexr << 3);
    x86_mdrm = b & 7;
    x86_ismem = 1;
    if x86_mdmod == 3 { x86_ismem = 0; x86_mdrm = x86_mdrm | (x86_rexb << 3); return; }
    i64 base = 0;
    if x86_mdrm == 4 {
        i64 sib = x86_fetch8();
        i64 scale = sib >> 6;
        i64 idx = ((sib >> 3) & 7) | (x86_rexx << 3);
        i64 bs = sib & 7;
        i64 addr = 0;
        if idx != 4 { addr = x86_r[idx] << scale; }
        if bs == 5 && x86_mdmod == 0 { addr += x86_sx(x86_fetch32(), 4); }
        else { addr += x86_r[bs | (x86_rexb << 3)]; }
        base = addr;
    } else if x86_mdrm == 5 && x86_mdmod == 0 {
        i64 d = x86_sx(x86_fetch32(), 4);
        base = x86_pc + immsz + d;                               // rip relative: the address after the instruction
    } else {
        base = x86_r[x86_mdrm | (x86_rexb << 3)];
    }
    if x86_mdmod == 1 { base += x86_sx(x86_fetch8(), 1); }
    if x86_mdmod == 2 { base += x86_sx(x86_fetch32(), 4); }
    if x86_seg == 1 { base += x86_fsbase; } else if x86_seg == 2 { base += x86_gsbase; }
    x86_ea = base;
}

i64 x86_rm_read(i64 sz) {
    if x86_ismem == 0 { return x86_getr(x86_mdrm, sz, x86_rex); }
    return x86_rd(x86_ea, sz);
}

void x86_rm_write(i64 sz, i64 v) {
    if x86_ismem == 0 { x86_setr(x86_mdrm, sz, v, x86_rex); return; }
    x86_wr(x86_ea, sz, v);
}

void x86_push(i64 v) { i64 sp = x86_r[4] - 8; x86_wr(sp, 8, v); x86_r[4] = sp; }                 // the store first: a fault (the signal) leaves rsp as it was
i64 x86_pop() { i64 v = x86_rd(x86_r[4], 8); x86_r[4] += 8; return v; }

// ---------- 128 bit helpers
i64 x86_mulhi_u(i64 a, i64 b) {
    i64 a0 = a & 0xffffffff; i64 a1 = x86_shr(a, 32);
    i64 b0 = b & 0xffffffff; i64 b1 = x86_shr(b, 32);
    i64 p00 = a0 * b0; i64 p01 = a0 * b1; i64 p10 = a1 * b0; i64 p11 = a1 * b1;
    i64 mid = x86_shr(p00, 32) + (p01 & 0xffffffff) + (p10 & 0xffffffff);
    return p11 + x86_shr(p01, 32) + x86_shr(p10, 32) + x86_shr(mid, 32);
}

i64 x86_mulhi_s(i64 a, i64 b) {
    i64 h = x86_mulhi_u(a, b);
    if a < 0 { h -= b; }
    if b < 0 { h -= a; }
    return h;
}

i64 x86_q128; i64 x86_rem128;
// the unsigned division of hi:lo by d (hi < d); the quotient in q128, the remainder in rem128
void x86_udiv128(i64 hi, i64 lo, i64 d) {
    if hi == 0 && lo >= 0 && d > 0 { x86_q128 = lo / d; x86_rem128 = lo % d; return; }
    i64 rem = hi;
    i64 q = 0;
    for i in 0..64 {
        i64 top = x86_shr(rem, 63);
        rem = (rem << 1) | x86_shr(lo, 63);
        lo = lo << 1;
        q = q << 1;
        if top == 1 || !x86_ult(rem, d) { rem = rem - d; q = q | 1; }
    }
    x86_q128 = q;
    x86_rem128 = rem;
}

// ---------- the system calls (Linux x86_64)
i64 x86_guest_string_len(i64 a) { i64 n = 0; while x86_rd8(a + n) != 0 && x86_running == 1 { n += 1; } return n; }

// the path of the guest (at p) as the path of this machine. With a root, an absolute path is taken below it; ".." never goes above "/".
i64 x86_hpath(i64 p) {
    i64 own = (i64)(x86_gm + p);
    if !x86_rooted { return own; }
    if x86_gm[p] != '/' { return own; }
    i64 n = x86_root.len;
    if n > 4000 { return own; }
    for i = 0 < n; i++ { x86_hbuf[i] = x86_root[i]; }
    i64 base = n;
    i64 i = p;
    while i < x86_gsize && x86_gm[i] != 0 && n < 8000 {
        while x86_gm[i] == '/' { i += 1; }
        if x86_gm[i] == 0 { break; }
        i64 len = 0;
        while i + len < x86_gsize && x86_gm[i + len] != 0 && x86_gm[i + len] != '/' { len += 1; }
        bool one = len == 1 && x86_gm[i] == '.';
        bool two = len == 2 && x86_gm[i] == '.' && x86_gm[i + 1] == '.';
        if two {
            while n > base && x86_hbuf[n - 1] != '/' { n -= 1; }
            if n > base { n -= 1; }
        } else if !one {
            if n + len + 2 >= 8000 { break; }
            x86_hbuf[n] = '/'; n += 1;
            for k = 0 < len; k++ { x86_hbuf[n] = x86_gm[i + k]; n += 1; }
        }
        i += len;
    }
    if n == base { x86_hbuf[n] = '/'; n += 1; }
    x86_hbuf[n] = 0;
    return (i64)@x86_hbuf;
}

// execve(path, argv): another program takes this place, in fresh memory
i64 x86_exec(i64 pathp, i64 argv) {
    if pathp <= 0 || pathp >= x86_gsize || argv <= 0 || argv + 8 > x86_gsize { return -14; }
    String[] args = arr(8);
    while args.len < 256 && argv + 8 * args.len + 8 <= x86_gsize {
        i64 p = x86_rd(argv + 8 * args.len, 8);
        if p <= 0 || p >= x86_gsize { break; }
        String one = "";
        i64 n = 0;
        while p + n < x86_gsize && x86_gm[p + n] != 0 && n < 4096 { one = one + x86_gm[p + n]; n += 1; }
        args.push(one + "");
    }
    String path = "";
    char^ h = (char^)x86_hpath(pathp);
    i64 k = 0;
    while h[k] != 0 && k < 4096 { path = path + h[k]; k += 1; }
    // look before the old program is thrown away
    i64 fd = Sys::open(path.c(), 0, 0);
    if fd < 0 { return -2; }
    char head[20];
    i64 got = Sys::read(fd, @head, 20);
    Sys::close(fd);
    bool is_x86 = got >= 20 && head[0] == 127 && head[1] == 'E' && head[4] == 2 && head[16] == 2 && head[18] == 0x3e;
    if !is_x86 {                                                // a program of THIS machine (a tool of the system, a script): the real execve, with the arguments and the variables of the program
        i64^ hostargv = (i64^)Mem::alloc(8 * (args.len + 1));
        for i = 0 < args.len; i++ { hostargv[i] = (i64)args[i].c(); }
        hostargv[args.len] = 0;
        i64 ne = 0;
        while Sys::arg(Sys::argc() + 1 + ne) != null && ne < 400 { ne += 1; }
        i64^ hostenv = (i64^)Mem::alloc(8 * (ne + 1));
        for i = 0 < ne; i++ { hostenv[i] = (i64)Sys::arg(Sys::argc() + 1 + i); }
        hostenv[ne] = 0;
        i64 er = Sys::execve(path.c(), (void^)hostargv, (void^)hostenv);
        return er;                                              // it came back: the error
    }
    if args.len == 0 { args.push(path + ""); }
    Sys::munmap((void^)x86_gm, x86_gsize);
    x86_gm = (char^)Sys::mmap(x86_gsize);
    if x86_gm == null { Sys::exit(127); }
    for i = 0 < 16; i++ { x86_r[i] = 0; }
    if x86_load_elf(path + "", args, 0) == 0 { Sys::exit(127); }
    x86_pc = x86_rip;                                  // the instruction that called us commits x86_pc
    return 0;
}

// ---------------------------------------------------------------------------------------------------------------------------------------- THREADS
// A thread of a Linux program (clone with CLONE_THREAD, futex, exit of one thread) runs on this one core: ONE thread runs at a time, the others wait their turn. The core changes
// thread when the one that runs waits (a futex, a sleep, a yield, its end) and every 16384 instructions (a spin lock must let the thread that holds the lock go on).
// The order is fixed (round robin), so a run gives the same answer every time. A thread is a slot of these tables; a program that never calls clone does not touch them.
i64 xt_n;                    // the threads that are alive (0: none was made: the program is one thread)
i64 xt_cur;                  // the slot of the thread that runs
i64 xt_regs[1024];           // 64 slots x 16 registers
i64 xt_xl[1024];
i64 xt_xh[1024];
i64 xt_rip[64];              // where the thread goes on
i64 xt_fs[64];
i64 xt_fl[448];              // the flags: cf zf sf of pf af df
i64 xt_state[64];            // 0 free, 1 ready, 2 waits on a futex, 3 sleeps, 4 ended
i64 xt_addr[64];             // the futex word that it waits on
i64 xt_until[64];            // the time (ms) when a sleep or a futex time out ends; 0: none
i64 xt_clear[64];            // the address that is cleared (and woken) when the thread ends (CLONE_CHILD_CLEARTID)
i64 xt_tid[64];
i64 xt_next_tid;
i64 xt_switched;             // 1 when a system call changed the thread: the registers are those of the new thread and the result of the call is already in them

void x86_thr_save(i64 i, i64 rip) {
    for k in 0..16 { xt_regs[i * 16 + k] = x86_r[k]; xt_xl[i * 16 + k] = x86_xl[k]; xt_xh[i * 16 + k] = x86_xh[k]; }
    xt_rip[i] = rip; xt_fs[i] = x86_fsbase;
    xt_fl[i * 7] = x86_cf; xt_fl[i * 7 + 1] = x86_zf; xt_fl[i * 7 + 2] = x86_sf; xt_fl[i * 7 + 3] = x86_of; xt_fl[i * 7 + 4] = x86_pf; xt_fl[i * 7 + 5] = x86_af; xt_fl[i * 7 + 6] = x86_df;
}

void x86_thr_load(i64 i) {
    for k in 0..16 { x86_r[k] = xt_regs[i * 16 + k]; x86_xl[k] = xt_xl[i * 16 + k]; x86_xh[k] = xt_xh[i * 16 + k]; }
    x86_rip = xt_rip[i]; x86_pc = xt_rip[i]; x86_fsbase = xt_fs[i];
    x86_cf = xt_fl[i * 7]; x86_zf = xt_fl[i * 7 + 1]; x86_sf = xt_fl[i * 7 + 2]; x86_of = xt_fl[i * 7 + 3]; x86_pf = xt_fl[i * 7 + 4]; x86_af = xt_fl[i * 7 + 5]; x86_df = xt_fl[i * 7 + 6];
    xt_cur = i;
}

// the next thread that can run (round robin after the one that runs); a sleeper or a futex wait whose time is over becomes ready; -1: every thread waits
i64 x86_thr_pick() {
    while true {
        i64 now = Time::now_ms();
        i64 first = 0 - 1;
        i64 soonest = 0;
        for d in 1..65 {
            i64 i = (xt_cur + d) % 64;
            i64 st = xt_state[i];
            if st == 2 || st == 3 {
                if xt_until[i] > 0 && xt_until[i] <= now {
                    xt_regs[i * 16] = 0;
                    if st == 2 { xt_regs[i * 16] = 0 - 110; }                           // the time out of a futex: ETIMEDOUT
                    xt_state[i] = 1; xt_until[i] = 0; st = 1;
                }
            }
            if st == 1 && first < 0 { first = i; }
            if (st == 2 || st == 3) && xt_until[i] > 0 && (soonest == 0 || xt_until[i] < soonest) { soonest = xt_until[i]; }
        }
        if first >= 0 { return first; }
        if soonest == 0 { return 0 - 1; }                                              // all wait and nothing will wake them
        Time::sleep_ms(soonest - now + 1);
    }
    return 0 - 1;
}

void x86_thr_deadlock() {
    jerr << host_prefix() << "every thread waits (a deadlock): the program is stopped\n";
    x86_running = 0;
    x86_exit_code = 134;
}

// the thread that runs stops here (it waits, sleeps, yields): its result `ret` is kept for when it goes on, and the next thread is put in the registers
void x86_thr_switch_out(i64 ret) {
    i64 me = xt_cur;
    x86_r[0] = ret; x86_r[1] = x86_pc; x86_r[11] = (x86_cf) | (x86_pf << 2) | (x86_af << 4) | (x86_zf << 6) | (x86_sf << 7) | 0x202;
    x86_thr_save(me, x86_pc);
    i64 nx = x86_thr_pick();
    if nx < 0 { x86_thr_deadlock(); return; }
    if nx != me { x86_thr_load(nx); xt_switched = 1; return; }
    x86_thr_load(me);                                                                 // nobody else can run: this thread goes on with the result
    xt_switched = 1;
}

// a change of thread between two instructions (the time of this thread is over)
void x86_thr_tick() {
    if (x86_icount & 16383) != 0 { return; }
    i64 me = xt_cur;
    i64 nx = x86_thr_pick();
    if nx < 0 || nx == me { return; }
    x86_thr_save(me, x86_rip);
    x86_thr_load(nx);
}

// clone with CLONE_THREAD: a new thread with the registers of this one, rax = 0 and the stack that was given; its number is the result for the caller
i64 x86_thr_clone(i64 flags, i64 stack, i64 ptid, i64 ctid, i64 tls) {
    if xt_n == 0 {                                                                    // the first clone: the program that ran so far is the thread 0
        for k in 0..64 { xt_state[k] = 0; }
        xt_state[0] = 1; xt_n = 1; xt_cur = 0; xt_tid[0] = Sys::getpid(); xt_next_tid = xt_tid[0] + 1; xt_clear[0] = 0;
    }
    i64 slot = 0 - 1;
    for k in 1..64 { if slot < 0 && (xt_state[k] == 0 || xt_state[k] == 4) { slot = k; } }
    if slot < 0 { return -11; }                                                       // EAGAIN: no room for another thread
    for k in 0..16 { xt_regs[slot * 16 + k] = x86_r[k]; xt_xl[slot * 16 + k] = x86_xl[k]; xt_xh[slot * 16 + k] = x86_xh[k]; }
    xt_regs[slot * 16] = 0;
    if stack != 0 { xt_regs[slot * 16 + 4] = stack; }
    xt_regs[slot * 16 + 1] = x86_pc;
    xt_rip[slot] = x86_pc; xt_fs[slot] = x86_fsbase;
    if (flags & 0x80000) != 0 { xt_fs[slot] = tls; }                                  // CLONE_SETTLS
    xt_fl[slot * 7] = x86_cf; xt_fl[slot * 7 + 1] = x86_zf; xt_fl[slot * 7 + 2] = x86_sf; xt_fl[slot * 7 + 3] = x86_of; xt_fl[slot * 7 + 4] = x86_pf; xt_fl[slot * 7 + 5] = x86_af; xt_fl[slot * 7 + 6] = x86_df;
    xt_state[slot] = 1; xt_until[slot] = 0; xt_addr[slot] = 0; xt_clear[slot] = 0;
    i64 tid = xt_next_tid; xt_next_tid += 1;
    xt_tid[slot] = tid;
    if (flags & 0x100000) != 0 && ptid > 0 && ptid + 4 <= x86_gsize { x86_wr(ptid, 4, tid); }            // CLONE_PARENT_SETTID
    if (flags & 0x1000000) != 0 && ctid > 0 && ctid + 4 <= x86_gsize { x86_wr(ctid, 4, tid); }          // CLONE_CHILD_SETTID
    if (flags & 0x200000) != 0 { xt_clear[slot] = ctid; }                                                // CLONE_CHILD_CLEARTID
    xt_n += 1;
    return tid;
}

// wake up to n waiters of the futex word at addr; the number woken
i64 x86_thr_wake(i64 addr, i64 n) {
    i64 woken = 0;
    for k in 0..64 {
        if woken < n && xt_state[k] == 2 && xt_addr[k] == addr { xt_state[k] = 1; xt_until[k] = 0; xt_regs[k * 16] = 0; woken += 1; }
    }
    return woken;
}

// the thread that runs ends (exit, not exit_group): its id word is cleared and woken, and another thread goes on
void x86_thr_exit() {
    i64 me = xt_cur;
    xt_state[me] = 4; xt_n -= 1;
    if xt_clear[me] > 0 && xt_clear[me] + 4 <= x86_gsize { x86_wr(xt_clear[me], 4, 0); x86_thr_wake(xt_clear[me], 1000); }
    i64 nx = x86_thr_pick();
    if nx < 0 { x86_thr_deadlock(); return; }
    x86_thr_load(nx);
    xt_switched = 1;
}

// the system call futex(addr, op, value, time out)
i64 x86_thr_futex(i64 addr, i64 op, i64 val, i64 timeout) {
    i64 o = op & 127;
    if o == 1 || o == 10 { return x86_thr_wake(addr, val); }                          // wake, wake with a mask
    if o != 0 && o != 9 { return 0; }                                                 // requeue and the others: nothing to do on one core
    if addr <= 0 || addr + 4 > x86_gsize { return -14; }
    if (x86_rd(addr, 4) & 0xffffffff) != (val & 0xffffffff) { return -11; }           // the word changed already: EAGAIN
    if xt_n <= 1 { return 0; }                                                        // no other thread can wake it: a spurious wake up lets the program look again
    xt_state[xt_cur] = 2; xt_addr[xt_cur] = addr; xt_until[xt_cur] = 0;
    if timeout > 0 && timeout + 16 <= x86_gsize { xt_until[xt_cur] = Time::now_ms() + x86_rd(timeout, 8) * 1000 + x86_rd(timeout + 8, 8) / 1000000 + 1; }
    x86_thr_switch_out(0);
    return 0;
}

// ---- signals of a Linux program (the layout of the x86-64 kernel: struct rt_sigframe = return address, ucontext (304 bytes), siginfo (128 bytes))
// the registers in the order of struct sigcontext: r8 .. r15, rdi, rsi, rbp, rbx, rdx, rax, rcx, rsp, rip, eflags (index in x86_r[]: 8..15, 7, 6, 5, 3, 2, 0, 1, 4)
i64 x86_sigreg(i64 k) {
    if k < 8 { return 8 + k; }
    if k == 8 { return 7; } if k == 9 { return 6; } if k == 10 { return 5; } if k == 11 { return 3; }
    if k == 12 { return 2; } if k == 13 { return 0; } if k == 14 { return 1; }
    return 4;
}
i64 x86_flags_word() { return (x86_cf) | (x86_pf << 2) | (x86_af << 4) | (x86_zf << 6) | (x86_sf << 7) | (x86_df << 10) | (x86_of << 11) | 0x202; }
void x86_flags_set(i64 f) { x86_cf = f & 1; x86_pf = (f >> 2) & 1; x86_af = (f >> 4) & 1; x86_zf = (f >> 6) & 1; x86_sf = (f >> 7) & 1; x86_df = (f >> 10) & 1; x86_of = (f >> 11) & 1; }

// the program is told about a signal now (x86_rip is where it goes on after the handler). A signal with no handler: ignored or the end of the program
void x86_deliver(i64 sig, i64 code, i64 addr) {
    i64 h = x86_sa_h[sig];
    if h == 1 { return; }
    if h == 0 {
        if sig == 17 || sig == 18 || sig == 23 || sig == 28 || sig == 19 || sig == 20 || sig == 21 || sig == 22 { return; }     // CHLD CONT URG WINCH and the stops: nothing happens
        if sig == 11 { x86_fault_addr = addr; jerr << host_prefix() << "read outside the memory (" << tohex(addr) << ") at rip=0x" << tohex(x86_rip) << "\n"; }
        x86_running = 0;
        x86_exit_code = 128 + sig;
        return;
    }
    i64 fl = x86_sa_f[sig];
    i64 f = (((x86_r[4] - 128 - 448) >> 4) << 4) - 8;                 // the frame: its address + 8 is a multiple of 16 when the handler starts, as the ABI wants
    i64 uc = f + 8;
    i64 si = uc + 304;
    for k in 0..56 { x86_wr(f + k * 8, 8, 0); }                       // 448 bytes
    for k in 0..16 { x86_wr(uc + 40 + k * 8, 8, x86_r[x86_sigreg(k)]); }
    x86_wr(uc + 40 + 16 * 8, 8, x86_rip);
    x86_wr(uc + 40 + 17 * 8, 8, x86_flags_word());
    x86_wr(uc + 40 + 22 * 8, 8, addr);                                // cr2: the address of the fault
    x86_wr(uc + 296, 8, x86_sig_blocked);                             // uc_sigmask
    if (fl & 4) != 0 { x86_wr(si, 4, sig); x86_wr(si + 8, 4, code); x86_wr(si + 16, 8, addr); }      // siginfo only for SA_SIGINFO, as the kernel does
    i64 tramp = f + 440;                                              // mov eax, 15 ; syscall : the return of a handler that has no SA_RESTORER
    x86_wr(tramp, 4, 0x0f); x86_wr(tramp + 3, 1, 0); x86_wr(tramp, 1, 0xb8); x86_wr(tramp + 1, 4, 15); x86_wr(tramp + 5, 1, 0x0f); x86_wr(tramp + 6, 1, 0x05);
    i64 ret = tramp;
    if (fl & 0x04000000) != 0 { ret = x86_sa_r[sig]; }
    x86_wr(f, 8, ret);
    x86_sig_blocked = x86_sig_blocked | x86_sa_m[sig];
    if (fl & 0x40000000) == 0 { x86_sig_blocked = x86_sig_blocked | (1 << (sig - 1)); }
    if (fl & 0x80000000) != 0 { x86_sa_h[sig] = 0; }
    x86_r[4] = f; x86_r[7] = sig; x86_r[0] = 0;
    if (fl & 4) != 0 { x86_r[6] = si; x86_r[2] = uc; }
    x86_rip = h;
}

// deliver the pending signals that are not blocked (one at a time: the handler blocks its own signal)
void x86_sig_dispatch() {
    while x86_running == 1 {
        i64 ready = x86_sig_pending & (0 - 1 - x86_sig_blocked);
        if ready == 0 { return; }
        i64 sig = 1;
        while ((ready >> (sig - 1)) & 1) == 0 { sig += 1; }
        x86_sig_pending = x86_sig_pending & (0 - 1 - (1 << (sig - 1)));
        x86_deliver(sig, 0, 0);
        if x86_sa_h[sig] > 1 { return; }
    }
}

// a signal that came from another process (kill): simucli watched it for the program
void x86_sig_poll() {
    if x86_sig_watch == 0 { return; }
    for sig in 1..65 {
        if ((x86_sig_watch >> (sig - 1)) & 1) == 1 && std_sig_seen[sig] == 1 { std_sig_seen[sig] = 0; x86_sig_pending = x86_sig_pending | (1 << (sig - 1)); }
    }
}

// rt_sigaction
i64 x86_sys_sigaction(i64 sig, i64 act, i64 old, i64 size) {
    if sig <= 0 || sig > 64 || sig == 9 || sig == 19 || size != 8 { return -22; }
    if old != 0 {
        if old < 0 || old + 32 > x86_gsize { return -14; }
        x86_wr(old, 8, x86_sa_h[sig]); x86_wr(old + 8, 8, x86_sa_f[sig]); x86_wr(old + 16, 8, x86_sa_r[sig]); x86_wr(old + 24, 8, x86_sa_m[sig]);
    }
    if act != 0 {
        if act < 0 || act + 32 > x86_gsize { return -14; }
        x86_sa_h[sig] = x86_rd(act, 8); x86_sa_f[sig] = x86_rd(act + 8, 8); x86_sa_r[sig] = x86_rd(act + 16, 8); x86_sa_m[sig] = x86_rd(act + 24, 8);
        i64 bit = 1 << (sig - 1);
               // go to the loop that saves the registers (x86_go)
        if x86_sa_h[sig] > 1 { x86_sig_watch = x86_sig_watch | bit; Signal::watch(sig); }
        else { x86_sig_watch = x86_sig_watch & (0 - 1 - bit); if x86_sa_h[sig] == 1 { Signal::ignore(sig); } else { Signal::restore(sig); } }
    }
    return 0;
}

// rt_sigprocmask: how 0 block, 1 unblock, 2 set
i64 x86_sys_sigprocmask(i64 how, i64 set, i64 old, i64 size) {
    if size != 8 { return -22; }
    if old != 0 {
        if old < 0 || old + 8 > x86_gsize { return -14; }
        x86_wr(old, 8, x86_sig_blocked);
    }
    if set != 0 {
        if set < 0 || set + 8 > x86_gsize { return -14; }
        i64 m = x86_rd(set, 8) & (0 - 1 - 256 - 65536);               // SIGKILL (bit 8) and SIGSTOP (bit 18) cannot be blocked
        if how == 0 { x86_sig_blocked = x86_sig_blocked | m; }
        else if how == 1 { x86_sig_blocked = x86_sig_blocked & (0 - 1 - m); }
        else if how == 2 { x86_sig_blocked = m; }
        else { return -22; }
    }
    return 0;
}

// rt_sigreturn: the registers come back from the frame (rsp points after the return address)
i64 x86_sys_sigreturn() {
    i64 uc = x86_r[4];
    for k in 0..16 { x86_r[x86_sigreg(k)] = x86_rd(uc + 40 + k * 8, 8); }
    x86_pc = x86_rd(uc + 40 + 16 * 8, 8);
    x86_flags_set(x86_rd(uc + 40 + 17 * 8, 8));
    x86_sig_blocked = x86_rd(uc + 296, 8) & (0 - 1 - 256 - 65536);
    xt_switched = 1;                                                  // the registers are all set: the caller does not write the result
    return 0;
}

// kill / tkill / tgkill of this process (or of a pid that is ours): the signal is pending at once; another process gets a real signal
i64 x86_sys_kill(i64 pid, i64 sig) {
    if sig < 0 || sig > 64 { return -22; }
    if pid == Sys::getpid() || pid == 0 {
        if sig == 0 { return 0; }
        x86_sig_pending = x86_sig_pending | (1 << (sig - 1));
        return 0;
    }
    return Sys::kill(pid, sig);
}

// ---- mmap and munmap of the guest: an anonymous place is always zero. Freed places go back: a place at the top lowers x86_mmap_next, another one is a hole for the next mmap.
void x86_zero_range(i64 at, i64 len) {
    if len <= 0 { return; }
    if (at & 4095) == 0 && (len & 4095) == 0 && len >= 65536 { Sys::call(233, (i64)(x86_gm + at), len, 4, 0, 0, 0); return; }     // madvise(MADV_DONTNEED): the host gives the pages back, they read as zero
    for i in 0..len { x86_gm[at + i] = 0; }
}
i64 x86_sys_mmap(i64 addr, i64 length, i64 flags) {
    i64 len = (length + 4095) & ~4095;
    if len <= 0 || (flags & 32) == 0 { return -19; }                // a file is not mapped (anonymous only)
    if (flags & 16) != 0 {                                          // MAP_FIXED: the place that the program asks for
        if (addr & 4095) != 0 || addr < 4096 || addr + len > x86_gsize - 0x1000000 { return -12; }
        if addr >= x86_mmap_next && x86_rs_n < 16 { x86_rs_at[x86_rs_n] = addr; x86_rs_len[x86_rs_n] = len; x86_rs_n += 1; }
        x86_zero_range(addr, len);
        return addr;
    }
    for k in 0..x86_fr_n {                                          // a hole that is big enough (the first one)
        if x86_fr_len[k] >= len {
            i64 at = x86_fr_at[k];
            x86_fr_at[k] += len; x86_fr_len[k] -= len;
            if x86_fr_len[k] == 0 { x86_fr_n -= 1; x86_fr_at[k] = x86_fr_at[x86_fr_n]; x86_fr_len[k] = x86_fr_len[x86_fr_n]; }
            x86_zero_range(at, len);
            return at;
        }
    }
    i64 at = x86_mmap_next;
    for r in 0..x86_rs_n { if at < x86_rs_at[r] + x86_rs_len[r] && at + len > x86_rs_at[r] { at = x86_rs_at[r] + x86_rs_len[r]; } }     // not over a MAP_FIXED place
    if at + len > x86_gsize - 0x1000000 { return -12; }
    x86_mmap_next = at + len;
    return at;
}
i64 x86_sys_munmap(i64 addr, i64 length) {
    i64 len = (length + 4095) & ~4095;
    if (addr & 4095) != 0 || len <= 0 { return -22; }
    if addr < x86_mmap_base || addr + len > x86_mmap_next { return 0; }      // not ours (brk, a fixed place above the top): nothing to give back
    x86_zero_range(addr, len);
    x86_prot_release(addr, len);
    if addr + len == x86_mmap_next {                                 // the top: lower it, then take back the holes that now touch it
        x86_mmap_next = addr;
        i64 again = 1;
        while again == 1 {
            again = 0;
            for k in 0..x86_fr_n {
                if x86_fr_at[k] + x86_fr_len[k] == x86_mmap_next {
                    x86_mmap_next = x86_fr_at[k];
                    x86_fr_n -= 1; x86_fr_at[k] = x86_fr_at[x86_fr_n]; x86_fr_len[k] = x86_fr_len[x86_fr_n];
                    again = 1;
                    break;
                }
            }
        }
        return 0;
    }
    for k in 0..x86_fr_n {                                           // a hole next to a hole: one hole
        if x86_fr_at[k] + x86_fr_len[k] == addr { x86_fr_len[k] += len; return 0; }
        if addr + len == x86_fr_at[k] { x86_fr_at[k] = addr; x86_fr_len[k] += len; return 0; }
    }
    if x86_fr_n < 64 { x86_fr_at[x86_fr_n] = addr; x86_fr_len[x86_fr_n] = len; x86_fr_n += 1; }       // (a 65th hole is lost: the room stays used)
    return 0;
}

i64 x86_do_syscall() {
    if x86_tsys_on() { return x86_syscall_traced(); }
    return x86_do_syscall_real();
}
i64 x86_do_syscall_real() {
    i64 nr = x86_r[0];
    i64 a1 = x86_r[7]; i64 a2 = x86_r[6]; i64 a3 = x86_r[2]; i64 a4 = x86_r[10];
    if nr == 24 { if xt_n > 1 { x86_thr_switch_out(0); } return 0; }                              // sched_yield: the next thread; with one thread nothing else runs
    if nr == 186 { if xt_n > 0 { return xt_tid[xt_cur]; } return Sys::getpid(); }                  // gettid
    if nr == 82 || nr == 264 {                                // rename, renameat
        i64 op1 = a1; i64 np1 = a2; i64 od = 0 - 100; i64 nd = 0 - 100;
        if nr == 264 { od = a1; op1 = a2; nd = a3; np1 = a4; }
        if op1 <= 0 || op1 >= x86_gsize || np1 <= 0 || np1 >= x86_gsize { return -14; }
        i64 hp1 = x86_hpath(op1);
        String keep = "";
        keep.append((char^)hp1);                              // the host path of the first name is kept: x86_hpath uses one buffer
        i64 hp2 = x86_hpath(np1);
        return Sys::call(SYS_RENAME, od, (i64)keep.c(), nd, hp2, 0, 0);
    }
    if nr == 83 || nr == 258 {                                // mkdir, mkdirat
        i64 pp = a1; i64 md = a2; i64 dfd = 0 - 100;
        if nr == 258 { pp = a2; md = a3; dfd = a1; }
        if pp <= 0 || pp >= x86_gsize { return -14; }
        return Sys::call(SYS_MKDIR, dfd, x86_hpath(pp), md, 0, 0, 0);
    }
    if nr == 84 || nr == 87 {                                 // rmdir, unlink
        if a1 <= 0 || a1 >= x86_gsize { return -14; }
        i64 fl = 0;
        if nr == 84 { fl = 512; }                             // AT_REMOVEDIR
        return Sys::call(SYS_UNLINK, 0 - 100, x86_hpath(a1), fl, 0, 0, 0);
    }
    if nr == 263 {                                            // unlinkat: the file of the host (upgrade 2026-12-20)
        if a2 <= 0 || a2 >= x86_gsize { return -14; }
        return Sys::call(SYS_UNLINK, a1, x86_hpath(a2), a3, 0, 0, 0);
    }
    if nr == 1 {                                              // write
        if a2 < 0 || a2 + a3 > x86_gsize { return -14; }
        if a3 <= 0 { return 0; }
        return Sys::write(a1, (void^)(x86_gm + a2), a3);
    }
    if nr == 0 {                                              // read
        if a2 < 0 || a2 + a3 > x86_gsize { return -14; }
        return Sys::read(a1, (void^)(x86_gm + a2), a3);
    }
    if nr == 20 {                                             // writev
        i64 total = 0;
        for i in 0..a3 {
            i64 base = x86_rd(a2 + i * 16, 8);
            i64 len = x86_rd(a2 + i * 16 + 8, 8);
            if len > 0 {
                i64 w = Sys::write(a1, (void^)(x86_gm + base), len);
                if w < 0 { return w; }
                total += w;
            }
        }
        return total;
    }
    if nr == 60 && xt_n > 1 { x86_thr_exit(); return 0; }                                          // one thread ends, the others go on
    if nr == 60 || nr == 231 { x86_running = 0; x86_exit_code = a1 & 255; return 0; }
    if nr == 12 {                                             // brk
        if a1 == 0 { return x86_brk_cur; }
        if a1 >= x86_brk_start && a1 < x86_mmap_next - 4096 { x86_brk_cur = a1; }
        return x86_brk_cur;
    }
    if nr == 9 {                                              // mmap: anonymous only
        i64 got = x86_sys_mmap(a1, a2, a4);
        if got > 0 { x86_prot_set(got, (a2 + 4095) & ~4095, x86_prot_mark(a3)); }
        return got;
    }
    if nr == 11 { return x86_sys_munmap(a1, a2); }            // munmap: the place is given back
    if nr == 10 {                                             // mprotect(addr, length, rights)
        if (a1 & 4095) != 0 || a2 < 0 || a1 < 4096 || a1 + a2 > x86_gsize { return -22; }
        if a2 == 0 { return 0; }
        x86_prot_set(a1, (a2 + 4095) & ~4095, x86_prot_mark(a3));
        return 0;
    }
    if nr == 28 { return 0; }                                 // madvise: nothing to do
    if nr == 158 {                                            // arch_prctl
        if a1 == 0x1002 { x86_fsbase = a2; return 0; }
        if a1 == 0x1003 { x86_wr(a2, 8, x86_fsbase); return 0; }
        return -22;
    }
    if nr == 228 {                                            // clock_gettime
        i64 ms = Time::now_ms();
        x86_wr(a2, 8, ms / 1000);
        x86_wr(a2 + 8, 8, (ms % 1000) * 1000000);
        return 0;
    }
    if nr == 39 || nr == 186 { return Sys::getpid(); }         // getpid, gettid
    // processes: a child of the program is a child of simucli itself (the system copies the memory of both)
    if nr == 56 || nr == 57 || nr == 58 {                      // clone, fork, vfork
        if nr == 56 && (a1 & 0x10000) != 0 { return x86_thr_clone(a1, a2, a3, a4, x86_r[8]); }     // a thread of this program
        i64 child = Sys::fork();
        if child == 0 && nr == 56 && a2 != 0 { x86_r[4] = a2; }
        return child;
    }
    if nr == 59 { return x86_exec(a1, a2); }                   // execve (the variables stay the ones of simucli)
    if nr == 61 {                                              // wait4
        i64 st = 0;
        i64 r = 0;
        if (a3 & 1) != 0 { r = Sys::try_wait(a1, @st); } else { r = Sys::wait(a1, @st); }          // WNOHANG: 0 when the child is still running
        if r > 0 && a2 > 0 && a2 + 4 <= x86_gsize { x86_wr(a2, 4, st & 0xffffffff); }
        return r;
    }
    // who the program is: root of its own folder; prctl has nothing to set
    if nr == 102 || nr == 104 || nr == 105 || nr == 106 || nr == 107 || nr == 108 || nr == 157 { return 0; }
    if nr == 110 { return 1; }                                 // getppid
    if nr == 40 { return -38; }                                // sendfile: the program reads and writes instead
    if nr == 201 {                                             // time
        i64 t = Time::now_ms() / 1000;
        if a1 > 0 && a1 + 8 <= x86_gsize { x86_wr(a1, 8, t); }
        return t;
    }
    if nr == 200 { return x86_sys_kill(Sys::getpid(), a2); }     // tkill: a thread of this program
    if nr == 234 { return x86_sys_kill(Sys::getpid(), a3); }     // tgkill
    if nr == 7 || nr == 271 {                                  // poll(fds, n, ms), ppoll(fds, n, timespec): the descriptors are those of the host, so the host asks (a read does not hang after a "ready")
        if a2 < 0 || a2 > 1024 || (a2 > 0 && (a1 <= 0 || a1 + 8 * a2 > x86_gsize)) { return -14; }
        i64 ts[2];
        void^ tp = null;
        if nr == 7 {
            if a3 >= 0 { ts[0] = a3 / 1000; ts[1] = (a3 % 1000) * 1000000; tp = (void^)@ts; }          // a negative time waits for ever
        } else if a3 > 0 && a3 + 16 <= x86_gsize {
            ts[0] = x86_rd(a3, 8); ts[1] = x86_rd(a3 + 8, 8); tp = (void^)@ts;
        }
        return Sys::ppoll((void^)(x86_gm + a1), a2, tp);
    }
    if nr == 22 || nr == 293 {                                 // pipe, pipe2
        if a1 <= 0 || a1 + 8 > x86_gsize { return -14; }
        return Sys::pipe((void^)(x86_gm + a1));
    }
    if nr == 33 || nr == 292 { return Sys::dup2(a1, a2); }     // dup2, dup3
    if nr == 63 {                                             // uname
        x86_wr8(a1, 0);
        String s = "Linux";
        for i in 0..s.len { x86_wr8(a1 + i, s[i]); }
        x86_wr8(a1 + s.len, 0);
        String m = "x86_64";
        for i in 0..m.len { x86_wr8(a1 + 4 * 65 + i, m[i]); }
        x86_wr8(a1 + 4 * 65 + m.len, 0);
        return 0;
    }
    if nr == 16 {                                             // ioctl: the requests about a terminal (and a pty) are the ones of this machine: the layout of their data is the same on x86-64 and on ARM64
        bool tty_req = a2 == 0x5401 || a2 == 0x5402 || a2 == 0x5403 || a2 == 0x5404 || a2 == 0x540f || a2 == 0x5410 || a2 == 0x5413 || a2 == 0x5414 || a2 == 0x541b || a2 == 0x80045430 || a2 == 0x40045431;
        if tty_req && a3 > 0 && a3 + 64 <= x86_gsize { return Sys::ioctl(a1, a2, (void^)(x86_gm + a3)); }
        return -25;                                           // any other request: not a terminal
    }
    if nr == 218 || nr == 273 || nr == 334 || nr == 302 { return -38; }
    if nr == 202 { if xt_n > 0 { return x86_thr_futex(a1, a2, a3, a4); } return 0; }          // futex: with threads a real wait; one thread: nothing to wait for
    if nr == 318 {                                            // getrandom
        for i in 0..a2 { x86_wr8(a1 + i, (i * 37 + 11) & 255); }
        return a2;
    }
    if nr == 2 || nr == 257 {                                 // open, openat: the file of this machine (the descriptor is the same number inside)
        i64 pathp = a2; i64 fl = a3; i64 mode = a4;
        if nr == 2 { pathp = a1; fl = a2; mode = a3; }
        if pathp <= 0 || pathp >= x86_gsize { return -14; }
        // the flags of x86_64 that differ from arm64: O_DIRECTORY, O_NOFOLLOW, O_DIRECT, O_LARGEFILE
        i64 nf = fl & ~(0x10000 | 0x20000 | 0x4000 | 0x8000);
        if (fl & 0x10000) != 0 { nf = nf | 0x4000; }
        if (fl & 0x20000) != 0 { nf = nf | 0x8000; }
        if STAT_MODE_AT != 24 { fl = nf; }                          // on an x86-64 machine the flags are already right

        i64 dirfd = FD_HERE;
        if nr == 257 && a1 != FD_HERE { dirfd = a1; }
        return Sys::call(SYS_OPEN, dirfd, x86_hpath(pathp), fl, mode, 0, 0);
    }
    if nr == 3 { if a1 <= 2 { return 0; } return Sys::close(a1); }          // close (the three standard ones stay open)
    if nr == 8 { return Sys::call(SYS_LSEEK, a1, a2, a3, 0, 0, 0); }                                  // lseek
    if nr == 17 { if a2 <= 0 || a2 + a3 > x86_gsize { return -14; } return Sys::read_at(a1, (x86_gm + a2), a3, a4); }   // pread64
    if nr == 18 { if a2 <= 0 || a2 + a3 > x86_gsize { return -14; } return Sys::write_at(a1, (x86_gm + a2), a3, a4); }   // pwrite64
    if nr == 265 || nr == 266 {                                                                  // linkat(olddirfd, old, newdirfd, new, flags), symlinkat(target, newdirfd, linkpath)
        i64 first = a2; i64 second = a4;
        if nr == 266 { first = a1; second = a3; }
        if first <= 0 || first >= x86_gsize || second <= 0 || second >= x86_gsize { return -14; }
        String keep2 = "";
        i64 hp3 = x86_hpath(first);
        keep2.append((char^)hp3);                                  // the first host path is kept: x86_hpath uses one buffer
        i64 hp4 = x86_hpath(second);
        if nr == 265 { return Sys::link(keep2.c(), (char^)hp4); }
        return Sys::symlink(keep2.c(), (char^)hp4);
    }
    if nr == 137 {                                                                               // statfs(path, buffer): the free space (the layout of the buffer is the same on both machines)
        if a1 <= 0 || a1 >= x86_gsize || a2 <= 0 || a2 + 120 > x86_gsize { return -14; }
        return Sys::disk_info((char^)x86_hpath(a1), (void^)(x86_gm + a2));
    }
    if nr == 217 {                                                                               // getdents64 (the number 61 of ARM64)
        if a2 <= 0 || a3 < 0 || a2 + a3 > x86_gsize { return -14; }
        return Sys::getdents(a1, (x86_gm + a2), a3);
    }
    if nr == 13 { return x86_sys_sigaction(a1, a2, a3, a4); }       // rt_sigaction
    if nr == 14 { return x86_sys_sigprocmask(a1, a2, a3, a4); }     // rt_sigprocmask
    if nr == 15 { return x86_sys_sigreturn(); }                     // rt_sigreturn
    if nr == 62 { return x86_sys_kill(a1, a2); }                    // kill
    if nr == 21 || nr == 269 {                                   // access, faccessat: can the file be seen
        i64 pp = a2; i64 dfd = -100;
        if nr == 21 { pp = a1; } else if a1 != FD_HERE { dfd = a1; }
        if pp <= 0 || pp >= x86_gsize { return -14; }
        char st[160];
        i64 r = Sys::call(SYS_STAT, dfd, x86_hpath(pp), (i64)@st, 0, 0, 0);
        if r < 0 { return r; }
        return 0;
    }
    if nr == 32 || (nr == 72 && (a2 == 0 || a2 == 1030)) {       // dup, fcntl F_DUPFD: the first free descriptor from a3 on
        i64 n = 0;
        if nr == 72 { n = a3; }
        char st[160];
        if Sys::fstat(a1, @st) < 0 { return -9; }
        while n < 1024 && Sys::fstat(n, @st) >= 0 { n += 1; }
        return Sys::dup2(a1, n);
    }
    if nr == 72 { return 0; }                                                                    // fcntl: nothing to change
    if nr == 79 {                                                                                // getcwd
        if a1 <= 0 || a1 + a2 > x86_gsize { return -14; }
        i64 gr = Sys::call(SYS_GETCWD, (i64)(x86_gm + a1), a2, 0, 0, 0, 0);
        if gr < 0 { return gr; }
        if x86_rooted {                                            // the program is shown its own name of the folder
            i64 k = 0;
            while k < x86_root.len && x86_gm[a1 + k] == x86_root[k] { k += 1; }
            if k == x86_root.len {
                i64 o = 0;
                while x86_gm[a1 + k] != 0 { x86_gm[a1 + o] = x86_gm[a1 + k]; o += 1; k += 1; }
                if o == 0 { x86_gm[a1] = '/'; o = 1; }
                x86_gm[a1 + o] = 0;
            }
        }
        return a1;
    }
    if nr == 267 {                                                                               // readlinkat
        if a2 <= 0 || a3 <= 0 || a3 + 1 > x86_gsize || a2 >= x86_gsize { return -14; }
        return Sys::readlink((char^)x86_hpath(a2), (x86_gm + a3), a4);
    }
    if nr == 5 || nr == 262 {                                                                    // fstat, newfstatat: the host fills its own layout, the guest gets its layout
        char hst[160];
        for k in 0..160 { hst[k] = 0; }
        i64 r2 = 0;
        i64 outp = a2;
        if nr == 5 { r2 = Sys::fstat(a1, @hst); }
        else {
            outp = a3;
            if a2 <= 0 || a2 >= x86_gsize { return -14; }
            i64 dfd = -100; if a1 != FD_HERE { dfd = a1; }
            r2 = Sys::call(SYS_STAT, dfd, x86_hpath(a2), (i64)@hst, a4, 0, 0);
        }
        if r2 < 0 { return r2; }
        if outp <= 0 || outp + 144 > x86_gsize { return -14; }
        // arm64 layout: dev 0 ino 8 mode 16 nlink 20 uid 24 gid 28 rdev 32 size 48 blksize 56 blocks 64 atime 72 mtime 88 ctime 104
        // x86_64 layout: dev 0 ino 8 nlink 16 mode 24 uid 28 gid 32 rdev 40 size 48 blksize 56 blocks 64 atime 72 mtime 88 ctime 104
        for k in 0..144 { x86_gm[outp + k] = 0; }
        if STAT_MODE_AT == 24 { for k = 0 < 144; k++ { x86_gm[outp + k] = hst[k]; } return 0; }
        for k in 0..16 { x86_gm[outp + k] = hst[k]; }                                                  // dev, ino
        for k in 0..4 { x86_gm[outp + 24 + k] = hst[16 + k]; }                                         // mode
        for k in 0..4 { x86_gm[outp + 16 + k] = hst[20 + k]; }                                         // nlink
        for k in 0..8 { x86_gm[outp + 28 + k] = hst[24 + k]; }                                         // uid, gid
        for k in 0..8 { x86_gm[outp + 40 + k] = hst[32 + k]; }                                         // rdev
        for k in 0..16 { x86_gm[outp + 48 + k] = hst[48 + k]; }                                        // size, blksize (8 + 8)
        for k in 0..56 { x86_gm[outp + 64 + k] = hst[64 + k]; }                                        // blocks and the three times
        return 0;
    }
    if nr == 96 {                                                                                // gettimeofday
        i64 ms2 = Time::now_ms();
        if a1 > 0 && a1 + 16 <= x86_gsize { x86_wr(a1, 8, ms2 / 1000); x86_wr(a1 + 8, 8, (ms2 % 1000) * 1000); }
        return 0;
    }
    if nr == 35 || nr == 230 {                                                                   // nanosleep, clock_nanosleep: sleep (the request is at a1 or a3)
        i64 rq = a1; if nr == 230 { rq = a3; }
        if rq > 0 && rq + 16 <= x86_gsize {
            i64 sec = x86_rd(rq, 8); i64 ns = x86_rd(rq + 8, 8);
            i64 ms = sec * 1000 + ns / 1000000;
            if xt_n > 1 && ms > 0 { xt_state[xt_cur] = 3; xt_until[xt_cur] = Time::now_ms() + ms; x86_thr_switch_out(0); return 0; }    // with threads: the others run meanwhile
            Time::sleep_ms(ms);
        }
        return 0;
    }
    if nr == 131 || nr == 100132 { return 0; }                                                  // sigaltstack: there are no signals here, nothing to do
    // ---- the network: the sockets of this machine (the descriptor is the same number inside); the addresses and the lengths are in the memory of the guest, which is the memory of the
    // host (the layout of a sockaddr_in and of a socklen_t is the same on x86-64 and on ARM64), so a pointer is handed on as it is
    i64 a5 = x86_r[8]; i64 a6 = x86_r[9];
    if nr == 41 {                                                                               // socket(domain, type, protocol): IPv4 stream and datagram
        i64 kind = a2 & 15;
        if a1 == 2 && kind == 1 { return Sys::socket_tcp(); }
        if a1 == 2 && kind == 2 { return Sys::socket_udp(); }
        if a1 == 1 && kind == 1 { return Sys::socket_local(); }                                 // AF_UNIX stream
        return -97;                                                                             // EAFNOSUPPORT: no other kind here (yet)
    }
    if nr == 53 {                                                                               // socketpair(domain, type, protocol, fds)
        if a4 <= 0 || a4 + 8 > x86_gsize { return -14; }
        return Sys::socketpair((void^)(x86_gm + a4));
    }
    if nr == 49 || nr == 42 {                                                                   // bind, connect (fd, address, length)
        if a2 <= 0 || a3 < 1 || a2 + a3 > x86_gsize { return -14; }
        if nr == 49 { return Sys::bind(a1, (void^)(x86_gm + a2), a3); }
        return Sys::connect(a1, (void^)(x86_gm + a2), a3);
    }
    if nr == 50 { return Sys::listen(a1, a2); }                                                 // listen
    if nr == 43 || nr == 288 { return Sys::accept(a1); }                                        // accept, accept4 (the address of the other side is not written)
    if nr == 48 { return Sys::shutdown(a1, a2); }                                               // shutdown
    if nr == 44 {                                                                               // sendto(fd, buffer, length, flags, address, address length)
        if a3 > 0 && (a2 <= 0 || a2 + a3 > x86_gsize) { return -14; }
        void^ to = null;
        if a5 > 0 && a5 + a6 <= x86_gsize { to = (void^)(x86_gm + a5); }
        return Sys::sendto(a1, (void^)(x86_gm + a2), a3, a4, to, a6);
    }
    if nr == 45 {                                                                               // recvfrom(fd, buffer, length, flags, address, address length)
        if a3 < 0 || a2 <= 0 || a2 + a3 > x86_gsize { return -14; }
        void^ from = null;
        void^ flen = null;
        if a5 > 0 && a6 > 0 && a5 + 16 <= x86_gsize && a6 + 4 <= x86_gsize { from = (void^)(x86_gm + a5); flen = (void^)(x86_gm + a6); }
        return Sys::recvfrom(a1, (void^)(x86_gm + a2), a3, a4, from, flen);
    }
    if nr == 51 || nr == 52 {                                                                   // getsockname, getpeername(fd, address, length pointer)
        if a2 <= 0 || a3 <= 0 || a2 + 16 > x86_gsize || a3 + 4 > x86_gsize { return -14; }
        if nr == 51 { return Sys::getsockname(a1, (void^)(x86_gm + a2), (i64^)(x86_gm + a3)); }
        return -107;                                                                            // ENOTCONN: the address of the other side is not kept
    }
    if nr == 54 {                                                                               // setsockopt(fd, level, name, value, length)
        if a4 <= 0 || a4 + a5 > x86_gsize { return -14; }
        return Sys::setsockopt(a1, a2, a3, (void^)(x86_gm + a4), a5);
    }
    if nr == 55 {                                                                               // getsockopt(fd, level, name, value, length pointer)
        if a4 <= 0 || a5 <= 0 || a4 + 4 > x86_gsize || a5 + 4 > x86_gsize { return -14; }
        return Sys::getsockopt(a1, a2, a3, (void^)(x86_gm + a4), (void^)(x86_gm + a5));
    }
    if nr == 271 {                                                                              // ppoll(fds, count, time out, signals, size): like poll, every descriptor is ready
        if a1 <= 0 || a2 < 0 || a2 > 64 || a1 + 8 * a2 > x86_gsize { return -14; }
        for i = 0 < a2; i++ { x86_wr(a1 + 8 * i + 6, 2, x86_rd(a1 + 8 * i + 4, 2) & 5); }
        return a2;
    }
    // ---- the machine itself
    if nr == 204 {                                                                              // sched_getaffinity(pid, size, mask): one processor
        if a3 <= 0 || a2 < 8 || a3 + a2 > x86_gsize { return -22; }
        for i = 0 < a2; i++ { x86_wr8(a3 + i, 0); }
        x86_wr8(a3, 1);
        return 8;
    }
    if nr == 309 {                                                                              // getcpu(cpu, node, cache): processor 0, node 0
        if a1 > 0 && a1 + 4 <= x86_gsize { x86_wr(a1, 4, 0); }
        if a2 > 0 && a2 + 4 <= x86_gsize { x86_wr(a2, 4, 0); }
        return 0;
    }
    if nr == 112 { return Sys::getpid(); }                                                      // setsid: the program is its own session leader
    if nr == 80 {                                                                               // chdir(path)
        if a1 <= 0 || a1 >= x86_gsize { return -14; }
        i64 hc = x86_hpath(a1);
        return Sys::chdir((char^)hc);
    }
    jerr << host_prefix() << "the system call " << nr << " is not implemented (the program goes on with an error from it)\n";
    return -38;
}

// ---------- one instruction
i64 x86_rip_start;

void x86_unknown(i64 op, i64 op2) {
    String bytes = "";
    for i in 0..8 { bytes = bytes + padl(tohex(x86_rd8(x86_rip_start + i)), 2) + " "; }
    jerr << host_prefix() << "unknown instruction " << tohex(op) << " " << tohex(op2) << "  [" << bytes << "] at rip=0x" << tohex(x86_rip_start) << "\n";
    x86_running = 0;
    x86_exit_code = 132;
}

i64 x86_shift_op(i64 kind, i64 v, i64 cnt, i64 sz) {
    i64 m = x86_mask_of(sz);
    i64 bits = sz * 8;
    i64 s = x86_sign_of(sz);
    if sz == 8 { cnt = cnt & 63; } else { cnt = cnt & 31; }
    if cnt == 0 { return v & m; }
    i64 res = 0;
    v = v & m;
    if kind == 4 || kind == 6 {                                // shl
        if cnt > bits { x86_cf = 0; } else { x86_cf = x86_shr(v, bits - cnt) & 1; }
        res = (v << cnt) & m;
        x86_of = 0; if cnt == 1 { if ((res & s) != 0) != (x86_cf == 1) { x86_of = 1; } }
        x86_flags_zsp(res, sz);
    } else if kind == 5 {                                      // shr
        x86_cf = x86_shr(v, cnt - 1) & 1;
        res = x86_shr(v, cnt) & m;
        x86_of = 0; if cnt == 1 { if (v & s) != 0 { x86_of = 1; } }
        x86_flags_zsp(res, sz);
    } else if kind == 7 {                                      // sar
        i64 sv = x86_sx(v, sz);
        x86_cf = (sv >> (cnt - 1)) & 1;
        res = (sv >> cnt) & m;
        x86_of = 0;
        x86_flags_zsp(res, sz);
    } else if kind == 0 {                                      // rol
        i64 c = cnt % bits;
        res = ((v << c) | x86_shr(v, bits - c)) & m;
        if c == 0 { res = v; }
        x86_cf = res & 1;
        x86_of = 0; if cnt == 1 { if (((res & s) != 0) != (x86_cf == 1)) { x86_of = 1; } }
    } else if kind == 1 {                                      // ror
        i64 c = cnt % bits;
        res = (x86_shr(v, c) | (v << (bits - c))) & m;
        if c == 0 { res = v; }
        x86_cf = 0; if (res & s) != 0 { x86_cf = 1; }
        x86_of = 0; if cnt == 1 { if (((res & s) != 0) != ((res & x86_shr(s, 1)) != 0)) { x86_of = 1; } }
    } else {                                                   // rcl (2), rcr (3): the carry flag is part of the number (bits + 1 bits)
        i64 n = cnt;
        if bits < 32 { n = cnt % (bits + 1); }
        i64 c = x86_cf & 1;
        res = v;
        for step in 0..n {
            if kind == 2 { i64 top = (res >> (bits - 1)) & 1; res = ((res << 1) | c) & m; c = top; }
            else { i64 low = res & 1; res = (x86_shr(res, 1) | (c << (bits - 1))) & m; c = low; }
        }
        x86_cf = c;
        x86_of = 0;
        if cnt == 1 {
            if kind == 2 { if (((res & s) != 0) != (x86_cf == 1)) { x86_of = 1; } }
            else { if (((res & s) != 0) != ((res & x86_shr(s, 1)) != 0)) { x86_of = 1; } }
        }
    }
    return res;
}

void x86_do_string(i64 op, i64 sz) {
    i64 size = 1;
    if (op & 1) == 1 { size = sz; }
    i64 x86_step = size;
    if x86_df == 1 { x86_step = 0 - size; }
    i64 rep = 0;
    if x86_pfxf3 == 1 || x86_pfxf2 == 1 { rep = 1; }
    i64 kind = op & 0xfe;                                      // a4 movs, a6 cmps, aa stos, ac lods, ae scas
    while true {
        if rep == 1 && x86_r[1] == 0 { break; }
        if kind == 0xa4 { x86_wr(x86_r[7], size, x86_rd(x86_r[6], size)); x86_r[6] += x86_step; x86_r[7] += x86_step; }
        else if kind == 0xaa { x86_wr(x86_r[7], size, x86_r[0]); x86_r[7] += x86_step; }
        else if kind == 0xac { i64 v = x86_rd(x86_r[6], size); x86_setr(0, size, v, 1); x86_r[6] += x86_step; }
        else if kind == 0xa6 { x86_alu(7, x86_rd(x86_r[6], size), x86_rd(x86_r[7], size), size); x86_r[6] += x86_step; x86_r[7] += x86_step; }
        else { x86_alu(7, x86_getr(0, size, 1), x86_rd(x86_r[7], size), size); x86_r[7] += x86_step; }
        if rep == 0 || x86_running == 0 { break; }
        x86_r[1] -= 1;
        if kind == 0xa6 || kind == 0xae {
            if x86_pfxf3 == 1 && x86_zf == 0 { break; }
            if x86_pfxf2 == 1 && x86_zf == 1 { break; }
        }
    }
}

// ---------- floating point and the scalar / bit parts of SSE (step E2)
float x86_f32_of(i64 v) { i64 b = v & 0xffffffff; float^ p = (float^)@b; return p[0]; }
i64 x86_bits_of_f32(float x) { i64 b = 0; float^ p = (float^)@b; p[0] = x; return b & 0xffffffff; }
double x86_f64_of(i64 v) { return Math::from_bits(v); }
i64 x86_bits_of_f64(double x) { return Math::to_bits(x); }

// the low part of the operand: a register xmm or the memory (sz 4 or 8; 16 reads only the low 8 here)
i64 x86_xm_lo(i64 sz) {
    if x86_ismem == 0 { if sz == 4 { return x86_xl[x86_mdrm] & 0xffffffff; } return x86_xl[x86_mdrm]; }
    return x86_rd(x86_ea, sz);
}
i64 x86_xm_hi() {
    if x86_ismem == 0 { return x86_xh[x86_mdrm]; }
    return x86_rd(x86_ea + 8, 8);
}

// round to nearest even (the default of the cvt instructions)
i64 x86_round_even(double d) {
    i64 t = (i64)d;
    double fr = d - (double)t;
    if fr > 0.5 { return t + 1; }
    if fr < 0.0 - 0.5 { return t - 1; }
    if fr == 0.5 { if (t & 1) == 1 { return t + 1; } return t; }
    if fr == 0.0 - 0.5 { if (t & 1) == 1 { return t - 1; } return t; }
    return t;
}

// double -> integer of size isz (4 or 8), the "integer indefinite" when it does not fit
i64 x86_d2i(double d, i64 isz, i64 trunc) {
    i64 indef = 0 - 0x7fffffffffffffff - 1;
    if isz == 4 { indef = 0x80000000; }
    if d != d { return indef; }
    double lim = 9223372036854775808.0;
    if isz == 4 { lim = 2147483648.0; }
    if d >= lim || d < 0.0 - lim { return indef; }
    if trunc == 1 { return (i64)d; }
    return x86_round_even(d);
}

void x86_set_compare(double a, double b) {
    x86_of = 0; x86_sf = 0; x86_af = 0;
    if a != a || b != b { x86_zf = 1; x86_pf = 1; x86_cf = 1; }
    else if a > b { x86_zf = 0; x86_pf = 0; x86_cf = 0; }
    else if a < b { x86_zf = 0; x86_pf = 0; x86_cf = 1; }
    else { x86_zf = 1; x86_pf = 0; x86_cf = 0; }
}

// an arithmetic op on two numbers (kind: 0x51 sqrt, 0x58 add, 0x59 mul, 0x5c sub, 0x5d min, 0x5e div, 0x5f max), single or double
i64 x86_fp_op(i64 kind, i64 a, i64 b, i64 single) {
    if single == 1 {
        float x = x86_f32_of(a); float y = x86_f32_of(b); float z = x;
        if kind == 0x58 { z = x + y; }
        else if kind == 0x59 { z = x * y; }
        else if kind == 0x5c { z = x - y; }
        else if kind == 0x5e { z = x / y; }
        else if kind == 0x5d { if x < y { z = x; } else { z = y; } }
        else if kind == 0x5f { if x > y { z = x; } else { z = y; } }
        else if kind == 0x51 { z = (float)Math::sqrt((double)y); }
        return x86_bits_of_f32(z);
    }
    double x = x86_f64_of(a); double y = x86_f64_of(b); double z = x;
    if kind == 0x58 { z = x + y; }
    else if kind == 0x59 { z = x * y; }
    else if kind == 0x5c { z = x - y; }
    else if kind == 0x5e { z = x / y; }
    else if kind == 0x5d { if x < y { z = x; } else { z = y; } }
    else if kind == 0x5f { if x > y { z = x; } else { z = y; } }
    else if kind == 0x51 { z = Math::sqrt(y); }
    return x86_bits_of_f64(z);
}

// the SSE instructions 0F xx; true when this one is known
bool x86_sse_op(i64 op2) {
    i64 single = 0; i64 scalar = 0;               // no prefix: ps, 66: pd, F3: ss, F2: sd
    if x86_pfxf3 == 1 { single = 1; scalar = 1; }
    if x86_pfxf2 == 1 { scalar = 1; }
    if op2 == 0x10 || op2 == 0x11 || op2 == 0x28 || op2 == 0x29 || op2 == 0x6f || op2 == 0x7f {      // movups movss movsd movaps movdqa movdqu
        x86_modrm(0);
        i64 w = 16;
        if scalar == 1 && (op2 == 0x10 || op2 == 0x11) { w = 8; if single == 1 { w = 4; } }
        if op2 == 0x10 || op2 == 0x28 || op2 == 0x6f {                    // load into xmm mdreg
            if w == 16 { i64 lo = x86_xm_lo(8); i64 hi = x86_xm_hi(); x86_xl[x86_mdreg] = lo; x86_xh[x86_mdreg] = hi; }
            else if x86_ismem == 1 { x86_xl[x86_mdreg] = x86_rd(x86_ea, w); x86_xh[x86_mdreg] = 0; }
            else if w == 8 { x86_xl[x86_mdreg] = x86_xl[x86_mdrm]; }                      // register to register: the rest stays
            else { x86_xl[x86_mdreg] = (x86_xl[x86_mdreg] & (0 - 4294967296)) | (x86_xl[x86_mdrm] & 0xffffffff); }
        } else {                                                          // store xmm mdreg
            if w == 16 {
                if x86_ismem == 1 { x86_wr(x86_ea, 8, x86_xl[x86_mdreg]); x86_wr(x86_ea + 8, 8, x86_xh[x86_mdreg]); } else { x86_xl[x86_mdrm] = x86_xl[x86_mdreg]; x86_xh[x86_mdrm] = x86_xh[x86_mdreg]; }
            } else if x86_ismem == 1 { x86_wr(x86_ea, w, x86_xl[x86_mdreg]); }
            else if w == 8 { x86_xl[x86_mdrm] = x86_xl[x86_mdreg]; }
            else { x86_xl[x86_mdrm] = (x86_xl[x86_mdrm] & (0 - 4294967296)) | (x86_xl[x86_mdreg] & 0xffffffff); }
        }
        return true;
    }
    if op2 == 0x6e { x86_modrm(0); i64 w = 4; if x86_rexw == 1 { w = 8; } x86_xl[x86_mdreg] = x86_rm_read(w); x86_xh[x86_mdreg] = 0; return true; }              // movd, movq xmm, r/m
    if op2 == 0x7e {
        x86_modrm(0);
        if x86_pfxf3 == 1 { x86_xl[x86_mdreg] = x86_xm_lo(8); x86_xh[x86_mdreg] = 0; return true; }                    // movq xmm, xmm/m64
        i64 w = 4; if x86_rexw == 1 { w = 8; }
        i64 v = x86_xl[x86_mdreg]; if w == 4 { v = v & 0xffffffff; }
        x86_rm_write(w, v); return true;                                                           // movd, movq r/m, xmm
    }
    if op2 == 0xd6 { x86_modrm(0); if x86_ismem == 1 { x86_wr(x86_ea, 8, x86_xl[x86_mdreg]); } else { x86_xl[x86_mdrm] = x86_xl[x86_mdreg]; x86_xh[x86_mdrm] = 0; } return true; }     // movq xmm/m64, xmm
    if op2 == 0x2a {                                                  // cvtsi2ss, cvtsi2sd
        x86_modrm(0);
        i64 w = 4; if x86_rexw == 1 { w = 8; }
        i64 v = x86_sx(x86_rm_read(w), w);
        if single == 1 { float f = (float)v; x86_xl[x86_mdreg] = (x86_xl[x86_mdreg] & (0 - 4294967296)) | x86_bits_of_f32(f); }
        else { double d = (double)v; x86_xl[x86_mdreg] = x86_bits_of_f64(d); }
        return true;
    }
    if op2 == 0x2c || op2 == 0x2d {                                   // cvttss2si cvttsd2si cvtss2si cvtsd2si
        x86_modrm(0);
        i64 w = 4; if x86_rexw == 1 { w = 8; }
        double d = 0.0;
        if single == 1 { d = (double)x86_f32_of(x86_xm_lo(4)); } else { d = x86_f64_of(x86_xm_lo(8)); }
        i64 t = 0; if op2 == 0x2c { t = 1; }
        i64 v = x86_d2i(d, w, t);
        if w == 4 { v = v & 0xffffffff; }
        x86_setr(x86_mdreg, w, v, x86_rex);
        return true;
    }
    if op2 == 0x2e || op2 == 0x2f {                                   // ucomiss comiss ucomisd comisd (66: double)
        x86_modrm(0);
        if x86_pfx66 == 1 { x86_set_compare(x86_f64_of(x86_xl[x86_mdreg]), x86_f64_of(x86_xm_lo(8))); }
        else { x86_set_compare((double)x86_f32_of(x86_xl[x86_mdreg]), (double)x86_f32_of(x86_xm_lo(4))); }
        return true;
    }
    if op2 == 0x51 || op2 == 0x58 || op2 == 0x59 || op2 == 0x5c || op2 == 0x5d || op2 == 0x5e || op2 == 0x5f {     // sqrt add mul sub min div max
        x86_modrm(0);
        if scalar == 1 {
            if single == 1 { x86_xl[x86_mdreg] = (x86_xl[x86_mdreg] & (0 - 4294967296)) | x86_fp_op(op2, x86_xl[x86_mdreg] & 0xffffffff, x86_xm_lo(4), 1); }
            else { x86_xl[x86_mdreg] = x86_fp_op(op2, x86_xl[x86_mdreg], x86_xm_lo(8), 0); }
        } else if x86_pfx66 == 1 {                                        // packed double
            i64 lo = x86_fp_op(op2, x86_xl[x86_mdreg], x86_xm_lo(8), 0);
            i64 hi = x86_fp_op(op2, x86_xh[x86_mdreg], x86_xm_hi(), 0);
            x86_xl[x86_mdreg] = lo; x86_xh[x86_mdreg] = hi;
        } else {                                                      // packed single: four numbers
            i64 slo = x86_xm_lo(8); i64 shi = x86_xm_hi();
            i64 d0 = x86_xl[x86_mdreg]; i64 d1 = x86_xh[x86_mdreg];
            i64 a0 = x86_fp_op(op2, d0 & 0xffffffff, slo & 0xffffffff, 1);
            i64 a1 = x86_fp_op(op2, x86_shr(d0, 32) & 0xffffffff, x86_shr(slo, 32) & 0xffffffff, 1);
            i64 a2 = x86_fp_op(op2, d1 & 0xffffffff, shi & 0xffffffff, 1);
            i64 a3 = x86_fp_op(op2, x86_shr(d1, 32) & 0xffffffff, x86_shr(shi, 32) & 0xffffffff, 1);
            x86_xl[x86_mdreg] = a0 | (a1 << 32); x86_xh[x86_mdreg] = a2 | (a3 << 32);
        }
        return true;
    }
    if op2 == 0x5a && (x86_pfxf3 == 1 || x86_pfxf2 == 1) {                   // cvtss2sd (F3), cvtsd2ss (F2); the packed ones are in simd_op
        x86_modrm(0);
        if x86_pfxf3 == 1 { double d = (double)x86_f32_of(x86_xm_lo(4)); x86_xl[x86_mdreg] = x86_bits_of_f64(d); }
        else { float f = (float)x86_f64_of(x86_xm_lo(8)); x86_xl[x86_mdreg] = (x86_xl[x86_mdreg] & (0 - 4294967296)) | x86_bits_of_f32(f); }
        return true;
    }
    if op2 == 0x54 || op2 == 0x55 || op2 == 0x56 || op2 == 0x57 || op2 == 0xef || op2 == 0xdb || op2 == 0xeb || op2 == 0xdf {      // and andn or xor, pand pxor por pandn
        x86_modrm(0);
        i64 slo = x86_xm_lo(8); i64 shi = x86_xm_hi();
        i64 kind = 0;                                                 // 0 and, 1 andn, 2 or, 3 xor
        if op2 == 0x55 || op2 == 0xdf { kind = 1; }
        if op2 == 0x56 || op2 == 0xeb { kind = 2; }
        if op2 == 0x57 || op2 == 0xef { kind = 3; }
        i64 dl = x86_xl[x86_mdreg]; i64 dh = x86_xh[x86_mdreg];
        if kind == 0 { x86_xl[x86_mdreg] = dl & slo; x86_xh[x86_mdreg] = dh & shi; }
        else if kind == 1 { x86_xl[x86_mdreg] = (~dl) & slo; x86_xh[x86_mdreg] = (~dh) & shi; }
        else if kind == 2 { x86_xl[x86_mdreg] = dl | slo; x86_xh[x86_mdreg] = dh | shi; }
        else { x86_xl[x86_mdreg] = dl xor slo; x86_xh[x86_mdreg] = dh xor shi; }
        return true;
    }
    if (op2 == 0x12 || op2 == 0x16) && x86_pfxf3 == 1 {                   // movsldup, movshdup: the even / odd dwords doubled
        x86_modrm(0);
        i64 s0 = x86_xm_lo(8); i64 s1 = x86_xm_hi(); i64 o = 0; if op2 == 0x16 { o = 1; }
        i64 q0 = 0; i64 q1 = 0;
        i64 d0 = x86_ln(s0, s1, 4, o); i64 d1 = x86_ln(s0, s1, 4, 2 + o);
        q0 = d0 | (d0 << 32); q1 = d1 | (d1 << 32);
        x86_xl[x86_mdreg] = q0; x86_xh[x86_mdreg] = q1;
        return true;
    }
    if op2 == 0x12 && x86_pfxf2 == 1 {                                     // movddup: the low qword doubled
        x86_modrm(0);
        i64 q = x86_xm_lo(8);
        x86_xl[x86_mdreg] = q; x86_xh[x86_mdreg] = q;
        return true;
    }
    if op2 == 0x12 || op2 == 0x13 || op2 == 0x16 || op2 == 0x17 {     // movlps/movlpd movhps/movhpd, and movhlps movlhps
        x86_modrm(0);
        if op2 == 0x12 { if x86_ismem == 1 { x86_xl[x86_mdreg] = x86_rd(x86_ea, 8); } else { x86_xl[x86_mdreg] = x86_xh[x86_mdrm]; } }
        else if op2 == 0x16 { if x86_ismem == 1 { x86_xh[x86_mdreg] = x86_rd(x86_ea, 8); } else { x86_xh[x86_mdreg] = x86_xl[x86_mdrm]; } }
        else if op2 == 0x13 { x86_wr(x86_ea, 8, x86_xl[x86_mdreg]); }
        else { x86_wr(x86_ea, 8, x86_xh[x86_mdreg]); }
        return true;
    }
    if op2 == 0x14 && x86_pfx66 == 1 { x86_modrm(0); i64 hi = x86_xm_lo(8); x86_xh[x86_mdreg] = hi; return true; }      // unpcklpd
    if op2 == 0x14 {                                                  // unpcklps: d0 s0 d1 s1
        x86_modrm(0);
        i64 slo = x86_xm_lo(8);
        i64 dl = x86_xl[x86_mdreg];
        x86_xl[x86_mdreg] = (dl & 0xffffffff) | ((slo & 0xffffffff) << 32);
        x86_xh[x86_mdreg] = (x86_shr(dl, 32) & 0xffffffff) | (x86_shr(slo, 32) << 32);
        return true;
    }
    return false;
}

// ---------- the integer SSE2 (step E3): lanes of 1, 2, 4 or 8 bytes in a 128 bit register held as two i64
i64 x86_g_rl; i64 x86_g_rh;             // the result being built
i64 x86_lane_get(i64 lo, i64 hi, i64 i, i64 w) {
    i64 bits = i * w * 8;
    i64 v = 0;
    if bits < 64 { v = x86_shr(lo, bits); } else { v = x86_shr(hi, bits - 64); }
    return v & x86_mask_of(w);
}
void x86_lane_put(i64 i, i64 w, i64 v) {
    i64 bits = i * w * 8;
    i64 m = x86_mask_of(w);
    if bits < 64 { x86_g_rl = (x86_g_rl & ~(m << bits)) | ((v & m) << bits); }
    else { x86_g_rh = (x86_g_rh & ~(m << (bits - 64))) | ((v & m) << (bits - 64)); }
}
i64 x86_clamp_s(i64 v, i64 w) { i64 hi = x86_shr(x86_mask_of(w), 1); i64 lo = 0 - hi - 1; if v > hi { return hi; } if v < lo { return lo; } return v; }
i64 x86_clamp_u(i64 v, i64 w) { i64 hi = x86_mask_of(w); if v > hi { return hi; } if v < 0 { return 0; } return v; }

// the width in bytes of the lanes of an integer instruction (0: not one)
i64 x86_simd_width(i64 op2) {
    if op2 == 0xfc || op2 == 0xf8 || op2 == 0x74 || op2 == 0x64 || op2 == 0xdc || op2 == 0xd8 || op2 == 0xec || op2 == 0xe8 || op2 == 0xda || op2 == 0xde || op2 == 0xe0 { return 1; }
    if op2 == 0xfd || op2 == 0xf9 || op2 == 0x75 || op2 == 0x65 || op2 == 0xd5 || op2 == 0xe5 || op2 == 0xe4 || op2 == 0xdd || op2 == 0xd9 || op2 == 0xed || op2 == 0xe9 || op2 == 0xea || op2 == 0xee || op2 == 0xe3 { return 2; }
    if op2 == 0xfe || op2 == 0xfa || op2 == 0x76 || op2 == 0x66 { return 4; }
    if op2 == 0xd4 || op2 == 0xfb { return 8; }
    return 0;
}

i64 x86_lane_op(i64 op2, i64 a, i64 b, i64 w) {
    i64 m = x86_mask_of(w);
    i64 sa = x86_sx(a, w);
    i64 sb = x86_sx(b, w);
    if op2 == 0xfc || op2 == 0xfd || op2 == 0xfe || op2 == 0xd4 { return a + b; }
    if op2 == 0xf8 || op2 == 0xf9 || op2 == 0xfa || op2 == 0xfb { return a - b; }
    if op2 == 0x74 || op2 == 0x75 || op2 == 0x76 { if a == b { return m; } return 0; }
    if op2 == 0x64 || op2 == 0x65 || op2 == 0x66 { if sa > sb { return m; } return 0; }
    if op2 == 0xd5 { return sa * sb; }
    if op2 == 0xe5 { return (sa * sb) >> 16; }
    if op2 == 0xe4 { return (a * b) >> 16; }
    if op2 == 0xdc || op2 == 0xdd { return x86_clamp_u(a + b, w); }
    if op2 == 0xd8 || op2 == 0xd9 { return x86_clamp_u(a - b, w); }
    if op2 == 0xec || op2 == 0xed { return x86_clamp_s(sa + sb, w); }
    if op2 == 0xe8 || op2 == 0xe9 { return x86_clamp_s(sa - sb, w); }
    if op2 == 0xda { if a < b { return a; } return b; }
    if op2 == 0xde { if a > b { return a; } return b; }
    if op2 == 0xea { if sa < sb { return a; } return b; }
    if op2 == 0xee { if sa > sb { return a; } return b; }
    if op2 == 0xe0 || op2 == 0xe3 { return (a + b + 1) >> 1; }
    return 0;
}

// a shift of every lane (kind 0 left, 1 logical right, 2 arithmetic right); count may be big
void x86_lane_shift(i64 kind, i64 w, i64 cnt, i64 lo, i64 hi) {
    i64 n = 16 / w;
    i64 bits = w * 8;
    x86_g_rl = 0; x86_g_rh = 0;
    for i in 0..n {
        i64 v = x86_lane_get(lo, hi, i, w);
        i64 res = 0;
        if kind == 0 { if cnt < bits { res = v << cnt; } }
        else if kind == 1 { if cnt < bits { res = x86_shr(v, cnt); } }
        else { i64 c = cnt; if c >= bits { c = bits - 1; } res = x86_sx(v, w) >> c; }
        x86_lane_put(i, w, res);
    }
}

// byte shifts of the whole register (pslldq, psrldq)
void x86_byte_shift(i64 left, i64 cnt, i64 lo, i64 hi) {
    x86_g_rl = 0; x86_g_rh = 0;
    for i in 0..16 {
        i64 from = i - cnt;
        if left == 0 { from = i + cnt; }
        if from >= 0 && from < 16 { x86_lane_put(i, 1, x86_lane_get(lo, hi, from, 1)); }
    }
}

bool x86_simd_op(i64 op2) {
    if x86_pfx66 == 0 && x86_pfxf2 == 0 && x86_pfxf3 == 0 {
        if op2 == 0xc6 || op2 == 0x15 || op2 == 0x50 || op2 == 0x5b || op2 == 0x5a || op2 == 0xc2 { } else { return false; }
    }
    i64 w = x86_simd_width(op2);
    if w > 0 && x86_pfx66 == 1 {                                           // lanes: add sub cmp mul min max
        x86_modrm(0);
        i64 slo = x86_xm_lo(8); i64 shi = x86_xm_hi();
        i64 dlo = x86_xl[x86_mdreg]; i64 dhi = x86_xh[x86_mdreg];
        x86_g_rl = 0; x86_g_rh = 0;
        for i in 0..(16 / w) { x86_lane_put(i, w, x86_lane_op(op2, x86_lane_get(dlo, dhi, i, w), x86_lane_get(slo, shi, i, w), w)); }
        x86_xl[x86_mdreg] = x86_g_rl; x86_xh[x86_mdreg] = x86_g_rh;
        return true;
    }
    if x86_pfx66 == 0 && op2 != 0xc6 && op2 != 0x15 && op2 != 0x50 && op2 != 0x5b && op2 != 0x5a && op2 != 0xc2 && op2 != 0xe6 && op2 != 0x70 { return false; }
    if op2 == 0xf4 && x86_pfx66 == 1 {                                     // pmuludq
        x86_modrm(0);
        i64 slo = x86_xm_lo(8); i64 shi = x86_xm_hi();
        i64 a0 = (x86_xl[x86_mdreg] & 0xffffffff) * (slo & 0xffffffff);
        i64 a1 = (x86_xh[x86_mdreg] & 0xffffffff) * (shi & 0xffffffff);
        x86_xl[x86_mdreg] = a0; x86_xh[x86_mdreg] = a1;
        return true;
    }
    if op2 == 0xf5 && x86_pfx66 == 1 {                                     // pmaddwd
        x86_modrm(0);
        i64 slo = x86_xm_lo(8); i64 shi = x86_xm_hi();
        i64 dlo = x86_xl[x86_mdreg]; i64 dhi = x86_xh[x86_mdreg];
        x86_g_rl = 0; x86_g_rh = 0;
        for i in 0..4 {
            i64 p = x86_sx(x86_lane_get(dlo, dhi, 2 * i, 2), 2) * x86_sx(x86_lane_get(slo, shi, 2 * i, 2), 2) + x86_sx(x86_lane_get(dlo, dhi, 2 * i + 1, 2), 2) * x86_sx(x86_lane_get(slo, shi, 2 * i + 1, 2), 2);
            x86_lane_put(i, 4, p);
        }
        x86_xl[x86_mdreg] = x86_g_rl; x86_xh[x86_mdreg] = x86_g_rh;
        return true;
    }
    if op2 == 0xf6 && x86_pfx66 == 1 {                                     // psadbw
        x86_modrm(0);
        i64 slo = x86_xm_lo(8); i64 shi = x86_xm_hi();
        i64 dlo = x86_xl[x86_mdreg]; i64 dhi = x86_xh[x86_mdreg];
        i64 t0 = 0; i64 t1 = 0;
        for i in 0..8 {
            i64 d0 = x86_lane_get(dlo, dhi, i, 1) - x86_lane_get(slo, shi, i, 1); if d0 < 0 { d0 = 0 - d0; } t0 += d0;
            i64 d1 = x86_lane_get(dlo, dhi, 8 + i, 1) - x86_lane_get(slo, shi, 8 + i, 1); if d1 < 0 { d1 = 0 - d1; } t1 += d1;
        }
        x86_xl[x86_mdreg] = t0; x86_xh[x86_mdreg] = t1;
        return true;
    }
    if (op2 == 0x60 || op2 == 0x61 || op2 == 0x62 || op2 == 0x68 || op2 == 0x69 || op2 == 0x6a || op2 == 0x6c || op2 == 0x6d) && x86_pfx66 == 1 {   // punpck
        x86_modrm(0);
        i64 slo = x86_xm_lo(8); i64 shi = x86_xm_hi();
        i64 dlo = x86_xl[x86_mdreg]; i64 dhi = x86_xh[x86_mdreg];
        if op2 == 0x6c { x86_xh[x86_mdreg] = slo; return true; }
        if op2 == 0x6d { x86_xl[x86_mdreg] = dhi; x86_xh[x86_mdreg] = shi; return true; }
        i64 uw = 1; if op2 == 0x61 || op2 == 0x69 { uw = 2; } if op2 == 0x62 || op2 == 0x6a { uw = 4; }
        i64 base = 0; if op2 >= 0x68 { base = 8 / uw; }
        x86_g_rl = 0; x86_g_rh = 0;
        for k in 0..(8 / uw) {
            x86_lane_put(2 * k, uw, x86_lane_get(dlo, dhi, base + k, uw));
            x86_lane_put(2 * k + 1, uw, x86_lane_get(slo, shi, base + k, uw));
        }
        x86_xl[x86_mdreg] = x86_g_rl; x86_xh[x86_mdreg] = x86_g_rh;
        return true;
    }
    if (op2 == 0x63 || op2 == 0x67 || op2 == 0x6b) && x86_pfx66 == 1 {      // packsswb packuswb packssdw
        x86_modrm(0);
        i64 slo = x86_xm_lo(8); i64 shi = x86_xm_hi();
        i64 dlo = x86_xl[x86_mdreg]; i64 dhi = x86_xh[x86_mdreg];
        i64 iw = 2; i64 ow = 1;
        if op2 == 0x6b { iw = 4; ow = 2; }
        i64 n = 16 / iw;
        x86_g_rl = 0; x86_g_rh = 0;
        for i in 0..n {
            i64 a = x86_sx(x86_lane_get(dlo, dhi, i, iw), iw);
            i64 b = x86_sx(x86_lane_get(slo, shi, i, iw), iw);
            if op2 == 0x67 { x86_lane_put(i, ow, x86_clamp_u(a, ow)); x86_lane_put(n + i, ow, x86_clamp_u(b, ow)); }
            else { x86_lane_put(i, ow, x86_clamp_s(a, ow)); x86_lane_put(n + i, ow, x86_clamp_s(b, ow)); }
        }
        x86_xl[x86_mdreg] = x86_g_rl; x86_xh[x86_mdreg] = x86_g_rh;
        return true;
    }
    if (op2 == 0xd1 || op2 == 0xd2 || op2 == 0xd3 || op2 == 0xe1 || op2 == 0xe2 || op2 == 0xf1 || op2 == 0xf2 || op2 == 0xf3) && x86_pfx66 == 1 {   // shifts by a count in xmm
        x86_modrm(0);
        i64 cnt = x86_xm_lo(8);
        if cnt < 0 || cnt > 255 { cnt = 255; }
        i64 kw = 2; if op2 == 0xd2 || op2 == 0xe2 || op2 == 0xf2 { kw = 4; } if op2 == 0xd3 || op2 == 0xf3 { kw = 8; }
        i64 kind = 1; if op2 >= 0xf1 { kind = 0; } if op2 == 0xe1 || op2 == 0xe2 { kind = 2; }
        x86_lane_shift(kind, kw, cnt, x86_xl[x86_mdreg], x86_xh[x86_mdreg]);
        x86_xl[x86_mdreg] = x86_g_rl; x86_xh[x86_mdreg] = x86_g_rh;
        return true;
    }
    if (op2 == 0x71 || op2 == 0x72 || op2 == 0x73) && x86_pfx66 == 1 {      // shifts by an immediate: /2 right, /4 arithmetic, /6 left, 73 /3 and /7 on bytes
        x86_modrm(1);
        i64 imm = x86_fetch8();
        i64 sub = x86_mdreg & 7;
        i64 kw = 2; if op2 == 0x72 { kw = 4; } if op2 == 0x73 { kw = 8; }
        if op2 == 0x73 && sub == 3 { x86_byte_shift(0, imm, x86_xl[x86_mdrm], x86_xh[x86_mdrm]); x86_xl[x86_mdrm] = x86_g_rl; x86_xh[x86_mdrm] = x86_g_rh; return true; }
        if op2 == 0x73 && sub == 7 { x86_byte_shift(1, imm, x86_xl[x86_mdrm], x86_xh[x86_mdrm]); x86_xl[x86_mdrm] = x86_g_rl; x86_xh[x86_mdrm] = x86_g_rh; return true; }
        i64 kind = 1; if sub == 4 { kind = 2; } if sub == 6 { kind = 0; }
        x86_lane_shift(kind, kw, imm, x86_xl[x86_mdrm], x86_xh[x86_mdrm]);
        x86_xl[x86_mdrm] = x86_g_rl; x86_xh[x86_mdrm] = x86_g_rh;
        return true;
    }
    if op2 == 0x70 {                                                     // pshufd (66), pshuflw (F2), pshufhw (F3)
        x86_modrm(1);
        i64 slo = x86_xm_lo(8); i64 shi = x86_xm_hi();
        i64 imm = x86_fetch8();
        x86_g_rl = slo; x86_g_rh = shi;
        if x86_pfx66 == 1 { for i in 0..4 { x86_lane_put(i, 4, x86_lane_get(slo, shi, (imm >> (2 * i)) & 3, 4)); } }
        else if x86_pfxf2 == 1 { for i in 0..4 { x86_lane_put(i, 2, x86_lane_get(slo, shi, (imm >> (2 * i)) & 3, 2)); } }
        else { for i in 0..4 { x86_lane_put(4 + i, 2, x86_lane_get(slo, shi, 4 + ((imm >> (2 * i)) & 3), 2)); } }
        x86_xl[x86_mdreg] = x86_g_rl; x86_xh[x86_mdreg] = x86_g_rh;
        return true;
    }
    if op2 == 0xc4 && x86_pfx66 == 1 {                                       // pinsrw: a 16-bit word into lane imm
        x86_modrm(1);
        i64 v = x86_rm_read(2) & 0xffff;
        i64 k = x86_fetch8() & 7;
        i64 sh = 16 * (k & 3);
        if k < 4 { x86_xl[x86_mdreg] = (x86_xl[x86_mdreg] & ~(0xffff << sh)) | (v << sh); }
        else { x86_xh[x86_mdreg] = (x86_xh[x86_mdreg] & ~(0xffff << sh)) | (v << sh); }
        return true;
    }
    if op2 == 0xc5 && x86_pfx66 == 1 {                                       // pextrw
        x86_modrm(1);
        i64 k = x86_fetch8() & 7;
        i64 half = x86_xl[x86_mdrm];
        if k >= 4 { half = x86_xh[x86_mdrm]; }
        x86_setr(x86_mdreg, 4, (half >> (16 * (k & 3))) & 0xffff, x86_rex);
        return true;
    }
    if op2 == 0xd7 && x86_pfx66 == 1 {                                       // pmovmskb
        x86_modrm(0);
        i64 v = 0;
        for i in 0..16 { v = v | (((x86_lane_get(x86_xl[x86_mdrm], x86_xh[x86_mdrm], i, 1) >> 7) & 1) << i); }
        x86_setr(x86_mdreg, 4, v, x86_rex);
        return true;
    }
    if op2 == 0x50 {                                                     // movmskps, movmskpd
        x86_modrm(0);
        i64 v = 0;
        if x86_pfx66 == 1 { v = (x86_shr(x86_xl[x86_mdrm], 63) & 1) | ((x86_shr(x86_xh[x86_mdrm], 63) & 1) << 1); }
        else { for i in 0..4 { v = v | (((x86_lane_get(x86_xl[x86_mdrm], x86_xh[x86_mdrm], i, 4) >> 31) & 1) << i); } }
        x86_setr(x86_mdreg, 4, v, x86_rex);
        return true;
    }
    if op2 == 0xc6 {                                                     // shufps, shufpd
        x86_modrm(1);
        i64 slo = x86_xm_lo(8); i64 shi = x86_xm_hi();
        i64 imm = x86_fetch8();
        i64 dlo = x86_xl[x86_mdreg]; i64 dhi = x86_xh[x86_mdreg];
        x86_g_rl = 0; x86_g_rh = 0;
        if x86_pfx66 == 1 {
            if (imm & 1) == 0 { x86_g_rl = dlo; } else { x86_g_rl = dhi; }
            if ((imm >> 1) & 1) == 0 { x86_g_rh = slo; } else { x86_g_rh = shi; }
        } else {
            x86_lane_put(0, 4, x86_lane_get(dlo, dhi, imm & 3, 4));
            x86_lane_put(1, 4, x86_lane_get(dlo, dhi, (imm >> 2) & 3, 4));
            x86_lane_put(2, 4, x86_lane_get(slo, shi, (imm >> 4) & 3, 4));
            x86_lane_put(3, 4, x86_lane_get(slo, shi, (imm >> 6) & 3, 4));
        }
        x86_xl[x86_mdreg] = x86_g_rl; x86_xh[x86_mdreg] = x86_g_rh;
        return true;
    }
    if op2 == 0x15 {                                                     // unpckhps, unpckhpd
        x86_modrm(0);
        i64 slo = x86_xm_lo(8); i64 shi = x86_xm_hi();
        i64 dhi = x86_xh[x86_mdreg];
        if x86_pfx66 == 1 { x86_xl[x86_mdreg] = dhi; x86_xh[x86_mdreg] = shi; return true; }
        x86_xl[x86_mdreg] = (dhi & 0xffffffff) | ((shi & 0xffffffff) << 32);
        x86_xh[x86_mdreg] = (x86_shr(dhi, 32) & 0xffffffff) | (x86_shr(shi, 32) << 32);
        return true;
    }
    if op2 == 0x5b || op2 == 0xe6 || op2 == 0x5a {                       // conversions between integers, single and double, packed
        if op2 == 0x5a && (x86_pfxf3 == 1 || x86_pfxf2 == 1) { return false; }       // the scalar ones are in sse_op
        x86_modrm(0);
        i64 slo = x86_xm_lo(8); i64 shi = x86_xm_hi();
        x86_g_rl = 0; x86_g_rh = 0;
        if op2 == 0x5b && x86_pfx66 == 0 && x86_pfxf3 == 0 { for i in 0..4 { float f = (float)x86_sx(x86_lane_get(slo, shi, i, 4), 4); x86_lane_put(i, 4, x86_bits_of_f32(f)); } }
        else if op2 == 0x5b { for i in 0..4 { i64 t = 0; if x86_pfxf3 == 1 { t = 1; } x86_lane_put(i, 4, x86_d2i((double)x86_f32_of(x86_lane_get(slo, shi, i, 4)), 4, t)); } }
        else if op2 == 0xe6 && x86_pfxf3 == 1 { for i in 0..2 { double d = (double)x86_sx(x86_lane_get(slo, shi, i, 4), 4); x86_lane_put(i, 8, x86_bits_of_f64(d)); } }
        else if op2 == 0xe6 { i64 t = 0; if x86_pfx66 == 1 { t = 1; } x86_lane_put(0, 4, x86_d2i(x86_f64_of(slo), 4, t)); x86_lane_put(1, 4, x86_d2i(x86_f64_of(shi), 4, t)); }
        else if op2 == 0x5a && x86_pfx66 == 0 { for i in 0..2 { double d = (double)x86_f32_of(x86_lane_get(slo, shi, i, 4)); x86_lane_put(i, 8, x86_bits_of_f64(d)); } }
        else { float f0 = (float)x86_f64_of(slo); float f1 = (float)x86_f64_of(shi); x86_lane_put(0, 4, x86_bits_of_f32(f0)); x86_lane_put(1, 4, x86_bits_of_f32(f1)); }
        x86_xl[x86_mdreg] = x86_g_rl; x86_xh[x86_mdreg] = x86_g_rh;
        return true;
    }
    if op2 == 0xc2 {                                                     // cmpps cmppd cmpss cmpsd
        x86_modrm(1);
        i64 slo = x86_xm_lo(8); i64 shi = x86_xm_hi();
        i64 pred = x86_fetch8() & 7;
        i64 dlo = x86_xl[x86_mdreg]; i64 dhi = x86_xh[x86_mdreg];
        bool dbl = x86_pfx66 == 1 || x86_pfxf2 == 1;
        i64 cnt = 4; if dbl { cnt = 2; }
        i64 lw = 4; if dbl { lw = 8; }
        if x86_pfxf3 == 1 || x86_pfxf2 == 1 { cnt = 1; }
        x86_g_rl = dlo; x86_g_rh = dhi;
        for i in 0..cnt {
            double x = 0.0; double y = 0.0;
            if dbl { x = x86_f64_of(x86_lane_get(dlo, dhi, i, 8)); y = x86_f64_of(x86_lane_get(slo, shi, i, 8)); }
            else { x = (double)x86_f32_of(x86_lane_get(dlo, dhi, i, 4)); y = (double)x86_f32_of(x86_lane_get(slo, shi, i, 4)); }
            bool un = x != x || y != y;
            bool t = false;
            if pred == 0 { t = !un && x == y; } else if pred == 1 { t = !un && x < y; } else if pred == 2 { t = !un && x <= y; } else if pred == 3 { t = un; }
            else if pred == 4 { t = un || x != y; } else if pred == 5 { t = un || !(x < y); } else if pred == 6 { t = un || !(x <= y); } else { t = !un; }
            if t { x86_lane_put(i, lw, x86_mask_of(lw)); } else { x86_lane_put(i, lw, 0); }
        }
        x86_xl[x86_mdreg] = x86_g_rl; x86_xh[x86_mdreg] = x86_g_rh;
        return true;
    }
    return false;
}

// ---- upgrade 2026-12-20: what the programs of the compiler use and simucli did not know (roundsd roundss pmulld pmovsxbw pmovzxbw popcnt rdtsc)
// a number rounded as the SSE4.1 instruction round does it (imm: bits 0-1 the mode 0 nearest even, 1 down, 2 up, 3 toward zero; bit 2 set = the mode of MXCSR: nearest)
double x86_round_d(double x, i64 imm) {
    i64 mode = imm & 3;
    if (imm & 4) != 0 { mode = 0; }
    if x != x { return x; }
    if x > 4503599627370496.0 || x < 0.0 - 4503599627370496.0 { return x; }
    double t = (double)(i64)x;
    double r = t;
    if mode == 3 { r = t; }
    else if mode == 1 { if t > x { r = t - 1.0; } }
    else if mode == 2 { if t < x { r = t + 1.0; } }
    else {
        double fl = t;
        if fl > x { fl = fl - 1.0; }
        double d = x - fl;
        if d < 0.5 { r = fl; }
        else if d > 0.5 { r = fl + 1.0; }
        else { i64 fi = (i64)fl; if (fi & 1) == 0 { r = fl; } else { r = fl + 1.0; } }
    }
    if r == 0.0 && x < 0.0 { return Math::from_bits(0 - 9223372036854775807 - 1); }          // the zero keeps the sign of the number: -0.3 rounds to -0.0
    return r;
}

// 66 0F 3A xx: roundss (0A) and roundsd (0B); true when known
bool x86_op_3a() {
    i64 op3 = x86_fetch8();
    if x86_pfx66 == 1 && (op3 == 0x0a || op3 == 0x0b) {
        x86_modrm(1);
        i64 imm = x86_fetch8();
        if op3 == 0x0b {
            double y = x86_round_d(x86_f64_of(x86_xm_lo(8)), imm);
            x86_xl[x86_mdreg] = x86_bits_of_f64(y);
        } else {
            double y = x86_round_d((double)x86_f32_of(x86_xm_lo(4)), imm);
            x86_xl[x86_mdreg] = (x86_xl[x86_mdreg] & (0 - 4294967296)) | x86_bits_of_f32((float)y);
        }
        return true;
    }
    return false;
}

// 66 0F 38 xx: pmovsxbw (20), pmovzxbw (30), pmulld (40); true when known
bool x86_op_38() {
    i64 op3 = x86_fetch8();
    if x86_pfx66 != 1 { return false; }
    if op3 == 0x20 || op3 == 0x30 {
        x86_modrm(0);
        i64 src = x86_xm_lo(8);
        i64 lo = 0; i64 hi = 0;
        for i in 0..8 {
            i64 b = x86_shr(src, i * 8) & 255;
            if op3 == 0x20 && b >= 128 { b = b - 256; }
            i64 w = b & 65535;
            if i < 4 { lo = lo | (w << (i * 16)); } else { hi = hi | (w << ((i - 4) * 16)); }
        }
        x86_xl[x86_mdreg] = lo; x86_xh[x86_mdreg] = hi;
        return true;
    }
    if op3 == 0x00 || op3 == 0x01 || op3 == 0x02 || op3 == 0x1c || op3 == 0x1d || op3 == 0x1e {      // SSSE3: pshufb, phaddw, phaddd, pabsb, pabsw, pabsd
        x86_modrm(0);
        i64 slo = x86_xm_lo(16); i64 shi = x86_xm_hi();
        i64 d0 = x86_xl[x86_mdreg]; i64 d1 = x86_xh[x86_mdreg];
        i64 rlo = 0; i64 rhi = 0;
        if op3 == 0x00 {                                                       // pshufb: byte i of the result is the byte of the destination that the low 4 bits of byte i of the source name, or 0 when the top bit is set
            for i in 0..16 {
                i64 m = 0;
                if i < 8 { m = x86_shr(slo, i * 8) & 255; } else { m = x86_shr(shi, (i - 8) * 8) & 255; }
                i64 b = 0;
                if (m & 128) == 0 { i64 j = m & 15; if j < 8 { b = x86_shr(d0, j * 8) & 255; } else { b = x86_shr(d1, (j - 8) * 8) & 255; } }
                if i < 8 { rlo = rlo | (b << (i * 8)); } else { rhi = rhi | (b << ((i - 8) * 8)); }
            }
        }
        if op3 == 0x01 {                                                       // phaddw: the sums of the pairs of 16 bit words: the destination first, then the source
            i64 sums[8];
            for k in 0..4 { sums[k] = (x86_shr(d0, k * 32) & 65535) + (x86_shr(d0, k * 32 + 16) & 65535); }
            for k in 0..4 { i64 pr = k; if k < 2 { sums[4 + k] = (x86_shr(slo, k * 32) & 65535) + (x86_shr(slo, k * 32 + 16) & 65535); } else { sums[4 + k] = (x86_shr(shi, (k - 2) * 32) & 65535) + (x86_shr(shi, (k - 2) * 32 + 16) & 65535); } }
            sums[0] = (x86_shr(d0, 0) & 65535) + (x86_shr(d0, 16) & 65535); sums[1] = (x86_shr(d0, 32) & 65535) + (x86_shr(d0, 48) & 65535);
            sums[2] = (x86_shr(d1, 0) & 65535) + (x86_shr(d1, 16) & 65535); sums[3] = (x86_shr(d1, 32) & 65535) + (x86_shr(d1, 48) & 65535);
            sums[4] = (x86_shr(slo, 0) & 65535) + (x86_shr(slo, 16) & 65535); sums[5] = (x86_shr(slo, 32) & 65535) + (x86_shr(slo, 48) & 65535);
            sums[6] = (x86_shr(shi, 0) & 65535) + (x86_shr(shi, 16) & 65535); sums[7] = (x86_shr(shi, 32) & 65535) + (x86_shr(shi, 48) & 65535);
            for k in 0..4 { rlo = rlo | ((sums[k] & 65535) << (k * 16)); rhi = rhi | ((sums[4 + k] & 65535) << (k * 16)); }
        }
        if op3 == 0x02 {                                                       // phaddd: the sums of the pairs of 32 bit words: the destination first, then the source
            i64 e0 = ((d0 & 0xffffffff) + (x86_shr(d0, 32) & 0xffffffff)) & 0xffffffff;
            i64 e1 = ((d1 & 0xffffffff) + (x86_shr(d1, 32) & 0xffffffff)) & 0xffffffff;
            i64 e2 = ((slo & 0xffffffff) + (x86_shr(slo, 32) & 0xffffffff)) & 0xffffffff;
            i64 e3 = ((shi & 0xffffffff) + (x86_shr(shi, 32) & 0xffffffff)) & 0xffffffff;
            rlo = e0 | (e1 << 32); rhi = e2 | (e3 << 32);
        }
        if op3 == 0x1c || op3 == 0x1d || op3 == 0x1e {                         // pabsb, pabsw, pabsd: the absolute value of each lane of the SOURCE
            i64 w = 8; if op3 == 0x1d { w = 16; } if op3 == 0x1e { w = 32; }
            i64 lanes = 64 / w;
            i64 mask = (1 << w) - 1;
            for half in 0..2 {
                i64 src = slo; if half == 1 { src = shi; }
                i64 out = 0;
                for k in 0..lanes {
                    i64 v = x86_shr(src, k * w) & mask;
                    if (v >> (w - 1)) != 0 { v = ((~v) + 1) & mask; }
                    out = out | (v << (k * w));
                }
                if half == 0 { rlo = out; } else { rhi = out; }
            }
        }
        x86_xl[x86_mdreg] = rlo; x86_xh[x86_mdreg] = rhi;
        return true;
    }
    if op3 == 0x40 {
        x86_modrm(0);
        i64 slo = x86_xm_lo(8); i64 shi = x86_xm_hi();
        i64 d0 = x86_xl[x86_mdreg]; i64 d1 = x86_xh[x86_mdreg];
        i64 a0 = ((d0 & 0xffffffff) * (slo & 0xffffffff)) & 0xffffffff;
        i64 a1 = ((x86_shr(d0, 32) & 0xffffffff) * (x86_shr(slo, 32) & 0xffffffff)) & 0xffffffff;
        i64 a2 = ((d1 & 0xffffffff) * (shi & 0xffffffff)) & 0xffffffff;
        i64 a3 = ((x86_shr(d1, 32) & 0xffffffff) * (x86_shr(shi, 32) & 0xffffffff)) & 0xffffffff;
        x86_xl[x86_mdreg] = a0 | (a1 << 32); x86_xh[x86_mdreg] = a2 | (a3 << 32);
        return true;
    }
    return false;
}

i64 x86_popcount(i64 v) {
    i64 n = 0;
    i64 x = v;
    for i in 0..64 { n += x & 1; x = x86_shr(x, 1); }
    return n;
}

void x86_step() {
    x86_rip_start = x86_rip;
    x86_pc = x86_rip;
    x86_pfx66 = 0; x86_pfxf2 = 0; x86_pfxf3 = 0; x86_seg = 0;
    x86_rex = 0; x86_rexw = 0; x86_rexr = 0; x86_rexx = 0; x86_rexb = 0;
    i64 op = x86_fetch8();
    if x86_pf_flag == 1 { return; }
    bool more = true;
    while more && x86_running == 1 {
        if op == 0x66 { x86_pfx66 = 1; op = x86_fetch8(); }
        else if op == 0xf2 { x86_pfxf2 = 1; op = x86_fetch8(); }
        else if op == 0xf3 { x86_pfxf3 = 1; op = x86_fetch8(); }
        else if op == 0x64 { x86_seg = 1; op = x86_fetch8(); }
        else if op == 0x65 { x86_seg = 2; op = x86_fetch8(); }
        else if op == 0x2e || op == 0x3e || op == 0x26 || op == 0x36 || op == 0xf0 || op == 0x67 { op = x86_fetch8(); }
        else { more = false; }
    }
    if (op & 0xf0) == 0x40 {
        x86_rex = op;
        x86_rexw = (op >> 3) & 1; x86_rexr = (op >> 2) & 1; x86_rexx = (op >> 1) & 1; x86_rexb = op & 1;
        op = x86_fetch8();
    }
    i64 sz = 4;
    if x86_rexw == 1 { sz = 8; } else if x86_pfx66 == 1 { sz = 2; }
    if x86_want_count == 1 { x86_ops[op] += 1; }
    if op < 0x40 && (op & 7) < 6 {                              // add or adc sbb and sub xor cmp
        i64 g = op >> 3;
        i64 form = op & 7;
        i64 size = sz;
        if (form & 1) == 0 { size = 1; }
        if form >= 4 {
            i64 imm = 0;
            if size == 1 { imm = x86_sx(x86_fetch8(), 1); } else { imm = x86_fetch_imm(size); }
            i64 a = x86_getr(0, size, x86_rex);
            i64 res = x86_alu(g, a, imm, size);
            if g != 7 { x86_setr(0, size, res, x86_rex); }
        } else {
            x86_modrm(0);
            if form < 2 {                                      // r/m, r
                i64 res = x86_alu(g, x86_rm_read(size), x86_getr(x86_mdreg, size, x86_rex), size);
                if g != 7 { x86_rm_write(size, res); }
            } else {                                           // r, r/m
                i64 res = x86_alu(g, x86_getr(x86_mdreg, size, x86_rex), x86_rm_read(size), size);
                if g != 7 { x86_setr(x86_mdreg, size, res, x86_rex); }
            }
        }
    } else if op >= 0x50 && op <= 0x57 { x86_push(x86_r[(op & 7) | (x86_rexb << 3)]); }
    else if op >= 0x58 && op <= 0x5f { x86_r[(op & 7) | (x86_rexb << 3)] = x86_pop(); }
    else if op == 0x63 { x86_modrm(0); i64 v = x86_sx(x86_rm_read(4), 4); x86_setr(x86_mdreg, sz, v, x86_rex); }
    else if op == 0x68 { x86_push(x86_fetch_imm(4)); }
    else if op == 0x6a { x86_push(x86_sx(x86_fetch8(), 1)); }
    else if op == 0x69 || op == 0x6b {
        i64 immsz = 4; if op == 0x6b { immsz = 1; }
        x86_modrm(immsz);
        i64 src = x86_sx(x86_rm_read(sz), sz);
        i64 imm = 0;
        if op == 0x6b { imm = x86_sx(x86_fetch8(), 1); } else { imm = x86_fetch_imm(sz); }
        i64 res = src * imm;
        if sz == 8 { i64 hi = x86_mulhi_s(src, imm); x86_cf = 0; if hi != (res >> 63) { x86_cf = 1; } }
        else { x86_cf = 0; if res != x86_sx(res, sz) { x86_cf = 1; } }
        x86_of = x86_cf;
        x86_setr(x86_mdreg, sz, res, x86_rex);
    }
    else if op >= 0x70 && op <= 0x7f { i64 d = x86_sx(x86_fetch8(), 1); if x86_cond(op & 15) { x86_pc += d; } }
    else if op == 0x80 || op == 0x81 || op == 0x83 {
        i64 size = sz; if op == 0x80 { size = 1; }
        i64 immsz = 1; if op == 0x81 { immsz = 4; if size == 2 { immsz = 2; } }
        x86_modrm(immsz);
        i64 imm = 0;
        if op == 0x81 { imm = x86_fetch_imm(size); } else { imm = x86_sx(x86_fetch8(), 1); }
        i64 res = x86_alu(x86_mdreg & 7, x86_rm_read(size), imm, size);
        if (x86_mdreg & 7) != 7 { x86_rm_write(size, res); }
    }
    else if op == 0x84 || op == 0x85 {
        i64 size = sz; if op == 0x84 { size = 1; }
        x86_modrm(0);
        x86_alu(4, x86_rm_read(size), x86_getr(x86_mdreg, size, x86_rex), size);
    }
    else if op == 0x86 || op == 0x87 {
        i64 size = sz; if op == 0x86 { size = 1; }
        x86_modrm(0);
        i64 a = x86_rm_read(size); i64 b = x86_getr(x86_mdreg, size, x86_rex);
        x86_rm_write(size, b); x86_setr(x86_mdreg, size, a, x86_rex);
    }
    else if op >= 0x88 && op <= 0x8b {
        i64 size = sz; if (op & 1) == 0 { size = 1; }
        x86_modrm(0);
        if op < 0x8a { x86_rm_write(size, x86_getr(x86_mdreg, size, x86_rex)); } else { x86_setr(x86_mdreg, size, x86_rm_read(size), x86_rex); }
    }
    else if op == 0x8d { x86_modrm(0); x86_setr(x86_mdreg, sz, x86_ea - (x86_seg * x86_fsbase), x86_rex); }
    else if op == 0x8f { x86_modrm(0); x86_rm_write(8, x86_pop()); }
    else if op == 0x90 && x86_rexb == 0 { }                        // nop, pause; with REX.B it is xchg rax, r8
    else if op >= 0x90 && op <= 0x97 { i64 n = (op & 7) | (x86_rexb << 3); i64 t = x86_getr(0, sz, x86_rex); x86_setr(0, sz, x86_getr(n, sz, x86_rex), x86_rex); x86_setr(n, sz, t, x86_rex); }
    else if op == 0x98 {
        if sz == 8 { x86_r[0] = x86_sx(x86_r[0], 4); } else if sz == 4 { x86_r[0] = x86_sx(x86_r[0], 2) & 0xffffffff; } else { x86_setr(0, 2, x86_sx(x86_r[0], 1), 0); }
    }
    else if op == 0x99 {
        if sz == 8 { if x86_r[0] < 0 { x86_r[2] = -1; } else { x86_r[2] = 0; } }
        else if sz == 4 { if (x86_r[0] & 0x80000000) != 0 { x86_r[2] = 0xffffffff; } else { x86_r[2] = 0; } }
        else { if (x86_r[0] & 0x8000) != 0 { x86_setr(2, 2, 0xffff, 0); } else { x86_setr(2, 2, 0, 0); } }
    }
    else if op == 0x9c { x86_push((x86_cf) | (x86_pf << 2) | (x86_af << 4) | (x86_zf << 6) | (x86_sf << 7) | (x86_df << 10) | (x86_of << 11) | 2); }
    else if op == 0x9d { i64 f = x86_pop(); x86_cf = f & 1; x86_pf = (f >> 2) & 1; x86_af = (f >> 4) & 1; x86_zf = (f >> 6) & 1; x86_sf = (f >> 7) & 1; x86_df = (f >> 10) & 1; x86_of = (f >> 11) & 1; }
    else if op == 0xa8 { x86_alu(4, x86_getr(0, 1, x86_rex), x86_sx(x86_fetch8(), 1), 1); }
    else if op == 0xa9 { x86_alu(4, x86_getr(0, sz, x86_rex), x86_fetch_imm(sz), sz); }
    else if (op >= 0xa4 && op <= 0xa7) || (op >= 0xaa && op <= 0xaf) { x86_do_string(op, sz); }
    else if op >= 0xb0 && op <= 0xb7 { x86_setr((op & 7) | (x86_rexb << 3), 1, x86_fetch8(), x86_rex); }
    else if op >= 0xb8 && op <= 0xbf {
        i64 n = (op & 7) | (x86_rexb << 3);
        if sz == 8 { x86_r[n] = x86_fetch64(); } else if sz == 4 { x86_r[n] = x86_fetch32() & 0xffffffff; } else { x86_setr(n, 2, x86_fetch16(), x86_rex); }
    }
    else if op == 0xc0 || op == 0xc1 || op == 0xd0 || op == 0xd1 || op == 0xd2 || op == 0xd3 {
        i64 size = sz; if (op & 1) == 0 { size = 1; }
        i64 immsz = 0; if op < 0xd0 { immsz = 1; }
        x86_modrm(immsz);
        i64 cnt = 1;
        if op < 0xd0 { cnt = x86_fetch8(); } else if op >= 0xd2 { cnt = x86_r[1] & 255; }
        i64 res = x86_shift_op(x86_mdreg & 7, x86_rm_read(size), cnt, size);
        x86_rm_write(size, res);
    }
    else if op == 0xc3 { x86_rip = x86_pop(); return; }
    else if op == 0xc2 { i64 n = x86_fetch16(); x86_rip = x86_pop(); x86_r[4] += n; return; }
    else if op == 0xc6 { x86_modrm(1); x86_rm_write(1, x86_fetch8()); }
    else if op == 0xc7 { i64 immsz = 4; if sz == 2 { immsz = 2; } x86_modrm(immsz); x86_rm_write(sz, x86_fetch_imm(sz)); }
    else if op == 0xc9 { x86_r[4] = x86_r[5]; x86_r[5] = x86_pop(); }
    else if op == 0xcc { x86_fault("int3"); }
    else if op == 0xe8 { i64 d = x86_sx(x86_fetch32(), 4); x86_push(x86_pc); x86_pc += d; }
    else if op == 0xe9 { i64 d = x86_sx(x86_fetch32(), 4); x86_pc += d; }
    else if op == 0xeb { i64 d = x86_sx(x86_fetch8(), 1); x86_pc += d; }
    else if op == 0xf4 { x86_running = 0; }
    else if op == 0xf5 { x86_cf = 1 - x86_cf; }
    else if op == 0xf8 { x86_cf = 0; }
    else if op == 0xf9 { x86_cf = 1; }
    else if op == 0xfc { x86_df = 0; }
    else if op == 0xfd { x86_df = 1; }
    else if op == 0xf6 || op == 0xf7 {
        i64 size = sz; if op == 0xf6 { size = 1; }
        i64 immsz = 0;
        i64 m0 = x86_rd8(x86_pc);
        if ((m0 >> 3) & 7) < 2 { immsz = size; if immsz == 8 { immsz = 4; } }
        x86_modrm(immsz);
        i64 g = x86_mdreg & 7;
        i64 m = x86_mask_of(size);
        if g < 2 { x86_alu(4, x86_rm_read(size), x86_fetch_imm(size), size); }
        else if g == 2 { x86_rm_write(size, ~x86_rm_read(size)); }
        else if g == 3 {
            i64 v = x86_rm_read(size);
            i64 res = x86_alu(5, 0, v, size);
            x86_cf = 0; if (v & m) != 0 { x86_cf = 1; }
            x86_rm_write(size, res);
        }
        else if g == 4 || g == 5 {                              // mul, imul (one operand)
            i64 src = x86_rm_read(size);
            if g == 5 { src = x86_sx(src, size); }
            i64 a = x86_getr(0, size, x86_rex);
            if g == 5 { a = x86_sx(a, size); }
            i64 lo = a * src;
            i64 hi = 0;
            if size == 8 { if g == 4 { hi = x86_mulhi_u(a, src); } else { hi = x86_mulhi_s(a, src); } }
            if size == 1 { x86_setr(0, 2, lo, 0); }
            else if size == 2 { x86_setr(0, 2, lo, 0); x86_setr(2, 2, x86_shr(lo, 16), 0); }
            else if size == 4 { x86_r[0] = lo & 0xffffffff; x86_r[2] = x86_shr(lo, 32) & 0xffffffff; }
            else { x86_r[0] = lo; x86_r[2] = hi; }
            x86_cf = 0;
            if g == 4 { if size == 8 { if hi != 0 { x86_cf = 1; } } else if (x86_shr(lo, size * 8) & x86_mask_of(size)) != 0 { x86_cf = 1; } }
            else { if size == 8 { if hi != (lo >> 63) { x86_cf = 1; } } else if lo != x86_sx(lo, size) { x86_cf = 1; } }
            x86_of = x86_cf;
        }
        else {                                                  // div, idiv
            i64 src = x86_rm_read(size);
            if g == 7 { src = x86_sx(src, size); }
            if src == 0 { x86_fault("division by zero"); return; }
            if size == 1 {
                i64 dividend = x86_r[0] & 0xffff;
                if g == 7 { dividend = x86_sx(dividend, 2); }
                i64 q = dividend / src; i64 rm = dividend % src;
                x86_setr(0, 1, q, 0); x86_setr(4, 1, rm, 0);            // al, ah
                x86_r[0] = (x86_r[0] & ~0xffff) | (q & 255) | ((rm & 255) << 8);
            } else if size == 2 {
                i64 dividend = ((x86_r[2] & 0xffff) << 16) | (x86_r[0] & 0xffff);
                if g == 7 { dividend = x86_sx(dividend, 4); }
                i64 q = dividend / src; i64 rm = dividend % src;
                x86_setr(0, 2, q, 0); x86_setr(2, 2, rm, 0);
            } else if size == 4 {
                if g == 7 {
                    i64 dividend = (x86_sx(x86_r[2], 4) << 32) | (x86_r[0] & 0xffffffff);
                    i64 q = dividend / src; i64 rm = dividend % src;
                    x86_r[0] = q & 0xffffffff; x86_r[2] = rm & 0xffffffff;
                } else {
                    x86_udiv128(0, ((x86_r[2] & 0xffffffff) << 32) | (x86_r[0] & 0xffffffff), src & 0xffffffff);
                    x86_r[0] = x86_q128 & 0xffffffff; x86_r[2] = x86_rem128 & 0xffffffff;
                }
            } else {
                if g == 7 {
                    if x86_r[2] == (x86_r[0] >> 63) { i64 q = x86_r[0] / src; i64 rm = x86_r[0] % src; x86_r[0] = q; x86_r[2] = rm; }
                    else { x86_fault("idiv of a 128 bit dividend is not implemented"); }
                } else {
                    x86_udiv128(x86_r[2], x86_r[0], src);
                    x86_r[0] = x86_q128; x86_r[2] = x86_rem128;
                }
            }
        }
    }
    else if op == 0xfe || op == 0xff {
        i64 size = sz; if op == 0xfe { size = 1; }
        x86_modrm(0);
        i64 g = x86_mdreg & 7;
        if g < 2 {                                              // inc, dec: the carry flag stays
            i64 c = x86_cf;
            i64 res = x86_alu(0, x86_rm_read(size), 1, size);
            if g == 1 { res = x86_alu(5, x86_rm_read(size), 1, size); }
            x86_cf = c;
            x86_rm_write(size, res);
        }
        else if g == 2 { i64 t = x86_rm_read(8); x86_push(x86_pc); x86_pc = t; }
        else if g == 4 { x86_pc = x86_rm_read(8); }
        else if g == 6 { x86_push(x86_rm_read(8)); }
        else { x86_unknown(op, g); }
    }
    else if op == 0x0f {
        i64 op2 = x86_fetch8();
        if x86_want_count == 1 { x86_ops[256 + op2] += 1; }
        if op2 == 0x05 {
            xt_switched = 0;
            i64 srv = x86_do_syscall();
            if xt_switched == 1 { xt_switched = 0; }                                         // the thread changed: the registers (and the result) are those of the new thread
            else { x86_r[0] = srv; x86_r[1] = x86_pc; x86_r[11] = (x86_cf) | (x86_pf << 2) | (x86_af << 4) | (x86_zf << 6) | (x86_sf << 7) | 0x202; }
            if x86_sig_watch != 0 { x86_sig_poll(); }
            if x86_sig_pending != 0 && x86_running == 1 { x86_rip = x86_pc; x86_sig_dispatch(); x86_pc = x86_rip; }       // a signal that is pending is told now (the next instruction boundary)
        }
        else if op2 == 0x0b { x86_fault("ud2"); }
        else if op2 == 0x1f || op2 == 0x1e || op2 == 0x18 { x86_modrm(0); }
        else if op2 >= 0x40 && op2 <= 0x4f { x86_modrm(0); i64 v = x86_rm_read(sz); if x86_cond(op2 & 15) { x86_setr(x86_mdreg, sz, v, x86_rex); } else if sz == 4 { x86_r[x86_mdreg] = x86_r[x86_mdreg] & 0xffffffff; } }
        else if op2 >= 0x80 && op2 <= 0x8f { i64 d = x86_sx(x86_fetch32(), 4); if x86_cond(op2 & 15) { x86_pc += d; } }
        else if op2 >= 0x90 && op2 <= 0x9f { x86_modrm(0); i64 v = 0; if x86_cond(op2 & 15) { v = 1; } x86_rm_write(1, v); }
        else if op2 == 0xa2 {                                   // cpuid: a plain x86_64 with SSE2
            i64 leaf = x86_r[0] & 0xffffffff;
            if leaf == 0 { x86_r[0] = 1; x86_r[3] = 0x756e6547; x86_r[2] = 0x49656e69; x86_r[1] = 0x6c65746e; }
            else if leaf == 1 { x86_r[0] = 0x000306a9; x86_r[3] = 0; x86_r[1] = x86_cpuid_ecx1(); x86_r[2] = (1 << 0) | (1 << 8) | (1 << 15) | (1 << 25) | (1 << 26); }
            else if leaf == 7 && (x86_r[1] & 0xffffffff) == 0 { x86_r[0] = 0; x86_r[3] = x86_cpuid_ebx7(); x86_r[1] = 0; x86_r[2] = 0; }
            else { x86_r[0] = 0; x86_r[3] = 0; x86_r[1] = 0; x86_r[2] = 0; }
        }
        else if op2 == 0xaf { x86_modrm(0); i64 a = x86_sx(x86_getr(x86_mdreg, sz, x86_rex), sz); i64 b = x86_sx(x86_rm_read(sz), sz); i64 res = a * b; x86_cf = 0;
            if sz == 8 { if x86_mulhi_s(a, b) != (res >> 63) { x86_cf = 1; } } else if res != x86_sx(res, sz) { x86_cf = 1; } x86_of = x86_cf; x86_setr(x86_mdreg, sz, res, x86_rex); }
        else if op2 == 0xb6 { x86_modrm(0); x86_setr(x86_mdreg, sz, x86_rm_read(1), x86_rex); }
        else if op2 == 0xb7 { x86_modrm(0); x86_setr(x86_mdreg, sz, x86_rm_read(2), x86_rex); }
        else if op2 == 0xbe { x86_modrm(0); x86_setr(x86_mdreg, sz, x86_sx(x86_rm_read(1), 1), x86_rex); }
        else if op2 == 0xbf { x86_modrm(0); x86_setr(x86_mdreg, sz, x86_sx(x86_rm_read(2), 2), x86_rex); }
        else if op2 == 0xbc || op2 == 0xbd {                    // bsf, bsr (with F3: tzcnt, lzcnt)
            x86_modrm(0);
            i64 v = x86_rm_read(sz) & x86_mask_of(sz);
            i64 bits = sz * 8;
            if v == 0 {
                x86_zf = 1;
                if x86_pfxf3 == 1 { x86_cf = 1; x86_setr(x86_mdreg, sz, bits, x86_rex); } else { x86_cf = 0; }
            } else {
                x86_zf = 0; x86_cf = 0;
                i64 idx = 0;
                if op2 == 0xbc { while ((v >> idx) & 1) == 0 { idx += 1; } }
                else { idx = bits - 1; while ((x86_shr(v, idx)) & 1) == 0 { idx -= 1; } }
                if x86_pfxf3 == 1 && op2 == 0xbd { idx = bits - 1 - idx; }
                x86_setr(x86_mdreg, sz, idx, x86_rex);
            }
        }
        else if op2 >= 0xc8 && op2 <= 0xcf {                    // bswap
            i64 n = (op2 & 7) | (x86_rexb << 3);
            i64 v = x86_r[n]; i64 res = 0;
            i64 bytes = 4; if x86_rexw == 1 { bytes = 8; }
            for i in 0..bytes { res = (res << 8) | (v & 255); v = x86_shr(v, 8); }
            x86_r[n] = res;
        }
        else if op2 == 0xb0 || op2 == 0xb1 {                    // cmpxchg
            i64 size = sz; if op2 == 0xb0 { size = 1; }
            x86_modrm(0);
            i64 cur = x86_rm_read(size);
            x86_alu(7, x86_getr(0, size, x86_rex), cur, size);
            if x86_zf == 1 { x86_rm_write(size, x86_getr(x86_mdreg, size, x86_rex)); } else { x86_setr(0, size, cur, x86_rex); }
        }
        else if op2 == 0xc0 || op2 == 0xc1 {                    // xadd
            i64 size = sz; if op2 == 0xc0 { size = 1; }
            x86_modrm(0);
            i64 a = x86_rm_read(size); i64 b = x86_getr(x86_mdreg, size, x86_rex);
            i64 res = x86_alu(0, a, b, size);
            x86_setr(x86_mdreg, size, a, x86_rex);
            x86_rm_write(size, res);
        }
        else if op2 == 0xa3 || op2 == 0xab || op2 == 0xb3 || op2 == 0xbb || op2 == 0xba {   // bt, bts, btr, btc
            i64 immsz = 0; if op2 == 0xba { immsz = 1; }
            x86_modrm(immsz);
            i64 bit = 0;
            i64 kind = 0;
            if op2 == 0xba { bit = x86_fetch8(); kind = (x86_mdreg & 7) - 4; }
            else { bit = x86_getr(x86_mdreg, sz, x86_rex); if op2 == 0xab { kind = 1; } else if op2 == 0xb3 { kind = 2; } else if op2 == 0xbb { kind = 3; } }
            i64 bits = sz * 8;
            bit = bit % bits;
            i64 v = x86_rm_read(sz);
            x86_cf = x86_shr(v, bit) & 1;
            if kind == 1 { x86_rm_write(sz, v | (1 << bit)); }
            else if kind == 2 { x86_rm_write(sz, v & ~(1 << bit)); }
            else if kind == 3 { x86_rm_write(sz, v xor (1 << bit)); }
        }
        else if op2 == 0xa4 || op2 == 0xa5 || op2 == 0xac || op2 == 0xad {               // shld, shrd
            i64 immsz = 0; if (op2 & 1) == 0 { immsz = 1; }
            x86_modrm(immsz);
            i64 cnt = 0;
            if (op2 & 1) == 0 { cnt = x86_fetch8(); } else { cnt = x86_r[1] & 255; }
            i64 bits = sz * 8;
            if sz == 8 { cnt = cnt & 63; } else { cnt = cnt & 31; }
            if cnt != 0 {
                i64 dst = x86_rm_read(sz) & x86_mask_of(sz);
                i64 src = x86_getr(x86_mdreg, sz, x86_rex);
                i64 res = 0;
                if op2 < 0xa8 { res = ((dst << cnt) | x86_shr(src & x86_mask_of(sz), bits - cnt)) & x86_mask_of(sz); x86_cf = x86_shr(dst, bits - cnt) & 1; }
                else { res = (x86_shr(dst, cnt) | (src << (bits - cnt))) & x86_mask_of(sz); x86_cf = x86_shr(dst, cnt - 1) & 1; }
                x86_flags_zsp(res, sz);
                x86_rm_write(sz, res);
            }
        }
        else if op2 == 0xae { x86_modrm(0); if x86_ismem == 1 { if (x86_mdreg & 7) == 3 { x86_wr(x86_ea, 4, 0x1f80); } } }       // fences (no operand), ldmxcsr, stmxcsr
        else if op2 == 0xe7 || op2 == 0x2b { x86_modrm(0); x86_wr(x86_ea, 8, x86_xl[x86_mdreg]); x86_wr(x86_ea + 8, 8, x86_xh[x86_mdreg]); }       // non-temporal stores
        else if op2 == 0x3a { i64 save3a = x86_pc; if !x86_op_3a() { x86_pc = save3a; if !x86_extra_3a(sz) { x86_unknown(op, op2); } } }
        else if op2 == 0x38 { i64 save38 = x86_pc; if !x86_op_38() { x86_pc = save38; if !x86_extra_38(sz) { x86_unknown(op, op2); } } }
        else if op2 == 0x31 {                                  // rdtsc: the clock of the host in nanoseconds (it only has to go forward)
            i64 tsv[2];
            Sys::clock_gettime(1, @tsv);
            i64 tick = tsv[0] * 1000000000 + tsv[1];
            x86_r[0] = tick & 0xffffffff; x86_r[2] = x86_shr(tick, 32) & 0xffffffff;
        }
        else if op2 == 0xb8 && x86_pfxf3 == 1 {                 // popcnt
            x86_modrm(0);
            i64 pv = x86_rm_read(sz);
            if sz == 4 { pv = pv & 0xffffffff; } else if sz == 2 { pv = pv & 65535; }
            i64 pc = x86_popcount(pv);
            x86_setr(x86_mdreg, sz, pc, x86_rex);
            x86_cf = 0; x86_sf = 0; x86_of = 0; x86_pf = 0; x86_af = 0;
            if pv == 0 { x86_zf = 1; } else { x86_zf = 0; }
        }
        else if x86_sse_op(op2) { }
        else if x86_simd_op(op2) { }
        else { if !x86_extra_op(op, op2, sz) { x86_unknown(op, op2); } }
    }
    else { if !x86_extra_op(op, 0, sz) { x86_unknown(op, 0); } }
    if x86_running == 1 { x86_rip = x86_pc; }
}

i64 x86_load_elf(String path, String[] args, i64 first_arg) {
    Result<String, Error> rr = Fs::read_bytes(path);
    if rr.is_err() { jerr << host_prefix() << "cannot read " << path << "\n"; return 0; }
    String f = rr.unwrap();
    if f.len < 64 || (f[0] & 255) != 0x7f || f[1] != 'E' || f[2] != 'L' || f[3] != 'F' { jerr << host_prefix() << path << " is not an ELF file\n"; return 0; }
    if (f[4] & 255) != 2 { jerr << host_prefix() << path << " is a 32 bit program; simucli runs 64 bit ones\n"; return 0; }
    i64 machine = ((f[19] & 255) << 8) | (f[18] & 255);
    if machine != 0x3e { jerr << host_prefix() << path << " is not an x86-64 program (the machine number of its header is " << machine << ")\n"; return 0; }
    i64 etype = ((f[17] & 255) << 8) | (f[16] & 255);
    if etype != 2 {
        jerr << host_prefix() << path << " is a dynamic or position independent program (it needs a loader and libraries); simucli runs static ones.\n";
        jerr << "      Make one with:  clang -static -no-pie -nostdlib ...   (or a program of jexcmp)\n";
        return 0;
    }
    i64 entry = 0;
    for i in 0..8 { entry = entry | ((f[24 + i] & 255) << (8 * i)); }
    i64 phoff = 0;
    for i in 0..8 { phoff = phoff | ((f[32 + i] & 255) << (8 * i)); }
    i64 phnum = ((f[57] & 255) << 8) | (f[56] & 255);
    i64 phent = ((f[55] & 255) << 8) | (f[54] & 255);
    i64 top = 0;
    x86_prot_reset();                                                        // a new program: the page rights of the old one are gone
    i64 ro_at[16]; i64 ro_end[16]; i64 ro_n = 0;                            // the segments that are read only (no PF_W, and no PF_X: the code is not looked at)
    i64 rw_at[16]; i64 rw_end[16]; i64 rw_n = 0;
    for p in 0..phnum {
        i64 o = phoff + p * phent;
        i64 ptype = (f[o] & 255) | ((f[o + 1] & 255) << 8) | ((f[o + 2] & 255) << 16) | ((f[o + 3] & 255) << 24);
        if ptype != 1 { continue; }
        i64 off = 0; i64 vaddr = 0; i64 filesz = 0; i64 memsz = 0;
        for i in 0..8 {
            off = off | ((f[o + 8 + i] & 255) << (8 * i));
            vaddr = vaddr | ((f[o + 16 + i] & 255) << (8 * i));
            filesz = filesz | ((f[o + 32 + i] & 255) << (8 * i));
            memsz = memsz | ((f[o + 40 + i] & 255) << (8 * i));
        }
        if vaddr < 0 || vaddr + memsz > x86_gsize / 2 { jerr << host_prefix() << "a segment is outside the guest memory (0x" << tohex(vaddr) << ")\n"; return 0; }
        for i in 0..filesz { x86_gm[vaddr + i] = f[off + i]; }
        if vaddr + memsz > top { top = vaddr + memsz; }
        i64 pflags = (f[o + 4] & 255) | ((f[o + 5] & 255) << 8);
        if (pflags & 3) == 0 { if ro_n < 16 { ro_at[ro_n] = vaddr; ro_end[ro_n] = vaddr + memsz; ro_n += 1; } }       // PF_R only: PF_X is 1, PF_W is 2
        else if rw_n < 16 { rw_at[rw_n] = vaddr; rw_end[rw_n] = vaddr + memsz; rw_n += 1; }
    }
    for r in 0..ro_n {                                                       // a page that holds a part of another segment stays plain
        for pg in (ro_at[r] >> 12)..((ro_end[r] + 4095) >> 12) {
            bool shared = false;
            for w in 0..rw_n { if pg * 4096 < rw_end[w] && pg * 4096 + 4096 > rw_at[w] { shared = true; } }
            if !shared && pg > 0 { x86_prot_set(pg * 4096, 4096, 2); }
        }
    }
    x86_brk_start = (top + 4095) & ~4095;
    x86_brk_cur = x86_brk_start;
    x86_mmap_next = x86_gsize / 2;
    x86_mmap_base = x86_mmap_next;
    x86_fr_n = 0; x86_rs_n = 0;
    // the stack: the strings, then argc, argv, envp, auxv
    i64 sp = x86_gsize - 4096;
    i64 n = args.len - first_arg;
    i64[] ptrs = arr(8);
    for i in 0..n {
        String s = args[first_arg + i];
        sp -= s.len + 1;
        for k in 0..s.len { x86_gm[sp + k] = s[k]; }
        x86_gm[sp + s.len] = 0;
        ptrs.push(sp);
    }
    i64[] eptrs = arr(8);
    if x86_pass_env {
        i64 ne = 0;
        while Sys::arg(Sys::argc() + 1 + ne) != null && ne < 200 {
            String e = "";
            e.append((char^)Sys::arg(Sys::argc() + 1 + ne));
            sp -= e.len + 1;
            for k in 0..e.len { x86_gm[sp + k] = e[k]; }
            x86_gm[sp + e.len] = 0;
            eptrs.push(sp);
            ne += 1;
        }
    }
    sp -= 16;
    i64 rnd = sp;
    for k in 0..16 { x86_gm[rnd + k] = (char)(k * 11 + 7); }
    sp = sp & ~15;
    i64 words = 1 + n + 1 + eptrs.len + 1 + 6;              // argc, argv, NULL, envp, NULL, three auxv pairs
    if (words & 1) == 1 { sp -= 8; }
    sp -= words * 8;
    i64 w = sp;
    x86_wr(w, 8, n); w += 8;
    for i in 0..n { x86_wr(w, 8, ptrs[i]); w += 8; }
    x86_wr(w, 8, 0); w += 8;
    for i in 0..eptrs.len { x86_wr(w, 8, eptrs[i]); w += 8; }
    x86_wr(w, 8, 0); w += 8;                                     // the end of envp
    x86_wr(w, 8, 6); x86_wr(w + 8, 8, 4096); w += 16;                // AT_PAGESZ
    x86_wr(w, 8, 25); x86_wr(w + 8, 8, rnd); w += 16;                // AT_RANDOM
    x86_wr(w, 8, 0); x86_wr(w + 8, 8, 0);                            // AT_NULL
    x86_r[4] = sp;
    x86_rip = entry;
    return 1;
}

String x86_kind_name(i64 k) {
    if k == 0 { return "read memory"; }
    if k == 1 { return "write memory"; }
    if k == 2 { return "add, subtract"; }
    if k == 3 { return "compare"; }
    if k == 4 { return "and, or, xor"; }
    if k == 5 { return "shift, bits"; }
    if k == 6 { return "multiply"; }
    if k == 7 { return "divide"; }
    if k == 8 { return "copy, constant"; }
    if k == 9 { return "address"; }
    if k == 10 { return "branch (if)"; }
    if k == 11 { return "jump"; }
    if k == 12 { return "call"; }
    if k == 13 { return "return"; }
    if k == 14 { return "system call"; }
    if k == 15 { return "choose (select)"; }
    if k == 16 { return "stack push, pop"; }
    if k == 17 { return "floating, vector"; }
    if k == 19 { return "nothing (nop)"; }
    return "other";
}

// the kind of an x86-64 opcode (the table index of ops[]: 0..255, 256 + the second byte after 0F); a move is "copy" when the
// opcode alone cannot say whether memory is read or written
i64 x86_kind(i64 k) {
    if k >= 256 {
        i64 b = k - 256;
        if b >= 0x80 && b <= 0x8f { return 10; }
        if b >= 0x40 && b <= 0x4f { return 15; }
        if b >= 0x90 && b <= 0x9f { return 15; }
        if b == 0x05 { return 14; }
        if b == 0xaf { return 6; }
        if b == 0xb6 || b == 0xb7 || b == 0xbe || b == 0xbf { return 8; }
        if b >= 0x10 && b <= 0x7f { return 17; }
        if b >= 0xd0 { return 17; }
        return 18;
    }
    if k >= 0x38 && k <= 0x3d { return 3; }
    if k == 0x84 || k == 0x85 { return 3; }
    if k < 0x40 { i64 g = k >> 3; if g == 1 || g == 4 || g == 6 { return 4; } return 2; }
    if k >= 0x80 && k <= 0x83 { return 2; }
    if k >= 0x50 && k <= 0x5f || k == 0x68 || k == 0x6a || k == 0xc9 { return 16; }
    if k >= 0x70 && k <= 0x7f { return 10; }
    if k == 0x88 || k == 0x89 || k == 0xc6 || k == 0xc7 || k == 0x8a || k == 0x8b || k == 0x63 || k >= 0xb0 && k <= 0xbf { return 8; }
    if k == 0x8d { return 9; }
    if k == 0xe8 { return 12; }
    if k == 0xe9 || k == 0xeb { return 11; }
    if k == 0xc3 || k == 0xc2 { return 13; }
    if k == 0xc0 || k == 0xc1 || k >= 0xd0 && k <= 0xd3 { return 5; }
    if k == 0x69 || k == 0x6b || k == 0xf6 || k == 0xf7 { return 6; }
    return 18;
}


// ---------------------------------------------------------------- what simucli calls

// the memory of the guest and the program in it: 1 when it is loaded, 0 when it is not (the reason is said)
i64 x86_open(String path, String[] args, i64 first, bool with_env, i64 limit, bool counting, bool tracing) {
    x86_nullpage = 1;
    x86_pass_env = with_env;
    x86_g_min = 1 << 63;
    x86_ilimit = limit;
    if counting { x86_want_count = 1; }
    if tracing { x86_trace = 1; }
    x86_gsize = 1 << 31;                                           // 2 GiB of address space (only what is touched takes memory): the compiler itself has an image of 542 MB (upgrade 2026-12-20)
    x86_gm = (char^)Sys::mmap(x86_gsize);
    if x86_gm == null { x86_gsize = 1 << 30; x86_gm = (char^)Sys::mmap(x86_gsize); }
    if x86_gm == null { x86_gsize = 1 << 28; x86_gm = (char^)Sys::mmap(x86_gsize); }
    x86_glim = x86_gsize;
    if x86_gm == null { jerr << host_prefix() << "cannot get memory for the program (close apps: the phone is full)\n"; return 0; }
    Result<String, Error> pr = Fs::read_bytes(path);
    bool is_pe = false;
    String pdata = "";
    if pr.is_ok() { pdata = pr.unwrap(); is_pe = x86_os_knows(pdata); }
    if is_pe {
        String[] os_args = arr(8);
        for i = first + 1 < args.len; i++ { os_args.push(args[i] + ""); }
        x86_guest_fill();
        x86_os^.bind(@x86_guest);
        x86_os^.set_args(os_args);
        if x86_os^.load(path, pdata) == 0 { return 0; }
        x86_os_on = 0;
        if x86_os^.active() { x86_os_on = 1; }
        x86_os_hook = x86_os^.hook_address();
    } else {
        if x86_load_elf(path, args, first) == 0 { return 0; }
    }
    x86_running = 1;
    x86_exit_code = 0;
    return 1;
}

// one line of the trace: the address and the first 8 bytes of the instruction that is going to run
void x86_trace_line() {
    if x86_rip < 0 || x86_rip + 8 > x86_gsize { return; }
    String hex = "0123456789abcdef";
    String line = "0x" + tohex(x86_rip) + "  ";
    for k in 0..8 {
        i64 b = x86_gm[x86_rip + k] & 255;
        line = line + hex.slice(b >> 4, (b >> 4) + 1) + hex.slice(b & 15, (b & 15) + 1) + " ";
    }
    jerr << line << "\n";
}

// run until the program ends or the limit is reached. 0: it ended, 2: the limit
i64 x86_go() {
    i64 why = 0;
    std_sig_seen[2] = 0;
    Signal::watch(2);                                             // Ctrl-C stops the run (it does not end simucli)
    x86_in_go_set(1);
    while true {
        try {                                                     // a fault that the program handles throws out of the instruction (x86_fault): nothing of it is done, x86_rip is its place
            while x86_running == 1 {
                if (x86_icount & 1023) == 0 {
                    if std_sig_seen[2] == 1 && x86_sa_h[2] <= 1 { x86_running = 0; why = 3; break; }       // Ctrl-C ends the run unless the program handles SIGINT
                    if x86_sig_watch != 0 { x86_sig_poll(); if x86_sig_pending != 0 { x86_sig_dispatch(); } }
                }
                if x86_trace == 1 { x86_trace_line(); }
                if x86_os_on == 1 && x86_rip >= x86_os_hook && x86_rip < x86_os_hook + 4096 { x86_os^.call(); } else { x86_step(); }
                x86_icount += 1;
                if xt_n > 1 { x86_thr_tick(); }
                if x86_ilimit > 0 && x86_icount >= x86_ilimit { x86_running = 0; why = 2; }
            }
        } catch (e) {
            if x86_fault_sig == 0 { x86_in_go_set(0); throw e; }      // not a fault of the program
        }
        if x86_fault_sig != 0 && why == 0 {                       // a fault that the program handles: SIGSEGV with the address (code 1: the page is not there, 2: the rights say no)
            i64 fs = x86_fault_sig;
            x86_fault_sig = 0;
            x86_running = 1;
            i64 fc = x86_fault_code_take();
            x86_deliver(fs, fc, x86_fault_addr);
            continue;
        }
        break;
    }
    x86_in_go_set(0);
    Signal::restore(2);
    return why;
}

i64 x86_code() { return x86_exit_code; }
i64 x86_count() { return x86_icount; }

// the kinds of instructions, the most used first (simucli stats)
void x86_report_kinds() {
    i64 sum[20];
    for k in 0..20 { sum[k] = 0; }
    for k in 0..512 { sum[x86_kind(k)] += x86_ops[k]; }
    jerr << "what the program did (share of its instructions):\n";
    i64 all = x86_icount; if all < 1 { all = 1; }
    for rank in 0..20 {
        i64 best = -1; i64 bc = 0;
        for k in 0..20 { if sum[k] > bc { bc = sum[k]; best = k; } }
        if best < 0 { break; }
        i64 pm = bc * 1000 / all;
        String bar = "";
        for i in 0..(int)(pm / 40) { bar = bar + "#"; }
        jerr << padl(stg(pm / 10) + "." + stg(pm % 10), 6) << " %  " << padl(stg(bc), 10) << "  " << x86_kind_name(best) << "  " << bar << "\n";
        sum[best] = 0;
    }
}

// the opcodes that ran most (simucli run --count)
void x86_report_ops() {
    jerr << host_prefix() << x86_icount << " instructions\n";
    for rank in 0..12 {
        i64 best = -1; i64 bc = 0;
        for k in 0..512 { if x86_ops[k] > bc { bc = x86_ops[k]; best = k; } }
        if best < 0 { break; }
        String name = tohex(best);
        if best >= 256 { name = "0f " + tohex(best - 256); }
        jerr << "  " << padl(stg(bc), 12) << "  " << name << "\n";
        x86_ops[best] = 0;
    }
}

// the machine of an ELF file: 0x3e x86-64, 0xb7 ARM64, 0 when it is not an ELF file
i64 x86_machine_of(String path) {
    Result<String, Error> rr = Fs::read_bytes(path);
    if rr.is_err() { return 0; }
    String f = rr.unwrap();
    if x86_os_knows(f) { return 0x3e; }                          // a Windows program of x86-64 runs on this core too
    if f.len < 64 || (f[0] & 255) != 0x7f || f[1] != 'E' || f[2] != 'L' || f[3] != 'F' { return 0; }
    return ((f[19] & 255) << 8) | (f[18] & 255);
}

char^ x86_prot;                     // one byte for each page of 4096 bytes: 1 no read (PROT_NONE), 2 no write (a read-only page); 0 for the plain pages (nearly all)
i64 x86_prot_n;                     // how many pages have a mark
i64 x86_fault_code;                 // si_code of the fault that the program handles: 1 the page is not there, 2 the page is there but the rights say no
i64 x86_in_go;                      // 1 while x86_go runs (its try catches the throw of a fault)
// (these are declared here, at the end of the file, and used from the hot part only through the small functions below)
void x86_in_go_set(i64 v) { x86_in_go = v; }
void x86_fault_throw() { if x86_in_go == 1 { throw "a fault of the program"; } }
i64 x86_fault_code_take() { i64 c = x86_fault_code; x86_fault_code = 1; if c == 0 { c = 1; } return c; }
void x86_prot_reset() { if x86_prot_n != 0 { x86_prot_set(0, x86_gsize, 0); } x86_fault_code = 1; }
void x86_prot_release(i64 at, i64 len) { if x86_prot_n != 0 { x86_prot_set(at, len, 0); } }
// page rights (mprotect, mmap with a protection, a segment of an ELF file without PF_W): the marks are looked at only when some page has one (x86_prot_n)
void x86_prot_set(i64 at, i64 len, i64 mark) {
    if at < 0 || len <= 0 || at + len > x86_gsize { return; }
    if x86_prot == null {
        if mark == 0 { return; }
        x86_prot = (char^)Sys::mmap(x86_gsize / 4096);
        if x86_prot == null { return; }
    }
    i64 p0 = at >> 12;
    i64 p1 = (at + len + 4095) >> 12;
    for p in p0..p1 {
        i64 old = x86_prot[p] & 255;
        if old == 0 && mark != 0 { x86_prot_n += 1; }
        if old != 0 && mark == 0 { x86_prot_n -= 1; }
        x86_prot[p] = (char)mark;
    }
    if x86_prot_n != 0 { x86_glim = 0; } else { x86_glim = x86_gsize; }
}
// the mark of a page from the rights of mprotect / mmap: PROT_READ 1, PROT_WRITE 2 (PROT_NONE 0: neither)
i64 x86_prot_mark(i64 prot) {
    if (prot & 3) == 0 { return 1; }
    if (prot & 2) == 0 { return 2; }
    return 0;
}
// the slow way of an access (an address outside the memory, the null page, or a page with a mark): true when the access is a fault (reported), false when it may go on
bool x86_chk(i64 a, i64 sz, i64 write) {
    if a < 0 || a + sz > x86_gsize || (a < 4096 && x86_nullpage == 1) {
        x86_fault_addr = a;
        if write == 1 { x86_fault("write outside the memory (" + tohex(a) + ")"); } else { x86_fault("read outside the memory (" + tohex(a) + ")"); }
        return true;
    }
    if x86_prot_n != 0 && x86_prot_bad(a, sz, write) { return true; }
    return false;
}
// true (and the fault) when the access is against the rights of a page
bool x86_prot_bad(i64 a, i64 sz, i64 write) {
    i64 p0 = a >> 12;
    i64 p1 = (a + sz - 1) >> 12;
    for p in p0..p1 + 1 {
        i64 m = x86_prot[p] & 255;
        if m == 0 { continue; }
        if (m & 1) != 0 || (write == 1 && (m & 2) != 0) {
            x86_fault_addr = a; x86_fault_code = 2;
            if write == 1 { x86_fault("write to a page that is not writable (" + tohex(a) + ")"); } else { x86_fault("read of a page that is not readable (" + tohex(a) + ")"); }
            return true;
        }
    }
    return false;
}
i64 x86_rd8_slow(i64 a) { if x86_chk(a, 1, 0) { return 0; } return x86_gm[a] & 255; }
void x86_wr8_slow(i64 a, i64 v) { if x86_chk(a, 1, 1) { return; } x86_gm[a] = (char)(v & 255); }
i64 x86_rd_slow(i64 a, i64 sz) {
    if x86_chk(a, sz, 0) { return 0; }
    i64 v = 0;
    i64 i = sz - 1;
    while i >= 0 { v = (v << 8) | (x86_gm[a + i] & 255); i -= 1; }
    return v;
}
void x86_wr_slow(i64 a, i64 sz, i64 v) {
    if x86_chk(a, sz, 1) { return; }
    for i in 0..sz { x86_gm[a + i] = (char)(v & 255); v = v >> 8; }
}

// ---------- --trace-syscalls (simucli run --trace-syscalls PROG): one line on stderr for each system call of a Linux program: its name, the first six arguments, the result
i64 x86_tsys;
void x86_tsys_set(i64 v) { x86_tsys = v; }
bool x86_tsys_on() { return x86_tsys == 1; }
String x86_sysname(i64 n) {
    String t = "0 read 1 write 2 open 3 close 4 stat 5 fstat 6 lstat 7 poll 8 lseek 9 mmap 10 mprotect 11 munmap 12 brk 13 rt_sigaction 14 rt_sigprocmask 15 rt_sigreturn 16 ioctl 17 pread64 18 pwrite64 19 readv 20 writev 21 access 22 pipe 23 select 24 sched_yield 25 mremap 28 madvise 32 dup 33 dup2 35 nanosleep 39 getpid 41 socket 42 connect 43 accept 44 sendto 45 recvfrom 48 shutdown 49 bind 50 listen 53 socketpair 56 clone 57 fork 58 vfork 59 execve 60 exit 61 wait4 62 kill 63 uname 72 fcntl 78 getdents 79 getcwd 80 chdir 82 rename 83 mkdir 84 rmdir 87 unlink 89 readlink 96 gettimeofday 97 getrlimit 102 getuid 104 getgid 110 getppid 158 arch_prctl 186 gettid 200 tkill 201 time 202 futex 217 getdents64 218 set_tid_address 228 clock_gettime 230 clock_nanosleep 231 exit_group 234 tgkill 257 openat 262 newfstatat 263 unlinkat 269 faccessat 271 ppoll 288 accept4 293 pipe2 302 prlimit64 318 getrandom";
    String[] w = t.split(" ");
    String key = stg(n);
    for i in 0..w.len / 2 { if w[i * 2] == key { return w[i * 2 + 1] + ""; } }
    return "syscall_" + key;
}
i64 x86_syscall_traced() {
    i64 nr = x86_r[0];
    String line = "[" + x86_sysname(nr) + "(" + stg(x86_r[7]) + ", " + stg(x86_r[6]) + ", " + stg(x86_r[2]) + ", " + stg(x86_r[10]) + ", " + stg(x86_r[8]) + ", " + stg(x86_r[9]) + ")";
    i64 r = x86_do_syscall_real();
    jerr << line << " = " << r << "]\n";
    return r;
}

// ---------- instructions that were missing (SIM-CPU, group 1 without VEX): called only from the "unknown" paths of x86_step, so the usual path has no cost.
// What CPUID says: only what is there (a flag is added with its instructions)
i64 x86_cpuid_ecx1() { return 1 | (1 << 9) | (1 << 12) | (1 << 19) | (1 << 20) | (1 << 27) | (1 << 28) | (1 << 29) | (1 << 1) | (1 << 13) | (1 << 22) | (1 << 23) | (1 << 25) | (1 << 30); }       // SSE3, SSSE3, FMA, SSE4.1, SSE4.2, OSXSAVE, AVX, F16C, PCLMULQDQ, CX16 (cmpxchg16b), MOVBE, POPCNT, AES, RDRAND (no XSAVE bit: xsave / xrstor are not done)
i64 x86_cpuid_ebx7() { return (1 << 5) | (1 << 3) | (1 << 8) | (1 << 18) | (1 << 19) | (1 << 29); }      // AVX2, BMI1, BMI2, RDSEED, ADX, SHA
i64 x86_rnd_state;
i64 x86_rnd_next() {                                                                  // a fixed series (the same in every run: a test can rely on it); xorshift64*
    if x86_rnd_state == 0 { x86_rnd_state = 0x2545F4914F6CDD1D; }
    i64 x = x86_rnd_state;
    x = x xor (x << 13); x = x xor x86_shr(x, 7); x = x xor (x << 17);
    x86_rnd_state = x;
    return x;
}
i64 x86_crc32c(i64 crc, i64 v, i64 nbytes) {                                          // CRC32C (the polynomial 0x82F63B78, reflected), no inversion: as the instruction does
    i64 c = crc & 0xffffffff;
    for b in 0..nbytes {
        c = c xor (x86_shr(v, b * 8) & 255);
        for k in 0..8 { if (c & 1) != 0 { c = x86_shr(c, 1) xor 0x82F63B78; } else { c = x86_shr(c, 1); } }
    }
    return c & 0xffffffff;
}
i64 x86_bswap_n(i64 v, i64 n) {
    i64 r = 0;
    for b in 0..n { r = (r << 8) | (x86_shr(v, b * 8) & 255); }
    return r;
}
// op: the first byte, op2: the byte after 0F (0 for a one byte instruction). true when it is one of these
bool x86_extra_op(i64 op, i64 op2, i64 sz) {
    if op2 == 0 {
        if op == 0xc4 || op == 0xc5 { return x86_vex(op); }
        if op >= 0xd8 && op <= 0xdf { return x86_x87(op); }
        if op == 0x9f { i64 f = (x86_cf) | (x86_pf << 2) | (x86_af << 4) | (x86_zf << 6) | (x86_sf << 7) | 2; x86_r[0] = (x86_r[0] & ~0xff00) | (f << 8); return true; }      // lahf
        if op == 0x9e { i64 f = (x86_r[0] >> 8) & 255; x86_cf = f & 1; x86_pf = (f >> 2) & 1; x86_af = (f >> 4) & 1; x86_zf = (f >> 6) & 1; x86_sf = (f >> 7) & 1; return true; }       // sahf
        if op == 0xd7 { i64 b = x86_rd8(x86_r[3] + (x86_r[0] & 255)); x86_r[0] = (x86_r[0] & ~255) | b; return true; }                                                              // xlat
        return false;
    }
    if op2 == 0x01 {                                                       // xgetbv (0F 01 D0): XCR0 = x87 + SSE + AVX state, for ecx = 0
        i64 at = x86_pc; i64 m = x86_fetch8();
        if m == 0xd0 && (x86_r[1] & 0xffffffff) == 0 { x86_r[0] = 7; x86_r[2] = 0; return true; }
        x86_pc = at;
    }
    if op2 == 0x7c || op2 == 0x7d || op2 == 0xd0 || op2 == 0xf0 || op2 == 0x52 || op2 == 0x53 || op2 == 0xf7 { return x86_sse3_misc(op2); }
    if op2 == 0xc3 && x86_pfx66 == 0 && x86_pfxf2 == 0 && x86_pfxf3 == 0 {                // movnti [m], r
        x86_modrm(0);
        if x86_ismem == 0 { return false; }
        x86_wr(x86_ea, sz, x86_getr(x86_mdreg, sz, x86_rex));
        return true;
    }
    if op2 == 0xc7 {
        x86_modrm(0);
        i64 r = x86_mdreg & 7;
        if x86_ismem == 1 && r == 1 {                                                      // cmpxchg8b / cmpxchg16b
            if sz == 8 {
                i64 lo = x86_rd(x86_ea, 8); i64 hi = x86_rd(x86_ea + 8, 8);
                if lo == x86_r[0] && hi == x86_r[2] { x86_wr(x86_ea, 8, x86_r[3]); x86_wr(x86_ea + 8, 8, x86_r[1]); x86_zf = 1; }
                else { x86_r[0] = lo; x86_r[2] = hi; x86_zf = 0; }
            } else {
                i64 lo = x86_rd(x86_ea, 4); i64 hi = x86_rd(x86_ea + 4, 4);
                if lo == (x86_r[0] & 0xffffffff) && hi == (x86_r[2] & 0xffffffff) { x86_wr(x86_ea, 4, x86_r[3]); x86_wr(x86_ea + 4, 4, x86_r[1]); x86_zf = 1; }
                else { x86_r[0] = lo; x86_r[2] = hi; x86_zf = 0; }
            }
            return true;
        }
        if x86_ismem == 0 && (r == 6 || r == 7) && x86_pfxf3 == 0 {                        // rdrand (6), rdseed (7): a value and CF = 1
            i64 v = x86_rnd_next();
            x86_setr(x86_mdrm, sz, v, x86_rex);
            x86_cf = 1; x86_of = 0; x86_sf = 0; x86_zf = 0; x86_af = 0; x86_pf = 0;
            return true;
        }
        if x86_ismem == 0 && r == 7 && x86_pfxf3 == 1 { x86_setr(x86_mdrm, 8, Sys::getpid(), 0); return true; }          // rdpid (the number of the process stands for the processor id)
        return false;
    }
    if op2 == 0x01 {                                                                      // 0F 01 F9 = rdtscp (rdtsc, and ecx = 0)
        x86_modrm(0);
        if x86_ismem == 0 && x86_mdmod == 3 && (x86_mdreg & 7) == 7 && (x86_mdrm & 7) == 1 {
            i64 tsv[2];
            Sys::clock_gettime(1, @tsv);
            i64 tick = tsv[0] * 1000000000 + tsv[1];
            x86_r[0] = tick & 0xffffffff; x86_r[2] = x86_shr(tick, 32) & 0xffffffff; x86_r[1] = 0;
            return true;
        }
        return false;
    }
    if op2 == 0x0d { x86_modrm(0); return x86_ismem == 1; }                                // prefetch, prefetchw: nothing to do
    return false;
}
// 0F 38 xx that are not in x86_op_38: movbe (F0, F1), crc32 (F2 F0, F2 F1), adcx (66 F6), adox (F3 F6)
bool x86_extra_38(i64 sz) {
    i64 op3 = x86_fetch8();
    if (op3 == 0xf0 || op3 == 0xf1) && x86_pfxf2 == 1 {                                   // crc32 r32/r64, r/m8 (F0) or r/m16/32/64 (F1)
        x86_modrm(0);
        i64 n = 1;
        if op3 == 0xf1 { n = sz; }
        i64 src = x86_rm_read(n);
        i64 dsz = 4; if x86_rexw == 1 { dsz = 8; }
        i64 d = x86_crc32c(x86_getr(x86_mdreg, 4, x86_rex), src, n);
        x86_setr(x86_mdreg, dsz, d, x86_rex);
        return true;
    }
    if (op3 == 0xf0 || op3 == 0xf1) && x86_pfxf2 == 0 {                                   // movbe: load (F0) or store (F1), the bytes turned round
        x86_modrm(0);
        if x86_ismem == 0 { return false; }
        if op3 == 0xf0 { x86_setr(x86_mdreg, sz, x86_bswap_n(x86_rd(x86_ea, sz), sz), x86_rex); }
        else { x86_wr(x86_ea, sz, x86_bswap_n(x86_getr(x86_mdreg, sz, x86_rex), sz)); }
        return true;
    }
    if op3 == 0xf6 && (x86_pfx66 == 1 || x86_pfxf3 == 1) {                                // adcx (66): dst += src + CF, only CF changes; adox (F3): the same with OF
        x86_modrm(0);
        i64 a = x86_getr(x86_mdreg, sz, x86_rex);
        i64 b = x86_rm_read(sz);
        i64 cinp = 0;
        if x86_pfx66 == 1 { cinp = x86_cf; } else { cinp = x86_of; }
        i64 m = x86_mask_of(sz);
        i64 sum = (a + b + cinp) & m;
        bool carry = false;
        if sz == 8 {
            i64 s1 = a + b;
            carry = x86_ult(s1, a);
            if cinp == 1 { i64 s2 = s1 + 1; if x86_ult(s2, s1) { carry = true; } }
        } else { carry = ((a & m) + (b & m) + cinp) > m; }
        x86_setr(x86_mdreg, sz, sum, x86_rex);
        if x86_pfx66 == 1 { if carry { x86_cf = 1; } else { x86_cf = 0; } } else { if carry { x86_of = 1; } else { x86_of = 0; } }
        return true;
    }
    if x86_pfx66 == 0 && x86_pfxf2 == 0 && x86_pfxf3 == 0 && x86_sha_38(op3) { return true; }
    if x86_pfx66 == 1 && x86_aes_38(op3) { return true; }
    if x86_pfx66 == 1 && x86_sse4_38(op3) { return true; }
    return false;
}
bool x86_extra_3a(i64 sz) {
    i64 op3 = x86_fetch8();
    if x86_pfx66 == 0 && op3 == 0xcc { return x86_sha1rnds4(); }
    if x86_pfx66 == 1 { if x86_aes_3a(op3) { return true; } return x86_sse4_3a(op3); }
    return false;
}

// ---------- the VEX prefix (C4 / C5) and the BMI1 / BMI2 instructions on it (SIM-CPU group 1). The vector instructions on VEX (AVX, AVX2, FMA) come in their own step.
// the fields of the prefix, set by x86_vex_fields: map (1 = 0F, 2 = 0F 38, 3 = 0F 3A), W, L, vvvv (the register number, already turned round), pp (0 none, 1 = 66, 2 = F3, 3 = F2)
i64 x86_vx_map; i64 x86_vx_w; i64 x86_vx_l; i64 x86_vx_v; i64 x86_vx_pp;
void x86_vex_fields(i64 op) {
    i64 b1 = x86_fetch8();
    x86_rexr = ((b1 >> 7) & 1) xor 1;
    if op == 0xc5 {
        x86_rexx = 0; x86_rexb = 0; x86_vx_map = 1; x86_vx_w = 0;
        x86_vx_v = ((b1 >> 3) & 15) xor 15; x86_vx_l = (b1 >> 2) & 1; x86_vx_pp = b1 & 3;
    } else {
        x86_rexx = ((b1 >> 6) & 1) xor 1; x86_rexb = ((b1 >> 5) & 1) xor 1; x86_vx_map = b1 & 31;
        i64 b2 = x86_fetch8();
        x86_vx_w = (b2 >> 7) & 1; x86_vx_v = ((b2 >> 3) & 15) xor 15; x86_vx_l = (b2 >> 2) & 1; x86_vx_pp = b2 & 3;
    }
    x86_rexw = x86_vx_w;
    x86_rex = 1;                                                       // a byte register is never ah / ch / dh / bh under a prefix like REX
}
// result flags of the BMI instructions: ZF and SF from the result, CF as given, OF 0, AF and PF cleared
void x86_bmi_flags(i64 res, i64 sz, i64 cf) {
    i64 m = x86_mask_of(sz);
    res = res & m;
    x86_zf = 0; if res == 0 { x86_zf = 1; }
    x86_sf = 0; if (res & x86_sign_of(sz)) != 0 { x86_sf = 1; }
    x86_cf = cf; x86_of = 0; x86_af = 0; x86_pf = 0;
}
bool x86_vex(i64 op) {
    x86_vex_fields(op);
    i64 oc = x86_fetch8();
    i64 at_modrm = x86_pc;                                              // the place of the modrm byte: the BMI part and the AVX part both read it
    if x86_avx_op(oc) { return true; }
    x86_pc = at_modrm;
    i64 sz = 4; if x86_vx_w == 1 { sz = 8; }
    i64 m = x86_mask_of(sz);
    i64 bits = sz * 8;
    i64 vv = x86_r[x86_vx_v] & m;                                      // the register of the prefix (BMI instructions use general registers)
    if x86_vx_map == 2 {
        x86_modrm(0);
        i64 rm = x86_rm_read(sz);
        i64 g = x86_mdreg & 7;
        if oc == 0xf2 && x86_vx_pp == 0 {                              // andn: dst = ~vvvv & r/m
            i64 res = (~vv) & rm & m;
            x86_setr(x86_mdreg, sz, res, x86_rex); x86_bmi_flags(res, sz, 0); return true;
        }
        if oc == 0xf3 && x86_vx_pp == 0 && (g == 1 || g == 2 || g == 3) {                       // blsr (1), blsmsk (2), blsi (3): the result goes to vvvv
            i64 src = rm & m;
            i64 res = 0;
            i64 cf = 0;
            if g == 1 { res = src & (src - 1); if src == 0 { cf = 1; } }
            else if g == 2 { res = src xor (src - 1); if src == 0 { cf = 1; } }
            else { res = src & (0 - src); if src != 0 { cf = 1; } }
            res = res & m;
            x86_setr(x86_vx_v, sz, res, x86_rex); x86_bmi_flags(res, sz, cf);
            if g == 2 { x86_zf = 0; }                                  // blsmsk: ZF is 0
            return true;
        }
        if oc == 0xf5 && x86_vx_pp == 0 {                              // bzhi: the bits from the index up are cleared
            i64 idx = x86_r[x86_vx_v] & 255;
            i64 src = rm & m;
            i64 res = src;
            i64 cf = 0;
            if idx < bits { res = src & ((1 << idx) - 1); } else { cf = 1; }
            x86_setr(x86_mdreg, sz, res, x86_rex); x86_bmi_flags(res, sz, cf); return true;
        }
        if oc == 0xf5 && (x86_vx_pp == 2 || x86_vx_pp == 3) {          // pext (F3): the bits of vvvv that the mask r/m selects, packed low; pdep (F2): the low bits of vvvv spread to the places of the mask
            i64 res = 0;
            i64 k = 0;
            for b in 0..bits {
                if ((rm >> b) & 1) != 0 {
                    if x86_vx_pp == 2 { if ((vv >> b) & 1) != 0 { res = res | (1 << k); } }
                    else { if ((vv >> k) & 1) != 0 { res = res | (1 << b); } }
                    k += 1;
                }
            }
            x86_setr(x86_mdreg, sz, res & m, x86_rex); return true;
        }
        if oc == 0xf6 && x86_vx_pp == 3 {                              // mulx: edx/rdx * r/m, the high half to the register of modrm, the low half to vvvv; no flags
            i64 a = x86_r[2] & m;
            i64 lo = 0; i64 hi = 0;
            if sz == 8 { lo = a * rm; hi = x86_mulhi_u(a, rm); }
            else { i64 pr = (a & 0xffffffff) * (rm & 0xffffffff); lo = pr & 0xffffffff; hi = x86_shr(pr, 32) & 0xffffffff; }
            x86_setr(x86_vx_v, sz, lo, x86_rex); x86_setr(x86_mdreg, sz, hi, x86_rex); return true;
        }
        if oc == 0xf7 {
            if x86_vx_pp == 0 {                                        // bextr: start = vvvv[7:0], length = vvvv[15:8]
                i64 st = x86_r[x86_vx_v] & 255; i64 ln = (x86_r[x86_vx_v] >> 8) & 255;
                i64 src = rm & m;
                i64 res = 0;
                if st < bits { res = x86_shr(src, st); if ln < bits { res = res & ((1 << ln) - 1); } }
                res = res & m;
                x86_setr(x86_mdreg, sz, res, x86_rex); x86_bmi_flags(res, sz, 0); return true;
            }
            i64 cnt = x86_r[x86_vx_v] & (bits - 1);                    // shlx (66), sarx (F3), shrx (F2): no flags; the count is vvvv
            i64 res = 0;
            if x86_vx_pp == 1 { res = (rm << cnt) & m; }
            else if x86_vx_pp == 3 { res = x86_shr(rm & m, cnt) & m; }
            else { res = (x86_sx(rm, sz) >> cnt) & m; }
            x86_setr(x86_mdreg, sz, res, x86_rex); return true;
        }
        return false;
    }
    if x86_vx_map == 3 && oc == 0xf0 && x86_vx_pp == 3 {              // rorx r, r/m, imm8: no flags
        x86_modrm(1);
        i64 imm = x86_fetch8();
        i64 src = x86_rm_read(sz) & m;
        i64 c = imm & (bits - 1);
        i64 res = src;
        if c != 0 { res = (x86_shr(src, c) | (src << (bits - c))) & m; }
        x86_setr(x86_mdreg, sz, res, x86_rex); return true;
    }
    return false;
}

// ---------- SSE4.1 / SSE4.2 / SSSE3 rest (SIM-CPU group 4): the 128 bit register is a pair (x86_xl, x86_xh); a lane is taken and put by width
i64 x86_ln(i64 lo, i64 hi, i64 w, i64 k) {                               // lane k of w bytes, unsigned
    i64 per = 8 / w;
    i64 src = lo; i64 kk = k;
    if k >= per { src = hi; kk = k - per; }
    i64 v = x86_shr(src, kk * w * 8);
    if w < 8 { v = v & ((1 << (w * 8)) - 1); }
    return v;
}
i64 x86_lns(i64 lo, i64 hi, i64 w, i64 k) { return x86_sx(x86_ln(lo, hi, w, k), w); }   // signed
void x86_lnput(i64^ r, i64 w, i64 k, i64 v) {
    i64 per = 8 / w;
    i64 idx = 0; i64 kk = k;
    if k >= per { idx = 1; kk = k - per; }
    i64 sh = kk * w * 8;
    if w < 8 { i64 mk = ((1 << (w * 8)) - 1) << sh; r[idx] = (r[idx] & ~mk) | ((v << sh) & mk); } else { r[idx] = v; }
}
bool x86_sse4_38(i64 op3) {
    if op3 == 0x41 { return x86_phminpos(); }
    if op3 == 0x17 {                                                     // ptest
        x86_modrm(0);
        i64 s0 = x86_xm_lo(8); i64 s1 = x86_xm_hi(); i64 d0 = x86_xl[x86_mdreg]; i64 d1 = x86_xh[x86_mdreg];
        x86_zf = 0; if ((d0 & s0) | (d1 & s1)) == 0 { x86_zf = 1; }
        x86_cf = 0; if (((~d0) & s0) | ((~d1) & s1)) == 0 { x86_cf = 1; }
        x86_of = 0; x86_sf = 0; x86_af = 0; x86_pf = 0;
        return true;
    }
    if op3 == 0x2a { x86_modrm(0); if x86_ismem == 0 { return false; } x86_xl[x86_mdreg] = x86_rd(x86_ea, 8); x86_xh[x86_mdreg] = x86_rd(x86_ea + 8, 8); return true; }       // movntdqa
    bool known = (op3 >= 0x38 && op3 <= 0x3f) || op3 == 0x29 || op3 == 0x37 || op3 == 0x2b || op3 == 0x08 || op3 == 0x09 || op3 == 0x0a || op3 == 0x04 || op3 == 0x0b
        || op3 == 0x23 || op3 == 0x25 || op3 == 0x33 || op3 == 0x35 || op3 == 0x10 || op3 == 0x14 || op3 == 0x15 || op3 == 0x21 || op3 == 0x22 || op3 == 0x24 || op3 == 0x31 || op3 == 0x32 || op3 == 0x34;
    if !known { return false; }
    x86_modrm(0);
    i64 s0 = x86_xm_lo(8); i64 s1 = x86_xm_hi();
    i64 d0 = x86_xl[x86_mdreg]; i64 d1 = x86_xh[x86_mdreg];
    i64 r[2]; r[0] = 0; r[1] = 0;
    if op3 >= 0x38 && op3 <= 0x3f {                                      // pmin / pmax: 38 pminsb, 39 pminsd, 3a pminuw, 3b pminud, 3c pmaxsb, 3d pmaxsd, 3e pmaxuw, 3f pmaxud
        i64 w = 1; bool sg = true;
        i64 q = op3 & 3;
        if q == 1 { w = 4; } else if q == 2 { w = 2; sg = false; } else if q == 3 { w = 4; sg = false; }
        bool isMax = op3 >= 0x3c;
        for k in 0..(16 / w) {
            i64 a = 0; i64 b = 0;
            if sg { a = x86_lns(d0, d1, w, k); b = x86_lns(s0, s1, w, k); } else { a = x86_ln(d0, d1, w, k); b = x86_ln(s0, s1, w, k); }
            i64 v = a;
            if isMax { if b > a { v = b; } } else { if b < a { v = b; } }
            x86_lnput(@r[0], w, k, v);
        }
    } else if op3 == 0x29 || op3 == 0x37 {                                // pcmpeqq, pcmpgtq (signed)
        for k in 0..2 {
            i64 a = x86_lns(d0, d1, 8, k); i64 b = x86_lns(s0, s1, 8, k);
            bool t = false;
            if op3 == 0x29 { t = a == b; } else { t = a > b; }
            if t { x86_lnput(@r[0], 8, k, 0 - 1); }
        }
    } else if op3 == 0x2b {                                               // packusdw: the dwords of the destination then of the source, signed, to unsigned 16 bit with saturation
        for k in 0..8 {
            i64 v = 0;
            if k < 4 { v = x86_lns(d0, d1, 4, k); } else { v = x86_lns(s0, s1, 4, k - 4); }
            if v < 0 { v = 0; } if v > 65535 { v = 65535; }
            x86_lnput(@r[0], 2, k, v);
        }
    } else if op3 == 0x08 || op3 == 0x09 || op3 == 0x0a {                 // psignb, psignw, psignd
        i64 w = 1; if op3 == 0x09 { w = 2; } if op3 == 0x0a { w = 4; }
        for k in 0..(16 / w) {
            i64 a = x86_lns(d0, d1, w, k); i64 b = x86_lns(s0, s1, w, k);
            i64 v = a; if b < 0 { v = 0 - a; } else if b == 0 { v = 0; }
            x86_lnput(@r[0], w, k, v);
        }
    } else if op3 == 0x04 {                                               // pmaddubsw: unsigned bytes of the destination times signed bytes of the source, pairs added, saturated to 16 bit
        for k in 0..8 {
            i64 v = x86_ln(d0, d1, 1, 2 * k) * x86_lns(s0, s1, 1, 2 * k) + x86_ln(d0, d1, 1, 2 * k + 1) * x86_lns(s0, s1, 1, 2 * k + 1);
            if v > 32767 { v = 32767; } if v < 0 - 32768 { v = 0 - 32768; }
            x86_lnput(@r[0], 2, k, v);
        }
    } else if op3 == 0x0b {                                               // pmulhrsw: ((a * b >> 14) + 1) >> 1
        for k in 0..8 { i64 v = (((x86_lns(d0, d1, 2, k) * x86_lns(s0, s1, 2, k)) >> 14) + 1) >> 1; x86_lnput(@r[0], 2, k, v); }
    } else if op3 == 0x23 || op3 == 0x33 {                                // pmovsxwd, pmovzxwd: four words to four dwords
        for k in 0..4 { i64 v = x86_ln(s0, 0, 2, k); if op3 == 0x23 { v = x86_sx(v, 2); } x86_lnput(@r[0], 4, k, v); }
    } else if op3 == 0x21 || op3 == 0x31 {                                // pmovsxbd, pmovzxbd: four bytes to four dwords
        for k in 0..4 { i64 v = x86_ln(s0, 0, 1, k); if op3 == 0x21 { v = x86_sx(v, 1); } x86_lnput(@r[0], 4, k, v); }
    } else if op3 == 0x22 || op3 == 0x32 {                                // pmovsxbq, pmovzxbq: two bytes to two qwords
        for k in 0..2 { i64 v = x86_ln(s0, 0, 1, k); if op3 == 0x22 { v = x86_sx(v, 1); } x86_lnput(@r[0], 8, k, v); }
    } else if op3 == 0x24 || op3 == 0x34 {                                // pmovsxwq, pmovzxwq: two words to two qwords
        for k in 0..2 { i64 v = x86_ln(s0, 0, 2, k); if op3 == 0x24 { v = x86_sx(v, 2); } x86_lnput(@r[0], 8, k, v); }
    } else if op3 == 0x25 || op3 == 0x35 {                                // pmovsxdq, pmovzxdq: two dwords to two qwords
        for k in 0..2 { i64 v = x86_ln(s0, 0, 4, k); if op3 == 0x25 { v = x86_sx(v, 4); } x86_lnput(@r[0], 8, k, v); }
    } else {                                                              // pblendvb (10), blendvps (14), blendvpd (15): the mask is xmm0
        i64 m0 = x86_xl[0]; i64 m1 = x86_xh[0];
        i64 w = 1; if op3 == 0x14 { w = 4; } if op3 == 0x15 { w = 8; }
        for k in 0..(16 / w) {
            i64 top = (x86_ln(m0, m1, w, k) >> (w * 8 - 1)) & 1;
            i64 v = 0;
            if top == 1 { v = x86_ln(s0, s1, w, k); } else { v = x86_ln(d0, d1, w, k); }
            x86_lnput(@r[0], w, k, v);
        }
    }
    x86_xl[x86_mdreg] = r[0]; x86_xh[x86_mdreg] = r[1];
    return true;
}
bool x86_sse4_3a(i64 op3) {
    if op3 >= 0x60 && op3 <= 0x63 { return x86_pcmpstr(op3); }
    if op3 == 0x40 || op3 == 0x41 || op3 == 0x42 { return x86_dp_mpsad(op3); }
    bool known = op3 == 0x0f || op3 == 0x0e || op3 == 0x08 || op3 == 0x09 || op3 == 0x14 || op3 == 0x16 || op3 == 0x17 || op3 == 0x20 || op3 == 0x22 || op3 == 0x21;
    if !known { return false; }
    x86_modrm(1);
    i64 imm = x86_fetch8();
    i64 s0 = 0; i64 s1 = 0;
    if op3 <= 0x0f { s0 = x86_xm_lo(8); s1 = x86_xm_hi(); }
    i64 d0 = x86_xl[x86_mdreg]; i64 d1 = x86_xh[x86_mdreg];
    i64 r[2]; r[0] = d0; r[1] = d1;
    if op3 == 0x0f {                                                      // palignr: (destination : source) shifted right by imm bytes, the low 16 bytes
        for k in 0..16 {
            i64 j = k + imm;
            i64 v = 0;
            if j < 16 { v = x86_ln(s0, s1, 1, j); } else if j < 32 { v = x86_ln(d0, d1, 1, j - 16); }
            x86_lnput(@r[0], 1, k, v);
        }
    } else if op3 == 0x0e {                                               // pblendw: the words with a bit of imm come from the source
        for k in 0..8 { if ((imm >> k) & 1) != 0 { x86_lnput(@r[0], 2, k, x86_ln(s0, s1, 2, k)); } }
    } else if op3 == 0x08 || op3 == 0x09 {                                // roundps, roundpd
        if op3 == 0x08 { for k in 0..4 { double y = x86_round_d((double)x86_f32_of(x86_ln(s0, s1, 4, k)), imm); x86_lnput(@r[0], 4, k, x86_bits_of_f32((float)y)); } }
        else { for k in 0..2 { double y = x86_round_d(x86_f64_of(x86_ln(s0, s1, 8, k)), imm); x86_lnput(@r[0], 8, k, x86_bits_of_f64(y)); } }
    } else if op3 == 0x14 || op3 == 0x16 || op3 == 0x17 {                 // pextrb, pextrd / pextrq, extractps: from the xmm register (reg field) to r/m
        i64 w = 1; if op3 == 0x16 { w = 4; if x86_rexw == 1 { w = 8; } } if op3 == 0x17 { w = 4; }
        i64 per = 16 / w;
        i64 v = x86_ln(d0, d1, w, imm & (per - 1));
        if x86_ismem == 1 { x86_wr(x86_ea, w, v); } else { x86_setr(x86_mdrm, 4, v, x86_rex); if w == 8 { x86_setr(x86_mdrm, 8, v, x86_rex); } }
        return true;
    } else if op3 == 0x21 {                                               // insertps: imm bits 7:6 pick the source dword (a register: 0..3; memory: always the one dword), bits 5:4 the place, bits 3:0 zero the dwords
        i64 sd = 0;
        if x86_ismem == 1 { sd = x86_rd(x86_ea, 4); } else { sd = x86_ln(x86_xl[x86_mdrm], x86_xh[x86_mdrm], 4, (imm >> 6) & 3); }
        x86_lnput(@r[0], 4, (imm >> 4) & 3, sd);
        for k in 0..4 { if ((imm >> k) & 1) != 0 { x86_lnput(@r[0], 4, k, 0); } }
    } else {                                                              // pinsrb (20), pinsrd / pinsrq (22): a general register or memory into a lane
        i64 w = 1; if op3 == 0x22 { w = 4; if x86_rexw == 1 { w = 8; } }
        i64 v = 0;
        if x86_ismem == 1 { v = x86_rd(x86_ea, w); } else { v = x86_getr(x86_mdrm, 8, x86_rex); }
        x86_lnput(@r[0], w, imm & (16 / w - 1), v);
    }
    x86_xl[x86_mdreg] = r[0]; x86_xh[x86_mdreg] = r[1];
    return true;
}

// ---------- x87 (SIM-CPU group 3). The eight registers are doubles (53 bit numbers): the results of + - * / sqrt on numbers that a double holds exactly are the same as on a real x87 with 64 bit numbers;
// a result that needs more than 53 bits, and the series functions (fsin, fyl2x ...), can differ in the last bits (said in the docs). A number of 80 bits in memory (fld / fstp tbyte) is converted.
double x87_st[8];
i64 x87_top; i64 x87_valid;                                        // the register that is st(0), and which of the eight are not empty
i64 x87_c0; i64 x87_c1; i64 x87_c2; i64 x87_c3;                    // the condition codes of the status word
i64 x87_cw;                                                        // the control word (0x37f after fninit)
bool x87_inited;
void x87_init() { x87_top = 0; x87_valid = 0; x87_c0 = 0; x87_c1 = 0; x87_c2 = 0; x87_c3 = 0; x87_cw = 0x37f; x87_inited = true; }
double x87_get(i64 i) { return x87_st[(x87_top + i) & 7]; }
void x87_set(i64 i, double v) { x87_st[(x87_top + i) & 7] = v; x87_valid = x87_valid | (1 << ((x87_top + i) & 7)); }
void x87_push(double v) { x87_top = (x87_top - 1) & 7; x87_st[x87_top] = v; x87_valid = x87_valid | (1 << x87_top); }
double x87_pop() { double v = x87_st[x87_top]; x87_valid = x87_valid & ~(1 << x87_top); x87_top = (x87_top + 1) & 7; return v; }
i64 x87_sw() { return (x87_top << 11) | (x87_c0 << 8) | (x87_c1 << 9) | (x87_c2 << 10) | (x87_c3 << 14); }
void x87_set_sw(i64 w) { x87_top = (w >> 11) & 7; x87_c0 = (w >> 8) & 1; x87_c1 = (w >> 9) & 1; x87_c2 = (w >> 10) & 1; x87_c3 = (w >> 14) & 1; }
// 80 bit extended <-> double
double x87_from80(i64 lo, i64 hi) {
    i64 sign = (hi >> 15) & 1; i64 e = hi & 0x7fff;
    i64 bits = sign << 63;
    if e == 0 && lo == 0 { return Math::from_bits(bits); }
    if e == 0x7fff { bits = bits | (0x7ff << 52); if (lo << 1) != 0 { bits = bits | (1 << 51); } return Math::from_bits(bits); }
    i64 de = e - 16383 + 1023;
    if de >= 2047 { return Math::from_bits(bits | (0x7ff << 52)); }
    if de <= 0 { return Math::from_bits(bits); }
    i64 frac = x86_shr(lo, 11) & ((1 << 52) - 1);
    if (lo & 0x400) != 0 && ((lo & 0x3ff) != 0 || (frac & 1) != 0) { frac += 1; if frac == (1 << 52) { frac = 0; de += 1; } }       // round to nearest even
    return Math::from_bits(bits | (de << 52) | frac);
}
void x87_to80(double d, i64^ out) {                                // out[0] = the 64 bit mantissa, out[1] = sign and exponent
    i64 b = Math::to_bits(d);
    i64 sign = (b >> 63) & 1; i64 e = (b >> 52) & 0x7ff; i64 frac = b & ((1 << 52) - 1);
    if e == 0 { out[0] = 0; out[1] = sign << 15; return; }
    if e == 0x7ff { out[0] = (1 << 63) | (frac << 11); out[1] = (sign << 15) | 0x7fff; if frac == 0 { out[0] = 1 << 63; } return; }
    out[0] = (1 << 63) | (frac << 11);
    out[1] = (sign << 15) | (e - 1023 + 16383);
}
double x87_intval(i64 v, i64 sz) { return (double)x86_sx(v, sz); }
i64 x87_to_int(double x, i64 sz, bool trunc) {
    i64 rc = (x87_cw >> 10) & 3;
    if trunc { rc = 3; }
    double r = x86_round_d(x, rc);
    if r != r { return 1 << (sz * 8 - 1); }
    if sz == 8 { if r >= 9223372036854775808.0 || r < 0.0 - 9223372036854775808.0 { return 1 << 63; } return (i64)r; }
    double lim = (double)(1 << (sz * 8 - 1));
    if r >= lim || r < 0.0 - lim { return 1 << (sz * 8 - 1); }
    return (i64)r;
}
void x87_compare(double a, double b, i64 kind) {                    // kind 0: fcom (C3 C2 C0), 1: fcomi (ZF PF CF)
    i64 z = 0; i64 p = 0; i64 c = 0;
    if a != a || b != b { z = 1; p = 1; c = 1; } else if a > b { } else if a < b { c = 1; } else { z = 1; }
    if kind == 0 { x87_c3 = z; x87_c2 = p; x87_c0 = c; x87_c1 = 0; }
    else { x86_zf = z; x86_pf = p; x86_cf = c; x86_of = 0; x86_sf = 0; x86_af = 0; }
}
double x87_arith(i64 k, double a, double b) {                      // k: 0 add, 1 mul, 4 sub (a - b), 5 subr (b - a), 6 div (a / b), 7 divr (b / a)
    if k == 0 { return a + b; }
    if k == 1 { return a * b; }
    if k == 4 { return a - b; }
    if k == 5 { return b - a; }
    if k == 6 { return a / b; }
    return b / a;
}
bool x87_x87_mem_unused() { return false; }
bool x86_x87(i64 op) {
    if !x87_inited { x87_init(); }
    x86_modrm(0);
    i64 r = x86_mdreg & 7;
    if x86_ismem == 1 {
        i64 ea = x86_ea;
        if op == 0xd8 || op == 0xdc {                              // m32 / m64 float operations
            double m = 0.0;
            if op == 0xd8 { m = (double)x86_f32_of(x86_rd(ea, 4)); } else { m = x86_f64_of(x86_rd(ea, 8)); }
            double a = x87_get(0);
            if r == 2 || r == 3 { x87_compare(a, m, 0); if r == 3 { x87_pop(); } return true; }
            x87_set(0, x87_arith(r, a, m));
            return true;
        }
        if op == 0xda || op == 0xde {                              // m32int / m16int operations
            double m = 0.0;
            if op == 0xda { m = x87_intval(x86_rd(ea, 4), 4); } else { m = x87_intval(x86_rd(ea, 2), 2); }
            double a = x87_get(0);
            if r == 2 || r == 3 { x87_compare(a, m, 0); if r == 3 { x87_pop(); } return true; }
            x87_set(0, x87_arith(r, a, m));
            return true;
        }
        if op == 0xd9 {
            if r == 0 { x87_push((double)x86_f32_of(x86_rd(ea, 4))); return true; }
            if r == 2 || r == 3 { x86_wr(ea, 4, x86_bits_of_f32((float)x87_get(0))); if r == 3 { x87_pop(); } return true; }
            if r == 5 { x87_cw = x86_rd(ea, 2); return true; }
            if r == 7 { x86_wr(ea, 2, x87_cw); return true; }
            if r == 4 || r == 6 { if r == 6 { x86_wr(ea, 2, x87_cw); x86_wr(ea + 4, 2, x87_sw()); } else { x87_cw = x86_rd(ea, 2); x87_set_sw(x86_rd(ea + 4, 2)); } return true; }      // fldenv, fnstenv (the first words)
            return false;
        }
        if op == 0xdb {
            if r == 0 { x87_push(x87_intval(x86_rd(ea, 4), 4)); return true; }
            if r == 1 { x86_wr(ea, 4, x87_to_int(x87_pop(), 4, true)); return true; }                       // fisttp
            if r == 2 || r == 3 { i64 v = x87_to_int(x87_get(0), 4, false); x86_wr(ea, 4, v); if r == 3 { x87_pop(); } return true; }
            if r == 5 { x87_push(x87_from80(x86_rd(ea, 8), x86_rd(ea + 8, 2))); return true; }
            if r == 7 { i64 o[2]; x87_to80(x87_get(0), @o[0]); x86_wr(ea, 8, o[0]); x86_wr(ea + 8, 2, o[1]); x87_pop(); return true; }
            return false;
        }
        if op == 0xdd {
            if r == 0 { x87_push(x86_f64_of(x86_rd(ea, 8))); return true; }
            if r == 1 { x86_wr(ea, 8, x87_to_int(x87_pop(), 8, true)); return true; }
            if r == 2 || r == 3 { x86_wr(ea, 8, x86_bits_of_f64(x87_get(0))); if r == 3 { x87_pop(); } return true; }
            if r == 7 { x86_wr(ea, 2, x87_sw()); return true; }
            return false;
        }
        if op == 0xdf {
            if r == 0 { x87_push(x87_intval(x86_rd(ea, 2), 2)); return true; }
            if r == 1 { x86_wr(ea, 2, x87_to_int(x87_pop(), 2, true)); return true; }
            if r == 2 || r == 3 { i64 v = x87_to_int(x87_get(0), 2, false); x86_wr(ea, 2, v); if r == 3 { x87_pop(); } return true; }
            if r == 5 { x87_push((double)x86_rd(ea, 8)); return true; }
            if r == 7 { i64 v = x87_to_int(x87_get(0), 8, false); x86_wr(ea, 8, v); x87_pop(); return true; }
            return false;
        }
        return false;
    }
    i64 i = x86_mdrm & 7;
    i64 modb = (r << 3) | i;                                       // the second byte without the top bits: reg and rm
    if op == 0xd8 {                                                // st0 = st0 op sti
        double a = x87_get(0); double b = x87_get(i);
        if r == 2 || r == 3 { x87_compare(a, b, 0); if r == 3 { x87_pop(); } return true; }
        x87_set(0, x87_arith(r, a, b)); return true;
    }
    if op == 0xdc {                                                // sti = sti op st0 (the sub and div are swapped in the encoding)
        double a = x87_get(i); double b = x87_get(0);
        i64 k = r; if r == 4 { k = 5; } else if r == 5 { k = 4; } else if r == 6 { k = 7; } else if r == 7 { k = 6; }
        if r == 2 || r == 3 { return false; }
        x87_set(i, x87_arith(k, a, b)); return true;
    }
    if op == 0xde {                                                // sti = sti op st0, then pop; de d9 = fcompp
        if r == 3 && i == 1 { x87_compare(x87_get(0), x87_get(1), 0); x87_pop(); x87_pop(); return true; }
        if r == 2 || r == 3 { return false; }
        double a = x87_get(i); double b = x87_get(0);
        i64 k = r; if r == 4 { k = 5; } else if r == 5 { k = 4; } else if r == 6 { k = 7; } else if r == 7 { k = 6; }
        x87_set(i, x87_arith(k, a, b)); x87_pop(); return true;
    }
    if op == 0xd9 {
        if r == 0 { x87_push(x87_get(i)); return true; }                                                       // fld st(i)
        if r == 1 { double t = x87_get(0); x87_set(0, x87_get(i)); x87_set(i, t); return true; }              // fxch
        if r == 2 && i == 0 { return true; }                                                                   // fnop
        double a = x87_get(0);
        if modb == 0x20 { x87_set(0, Math::from_bits(Math::to_bits(a) xor (1 << 63))); return true; }          // fchs (the sign bit: -0 is not 0)
        if modb == 0x21 { x87_set(0, Math::from_bits(Math::to_bits(a) & ~(1 << 63))); return true; }            // fabs
        if modb == 0x24 { x87_compare(a, 0.0, 0); return true; }                                               // ftst
        if modb == 0x28 { x87_push(1.0); return true; }                                                        // fld1
        if modb == 0x2e { x87_push(0.0); return true; }                                                        // fldz
        if modb == 0x2b { x87_push(3.141592653589793); return true; }                                          // fldpi
        if modb == 0x2a { x87_push(1.4426950408889634); return true; }                                         // fldl2e
        if modb == 0x29 { x87_push(3.321928094887362); return true; }                                          // fldl2t
        if modb == 0x2c { x87_push(0.3010299956639812); return true; }                                         // fldlg2
        if modb == 0x2d { x87_push(0.6931471805599453); return true; }                                         // fldln2
        if modb == 0x3a { x87_set(0, Math::sqrt(a)); return true; }                                            // fsqrt
        if modb == 0x3c { x87_set(0, x86_round_d(a, (x87_cw >> 10) & 3)); return true; }                      // frndint
        if modb == 0x3e { x87_set(0, Math::sin(a)); x87_c2 = 0; return true; }                                 // fsin
        if modb == 0x3f { x87_set(0, Math::cos(a)); x87_c2 = 0; return true; }                                 // fcos
        if modb == 0x32 { x87_set(0, Math::sin(a) / Math::cos(a)); x87_push(1.0); x87_c2 = 0; return true; }  // fptan
        if modb == 0x33 { double y = x87_get(1); x87_set(1, Math::atan2(y, a)); x87_pop(); return true; }     // fpatan
        if modb == 0x30 { x87_set(0, Math::pow(2.0, a) - 1.0); return true; }                                 // f2xm1
        if modb == 0x31 { double y = x87_get(1); x87_set(1, y * (Math::log(a) / 0.6931471805599453)); x87_pop(); return true; }       // fyl2x
        if modb == 0x3d { double y = x87_get(1); x87_set(0, a * Math::pow(2.0, (double)(i64)y)); return true; }                      // fscale
        if modb == 0x38 { double y = x87_get(1); double q = (double)(i64)(a / y); x87_set(0, a - q * y); x87_c2 = 0; return true; }  // fprem (the whole quotient at once)
        return false;
    }
    if op == 0xda {                                                // fcmovb (0) fcmove (1) fcmovbe (2) fcmovu (3); fucompp
        if r == 5 && i == 1 { x87_compare(x87_get(0), x87_get(1), 0); x87_pop(); x87_pop(); return true; }
        bool t = false;
        if r == 0 { t = x86_cf == 1; } else if r == 1 { t = x86_zf == 1; } else if r == 2 { t = x86_cf == 1 || x86_zf == 1; } else if r == 3 { t = x86_pf == 1; } else { return false; }
        if t { x87_set(0, x87_get(i)); }
        return true;
    }
    if op == 0xdb {                                                // fcmovnb (0) fcmovne (1) fcmovnbe (2) fcmovnu (3); fnclex, fninit; fucomi (5), fcomi (6)
        if r <= 3 { bool t = false; if r == 0 { t = x86_cf == 0; } else if r == 1 { t = x86_zf == 0; } else if r == 2 { t = x86_cf == 0 && x86_zf == 0; } else { t = x86_pf == 0; } if t { x87_set(0, x87_get(i)); } return true; }
        if modb == 0x22 { return true; }                                                                       // fnclex
        if modb == 0x23 { x87_init(); return true; }                                                           // fninit
        if r == 5 || r == 6 { x87_compare(x87_get(0), x87_get(i), 1); return true; }
        return false;
    }
    if op == 0xdd {
        if r == 0 { x87_valid = x87_valid & ~(1 << ((x87_top + i) & 7)); return true; }                        // ffree
        if r == 2 { x87_set(i, x87_get(0)); return true; }                                                     // fst st(i)
        if r == 3 { x87_set(i, x87_get(0)); x87_pop(); return true; }                                          // fstp st(i)
        if r == 4 { x87_compare(x87_get(0), x87_get(i), 0); return true; }                                     // fucom
        if r == 5 { x87_compare(x87_get(0), x87_get(i), 0); x87_pop(); return true; }                          // fucomp
        return false;
    }
    if op == 0xdf {
        if modb == 0x20 { x86_r[0] = (x86_r[0] & ~0xffff) | x87_sw(); return true; }                           // fnstsw ax
        if r == 5 || r == 6 { x87_compare(x87_get(0), x87_get(i), 1); x87_pop(); return true; }                // fucomip, fcomip
        return false;
    }
    return false;
}

// ---------- AES-NI and PCLMULQDQ (SIM-CPU group 7). The S box is made once from the field GF(2^8) (the inverse and the affine map of FIPS-197), not copied from a table.
i64 aes_sbox[256]; i64 aes_inv[256]; bool aes_ready;
i64 aes_gmul(i64 a, i64 b) {
    i64 p = 0;
    for k in 0..8 {
        if (b & 1) != 0 { p = p xor a; }
        i64 hi = a & 128;
        a = (a << 1) & 255;
        if hi != 0 { a = a xor 0x1b; }
        b = b >> 1;
    }
    return p;
}
void aes_make() {
    for x in 0..256 {
        i64 inv = 0;
        if x != 0 { i64 y = 1; for k in 0..254 { y = aes_gmul(y, x); } inv = y; }               // x^254 = x^-1
        i64 b = inv;
        i64 v = b xor (((b << 1) | (b >> 7)) & 255) xor (((b << 2) | (b >> 6)) & 255) xor (((b << 3) | (b >> 5)) & 255) xor (((b << 4) | (b >> 4)) & 255) xor 0x63;
        aes_sbox[x] = v & 255;
        aes_inv[v & 255] = x;
    }
    aes_ready = true;
}
// the state: 16 bytes, byte i = row i % 4, column i / 4
void aes_get(i64 lo, i64 hi, i64^ st) { for i in 0..16 { st[i] = x86_ln(lo, hi, 1, i); } }
void aes_put(i64^ st, i64^ r) { r[0] = 0; r[1] = 0; for i in 0..16 { x86_lnput(r, 1, i, st[i]); } }
void aes_shift_rows(i64^ st, bool inverse) {
    i64 t[16];
    for c in 0..4 { for rw in 0..4 {
        if inverse { t[4 * ((c + rw) % 4) + rw] = st[4 * c + rw]; } else { t[4 * c + rw] = st[4 * ((c + rw) % 4) + rw]; }
    } }
    for i in 0..16 { st[i] = t[i]; }
}
void aes_sub(i64^ st, bool inverse) { for i in 0..16 { if inverse { st[i] = aes_inv[st[i]]; } else { st[i] = aes_sbox[st[i]]; } } }
void aes_mix(i64^ st, bool inverse) {
    i64 m0 = 2; i64 m1 = 3; i64 m2 = 1; i64 m3 = 1;
    if inverse { m0 = 14; m1 = 11; m2 = 13; m3 = 9; }
    for c in 0..4 {
        i64 a0 = st[4 * c]; i64 a1 = st[4 * c + 1]; i64 a2 = st[4 * c + 2]; i64 a3 = st[4 * c + 3];
        st[4 * c] = aes_gmul(a0, m0) xor aes_gmul(a1, m1) xor aes_gmul(a2, m2) xor aes_gmul(a3, m3);
        st[4 * c + 1] = aes_gmul(a0, m3) xor aes_gmul(a1, m0) xor aes_gmul(a2, m1) xor aes_gmul(a3, m2);
        st[4 * c + 2] = aes_gmul(a0, m2) xor aes_gmul(a1, m3) xor aes_gmul(a2, m0) xor aes_gmul(a3, m1);
        st[4 * c + 3] = aes_gmul(a0, m1) xor aes_gmul(a1, m2) xor aes_gmul(a2, m3) xor aes_gmul(a3, m0);
    }
}
bool x86_aes_38(i64 op3) {
    if op3 < 0xdb || op3 > 0xdf { return false; }
    if !aes_ready { aes_make(); }
    x86_modrm(0);
    i64 s0 = x86_xm_lo(8); i64 s1 = x86_xm_hi();
    i64 st[16]; i64 r[2];
    if op3 == 0xdb {                                                      // aesimc: InvMixColumns of the source
        aes_get(s0, s1, @st[0]); aes_mix(@st[0], true); aes_put(@st[0], @r[0]);
    } else {
        aes_get(x86_xl[x86_mdreg], x86_xh[x86_mdreg], @st[0]);
        bool inv = op3 == 0xde || op3 == 0xdf;
        bool last = op3 == 0xdd || op3 == 0xdf;
        if inv { aes_shift_rows(@st[0], true); aes_sub(@st[0], true); if !last { aes_mix(@st[0], true); } }       // the round key is added after InvMixColumns: aesdec = InvShiftRows, InvSubBytes, InvMixColumns, xor key
        else { aes_shift_rows(@st[0], false); aes_sub(@st[0], false); if !last { aes_mix(@st[0], false); } }
        aes_put(@st[0], @r[0]);
        r[0] = r[0] xor s0; r[1] = r[1] xor s1;
    }
    x86_xl[x86_mdreg] = r[0]; x86_xh[x86_mdreg] = r[1];
    return true;
}
bool x86_aes_3a(i64 op3) {
    if op3 != 0xdf && op3 != 0x44 { return false; }
    x86_modrm(1);
    i64 imm = x86_fetch8();
    i64 s0 = x86_xm_lo(8); i64 s1 = x86_xm_hi();
    i64 r[2];
    if op3 == 0xdf {                                                      // aeskeygenassist
        if !aes_ready { aes_make(); }
        i64 x1 = x86_ln(s0, s1, 4, 1); i64 x3 = x86_ln(s0, s1, 4, 3);
        i64 w1 = 0; i64 w3 = 0;
        for b in 0..4 { w1 = w1 | (aes_sbox[(x1 >> (8 * b)) & 255] << (8 * b)); w3 = w3 | (aes_sbox[(x3 >> (8 * b)) & 255] << (8 * b)); }
        i64 rot1 = ((w1 >> 8) | (w1 << 24)) & 0xffffffff; i64 rot3 = ((w3 >> 8) | (w3 << 24)) & 0xffffffff;
        r[0] = w1 | ((rot1 xor imm) << 32);
        r[1] = w3 | ((rot3 xor imm) << 32);
    } else {                                                              // pclmulqdq: carry-less 64 x 64 -> 128; imm bit 0 picks the qword of the destination, bit 4 of the source
        i64 a = x86_xl[x86_mdreg]; if (imm & 1) != 0 { a = x86_xh[x86_mdreg]; }
        i64 b = s0; if (imm & 16) != 0 { b = s1; }
        i64 lo = 0; i64 hi = 0;
        for k in 0..64 {
            if ((b >> k) & 1) != 0 { lo = lo xor (a << k); if k > 0 { hi = hi xor x86_shr(a, 64 - k); } }
        }
        r[0] = lo; r[1] = hi;
    }
    x86_xl[x86_mdreg] = r[0]; x86_xh[x86_mdreg] = r[1];
    return true;
}

// ---------- SHA extensions (SIM-CPU group 7). The registers are read as in the Intel manual: SHA-1 words from the high dword down, SHA-256 as ABEF / CDGH.
i64 sha_rol(i64 v, i64 n) { v = v & 0xffffffff; return ((v << n) | x86_shr(v, 32 - n)) & 0xffffffff; }
i64 sha_ror(i64 v, i64 n) { v = v & 0xffffffff; return (x86_shr(v, n) | (v << (32 - n))) & 0xffffffff; }
i64 sha_dw(i64 lo, i64 hi, i64 k) { return x86_ln(lo, hi, 4, k); }                  // dword k from the bottom
bool x86_sha_38(i64 op3) {
    if op3 < 0xc8 || op3 > 0xcd { return false; }
    x86_modrm(0);
    i64 s0 = x86_xm_lo(8); i64 s1 = x86_xm_hi();
    i64 d0 = x86_xl[x86_mdreg]; i64 d1 = x86_xh[x86_mdreg];
    i64 r[2]; r[0] = d0; r[1] = d1;
    if op3 == 0xc8 {                                                      // sha1nexte: the high dword of the destination turned by 30 is added to the high dword of the source
        i64 e = sha_rol(sha_dw(d0, d1, 3), 30);
        r[0] = s0; r[1] = (s1 & 0xffffffff) | ((((sha_dw(s0, s1, 3) + e) & 0xffffffff)) << 32);
    } else if op3 == 0xc9 {                                               // sha1msg1
        i64 w0 = sha_dw(d0, d1, 3); i64 w1 = sha_dw(d0, d1, 2); i64 w2 = sha_dw(d0, d1, 1); i64 w3 = sha_dw(d0, d1, 0);
        i64 w4 = sha_dw(s0, s1, 3); i64 w5 = sha_dw(s0, s1, 2);
        r[0] = 0; r[1] = 0;
        x86_lnput(@r[0], 4, 3, w2 xor w0); x86_lnput(@r[0], 4, 2, w3 xor w1); x86_lnput(@r[0], 4, 1, w4 xor w2); x86_lnput(@r[0], 4, 0, w5 xor w3);
    } else if op3 == 0xca {                                               // sha1msg2
        i64 w13 = sha_dw(s0, s1, 2); i64 w14 = sha_dw(s0, s1, 1); i64 w15 = sha_dw(s0, s1, 0);
        i64 w16 = sha_rol(sha_dw(d0, d1, 3) xor w13, 1); i64 w17 = sha_rol(sha_dw(d0, d1, 2) xor w14, 1);
        i64 w18 = sha_rol(sha_dw(d0, d1, 1) xor w15, 1); i64 w19 = sha_rol(sha_dw(d0, d1, 0) xor w16, 1);
        r[0] = 0; r[1] = 0;
        x86_lnput(@r[0], 4, 3, w16); x86_lnput(@r[0], 4, 2, w17); x86_lnput(@r[0], 4, 1, w18); x86_lnput(@r[0], 4, 0, w19);
    } else if op3 == 0xcb {                                               // sha256rnds2: two rounds; the destination is CDGH, the source ABEF, xmm0 holds W + K of the two rounds
        i64 a = sha_dw(s0, s1, 3); i64 b = sha_dw(s0, s1, 2); i64 c = sha_dw(d0, d1, 3); i64 d = sha_dw(d0, d1, 2);
        i64 e = sha_dw(s0, s1, 1); i64 f = sha_dw(s0, s1, 0); i64 g = sha_dw(d0, d1, 1); i64 h = sha_dw(d0, d1, 0);
        for k in 0..2 {
            i64 wk = sha_dw(x86_xl[0], x86_xh[0], k);
            i64 ch = (e & f) xor ((~e) & g) & 0xffffffff;
            ch = ((e & f) xor ((~e) & g)) & 0xffffffff;
            i64 maj = ((a & b) xor (a & c) xor (b & c)) & 0xffffffff;
            i64 s0v = sha_ror(a, 2) xor sha_ror(a, 13) xor sha_ror(a, 22);
            i64 s1v = sha_ror(e, 6) xor sha_ror(e, 11) xor sha_ror(e, 25);
            i64 t1 = (h + s1v + ch + wk) & 0xffffffff;
            i64 na = (t1 + s0v + maj) & 0xffffffff;
            i64 ne = (d + t1) & 0xffffffff;
            h = g; g = f; f = e; e = ne; d = c; c = b; b = a; a = na;
        }
        r[0] = 0; r[1] = 0;
        x86_lnput(@r[0], 4, 3, a); x86_lnput(@r[0], 4, 2, b); x86_lnput(@r[0], 4, 1, e); x86_lnput(@r[0], 4, 0, f);
    } else if op3 == 0xcc {                                               // sha256msg1
        i64 w0 = sha_dw(d0, d1, 0); i64 w1 = sha_dw(d0, d1, 1); i64 w2 = sha_dw(d0, d1, 2); i64 w3 = sha_dw(d0, d1, 3); i64 w4 = sha_dw(s0, s1, 0);
        r[0] = 0; r[1] = 0;
        x86_lnput(@r[0], 4, 0, (w0 + (sha_ror(w1, 7) xor sha_ror(w1, 18) xor x86_shr(w1, 3))) & 0xffffffff);
        x86_lnput(@r[0], 4, 1, (w1 + (sha_ror(w2, 7) xor sha_ror(w2, 18) xor x86_shr(w2, 3))) & 0xffffffff);
        x86_lnput(@r[0], 4, 2, (w2 + (sha_ror(w3, 7) xor sha_ror(w3, 18) xor x86_shr(w3, 3))) & 0xffffffff);
        x86_lnput(@r[0], 4, 3, (w3 + (sha_ror(w4, 7) xor sha_ror(w4, 18) xor x86_shr(w4, 3))) & 0xffffffff);
    } else {                                                              // sha256msg2
        i64 w14 = sha_dw(s0, s1, 2); i64 w15 = sha_dw(s0, s1, 3);
        i64 w16 = (sha_dw(d0, d1, 0) + (sha_ror(w14, 17) xor sha_ror(w14, 19) xor x86_shr(w14, 10))) & 0xffffffff;
        i64 w17 = (sha_dw(d0, d1, 1) + (sha_ror(w15, 17) xor sha_ror(w15, 19) xor x86_shr(w15, 10))) & 0xffffffff;
        i64 w18 = (sha_dw(d0, d1, 2) + (sha_ror(w16, 17) xor sha_ror(w16, 19) xor x86_shr(w16, 10))) & 0xffffffff;
        i64 w19 = (sha_dw(d0, d1, 3) + (sha_ror(w17, 17) xor sha_ror(w17, 19) xor x86_shr(w17, 10))) & 0xffffffff;
        r[0] = 0; r[1] = 0;
        x86_lnput(@r[0], 4, 0, w16); x86_lnput(@r[0], 4, 1, w17); x86_lnput(@r[0], 4, 2, w18); x86_lnput(@r[0], 4, 3, w19);
    }
    x86_xl[x86_mdreg] = r[0]; x86_xh[x86_mdreg] = r[1];
    return true;
}
bool x86_sha1rnds4() {                                                    // sha1rnds4 xmm1, xmm2/m128, imm8: four rounds; the source holds W + E (E only in the first dword)
    x86_modrm(1);
    i64 imm = x86_fetch8() & 3;
    i64 s0 = x86_xm_lo(8); i64 s1 = x86_xm_hi();
    i64 d0 = x86_xl[x86_mdreg]; i64 d1 = x86_xh[x86_mdreg];
    i64 a = sha_dw(d0, d1, 3); i64 b = sha_dw(d0, d1, 2); i64 c = sha_dw(d0, d1, 1); i64 d = sha_dw(d0, d1, 0);
    i64 e = 0;
    i64 kc = 0x5A827999;
    if imm == 1 { kc = 0x6ED9EBA1; } else if imm == 2 { kc = 0x8F1BBCDC; } else if imm == 3 { kc = 0xCA62C1D6; }
    for k in 0..4 {
        i64 w = sha_dw(s0, s1, 3 - k);
        i64 f = 0;
        if imm == 0 { f = ((b & c) | ((~b) & d)) & 0xffffffff; }
        else if imm == 2 { f = ((b & c) | (b & d) | (c & d)) & 0xffffffff; }
        else { f = (b xor c xor d) & 0xffffffff; }
        i64 t = (f + sha_rol(a, 5) + e + w + kc) & 0xffffffff;
        e = d; d = c; c = sha_rol(b, 30); b = a; a = t;
    }
    i64 r[2]; r[0] = 0; r[1] = 0;
    x86_lnput(@r[0], 4, 3, a); x86_lnput(@r[0], 4, 2, b); x86_lnput(@r[0], 4, 1, c); x86_lnput(@r[0], 4, 0, d);
    x86_xl[x86_mdreg] = r[0]; x86_xh[x86_mdreg] = r[1];
    return true;
}

// ---------- AVX, AVX2 and FMA3 (SIM-CPU groups 5 and 6). A vector register is four 64 bit numbers: xmm = (x86_xl, x86_xh) and the upper half (x86_yl, x86_yh).
// A 128 bit VEX instruction clears the upper half of its destination; a 256 bit one (VEX.L = 1) works on all four. Reached only from x86_vex (the VEX prefix), so legacy code has no cost.
i64 x86_yl[16]; i64 x86_yh[16];
void av_reg(i64 r, i64^ q) { q[0] = x86_xl[r]; q[1] = x86_xh[r]; q[2] = x86_yl[r]; q[3] = x86_yh[r]; }
void av_put(i64 r, i64^ q, bool l256) { x86_xl[r] = q[0]; x86_xh[r] = q[1]; if l256 { x86_yl[r] = q[2]; x86_yh[r] = q[3]; } else { x86_yl[r] = 0; x86_yh[r] = 0; } }
// the r/m operand: a register or memory, n qwords (2 or 4); the rest is zero
void av_rm(i64^ q, i64 n) {
    for k in 0..4 { q[k] = 0; }
    if x86_ismem == 0 { av_reg(x86_mdrm, q); if n < 4 { q[2] = 0; q[3] = 0; } return; }
    for k in 0..n { q[k] = x86_rd(x86_ea + 8 * k, 8); }
}
i64 av_ln(i64^ q, i64 w, i64 k) { i64 per = 8 / w; i64 v = x86_shr(q[k / per], (k % per) * w * 8); if w < 8 { v = v & ((1 << (w * 8)) - 1); } return v; }
i64 av_lns(i64^ q, i64 w, i64 k) { return x86_sx(av_ln(q, w, k), w); }
void av_lp(i64^ q, i64 w, i64 k, i64 v) {
    i64 per = 8 / w; i64 idx = k / per; i64 sh = (k % per) * w * 8;
    if w < 8 { i64 mk = ((1 << (w * 8)) - 1) << sh; q[idx] = (q[idx] & ~mk) | ((v << sh) & mk); } else { q[idx] = v; }
}
i64 av_sat(i64 v, i64 lo, i64 hi) { if v < lo { return lo; } if v > hi { return hi; } return v; }
// a float operation on lanes of 4 or 8 bytes: k = 0 add, 1 mul, 2 sub, 3 min, 4 div, 5 max, 6 sqrt (of b)
i64 av_fop(i64 k, i64 a, i64 b, i64 w) {
    if w == 4 {
        double x = (double)x86_f32_of(a); double y = (double)x86_f32_of(b); double r = 0.0;
        if k == 0 { r = x + y; } else if k == 1 { r = x * y; } else if k == 2 { r = x - y; } else if k == 4 { r = x / y; } else if k == 6 { r = Math::sqrt(y); }
        else if k == 3 { r = y; if x < y { r = x; } } else { r = y; if x > y { r = x; } }
        return x86_bits_of_f32((float)r);
    }
    double x = x86_f64_of(a); double y = x86_f64_of(b); double r = 0.0;
    if k == 0 { r = x + y; } else if k == 1 { r = x * y; } else if k == 2 { r = x - y; } else if k == 4 { r = x / y; } else if k == 6 { r = Math::sqrt(y); }
    else if k == 3 { r = y; if x < y { r = x; } } else { r = y; if x > y { r = x; } }
    return x86_bits_of_f64(r);
}
// fused multiply-add a * b + c with one rounding (the product is made exact with an error term: Dekker / Knuth)
double av_fma(double a, double b, double c) {
    double p = a * b;
    double sp = 134217729.0;                                       // 2^27 + 1
    double ta = sp * a; double ah = ta - (ta - a); double al = a - ah;
    double tb = sp * b; double bh = tb - (tb - b); double bl = b - bh;
    double e = ((ah * bh - p) + ah * bl + al * bh) + al * bl;       // a * b = p + e exactly
    double s = p + c;
    double bb = s - p;
    double err = (p - (s - bb)) + (c - bb);                         // p + c = s + err exactly
    double low = err + e;
    if low == 0.0 { return s; }                                       // nothing was lost: the sum as it is (keeps the sign of a zero: -0 + -0 = -0)
    return s + low;
}
double av_h2f(i64 h) {                                                                          // a half float (16 bits) as a double
    i64 sg = (h >> 15) & 1; i64 e = (h >> 10) & 31; i64 m = h & 1023; double v = 0.0;
    if e == 31 { return x86_f64_of((sg << 63) | (2047 << 52) | (m << 42)); }
    if e == 0 { v = (double)m * 5.960464477539063e-8; if sg == 1 { v = 0.0 - v; } if m == 0 && sg == 1 { return x86_f64_of(1 << 63); } return v; }
    return x86_f64_of((sg << 63) | ((e - 15 + 1023) << 52) | (m << 42));
}
i64 av_f2h(i64 fb) {                                                                            // 32 bit float bits to a half float, round to nearest even
    i64 sg = (fb >> 31) & 1; i64 e = (fb >> 23) & 255; i64 m = fb & 0x7fffff; i64 hs = sg << 15;
    if e == 255 { if m == 0 { return hs | 0x7c00; } return hs | 0x7e00 | (m >> 13); }
    i64 ex = e - 127 + 15;
    if ex >= 31 { return hs | 0x7c00; }
    if ex <= 0 {
        i64 full = m | 0x800000; i64 sh = 14 - ex;
        if sh > 24 || e == 0 { return hs; }
        i64 h = full >> sh; i64 rem = full & ((1 << sh) - 1); i64 half = 1 << (sh - 1);
        if rem > half || (rem == half && (h & 1) == 1) { h = h + 1; }
        return hs | h;
    }
    i64 h = (ex << 10) | (m >> 13); i64 rem = m & 0x1fff;
    if rem > 4096 || (rem == 4096 && (h & 1) == 1) { h = h + 1; }
    return hs | h;
}
bool x86_avx_op(i64 oc) {
    i64 mp = x86_vx_map; i64 pp = x86_vx_pp; bool l256 = x86_vx_l == 1;
    i64 nq = 2; if l256 { nq = 4; }
    i64 imm = 0;
    // opcodes without a modrm byte
    if mp == 1 && oc == 0x77 { if l256 { for r in 0..16 { x86_xl[r] = 0; x86_xh[r] = 0; x86_yl[r] = 0; x86_yh[r] = 0; } } else { for r in 0..16 { x86_yl[r] = 0; x86_yh[r] = 0; } } return true; }     // vzeroall, vzeroupper
    bool wantimm = (mp == 3) || (mp == 1 && (oc == 0xc4 || oc == 0xc5 || oc == 0x70 || oc == 0xc6 || oc == 0xc2 || oc == 0x71 || oc == 0x72 || oc == 0x73));
    if mp == 2 && (oc >= 0xf2 && oc <= 0xf7) { return false; }                      // BMI1 / BMI2: the other part of x86_vex
    if mp == 3 && oc == 0xf0 { return false; }
    if mp != 1 && mp != 2 && mp != 3 { return false; }
    i64 mpc = x86_pc;
    x86_modrm(0);
    if mp == 2 && oc >= 0x90 && oc <= 0x93 && x86_ismem == 1 {                                                              // the gathers: the address has a vector index (VSIB), so the SIB byte is read again here
        i64 end = x86_pc; x86_pc = mpc;
        i64 mb = x86_fetch8(); i64 mo = mb >> 6; i64 sib = x86_fetch8();
        i64 sc = sib >> 6; i64 ix = ((sib >> 3) & 7) | (x86_rexx << 3); i64 bs = sib & 7; i64 base = 0;
        if bs == 5 && mo == 0 { base = x86_sx(x86_fetch32(), 4); } else { base = x86_r[bs | (x86_rexb << 3)]; }
        if mo == 1 { base = base + x86_sx(x86_fetch8(), 1); } if mo == 2 { base = base + x86_sx(x86_fetch32(), 4); }
        x86_pc = end;
        i64 w = 4; if x86_vx_w == 1 { w = 8; }
        i64 iw = 4; if oc == 0x91 || oc == 0x93 { iw = 8; }
        i64 mx = w; if iw > mx { mx = iw; }
        i64 cnt = (nq * 8) / mx;
        i64 ia[4]; i64 mk[4]; i64 d[4]; av_reg(ix, @ia[0]); av_reg(x86_vx_v, @mk[0]); av_reg(x86_mdreg, @d[0]);
        for k in 0..cnt {
            if x86_shr(av_ln(@mk[0], w, k), w * 8 - 1) == 1 {
                i64 off = av_lns(@ia[0], iw, k);
                av_lp(@d[0], w, k, x86_rd(base + (off << sc), w));
            }
        }
        if cnt * w < 16 { for k in 0..4 { if k * 8 >= cnt * w { d[k] = 0; } } }
        if cnt * w <= 16 { d[2] = 0; d[3] = 0; }
        av_put(x86_mdreg, @d[0], true);
        for k in 0..4 { mk[k] = 0; } av_put(x86_vx_v, @mk[0], true);
        return true;
    }
    if wantimm { if x86_ismem == 0 || true { imm = x86_fetch8(); } }
    i64 a[4]; i64 b[4]; i64 r[4];
    av_reg(x86_vx_v, @a[0]);
    for k in 0..4 { r[k] = 0; }
    i64 dst = x86_mdreg;
    // ---- moves (map 1)
    if mp == 1 && (oc == 0x10 || oc == 0x28 || oc == 0x6f || oc == 0x12 && false) {
        if pp == 2 || pp == 3 { if oc == 0x10 {                                   // vmovss / vmovsd: with a register source the upper part comes from vvvv, with memory it is zero
            i64 w = 4; if pp == 3 { w = 8; }
            if x86_ismem == 1 { r[0] = x86_rd(x86_ea, w); }
            else { i64 s[4]; av_reg(x86_mdrm, @s[0]); r[0] = a[0]; r[1] = a[1]; if w == 4 { r[0] = (a[0] & ~0xffffffff) | (s[0] & 0xffffffff); } else { r[0] = s[0]; } }
            av_put(dst, @r[0], false); return true; } }
        av_rm(@b[0], nq);
        av_put(dst, @b[0], l256); return true;
    }
    if mp == 1 && (oc == 0x11 || oc == 0x29 || oc == 0x7f || oc == 0xe7 || oc == 0x2b) {              // stores of whole vectors, vmovss / vmovsd stores
        av_reg(dst, @b[0]);
        if (oc == 0x11) && (pp == 2 || pp == 3) {
            i64 w = 4; if pp == 3 { w = 8; }
            if x86_ismem == 1 { x86_wr(x86_ea, w, b[0]); }
            else { i64 d[4]; av_reg(x86_mdrm, @d[0]); if w == 4 { d[0] = (d[0] & ~0xffffffff) | (b[0] & 0xffffffff); } else { d[0] = b[0]; } d[2] = 0; d[3] = 0; av_put(x86_mdrm, @d[0], false); }
            return true;
        }
        if x86_ismem == 1 { for k in 0..nq { x86_wr(x86_ea + 8 * k, 8, b[k]); } }
        else { if !l256 { b[2] = 0; b[3] = 0; } av_put(x86_mdrm, @b[0], l256); }
        return true;
    }
    if mp == 1 && oc == 0x6e { i64 w = 4; if x86_vx_w == 1 { w = 8; } r[0] = x86_rm_read(w); av_put(dst, @r[0], false); return true; }                      // vmovd / vmovq xmm, r/m
    if mp == 1 && oc == 0x7e && pp == 1 { i64 w = 4; if x86_vx_w == 1 { w = 8; } av_reg(dst, @b[0]); x86_rm_write(w, b[0]); return true; }                     // vmovd / vmovq r/m, xmm
    if mp == 1 && oc == 0x7e && pp == 2 { av_rm(@b[0], 1); r[0] = b[0]; av_put(dst, @r[0], false); return true; }                                              // vmovq xmm, xmm/m64
    if mp == 1 && oc == 0xd6 { av_reg(dst, @b[0]); if x86_ismem == 1 { x86_wr(x86_ea, 8, b[0]); } else { r[0] = b[0]; av_put(x86_mdrm, @r[0], false); } return true; }  // vmovq xmm/m64, xmm
    if mp == 2 && (oc == 0x2c || oc == 0x2d || oc == 0x2e || oc == 0x2f || oc == 0x8c || oc == 0x8e) && x86_ismem == 1 {      // vmaskmovps/pd, vpmaskmovd/q: only the lanes with the top bit of the mask in vvvv touch memory
        i64 w = 4; if oc == 0x2d || oc == 0x2f { w = 8; } if (oc == 0x8c || oc == 0x8e) && x86_vx_w == 1 { w = 8; }
        bool store = oc == 0x2e || oc == 0x2f || oc == 0x8e;
        i64 src[4]; if store { av_reg(dst, @src[0]); }
        for k in 0..(nq * 8 / w) {
            bool on = x86_shr(av_ln(@a[0], w, k), w * 8 - 1) == 1;
            if store { if on { x86_wr(x86_ea + k * w, w, av_ln(@src[0], w, k)); } }
            else { i64 v = 0; if on { v = x86_rd(x86_ea + k * w, w); } av_lp(@r[0], w, k, v); }
        }
        if !store { av_put(dst, @r[0], l256); }
        return true;
    }
    if mp == 2 && oc == 0x13 {                                                                                              // vcvtph2ps: the source is xmm or m64 / m128
        av_rm(@b[0], 2);
        for k in 0..(nq * 2) { av_lp(@r[0], 4, k, x86_bits_of_f32((float)av_h2f(av_ln(@b[0], 2, k)))); }
        av_put(dst, @r[0], l256); return true;
    }
    if mp == 3 && oc == 0x1d {                                                                                              // vcvtps2ph xmm/m, reg, imm (round to nearest even)
        av_reg(dst, @a[0]);
        for k in 0..(nq * 2) { av_lp(@r[0], 2, k, av_f2h(av_ln(@a[0], 4, k))); }
        if x86_ismem == 1 { for k in 0..(nq / 2) { x86_wr(x86_ea + 8 * k, 8, r[k]); } }
        else { r[2] = 0; r[3] = 0; if !l256 { r[1] = r[1]; } av_put(x86_mdrm, @r[0], false); }
        return true;
    }
    av_rm(@b[0], nq);
    // ---- packed integer, two sources (map 1, 66): the lane width and the operation
    if mp == 1 && pp == 1 && (oc == 0xfc || oc == 0xfd || oc == 0xfe || oc == 0xd4 || oc == 0xf8 || oc == 0xf9 || oc == 0xfa || oc == 0xfb || oc == 0x74 || oc == 0x75 || oc == 0x76 || oc == 0x64 || oc == 0x65 || oc == 0x66
        || oc == 0xda || oc == 0xea || oc == 0xde || oc == 0xee || oc == 0xd5 || oc == 0xe5 || oc == 0xe4 || oc == 0xd8 || oc == 0xd9 || oc == 0xdc || oc == 0xdd || oc == 0xe8 || oc == 0xe9 || oc == 0xec || oc == 0xed || oc == 0xe0 || oc == 0xe3) {
        i64 w = 1; if oc == 0xfd || oc == 0xf9 || oc == 0x75 || oc == 0x65 || oc == 0xea || oc == 0xee || oc == 0xd5 || oc == 0xe5 || oc == 0xe4 || oc == 0xd9 || oc == 0xdd || oc == 0xe9 || oc == 0xed || oc == 0xe3 { w = 2; }
        if oc == 0xfe || oc == 0xfa || oc == 0x76 || oc == 0x66 { w = 4; } if oc == 0xd4 || oc == 0xfb { w = 8; }
        for k in 0..(nq * 8 / w) {
            i64 x = av_ln(@a[0], w, k); i64 y = av_ln(@b[0], w, k); i64 xs = av_lns(@a[0], w, k); i64 ys = av_lns(@b[0], w, k); i64 v = 0;
            if oc == 0xfc || oc == 0xfd || oc == 0xfe || oc == 0xd4 { v = x + y; }
            else if oc == 0xf8 || oc == 0xf9 || oc == 0xfa || oc == 0xfb { v = x - y; }
            else if oc == 0x74 || oc == 0x75 || oc == 0x76 { if x == y { v = 0 - 1; } }
            else if oc == 0x64 || oc == 0x65 || oc == 0x66 { if xs > ys { v = 0 - 1; } }
            else if oc == 0xda || oc == 0xde { if oc == 0xda { v = x; if y < x { v = y; } } else { v = x; if y > x { v = y; } } }       // pminub, pmaxub
            else if oc == 0xea || oc == 0xee { if oc == 0xea { v = xs; if ys < xs { v = ys; } } else { v = xs; if ys > xs { v = ys; } } }       // pminsw, pmaxsw
            else if oc == 0xd5 { v = xs * ys; } else if oc == 0xe5 { v = (xs * ys) >> 16; } else if oc == 0xe4 { v = (x * y) >> 16; }
            else if oc == 0xd8 { v = x - y; if v < 0 { v = 0; } } else if oc == 0xd9 { v = x - y; if v < 0 { v = 0; } }                         // psubusb, psubusw
            else if oc == 0xdc || oc == 0xdd { v = x + y; i64 mx = 255; if w == 2 { mx = 65535; } if v > mx { v = mx; } }                      // paddusb, paddusw
            else if oc == 0xe8 { v = av_sat(xs - ys, 0 - 128, 127); } else if oc == 0xe9 { v = av_sat(xs - ys, 0 - 32768, 32767); }         // psubsb, psubsw
            else if oc == 0xec { v = av_sat(xs + ys, 0 - 128, 127); } else if oc == 0xed { v = av_sat(xs + ys, 0 - 32768, 32767); }           // paddsb, paddsw
            else if oc == 0xe0 { v = (x + y + 1) >> 1; } else if oc == 0xe3 { v = (x + y + 1) >> 1; }                                          // pavgb, pavgw
            av_lp(@r[0], w, k, v);
        }
        av_put(dst, @r[0], l256); return true;
    }
    if mp == 1 && pp == 1 && (oc == 0xd1 || oc == 0xd2 || oc == 0xd3 || oc == 0xe1 || oc == 0xe2 || oc == 0xf1 || oc == 0xf2 || oc == 0xf3) {      // shifts of every lane by the count in the low qword of the source (xmm / m128)
        i64 w = 2; if oc == 0xd2 || oc == 0xe2 || oc == 0xf2 { w = 4; } if oc == 0xd3 || oc == 0xf3 { w = 8; }
        i64 cnt = b[0];
        bool big = cnt < 0 || cnt > w * 8 - 1;
        for k in 0..(nq * 8 / w) {
            i64 x = av_ln(@a[0], w, k); i64 xs = av_lns(@a[0], w, k); i64 v = 0;
            if oc >= 0xf1 { if !big { v = x << cnt; } }
            else if oc >= 0xe1 { i64 c = cnt; if big { c = w * 8 - 1; } v = xs >> c; }
            else { if !big { v = x86_shr(x, cnt); } }
            av_lp(@r[0], w, k, v);
        }
        av_put(dst, @r[0], l256); return true;
    }
    if mp == 1 && pp == 1 && (oc == 0xdb || oc == 0xdf || oc == 0xeb || oc == 0xef) {                  // pand, pandn, por, pxor
        for k in 0..4 { i64 x = a[k]; i64 y = b[k]; if oc == 0xdb { r[k] = x & y; } else if oc == 0xdf { r[k] = (~x) & y; } else if oc == 0xeb { r[k] = x | y; } else { r[k] = x xor y; } }
        av_put(dst, @r[0], l256); return true;
    }
    if mp == 1 && pp == 1 && oc == 0xf4 { for k in 0..(nq * 8 / 8) { av_lp(@r[0], 8, k, (av_ln(@a[0], 4, 2 * k) * av_ln(@b[0], 4, 2 * k)) & 0xffffffffffffffff); } av_put(dst, @r[0], l256); return true; }    // pmuludq
    if mp == 1 && pp == 1 && oc == 0xf5 { for k in 0..(nq * 2) { av_lp(@r[0], 4, k, av_lns(@a[0], 2, 2 * k) * av_lns(@b[0], 2, 2 * k) + av_lns(@a[0], 2, 2 * k + 1) * av_lns(@b[0], 2, 2 * k + 1)); } av_put(dst, @r[0], l256); return true; }     // pmaddwd
    if mp == 1 && pp == 1 && ((oc >= 0x60 && oc <= 0x62) || (oc >= 0x68 && oc <= 0x6a) || oc == 0x6c || oc == 0x6d) {                  // punpckl / punpckh bw wd dq qdq, in each 128 bit lane
        i64 w = 1; if oc == 0x61 || oc == 0x69 { w = 2; } if oc == 0x62 || oc == 0x6a { w = 4; } if oc == 0x6c || oc == 0x6d { w = 8; }
        bool high = oc >= 0x68 && oc != 0x6c; if oc == 0x6d { high = true; }
        i64 per = 16 / w;
        for ln in 0..(nq / 2) { for k in 0..(per / 2) {
            i64 src = ln * per + k; if high { src = ln * per + per / 2 + k; }
            av_lp(@r[0], w, ln * per + 2 * k, av_ln(@a[0], w, src)); av_lp(@r[0], w, ln * per + 2 * k + 1, av_ln(@b[0], w, src));
        } }
        av_put(dst, @r[0], l256); return true;
    }
    if mp == 1 && pp == 1 && (oc == 0x63 || oc == 0x67 || oc == 0x6b) {                                                                 // packsswb, packuswb, packssdw (per 128 bit lane: the source lanes of a, then of b)
        i64 w = 2; if oc == 0x6b { w = 4; }
        i64 ow = w / 2;
        i64 per = 16 / w;
        for ln in 0..(nq / 2) { for k in 0..(2 * per) {
            i64 v = 0;
            if k < per { v = av_lns(@a[0], w, ln * per + k); } else { v = av_lns(@b[0], w, ln * per + k - per); }
            if oc == 0x63 { v = av_sat(v, 0 - 128, 127); } else if oc == 0x67 { v = av_sat(v, 0, 255); } else { v = av_sat(v, 0 - 32768, 32767); }
            av_lp(@r[0], ow, ln * (2 * per) + k, v);
        } }
        av_put(dst, @r[0], l256); return true;
    }
    if mp == 1 && pp == 1 && oc == 0xc4 { i64 v = 0; if x86_ismem == 1 { v = x86_rd(x86_ea, 2); } else { v = x86_getr(x86_mdrm, 8, x86_rex) & 0xffff; } r[0] = a[0]; r[1] = a[1]; av_lp(@r[0], 2, imm & 7, v); av_put(dst, @r[0], false); return true; }       // vpinsrw
    if mp == 1 && pp == 1 && oc == 0xc5 { av_rm(@b[0], 2); x86_setr(dst, 8, av_ln(@b[0], 2, imm & 7), 0); return true; }                                                  // vpextrw r32, xmm, imm
    if mp == 1 && pp == 1 && oc == 0xd7 { i64 m = 0; for k in 0..(nq * 8) { if av_ln(@b[0], 1, k) >= 128 { m = m | (1 << k); } } x86_setr(dst, 4, m, x86_rex); return true; }    // pmovmskb
    if mp == 1 && (oc == 0x50) { i64 w = 4; if pp == 1 { w = 8; } i64 m = 0; for k in 0..(nq * 8 / w) { if x86_shr(av_ln(@b[0], w, k), w * 8 - 1) == 1 { m = m | (1 << k); } } x86_setr(dst, 4, m, x86_rex); return true; }    // vmovmskps / pd
    // ---- shifts by an immediate (71 w, 72 d, 73 q and dq)
    if mp == 1 && pp == 1 && (oc == 0x71 || oc == 0x72 || oc == 0x73) {
        i64 g = x86_mdreg & 7;
        i64 w = 2; if oc == 0x72 { w = 4; } if oc == 0x73 { w = 8; }
        av_rm(@b[0], nq);                                                                                                   // the source is the register of r/m; the destination is vvvv
        av_reg(x86_mdrm, @b[0]); if !l256 { b[2] = 0; b[3] = 0; }
        if oc == 0x73 && (g == 3 || g == 7) {                                                                               // psrldq, pslldq: bytes, per 128 bit lane
            for ln in 0..(nq / 2) { for k in 0..16 { i64 j = k + imm; if g == 7 { j = k - imm; } i64 v = 0; if j >= 0 && j < 16 { v = av_ln(@b[0], 1, ln * 16 + j); } av_lp(@r[0], 1, ln * 16 + k, v); } }
            av_put(x86_vx_v, @r[0], l256); return true;
        }
        for k in 0..(nq * 8 / w) {
            i64 x = av_ln(@b[0], w, k); i64 xs = av_lns(@b[0], w, k); i64 v = 0;
            if g == 2 { if imm < w * 8 { v = x86_shr(x, imm); } } else if g == 6 { if imm < w * 8 { v = x << imm; } }
            else if g == 4 { i64 c = imm; if c > w * 8 - 1 { c = w * 8 - 1; } v = xs >> c; }
            av_lp(@r[0], w, k, v);
        }
        av_put(x86_vx_v, @r[0], l256); return true;
    }
    // ---- packed floats, scalars (map 1): 58 add 59 mul 5c sub 5d min 5e div 5f max 51 sqrt; 54 and 55 andn 56 or 57 xor
    if mp == 1 && (oc == 0x58 || oc == 0x59 || oc == 0x5c || oc == 0x5d || oc == 0x5e || oc == 0x5f || oc == 0x51) {
        i64 k = 0; if oc == 0x59 { k = 1; } else if oc == 0x5c { k = 2; } else if oc == 0x5d { k = 3; } else if oc == 0x5e { k = 4; } else if oc == 0x5f { k = 5; } else if oc == 0x51 { k = 6; }
        i64 w = 4; if pp == 1 || pp == 3 { w = 8; }
        bool scalar = pp == 2 || pp == 3;
        if scalar {
            av_rm(@b[0], 1);
            r[0] = a[0]; r[1] = a[1];
            i64 lo = av_fop(k, a[0], b[0], w);
            if w == 4 { r[0] = (a[0] & ~0xffffffff) | (lo & 0xffffffff); } else { r[0] = lo; }
            av_put(dst, @r[0], false); return true;
        }
        for q in 0..(nq * 8 / w) { av_lp(@r[0], w, q, av_fop(k, av_ln(@a[0], w, q), av_ln(@b[0], w, q), w)); }
        av_put(dst, @r[0], l256); return true;
    }
    if mp == 1 && (oc == 0x54 || oc == 0x55 || oc == 0x56 || oc == 0x57) {
        for k in 0..4 { i64 x = a[k]; i64 y = b[k]; if oc == 0x54 { r[k] = x & y; } else if oc == 0x55 { r[k] = (~x) & y; } else if oc == 0x56 { r[k] = x | y; } else { r[k] = x xor y; } }
        av_put(dst, @r[0], l256); return true;
    }
    // ---- shuffles by an immediate (map 1): 70 pshufd, c6 shufps / shufpd, 14 / 15 unpcklps, unpckhps (and pd)
    if mp == 1 && oc == 0x70 && pp == 1 {                                                                                    // vpshufd
        for ln in 0..(nq / 2) { for k in 0..4 { av_lp(@r[0], 4, ln * 4 + k, av_ln(@b[0], 4, ln * 4 + ((imm >> (2 * k)) & 3))); } }
        av_put(dst, @r[0], l256); return true;
    }
    if mp == 1 && oc == 0xc6 {
        if pp == 0 { for ln in 0..(nq / 2) { for k in 0..4 {
            i64 sel = (imm >> (2 * k)) & 3; i64 v = 0;
            if k < 2 { v = av_ln(@a[0], 4, ln * 4 + sel); } else { v = av_ln(@b[0], 4, ln * 4 + sel); }
            av_lp(@r[0], 4, ln * 4 + k, v); } } }
        else { for ln in 0..(nq / 2) { for k in 0..2 {
            i64 sel = (imm >> (2 * ln + k)) & 1; i64 v = 0;
            if k == 0 { v = av_ln(@a[0], 8, ln * 2 + sel); } else { v = av_ln(@b[0], 8, ln * 2 + sel); }
            av_lp(@r[0], 8, ln * 2 + k, v); } } }
        av_put(dst, @r[0], l256); return true;
    }
    if mp == 1 && (oc == 0x14 || oc == 0x15) {
        i64 w = 4; if pp == 1 { w = 8; }
        i64 per = 16 / w;
        for ln in 0..(nq / 2) { for k in 0..(per / 2) {
            i64 src = ln * per + k; if oc == 0x15 { src = ln * per + per / 2 + k; }
            av_lp(@r[0], w, ln * per + 2 * k, av_ln(@a[0], w, src)); av_lp(@r[0], w, ln * per + 2 * k + 1, av_ln(@b[0], w, src));
        } }
        av_put(dst, @r[0], l256); return true;
    }
    // ---- compares, conversions, ucomis, horizontal add (map 1)
    if mp == 1 && oc == 0xc2 {                                                                                              // vcmpps / pd / ss / sd by the predicate in imm
        i64 w = 4; if pp == 1 || pp == 3 { w = 8; }
        bool scalar = pp >= 2;
        i64 cnt = nq * 8 / w; if scalar { cnt = 1; }
        for k in 0..4 { r[k] = a[k]; } if scalar { r[2] = 0; r[3] = 0; }
        for k in 0..cnt {
            double x = 0.0; double y = 0.0;
            if w == 4 { x = (double)x86_f32_of(av_ln(@a[0], 4, k)); y = (double)x86_f32_of(av_ln(@b[0], 4, k)); } else { x = x86_f64_of(av_ln(@a[0], 8, k)); y = x86_f64_of(av_ln(@b[0], 8, k)); }
            bool un = x != x || y != y; bool res = false; i64 pr = imm & 15;
            if pr == 0 { res = !un && x == y; } else if pr == 1 { res = !un && x < y; } else if pr == 2 { res = !un && x <= y; } else if pr == 3 { res = un; }
            else if pr == 4 { res = un || x != y; } else if pr == 5 { res = un || !(x < y); } else if pr == 6 { res = un || !(x <= y); } else if pr == 7 { res = !un; }
            else if pr == 8 { res = un || x == y; } else if pr == 9 { res = un || !(x >= y); } else if pr == 10 { res = un || !(x > y); } else if pr == 11 { res = false; }
            else if pr == 12 { res = !un && x != y; } else if pr == 13 { res = !un && x >= y; } else if pr == 14 { res = !un && x > y; } else { res = true; }
            i64 v = 0; if res { v = 0 - 1; }
            av_lp(@r[0], w, k, v);
        }
        av_put(dst, @r[0], l256 && !scalar); return true;
    }
    if mp == 1 && (oc == 0x2e || oc == 0x2f) {                                                                              // vucomiss / sd, vcomiss / sd
        i64 w = 4; if pp == 1 { w = 8; }
        av_rm(@b[0], 1); av_reg(dst, @a[0]);
        double x = 0.0; double y = 0.0;
        if w == 4 { x = (double)x86_f32_of(a[0] & 0xffffffff); y = (double)x86_f32_of(b[0] & 0xffffffff); } else { x = x86_f64_of(a[0]); y = x86_f64_of(b[0]); }
        x86_zf = 0; x86_pf = 0; x86_cf = 0; x86_of = 0; x86_sf = 0; x86_af = 0;
        if x != x || y != y { x86_zf = 1; x86_pf = 1; x86_cf = 1; } else if x < y { x86_cf = 1; } else if x == y { x86_zf = 1; }
        return true;
    }
    if mp == 1 && oc == 0x5b {                                                                                              // vcvtdq2ps (pp 0), vcvtps2dq (1), vcvttps2dq (2)
        for k in 0..(nq * 2) {
            i64 v = 0;
            if pp == 0 { v = x86_bits_of_f32((float)av_lns(@b[0], 4, k)); }
            else { double x = (double)x86_f32_of(av_ln(@b[0], 4, k)); v = 0 - 2147483648;
                if x == x && x > -2147483649.0 && x < 2147483648.0 { if pp == 2 { v = (i64)Math::trunc(x); } else { v = (i64)x86_round_d(x, 0); } } }
            av_lp(@r[0], 4, k, v);
        }
        av_put(dst, @r[0], l256); return true;
    }
    if mp == 1 && oc == 0x5a && pp == 0 {                                                                                   // vcvtps2pd: the source is the low half
        av_rm(@b[0], 2);
        for k in 0..nq { av_lp(@r[0], 8, k, x86_bits_of_f64((double)x86_f32_of(av_ln(@b[0], 4, k)))); }
        av_put(dst, @r[0], l256); return true;
    }
    if mp == 1 && (oc == 0x2a || oc == 0x2c) && pp >= 2 {                                                                   // vcvtsi2ss / sd, vcvttss2si / sd2si
        i64 w = 4; if x86_vx_w == 1 { w = 8; } bool dbl = pp == 3;
        if oc == 0x2a {
            i64 iv = x86_sx(x86_rm_read(w), w); r[0] = a[0]; r[1] = a[1];
            if dbl { r[0] = x86_bits_of_f64((double)iv); } else { r[0] = (a[0] & ~0xffffffff) | (x86_bits_of_f32((float)iv) & 0xffffffff); }
            av_put(dst, @r[0], false); return true;
        }
        av_rm(@b[0], 1); double x = 0.0;
        if dbl { x = x86_f64_of(b[0]); } else { x = (double)x86_f32_of(b[0] & 0xffffffff); }
        i64 lim = 2147483648; i64 v = 0 - 2147483648;
        if w == 8 { v = 0 - 9223372036854775807 - 1; }
        bool okr = false; if w == 4 { okr = x == x && x > -2147483649.0 && x < 2147483648.0; } else { okr = x == x && x >= -9223372036854775808.0 && x < 9223372036854775808.0; }
        if okr { v = (i64)Math::trunc(x); }
        x86_setr(dst, w, v, x86_rex); lim = 0; return true;
    }
    if mp == 1 && pp == 3 && oc == 0xf0 { av_rm(@b[0], nq); av_put(dst, @b[0], l256); return true; }
    if mp == 1 && pp == 1 && oc == 0xf6 {                                                                                   // vpsadbw
        for q in 0..nq { i64 sm = 0; for k in 0..8 { i64 x = av_ln(@a[0], 1, q * 8 + k); i64 y = av_ln(@b[0], 1, q * 8 + k); if x > y { sm = sm + x - y; } else { sm = sm + y - x; } } r[q] = sm; }
        av_put(dst, @r[0], l256); return true;
    }
    // ---- map 2: shuffles, min / max, multiplies, broadcasts, variable shifts, FMA
    if mp == 2 {
        if oc == 0x00 { for ln in 0..(nq / 2) { for k in 0..16 { i64 m = av_ln(@b[0], 1, ln * 16 + k); i64 v = 0; if (m & 128) == 0 { v = av_ln(@a[0], 1, ln * 16 + (m & 15)); } av_lp(@r[0], 1, ln * 16 + k, v); } } av_put(dst, @r[0], l256); return true; }      // vpshufb
        if oc >= 0x1c && oc <= 0x1e { i64 w = 1; if oc == 0x1d { w = 2; } if oc == 0x1e { w = 4; } for k in 0..(nq * 8 / w) { i64 v = av_lns(@b[0], w, k); if v < 0 { v = 0 - v; } av_lp(@r[0], w, k, v); } av_put(dst, @r[0], l256); return true; }   // vpabs
        if oc >= 0x01 && oc <= 0x08 && oc != 0x04 && oc != 0x00 {                                                           // vphaddw d, vphsubw d, vphaddsw, vphsubsw (no 0x04: pmaddubsw)
            bool sub = oc == 0x05 || oc == 0x06 || oc == 0x07; bool sat = oc == 0x03 || oc == 0x07;
            i64 w = 2; if oc == 0x02 || oc == 0x06 { w = 4; }
            if oc == 0x08 { return false; }
            i64 per = 16 / w;
            for ln in 0..(nq / 2) { for k in 0..per {
                i64 base = ln * per; i64 j = k; i64 x = 0; i64 y = 0;
                if k < per / 2 { x = av_lns(@a[0], w, base + 2 * k); y = av_lns(@a[0], w, base + 2 * k + 1); } else { j = k - per / 2; x = av_lns(@b[0], w, base + 2 * j); y = av_lns(@b[0], w, base + 2 * j + 1); }
                i64 v = x + y; if sub { v = x - y; } if sat { v = av_sat(v, 0 - 32768, 32767); }
                av_lp(@r[0], w, base + k, v);
            } }
            av_put(dst, @r[0], l256); return true;
        }
        if oc == 0x0e || oc == 0x0f { i64 w = 4; if oc == 0x0f { w = 8; } bool zf = true; bool cf = true; for k in 0..(nq * 8 / w) { i64 sg = 1 << (w * 8 - 1); if (av_ln(@a[0], w, k) & sg & av_ln(@b[0], w, k)) != 0 { zf = false; } if ((~av_ln(@a[0], w, k)) & sg & av_ln(@b[0], w, k)) != 0 { cf = false; } } x86_zf = 0; if zf { x86_zf = 1; } x86_cf = 0; if cf { x86_cf = 1; } x86_of = 0; x86_sf = 0; x86_af = 0; x86_pf = 0; return true; }   // vtestps, vtestpd
        if oc == 0x2b { for ln in 0..(nq / 2) { for k in 0..8 { i64 v = 0; if k < 4 { v = av_lns(@a[0], 4, ln * 4 + k); } else { v = av_lns(@b[0], 4, ln * 4 + k - 4); } av_lp(@r[0], 2, ln * 8 + k, av_sat(v, 0, 65535)); } } av_put(dst, @r[0], l256); return true; }       // vpackusdw
        if oc == 0x40 { for k in 0..(nq * 2) { av_lp(@r[0], 4, k, av_lns(@a[0], 4, k) * av_lns(@b[0], 4, k)); } av_put(dst, @r[0], l256); return true; }                                   // vpmulld
        if oc >= 0x38 && oc <= 0x3f {                                                                                       // pmin / pmax: 38 sb, 39 sd, 3a uw, 3b ud, 3c sb, 3d sd, 3e uw, 3f ud
            i64 w = 1; bool sg = true; i64 q = oc & 3;
            if q == 1 { w = 4; } else if q == 2 { w = 2; sg = false; } else if q == 3 { w = 4; sg = false; }
            for k in 0..(nq * 8 / w) {
                i64 x = 0; i64 y = 0;
                if sg { x = av_lns(@a[0], w, k); y = av_lns(@b[0], w, k); } else { x = av_ln(@a[0], w, k); y = av_ln(@b[0], w, k); }
                i64 v = x; if oc >= 0x3c { if y > x { v = y; } } else { if y < x { v = y; } }
                av_lp(@r[0], w, k, v);
            }
            av_put(dst, @r[0], l256); return true;
        }
        if oc == 0x29 || oc == 0x37 { for k in 0..nq { i64 x = a[k]; i64 y = b[k]; i64 v = 0; if oc == 0x29 { if x == y { v = 0 - 1; } } else { if x > y { v = 0 - 1; } } r[k] = v; } av_put(dst, @r[0], l256); return true; }     // pcmpeqq, pcmpgtq
        if oc == 0x58 || oc == 0x59 || oc == 0x78 || oc == 0x79 || oc == 0x18 || oc == 0x19 {                             // vpbroadcastd / q / b / w, vbroadcastss / sd: from the low part of the source
            i64 w = 4; if oc == 0x59 || oc == 0x19 { w = 8; } if oc == 0x78 { w = 1; } if oc == 0x79 { w = 2; }
            i64 v = av_ln(@b[0], w, 0);
            for k in 0..(nq * 8 / w) { av_lp(@r[0], w, k, v); }
            av_put(dst, @r[0], l256); return true;
        }
        if oc == 0x1a || oc == 0x5a { av_rm(@b[0], 2); r[0] = b[0]; r[1] = b[1]; r[2] = b[0]; r[3] = b[1]; av_put(dst, @r[0], true); return true; }                                          // vbroadcastf128 / vbroadcasti128 (memory)
        if oc == 0x45 || oc == 0x46 || oc == 0x47 {                                                                         // vpsrlv, vpsravd, vpsllv: each lane by its own count
            i64 w = 4; if x86_vx_w == 1 { w = 8; }
            for k in 0..(nq * 8 / w) {
                i64 x = av_ln(@a[0], w, k); i64 c = av_ln(@b[0], w, k); i64 v = 0;
                if oc == 0x46 { i64 xs = av_lns(@a[0], w, k); if c > w * 8 - 1 { c = w * 8 - 1; } v = xs >> c; }
                else if c >= 0 && c < w * 8 { if oc == 0x45 { v = x86_shr(x, c); } else { v = x << c; } }
                av_lp(@r[0], w, k, v);
            }
            av_put(dst, @r[0], l256); return true;
        }
        if oc == 0x36 { for k in 0..8 { av_lp(@r[0], 4, k, av_ln(@b[0], 4, av_ln(@a[0], 4, k) & 7)); } av_put(dst, @r[0], true); return true; }                        // vpermd: index in vvvv, data in r/m
        if oc == 0x16 { for k in 0..8 { av_lp(@r[0], 4, k, av_ln(@b[0], 4, av_ln(@a[0], 4, k) & 7)); } av_put(dst, @r[0], true); return true; }                        // vpermps
        if oc == 0x0c || oc == 0x0d { i64 w = 4; if oc == 0x0d { w = 8; } for k in 0..(nq * 8 / w) { av_lp(@r[0], w, k, av_ln(@b[0], w, k)); } for ln in 0..(nq / 2) { for k in 0..(16 / w) { i64 sel = av_ln(@b[0], w, ln * (16 / w) + k) & 3; i64 src = ln * (16 / w) + sel; if w == 8 { src = ln * 2 + (av_ln(@b[0], 8, ln * 2 + k) >> 1 & 1); } av_lp(@r[0], w, ln * (16 / w) + k, av_ln(@a[0], w, src)); } } av_put(dst, @r[0], l256); return true; }   // vpermilps / pd by a vector
        if oc == 0x17 { bool zf = true; bool cf = true; for k in 0..nq { if (a[k] & b[k]) != 0 { zf = false; } if ((~a[k]) & b[k]) != 0 { cf = false; } } x86_zf = 0; if zf { x86_zf = 1; } x86_cf = 0; if cf { x86_cf = 1; } x86_of = 0; x86_sf = 0; x86_af = 0; x86_pf = 0; return true; }   // vptest
        if oc >= 0x20 && oc <= 0x25 || oc >= 0x30 && oc <= 0x35 {                                                           // vpmovsx / vpmovzx: bw wd dq (and the longer ones): the source is the low part of r/m
            bool sx = oc < 0x30; i64 kind = oc & 7;
            i64 sw = 1; i64 dw = 2; if kind == 1 { sw = 1; dw = 4; } if kind == 2 { sw = 1; dw = 8; } if kind == 3 { sw = 2; dw = 4; } if kind == 4 { sw = 2; dw = 8; } if kind == 5 { sw = 4; dw = 8; }
            if kind == 0 { dw = 2; }
            av_rm(@b[0], 2);
            for k in 0..(nq * 8 / dw) { i64 v = av_ln(@b[0], sw, k); if sx { v = x86_sx(v, sw); } av_lp(@r[0], dw, k, v); }
            av_put(dst, @r[0], l256); return true;
        }
        if oc >= 0x96 && oc <= 0xbf {                                                                                       // FMA3: 9x = 132, ax = 213, bx = 231; the low nibble tells the operation
            i64 form = 132; if oc >= 0xa0 && oc <= 0xaf { form = 213; } if oc >= 0xb0 { form = 231; }
            i64 low = oc & 15;
            if low < 6 { return false; }
            bool scalar = low == 9 || low == 11 || low == 13 || low == 15;
            i64 w = 4; if x86_vx_w == 1 { w = 8; }
            i64 cnt = nq * 8 / w; if scalar { cnt = 1; }
            i64 d[4]; av_reg(dst, @d[0]);
            if scalar { av_rm(@b[0], 1); }
            for k in 0..4 { r[k] = d[k]; }
            for k in 0..cnt {
                i64 xd = av_ln(@d[0], w, k); i64 xa = av_ln(@a[0], w, k); i64 xb = av_ln(@b[0], w, k);
                i64 m1 = xd; i64 m2 = xb; i64 ad = xa;                                       // 132: dst = dst * src3 + src2
                if form == 213 { m1 = xa; m2 = xd; ad = xb; }                                // 213: dst = src2 * dst + src3
                if form == 231 { m1 = xa; m2 = xb; ad = xd; }                                // 231: dst = src2 * src3 + dst
                double x = 0.0; double y = 0.0; double z = 0.0;
                if w == 4 { x = (double)x86_f32_of(m1); y = (double)x86_f32_of(m2); z = (double)x86_f32_of(ad); } else { x = x86_f64_of(m1); y = x86_f64_of(m2); z = x86_f64_of(ad); }
                bool negp = false; bool negc = false;
                if low == 10 || low == 11 { negc = true; }                                   // fmsub
                if low == 12 || low == 13 { negp = true; }                                   // fnmadd
                if low == 14 || low == 15 { negp = true; negc = true; }                      // fnmsub
                if low == 6 { if (k & 1) == 0 { negc = true; } }                             // fmaddsub: the even lanes subtract, the odd lanes add
                if low == 7 { if (k & 1) == 1 { negc = true; } }                             // fmsubadd
                if negp { x = Math::from_bits(Math::to_bits(x) xor (1 << 63)); }
                if negc { z = Math::from_bits(Math::to_bits(z) xor (1 << 63)); }
                double res = av_fma(x, y, z);
                if w == 4 { av_lp(@r[0], 4, k, x86_bits_of_f32((float)res)); } else { av_lp(@r[0], 8, k, x86_bits_of_f64(res)); }
            }
            av_put(dst, @r[0], l256 && !scalar); return true;
        }
    }
    // ---- map 3: shuffles and blends by an immediate
    if mp == 3 {
        if oc == 0x14 || oc == 0x15 || oc == 0x16 || oc == 0x17 {                                                           // vpextrb, vpextrw, vpextrd / q, vextractps: a lane of the xmm register (reg field) to r/m
            av_reg(dst, @a[0]);
            i64 w = 1; if oc == 0x15 { w = 2; } if oc == 0x16 { w = 4; if x86_vx_w == 1 { w = 8; } } if oc == 0x17 { w = 4; }
            i64 v = av_ln(@a[0], w, imm & (16 / w - 1));
            if x86_ismem == 1 { x86_wr(x86_ea, w, v); } else { x86_setr(x86_mdrm, 8, v, 0); }
            return true;
        }
        if oc == 0x20 || oc == 0x22 {                                                                                       // vpinsrb, vpinsrd / q: the xmm of vvvv with a lane from a register or memory
            i64 w = 1; if oc == 0x22 { w = 4; if x86_vx_w == 1 { w = 8; } }
            i64 v = 0;
            if x86_ismem == 1 { v = x86_rd(x86_ea, w); } else { v = x86_getr(x86_mdrm, 8, x86_rex); }
            for k in 0..2 { r[k] = a[k]; }
            av_lp(@r[0], w, imm & (16 / w - 1), v);
            av_put(dst, @r[0], false); return true;
        }
        if oc == 0x21 {                                                                                                     // vinsertps
            i64 sd = 0;
            if x86_ismem == 1 { sd = x86_rd(x86_ea, 4); } else { i64 t[4]; av_reg(x86_mdrm, @t[0]); sd = av_ln(@t[0], 4, (imm >> 6) & 3); }
            r[0] = a[0]; r[1] = a[1];
            av_lp(@r[0], 4, (imm >> 4) & 3, sd);
            for k in 0..4 { if ((imm >> k) & 1) != 0 { av_lp(@r[0], 4, k, 0); } }
            av_put(dst, @r[0], false); return true;
        }
        if oc == 0x18 || oc == 0x38 { for k in 0..4 { r[k] = a[k]; } if (imm & 1) == 0 { r[0] = b[0]; r[1] = b[1]; } else { r[2] = b[0]; r[3] = b[1]; } av_put(dst, @r[0], true); return true; }      // vinsertf128, vinserti128 (the 128 bit source is in the low part of r/m)
        if oc == 0x19 || oc == 0x39 {                                                                                       // vextractf128, vextracti128: from the register (reg field) to r/m
            av_reg(dst, @a[0]);
            i64 o0 = a[0]; i64 o1 = a[1]; if (imm & 1) == 1 { o0 = a[2]; o1 = a[3]; }
            if x86_ismem == 1 { x86_wr(x86_ea, 8, o0); x86_wr(x86_ea + 8, 8, o1); } else { r[0] = o0; r[1] = o1; av_put(x86_mdrm, @r[0], false); }
            return true;
        }
        if oc == 0x40 {                                                                                                     // vdpps: per 128 bit lane, the products chosen by imm[7:4], summed (p0 + p1) + (p2 + p3), put in the lanes chosen by imm[3:0]
            for ln in 0..(nq / 2) {
                double ps[4];
                for k in 0..4 { ps[k] = 0.0; if ((imm >> (4 + k)) & 1) != 0 { ps[k] = (double)((float)((double)x86_f32_of(av_ln(@a[0], 4, ln * 4 + k)) * (double)x86_f32_of(av_ln(@b[0], 4, ln * 4 + k)))); } }
                float t01 = (float)(ps[0] + ps[1]); float t23 = (float)(ps[2] + ps[3]);
                float sm = (float)((double)t01 + (double)t23);
                for k in 0..4 { i64 v = 0; if ((imm >> k) & 1) != 0 { v = x86_bits_of_f32(sm); } av_lp(@r[0], 4, ln * 4 + k, v); }
            }
            av_put(dst, @r[0], l256); return true;
        }
        if oc == 0x06 || oc == 0x46 {                                                                                       // vperm2f128, vperm2i128: each half from one of the four halves, or zero
            for h in 0..2 {
                i64 sel = (imm >> (4 * h)) & 15; i64 q0 = 0; i64 q1 = 0;
                if (sel & 8) == 0 { i64 s = sel & 3; if s == 0 { q0 = a[0]; q1 = a[1]; } else if s == 1 { q0 = a[2]; q1 = a[3]; } else if s == 2 { q0 = b[0]; q1 = b[1]; } else { q0 = b[2]; q1 = b[3]; } }
                r[2 * h] = q0; r[2 * h + 1] = q1;
            }
            av_put(dst, @r[0], true); return true;
        }
        if oc == 0x00 || oc == 0x01 { for k in 0..4 { av_lp(@r[0], 8, k, av_ln(@b[0], 8, (imm >> (2 * k)) & 3)); } av_put(dst, @r[0], true); return true; }               // vpermq, vpermpd
        if oc == 0x04 { for ln in 0..(nq / 2) { for k in 0..4 { av_lp(@r[0], 4, ln * 4 + k, av_ln(@b[0], 4, ln * 4 + ((imm >> (2 * k)) & 3))); } } av_put(dst, @r[0], l256); return true; }   // vpermilps by an immediate
        if oc == 0x0f { for ln in 0..(nq / 2) { for k in 0..16 { i64 j = k + imm; i64 v = 0; if j < 16 { v = av_ln(@b[0], 1, ln * 16 + j); } else if j < 32 { v = av_ln(@a[0], 1, ln * 16 + j - 16); } av_lp(@r[0], 1, ln * 16 + k, v); } } av_put(dst, @r[0], l256); return true; }   // vpalignr
        if oc == 0x0e { for ln in 0..(nq / 2) { for k in 0..8 { i64 v = av_ln(@a[0], 2, ln * 8 + k); if ((imm >> k) & 1) != 0 { v = av_ln(@b[0], 2, ln * 8 + k); } av_lp(@r[0], 2, ln * 8 + k, v); } } av_put(dst, @r[0], l256); return true; }   // vpblendw
        if oc == 0x02 { for k in 0..(nq * 2) { i64 v = av_ln(@a[0], 4, k); if ((imm >> k) & 1) != 0 { v = av_ln(@b[0], 4, k); } av_lp(@r[0], 4, k, v); } av_put(dst, @r[0], l256); return true; }                                   // vpblendd
        if oc == 0x0c { for k in 0..(nq * 2) { i64 v = av_ln(@a[0], 4, k); if ((imm >> k) & 1) != 0 { v = av_ln(@b[0], 4, k); } av_lp(@r[0], 4, k, v); } av_put(dst, @r[0], l256); return true; }                                   // vblendps
        if oc == 0x0d { for k in 0..nq { i64 v = a[k]; if ((imm >> k) & 1) != 0 { v = b[k]; } r[k] = v; } av_put(dst, @r[0], l256); return true; }                                                                              // vblendpd
        if oc == 0x4a || oc == 0x4b || oc == 0x4c {                                                                         // vblendvps, vblendvpd, vpblendvb: the mask register is in the high 4 bits of the immediate
            i64 m[4]; av_reg((imm >> 4) & 15, @m[0]);
            i64 w = 4; if oc == 0x4b { w = 8; } if oc == 0x4c { w = 1; }
            for k in 0..(nq * 8 / w) { i64 v = av_ln(@a[0], w, k); if x86_shr(av_ln(@m[0], w, k), w * 8 - 1) == 1 { v = av_ln(@b[0], w, k); } av_lp(@r[0], w, k, v); }
            av_put(dst, @r[0], l256); return true;
        }
        if oc == 0x08 || oc == 0x09 {                                                                                       // vroundps, vroundpd
            i64 w = 4; if oc == 0x09 { w = 8; }
            for k in 0..(nq * 8 / w) { if w == 4 { double x0 = (double)x86_f32_of(av_ln(@b[0], 4, k)); double y = x86_round_d(x0, imm); if y == 0.0 && (av_ln(@b[0], 4, k) >> 31) == 1 { y = Math::from_bits(1 << 63); } av_lp(@r[0], 4, k, x86_bits_of_f32((float)y)); } else { double x0 = x86_f64_of(av_ln(@b[0], 8, k)); double y = x86_round_d(x0, imm); if y == 0.0 && (av_ln(@b[0], 8, k) >> 63) == 1 { y = Math::from_bits(1 << 63); } av_lp(@r[0], 8, k, x86_bits_of_f64(y)); } }
            av_put(dst, @r[0], l256); return true;
        }
        return false;
    }
    return false;
}

// ---------- SSE4.2 string compare: pcmpestrm (3a 60), pcmpestri (61), pcmpistrm (62), pcmpistri (63). A = the xmm register, B = r/m.
// imm8: bits 1..0 the element (0 u8, 1 u16, 2 s8, 3 s16); bits 3..2 how (0 equal any, 1 ranges, 2 equal each, 3 equal ordered); bits 5..4 the polarity; bit 6 the output (the highest / lowest index, or a byte mask / bit mask).
bool x86_pcmpstr(i64 op3) {
    x86_modrm(1);
    i64 imm = x86_fetch8();
    i64 b0 = x86_xm_lo(8); i64 b1 = x86_xm_hi();
    i64 a0 = x86_xl[x86_mdreg]; i64 a1 = x86_xh[x86_mdreg];
    i64 w = 1; if (imm & 1) == 1 { w = 2; }
    bool sg = (imm & 2) != 0;
    i64 n = 16 / w;
    i64 la = n; i64 lb = n;
    if op3 == 0x60 || op3 == 0x61 {                                          // explicit lengths: eax and edx (rax, rdx with REX.W), the absolute value, at most n
        i64 ea = x86_r[0]; i64 ed = x86_r[2];
        if x86_rexw == 0 { ea = x86_sx(ea & 0xffffffff, 4); ed = x86_sx(ed & 0xffffffff, 4); }
        if ea < 0 { ea = 0 - ea; } if ed < 0 { ed = 0 - ed; }
        if ea < n { la = ea; } if ed < n { lb = ed; }
    } else {                                                                 // implicit: up to the first zero element
        la = n; lb = n;
        for k in 0..n { if x86_ln(a0, a1, w, n - 1 - k) == 0 { la = n - 1 - k; } if x86_ln(b0, b1, w, n - 1 - k) == 0 { lb = n - 1 - k; } }
    }
    i64 agg = (imm >> 2) & 3;
    i64 res = 0;
    for j in 0..n {
        i64 bj = x86_ln(b0, b1, w, j); if sg { bj = x86_lns(b0, b1, w, j); }
        bool bv = j < lb; bool r = false;
        if agg == 0 {
            if bv { for i in 0..n { if i < la { i64 ai = x86_ln(a0, a1, w, i); if sg { ai = x86_lns(a0, a1, w, i); } if ai == bj { r = true; } } } }
        } else if agg == 1 {
            if bv { for i in 0..(n / 2) { if 2 * i + 1 < la {
                i64 lo = x86_ln(a0, a1, w, 2 * i); i64 hi = x86_ln(a0, a1, w, 2 * i + 1);
                if sg { lo = x86_lns(a0, a1, w, 2 * i); hi = x86_lns(a0, a1, w, 2 * i + 1); }
                if bj >= lo && bj <= hi { r = true; } } } }
        } else if agg == 2 {
            bool av = j < la;
            if !av && !bv { r = true; } else if av && bv { i64 ai = x86_ln(a0, a1, w, j); if sg { ai = x86_lns(a0, a1, w, j); } r = ai == bj; }
        } else {
            r = true;
            for i in 0..(n - j) {
                bool av = i < la; bool bk = (i + j) < lb;
                if av { if !bk { r = false; } else { i64 ai = x86_ln(a0, a1, w, i); i64 bb = x86_ln(b0, b1, w, i + j); if ai != bb { r = false; } } }
            }
        }
        if r { res = res | (1 << j); }
    }
    i64 pol = (imm >> 4) & 3; i64 full = (1 << n) - 1;
    if pol == 1 { res = (~res) & full; }
    else if pol == 3 { i64 vm = (1 << lb) - 1; res = res xor vm; }
    res = res & full;
    x86_cf = 0; if res != 0 { x86_cf = 1; }
    x86_zf = 0; if lb < n { x86_zf = 1; }
    x86_sf = 0; if la < n { x86_sf = 1; }
    x86_of = res & 1; x86_af = 0; x86_pf = 0;
    if op3 == 0x61 || op3 == 0x63 {
        i64 idx = n;
        if res != 0 { if (imm & 0x40) != 0 { for k in 0..n { if ((res >> k) & 1) == 1 { idx = k; } } } else { for k in 0..n { if ((res >> (n - 1 - k)) & 1) == 1 { idx = n - 1 - k; } } } }
        x86_setr(1, 4, idx, 0);
        return true;
    }
    i64 m0 = 0; i64 m1 = 0;
    if (imm & 0x40) != 0 { i64 mm[2]; mm[0] = 0; mm[1] = 0; for k in 0..n { if ((res >> k) & 1) == 1 { x86_lnput(@mm[0], w, k, (1 << (w * 8)) - 1); } } m0 = mm[0]; m1 = mm[1]; }
    else { m0 = res; }
    x86_xl[0] = m0; x86_xh[0] = m1;
    return true;
}

// ---------- the rest of SSE3 / SSE4.1 (group 4): haddps/pd, hsubps/pd, addsubps/pd, lddqu, rcpps/ss, rsqrtps/ss, maskmovdqu, phminposuw, dpps, dppd, mpsadbw
// (rcp and rsqrt give the correctly rounded 1/x and 1/sqrt(x): the real chips give an approximation of 12 bits, so a program must not depend on its last bits)
bool x86_sse3_misc(i64 op2) {
    if op2 == 0xf0 && x86_pfxf2 == 0 { return false; }
    if (op2 == 0x7c || op2 == 0x7d || op2 == 0xd0) && x86_pfx66 == 0 && x86_pfxf2 == 0 { return false; }
    if (op2 == 0x52 || op2 == 0x53) && (x86_pfx66 == 1 || x86_pfxf2 == 1) { return false; }
    if op2 == 0xf7 && x86_pfx66 == 0 { return false; }
    x86_modrm(0);
    i64 s0 = x86_xm_lo(8); i64 s1 = x86_xm_hi();
    if op2 == 0xf7 {                                                         // maskmovdqu: the bytes of xmm (reg) whose mask byte (r/m, a register) has the top bit are stored at [rdi]
        i64 m0 = x86_xl[x86_mdrm]; i64 m1 = x86_xh[x86_mdrm];
        for k in 0..16 { if x86_ln(m0, m1, 1, k) >= 128 { x86_wr(x86_r[7] + k, 1, x86_ln(x86_xl[x86_mdreg], x86_xh[x86_mdreg], 1, k)); } }
        return true;
    }
    if op2 == 0xf0 { x86_xl[x86_mdreg] = s0; x86_xh[x86_mdreg] = s1; return true; }
    i64 d0 = x86_xl[x86_mdreg]; i64 d1 = x86_xh[x86_mdreg];
    i64 r[2]; r[0] = d0; r[1] = d1;
    if op2 == 0x52 || op2 == 0x53 {
        i64 cnt = 4; if x86_pfxf3 == 1 { cnt = 1; }
        for k in 0..cnt {
            double x = (double)x86_f32_of(x86_ln(s0, s1, 4, k));
            double y = 1.0 / x; if op2 == 0x52 { y = 1.0 / Math::sqrt(x); }
            i64 bits = x86_bits_of_f32((float)y);
            if op2 == 0x52 && x < 0.0 { bits = 0xffc00000; }                         // the "indefinite" NaN of an invalid operation
            x86_lnput(@r[0], 4, k, bits);
        }
    } else if x86_pfx66 == 1 {                                               // the pd forms
        double a0 = x86_f64_of(d0); double a1 = x86_f64_of(d1); double b0 = x86_f64_of(s0); double b1 = x86_f64_of(s1);
        if op2 == 0x7c { r[0] = x86_bits_of_f64(a0 + a1); r[1] = x86_bits_of_f64(b0 + b1); }
        else if op2 == 0x7d { r[0] = x86_bits_of_f64(a0 - a1); r[1] = x86_bits_of_f64(b0 - b1); }
        else { r[0] = x86_bits_of_f64(a0 - b0); r[1] = x86_bits_of_f64(a1 + b1); }
    } else {                                                                 // the ps forms (F2)
        double a[4]; double b[4];
        for k in 0..4 { a[k] = (double)x86_f32_of(x86_ln(d0, d1, 4, k)); b[k] = (double)x86_f32_of(x86_ln(s0, s1, 4, k)); }
        double o[4];
        if op2 == 0x7c { o[0] = a[0] + a[1]; o[1] = a[2] + a[3]; o[2] = b[0] + b[1]; o[3] = b[2] + b[3]; }
        else if op2 == 0x7d { o[0] = a[0] - a[1]; o[1] = a[2] - a[3]; o[2] = b[0] - b[1]; o[3] = b[2] - b[3]; }
        else { o[0] = a[0] - b[0]; o[1] = a[1] + b[1]; o[2] = a[2] - b[2]; o[3] = a[3] + b[3]; }
        for k in 0..4 { x86_lnput(@r[0], 4, k, x86_bits_of_f32((float)o[k])); }
    }
    x86_xl[x86_mdreg] = r[0]; x86_xh[x86_mdreg] = r[1];
    return true;
}
bool x86_phminpos() {
    x86_modrm(0);
    i64 s0 = x86_xm_lo(8); i64 s1 = x86_xm_hi();
    i64 best = x86_ln(s0, s1, 2, 0); i64 bi = 0;
    for k in 1..8 { i64 v = x86_ln(s0, s1, 2, k); if v < best { best = v; bi = k; } }
    x86_xl[x86_mdreg] = best | (bi << 16); x86_xh[x86_mdreg] = 0;
    return true;
}
bool x86_dp_mpsad(i64 op3) {
    x86_modrm(1);
    i64 imm = x86_fetch8();
    i64 s0 = x86_xm_lo(8); i64 s1 = x86_xm_hi();
    i64 d0 = x86_xl[x86_mdreg]; i64 d1 = x86_xh[x86_mdreg];
    i64 r[2]; r[0] = 0; r[1] = 0;
    if op3 == 0x42 {                                                         // mpsadbw: 8 sums of 4 absolute differences
        i64 o1 = ((imm >> 2) & 1) * 4; i64 o2 = (imm & 3) * 4;
        for k in 0..8 {
            i64 sm = 0;
            for i in 0..4 { i64 x = x86_ln(d0, d1, 1, k + o1 + i); i64 y = x86_ln(s0, s1, 1, o2 + i); if x > y { sm = sm + x - y; } else { sm = sm + y - x; } }
            x86_lnput(@r[0], 2, k, sm);
        }
    } else if op3 == 0x40 {                                                  // dpps
        double ps[4];
        for k in 0..4 { ps[k] = 0.0; if ((imm >> (4 + k)) & 1) != 0 { ps[k] = (double)((float)((double)x86_f32_of(x86_ln(d0, d1, 4, k)) * (double)x86_f32_of(x86_ln(s0, s1, 4, k)))); } }
        float t01 = (float)(ps[0] + ps[1]); float t23 = (float)(ps[2] + ps[3]);
        float sm = (float)((double)t01 + (double)t23);
        for k in 0..4 { if ((imm >> k) & 1) != 0 { x86_lnput(@r[0], 4, k, x86_bits_of_f32(sm)); } }
    } else {                                                                 // dppd
        double p0 = 0.0; double p1 = 0.0;
        if ((imm >> 4) & 1) != 0 { p0 = x86_f64_of(d0) * x86_f64_of(s0); } if ((imm >> 5) & 1) != 0 { p1 = x86_f64_of(d1) * x86_f64_of(s1); }
        i64 v = x86_bits_of_f64(p0 + p1);
        if (imm & 1) != 0 { r[0] = v; } if (imm & 2) != 0 { r[1] = v; }
    }
    x86_xl[x86_mdreg] = r[0]; x86_xh[x86_mdreg] = r[1];
    return true;
}
