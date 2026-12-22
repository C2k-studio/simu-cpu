// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
// distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
// simu: the PC board, stage P1 (docs/pc-boot.md): a 16-bit real-mode core that runs a boot sector. It borrows the
// memory, the registers x86_r[], the flags and x86_alu / x86_cond of the x86-64 core (simu-x86.j). The BIOS is native:
// INT 10h AH=0Eh prints a character, INT 16h AH=0 reads one, INT 19h / hlt stop the machine. Not yet: shifts, mul/div,
// 0F xx, protected mode (stages P2 to P5).

char pc_ob[8];
// ---------- devices: PIC 8259 (master), PIT 8253 channel 0, serial port, a few stubs
i64 pc_if;                       // the interrupt flag
i64 pc_hlt;                      // 1: waiting for an interrupt (hlt with IF set)
i64 pc_imr;                      // PIC mask register
i64 pc_isr;                      // 1: IRQ0 is in service (waiting for EOI)
i64 pc_icw; i64 pc_pic_base = 8;      // the initialisation words of the PIC: the vector of IRQ0
i64 pc_irq0;                     // 1: IRQ0 is raised
i64 pc_pit_on; i64 pc_pit_reload; i64 pc_pit_next; i64 pc_pit_lo;
i64 pc_printed;                  // 1: something went out through INT 10h or the serial port


i64 pc_sb[6];                    // the base of each segment (real mode: selector * 16; protected mode: from the GDT)
i64 pc_pe;                       // 1: protected mode (CR0.PE)
i64 pc_cs32; i64 pc_ss32;        // the D bit of the code segment, the B bit of the stack segment
i64 pc_ipm = 0xffff; i64 pc_spm = 0xffff;   // masks of the instruction pointer and the stack pointer
i64 pc_pmask = 0xfffff;          // physical address mask (1 MiB in real mode: the A20 line is off)
i64 pc_cr[5];
i64 pc_gdt_base; i64 pc_gdt_lim; i64 pc_idt_base; i64 pc_idt_lim;
i64 pc_lma; i64 pc_cs64;         // long mode is active, and the code segment is a 64 bit one
i64 pc_tr_base; i64 pc_kgs;     // the TSS base (ltr), KERNEL_GS_BASE (swapgs)
i64 pc_efer; i64 pc_star; i64 pc_lstar; i64 pc_sfmask;
i64 pc_sv[16];                   // the registers before an instruction (given back when it faults)
i64 pc_asz;                      // 2 or 4: the address size of this instruction
i64 pc_seg[6];                   // es cs ss ds fs gs: the selectors (real mode: the base is the selector times 16)
i64 pc_mod; i64 pc_reg; i64 pc_rm; i64 pc_ea; i64 pc_easeg;
i64 pc_osz;                      // 2, or 4 after the prefix 66
i64 pc_segov;                    // the segment prefix of this instruction, -1 if none
i64 pc_halted;
i64 pc_trace;                    // SIMUCLI_PCTRACE=1: the address of each instruction on the standard error
i64 pc_secsize = 512;            // 2048 when the image is a CD (El Torito)
i64 pc_cd_lba;                   // the first sector of the boot image on the CD (2048 byte sectors)
i64 pc_boot_drive = 0x80;
i64 pc_a20;                      // 1: the A20 line is on (addresses above 1 MiB do not wrap)
i64 pc_tty_keys;                  // 1 while the prompt runs the program on a terminal: a key that is typed is taken at once (INT 16h AH=1 asks the terminal, it does not wait)
i64 pc_kbc_cmd;                  // the keyboard controller: the last command (D1 = write the output port)
char pc_keys[4096]; i64 pc_nkeys; i64 pc_kpos;   // the keys waiting (a pipe or a file on the standard input is read at the start)
i64 pc_n;                        // instructions run

i64 pc_lin(i64 s, i64 off) {
    if pc_pe == 0 { return (pc_sb[s] + (off & 0xffff)) & pc_pmask; }
    return (pc_sb[s] + off) & 0xffffffff;
}

i64 pc_rd(i64 a, i64 size) {
    i64 v = 0;
    for i in 0..size { v = v | (x86_rd8((a + i) & pc_pmask) << (8 * i)); }
    return v;
}
i64 pc_watch = -1;                // SIMUCLI_PCWATCH=HEXADDRESS: every write to that address is shown on the standard error
void pc_wr(i64 a, i64 size, i64 v) {
    if pc_watch >= 0 && a <= pc_watch && pc_watch < a + size { jerr << "write " << tohex(a) << " size " << tohex(size) << " value " << tohex(v) << " at " << tohex(pc_seg[1]) << ":" << tohex(x86_rip) << "\n"; }
    for i in 0..size { x86_wr8((a + i) & pc_pmask, (v >> (8 * i)) & 255); }
}

i64 pc_fetch8() { i64 v = x86_rd8(pc_lin(1, x86_rip)); x86_rip = (x86_rip + 1) & pc_ipm; return v; }
i64 pc_fetch16() { i64 lo = pc_fetch8(); return lo | (pc_fetch8() << 8); }
i64 pc_imm(i64 size) {
    if size == 1 { return pc_fetch8(); }
    if size == 2 { return pc_fetch16(); }
    i64 lo = pc_fetch16();
    return lo | (pc_fetch16() << 16);
}

void pc_push(i64 v, i64 size) {
    x86_r[4] = (x86_r[4] - size) & pc_spm;
    pc_wr(pc_lin(2, x86_r[4]), size, v);
}
i64 pc_pop(i64 size) {
    i64 v = pc_rd(pc_lin(2, x86_r[4]), size);
    x86_r[4] = (x86_r[4] + size) & pc_spm;
    return v;
}

// load a segment register: real mode shifts the selector, protected mode reads the descriptor from the GDT (limits and rights are not checked yet)
void pc_setseg0(i64 i, i64 sel) {
    sel = sel & 0xffff;
    pc_seg[i] = sel;
    if pc_pe == 0 {
        pc_sb[i] = sel << 4;
        if i == 1 { pc_cs32 = 0; pc_cs64 = 0; pc_ipm = 0xffff; }
        if i == 2 { pc_ss32 = 0; pc_spm = 0xffff; }
        return;
    }
    i64 d = pc_gdt_base + (sel & 0xfff8);
    i64 lo = pc_rd(d, 4); i64 hi = pc_rd(d + 4, 4);
    pc_sb[i] = ((lo >> 16) & 0xffff) | ((hi & 255) << 16) | (hi & 0xff000000);
    i64 db = (hi >> 22) & 1;
    if i == 1 { pc_cs64 = 0; if pc_lma == 1 && ((hi >> 21) & 1) == 1 { pc_cs64 = 1; } }
    if i == 1 { pc_cs32 = db; if db == 1 { pc_ipm = 0xffffffff; } else { pc_ipm = 0xffff; } }
    if i == 2 { pc_ss32 = db; if db == 1 { pc_spm = 0xffffffff; } else { pc_spm = 0xffff; } }
}

// the tables of the CPU (GDT, IDT, TSS) are read with the rights of the CPU, not of the program that runs
void pc_setseg(i64 i, i64 sel) {
    i64 keep = x86_cpl;
    x86_cpl = 0;
    pc_setseg0(i, sel);
    if i == 1 { x86_cpl = sel & 3; if pc_pe == 0 { x86_cpl = 0; } } else { x86_cpl = keep; }
}

// the 32-bit addressing forms (with the SIB byte)
void pc_modrm32() {
    i64 ea = 0; i64 sg = 3; i64 r = pc_rm;
    if r == 4 {
        i64 sib = pc_fetch8();
        i64 base = sib & 7; i64 idx = (sib >> 3) & 7; i64 sc = sib >> 6;
        if base == 5 && pc_mod == 0 { ea = pc_imm(4); } else { ea = x86_r[base] & 0xffffffff; if base == 4 || base == 5 { sg = 2; } }
        if idx != 4 { ea = ea + ((x86_r[idx] & 0xffffffff) << sc); }
    } else if r == 5 && pc_mod == 0 { ea = pc_imm(4); }
    else { ea = x86_r[r] & 0xffffffff; if r == 5 { sg = 2; } }
    if pc_mod == 1 { ea = ea + x86_sx(pc_fetch8(), 1); }
    else if pc_mod == 2 { ea = ea + x86_sx(pc_imm(4), 4); }
    pc_ea = ea & 0xffffffff;
    pc_easeg = sg;
    if pc_segov >= 0 { pc_easeg = pc_segov; }
}

// the 16-bit addressing forms of the ModRM byte
void pc_modrm() {
    i64 m = pc_fetch8();
    pc_mod = m >> 6; pc_reg = (m >> 3) & 7; pc_rm = m & 7;
    if pc_mod == 3 { return; }
    if pc_asz == 4 { pc_modrm32(); return; }
    i64 bx = x86_r[3]; i64 bp = x86_r[5]; i64 si = x86_r[6]; i64 di = x86_r[7];
    i64 ea = 0; i64 sg = 3; i64 r = pc_rm;
    if r == 0 { ea = bx + si; } else if r == 1 { ea = bx + di; }
    else if r == 2 { ea = bp + si; sg = 2; } else if r == 3 { ea = bp + di; sg = 2; }
    else if r == 4 { ea = si; } else if r == 5 { ea = di; }
    else if r == 6 { if pc_mod == 0 { ea = pc_fetch16(); } else { ea = bp; sg = 2; } }
    else { ea = bx; }
    if pc_mod == 1 { ea = ea + x86_sx(pc_fetch8(), 1); }
    else if pc_mod == 2 { ea = ea + pc_fetch16(); }
    pc_ea = ea & 0xffff;
    pc_easeg = sg;
    if pc_segov >= 0 { pc_easeg = pc_segov; }
}
i64 pc_rm_read(i64 size) {
    if pc_mod == 3 { return x86_getr(pc_rm, size, 0); }
    return pc_rd(pc_lin(pc_easeg, pc_ea), size);
}
void pc_rm_write(i64 size, i64 v) {
    if pc_mod == 3 { x86_setr(pc_rm, size, v, 0); return; }
    pc_wr(pc_lin(pc_easeg, pc_ea), size, v);
}

void pc_putc(i64 c) { pc_printed = 1; pc_ob[0] = (char)c; Sys::write(1, (void^)@pc_ob[0], 1); }
void pc_out(i64 port, i64 v) {
    v = v & 255;
    if port == 0x20 { if v == 0x20 { pc_isr = 0; } else if (v & 16) != 0 { pc_icw = 1; } }
    else if port == 0x21 {
        if pc_icw == 1 { pc_pic_base = v; pc_icw = 2; }
        else if pc_icw == 2 || pc_icw == 3 { pc_icw = pc_icw + 1; if pc_icw == 4 { pc_icw = 0; } }
        else { pc_imr = v; }
    }
    else if port == 0x43 { if (v >> 6) == 0 { pc_pit_lo = 0; } }
    else if port == 0x40 {
        if pc_pit_lo == 0 { pc_pit_reload = v; pc_pit_lo = 1; }
        else {
            pc_pit_reload = pc_pit_reload | (v << 8); pc_pit_lo = 0;
            if pc_pit_reload == 0 { pc_pit_reload = 65536; }
            pc_pit_on = 1; pc_pit_next = pc_n + pc_pit_reload * 4;   // one PIT tick = 4 instructions
        }
    }
    else if port == 0x3f8 { pc_putc(v); }
    else if port == 0x92 { pc_a20 = (v >> 1) & 1; pc_set_pmask(); }
    else if port == 0x64 { pc_kbc_cmd = v; if v == 0xdd { pc_a20 = 0; pc_set_pmask(); } else if v == 0xdf { pc_a20 = 1; pc_set_pmask(); } }
    else if port == 0x60 { if pc_kbc_cmd == 0xd1 { pc_a20 = (v >> 1) & 1; pc_set_pmask(); } pc_kbc_cmd = 0; }
}
void pc_set_pmask() {
    if pc_pe == 1 { pc_pmask = 0xffffffff; } else if pc_a20 == 1 { pc_pmask = 0x1fffff; } else { pc_pmask = 0xfffff; }
}
i64 pc_in(i64 port) {
    if port == 0x3fd { return 0x60; }
    if port == 0x92 { return pc_a20 << 1; }
    if port == 0x64 { return 0; }
    if port == 0x21 { return pc_imr; }
    if port == 0x60 || port == 0x64 || port == 0x71 { return 0; }
    return 255;
}


String pc_disk;                  // the whole disk image (INT 13h reads from it)
i64 pc_e820_n;

void pc_ah(i64 v) { x86_r[0] = (x86_r[0] & ~0xff00) | ((v & 255) << 8); }
void pc_reg16(i64 r, i64 v) { x86_r[r] = (x86_r[r] & ~0xffff) | (v & 0xffff); }

// copy COUNT sectors from the disk (LBA) to ES:BX style linear address; 0 ok
i64 pc_disk_read(i64 lba, i64 count, i64 dest) {
    i64 total = pc_disk.len / pc_secsize;
    if lba < 0 || lba + count > total { return 1; }
    for i in 0..count * pc_secsize { x86_wr8((dest + i) & pc_pmask, pc_disk[lba * pc_secsize + i] & 255); }
    return 0;
}

void pc_e820() {
    i64 idx = x86_r[3] & 0xffffffff;
    i64 base = 0; i64 len = 0; i64 typ = 1;
    if idx == 0 { base = 0; len = 0x9fc00; }
    else if idx == 1 { base = 0x100000; len = 0x3f00000; }          // 1 MiB .. 64 MiB
    else { x86_cf = 1; return; }
    i64 at = pc_lin(0, x86_r[7]);
    pc_wr(at, 4, base); pc_wr(at + 4, 4, 0); pc_wr(at + 8, 4, len); pc_wr(at + 12, 4, 0); pc_wr(at + 16, 4, typ);
    x86_r[0] = 0x534d4150; x86_r[1] = 20;
    if idx == 1 { x86_r[3] = 0; } else { x86_r[3] = idx + 1; }
    x86_cf = 0;
}

void pc_int(i64 n) {
    if pc_pe == 1 || pc_rd(n * 4, 4) != 0 { pc_deliver(n); return; }              // the vector table always has an entry in real mode
    pc_bios(n);
}
// the BIOS: every vector of the table points to F000:1000+n; a program that reaches that address calls this and returns as an iret
// that keeps the flags the BIOS function set (a BIOS function returns with retf 2)
void pc_bios(i64 n) {
    if n == 8 { pc_wr(0x46c, 4, pc_rd(0x46c, 4) + 1); pc_isr = 0; return; }       // the timer: the tick counter of the BIOS data area
    i64 ah = (x86_r[0] >> 8) & 255;
    i64 al = x86_r[0] & 255;
    if n == 0x10 {
        if ah == 0x0e || ah == 0x09 || ah == 0x0a { pc_putc(al); }
        else if ah == 0x13 {                                         // write string ES:BP, CX characters
            i64 at = pc_lin(0, x86_r[5]); i64 len = x86_r[1] & 0xffff;
            for i in 0..len { pc_putc(x86_rd8(at + i)); }
        }
        else if ah == 0x0f { x86_r[0] = 0x5003; pc_reg16(3, 0); }
        else if ah == 0x03 { pc_reg16(1, 0); pc_reg16(2, 0); }
        return;
    }
    if n == 0x11 { x86_r[0] = 0x21; return; }
    if n == 0x12 { x86_r[0] = 640; return; }
    if n == 0x13 {
        i64 dl = x86_r[2] & 255;
        x86_cf = 0;
        if ah == 0x00 { pc_ah(0); }
        else if ah == 0x02 || ah == 0x03 {
            i64 ch = (x86_r[1] >> 8) & 255; i64 cl = x86_r[1] & 255; i64 dh = (x86_r[2] >> 8) & 255;
            i64 cyl = ch | ((cl & 0xc0) << 2); i64 sec = cl & 63;
            i64 lba = (cyl * 16 + dh) * 63 + sec - 1;
            if ah == 0x03 || sec == 0 || pc_disk_read(lba, al, pc_lin(0, x86_r[3])) != 0 { pc_ah(4); x86_cf = 1; } else { pc_ah(0); }
        }
        else if ah == 0x42 {                                         // extended read: the packet at DS:SI
            i64 dap = pc_lin(3, x86_r[6]);
            i64 cnt = pc_rd(dap + 2, 2); i64 off = pc_rd(dap + 4, 2); i64 seg = pc_rd(dap + 6, 2);
            i64 lba = pc_rd(dap + 8, 4);
            if pc_disk_read(lba, cnt, ((seg << 4) + off) & pc_pmask) != 0 { pc_ah(4); x86_cf = 1; } else { pc_ah(0); }
        }
        else if ah == 0x08 {
            i64 cyls = pc_disk.len / 512 / (16 * 63);
            if cyls > 1024 { cyls = 1024; }
            if cyls < 1 { cyls = 1; }
            i64 mc = cyls - 1;
            pc_ah(0); x86_r[3] = x86_r[3] & ~255;
            pc_reg16(1, ((mc & 255) << 8) | ((mc >> 2) & 0xc0) | 63);
            pc_reg16(2, (15 << 8) | 1);
        }
        else if ah == 0x48 {                                         // extended drive parameters at DS:SI
            i64 at = pc_lin(3, x86_r[6]);
            for i in 0..30 { x86_wr8(at + i, 0); }
            pc_wr(at, 2, 30); pc_wr(at + 16, 4, pc_disk.len / pc_secsize); pc_wr(at + 24, 2, pc_secsize);
            pc_ah(0);
        }
        else if ah == 0x4b && al == 1 {                              // El Torito: the status of the boot image, a packet at DS:SI
            i64 at = pc_lin(3, x86_r[6]);
            for i in 0..19 { x86_wr8(at + i, 0); }
            x86_wr8(at, 19); x86_wr8(at + 2, dl); pc_wr(at + 4, 4, pc_cd_lba);
            pc_ah(0);
        }
        else if ah == 0x41 { x86_r[3] = (x86_r[3] & ~0xffff) | 0xaa55; pc_ah(0x30); pc_reg16(1, 1); }
        else { pc_ah(1); x86_cf = 1; }
        return;
    }
    if n == 0x15 {
        if x86_r[0] == 0xe820 { pc_e820(); return; }
        if ah == 0x88 { pc_reg16(0, 0x3c00); x86_cf = 0; return; }
        if ah == 0x87 {                                              // copy extended memory: the descriptors at ES:SI, CX words
            i64 gd = pc_lin(0, x86_r[6]);
            i64 sb = pc_rd(gd + 0x12, 2) | (x86_rd8(gd + 0x14) << 16) | (x86_rd8(gd + 0x17) << 24);
            i64 db = pc_rd(gd + 0x1a, 2) | (x86_rd8(gd + 0x1c) << 16) | (x86_rd8(gd + 0x1f) << 24);
            i64 cnt = (x86_r[1] & 0xffff) * 2;
            for i in 0..cnt { x86_wr8(db + i, x86_rd8(sb + i)); }
            pc_ah(0); x86_cf = 0; return;
        }
        if ah == 0x24 { pc_ah(0x86); x86_cf = 1; return; }               // A20 support: not known, the guest uses ports 92h and 64h
        pc_ah(0x86); x86_cf = 1; return;
    }
    if n == 0x16 {
        if ah == 0 || ah == 0x10 {                                   // read a key (waits): AL the character, AH the scan code (only the code of Enter is known)
            i64 k = 0;
            if pc_kpos < pc_nkeys { k = pc_keys[pc_kpos] & 255; pc_kpos += 1; }
            else {                                                    // no key yet: wait for one on the terminal (the prompt makes it raw, a key at a time)
                i64 got = Sys::read(0, (void^)@pc_ob[0], 1);
                if got == 1 { k = pc_ob[0] & 255; }
            }
            if k == 10 { k = 13; }
            i64 sc = 0; if k == 13 { sc = 0x1c; } else if k == 27 { sc = 1; } else if k == 8 || k == 127 { sc = 0x0e; k = 8; }
            x86_r[0] = (x86_r[0] & ~0xffff) | (sc << 8) | k;
        } else if ah == 1 || ah == 0x11 {                            // is there a key? ZF = 1: no
            if pc_kpos >= pc_nkeys && pc_tty_keys == 1 { pc_take_key(); }                 // a key typed at the prompt while the program runs
            if pc_kpos < pc_nkeys {
                i64 k = pc_keys[pc_kpos] & 255; if k == 10 { k = 13; }
                i64 sc = 0; if k == 13 { sc = 0x1c; }
                x86_r[0] = (x86_r[0] & ~0xffff) | (sc << 8) | k; x86_zf = 0;
            } else { x86_zf = 1; }
        } else if ah == 2 { x86_r[0] = x86_r[0] & ~255; }
        return;
    }
    if n == 0x1a { if ah == 0 { x86_r[0] = 0; pc_reg16(1, 0); pc_reg16(2, 0); } else { x86_cf = 0; } return; }
    if n == 0x19 || n == 0x18 { pc_halted = 1; return; }
    jerr << host_prefix() << "pc: INT " << tohex(n) << " AH=" << tohex(ah) << " is not in the BIOS yet\n";
    pc_halted = 1; x86_exit_code = 1;
}

i64 pc_flags() {
    return x86_cf | 2 | (x86_pf << 2) | (x86_af << 4) | (x86_zf << 6) | (x86_sf << 7) | (pc_if << 9) | (x86_df << 10) | (x86_of << 11);
}
void pc_setflags(i64 f) {
    x86_cf = f & 1; x86_pf = (f >> 2) & 1; x86_af = (f >> 4) & 1; x86_zf = (f >> 6) & 1;
    pc_if = (f >> 9) & 1; x86_sf = (f >> 7) & 1; x86_df = (f >> 10) & 1; x86_of = (f >> 11) & 1;
}

// shifts and rotates (not rcl / rcr)
i64 pc_shift(i64 g, i64 v, i64 n, i64 size) {
    n = n & 31;
    if n == 0 { return v; }
    i64 m = x86_mask_of(size); i64 bits = size * 8;
    v = v & m;
    i64 r = v; i64 cf = x86_cf;
    if g == 0 { i64 k = n % bits; r = ((v << k) | (v >> (bits - k))) & m; x86_cf = r & 1; return r; }
    if g == 1 { i64 k = n % bits; r = ((v >> k) | (v << (bits - k))) & m; x86_cf = (r >> (bits - 1)) & 1; return r; }
    if g == 4 || g == 6 { r = (v << n) & m; if n <= bits { cf = (v >> (bits - n)) & 1; } else { cf = 0; } }
    else if g == 5 { r = v >> n; cf = (v >> (n - 1)) & 1; }
    else if g == 7 { i64 sv = x86_sx(v, size); r = (sv >> n) & m; cf = (sv >> (n - 1)) & 1; }
    else if g == 2 || g == 3 {
        i64 c = x86_cf;
        for k in 0..n % (bits + 1) {
            if g == 2 { i64 o = (v >> (bits - 1)) & 1; v = ((v << 1) | c) & m; c = o; }
            else { i64 o = v & 1; v = (v >> 1) | (c << (bits - 1)); c = o; }
        }
        x86_cf = c; return v;
    }
    else { pc_bad(0xd0 + g); return v; }
    x86_cf = cf; x86_zf = 0; if r == 0 { x86_zf = 1; }
    x86_sf = (r >> (bits - 1)) & 1; x86_of = 0;
    return r;
}

// group 3: F6 / F7
void pc_group3(i64 size) {
    pc_modrm();
    i64 m = x86_mask_of(size); i64 bits = size * 8;
    if pc_reg == 0 || pc_reg == 1 { x86_alu(4, pc_rm_read(size), pc_imm(size), size); return; }
    i64 v = pc_rm_read(size);
    if pc_reg == 2 { pc_rm_write(size, (~v) & m); return; }
    if pc_reg == 3 { pc_rm_write(size, x86_alu(5, 0, v, size)); return; }
    i64 lo = x86_r[0] & m;
    if pc_reg == 4 || pc_reg == 5 {
        i64 a = lo; i64 b = v;
        if pc_reg == 5 { a = x86_sx(lo, size); b = x86_sx(v, size); }
        i64 p = a * b;
        i64 high = x86_shr(p, bits) & m; i64 low = p & m;
        if size == 1 { pc_reg16(0, p & 0xffff); }
        else { x86_setr(0, size, low, 0); x86_setr(2, size, high, 0); }
        i64 c = 0; if high != 0 { c = 1; }
        if pc_reg == 5 { c = 0; if p != x86_sx(low, size) { c = 1; } }
        x86_cf = c; x86_of = c;
        return;
    }
    if v == 0 { jerr << host_prefix() << "pc: divide by zero at " << tohex(pc_seg[1]) << ":" << tohex(x86_rip) << "\n"; pc_halted = 1; x86_exit_code = 1; return; }
    i64 dividend = 0;
    if size == 1 { dividend = x86_r[0] & 0xffff; }
    else if size == 2 { dividend = ((x86_r[2] & 0xffff) << 16) | (x86_r[0] & 0xffff); }
    else { dividend = ((x86_r[2] & 0xffffffff) << 32) | (x86_r[0] & 0xffffffff); }
    i64 q = 0; i64 rem = 0;
    if pc_reg == 6 { if size == 4 && x86_ult(dividend, 0) == false && dividend < 0 { pc_halted = 1; x86_exit_code = 1; jerr << host_prefix() << "pc: 64-bit div is not supported yet\n"; return; } q = dividend / v; rem = dividend % v; }
    else {
        i64 dv = dividend; if size == 1 { dv = x86_sx(dividend, 2); } else if size == 2 { dv = x86_sx(dividend, 4); }
        i64 sv = x86_sx(v, size);
        q = dv / sv; rem = dv % sv;
    }
    if size == 1 { pc_reg16(0, ((rem & 255) << 8) | (q & 255)); }
    else { x86_setr(0, size, q & m, 0); x86_setr(2, size, rem & m, 0); }
}

// ---------- MSRs, control registers, CPUID
i64 pc_msr_read(i64 n) {
    if n == 0xc0000080 { return pc_efer; }
    if n == 0xc0000081 { return pc_star; }
    if n == 0xc0000082 { return pc_lstar; }
    if n == 0xc0000084 { return pc_sfmask; }
    if n == 0xc0000100 { return x86_fsbase; }
    if n == 0xc0000101 { return x86_gsbase; }
    if n == 0xc0000102 { return pc_kgs; }
    return 0;
}
void pc_msr_write(i64 n, i64 v) {
    if n == 0xc0000080 { pc_efer = v & 0x901; x86_nxe = (pc_efer >> 11) & 1; }
    else if n == 0xc0000081 { pc_star = v; }
    else if n == 0xc0000082 { pc_lstar = v; }
    else if n == 0xc0000084 { pc_sfmask = v; }
    else if n == 0xc0000100 { x86_fsbase = v; }
    else if n == 0xc0000101 { x86_gsbase = v; }
    else if n == 0xc0000102 { pc_kgs = v; }
}
void pc_cr_write(i64 idx, i64 v) {
    idx = idx % 5;
    if idx == 0 {
        pc_cr[0] = v & 0xffffffff;
        pc_pe = v & 1;
        pc_set_pmask();
        x86_wp = (v >> 16) & 1;
        i64 pg = (v >> 31) & 1;
        if pg == 1 && (pc_efer & 0x100) != 0 && (pc_cr[4] & 0x20) != 0 {
            pc_lma = 1; pc_efer = pc_efer | 0x400;
            x86_pg = 1; x86_cr3 = pc_cr[3]; x86_tlb_flush();
        } else if pg == 1 && (pc_cr[4] & 0x20) == 0 {                 // 32 bit paging (2 levels)
            pc_lma = 0; pc_cs64 = 0; pc_efer = pc_efer & ~0x400;
            x86_pg = 2; x86_cr3 = pc_cr[3]; x86_tlb_flush();
        } else if pg == 1 {
            jerr << host_prefix() << "pc: PAE paging without long mode is not supported\n"; pc_halted = 1; x86_exit_code = 1;
        } else { pc_lma = 0; pc_cs64 = 0; pc_efer = pc_efer & ~0x400; x86_pg = 0; }
        return;
    }
    pc_cr[idx] = v;
    if idx == 4 { x86_pse = (v >> 4) & 1; }
    if idx == 3 { x86_cr3 = v; x86_tlb_flush(); }
}
void pc_cpuid() {
    i64 leaf = x86_r[0] & 0xffffffff;
    i64 a = 0; i64 b = 0; i64 c = 0; i64 d = 0;
    if leaf == 0 { a = 1; b = 0x756d6953; d = 0x6f74616c; c = 0x63702d72; }          // "Simu" "lato" "r-pc"
    else if leaf == 1 { a = 0x600; d = 0x6008171; }                                  // fpu tsc msr pae cx8 cmov sse sse2
    else if leaf == 0x80000000 { a = 0x80000001; }
    else if leaf == 0x80000001 { d = 0x20000800; }                                   // syscall, long mode
    x86_r[0] = a; x86_r[3] = b; x86_r[1] = c; x86_r[2] = d;
}

void pc_deliver64(i64 vec, i64 err, bool has_err) {
    i64 oc = x86_cpl;
    x86_cpl = 0;
    i64 g = pc_idt_base + vec * 16;
    i64 lo = x86_rd(g, 4); i64 hi = x86_rd(g + 4, 4); i64 up = x86_rd(g + 8, 4);
    if (lo | hi | up) == 0 {
        jerr << host_prefix() << "pc: no handler for vector " << tohex(vec) << " at rip=0x" << tohex(x86_rip) << " (a triple fault)\n";
        pc_halted = 1; x86_exit_code = 1; return;
    }
    i64 typ = (hi >> 8) & 31;
    i64 ncs = (lo >> 16) & 0xffff;
    i64 oldsp = x86_r[4]; i64 newsp = oldsp;
    i64 ist = hi & 7;
    if oc != (ncs & 3) { newsp = x86_rd(pc_tr_base + 4, 8); }                   // a change of ring: the stack of the kernel (RSP0 of the TSS)
    if ist != 0 { newsp = x86_rd(pc_tr_base + 0x24 + (ist - 1) * 8, 8); }
    x86_cpl = ncs & 3;                                                                // the frame is written with the rights of the handler
    x86_r[4] = newsp & ~15;
    x86_push(pc_seg[2]); x86_push(oldsp); x86_push(pc_flags()); x86_push(pc_seg[1]); x86_push(x86_rip);
    if has_err { x86_push(err); }
    if typ == 0x0e { pc_if = 0; }
    pc_setseg(1, ncs);
    x86_rip = (lo & 0xffff) | (hi & 0xffff0000) | (up << 32);
}

void pc_deliver(i64 vec) {
    if pc_lma == 1 { pc_deliver64(vec, 0, false); return; }
    if pc_pe == 0 {
        pc_push(pc_flags(), 2); pc_push(pc_seg[1], 2); pc_push(x86_rip, 2);
        pc_if = 0;
        x86_rip = pc_rd(vec * 4, 2); pc_setseg(1, pc_rd(vec * 4 + 2, 2));
        return;
    }
    i64 g = pc_idt_base + vec * 8;                                  // a 32-bit gate: offset, selector, type
    i64 lo = pc_rd(g, 4); i64 hi = pc_rd(g + 4, 4);
    i64 typ = (hi >> 8) & 31;
    pc_push(pc_flags(), 4); pc_push(pc_seg[1], 4); pc_push(x86_rip, 4);
    if typ == 0x0e || typ == 0x06 { pc_if = 0; }
    pc_setseg(1, (lo >> 16) & 0xffff);
    x86_rip = (lo & 0xffff) | (hi & 0xffff0000);
}
// the PIT counts instructions; IRQ0 goes to vector 8 when the interrupts are open
void pc_tick() {
    if pc_pit_on == 1 && pc_n >= pc_pit_next { pc_pit_next = pc_pit_next + pc_pit_reload * 4; pc_irq0 = 1; }
    if pc_irq0 == 1 && pc_if == 1 && (pc_imr & 1) == 0 && pc_isr == 0 {
        pc_irq0 = 0; pc_isr = 1; pc_hlt = 0;
        pc_deliver(pc_pic_base);
    }
}

void pc_bad(i64 op) {
    jerr << host_prefix() << "pc: opcode 0x" << tohex(op) << " is not implemented at " << tohex(pc_seg[1]) << ":" << tohex(x86_rip) << "\n";
    pc_halted = 1; x86_exit_code = 1;
}

void pc_step() {
    if pc_pe == 0 && pc_seg[1] == 0xf000 && x86_rip >= 0x1000 && x86_rip < 0x1100 {
        pc_bios(x86_rip - 0x1000);
        i64 nip = pc_pop(2); i64 ncs = pc_pop(2); i64 fl = pc_pop(2);
        x86_rip = nip; pc_setseg(1, ncs);
        pc_setflags((fl & ~0x8d5) | (pc_flags() & 0x8d5));
        pc_n += 1;
        return;
    }
    i64 start = x86_rip;
    pc_segov = -1; pc_osz = 2; pc_asz = 2; if pc_cs32 == 1 { pc_osz = 4; pc_asz = 4; }
    i64 rep = 0;
    i64 op = pc_fetch8();
    bool more = true;
    while more {
        if op == 0x66 { pc_osz = 6 - pc_osz; op = pc_fetch8(); }
        else if op == 0x67 { pc_asz = 6 - pc_asz; op = pc_fetch8(); }
        else if op == 0xf0 { op = pc_fetch8(); }
        else if op == 0xf3 || op == 0xf2 { rep = op; op = pc_fetch8(); }
        else if op == 0x26 { pc_segov = 0; op = pc_fetch8(); }
        else if op == 0x2e { pc_segov = 1; op = pc_fetch8(); }
        else if op == 0x36 { pc_segov = 2; op = pc_fetch8(); }
        else if op == 0x3e { pc_segov = 3; op = pc_fetch8(); }
        else if op == 0x64 { pc_segov = 4; op = pc_fetch8(); }
        else if op == 0x65 { pc_segov = 5; op = pc_fetch8(); }
        else { more = false; }
    }
    i64 sz = pc_osz;
    i64 ds = 3; if pc_segov >= 0 { ds = pc_segov; }
    i64 am = 0xffff; if pc_asz == 4 { am = 0xffffffff; }
    if op < 0x40 && (op & 7) < 6 {                                  // add or adc sbb and sub xor cmp
        i64 g = op >> 3; i64 form = op & 7; i64 size = sz;
        if (form & 1) == 0 { size = 1; }
        if form >= 4 {
            i64 res = x86_alu(g, x86_getr(0, size, 0), pc_imm(size), size);
            if g != 7 { x86_setr(0, size, res, 0); }
        } else {
            pc_modrm();
            if form < 2 {
                i64 res = x86_alu(g, pc_rm_read(size), x86_getr(pc_reg, size, 0), size);
                if g != 7 { pc_rm_write(size, res); }
            } else {
                i64 res = x86_alu(g, x86_getr(pc_reg, size, 0), pc_rm_read(size), size);
                if g != 7 { x86_setr(pc_reg, size, res, 0); }
            }
        }
    }
    else if op >= 0x40 && op <= 0x4f {                              // inc dec (the carry flag stays)
        i64 c = x86_cf; i64 r = op & 7;
        i64 g = 0; if op >= 0x48 { g = 5; }
        x86_setr(r, sz, x86_alu(g, x86_getr(r, sz, 0), 1, sz), 0);
        x86_cf = c;
    }
    else if op >= 0x50 && op <= 0x57 { pc_push(x86_getr(op & 7, sz, 0), sz); }
    else if op >= 0x58 && op <= 0x5f { x86_setr(op & 7, sz, pc_pop(sz), 0); }
    else if op >= 0x70 && op <= 0x7f {
        i64 d = x86_sx(pc_fetch8(), 1);
        if x86_cond(op & 15) { x86_rip = (x86_rip + d) & pc_ipm; }
    }
    else if op == 0x80 || op == 0x81 || op == 0x83 {
        i64 size = sz; if op == 0x80 { size = 1; }
        pc_modrm();
        i64 imm = 0;
        if op == 0x81 { imm = pc_imm(size); } else { imm = x86_sx(pc_fetch8(), 1); }
        i64 res = x86_alu(pc_reg, pc_rm_read(size), imm, size);
        if pc_reg != 7 { pc_rm_write(size, res); }
    }
    else if op == 0x84 || op == 0x85 {
        i64 size = sz; if op == 0x84 { size = 1; }
        pc_modrm();
        x86_alu(4, pc_rm_read(size), x86_getr(pc_reg, size, 0), size);
    }
    else if op == 0x86 || op == 0x87 {
        i64 size = sz; if op == 0x86 { size = 1; }
        pc_modrm();
        i64 a = pc_rm_read(size); i64 b = x86_getr(pc_reg, size, 0);
        pc_rm_write(size, b); x86_setr(pc_reg, size, a, 0);
    }
    else if op >= 0x88 && op <= 0x8b {
        i64 size = sz; if (op & 1) == 0 { size = 1; }
        pc_modrm();
        if op < 0x8a { pc_rm_write(size, x86_getr(pc_reg, size, 0)); }
        else { x86_setr(pc_reg, size, pc_rm_read(size), 0); }
    }
    else if op == 0x8c { pc_modrm(); pc_rm_write(2, pc_seg[pc_reg % 6]); }
    else if op == 0x8e { pc_modrm(); pc_setseg(pc_reg % 6, pc_rm_read(2) & 0xffff); }
    else if op == 0x8d { pc_modrm(); x86_setr(pc_reg, sz, pc_ea, 0); }
    else if op == 0x90 { }
    else if op == 0x98 { if sz == 2 { x86_setr(0, 2, x86_sx(x86_r[0], 1), 0); } else { x86_setr(0, 4, x86_sx(x86_r[0], 2), 0); } }
    else if op == 0x99 { if (x86_r[0] & x86_sign_of(sz)) != 0 { x86_setr(2, sz, -1, 0); } else { x86_setr(2, sz, 0, 0); } }
    else if op == 0xa4 || op == 0xa5 || op == 0xaa || op == 0xab || op == 0xac || op == 0xad {   // movs stos lods, with rep
        i64 size = sz; if (op & 1) == 0 { size = 1; }
        i64 step = size; if x86_df == 1 { step = -size; }
        bool again = true;
        while again {
            if rep != 0 && (x86_r[1] & am) == 0 { break; }
            if op == 0xa4 || op == 0xa5 {
                pc_wr(pc_lin(0, x86_r[7]), size, pc_rd(pc_lin(ds, x86_r[6]), size));
                x86_r[6] = (x86_r[6] + step) & am; x86_r[7] = (x86_r[7] + step) & am;
            } else if op == 0xaa || op == 0xab {
                pc_wr(pc_lin(0, x86_r[7]), size, x86_getr(0, size, 0));
                x86_r[7] = (x86_r[7] + step) & am;
            } else {
                x86_setr(0, size, pc_rd(pc_lin(ds, x86_r[6]), size), 0);
                x86_r[6] = (x86_r[6] + step) & am;
            }
            if rep == 0 { again = false; } else { x86_r[1] = (x86_r[1] & ~am) | ((x86_r[1] - 1) & am); }
        }
    }
    else if op == 0xa8 || op == 0xa9 {
        i64 size = sz; if op == 0xa8 { size = 1; }
        x86_alu(4, x86_getr(0, size, 0), pc_imm(size), size);
    }
    else if op >= 0xb0 && op <= 0xb7 { x86_setr(op & 7, 1, pc_fetch8(), 0); }
    else if op >= 0xb8 && op <= 0xbf { x86_setr(op & 7, sz, pc_imm(sz), 0); }
    else if op == 0xc3 { x86_rip = pc_pop(sz) & pc_ipm; }
    else if op == 0xc6 || op == 0xc7 {
        i64 size = sz; if op == 0xc6 { size = 1; }
        pc_modrm();
        pc_rm_write(size, pc_imm(size));
    }
    else if op == 0xcd { pc_int(pc_fetch8()); }
    else if op == 0xe2 {
        i64 d = x86_sx(pc_fetch8(), 1);
        x86_r[1] = (x86_r[1] & ~am) | ((x86_r[1] - 1) & am);
        if (x86_r[1] & am) != 0 { x86_rip = (x86_rip + d) & pc_ipm; }
    }
    else if op == 0xe3 { i64 d = x86_sx(pc_fetch8(), 1); if (x86_r[1] & am) == 0 { x86_rip = (x86_rip + d) & pc_ipm; } }
    else if op == 0xe4 || op == 0xe5 || op == 0xec || op == 0xed {
        i64 port = x86_r[2] & 0xffff;
        if op < 0xe6 { port = pc_fetch8(); }
        i64 size = sz; if (op & 1) == 0 { size = 1; }
        i64 v = pc_in(port); if size > 1 { v = v | (v << 8) | (v << 16) | (v << 24); }
        x86_setr(0, size, v, 0);
    }
    else if op == 0xe6 || op == 0xe7 || op == 0xee || op == 0xef {
        i64 port = x86_r[2] & 0xffff;
        if op < 0xe8 { port = pc_fetch8(); }
        pc_out(port, x86_r[0] & 255);
    }
    else if op == 0xe8 { i64 d = x86_sx(pc_imm(sz), sz); pc_push(x86_rip, sz); x86_rip = (x86_rip + d) & pc_ipm; }
    else if op == 0xe9 { i64 d = x86_sx(pc_imm(sz), sz); x86_rip = (x86_rip + d) & pc_ipm; }
    else if op == 0xea { i64 o = pc_imm(sz); i64 sg = pc_fetch16(); pc_setseg(1, sg); x86_rip = o & pc_ipm; }
    else if op == 0xeb { i64 d = x86_sx(pc_fetch8(), 1); x86_rip = (x86_rip + d) & pc_ipm; }
    else if op == 0xf4 { if pc_if == 1 { pc_hlt = 1; } else { pc_halted = 1; } }
    else if op == 0xfa { pc_if = 0; } else if op == 0xfb { pc_if = 1; }
    else if op == 0xcf { x86_rip = pc_pop(sz) & pc_ipm; pc_setseg(1, pc_pop(sz)); pc_setflags(pc_pop(sz)); }
    else if op == 0xfc { x86_df = 0; } else if op == 0xfd { x86_df = 1; }
    else if op == 0xfe || op == 0xff {
        i64 size = sz; if op == 0xfe { size = 1; }
        pc_modrm();
        if pc_reg < 2 {
            i64 c = x86_cf; i64 g = 0; if pc_reg == 1 { g = 5; }
            pc_rm_write(size, x86_alu(g, pc_rm_read(size), 1, size));
            x86_cf = c;
        } else if pc_reg == 2 && op == 0xff { i64 t = pc_rm_read(sz); pc_push(x86_rip, sz); x86_rip = t & pc_ipm; }
        else if pc_reg == 4 && op == 0xff { x86_rip = pc_rm_read(sz) & pc_ipm; }
        else if pc_reg == 6 && op == 0xff { pc_push(pc_rm_read(sz), sz); }
        else { pc_bad(op); x86_rip = start; }
    }
    else if op == 0xc0 || op == 0xc1 || (op >= 0xd0 && op <= 0xd3) {
        i64 size = sz; if (op & 1) == 0 { size = 1; }
        pc_modrm();
        i64 n = 1;
        if op == 0xc0 || op == 0xc1 { n = pc_fetch8(); } else if op >= 0xd2 { n = x86_r[1] & 255; }
        pc_rm_write(size, pc_shift(pc_reg, pc_rm_read(size), n, size));
    }
    else if op == 0xf6 { pc_group3(1); } else if op == 0xf7 { pc_group3(sz); }
    else if op == 0x9c { pc_push(pc_flags(), sz); } else if op == 0x9d { pc_setflags(pc_pop(sz)); }
    else if op >= 0x91 && op <= 0x97 { i64 t = x86_getr(0, sz, 0); x86_setr(0, sz, x86_getr(op & 7, sz, 0), 0); x86_setr(op & 7, sz, t, 0); }
    else if op >= 0xa0 && op <= 0xa3 {
        i64 size = sz; if (op & 1) == 0 { size = 1; }
        i64 off = pc_imm(pc_asz);
        if op < 0xa2 { x86_setr(0, size, pc_rd(pc_lin(ds, off), size), 0); } else { pc_wr(pc_lin(ds, off), size, x86_getr(0, size, 0)); }
    }
    else if op == 0xcb { x86_rip = pc_pop(sz) & pc_ipm; pc_setseg(1, pc_pop(sz)); }
    else if op == 0x9a { i64 o = pc_imm(sz); i64 sg = pc_fetch16(); pc_push(pc_seg[1], sz); pc_push(x86_rip, sz); pc_setseg(1, sg); x86_rip = o & pc_ipm; }
    else if op == 0x60 { i64 t = x86_r[4]; for i in 0..8 { if i == 4 { pc_push(t, sz); } else { pc_push(x86_getr(i, sz, 0), sz); } } }
    else if op == 0x61 { for i in 0..8 { i64 j = 7 - i; i64 v = pc_pop(sz); if j != 4 { x86_setr(j, sz, v, 0); } } }
    else if op == 0x68 { pc_push(pc_imm(sz), sz); }
    else if op == 0x6a { pc_push(x86_sx(pc_fetch8(), 1) & x86_mask_of(sz), sz); }
    else if op == 0x8f { pc_modrm(); i64 v = pc_pop(sz); pc_rm_write(sz, v); }
    else if op == 0xcc { pc_int(3); }
    else if op == 0x9b { }
    else if op == 0x06 || op == 0x0e || op == 0x16 || op == 0x1e { pc_push(pc_seg[(op >> 3) & 3], sz); }
    else if op == 0x07 || op == 0x17 || op == 0x1f { pc_setseg((op >> 3) & 3, pc_pop(sz)); }
    else if op == 0xf8 { x86_cf = 0; } else if op == 0xf9 { x86_cf = 1; } else if op == 0xf5 { x86_cf = 1 - x86_cf; }
    else if op == 0xc9 { x86_r[4] = x86_r[5]; x86_r[5] = pc_pop(sz); }                // leave
    else if op == 0xc2 { i64 n = pc_fetch16(); x86_rip = pc_pop(sz) & pc_ipm; x86_r[4] = (x86_r[4] + n) & pc_spm; }
    else if op == 0xca { i64 n = pc_fetch16(); x86_rip = pc_pop(sz) & pc_ipm; pc_setseg(1, pc_pop(sz)); x86_r[4] = (x86_r[4] + n) & pc_spm; }
    else if op == 0xc4 || op == 0xc5 {                                                  // les / lds
        pc_modrm();
        i64 at = pc_lin(pc_easeg, pc_ea);
        x86_setr(pc_reg, sz, pc_rd(at, sz), 0);
        if op == 0xc4 { pc_setseg(0, pc_rd(at + sz, 2)); } else { pc_setseg(3, pc_rd(at + sz, 2)); }
    }
    else if op == 0x9e { i64 a = (x86_r[0] >> 8) & 255; x86_cf = a & 1; x86_pf = (a >> 2) & 1; x86_af = (a >> 4) & 1; x86_zf = (a >> 6) & 1; x86_sf = (a >> 7) & 1; }
    else if op == 0x9f { pc_ah(x86_cf | 2 | (x86_pf << 2) | (x86_af << 4) | (x86_zf << 6) | (x86_sf << 7)); }
    else if op == 0xd7 { x86_setr(0, 1, pc_rd(pc_lin(ds, (x86_r[3] + (x86_r[0] & 255)) & am), 1), 0); }      // xlat
    else if op == 0xe0 || op == 0xe1 {                                                  // loopne / loope
        i64 d = x86_sx(pc_fetch8(), 1);
        x86_r[1] = (x86_r[1] & ~am) | ((x86_r[1] - 1) & am);
        bool go = (x86_r[1] & am) != 0;
        if op == 0xe0 && x86_zf == 1 { go = false; }
        if op == 0xe1 && x86_zf == 0 { go = false; }
        if go { x86_rip = (x86_rip + d) & pc_ipm; }
    }
    else if op == 0x69 || op == 0x6b {                                                  // imul r, rm, imm
        pc_modrm();
        i64 a = x86_sx(pc_rm_read(sz), sz); i64 b2 = 0;
        if op == 0x6b { b2 = x86_sx(pc_fetch8(), 1); } else { b2 = x86_sx(pc_imm(sz), sz); }
        i64 pr = a * b2; i64 t = x86_sx(pr, sz);
        x86_setr(pc_reg, sz, pr, 0);
        if pr != t { x86_cf = 1; x86_of = 1; } else { x86_cf = 0; x86_of = 0; }
    }
    else if op == 0xa6 || op == 0xa7 || op == 0xae || op == 0xaf {                      // cmps / scas with repe / repne
        i64 size = sz; if (op & 1) == 0 { size = 1; }
        i64 step = size; if x86_df == 1 { step = -size; }
        bool again = true;
        while again {
            if rep != 0 && (x86_r[1] & am) == 0 { break; }
            if op == 0xa6 || op == 0xa7 {
                x86_alu(7, pc_rd(pc_lin(ds, x86_r[6]), size), pc_rd(pc_lin(0, x86_r[7]), size), size);
                x86_r[6] = (x86_r[6] + step) & am;
            } else { x86_alu(7, x86_getr(0, size, 0), pc_rd(pc_lin(0, x86_r[7]), size), size); }
            x86_r[7] = (x86_r[7] + step) & am;
            if rep == 0 { again = false; }
            else {
                x86_r[1] = (x86_r[1] & ~am) | ((x86_r[1] - 1) & am);
                if rep == 0xf3 && x86_zf == 0 { again = false; }
                if rep == 0xf2 && x86_zf == 1 { again = false; }
            }
        }
    }
    else if op == 0x0f {
        i64 o2 = pc_fetch8();
        if o2 >= 0x80 && o2 <= 0x8f { i64 d = x86_sx(pc_imm(sz), sz); if x86_cond(o2 & 15) { x86_rip = (x86_rip + d) & pc_ipm; } }
        else if o2 == 0xb6 || o2 == 0xb7 || o2 == 0xbe || o2 == 0xbf {
            i64 from = 1; if (o2 & 1) == 1 { from = 2; }
            pc_modrm();
            i64 v = pc_rm_read(from);
            if o2 >= 0xbe { v = x86_sx(v, from); }
            x86_setr(pc_reg, sz, v, 0);
        }
        else if o2 == 0xa0 { pc_push(pc_seg[4], sz); } else if o2 == 0xa8 { pc_push(pc_seg[5], sz); }
        else if o2 == 0xa1 { pc_setseg(4, pc_pop(sz)); } else if o2 == 0xa9 { pc_setseg(5, pc_pop(sz)); }
        else if o2 >= 0x90 && o2 <= 0x9f { pc_modrm(); i64 v = 0; if x86_cond(o2 & 15) { v = 1; } pc_rm_write(1, v); }                 // setcc
        else if o2 >= 0x40 && o2 <= 0x4f { pc_modrm(); i64 v = pc_rm_read(sz); if x86_cond(o2 & 15) { x86_setr(pc_reg, sz, v, 0); } }      // cmovcc
        else if o2 == 0xaf {                                                                                                           // imul r, rm
            pc_modrm();
            i64 pr = x86_sx(x86_getr(pc_reg, sz, 0), sz) * x86_sx(pc_rm_read(sz), sz); i64 t = x86_sx(pr, sz);
            x86_setr(pc_reg, sz, pr, 0);
            if pr != t { x86_cf = 1; x86_of = 1; } else { x86_cf = 0; x86_of = 0; }
        }
        else if o2 == 0xa3 || o2 == 0xab || o2 == 0xb3 || o2 == 0xbb || o2 == 0xba {                                                   // bt bts btr btc
            pc_modrm();
            i64 g = 4; i64 bitv = 0; bool imm = false;
            if o2 == 0xba { g = pc_reg; bitv = pc_fetch8(); imm = true; }
            else { bitv = x86_getr(pc_reg, sz, 0); if o2 == 0xab { g = 5; } else if o2 == 0xb3 { g = 6; } else if o2 == 0xbb { g = 7; } }
            i64 size = sz; i64 pos = 0; i64 old = 0;
            i64 at = 0;
            if pc_mod == 3 { pos = bitv & (sz * 8 - 1); old = x86_getr(pc_rm, sz, 0); }
            else if imm { pos = bitv & (sz * 8 - 1); at = pc_lin(pc_easeg, pc_ea); old = pc_rd(at, sz); }
            else { i64 sb = x86_sx(bitv, sz); at = pc_lin(pc_easeg, pc_ea + (sb >> 3)); pos = sb & 7; size = 1; old = pc_rd(at, 1); }
            x86_cf = (old >> pos) & 1;
            i64 nv = old;
            if g == 5 { nv = old | (1 << pos); } else if g == 6 { nv = old & ~(1 << pos); } else if g == 7 { nv = old xor (1 << pos); }
            if g >= 5 { if pc_mod == 3 { x86_setr(pc_rm, sz, nv, 0); } else { pc_wr(at, size, nv); } }
        }
        else if o2 == 0xbc || o2 == 0xbd {                                                                                             // bsf bsr
            pc_modrm();
            i64 v = pc_rm_read(sz) & x86_mask_of(sz);
            if v == 0 { x86_zf = 1; } else {
                x86_zf = 0; i64 k = 0;
                if o2 == 0xbc { while ((v >> k) & 1) == 0 { k += 1; } } else { k = sz * 8 - 1; while ((v >> k) & 1) == 0 { k -= 1; } }
                x86_setr(pc_reg, sz, k, 0);
            }
        }
        else if o2 == 0xa4 || o2 == 0xa5 || o2 == 0xac || o2 == 0xad {                                                                 // shld shrd
            pc_modrm();
            i64 n = 0; if o2 == 0xa4 || o2 == 0xac { n = pc_fetch8(); } else { n = x86_r[1] & 255; }
            n = n & 31; i64 bits = sz * 8; i64 m = x86_mask_of(sz);
            if n != 0 {
                i64 dst = pc_rm_read(sz) & m; i64 src = x86_getr(pc_reg, sz, 0) & m; i64 r = 0;
                if o2 <= 0xa5 { r = ((dst << n) | (src >> (bits - n))) & m; x86_cf = (dst >> (bits - n)) & 1; }
                else { r = ((dst >> n) | (src << (bits - n))) & m; x86_cf = (dst >> (n - 1)) & 1; }
                pc_rm_write(sz, r);
                x86_zf = 0; if r == 0 { x86_zf = 1; } x86_sf = (r >> (bits - 1)) & 1;
            }
        }
        else if o2 == 0xb0 || o2 == 0xb1 {                                                                                             // cmpxchg
            i64 size = sz; if o2 == 0xb0 { size = 1; }
            pc_modrm();
            i64 d = pc_rm_read(size);
            x86_alu(7, x86_getr(0, size, 0), d, size);
            if x86_zf == 1 { pc_rm_write(size, x86_getr(pc_reg, size, 0)); } else { x86_setr(0, size, d, 0); }
        }
        else if o2 == 0xc0 || o2 == 0xc1 {                                                                                             // xadd
            i64 size = sz; if o2 == 0xc0 { size = 1; }
            pc_modrm();
            i64 d = pc_rm_read(size); i64 r = x86_getr(pc_reg, size, 0);
            pc_rm_write(size, x86_alu(0, d, r, size)); x86_setr(pc_reg, size, d, 0);
        }
        else if o2 >= 0xc8 && o2 <= 0xcf {                                                                                             // bswap
            i64 v = x86_r[o2 & 7] & 0xffffffff;
            x86_r[o2 & 7] = ((v & 255) << 24) | (((v >> 8) & 255) << 16) | (((v >> 16) & 255) << 8) | ((v >> 24) & 255);
        }
        else if o2 == 0x00 {                                                                                                           // sldt str lldt ltr verr verw
            pc_modrm();
            if pc_reg == 0 || pc_reg == 1 { pc_rm_write(2, 0); } else if pc_reg == 4 || pc_reg == 5 { x86_zf = 1; }
        }
        else if o2 == 0xb2 || o2 == 0xb4 || o2 == 0xb5 {                                                                               // lss lfs lgs
            pc_modrm();
            i64 at = pc_lin(pc_easeg, pc_ea);
            x86_setr(pc_reg, sz, pc_rd(at, sz), 0);
            i64 sg = 2; if o2 == 0xb4 { sg = 4; } else if o2 == 0xb5 { sg = 5; }
            pc_setseg(sg, pc_rd(at + sz, 2));
        }
        else if o2 == 0xae { pc_modrm(); }
        else if o2 == 0x1f || o2 == 0x18 || o2 == 0x0d { pc_modrm(); }
        else if o2 == 0x08 || o2 == 0x09 || o2 == 0x0b { }
        else if o2 == 0x01 {                                         // lgdt / lidt: a 6 byte operand (limit, base)
            pc_modrm();
            i64 at = pc_lin(pc_easeg, pc_ea);
            i64 lim = pc_rd(at, 2); i64 bs = pc_rd(at + 2, 4);
            if pc_reg == 2 { pc_gdt_lim = lim; pc_gdt_base = bs; }
            else if pc_reg == 3 { pc_idt_lim = lim; pc_idt_base = bs; }
            else if pc_reg == 4 { pc_wr(at, 2, pc_cr[0] & 0xffff); }
            else if pc_reg == 6 { pc_cr_write(0, (pc_cr[0] & ~15) | (pc_rd(at, 2) & 15)); }
            else { pc_bad(0x0f01); x86_rip = start; }
        }
        else if o2 == 0x20 || o2 == 0x22 {                           // mov r, crN / mov crN, r
            pc_modrm();
            if o2 == 0x20 { x86_r[pc_rm] = pc_cr[pc_reg % 5]; }
            else { pc_cr_write(pc_reg, x86_r[pc_rm] & 0xffffffff); }
        }
        else if o2 == 0x30 { pc_msr_write(x86_r[1] & 0xffffffff, ((x86_r[2] & 0xffffffff) << 32) | (x86_r[0] & 0xffffffff)); }
        else if o2 == 0x32 { i64 v = pc_msr_read(x86_r[1] & 0xffffffff); x86_r[0] = v & 0xffffffff; x86_r[2] = x86_shr(v, 32); }
        else if o2 == 0x31 { x86_r[0] = pc_n & 0xffffffff; x86_r[2] = x86_shr(pc_n, 32); }
        else if o2 == 0xa2 { pc_cpuid(); }
        else { pc_bad(0x0f00 | o2); x86_rip = start; }
    }
    else { pc_bad(op); x86_rip = start; }
    pc_n += 1;
}

// the text screen at B8000h: written once at the end if the program used it and printed nothing else
void pc_vga_dump() {
    if pc_printed == 1 { return; }
    bool any = false;
    for i in 0..2000 { i64 c = x86_rd8(0xb8000 + i * 2); if c > 32 && c < 127 { any = true; } }
    if !any { return; }
    for row in 0..25 {
        i64 last = -1;
        for col in 0..80 { i64 c = x86_rd8(0xb8000 + (row * 80 + col) * 2); if c > 32 && c < 127 { last = col; } }
        if last >= 0 {
            for col in 0..last + 1 {
                i64 c = x86_rd8(0xb8000 + (row * 80 + col) * 2);
                if c < 32 || c > 126 { c = 32; }
                pc_ob[0] = (char)c; Sys::write(1, (void^)@pc_ob[0], 1);
            }
            pc_ob[0] = (char)10; Sys::write(1, (void^)@pc_ob[0], 1);
        }
    }
}

// ---------- long mode: the 64-bit core of simu-x86.j runs the ordinary instructions; the system instructions are done here
i64 pc_f8() { i64 v = x86_rd8(x86_rip); x86_rip = x86_rip + 1; return v; }

void pc_step64() {
    i64 p = x86_rip;
    i64 n = 0; i64 b = x86_rd8(p); i64 rexw = 0; i64 rexb = 0;
    bool more = true;
    while more && n < 8 {
        if b == 0x66 || b == 0x67 || b == 0xf2 || b == 0xf3 || b == 0xf0 || b == 0x26 || b == 0x2e || b == 0x36 || b == 0x3e || b == 0x64 || b == 0x65 { n += 1; b = x86_rd8(p + n); }
        else { more = false; }
    }
    i64 rex = 0;
    if (b & 0xf0) == 0x40 { rex = b; rexw = (b >> 3) & 1; n += 1; b = x86_rd8(p + n); }
    i64 op2 = 0;
    bool sys = false;
    if b == 0x0f {
        op2 = x86_rd8(p + n + 1);
        if op2 == 0x01 || op2 == 0x05 || op2 == 0x07 || op2 == 0x20 || op2 == 0x22 || op2 == 0x30 || op2 == 0x31 || op2 == 0x32 || op2 == 0xa2 || op2 == 0x09 || op2 == 0x08 || op2 == 0x00 { sys = true; }
    } else if b == 0xf4 || b == 0xfa || b == 0xfb || b == 0xcd || b == 0xcc || b == 0xcf || (b >= 0xe4 && b <= 0xe7) || (b >= 0xec && b <= 0xef) { sys = true; }
    bool priv = sys;                                                    // what a program at ring 3 may not do: #GP(0)
    if b == 0xcd || b == 0xcc || (b == 0x0f && op2 == 0x05) { priv = false; }
    if x86_cpl == 3 && priv && x86_pf_flag == 0 {
        x86_rip = p; pc_deliver64(13, 0, true);
    } else if x86_pf_flag == 0 && !sys {
        for i in 0..16 { pc_sv[i] = x86_r[i]; }
        i64 f0 = pc_flags();
        x86_step();
        if x86_pf_flag == 1 { for i in 0..16 { x86_r[i] = pc_sv[i]; } pc_setflags(f0); }
    } else if x86_pf_flag == 0 {
        x86_rip_start = p;
        x86_rexw = rexw; x86_rexr = (rex >> 2) & 1; x86_rexx = (rex >> 1) & 1; x86_rexb = rex & 1; x86_seg = 0;
        if b == 0xf4 { x86_rip = p + n + 1; if pc_if == 1 { pc_hlt = 1; } else { pc_halted = 1; } }
        else if b == 0xfa { x86_rip = p + n + 1; pc_if = 0; }
        else if b == 0xfb { x86_rip = p + n + 1; pc_if = 1; }
        else if b == 0xcd {
            i64 v = x86_rd8(p + n + 1);
            i64 oc = x86_cpl; x86_cpl = 0;
            i64 gh = x86_rd(pc_idt_base + v * 16 + 4, 4);
            x86_cpl = oc;
            if x86_cpl > ((gh >> 13) & 3) { x86_rip = p; pc_deliver64(13, v * 8 + 2, true); }       // the gate is not for ring 3
            else { x86_rip = p + n + 2; pc_deliver64(v, 0, false); }
        }
        else if b == 0xcc { x86_rip = p + n + 1; pc_deliver64(3, 0, false); }
        else if b == 0xcf {
            i64 nr = x86_pop(); i64 ncs = x86_pop(); i64 nf = x86_pop(); i64 nsp = x86_pop(); i64 nss = x86_pop();
            x86_rip = nr; pc_setseg(1, ncs); pc_setflags(nf); x86_r[4] = nsp; pc_setseg(2, nss);
        }
        else if b >= 0xe4 && b <= 0xef {
            i64 port = x86_r[2] & 0xffff; i64 len = n + 1;
            if b < 0xe8 { port = x86_rd8(p + n + 1); len = n + 2; }
            x86_rip = p + len;
            if b == 0xe4 || b == 0xe5 || b == 0xec || b == 0xed { x86_r[0] = (x86_r[0] & ~255) | pc_in(port); } else { pc_out(port, x86_r[0] & 255); }
        }
        else if op2 == 0x05 {                                           // syscall
            x86_r[1] = p + n + 2; x86_r[11] = pc_flags();
            pc_setflags(pc_flags() & ~pc_sfmask);
            pc_setseg(1, (x86_shr(pc_star, 32)) & 0xfffc); pc_setseg(2, ((x86_shr(pc_star, 32)) + 8) & 0xfffc);
            x86_rip = pc_lstar;
        }
        else if op2 == 0x07 {                                           // sysret
            i64 base = x86_shr(pc_star, 48) & 0xffff;
            x86_rip = x86_r[1]; pc_setflags(x86_r[11] | 2);
            if rexw == 1 { pc_setseg(1, (base + 16) | 3); } else { pc_setseg(1, base | 3); }
            pc_setseg(2, (base + 8) | 3);
        }
        else if op2 == 0x30 { x86_rip = p + n + 2; pc_msr_write(x86_r[1] & 0xffffffff, ((x86_r[2] & 0xffffffff) << 32) | (x86_r[0] & 0xffffffff)); }
        else if op2 == 0x32 { x86_rip = p + n + 2; i64 v = pc_msr_read(x86_r[1] & 0xffffffff); x86_r[0] = v & 0xffffffff; x86_r[2] = x86_shr(v, 32); }
        else if op2 == 0x31 { x86_rip = p + n + 2; x86_r[0] = pc_n & 0xffffffff; x86_r[2] = x86_shr(pc_n, 32); }
        else if op2 == 0xa2 { x86_rip = p + n + 2; pc_cpuid(); }
        else if op2 == 0x09 || op2 == 0x08 { x86_rip = p + n + 2; }
        else if op2 == 0x00 {                                           // ltr / lldt
            x86_pc = p + n + 2; x86_modrm(0); x86_rip = x86_pc;
            if x86_mdreg == 3 && x86_ismem == 0 {
                i64 d = pc_gdt_base + (x86_r[x86_mdrm] & 0xfff8);
                i64 lo = x86_rd(d, 4); i64 hi = x86_rd(d + 4, 4); i64 up = x86_rd(d + 8, 4);
                pc_tr_base = ((lo >> 16) & 0xffff) | ((hi & 255) << 16) | (hi & 0xff000000) | (up << 32);
            }
        }
        else if op2 == 0x20 || op2 == 0x22 {
            x86_pc = p + n + 2; x86_modrm(0); x86_rip = x86_pc;
            if op2 == 0x20 { if x86_mdreg == 2 { x86_r[x86_mdrm] = x86_cr2; } else { x86_r[x86_mdrm] = pc_cr[x86_mdreg % 5]; } }
            else { pc_cr_write(x86_mdreg, x86_r[x86_mdrm]); }
        }
        else if op2 == 0x01 {
            x86_pc = p + n + 2; x86_modrm(0); x86_rip = x86_pc;
            if x86_ismem == 1 && (x86_mdreg == 2 || x86_mdreg == 3) {
                i64 lim = x86_rd(x86_ea, 2); i64 bs = x86_rd(x86_ea + 2, 8);
                if x86_mdreg == 2 { pc_gdt_lim = lim; pc_gdt_base = bs; } else { pc_idt_lim = lim; pc_idt_base = bs; }
            } else if x86_ismem == 1 && x86_mdreg == 7 { x86_tlb_flush(); }
            else if x86_ismem == 0 && x86_mdreg == 7 && x86_mdrm == 0 { i64 t = x86_gsbase; x86_gsbase = pc_kgs; pc_kgs = t; }          // swapgs
            else { jerr << host_prefix() << "pc: 0F 01 /" << tohex(x86_mdreg) << " is not implemented\n"; pc_halted = 1; x86_exit_code = 1; }
        }
    }
    if x86_pf_flag == 1 {                                               // a page fault: the instruction is given up and #PF (vector 14) comes
        x86_pf_flag = 0; pc_cr[2] = x86_cr2;
        x86_rip = p;
        pc_deliver64(14, x86_pf_err, true);
    }
    if x86_running == 0 { pc_halted = 1; if x86_exit_code == 0 { x86_exit_code = 1; } }
    pc_n += 1;
}

// load a boot sector (512 bytes, the signature 55 AA) at 0000:7C00 and run it: 0 normal end, 1 a fault, 2 the limit
// loads a boot sector or a CD (El Torito) into the memory and sets the machine at its first instruction; 0 is good, 1 (with a message) is not.
// read_keys: the keys that the program reads are taken from the standard input NOW when it is a pipe or a file (the command line); the prompt says false (the keys are the prompt's).
// one key of the terminal, if there is one now, goes to the end of the list of keys (a poll of 0 ms on the standard input)
void pc_take_key() {
    i64 pfd[1];
    i64 ts[2]; ts[0] = 0; ts[1] = 0;
    pfd[0] = 1 << 32;                                               // struct pollfd { int fd = 0; short events = POLLIN (1); short revents }
    i64 r = Sys::ppoll((void^)@pfd, 1, (void^)@ts);                 // a time of 0: look, do not wait
    if r > 0 && ((pfd[0] >> 48) & 1) != 0 && pc_nkeys < 4096 {
        i64 got = Sys::read(0, (void^)@pc_ob[0], 1);
        if got == 1 { pc_keys[pc_nkeys] = pc_ob[0]; pc_nkeys += 1; }
    }
}
i64 pc_is_cd;                     // 1 when the image that was opened is a CD (El Torito), 0 for a boot sector

i64 pc_open(String path, bool read_keys) {
    x86_nullpage = 0;
    x86_gsize = 1 << 26;                                            // 64 MiB of RAM (only what is touched takes memory)
    x86_gm = (char^)Sys::mmap(x86_gsize);
    x86_glim = x86_gsize;
    if x86_gm == null { jerr << host_prefix() << "cannot get memory\n"; return 1; }
    Result<String, Error> pr = Fs::read_bytes(path);
    if !pr.is_ok() { jerr << host_prefix() << "cannot read " << path << "\n"; return 1; }
    String f = pr.unwrap();
    pc_nkeys = 0; pc_kpos = 0;
    if read_keys && Sys::isatty(0) == 0 {                                          // keys from a pipe or a file: all of them are read now
        bool more = true;
        while more && pc_nkeys < 4096 { i64 g = Sys::read(0, (void^)@pc_ob[0], 1); if g == 1 { pc_keys[pc_nkeys] = pc_ob[0]; pc_nkeys += 1; } else { more = false; } }
    }
    for i in 0..256 { pc_wr(i * 4, 2, 0x1000 + i); pc_wr(i * 4 + 2, 2, 0xf000); }
    pc_wr(0x400, 2, 0x3f8); pc_wr(0x410, 2, 0x21); pc_wr(0x413, 2, 640); pc_wr(0x449, 1, 3); pc_wr(0x44a, 2, 80); pc_wr(0x484, 1, 24);
    i64 load_at = 0x7c00;
    pc_secsize = 512; pc_boot_drive = 0x80; pc_cd_lba = 0;
    pc_is_cd = 0;
    bool iso = f.len > 18 * 2048 && f[16 * 2048 + 1] == 'C' && f[16 * 2048 + 2] == 'D' && f[16 * 2048 + 3] == '0' && f[16 * 2048 + 4] == '0' && f[16 * 2048 + 5] == '1'
        && f[17 * 2048 + 1] == 'C' && f[17 * 2048 + 7] == 'E' && f[17 * 2048 + 8] == 'L' && f[17 * 2048 + 10] == 'T';
    i64 nbytes = 512;
    if iso { pc_is_cd = 1; }
    if iso {                                                         // El Torito: the default entry of the boot catalog, no emulation
        i64 cat = 0;
        for i in 0..4 { cat = cat | ((f[17 * 2048 + 0x47 + i] & 255) << (8 * i)); }
        i64 e = cat * 2048 + 32;
        if cat <= 0 || e + 32 > f.len || (f[e] & 255) != 0x88 { jerr << host_prefix() << path << " is a CD without a boot entry (BIOS)\n"; return 1; }
        i64 seg = (f[e + 2] & 255) | ((f[e + 3] & 255) << 8);
        i64 cnt = (f[e + 6] & 255) | ((f[e + 7] & 255) << 8);
        i64 rba = 0;
        for i in 0..4 { rba = rba | ((f[e + 8 + i] & 255) << (8 * i)); }
        if seg != 0 { load_at = seg << 4; }
        if cnt < 1 { cnt = 1; }
        nbytes = cnt * 512;
        pc_secsize = 2048; pc_boot_drive = 0xe0; pc_cd_lba = rba;
        if rba * 2048 + nbytes > f.len { jerr << host_prefix() << "the boot image of " << path << " is outside the file\n"; return 1; }
        for i in 0..nbytes { x86_gm[load_at + i] = f[rba * 2048 + i]; }
    } else {
        if f.len < 512 || (f[510] & 255) != 0x55 || (f[511] & 255) != 0xaa {
            jerr << host_prefix() << path << " is not a boot sector (512 bytes ending with 55 AA) and not a CD with a boot entry\n"; return 1;
        }
        for i in 0..512 { x86_gm[load_at + i] = f[i]; }
    }
    pc_disk = f;
    for i in 0..6 { pc_seg[i] = 0; pc_sb[i] = 0; }
    pc_pe = 0; pc_cs32 = 0; pc_ss32 = 0; pc_ipm = 0xffff; pc_spm = 0xffff; pc_pmask = 0xfffff;
    for i in 0..5 { pc_cr[i] = 0; }
    for i in 0..16 { x86_r[i] = 0; }
    x86_r[4] = 0x7c00;                                              // sp
    x86_r[2] = pc_boot_drive;                                       // dl: the boot drive
    x86_rip = load_at & 0xffff; pc_seg[1] = (load_at >> 4) & 0xf000; pc_sb[1] = pc_seg[1] << 4;
    x86_g_min = 1 << 63;
    x86_exit_code = 0; pc_halted = 0; pc_n = 0;
    x86_cpl = 0; x86_wp = 0; x86_nxe = 0; x86_pse = 0; x86_gsbase = 0; pc_tr_base = 0; pc_kgs = 0;
    x86_running = 1; x86_pg = 0; x86_pf_flag = 0; pc_lma = 0; pc_cs64 = 0; pc_efer = 0;
    switch host_option("PCWATCH") { Option::Some(v): { if v.len > 0 { i64 w = 0; for i in 0..v.len { i64 c = v[i]; i64 d = 0; if c >= 48 && c <= 57 { d = c - 48; } else if c >= 97 && c <= 102 { d = c - 87; } w = w * 16 + d; } pc_watch = w; } } Option::None: { } }
    switch host_option("PCTRACE") { Option::Some(v): { if v.len > 0 { pc_trace = 1; x86_trace = 1; } } Option::None: { } }
    pc_if = 0; pc_hlt = 0; pc_imr = 0; pc_isr = 0; pc_irq0 = 0; pc_pit_on = 0; pc_printed = 0;
    return 0;
}

// true when the machine has stopped (HLT with no way out, or a fault)
bool pc_ended() { return pc_halted != 0; }

// one step of the machine: the clock, then one instruction (the body of the loop of pc_boot)
void pc_one() {
        if pc_trace == 1 {
            String hx = "0123456789abcdef"; String bs = ""; i64 la = pc_lin(1, x86_rip);
            for k in 0..8 { i64 b0 = x86_rd8(la + k); bs = bs + hx.slice(b0 >> 4, (b0 >> 4) + 1) + hx.slice(b0 & 15, (b0 & 15) + 1) + " "; }
            jerr << "pc " << tohex(pc_seg[1]) << ":" << tohex(x86_rip) << " (" << tohex(la) << ") " << bs << " ax=" << tohex(x86_r[0] & 0xffffffff) << " bx=" << tohex(x86_r[3] & 0xffffffff) << " cx=" << tohex(x86_r[1] & 0xffffffff) << " dx=" << tohex(x86_r[2] & 0xffffffff) << " si=" << tohex(x86_r[6] & 0xffffffff) << " di=" << tohex(x86_r[7] & 0xffffffff) << " bp=" << tohex(x86_r[5] & 0xffffffff) << " sp=" << tohex(x86_r[4]) << " pe=" << tohex(pc_pe) << "\n";
        }
        pc_tick();
        if pc_hlt == 1 {
            if pc_pit_on == 1 && pc_if == 1 { if pc_pit_next > pc_n { pc_n = pc_pit_next; } }    // sleep until the next tick
            else { pc_halted = 1; }
        } else if pc_cs64 == 1 { pc_step64(); } else { pc_step(); }
}

// the whole run from the command line: open, run to the end (or the limit), show the screen
i64 pc_boot(String path, i64 limit) {
    if pc_open(path, true) != 0 { return 1; }
    while pc_halted == 0 {
        if limit > 0 && pc_n >= limit { return 2; }
        pc_one();
    }
    pc_vga_dump();
    return x86_exit_code;
}

// 1 when the bytes are a CD with a boot entry (El Torito), 2 when they are a boot sector (512 bytes or more, ending 55 AA, and not a program of another kind), else 0
i64 pc_kind_of(String f) {
    if f.len > 18 * 2048 && f[16 * 2048 + 1] == 'C' && f[16 * 2048 + 2] == 'D' && f[16 * 2048 + 3] == '0' && f[16 * 2048 + 4] == '0' && f[16 * 2048 + 5] == '1'
        && f[17 * 2048 + 1] == 'C' && f[17 * 2048 + 7] == 'E' && f[17 * 2048 + 8] == 'L' && f[17 * 2048 + 10] == 'T' { return 1; }
    if f.len < 512 || (f[510] & 255) != 0x55 || (f[511] & 255) != 0xaa { return 0; }
    if (f[0] & 255) == 0x7f && f[1] == 'E' && f[2] == 'L' && f[3] == 'F' { return 0; }          // an ELF program
    if f[0] == 'M' && f[1] == 'Z' { return 0; }                                                   // a Windows program
    return 2;
}
