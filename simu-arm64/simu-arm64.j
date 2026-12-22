// simu 0.2.0 -- a machine simulator you can put into your own program.   #import <simu>      (license: MPL-2.0)
//   Simu::init();
//   String why = Simu::load("hello.elf", args, 64);        // a static ARM64 program, or a bare #target virt one (64 MB of RAM)
//   if why.len == 0 { while Simu::step() { } jout << Simu::exit_code() << "\n"; }
// The CPU now: ARM64 (integer, scalar floating point, Linux system calls; the virt board: exceptions, timer, MMU, serial port, disk, screen).
// Everything of the engine begins with sm_ ; a program uses only the struct Simu. One machine at a time.
// The engine comes from the emulator jemu of the Jaric project (same author).
#import <stdlib>

// ---------------------------------------------------------------- the guest memory: a few regions of host memory
i64[] sm_reg_start;
i64[] sm_reg_size;
i64[] sm_reg_host;
i64 sm_last_reg;
i64 sm_next_map;                                   // where the next mmap goes in the guest address space
i64 sm_brk_base;
i64 sm_brk_now;
i64 sm_brk_end;

i64 sm_pc;
i64 sm_next_pc;
i64^ sm_X;                                         // x0 .. x30
i64 sm_sp;
i64 sm_fn;                                         // the flags N Z C V
i64 sm_fz;
i64 sm_fc;
i64 sm_fv;
i64 sm_done;
i64 sm_exit_code;
i64 sm_icount;
i64 sm_fpcr;                                       // FPCR and FPSR of a user program (kept, not used by the arithmetic)
i64 sm_fpsr;
i64 sm_tpidr;                                      // the thread register (msr / mrs)
i64^ sm_VL;                                        // v0 .. v31: the low and the high 64 bits
i64^ sm_VH;
i64 sm_excl_addr;                                  // ldxr / stxr
// ---- system mode (jemu --system KERNEL.elf): the kernel starts at EL1, the user programs run at EL0; svc, exception vectors, eret, system registers, a UART
bool sm_sysmode;
i64 sm_el;                                         // the exception level now: 0 user, 1 kernel
i64 sm_sp_el0;                                     // the stack pointers: sp is the one of the level that runs
i64 sm_sp_el1;
i64 sm_vbar;                                       // VBAR_EL1: the table of the exception vectors
i64 sm_elr;                                        // ELR_EL1: where eret goes
i64 sm_spsr;                                       // SPSR_EL1: the state saved at the exception
i64 sm_esr;                                        // ESR_EL1: what happened
i64 sm_far;                                        // FAR_EL1: the address of a fault
i64 sm_sctlr;
i64 sm_tpidr_el1;
i64 sm_daif;                                       // the mask bits D A I F (bits 9 8 7 6)
i64 sm_timer_ctl;                                  // CNTV_CTL_EL0: bit 0 enable, bit 1 mask
i64 sm_timer_cmp;                                  // the compare value, in instructions
i64 sm_ttbr0;                                      // the page tables (MMU): TTBR0_EL1 for the addresses that start with 16 zero bits, TTBR1_EL1 for 16 one bits
i64 sm_ttbr1;
i64 sm_tcr;
i64 sm_mair;
bool sm_aborted;                                   // a memory access raised an exception: step() goes on at the vector
i64^ sm_tlb;                                       // 64 entries of 3: the page (| 1), the physical page, the attributes
i64 sm_rx_byte;                                    // the UART: the next byte from the standard input (0x04 at the end of it)
// PL011 registers that only keep a value (QEMU virt has them; the values after reset are QEMU's)
i64 sm_pl_ibrd; i64 sm_pl_fbrd; i64 sm_pl_lcrh; i64 sm_pl_cr = 0x300; i64 sm_pl_ifls = 0x12; i64 sm_pl_imsc;
// GICv2 of QEMU virt (one core): the distributor at 0x08000000, the cpu interface at 0x08010000. Only the interrupts 0..31 are modelled;
// the source is the virtual timer (INTID 27). While the distributor is off, the timer interrupt goes straight to the core as before.
i64 sm_gicd_ctlr; i64 sm_gicc_ctlr; i64 sm_gicc_pmr; i64 sm_gicc_bpr; i64 sm_gic_enable; i64 sm_gic_active; i64 sm_gic_pend;
i64 sm_gic_prio[32];
bool sm_rx_have;
i64 sm_rx_pending;                                  // a byte that was read after an ESC that was not a message of the app
bool sm_rx_has_pending;
bool sm_trace_calls;                               // JEMU_TRACE=1: every Linux call of the program is written on the error output
i64 sm_fb_addr;                                    // the screen (jemu --system KERNEL --screen FILE.ppm): a frame buffer at 0x0B00_0000, 32 bits per pixel (blue, green, red, 0 in memory)
i64 sm_fb_w;                                       // registers: ADDR 0x00, WIDTH 0x08, HEIGHT 0x10, FLUSH 0x18 (a write saves the picture as a PPM file)
i64 sm_fb_h;
i64 sm_fb_flushes;
char^ sm_screen_path;
char^ sm_gfx_path;                                 // --gfx FILE: show the screen live in the Jaric app (the file holds the pixels; the app is told by OSC 7777;gfx;open / present) at about 25 pictures a second
i64 sm_gfx_fd;
bool sm_gfx_opened;
i64 sm_disk_fd;                                    // the disk image (jemu --system KERNEL --disk FILE): a block device at 0x0A00_0000
i64 sm_disk_sectors;
i64 sm_disk_sector;                                // the registers of the device
i64 sm_disk_addr;
i64 sm_disk_count;
i64 sm_disk_status;
i64 sm_kshift;                                     // --shift N: the kernel image is loaded N bytes higher than its ELF says (its code does not depend on the place)
i64 sm_max_steps;                                  // a kernel that runs away is stopped

// jemu --system on a terminal: the keys go to the machine one by one and the terminal does not echo them (the console of the kernel echoes)
char sm_tty_saved[64];
bool sm_tty_changed;

void sm_tty_raw_on() {
    if Sys::isatty(0) != 0 { return; }
    char t[64];
    Sys::call(29, 0, 21505, (i64)@t, 0, 0, 0);                // TCGETS
    for i in 0..64 { sm_tty_saved[i] = t[i]; }
    t[12] = t[12] & 245;                                      // lflag: ECHO (8) and ICANON (2) off, ISIG stays: Ctrl-C comes as the signal, run() stops at the next check
    Sys::call(29, 0, 21506, (i64)@t, 0, 0, 0);                // TCSETS
    sm_tty_changed = true;
}

void sm_tty_restore() {
    if !sm_tty_changed { return; }
    sm_tty_changed = false;
    Sys::call(29, 0, 21506, (i64)@sm_tty_saved, 0, 0, 0);
}

String sm_engine_version() { return "0.14.0"; }

bool sm_is_board;
// at the prompt of simucli a fault of the program must not end simucli: the machine stops and the person can look at it
bool sm_s86_stay;                   // true: a fault stops the machine; false: it ends simucli with the code
bool sm_s86_broke;                  // the machine stopped because of a fault
i64 sm_s86_scratch[4];              // what a bad address gives

void sm_die(String msg, i64 code) {
    sm_tty_restore();
    cerr << "simu: " << msg << "\n";
    Sys::exit(code);
}

String sm_hex(i64 v) {
    String digits = "0123456789abcdef";
    String r = "";
    for i in 0..16 {
        i64 d = (v >> (60 - i * 4)) & 15;
        r.push(digits[d]);
    }
    return r;
}

i64 sm_ram_mb;                                      // the memory of the machine: as much as Android gives (JARIC_RAM_MB, set by the app from what is free), 64 MB at least

// the memory of the machine: mapped, not touched: Android gives the pages when the system uses them
void sm_add_ram(i64 start, i64 size) {
    i64 h = Sys::call(222, 0, size, 3, 0x4022, 0 - 1, 0);                       // mmap(PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE)
    if h < 0 && size > 67108864 {
        sm_ram_mb = 64;
        size = 67108864;
        h = Sys::call(222, 0, size, 3, 0x4022, 0 - 1, 0);
    }
    sm_reg_start.push(start);
    sm_reg_size.push(size);
    sm_reg_host.push(h);
}

void sm_add_region(i64 start, i64 size) {
    i64 h = (i64)Mem::alloc(size);
    Mem::set((char^)h, 0, size);
    sm_reg_start.push(start);
    sm_reg_size.push(size);
    sm_reg_host.push(h);
}

// the host address of guest memory [addr, addr+len), or 0
i64 sm_host_of(i64 addr, i64 len) {
    i64 k = sm_last_reg;
    i64 off = addr - sm_reg_start[k];
    if off >= 0 && off + len <= sm_reg_size[k] { return sm_reg_host[k] + off; }
    for i in 0..sm_reg_start.len {
        off = addr - sm_reg_start[i];
        if off >= 0 && off + len <= sm_reg_size[i] { sm_last_reg = i; return sm_reg_host[i] + off; }
    }
    return 0;
}

i64 sm_fault(i64 addr, String what) {
    sm_tty_restore();
    if !sm_s86_broke {
        cerr << "simu: the program stopped: it tried to " << what << " the address 0x" << sm_hex(addr) << ", where there is no memory\n";
        cerr << "        (the instruction at pc=0x" << sm_hex(sm_pc) << ")\n";
        i64 end = 0x40000000 + sm_ram_mb * 1048576;
        if sm_is_board && addr >= end && addr < end + 0x10000000 {
            cerr << "        the RAM of the machine ends at 0x" << sm_hex(end) << " (" << sm_ram_mb << " MB from 0x40000000): give it more, or make `ram` in #target smaller\n";
        }
    }
    if !sm_s86_stay { Sys::exit(139); }
    sm_s86_broke = true;
    sm_done = 1;
    sm_exit_code = 139;
    sm_s86_scratch[0] = 0;
    return (i64)@sm_s86_scratch[0];
}

// ---- the text screen: with --text the letters that the kernel writes to the UART are drawn on the screen of the app (a grid of cells; the font is a file, see mkfont.py)
bool sm_text_mode;
char^ sm_font_data;
i64 sm_font_cw;
i64 sm_font_ch;
char^ sm_tg_cells;
char^ sm_tg_pix;
i64 sm_tg_cols;
i64 sm_tg_rows;
i64 sm_tg_x;
i64 sm_tg_y;
bool sm_tg_dirty;
i64 sm_tg_w;
i64 sm_tg_h;

void sm_text_start(char^ font_path) {
    i64 fd = Sys::call(56, 0 - 100, (i64)font_path, 0, 0, 0, 0);
    if fd < 0 { return; }
    sm_font_data = (char^)Mem::alloc(30000);
    i64 n = Sys::read(fd, sm_font_data, 30000);
    Sys::close(fd);
    if n < 4 { return; }
    sm_font_cw = sm_font_data[0] & 255;
    sm_font_ch = sm_font_data[1] & 255;
    sm_tg_w = 540;
    sm_tg_h = 960;
    sm_tg_cols = sm_tg_w / sm_font_cw;
    sm_tg_rows = sm_tg_h / sm_font_ch;
    sm_tg_cells = (char^)Mem::alloc(sm_tg_cols * sm_tg_rows + 16);
    for i in 0..(sm_tg_cols * sm_tg_rows) { sm_tg_cells[i] = (char)32; }
    sm_tg_pix = (char^)Mem::alloc(sm_tg_w * sm_tg_h * 4 + 16);
    sm_text_mode = true;
    sm_tg_dirty = true;
}

void sm_tg_scroll() {
    for i in 0..((sm_tg_rows - 1) * sm_tg_cols) { sm_tg_cells[i] = sm_tg_cells[i + sm_tg_cols]; }
    for i in 0..sm_tg_cols { sm_tg_cells[(sm_tg_rows - 1) * sm_tg_cols + i] = (char)32; }
    sm_tg_y = sm_tg_rows - 1;
}

void sm_tg_newline() {
    sm_tg_x = 0;
    sm_tg_y += 1;
    if sm_tg_y >= sm_tg_rows { sm_tg_scroll(); }
}

// one letter of the kernel: a new line, a return, a backspace, or a printable one
void sm_tg_put(i64 c) {
    sm_tg_dirty = true;
    if c == 10 { sm_tg_newline(); return; }
    if c == 13 { sm_tg_x = 0; return; }
    if c == 8 { if sm_tg_x > 0 { sm_tg_x -= 1; } return; }
    if c < 32 || c > 126 { return; }
    if sm_tg_x >= sm_tg_cols { sm_tg_newline(); }
    sm_tg_cells[sm_tg_y * sm_tg_cols + sm_tg_x] = (char)c;
    sm_tg_x += 1;
}

void sm_text_render() {
    for p in 0..(sm_tg_w * sm_tg_h) {
        sm_tg_pix[p * 4] = (char)20;
        sm_tg_pix[p * 4 + 1] = (char)10;
        sm_tg_pix[p * 4 + 2] = (char)8;
        sm_tg_pix[p * 4 + 3] = (char)255;
    }
    for row in 0..sm_tg_rows {
        for col in 0..sm_tg_cols {
            i64 c = sm_tg_cells[row * sm_tg_cols + col] & 255;
            bool cur = row == sm_tg_y && col == sm_tg_x;
            if (c <= 32 || c > 126) && !cur { continue; }
            if c < 32 || c > 126 { c = 32; }
            i64 g = 4 + (c - 32) * sm_font_cw * sm_font_ch;
            for gy in 0..sm_font_ch {
                for gx in 0..sm_font_cw {
                    i64 a = sm_font_data[g + gy * sm_font_cw + gx] & 255;
                    if cur { a = 255 - a; if a < 90 { a = 90; } }
                    if a == 0 { continue; }
                    i64 o = ((row * sm_font_ch + gy) * sm_tg_w + col * sm_font_cw + gx) * 4;
                    sm_tg_pix[o] = (char)(20 + ((255 - 20) * a) / 255);          // blue
                    sm_tg_pix[o + 1] = (char)(10 + ((228 - 10) * a) / 255);      // green
                    sm_tg_pix[o + 2] = (char)(8 + ((200 - 8) * a) / 255);        // red
                }
            }
        }
    }
    sm_gfx_present(sm_tg_pix, sm_tg_w, sm_tg_h, false);
    sm_tg_dirty = false;
}

void sm_fb_live() {
    i64 n = sm_fb_w * sm_fb_h;
    i64 h = sm_host_of(sm_fb_addr, n * 4);
    if h == 0 { return; }
    sm_gfx_present((char^)h, sm_fb_w, sm_fb_h, true);
}

// shows a picture (blue, green, red, any; w x h) on the screen of the app; slow: wait 40 ms (an animation at about 25 pictures a second)
void sm_gfx_present(char^ src, i64 w, i64 h, bool slow) {
    i64 n = w * h;
    char^ buf = (char^)Mem::alloc(n * 4 + 16);
    for i in 0..n {
        buf[i * 4] = src[i * 4];
        buf[i * 4 + 1] = src[i * 4 + 1];
        buf[i * 4 + 2] = src[i * 4 + 2];
        buf[i * 4 + 3] = (char)255;
    }
    if !sm_gfx_opened {
        sm_gfx_fd = Sys::call(56, 0 - 100, (i64)sm_gfx_path, 66, 420, 0, 0);                 // openat(O_RDWR | O_CREAT)
        String open = "\x1b]7777;gfx;open;" + stg(w) + ";" + stg(h) + ";";
        open.append(sm_gfx_path);
        open.append(";fill");
        open.append("\x07");
        Sys::write(1, open.c(), open.len);
        sm_gfx_opened = true;
    }
    if sm_gfx_fd >= 0 { Sys::call(68, sm_gfx_fd, (i64)buf, n * 4, 0, 0, 0); }                 // pwrite64
    String pres = "\x1b]7777;gfx;present\x07";
    Sys::write(1, pres.c(), pres.len);
    Mem::free(buf);
    if slow {
        i64^ ts = (i64^)Mem::alloc(16);
        ts[0] = 0;
        ts[1] = 40000000;
        Sys::call(101, (i64)ts, 0, 0, 0, 0, 0);                                        // nanosleep 40 ms
        Mem::free(ts);
    }
}

// the live screen stays for two seconds after the machine has stopped, then the app gets its terminal back
void sm_gfx_end() {
    if !sm_gfx_opened { return; }
    if sm_text_mode && sm_tg_dirty { sm_text_render(); }
    i64^ ts = (i64^)Mem::alloc(16);
    ts[0] = 2;
    ts[1] = 0;
    Sys::call(101, (i64)ts, 0, 0, 0, 0, 0);
    String cl = "\x1b]7777;gfx;close\x07";
    Sys::write(1, cl.c(), cl.len);
}

void sm_fb_flush() {
    if sm_gfx_path != null && sm_fb_w > 0 && sm_fb_h > 0 && sm_fb_w * sm_fb_h <= 4000000 { sm_fb_live(); }
    if sm_screen_path == null || sm_fb_w < 1 || sm_fb_h < 1 || sm_fb_w * sm_fb_h > 4000000 { return; }
    i64 n = sm_fb_w * sm_fb_h;
    i64 h = sm_host_of(sm_fb_addr, n * 4);
    if h == 0 { return; }
    char^ out = (char^)Mem::alloc(n * 3 + 32);
    char^ hd = (char^)Mem::alloc(64);
    String head = "P6\n" + stg(sm_fb_w) + " " + stg(sm_fb_h) + "\n255\n";
    i64 hl = head.len;
    char^ src = (char^)h;
    for i in 0..n {
        out[i * 3] = src[i * 4 + 2];
        out[i * 3 + 1] = src[i * 4 + 1];
        out[i * 3 + 2] = src[i * 4];
    }
    i64 fd = Sys::call(56, 0 - 100, (i64)sm_screen_path, 577, 420, 0, 0);          // openat(O_WRONLY, O_CREAT, O_TRUNC)
    if fd >= 0 {
        Sys::call(64, fd, (i64)head.c(), hl, 0, 0, 0);
        Sys::call(64, fd, (i64)out, n * 3, 0, 0, 0);
        Sys::call(57, fd, 0, 0, 0, 0, 0);
    }
    Mem::free(out);
    Mem::free(hd);
    sm_fb_flushes += 1;
}

i64 sm_disk_do(i64 cmd) {                          // 1 read, 2 write: count sectors of 512 bytes between the disk and the guest memory at disk_addr
    sm_disk_status = 1;
    if sm_disk_fd < 0 || sm_disk_count < 1 || sm_disk_sector < 0 || sm_disk_sector + sm_disk_count > sm_disk_sectors { return 0; }
    i64 len = sm_disk_count * 512;
    i64 h = sm_host_of(sm_disk_addr, len);
    if h == 0 { return 0; }
    i64 r = 0 - 1;
    if cmd == 1 { r = Sys::call(67, sm_disk_fd, h, len, sm_disk_sector * 512, 0, 0); }          // pread64
    if cmd == 2 { r = Sys::call(68, sm_disk_fd, h, len, sm_disk_sector * 512, 0, 0); }          // pwrite64
    if r == len { sm_disk_status = 0; }
    return 0;
}

// ---- the 2D accelerator at 0x0E000000: the system writes the arguments (registers 0x08 ...) and the operation (0x00), a write to 0x80 does it. The host does it at the speed of the phone (the system draws pixel by pixel in the machine: a whole screen took a second).
// Operations: 1 fill (base, stride, x, y, w, h, colour, clip w, clip h), 2 wallpaper (base, stride, w, h), 3 copy (dst, dst stride, dx, dy, src, src stride, sx, sy, w, h).
i64 sm_gp[16];

void sm_gpu_exec() {
    i64 op = sm_gp[0];
    if op == 1 {
        i64 base = sm_gp[1];
        i64 stride = sm_gp[2];
        i64 x = sm_gp[3];
        i64 y = sm_gp[4];
        i64 w = sm_gp[5];
        i64 h = sm_gp[6];
        i64 c = sm_gp[7];
        i64 cw = sm_gp[8];
        i64 ch = sm_gp[9];
        i64 x0 = x;
        i64 y0 = y;
        if x0 < 0 { x0 = 0; }
        if y0 < 0 { y0 = 0; }
        i64 x1 = x + w;
        i64 y1 = y + h;
        if x1 > cw { x1 = cw; }
        if y1 > ch { y1 = ch; }
        if x1 <= x0 || y1 <= y0 { return; }
        i64 hp = sm_host_of(base + (y0 * stride + x0) * 4, ((y1 - y0 - 1) * stride + (x1 - x0)) * 4);
        if hp == 0 { return; }
        u32^ p = (u32^)hp;
        u32 cv = (u32)c;
        for yy in 0..(y1 - y0) {
            i64 row = yy * stride;
            for xx in 0..(x1 - x0) { p[row + xx] = cv; }
        }
    } else if op == 2 {
        i64 base = sm_gp[1];
        i64 stride = sm_gp[2];
        i64 w = sm_gp[3];
        i64 h = sm_gp[4];
        i64 hp = sm_host_of(base, ((h - 1) * stride + w) * 4);
        if hp == 0 { return; }
        u32^ p = (u32^)hp;
        for yy in 0..h {
            i64 c = (24 + yy / 14) | ((10 + yy / 50) << 8) | ((8 + yy / 90) << 16) | (255 << 24);
            u32 cv = (u32)c;
            i64 row = yy * stride;
            for xx in 0..w { p[row + xx] = cv; }
        }
    } else if op == 3 {
        i64 dst = sm_gp[1];
        i64 ds = sm_gp[2];
        i64 dx = sm_gp[3];
        i64 dy = sm_gp[4];
        i64 src = sm_gp[5];
        i64 ss = sm_gp[6];
        i64 sm_sx = sm_gp[7];
        i64 sy = sm_gp[8];
        i64 w = sm_gp[9];
        i64 h = sm_gp[10];
        i64 dp = sm_host_of(dst + (dy * ds + dx) * 4, ((h - 1) * ds + w) * 4);
        i64 sph = sm_host_of(src + (sy * ss + sm_sx) * 4, ((h - 1) * ss + w) * 4);
        if dp == 0 || sph == 0 { return; }
        u32^ d = (u32^)dp;
        u32^ s = (u32^)sph;
        for yy in 0..h {
            i64 drow = yy * ds;
            i64 srow = yy * ss;
            for xx in 0..w { d[drow + xx] = s[srow + xx]; }
        }
    } else if op == 5 {                                    // a picture made bigger by a whole number: dst, dst stride, dx, dy, src, src stride, w, h, scale, clip w, clip h
        i64 dst = sm_gp[1];
        i64 ds = sm_gp[2];
        i64 dx = sm_gp[3];
        i64 dy = sm_gp[4];
        i64 src = sm_gp[5];
        i64 ss = sm_gp[6];
        i64 w = sm_gp[7];
        i64 h = sm_gp[8];
        i64 sc = sm_gp[9];
        i64 cw = sm_gp[10];
        i64 chh = sm_gp[11];
        if sc < 1 || w < 1 || h < 1 { return; }
        i64 sph = sm_host_of(src, ((h - 1) * ss + w) * 4);
        i64 dph = sm_host_of(dst, (chh * ds) * 4);
        if sph == 0 || dph == 0 { return; }
        u32^ s = (u32^)sph;
        u32^ d = (u32^)dph;
        for yy in 0..h {
            for xx in 0..w {
                u32 cv = s[yy * ss + xx] | (u32)4278190080;
                for v in 0..sc {
                    i64 py = dy + yy * sc + v;
                    if py < 0 || py >= chh { continue; }
                    for u in 0..sc {
                        i64 px2 = dx + xx * sc + u;
                        if px2 >= 0 && px2 < cw { d[py * ds + px2] = cv; }
                    }
                }
            }
        }
    }
}

// ---- the host call device at 0x0D000000: CMD 0x00 (where the command text is, in the memory of the guest), OUT 0x08 (where the answer goes, 4 KB), GO 0x10 (a write does it), STATUS 0x18 (0 = ok).
// The commands: "list" (the programs of the store: id, version, name, tab separated), "get ID" (download the package ID into the folder of the disk), "remove ID" (delete it from the folder), "remount" (the disk gets the files of the folder again).
// It is how the system reaches the network and the folder of the phone: only these commands are done, nothing else.


// ---- the touch device at 0x0C000000: SEQ 0x00 (counts the events), X 0x08, Y 0x10 (dots of the screen), STATE 0x18 (1 down, 2 move, 3 up), ID 0x20 (the finger)
i64 sm_touch_seq;
i64 sm_home_flag;                                  // the swipe up from the bottom edge (the gesture for home): the register 0x30 tells it once
i64 sm_g_start;
i64 sm_touch_x;
i64 sm_touch_y;
i64 sm_touch_state;
i64 sm_touch_id;

// the message of the app  7777;touch;D|M|U;x;y;id
void sm_touch_message(char^ m) {
    char^ vw = "7777;gfx-view;";                                     // the app says how many dots of the picture are seen (the keyboard hides a part): state 4, Y = the height
    i64 j = 0;
    while vw[j] != 0 && m[j] == vw[j] { j += 1; }
    if vw[j] == 0 {
        i64 hv = 0;
        while (m[j] & 255) >= 48 && (m[j] & 255) <= 57 { hv = hv * 10 + (m[j] & 255) - 48; j += 1; }
        sm_touch_y = hv;
        sm_touch_state = 4;
        sm_touch_seq += 1;
        return;
    }
    char^ gb = "7777;gfx-back";                                      // the back key of the phone: an event (state 6) and the same as the swipe up for a program that runs
    i64 b = 0;
    while gb[b] != 0 && m[b] == gb[b] { b += 1; }
    if gb[b] == 0 { sm_touch_state = 6; sm_touch_seq += 1; sm_home_flag = 1; return; }
    char^ gc = "7777;gfx-closed";                                    // the back key of the app closed the screen: the machine is turned off
    i64 q = 0;
    while gc[q] != 0 && m[q] == gc[q] { q += 1; }
    if gc[q] == 0 { sm_done = 1; sm_exit_code = 0; return; }
    char^ pre = "7777;touch;";
    i64 i = 0;
    while pre[i] != 0 { if m[i] != pre[i] { return; } i += 1; }
    i64 sm_st = 0;
    if m[i] == 'D' { sm_st = 1; } else if m[i] == 'M' { sm_st = 2; } else if m[i] == 'U' { sm_st = 3; } else { return; }
    i += 2;
    i64 f = 0;
    i64 v = 0;
    i64 xs = 0;
    i64 ys = 0;
    i64 ids = 0;
    while true {
        i64 c = m[i] & 255;
        if c >= 48 && c <= 57 { v = v * 10 + c - 48; }
        else {
            if f == 0 { xs = v; } else if f == 1 { ys = v; } else { ids = v; }
            f += 1;
            v = 0;
            if c == 0 { break; }
        }
        i += 1;
    }
    sm_touch_x = xs;
    sm_touch_y = ys;
    sm_touch_id = ids;
    sm_touch_state = sm_st;
    sm_touch_seq += 1;
    if sm_st == 1 { sm_g_start = 0 - 1; if ys > sm_fb_h - 70 { sm_g_start = ys; } }
    if sm_st == 3 && sm_g_start > 0 && ys < sm_g_start - 120 { sm_home_flag = 1; }
    if sm_st == 3 { sm_g_start = 0 - 1; }
}

char sm_kq[256];                                                   // keys that host_poll found: the kernel gets them first
i64 sm_kq_head;
i64 sm_kq_tail;

// looks at the input without waiting (a program that asks for the touch does not block): the messages of the app go to the touch device, a key waits in rx_byte
void sm_host_poll() {
    i64 pfd[1];
    i64 ts[2];
    for round in 0..64 {
        pfd[0] = 1 << 32;                                      // fd 0, POLLIN
        ts[0] = 0;
        ts[1] = 0;
        i64 r = Sys::call(73, (i64)@pfd, 1, (i64)@ts, 0, 0, 0);          // ppoll with no wait
        if r <= 0 || ((pfd[0] >> 48) & 1) == 0 { return; }
        char one[2];
        i64 n = Sys::read(0, @one, 1);
        if n <= 0 { return; }
        i64 c = one[0] & 255;
        if c == 27 {
            i64 n2 = Sys::read(0, @one, 1);
            if n2 > 0 && (one[0] & 255) == 93 {
                char msg[64];
                i64 ml = 0;
                i64 m = Sys::read(0, @one, 1);
                while m > 0 && (one[0] & 255) != 7 { if ml < 63 { msg[ml] = one[0]; ml += 1; } m = Sys::read(0, @one, 1); }
                msg[ml] = 0;
                sm_touch_message(@msg);
            }
        } else if sm_kq_tail - sm_kq_head < 256 {
            sm_kq[sm_kq_tail % 256] = (char)c;
            sm_kq_tail += 1;
        }
    }
}

bool sm_gic_line27() { return sm_timer_due(); }                          // the virtual timer: a level, high while enabled, not masked and met
// the interrupt that the cpu interface would give now: 27, or 1023 (nothing)
i64 sm_gic_best() {
    if (sm_gicd_ctlr & 1) == 0 || (sm_gicc_ctlr & 1) == 0 { return 1023; }
    if ((sm_gic_enable >> 27) & 1) == 0 || ((sm_gic_active >> 27) & 1) == 1 { return 1023; }
    if !sm_gic_line27() && ((sm_gic_pend >> 27) & 1) == 0 { return 1023; }
    if sm_gic_prio[27] >= (sm_gicc_pmr & 255) { return 1023; }
    return 27;
}
i64 sm_gic_ld(i64 addr) {
    i64 o = addr - 0x08000000;
    if o >= 0x10000 {
        i64 c = o - 0x10000;
        if c == 0x00 { return sm_gicc_ctlr; }
        if c == 0x04 { return sm_gicc_pmr; }
        if c == 0x08 { return sm_gicc_bpr; }
        if c == 0x0c || c == 0x18 {                                  // IAR (acknowledges) and HPPIR (only looks)
            i64 b = sm_gic_best();
            if b == 27 && c == 0x0c { sm_gic_active = sm_gic_active | (1 << 27); sm_gic_pend = sm_gic_pend & ~(1 << 27); }
            return b;
        }
        if c == 0x14 { if ((sm_gic_active >> 27) & 1) == 1 { return sm_gic_prio[27] & 0xf8; } return 0xff; }   // RPR
        if c == 0xfc { return 0x0202043b; }
        return 0;
    }
    if o == 0x000 { return sm_gicd_ctlr; }
    if o == 0x004 { return 0x8; }                                    // TYPER: 288 interrupts, one core
    if o == 0x008 { return 0x43b; }                                  // IIDR
    if o >= 0x100 && o < 0x104 { return sm_gic_enable; }             // ISENABLER0
    if o >= 0x180 && o < 0x184 { return sm_gic_enable; }             // ICENABLER0
    if o >= 0x200 && o < 0x204 { i64 p = sm_gic_pend; if sm_gic_line27() { p = p | (1 << 27); } return p; }
    if o >= 0x280 && o < 0x284 { i64 p = sm_gic_pend; if sm_gic_line27() { p = p | (1 << 27); } return p; }
    if o >= 0x300 && o < 0x304 { return sm_gic_active; }
    if o >= 0x380 && o < 0x384 { return sm_gic_active; }
    if o >= 0x400 && o < 0x420 { i64 k = (o - 0x400); return sm_gic_prio[k] | (sm_gic_prio[k + 1] << 8) | (sm_gic_prio[k + 2] << 16) | (sm_gic_prio[k + 3] << 24); }
    if o >= 0x800 && o < 0x820 { return 0x01010101; }                // ITARGETSR of the interrupts 0..31: the one core
    if o >= 0xfe0 && o < 0x1000 {
        i64 k = (o - 0xfe0) / 4;
        if k == 0 { return 0x90; }
        if k == 1 { return 0xb4; }
        if k == 2 { return 0x2b; }
        if k == 3 { return 0x00; }
        if k == 4 { return 0x0d; }
        if k == 5 { return 0xf0; }
        if k == 6 { return 0x05; }
        return 0xb1;
    }
    return 0;
}
void sm_gic_st(i64 addr, i64 v) {
    i64 o = addr - 0x08000000;
    if o >= 0x10000 {
        i64 c = o - 0x10000;
        if c == 0x00 { sm_gicc_ctlr = v & 1; }
        else if c == 0x04 { sm_gicc_pmr = v & 255; }
        else if c == 0x08 { sm_gicc_bpr = v & 7; }
        else if c == 0x10 { if (v & 1023) == 27 { sm_gic_active = sm_gic_active & ~(1 << 27); } }       // EOIR
        return;
    }
    if o == 0x000 { sm_gicd_ctlr = v & 1; }
    else if o >= 0x100 && o < 0x104 { sm_gic_enable = sm_gic_enable | (v & 4294967295); }
    else if o >= 0x180 && o < 0x184 { sm_gic_enable = sm_gic_enable & ~(v & 4294967295); }
    else if o >= 0x200 && o < 0x204 { sm_gic_pend = sm_gic_pend | (v & 4294967295); }
    else if o >= 0x280 && o < 0x284 { sm_gic_pend = sm_gic_pend & ~(v & 4294967295); }
    else if o >= 0x400 && o < 0x420 { i64 k = o - 0x400; sm_gic_prio[k] = v & 255; sm_gic_prio[k + 1] = (v >> 8) & 255; sm_gic_prio[k + 2] = (v >> 16) & 255; sm_gic_prio[k + 3] = (v >> 24) & 255; }
}

i64 sm_uart_ld(i64 addr) {
    if addr < 0x09000000 { return sm_gic_ld(addr); }
    if addr >= 0x0E000000 { return 1; }                           // the accelerator is there (the register 0 reads 1)
    if addr >= 0x0D000000 {
        i64 hoff = addr - 0x0D000000;
        if hoff == 0x18 { return 3; }                          // no host services in this engine
        return 0;
    }
    if addr >= 0x0C000000 {
        i64 toff = addr - 0x0C000000;
        if toff == 0x00 { return sm_touch_seq; }
        if toff == 0x38 { return sm_ram_mb; }                                    // the memory of the machine in MB
        if toff == 0x30 { i64 hv = sm_home_flag; sm_home_flag = 0; return hv; }
        if toff == 0x28 { sm_host_poll(); return sm_touch_seq; }                    // a program that asks for the touch: the input is looked at (without waiting) first
        if toff == 0x08 { return sm_touch_x; }
        if toff == 0x10 { return sm_touch_y; }
        if toff == 0x18 { return sm_touch_state; }
        if toff == 0x20 { return sm_touch_id; }
        return 0;
    }
    if addr >= 0x0B000000 && addr < 0x0C000000 {                     // the screen: the registers can be read back
        i64 foff = addr - 0x0B000000;
        if foff == 0x00 { return sm_fb_addr; }
        if foff == 0x08 { return sm_fb_w; }
        if foff == 0x10 { return sm_fb_h; }
        return 0;
    }
    if addr >= 0x0A000000 && addr < 0x0B000000 {                     // the disk: STATUS (0x20), SIZE in sectors (0x28)
        i64 doff = addr - 0x0A000000;
        if doff == 0x20 { return sm_disk_status; }
        if doff == 0x28 { return sm_disk_sectors; }
        return 0;
    }
    i64 off = addr - 0x09000000;
    if off == 0x18 {                            // UARTFR: bit 4 = nothing to read, bit 7 = the transmitter is empty. A read of this register waits for a key (the machine has nothing else to do)
        if !sm_rx_have && sm_kq_head < sm_kq_tail { sm_rx_byte = sm_kq[sm_kq_head % 256] & 255; sm_kq_head += 1; sm_rx_have = true; }
        if !sm_rx_have && sm_rx_has_pending { sm_rx_byte = sm_rx_pending; sm_rx_has_pending = false; sm_rx_have = true; }
        if !sm_rx_have {
            if sm_text_mode && sm_tg_dirty { sm_text_render(); }
            Sys::write(1, null, 0);                                   // what the machine printed is shown before it waits for a key
            char one[2];
            i64 n = Sys::read(0, @one, 1);
            if n > 0 && (one[0] & 255) == 27 {                       // a message of the app (ESC ] ... BEL, a touch) is no key: it is read to its end and dropped
                i64 n2 = Sys::read(0, @one, 1);
                if n2 > 0 && (one[0] & 255) == 93 {
                    char msg[64];
                    i64 ml = 0;
                    i64 m = Sys::read(0, @one, 1);
                    while m > 0 && (one[0] & 255) != 7 { if ml < 63 { msg[ml] = one[0]; ml += 1; } m = Sys::read(0, @one, 1); }
                    msg[ml] = 0;
                    sm_touch_message(@msg);
                    sm_rx_have = false;
                    return 0x90;                                       // no key: the touch is in the registers of the touch device; the system looks at them
                } else if n2 > 0 { sm_rx_byte = 27; sm_rx_pending = one[0] & 255; sm_rx_has_pending = true; sm_rx_have = true; return 0x80; }
            }
            if n <= 0 && std_sig_seen[2] == 1 { sm_done = 1; sm_exit_code = 130; sm_rx_byte = 4; }      // Ctrl-C while the machine waits for a key: it ends
            else if n <= 0 { sm_rx_byte = 4; } else { sm_rx_byte = one[0] & 255; }
            sm_rx_have = true;
        }
        return 0x80;
    }
    if off == 0x24 { return sm_pl_ibrd; }
    if off == 0x28 { return sm_pl_fbrd; }
    if off == 0x2c { return sm_pl_lcrh; }
    if off == 0x30 { return sm_pl_cr; }
    if off == 0x34 { return sm_pl_ifls; }
    if off == 0x38 { return sm_pl_imsc; }
    if off == 0x3c { return 0x20; }          // RIS: the transmit interrupt is raised (the transmitter is always empty)
    if off == 0x40 { return sm_pl_imsc & 0x20; }                              // MIS = RIS and IMSC
    if off >= 0xfe0 && off < 0x1000 {                                         // the identification: PL011 r1p5 (PrimeCell 0xB105F00D)
        i64 k = (off - 0xfe0) / 4;
        if k == 0 { return 0x11; }
        if k == 1 { return 0x10; }
        if k == 2 { return 0x14; }
        if k == 3 { return 0x00; }
        if k == 4 { return 0x0d; }
        if k == 5 { return 0xf0; }
        if k == 6 { return 0x05; }
        return 0xb1;
    }
    if off == 0 {                               // UARTDR: the byte
        i64 b = sm_rx_byte;
        sm_rx_have = false;
        return b;
    }
    return 0;
}

void sm_mmio_st(i64 addr, i64 v) {
    if addr < 0x09000000 { sm_gic_st(addr, v); return; }
    if addr >= 0x0E000000 {
        i64 goff = addr - 0x0E000000;
        if goff == 0x80 { sm_gpu_exec(); }
        else if goff < 0x80 { sm_gp[goff / 8] = v; }
        return;
    }
    if addr >= 0x0D000000 {
        return;
    }
    if addr >= 0x0C000000 {
        if addr - 0x0C000000 == 0x40 {                              // SLEEP: the machine rests for that many milliseconds (a program that waits for the next frame does not burn the phone)
            i64^ ts = (i64^)Mem::alloc(16);
            ts[0] = v / 1000;
            ts[1] = (v % 1000) * 1000000;
            Sys::call(101, (i64)ts, 0, 0, 0, 0, 0);
            Mem::free(ts);
        }
        return;
    }
    if addr >= 0x0B000000 {                     // the screen: ADDR 0x00, WIDTH 0x08, HEIGHT 0x10, FLUSH 0x18
        i64 foff = addr - 0x0B000000;
        if foff == 0x00 { sm_fb_addr = v; }
        else if foff == 0x08 { sm_fb_w = v; }
        else if foff == 0x10 { sm_fb_h = v; }
        else if foff == 0x18 { sm_fb_flush(); }
        else if foff == 0x28 {                                  // MINIMIZE: the system is at its home screen and the back key came: the app goes to the background
            String mn = "\x1b]7777;gfx;minimize\x07";
            Sys::write(1, mn.c(), mn.len);
        }
        else if foff == 0x20 {                                  // KEYBOARD: the system asks the app to show (1) or hide (0) its keyboard
            String kb = "\x1b]7777;gfx;keys;";
            if v != 0 { kb.append("on"); } else { kb.append("off"); }
            kb.append("\x07");
            Sys::write(1, kb.c(), kb.len);
        }
        return;
    }
    if addr >= 0x0A000000 && addr < 0x0B000000 {                     // the disk: SECTOR 0x08, ADDR 0x10, COUNT 0x18, CMD 0x00 (1 read, 2 write: done at once)
        i64 doff = addr - 0x0A000000;
        if doff == 0x08 { sm_disk_sector = v; }
        else if doff == 0x10 { sm_disk_addr = v; }
        else if doff == 0x18 { sm_disk_count = v; }
        else if doff == 0x00 { sm_disk_do(v); }
        return;
    }
    if addr > 0x09000000 && addr < 0x09001000 {                          // the PL011 registers that keep a value
        i64 uo = addr - 0x09000000;
        if uo == 0x24 { sm_pl_ibrd = v & 0xffff; }
        else if uo == 0x28 { sm_pl_fbrd = v & 0x3f; }
        else if uo == 0x2c { sm_pl_lcrh = v & 0xff; }
        else if uo == 0x30 { sm_pl_cr = v & 0xffff; }
        else if uo == 0x34 { sm_pl_ifls = v & 0x3f; }
        else if uo == 0x38 { sm_pl_imsc = v & 0x7ff; }
        return;
    }
    if addr == 0x09000000 {                     // UARTDR: a character to the screen
        if sm_text_mode { sm_tg_put(v & 255); return; }
        char one[2];
        one[0] = (char)(v & 255);
        Sys::write(1, @one, 1);
    } else if addr == 0x09100000 {              // the end of the test (like the test finisher of QEMU): the value is the exit code
        sm_done = 1;
        sm_exit_code = v & 255;
    }
}

i64 sm_ld(i64 addr, i64 size) {
    if sm_mmu_on() { addr = sm_xlate(addr, 0); if addr < 0 { return 0; } }
    if sm_sysmode && addr >= 0x08000000 && addr < 0x0E001000 { return sm_uart_ld(addr); }
    i64 h = sm_host_of(addr, size);
    if h == 0 { h = sm_fault(addr, "read"); }
    if size == 8 { i64^ p = (i64^)h; return p[0]; }
    if size == 4 { u32^ p = (u32^)h; return (i64)p[0]; }
    char^ c = (char^)h;
    if size == 2 { return (c[0] & 255) | ((c[1] & 255) << 8); }
    return c[0] & 255;
}

void sm_st(i64 addr, i64 size, i64 v) {
    if sm_mmu_on() { addr = sm_xlate(addr, 1); if addr < 0 { return; } }
    if sm_sysmode && addr >= 0x08000000 && addr < 0x0E001000 { sm_mmio_st(addr, v); return; }
    i64 h = sm_host_of(addr, size);
    if h == 0 { h = sm_fault(addr, "write"); }
    if size == 8 { i64^ p = (i64^)h; p[0] = v; return; }
    if size == 4 { u32^ p = (u32^)h; p[0] = (u32)(v & 4294967295); return; }
    char^ c = (char^)h;
    c[0] = (char)(v & 255);
    if size == 2 { c[1] = (char)((v >> 8) & 255); }
}

// ---------------------------------------------------------------- small helpers
i64 sm_mask32(i64 v) { return v & 4294967295; }
i64 sm_sx(i64 v, i64 bits) { return (v << (64 - bits)) >> (64 - bits); }
i64 sm_lsr(i64 v, i64 n) {
    if n == 0 { return v; }
    return (v >> n) & ((1 << (64 - n)) - 1);
}
i64 sm_ror(i64 v, i64 n, i64 bits) {
    n = n % bits;
    if n == 0 { return v; }
    if bits == 32 {
        v = sm_mask32(v);
        return sm_mask32((v >> n) | (v << (32 - n)));
    }
    return sm_lsr(v, n) | (v << (64 - n));
}
bool sm_ult(i64 a, i64 b) { return (a xor (1 << 63)) < (b xor (1 << 63)); }

i64 sm_getx(i64 r, i64 sf) {                      // register r (31 = zero)
    if r == 31 { return 0; }
    if sf == 0 { return sm_mask32(sm_X[r]); }
    return sm_X[r];
}
i64 sm_getsp(i64 r, i64 sf) {                     // register r (31 = sp)
    if r == 31 { if sf == 0 { return sm_mask32(sm_sp); } return sm_sp; }
    return sm_getx(r, sf);
}
void sm_setx(i64 r, i64 v, i64 sf) {
    if r == 31 { return; }
    if sf == 0 { v = sm_mask32(v); }
    sm_X[r] = v;
}
void sm_setsp(i64 r, i64 v, i64 sf) {
    if r == 31 { if sf == 0 { v = sm_mask32(v); } sm_sp = v; return; }
    sm_setx(r, v, sf);
}

bool sm_cond_ok(i64 c) {
    bool r = false;
    i64 k = c >> 1;
    if k == 0 { r = sm_fz == 1; }
    else if k == 1 { r = sm_fc == 1; }
    else if k == 2 { r = sm_fn == 1; }
    else if k == 3 { r = sm_fv == 1; }
    else if k == 4 { r = sm_fc == 1 && sm_fz == 0; }
    else if k == 5 { r = sm_fn == sm_fv; }
    else if k == 6 { r = sm_fn == sm_fv && sm_fz == 0; }
    else { r = true; }
    if (c & 1) == 1 && c != 15 { r = !r; }
    return r;
}

// a + b + carry, with the flags when setf (sf = 1: 64 bits)
i64 sm_addc(i64 a, i64 b, i64 carry_in, i64 sf, bool setf) {
    i64 r = 0;
    if sf == 1 {
        r = a + b + carry_in;
        if setf {
            sm_fn = (r >> 63) & 1;
            sm_fz = 0; if r == 0 { sm_fz = 1; }
            i64 s1 = a + b;
            i64 c1 = 0; if sm_ult(s1, a) { c1 = 1; }
            i64 c2 = 0; if sm_ult(r, s1) { c2 = 1; }
            sm_fc = c1 | c2;
            sm_fv = 0;
            if ((a xor r) & (b xor r)) < 0 { sm_fv = 1; }
        }
    } else {
        a = sm_mask32(a);
        b = sm_mask32(b);
        i64 full = a + b + carry_in;
        r = sm_mask32(full);
        if setf {
            sm_fn = (r >> 31) & 1;
            sm_fz = 0; if r == 0 { sm_fz = 1; }
            sm_fc = (full >> 32) & 1;
            sm_fv = 0;
            if ((((a xor r) & (b xor r)) >> 31) & 1) == 1 { sm_fv = 1; }
        }
    }
    return r;
}

i64 sm_g_wmask;
i64 sm_g_tmask;
// DecodeBitMasks of the architecture: g_wmask and g_tmask (for a logical immediate only wmask is used)
void sm_bit_masks(i64 n, i64 imms, i64 immr, i64 datasize) {
    i64 len = 0;
    i64 t = (n << 6) | ((imms xor 63) & 63);
    for i in 0..7 { if ((t >> (6 - i)) & 1) == 1 { len = 6 - i; break; } }
    i64 esize = 1 << len;
    i64 levels = esize - 1;
    i64 s = imms & levels;
    i64 r = immr & levels;
    i64 diff = (s - r) & levels;
    i64 welem = (1 << (s + 1)) - 1;
    if s + 1 == 64 { welem = 0 - 1; }
    i64 telem = (1 << (diff + 1)) - 1;
    if diff + 1 == 64 { telem = 0 - 1; }
    i64 w = welem;
    if esize < 64 {
        if r != 0 { w = ((welem >> r) | (welem << (esize - r))) & ((1 << esize) - 1); }
    } else {
        w = sm_ror(welem, r, 64);
    }
    i64 wm = 0;
    i64 tm = 0;
    i64 k = 0;
    while k < 64 { wm = wm | (w << k); tm = tm | (telem << k); k += esize; }
    if datasize == 32 { wm = sm_mask32(wm); tm = sm_mask32(tm); }
    sm_g_wmask = wm;
    sm_g_tmask = tm;
}

// the second operand of a shifted register: type 0 lsl, 1 lsr, 2 asr, 3 ror
i64 sm_shifted(i64 rm, i64 type, i64 amt, i64 sf) {
    i64 v = sm_getx(rm, sf);
    if amt == 0 { return v; }
    if sf == 0 {
        if type == 0 { return sm_mask32(v << amt); }
        if type == 1 { return v >> amt; }
        if type == 2 { return sm_mask32(sm_sx(v, 32) >> amt); }
        return sm_ror(v, amt, 32);
    }
    if type == 0 { return v << amt; }
    if type == 1 { return sm_lsr(v, amt); }
    if type == 2 { return v >> amt; }
    return sm_ror(v, amt, 64);
}

// the second operand of an extended register
i64 sm_extended(i64 rm, i64 option, i64 shift, i64 sf) {
    i64 v = sm_getx(rm, 1);
    i64 e = v;
    if option == 0 { e = v & 255; }
    else if option == 1 { e = v & 65535; }
    else if option == 2 { e = sm_mask32(v); }
    else if option == 4 { e = sm_sx(v, 8); }
    else if option == 5 { e = sm_sx(v, 16); }
    else if option == 6 { e = sm_sx(v, 32); }
    e = e << shift;
    if sf == 0 { e = sm_mask32(e); }
    return e;
}

i64 sm_umulh(i64 a, i64 b) {
    i64 a0 = a & 4294967295;
    i64 a1 = sm_lsr(a, 32);
    i64 b0 = b & 4294967295;
    i64 b1 = sm_lsr(b, 32);
    i64 p00 = a0 * b0;
    i64 p01 = a0 * b1;
    i64 p10 = a1 * b0;
    i64 p11 = a1 * b1;
    i64 mid = sm_lsr(p00, 32) + (p01 & 4294967295) + (p10 & 4294967295);
    return p11 + sm_lsr(p01, 32) + sm_lsr(p10, 32) + sm_lsr(mid, 32);
}

i64 sm_udiv64(i64 a, i64 b) { return (i64)((u64)a / (u64)b); }

// ---------------------------------------------------------------- floating point (scalar): single = 0, double = 1
double sm_s_to_d(i64 sb) {
    i64 sign = (sb >> 31) & 1;
    i64 e = (sb >> 23) & 255;
    i64 m = sb & 0x7FFFFF;
    i64 bits = 0;
    if e == 255 { bits = (sign << 63) | (0x7FF << 52) | (m << 29); }
    else if e == 0 {
        if m == 0 { bits = sign << 63; }
        else {
            double v = (double)m * Math::from_bits(0x36A0000000000000);          // m * 2^-149
            if sign == 1 { v = 0.0 - v; }
            return v;
        }
    } else { bits = (sign << 63) | ((e - 127 + 1023) << 52) | (m << 29); }
    return Math::from_bits(bits);
}
i64 sm_d_to_s(double d) {
    float f = (float)d;
    double back = (double)f;
    i64 db = Math::to_bits(back);
    i64 sign = (db >> 63) & 1;
    i64 e = (db >> 52) & 0x7FF;
    i64 m = db & 0xFFFFFFFFFFFFF;
    if e == 0x7FF {
        if m == 0 { return (sign << 31) | (255 << 23); }
        return (sign << 31) | (255 << 23) | (1 << 22) | (m >> 29);
    }
    if e == 0 { return sign << 31; }
    i64 ex = e - 1023 + 127;
    if ex >= 255 { return (sign << 31) | (255 << 23); }
    if ex <= 0 {
        i64 shift = 926 - e;
        if shift > 63 { return sign << 31; }
        return (sign << 31) | ((((1 << 52) | m) >> shift) & 0x7FFFFF);
    }
    return (sign << 31) | (ex << 23) | (m >> 29);
}
double sm_fget(i64 r, i64 type) {
    if type == 1 { return Math::from_bits(sm_VL[r]); }
    return sm_s_to_d(sm_VL[r] & 4294967295);
}
void sm_fset(i64 r, double v, i64 type) {
    sm_VH[r] = 0;
    if type == 1 { sm_VL[r] = Math::to_bits(v); } else { sm_VL[r] = sm_d_to_s(v); }
}
bool sm_fnan(double a) { return a != a; }

double sm_ftrunc(double d) {
    if sm_fnan(d) { return d; }
    if d >= 4503599627370496.0 || d <= 0.0 - 4503599627370496.0 { return d; }
    double t = (double)((i64)d);
    if t == 0.0 && d < 0.0 { return 0.0 - 0.0; }
    return t;
}
double sm_ffloor(double d) {
    double t = sm_ftrunc(d);
    if t > d { t = t - 1.0; }
    return t;
}
double sm_fceil(double d) {
    double t = sm_ftrunc(d);
    if t < d { t = t + 1.0; }
    return t;
}
double sm_fround_even(double d) {
    double f = sm_ffloor(d);
    double diff = d - f;
    if diff < 0.5 { return f; }
    if diff > 0.5 { return f + 1.0; }
    double half = f / 2.0;
    if sm_ftrunc(half) == half { return f; }
    return f + 1.0;
}
double sm_fround_away(double d) {
    if d >= 0.0 { return sm_ffloor(d + 0.5); }
    return 0.0 - sm_ffloor(0.0 - d + 0.5);
}

i64 sm_f_to_int(double d, i64 sf, bool unsigned_) {      // fcvtz[su]: toward zero, saturating
    if sm_fnan(d) { return 0; }
    if unsigned_ {
        if d <= 0.0 { return 0; }
        if sf == 0 { if d >= 4294967296.0 { return 4294967295; } return (i64)d; }
        if d >= 18446744073709551616.0 { return 0 - 1; }
        if d >= 9223372036854775808.0 { return ((i64)(d - 9223372036854775808.0)) + (1 << 63); }
        return (i64)d;
    }
    if sf == 0 {
        if d >= 2147483648.0 { return 2147483647; }
        if d <= 0.0 - 2147483648.0 { return sm_mask32(0 - 2147483648); }
        return sm_mask32((i64)d);
    }
    if d >= 9223372036854775808.0 { return (1 << 63) - 1; }
    if d <= 0.0 - 9223372036854775808.0 { return 1 << 63; }
    return (i64)d;
}

// the scalar floating-point loads and stores use the same addressing as the integer ones: size and opc say the width
void sm_fp_loadstore(i64 w, i64 addr) {
    i64 size = (w >> 30) & 3;
    i64 opc = (w >> 22) & 3;
    i64 rt = w & 31;
    i64 bytes = 1 << size;
    if opc >= 2 { bytes = 16; }
    bool load = (opc & 1) == 1;
    if load {
        if bytes == 16 { sm_VL[rt] = sm_ld(addr, 8); sm_VH[rt] = sm_ld(addr + 8, 8); }
        else { sm_VL[rt] = sm_ld(addr, bytes); sm_VH[rt] = 0; }
    } else {
        if bytes == 16 { sm_st(addr, 8, sm_VL[rt]); sm_st(addr + 8, 8, sm_VH[rt]); }
        else { sm_st(addr, bytes, sm_VL[rt]); }
    }
}

// fcmp: the flags
void sm_fcompare(double a, double b) {
    if sm_fnan(a) || sm_fnan(b) { sm_fn = 0; sm_fz = 0; sm_fc = 1; sm_fv = 1; }
    else if a == b { sm_fn = 0; sm_fz = 1; sm_fc = 1; sm_fv = 0; }
    else if a < b { sm_fn = 1; sm_fz = 0; sm_fc = 0; sm_fv = 0; }
    else { sm_fn = 0; sm_fz = 0; sm_fc = 1; sm_fv = 0; }
}

void sm_do_fp(i64 w) {
    i64 type = (w >> 22) & 3;                         // 0 single, 1 double
    i64 rn = (w >> 5) & 31;
    i64 rd = w & 31;
    i64 rm = (w >> 16) & 31;
    i64 t1 = type & 1;
    if ((w >> 21) & 1) == 0 && ((w >> 24) & 1) == 0 {
        i64 sfx = (w >> 31) & 1; i64 fopc = (w >> 16) & 7; i64 fbits = 64 - ((w >> 10) & 63);
        double scale = 1.0; for k in 0..fbits { scale = scale * 2.0; }
        if fopc == 2 || fopc == 3 {                                    // scvtf, ucvtf: an integer with fbits fraction bits to a float
            i64 iv = sm_getx(rn, sfx); double d = 0.0;
            if fopc == 2 { if sfx == 0 { iv = sm_sx(iv, 32); } d = (double)iv; }
            else if sfx == 0 || iv >= 0 { d = (double)iv; } else { d = 2.0 * (double)(sm_lsr(iv, 1) | (iv & 1)); }
            sm_fset(rd, d / scale, t1);
            return;
        }
        if fopc == 0 || fopc == 1 {                                    // fcvtzs, fcvtzu: a float to an integer with fbits fraction bits, towards zero, saturating
            double x = sm_fget(rn, t1) * scale; i64 r = 0;
            if x == x {
                if fopc == 0 {
                    if sfx == 1 { if x >= 9.223372036854775807e18 { r = 0x7FFFFFFFFFFFFFFF; } else if x <= -9.223372036854775808e18 { r = 1 << 63; } else { r = (i64)x; } }
                    else { if x >= 2147483647.0 { r = 2147483647; } else if x <= -2147483648.0 { r = 0 - 2147483648; } else { r = (i64)x; } }
                } else if x > 0.0 {
                    if sfx == 1 { if x >= 1.8446744073709552e19 { r = 0 - 1; } else if x >= 9.223372036854775808e18 { r = ((i64)(x - 9.223372036854775808e18)) + (1 << 63); } else { r = (i64)x; } }
                    else { if x >= 4294967295.0 { r = 0xFFFFFFFF; } else { r = (i64)x; } }
                }
            }
            sm_setx(rd, r, sfx);
            return;
        }
        sm_bad(w, "fixed-point conversion");
        return;
    }
    if ((w >> 24) & 1) == 1 {                         // fmadd, fmsub, fnmadd, fnmsub
        i64 ra = (w >> 10) & 31;
        i64 o1 = (w >> 21) & 1;
        i64 o0 = (w >> 15) & 1;
        double n = sm_fget(rn, t1);
        double m = sm_fget(rm, t1);
        double a = sm_fget(ra, t1);
        double r = 0.0;
        if o1 == 0 && o0 == 0 { r = a + n * m; }
        else if o1 == 0 && o0 == 1 { r = a - n * m; }
        else if o1 == 1 && o0 == 0 { r = (0.0 - a) - n * m; }
        else { r = (0.0 - a) + n * m; }
        sm_fset(rd, r, t1);
        return;
    }
    if (w & 0x7C00) == 0x4000 {                       // one source: bits 14:10 = 10000
        i64 opcode = (w >> 15) & 63;
        double v = sm_fget(rn, t1);
        if opcode == 0 { sm_VL[rd] = sm_VL[rn]; sm_VH[rd] = 0; if t1 == 0 { sm_VL[rd] = sm_VL[rn] & 4294967295; } return; }       // fmov
        if opcode == 1 {                                                                                             // fabs
            if t1 == 1 { sm_VL[rd] = sm_VL[rn] & 9223372036854775807; } else { sm_VL[rd] = sm_VL[rn] & 2147483647; }
            sm_VH[rd] = 0;
            return;
        }
        if opcode == 2 {                                                                                             // fneg
            if t1 == 1 { sm_VL[rd] = sm_VL[rn] xor (1 << 63); } else { sm_VL[rd] = (sm_VL[rn] xor (1 << 31)) & 4294967295; }
            sm_VH[rd] = 0;
            return;
        }
        if opcode == 3 { sm_fset(rd, Math::sqrt(v), t1); return; }                                                    // fsqrt
        if opcode == 4 { sm_fset(rd, v, 0); return; }                                                                 // fcvt to single
        if opcode == 5 { sm_fset(rd, v, 1); return; }                                                                 // fcvt to double
        if opcode == 8 { sm_fset(rd, sm_fround_even(v), t1); return; }                                                    // frintn
        if opcode == 9 { sm_fset(rd, sm_fceil(v), t1); return; }                                                          // frintp
        if opcode == 10 { sm_fset(rd, sm_ffloor(v), t1); return; }                                                        // frintm
        if opcode == 11 { sm_fset(rd, sm_ftrunc(v), t1); return; }                                                        // frintz
        if opcode == 12 { sm_fset(rd, sm_fround_away(v), t1); return; }                                                   // frinta
        if opcode == 14 || opcode == 15 { sm_fset(rd, sm_fround_even(v), t1); return; }                                   // frintx, frinti
        sm_bad(w, "floating point, one source");
        return;
    }
    if (w & 0xFC00) == 0x0000 {                       // conversions between integer and floating point: bits 15:10 = 000000
        i64 sf = (w >> 31) & 1;
        i64 rmode = (w >> 19) & 3;
        i64 opcode = (w >> 16) & 7;
        if opcode == 2 || opcode == 3 {               // scvtf, ucvtf
            i64 x = sm_getx(rn, sf);
            double d = 0.0;
            if opcode == 2 { if sf == 0 { d = (double)sm_sx(x, 32); } else { d = (double)x; } }
            else {
                if sf == 0 { d = (double)x; }
                else if x >= 0 { d = (double)x; }
                else { d = (double)((x >> 1) & 9223372036854775807 | (x & 1)) * 2.0; }
            }
            sm_fset(rd, d, t1);
            return;
        }
        if opcode == 6 || opcode == 7 {               // fmov between the general registers and the floating-point ones
            if rmode == 1 {                           // the high half of a 128-bit register
                if opcode == 6 { sm_setx(rd, sm_VH[rn], 1); } else { sm_VH[rd] = sm_getx(rn, 1); }
                return;
            }
            if opcode == 6 { if sf == 1 { sm_setx(rd, sm_VL[rn], 1); } else { sm_setx(rd, sm_VL[rn] & 4294967295, 0); } }
            else { sm_VL[rd] = sm_getx(rn, sf); sm_VH[rd] = 0; if sf == 0 { sm_VL[rd] = sm_VL[rd] & 4294967295; } }
            return;
        }
        if opcode == 0 || opcode == 1 || opcode == 4 {                     // fcvt[nmpza][su]
            double d = sm_fget(rn, t1);
            if rmode == 0 && opcode != 4 { d = sm_fround_even(d); }
            else if rmode == 1 { d = sm_fceil(d); }
            else if rmode == 2 { d = sm_ffloor(d); }
            else if opcode == 4 { d = sm_fround_away(d); }
            sm_setx(rd, sm_f_to_int(d, sf, opcode == 1), sf);
            return;
        }
        sm_bad(w, "floating point conversion");
        return;
    }
    if (w & 0xFC00) == 0x2000 {                       // fcmp, fcmpe (bits 13:10 = 1000)
        double a = sm_fget(rn, t1);
        double b = 0.0;
        if ((w >> 3) & 1) == 0 { b = sm_fget(rm, t1); }
        sm_fcompare(a, b);
        return;
    }
    if (w & 0xE00) == 0x200 && (w & 0x100) == 0 && false { return; }
    if (w & 0x1C00) == 0x1000 {                       // fmov immediate (bits 12:10 = 100): the 8 bits are in 20:13
        i64 imm8 = (w >> 13) & 255;
        i64 a = (imm8 >> 7) & 1;
        i64 b = (imm8 >> 6) & 1;
        if t1 == 1 {
            i64 rep8 = 0;
            if b == 1 { rep8 = 255 << 2; }
            i64 e = ((1 - b) << 10) | rep8 | ((imm8 >> 4) & 3);
            sm_VL[rd] = (a << 63) | (e << 52) | ((imm8 & 15) << 48);
        } else {
            i64 rep5 = 0;
            if b == 1 { rep5 = 31 << 2; }
            i64 e = ((1 - b) << 7) | rep5 | ((imm8 >> 4) & 3);
            sm_VL[rd] = (a << 31) | (e << 23) | ((imm8 & 15) << 19);
        }
        sm_VH[rd] = 0;
        return;
    }
    if (w & 0xC00) == 0x800 {                         // two sources (bits 11:10 = 10)
        i64 opcode = (w >> 12) & 15;
        double a = sm_fget(rn, t1);
        double b = sm_fget(rm, t1);
        double r = 0.0;
        if opcode == 0 { r = a * b; }
        else if opcode == 1 { r = a / b; }
        else if opcode == 2 { r = a + b; }
        else if opcode == 3 { r = a - b; }
        else if opcode == 4 || opcode == 6 { if sm_fnan(a) { r = b; } else if sm_fnan(b) { r = a; } else if a > b { r = a; } else { r = b; } }
        else if opcode == 5 || opcode == 7 { if sm_fnan(a) { r = b; } else if sm_fnan(b) { r = a; } else if a < b { r = a; } else { r = b; } }
        else if opcode == 8 { r = 0.0 - (a * b); }
        sm_fset(rd, r, t1);
        return;
    }
    if (w & 0xC00) == 0xC00 {                         // fcsel
        i64 cond = (w >> 12) & 15;
        i64 src = rm;
        if sm_cond_ok(cond) { src = rn; }
        sm_VL[rd] = sm_VL[src];
        sm_VH[rd] = 0;
        return;
    }
    if (w & 0xC00) == 0x400 {                         // fccmp, fccmpe
        i64 cond = (w >> 12) & 15;
        if sm_cond_ok(cond) { sm_fcompare(sm_fget(rn, t1), sm_fget(rm, t1)); }
        else {
            i64 nzcv = w & 15;
            sm_fn = (nzcv >> 3) & 1; sm_fz = (nzcv >> 2) & 1; sm_fc = (nzcv >> 1) & 1; sm_fv = nzcv & 1;
        }
        return;
    }
    sm_bad(w, "floating point");
}

// ---------------------------------------------------------------- system mode: exceptions and system registers
i64 sm_sr_key(i64 op0, i64 op1, i64 crn, i64 crm, i64 op2) { return (op0 << 14) | (op1 << 11) | (crn << 7) | (crm << 3) | op2; }

i64 sm_pstate_now() { return (sm_el << 2) | 1 | (sm_fn << 31) | (sm_fz << 30) | (sm_fc << 29) | (sm_fv << 28) | (sm_daif & 0x3C0); }

// an exception to EL1: kind 0 = synchronous. The vector: 0x200 from EL1 (with SP_EL1), 0x400 from EL0 (AArch64).
void sm_take_exception(i64 kind, i64 ec, i64 iss, i64 ret_pc, i64 fault_addr) {
    sm_esr = (ec << 26) | (1 << 25) | (iss & 0x1FFFFFF);
    sm_far = fault_addr;
    sm_spsr = sm_pstate_now();
    sm_elr = ret_pc;
    i64 offset = 0x200;
    if sm_el == 0 { offset = 0x400; sm_sp_el0 = sm_sp; sm_sp = sm_sp_el1; }
    sm_el = 1;
    sm_daif = 0x3C0;                               // an exception masks the others until the handler lets them in
    sm_next_pc = sm_vbar + offset + kind * 0x80;
}

// the timer: when the compare value has come and the I bit is clear, an interrupt (kind 1: vector +0x80) is taken before the next instruction
bool sm_timer_met() { return (sm_timer_ctl & 1) == 1 && sm_icount >= sm_timer_cmp; }                 // the state bit (ISTATUS): the time has come, also when the interrupt is masked
bool sm_timer_due() { return (sm_timer_ctl & 3) == 1 && sm_icount >= sm_timer_cmp; }                  // the interrupt: enabled, not masked, and the time has come

bool sm_check_irq() {
    if (sm_daif & 0x80) != 0 { return false; }
    if (sm_gicd_ctlr & 1) == 1 { if sm_gic_best() != 27 { return false; } }       // the distributor is on: the interrupt goes through it
    else if !sm_timer_due() { return false; }
    sm_take_exception(1, 0, 0, sm_pc, 0);             // the return address is the instruction that did not run
    return true;
}

void sm_do_eret() {
    i64 target = (sm_spsr >> 2) & 3;
    sm_fn = (sm_spsr >> 31) & 1; sm_fz = (sm_spsr >> 30) & 1; sm_fc = (sm_spsr >> 29) & 1; sm_fv = (sm_spsr >> 28) & 1;
    sm_daif = sm_spsr & 0x3C0;
    if target == 0 && sm_el == 1 { sm_sp_el1 = sm_sp; sm_sp = sm_sp_el0; }
    if target == 1 && sm_el == 0 { return; }       // eret at EL0 does nothing here
    sm_el = target;
    sm_next_pc = sm_elr;
}

i64 sm_sysreg_read(i64 key) {
    if key == sm_sr_key(3, 0, 12, 0, 0) { return sm_vbar; }
    if key == sm_sr_key(3, 0, 4, 0, 1) { return sm_elr; }
    if key == sm_sr_key(3, 0, 4, 0, 0) { return sm_spsr; }
    if key == sm_sr_key(3, 0, 5, 2, 0) { return sm_esr; }
    if key == sm_sr_key(3, 0, 6, 0, 0) { return sm_far; }
    if key == sm_sr_key(3, 0, 4, 1, 0) { if sm_el == 1 { return sm_sp_el0; } return sm_sp; }
    if key == sm_sr_key(3, 0, 4, 2, 2) { return sm_el << 2; }                       // CurrentEL
    if key == sm_sr_key(3, 3, 4, 2, 1) { return sm_daif; }
    if key == sm_sr_key(3, 0, 1, 0, 0) { return sm_sctlr; }
    if key == sm_sr_key(3, 0, 2, 0, 0) { return sm_ttbr0; }
    if key == sm_sr_key(3, 0, 2, 0, 1) { return sm_ttbr1; }
    if key == sm_sr_key(3, 0, 2, 0, 2) { return sm_tcr; }
    if key == sm_sr_key(3, 0, 10, 2, 0) { return sm_mair; }
    if key == sm_sr_key(3, 3, 13, 0, 2) { return sm_tpidr; }                         // TPIDR_EL0
    if key == sm_sr_key(3, 0, 13, 0, 4) { return sm_tpidr_el1; }
    if key == sm_sr_key(3, 3, 14, 0, 2) { return sm_icount; }                        // CNTVCT_EL0: a counter, the number of instructions
    if key == sm_sr_key(3, 3, 14, 0, 0) { return 1000000; }                       // CNTFRQ_EL0
    if key == sm_sr_key(3, 3, 14, 3, 1) { i64 c = sm_timer_ctl & 3; if sm_timer_met() { c = c | 4; } return c; }     // CNTV_CTL_EL0 (bit 2: the timer has come)
    if key == sm_sr_key(3, 3, 14, 3, 0) { return sm_timer_cmp - sm_icount; }            // CNTV_TVAL_EL0
    if key == sm_sr_key(3, 3, 14, 3, 2) { return sm_timer_cmp; }                     // CNTV_CVAL_EL0
    if key == sm_sr_key(3, 0, 0, 0, 5) { return 0; }                              // MPIDR_EL1: the first CPU
    return 0;
}

void sm_sysreg_write(i64 key, i64 v) {
    if key == sm_sr_key(3, 0, 12, 0, 0) { sm_vbar = v; }
    else if key == sm_sr_key(3, 0, 4, 0, 1) { sm_elr = v; }
    else if key == sm_sr_key(3, 0, 4, 0, 0) { sm_spsr = v; }
    else if key == sm_sr_key(3, 0, 5, 2, 0) { sm_esr = v; }
    else if key == sm_sr_key(3, 0, 6, 0, 0) { sm_far = v; }
    else if key == sm_sr_key(3, 0, 4, 1, 0) { if sm_el == 1 { sm_sp_el0 = v; } else { sm_sp = v; } }
    else if key == sm_sr_key(3, 3, 4, 2, 1) { sm_daif = v & 0x3C0; }
    else if key == sm_sr_key(3, 3, 14, 3, 1) { sm_timer_ctl = v & 3; }
    else if key == sm_sr_key(3, 3, 14, 3, 0) { sm_timer_cmp = sm_icount + sm_sx(v, 32); }
    else if key == sm_sr_key(3, 3, 14, 3, 2) { sm_timer_cmp = v; }
    else if key == sm_sr_key(3, 0, 1, 0, 0) { sm_sctlr = v; sm_tlb_flush(); }
    else if key == sm_sr_key(3, 0, 2, 0, 0) { sm_ttbr0 = v; sm_tlb_flush(); }
    else if key == sm_sr_key(3, 0, 2, 0, 1) { sm_ttbr1 = v; sm_tlb_flush(); }
    else if key == sm_sr_key(3, 0, 2, 0, 2) { sm_tcr = v; }
    else if key == sm_sr_key(3, 0, 10, 2, 0) { sm_mair = v; }
    else if key == sm_sr_key(3, 3, 13, 0, 2) { sm_tpidr = v; }
    else if key == sm_sr_key(3, 0, 13, 0, 4) { sm_tpidr_el1 = v; }
}

// ---------------------------------------------------------------- the MMU: 4 KB pages, 48-bit addresses, 4 levels (blocks of 1 GB and 2 MB), AP / UXN / PXN, the access flag
bool sm_mmu_on() { return sm_sysmode && (sm_sctlr & 1) != 0; }
void sm_tlb_flush() { for i in 0..192 { sm_tlb[i] = 0; } }

// the exception of a failed translation. kind: 0 read, 1 write, 2 fetch. code: the fault status (4 + level translation, 8 + level access flag, 12 + level permission)
i64 sm_mmu_fault(i64 va, i64 kind, i64 code) {
    i64 ec = 0x25;
    if kind == 2 { ec = 0x21; if sm_el == 0 { ec = 0x20; } }
    else if sm_el == 0 { ec = 0x24; }
    i64 iss = code;
    if kind == 1 { iss = iss | 64; }
    sm_take_exception(0, ec, iss, sm_pc, va);
    sm_aborted = true;
    return 0 - 1;
}

i64 sm_phys64(i64 pa) {
    i64 h = sm_host_of(pa, 8);
    if h == 0 { return 0; }
    i64^ p = (i64^)h;
    return p[0];
}

// the physical address of va for an access of this kind, or -1 after the exception was raised
i64 sm_xlate(i64 va, i64 kind) {
    i64 page = va & ~4095;
    i64 slot = (va >> 12) & 63;
    i64 pa_page = 0;
    i64 at = 0;
    if sm_tlb[slot * 3] == (page | 1) {
        pa_page = sm_tlb[slot * 3 + 1];
        at = sm_tlb[slot * 3 + 2];
    } else {
        i64 top = va >> 48;
        if top != 0 && top != 0 - 1 { return sm_mmu_fault(va, kind, 4); }
        i64 base = sm_ttbr0;
        if top != 0 { base = sm_ttbr1; }
        base = base & 0xFFFFFFFFF000;
        i64 level = 0;
        i64 leaf = 0;
        while level < 4 {
            i64 idx = (va >> (39 - 9 * level)) & 511;
            i64 desc = sm_phys64(base + idx * 8);
            if (desc & 1) == 0 { return sm_mmu_fault(va, kind, 4 + level); }
            if level < 3 && (desc & 3) == 3 { base = desc & 0xFFFFFFFFF000; level += 1; continue; }
            if level == 3 && (desc & 3) != 3 { return sm_mmu_fault(va, kind, 4 + level); }
            if level == 0 || (level < 3 && (desc & 3) != 1) { return sm_mmu_fault(va, kind, 4 + level); }
            leaf = desc;
            break;
        }
        if (leaf & 1024) == 0 { return sm_mmu_fault(va, kind, 8 + level); }          // the access flag
        i64 bsize = 4096;
        if level == 1 { bsize = 1073741824; } else if level == 2 { bsize = 2097152; }
        i64 full = (leaf & 0xFFFFFFFFF000 & ~(bsize - 1)) | (va & (bsize - 1));
        pa_page = full & ~4095;
        at = ((leaf >> 6) & 3) | (((leaf >> 53) & 1) << 2) | (((leaf >> 54) & 1) << 3) | (level << 4);
        sm_tlb[slot * 3] = page | 1;
        sm_tlb[slot * 3 + 1] = pa_page;
        sm_tlb[slot * 3 + 2] = at;
    }
    i64 ap = at & 3;
    i64 lvl = (at >> 4) & 3;
    bool sm_bad = false;
    if kind == 2 {
        if sm_el == 0 { sm_bad = ((at >> 3) & 1) == 1 || ap == 0 || ap == 2; } else { sm_bad = ((at >> 2) & 1) == 1; }
    } else if sm_el == 0 {
        sm_bad = ap == 0 || ap == 2 || (kind == 1 && ap == 3);
    } else {
        sm_bad = kind == 1 && (ap == 2 || ap == 3);
    }
    if sm_bad { return sm_mmu_fault(va, kind, 12 + lvl); }
    return pa_page | (va & 4095);
}

// ---------------------------------------------------------------- the system calls (Linux ARM64)
void sm_syscall_guest() {
    i64 nr = sm_X[8];
    if sm_trace_calls { cerr << "[call " << nr << "]\n"; }
    i64 a0 = sm_X[0];
    i64 a1 = sm_X[1];
    i64 a2 = sm_X[2];
    i64 a3 = sm_X[3];
    i64 ret = 0 - 38;                                   // ENOSYS
    if nr == 93 || nr == 94 { sm_done = 1; sm_exit_code = a0 & 255; return; }
    if nr == 64 || nr == 63 {                           // write, read: the buffer is guest memory
        i64 len1 = a2;
        if len1 < 1 { len1 = 1; }
        i64 h = sm_host_of(a1, len1);
        if h == 0 && a2 > 0 { ret = 0 - 14; } else { ret = Sys::call(nr, a0, h, a2, 0, 0, 0); }
    } else if nr == 56 {                                // openat(dirfd, path, flags, mode)
        i64 h = sm_host_of(a1, 1);
        if h == 0 { ret = 0 - 14; } else { ret = Sys::call(56, a0, h, a2, a3, 0, 0); }
    } else if nr == 57 { ret = Sys::call(57, a0, 0, 0, 0, 0, 0); }
    else if nr == 62 { ret = Sys::call(62, a0, a1, a2, 0, 0, 0); }
    else if nr == 80 { ret = Sys::call(80, a0, sm_host_of(a1, 128), 0, 0, 0, 0); }                     // fstat
    else if nr == 79 { ret = Sys::call(79, a0, sm_host_of(a1, 1), sm_host_of(a2, 128), a3, 0, 0); }      // newfstatat
    else if nr == 29 { ret = Sys::call(29, a0, a1, sm_host_of(a2, 64), 0, 0, 0); }                    // ioctl with a structure
    else if nr == 113 { ret = Sys::call(113, a0, sm_host_of(a1, 16), 0, 0, 0, 0); }                   // clock_gettime
    else if nr == 169 { ret = Sys::call(169, sm_host_of(a0, 16), 0, 0, 0, 0, 0); }                    // gettimeofday
    else if nr == 160 { ret = Sys::call(160, sm_host_of(a0, 390), 0, 0, 0, 0, 0); }                   // uname
    else if nr == 101 { ret = Sys::call(101, sm_host_of(a0, 16), 0, 0, 0, 0, 0); }                    // nanosleep
    else if nr == 17 { ret = Sys::call(17, sm_host_of(a0, a1), a1, 0, 0, 0, 0); }                     // getcwd
    else if nr == 214 {                                 // brk
        if a0 >= sm_brk_base && a0 <= sm_brk_end { sm_brk_now = a0; }
        ret = sm_brk_now;
    } else if nr == 222 {                               // mmap(addr, length, prot, flags, fd, offset): anonymous memory only
        i64 len = (a1 + 4095) & ~4095;
        i64 at = sm_next_map;
        sm_next_map = sm_next_map + len + 4096;
        sm_add_region(at, len);
        ret = at;
    } else if nr == 34 || nr == 35 || nr == 48 {          // mkdirat, unlinkat, faccessat(dirfd, path, ...)
        i64 h = sm_host_of(a1, 1);
        if h == 0 { ret = 0 - 14; } else { ret = Sys::call(nr, a0, h, a2, 0, 0, 0); }
    } else if nr == 38 {                                 // renameat(dirfd, from, dirfd, to)
        i64 h = sm_host_of(a1, 1);
        i64 h2 = sm_host_of(a3, 1);
        if h == 0 || h2 == 0 { ret = 0 - 14; } else { ret = Sys::call(38, a0, h, a2, h2, 0, 0); }
    } else if nr == 123 {                                // sched_getaffinity: one core
        i64 h = sm_host_of(a2, 8);
        if h == 0 { ret = 0 - 14; } else { i64^ m = (i64^)h; m[0] = 1; ret = 8; }
    } else if nr == 198 { ret = Sys::call(198, a0, a1, a2, 0, 0, 0); }                                 // socket
    else if nr == 200 || nr == 203 { ret = Sys::call(nr, a0, sm_host_of(a1, a2), a2, 0, 0, 0); }       // bind, connect
    else if nr == 204 || nr == 205 { ret = Sys::call(nr, a0, sm_host_of(a1, 16), sm_host_of(a2, 4), 0, 0, 0); }   // getsockname, getpeername
    else if nr == 201 || nr == 210 { ret = Sys::call(nr, a0, a1, 0, 0, 0, 0); }                        // listen, shutdown
    else if nr == 202 || nr == 242 {                                                                    // accept, accept4
        i64 h1 = 0; i64 h2 = 0;
        if a1 != 0 { h1 = sm_host_of(a1, 16); h2 = sm_host_of(a2, 4); }
        ret = Sys::call(nr, a0, h1, h2, a3, 0, 0);
    } else if nr == 208 { ret = Sys::call(208, a0, a1, a2, sm_host_of(a3, sm_X[4]), sm_X[4], 0); }      // setsockopt
    else if nr == 206 { i64 h5 = 0; if sm_X[4] != 0 { h5 = sm_host_of(sm_X[4], sm_X[5]); } ret = Sys::call(206, a0, sm_host_of(a1, a2), a2, a3, h5, sm_X[5]); }   // sendto
    else if nr == 207 { i64 h5 = 0; i64 h6 = 0; if sm_X[4] != 0 { h5 = sm_host_of(sm_X[4], 16); h6 = sm_host_of(sm_X[5], 4); } ret = Sys::call(207, a0, sm_host_of(a1, a2), a2, a3, h5, h6); }   // recvfrom
    else if nr == 199 { ret = 0 - 38; }
    else if nr == 59 { ret = Sys::call(59, sm_host_of(a0, 8), a1, 0, 0, 0, 0); }                       // pipe2
    else if nr == 215 || nr == 226 || nr == 134 || nr == 135 || nr == 132 || nr == 98 || nr == 233 { ret = 0; }
    else if nr == 172 || nr == 178 { ret = Sys::call(172, 0, 0, 0, 0, 0, 0); }
    else if nr == 174 || nr == 175 || nr == 176 || nr == 177 { ret = 0; }
    else {
        cerr << "simu: system call " << nr << " is not supported yet (pc=0x" << sm_hex(sm_pc) << ")\n";
    }
    sm_X[0] = ret;
}

// ---------------------------------------------------------------- one instruction
void sm_bad(i64 w, String what) {
    if !sm_s86_broke { cerr << "simu: the instruction 0x" << sm_hex(w) << " at pc=0x" << sm_hex(sm_pc) << " is not simulated yet (" << what << ")\n"; }
    if !sm_s86_stay { Sys::exit(132); }
    sm_s86_broke = true;
    sm_done = 1;
    sm_exit_code = 132;
}

void sm_do_pcrel(i64 w) {
    i64 rd = w & 31;
    i64 immlo = (w >> 29) & 3;
    i64 immhi = (w >> 5) & 0x7FFFF;
    i64 imm = sm_sx((immhi << 2) | immlo, 21);
    if ((w >> 31) & 1) == 0 { sm_setx(rd, sm_pc + imm, 1); }
    else { sm_setx(rd, (sm_pc & ~4095) + (imm << 12), 1); }
}

void sm_do_addsub_imm(i64 w) {
    i64 sf = (w >> 31) & 1;
    i64 sub = (w >> 30) & 1;
    i64 s = (w >> 29) & 1;
    i64 imm = (w >> 10) & 4095;
    if ((w >> 22) & 1) == 1 { imm = imm << 12; }
    i64 rn = (w >> 5) & 31;
    i64 rd = w & 31;
    i64 a = sm_getsp(rn, sf);
    i64 b = imm;
    i64 carry_in = 0;
    if sub == 1 { b = ~imm; carry_in = 1; if sf == 0 { b = sm_mask32(b); } }
    i64 r = sm_addc(a, b, carry_in, sf, s == 1);
    if s == 1 { sm_setx(rd, r, sf); } else { sm_setsp(rd, r, sf); }
}

void sm_do_logic_imm(i64 w) {
    i64 sf = (w >> 31) & 1;
    i64 opc = (w >> 29) & 3;
    i64 n = (w >> 22) & 1;
    i64 immr = (w >> 16) & 63;
    i64 imms = (w >> 10) & 63;
    i64 rn = (w >> 5) & 31;
    i64 rd = w & 31;
    i64 ds = 32;
    if sf == 1 { ds = 64; }
    sm_bit_masks(n, imms, immr, ds);
    i64 a = sm_getx(rn, sf);
    i64 r = 0;
    if opc == 0 || opc == 3 { r = a & sm_g_wmask; }
    else if opc == 1 { r = a | sm_g_wmask; }
    else { r = a xor sm_g_wmask; }
    if opc == 3 {
        sm_fn = (r >> (ds - 1)) & 1;
        sm_fz = 0; if r == 0 { sm_fz = 1; }
        sm_fc = 0;
        sm_fv = 0;
        sm_setx(rd, r, sf);
    } else { sm_setsp(rd, r, sf); }
}

void sm_do_movewide(i64 w) {
    i64 sf = (w >> 31) & 1;
    i64 opc = (w >> 29) & 3;
    i64 hw = (w >> 21) & 3;
    i64 imm = (w >> 5) & 65535;
    i64 rd = w & 31;
    i64 sh = hw * 16;
    if opc == 0 { sm_setx(rd, ~(imm << sh), sf); }
    else if opc == 2 { sm_setx(rd, imm << sh, sf); }
    else if opc == 3 {
        i64 old = sm_getx(rd, sf);
        sm_setx(rd, (old & ~(65535 << sh)) | (imm << sh), sf);
    } else { sm_bad(w, "move wide"); }
}

void sm_do_bitfield(i64 w) {
    i64 sf = (w >> 31) & 1;
    i64 opc = (w >> 29) & 3;
    i64 n = (w >> 22) & 1;
    i64 immr = (w >> 16) & 63;
    i64 imms = (w >> 10) & 63;
    i64 rn = (w >> 5) & 31;
    i64 rd = w & 31;
    i64 ds = 32;
    if sf == 1 { ds = 64; }
    sm_bit_masks(n, imms, immr, ds);
    i64 src = sm_getx(rn, sf);
    i64 bot = sm_ror(src, immr, ds) & sm_g_wmask;
    i64 dst = sm_getx(rd, sf);
    i64 r = 0;
    if opc == 0 {                                       // sbfm
        i64 signbit = (src >> imms) & 1;
        i64 top = 0;
        if signbit == 1 { if ds == 64 { top = 0 - 1; } else { top = 4294967295; } }
        r = (top & ~sm_g_tmask) | (bot & sm_g_tmask);
    } else if opc == 2 {                                // ubfm
        r = bot & sm_g_tmask;
    } else {                                            // bfm
        i64 merged = (dst & ~sm_g_wmask) | (bot & sm_g_wmask);
        r = (dst & ~sm_g_tmask) | (merged & sm_g_tmask);
    }
    sm_setx(rd, r, sf);
}

void sm_do_extract(i64 w) {
    i64 sf = (w >> 31) & 1;
    i64 rm = (w >> 16) & 31;
    i64 lsb = (w >> 10) & 63;
    i64 rn = (w >> 5) & 31;
    i64 rd = w & 31;
    i64 hi = sm_getx(rn, sf);
    i64 lo = sm_getx(rm, sf);
    i64 r = 0;
    if sf == 1 {
        if lsb == 0 { r = lo; } else { r = sm_lsr(lo, lsb) | (hi << (64 - lsb)); }
    } else {
        i64 both = (hi << 32) | lo;
        r = sm_mask32(sm_lsr(both, lsb));
    }
    sm_setx(rd, r, sf);
}

void sm_do_branch_misc(i64 w) {
    if (w & 0x7C000000) == 0x14000000 {                 // b, bl
        i64 imm = sm_sx(w & 0x3FFFFFF, 26) * 4;
        if ((w >> 31) & 1) == 1 { sm_X[30] = sm_pc + 4; }
        sm_next_pc = sm_pc + imm;
        return;
    }
    if (w & 0xFF000010) == 0x54000000 {                 // b.cond
        if sm_cond_ok(w & 15) { sm_next_pc = sm_pc + sm_sx((w >> 5) & 0x7FFFF, 19) * 4; }
        return;
    }
    if (w & 0x7E000000) == 0x34000000 {                 // cbz, cbnz
        i64 sf = (w >> 31) & 1;
        i64 v = sm_getx(w & 31, sf);
        bool zero = v == 0;
        if ((w >> 24) & 1) == 1 { zero = !zero; }
        if zero { sm_next_pc = sm_pc + sm_sx((w >> 5) & 0x7FFFF, 19) * 4; }
        return;
    }
    if (w & 0x7E000000) == 0x36000000 {                 // tbz, tbnz
        i64 bit = (((w >> 31) & 1) << 5) | ((w >> 19) & 31);
        i64 v = 0;
        if (w & 31) != 31 { v = sm_X[w & 31]; }
        bool set = ((v >> bit) & 1) == 0;                    // tbz: the branch is taken when the bit is zero; tbnz (bit 24): when it is one
        if ((w >> 24) & 1) == 1 { set = !set; }
        if set { sm_next_pc = sm_pc + sm_sx((w >> 5) & 0x3FFF, 14) * 4; }
        return;
    }
    if (w & 0xFFFFFC1F) == 0xD61F0000 {                 // br
        sm_next_pc = sm_X[(w >> 5) & 31];
        return;
    }
    if (w & 0xFFFFFC1F) == 0xD63F0000 {                 // blr
        i64 target = sm_X[(w >> 5) & 31];
        sm_X[30] = sm_pc + 4;
        sm_next_pc = target;
        return;
    }
    if (w & 0xFFFFFC1F) == 0xD65F0000 {                 // ret
        sm_next_pc = sm_X[(w >> 5) & 31];
        return;
    }
    if (w & 0xFFE0001F) == 0xD4000001 {                 // svc
        if sm_sysmode { sm_take_exception(0, 0x15, (w >> 5) & 0xFFFF, sm_pc + 4, 0); return; }
        sm_syscall_guest();
        return;
    }
    if w == 0xD69F03E0 && sm_sysmode { sm_do_eret(); return; }                    // eret
    if (w & 0xFFE0001F) == 0xD4400000 && sm_sysmode { sm_done = 1; sm_exit_code = (w >> 5) & 255; return; }    // hlt #n: the machine stops (exit code n)
    if (w & 0xFFFFF0DF) == 0xD50340DF && sm_sysmode {      // msr daifset, #n / msr daifclr, #n
        i64 bits = ((w >> 8) & 15) << 6;
        if (w & 0x20) != 0 { sm_daif = sm_daif & ~bits; } else { sm_daif = sm_daif | bits; }
        return;
    }
    if w == 0xD503207F && sm_sysmode {                     // wfi: the clock jumps to the timer when it is on (nothing else can wake the machine yet)
        if (sm_timer_ctl & 3) == 1 && sm_icount < sm_timer_cmp { sm_icount = sm_timer_cmp; }
        return;
    }
    if (w & 0xFFF80000) == 0xD5080000 && sm_sysmode { sm_tlb_flush(); return; }         // tlbi, ic, dc (sys instructions): the TLB is emptied
    if (w & 0xFFFFF01F) == 0xD503201F { return; }       // nop and the other hints
    if (w & 0xFFFFF000) == 0xD5033000 { return; }       // dmb, dsb, isb, clrex
    if (w & 0xFFF00000) == 0xD5100000 && sm_sysmode { sm_sysreg_write((w >> 5) & 0xFFFF, sm_getx(w & 31, 1)); return; }
    if (w & 0xFFF00000) == 0xD5300000 && sm_sysmode { sm_setx(w & 31, sm_sysreg_read((w >> 5) & 0xFFFF), 1); return; }
    if (w & 0xFFF00000) == 0xD5100000 {                 // msr (a user program): nzcv, fpcr, fpsr, tpidr_el0; the others are ignored
        i64 key = (w >> 5) & 0xFFFF; i64 v = sm_getx(w & 31, 1);
        if key == 0xDA10 { sm_fn = (v >> 31) & 1; sm_fz = (v >> 30) & 1; sm_fc = (v >> 29) & 1; sm_fv = (v >> 28) & 1; }
        else if key == 0xDA20 { sm_fpcr = v & 0xFFFFFFFF; } else if key == 0xDA21 { sm_fpsr = v & 0xFFFFFFFF; } else if key == 0xDE82 { sm_tpidr = v; }
        return;
    }
    if (w & 0xFFF00000) == 0xD5300000 {                 // mrs (a user program)
        i64 key = (w >> 5) & 0xFFFF; i64 v = 0;
        if key == 0xDA10 { v = (sm_fn << 31) | (sm_fz << 30) | (sm_fc << 29) | (sm_fv << 28); }
        else if key == 0xDA20 { v = sm_fpcr; } else if key == 0xDA21 { v = sm_fpsr; }
        else if key == 0xDE82 || key == 0xDE83 { v = sm_tpidr; }                            // tpidr_el0 (and tpidrro_el0: the same value)
        else if key == 0xDF02 { v = sm_icount; }                                           // cntvct_el0: one tick for each instruction
        else if key == 0xDF00 { v = 1000000000; }                                          // cntfrq_el0: 1 GHz, so the counter reads as nanoseconds
        else if key == 0xD807 { v = 0x10; }                                                // dczid_el0: dc zva is not allowed (bit 4)
        else if key == 0xD801 { v = 0x84448004; }                                          // ctr_el0: 64 byte lines, the usual value
        else if key == 0xC030 { v = 0x211120; }                                            // id_aa64isar0_el1: AES + PMULL, SHA1, SHA2, CRC32, atomics (LSE): what the core has
        else if key == 0xC020 { v = 0x11; }                                                // id_aa64pfr0_el1: EL0 and EL1 in AArch64, AdvSIMD and FP present
        sm_setx(w & 31, v, 1);
        return;
    }
    sm_bad(w, "branch or system");
}

// ---------------------------------------------------------------- LSE atomics (one thread: each is a read, an operation and a write): ldadd, ldclr, ldeor, ldset, ldsmax, ldsmin, ldumax, ldumin, swp (and the st* forms with Rt = 31), cas, casp, ldapr, ldapur, stlur
bool sm_do_atomic(i64 w) {
    i64 size = (w >> 30) & 3; i64 bytes = 1 << size; i64 rn = (w >> 5) & 31; i64 rt = w & 31; i64 rs = (w >> 16) & 31;
    i64 bits = 8 * bytes; i64 sfx = 0; if size == 3 { sfx = 1; }
    if (w & 0x3F200C00) == 0x38200000 {                                       // ldadd .. swp, ldapr
        i64 o3 = (w >> 15) & 1; i64 opc = (w >> 12) & 7;
        i64 addr = sm_getsp(rn, 1);
        if o3 == 1 && opc == 4 { sm_setx(rt, sm_ld(addr, bytes), sfx); return true; }                      // ldapr (Rs = 31, A = 1)
        if o3 == 1 && opc != 0 { return false; }
        i64 old = sm_ld(addr, bytes); i64 v = sm_getx(rs, 1) & sm_ones(bits); i64 nw = 0;
        i64 so = sm_sx(old, bits); i64 sv = sm_sx(v, bits);
        if o3 == 1 { nw = v; }
        else if opc == 0 { nw = old + v; } else if opc == 1 { nw = old & (~v); } else if opc == 2 { nw = old xor v; } else if opc == 3 { nw = old | v; }
        else if opc == 4 { nw = old; if sv > so { nw = v; } } else if opc == 5 { nw = old; if sv < so { nw = v; } }
        else if opc == 6 { nw = old; if sm_ult(old, v) { nw = v; } } else { nw = old; if sm_ult(v, old) { nw = v; } }
        sm_st(addr, bytes, nw & sm_ones(bits));
        if rt != 31 { sm_setx(rt, old, sfx); }
        return true;
    }
    if (w & 0x3FA07C00) == 0x08A07C00 {                                       // cas, casa, casl, casal (and the b / h forms by the size)
        i64 addr = sm_getsp(rn, 1); i64 old = sm_ld(addr, bytes);
        i64 cmp = sm_getx(rs, 1) & sm_ones(bits);
        if old == cmp { sm_st(addr, bytes, sm_getx(rt, 1) & sm_ones(bits)); }
        sm_setx(rs, old, sfx);
        return true;
    }
    if (w & 0xBFA07C00) == 0x08207C00 {                                       // casp: a pair of 32 or 64 bit registers
        i64 sz = (w >> 30) & 1; i64 eb = 4; if sz == 1 { eb = 8; } i64 eb8 = eb * 8;
        i64 addr = sm_getsp(rn, 1);
        i64 o0 = sm_ld(addr, eb); i64 o1 = sm_ld(addr + eb, eb);
        i64 c0 = sm_getx(rs, 1) & sm_ones(eb8); i64 c1 = sm_getx((rs + 1) & 31, 1) & sm_ones(eb8);
        if o0 == c0 && o1 == c1 { sm_st(addr, eb, sm_getx(rt, 1) & sm_ones(eb8)); sm_st(addr + eb, eb, sm_getx((rt + 1) & 31, 1) & sm_ones(eb8)); }
        sm_setx(rs, o0, sz); sm_setx((rs + 1) & 31, o1, sz);
        return true;
    }
    if (w & 0x3F200C00) == 0x19000000 {                                       // stlur, ldapur, ldapursb/sh/sw
        i64 opc = (w >> 22) & 3; i64 imm = sm_sx((w >> 12) & 511, 9);
        i64 addr = sm_getsp(rn, 1) + imm;
        if opc == 0 { sm_st(addr, bytes, sm_getx(rt, 1) & sm_ones(bits)); return true; }
        i64 v = sm_ld(addr, bytes);
        if opc == 1 { sm_setx(rt, v, sfx); return true; }
        v = sm_sx(v, bits);
        if opc == 2 { sm_setx(rt, v, 1); } else { sm_setx(rt, v, 0); }
        return true;
    }
    return false;
}

void sm_do_loadstore(i64 w) {
    i64 vbit = (w >> 26) & 1;
    if sm_do_atomic(w) { return; }
    if (w & 0xBF800000) == 0x0C000000 || (w & 0xBF800000) == 0x0C800000 || (w & 0xBF800000) == 0x0D000000 || (w & 0xBF800000) == 0x0D800000 { sm_do_vstruct(w); return; }
    // exclusive and acquire / release (ldxr, stxr, ldaxr, stlxr, ldar, stlr): one thread, so the monitor always succeeds
    if (w & 0x3F000000) == 0x08000000 && vbit == 0 {
        i64 size = (w >> 30) & 3;
        i64 o2 = (w >> 23) & 1;
        i64 load = (w >> 22) & 1;
        i64 o1 = (w >> 21) & 1;
        i64 rs = (w >> 16) & 31;
        i64 rn = (w >> 5) & 31;
        i64 rt = w & 31;
        if o1 == 1 { sm_bad(w, "pair exclusive"); }
        i64 addr = sm_getsp(rn, 1);
        i64 bytes = 1 << size;
        i64 sfx = 0;
        if size == 3 { sfx = 1; }
        if load == 1 { sm_setx(rt, sm_ld(addr, bytes), sfx); }
        else {
            sm_st(addr, bytes, sm_getx(rt, sfx));
            if o2 == 0 { sm_setx(rs, 0, 0); }
        }
        return;
    }
    // load register (literal)
    if (w & 0x3B000000) == 0x18000000 && vbit == 1 {
        i64 opc = (w >> 30) & 3;
        i64 rt = w & 31;
        i64 addr = sm_pc + sm_sx((w >> 5) & 0x7FFFF, 19) * 4;
        if opc == 0 { sm_VL[rt] = sm_ld(addr, 4); sm_VH[rt] = 0; }
        else if opc == 1 { sm_VL[rt] = sm_ld(addr, 8); sm_VH[rt] = 0; }
        else { sm_VL[rt] = sm_ld(addr, 8); sm_VH[rt] = sm_ld(addr + 8, 8); }
        return;
    }
    if (w & 0x3B000000) == 0x18000000 {
        i64 opc = (w >> 30) & 3;
        i64 rt = w & 31;
        i64 addr = sm_pc + sm_sx((w >> 5) & 0x7FFFF, 19) * 4;
        if opc == 0 { sm_setx(rt, sm_ld(addr, 4), 0); }
        else if opc == 1 { sm_setx(rt, sm_ld(addr, 8), 1); }
        else if opc == 2 { sm_setx(rt, sm_sx(sm_ld(addr, 4), 32), 1); }
        else { sm_bad(w, "prefetch literal"); }
        return;
    }
    // load / store pair
    if (w & 0x3A000000) == 0x28000000 {
        i64 opc = (w >> 30) & 3;
        i64 idx = (w >> 23) & 3;
        i64 load = (w >> 22) & 1;
        i64 rt2 = (w >> 10) & 31;
        i64 rn = (w >> 5) & 31;
        i64 rt = w & 31;
        i64 size = 4;
        if opc == 2 { size = 8; }
        if vbit == 1 { size = 4 << opc; }                // s, d or q
        i64 imm = sm_sx((w >> 15) & 127, 7) * size;
        i64 base = sm_getsp(rn, 1);
        i64 addr = base;
        if idx != 1 { addr = base + imm; }
        i64 sfp = 0;
        if size == 8 { sfp = 1; }
        if vbit == 1 {
            if load == 1 {
                if size == 16 { sm_VL[rt] = sm_ld(addr, 8); sm_VH[rt] = sm_ld(addr + 8, 8); sm_VL[rt2] = sm_ld(addr + 16, 8); sm_VH[rt2] = sm_ld(addr + 24, 8); }
                else { sm_VL[rt] = sm_ld(addr, size); sm_VH[rt] = 0; sm_VL[rt2] = sm_ld(addr + size, size); sm_VH[rt2] = 0; }
            } else {
                if size == 16 { sm_st(addr, 8, sm_VL[rt]); sm_st(addr + 8, 8, sm_VH[rt]); sm_st(addr + 16, 8, sm_VL[rt2]); sm_st(addr + 24, 8, sm_VH[rt2]); }
                else { sm_st(addr, size, sm_VL[rt]); sm_st(addr + size, size, sm_VL[rt2]); }
            }
            if idx == 1 { sm_setsp(rn, base + imm, 1); }
            if idx == 3 { sm_setsp(rn, addr, 1); }
            return;
        }
        if load == 1 {
            if opc == 1 {
                sm_setx(rt, sm_sx(sm_ld(addr, 4), 32), 1);
                sm_setx(rt2, sm_sx(sm_ld(addr + 4, 4), 32), 1);
            } else {
                sm_setx(rt, sm_ld(addr, size), sfp);
                sm_setx(rt2, sm_ld(addr + size, size), sfp);
            }
        } else {
            sm_st(addr, size, sm_getx(rt, sfp));
            sm_st(addr + size, size, sm_getx(rt2, sfp));
        }
        if idx == 1 { sm_setsp(rn, base + imm, 1); }
        if idx == 3 { sm_setsp(rn, addr, 1); }
        return;
    }
    // load / store register
    i64 size = (w >> 30) & 3;
    i64 opc = (w >> 22) & 3;
    i64 rn = (w >> 5) & 31;
    i64 rt = w & 31;
    i64 base = sm_getsp(rn, 1);
    i64 addr = base;
    i64 wb = 0;
    i64 newbase = 0;
    i64 scale = size;
    if vbit == 1 && opc >= 2 { scale = 4; }
    if (w & 0x3B000000) == 0x39000000 {                 // unsigned offset
        addr = base + (((w >> 10) & 4095) << scale);
    } else if (w & 0x3B000000) == 0x38000000 {          // the other forms
        if ((w >> 21) & 1) == 1 {                       // register offset
            i64 option = (w >> 13) & 7;
            i64 shift = 0;
            if ((w >> 12) & 1) == 1 { shift = scale; }
            addr = base + sm_extended((w >> 16) & 31, option, shift, 1);
        } else {
            i64 imm9 = sm_sx((w >> 12) & 511, 9);
            i64 kind = (w >> 10) & 3;
            if kind == 0 { addr = base + imm9; }
            else if kind == 1 { addr = base; wb = 1; newbase = base + imm9; }
            else if kind == 3 { addr = base + imm9; wb = 2; newbase = addr; }
            else { sm_bad(w, "unprivileged load / store"); }
        }
    } else { sm_bad(w, "load / store form"); return; }
    if vbit == 1 {
        sm_fp_loadstore(w, addr);
        if wb != 0 { sm_setsp(rn, newbase, 1); }
        return;
    }
    i64 bytes = 1 << size;
    if opc == 0 {
        i64 sfs = 0;
        if size == 3 { sfs = 1; }
        sm_st(addr, bytes, sm_getx(rt, sfs));
    } else if opc == 1 {
        i64 sfl = 0;
        if size == 3 { sfl = 1; }
        sm_setx(rt, sm_ld(addr, bytes), sfl);
    } else {
        if size == 3 { return; }                        // prfm: nothing to do
        i64 v = sm_sx(sm_ld(addr, bytes), 8 << size);
        i64 sfr = 0;
        if opc == 2 { sfr = 1; }
        sm_setx(rt, v, sfr);
    }
    if wb != 0 { sm_setsp(rn, newbase, 1); }
}

// crc32b/h/w/x and crc32cb/ch/cw/cx: the CRC of the data bytes (little endian), reflected, without the inversion at the start and the end (the program does that)
void sm_do_crc(i64 w) {
    i64 rm = (w >> 16) & 31; i64 rn = (w >> 5) & 31; i64 rd = w & 31;
    i64 c = (w >> 12) & 1; i64 sz = (w >> 10) & 3;
    i64 poly = 0xEDB88320; if c == 1 { poly = 0x82F63B78; }
    i64 crc = sm_getx(rn, 0); i64 data = sm_getx(rm, 1);
    i64 nb = 1 << sz;
    for k in 0..nb {
        crc = crc xor ((data >> (8 * k)) & 255);
        for j in 0..8 { i64 lsb = crc & 1; crc = sm_lsr(crc, 1); if lsb == 1 { crc = crc xor poly; } }
    }
    sm_setx(rd, crc & 0xFFFFFFFF, 0);
}
void sm_do_dp_register(i64 w) {
    if (w & 0x7FE0E000) == 0x1AC04000 { sm_do_crc(w); return; }
    i64 sf = (w >> 31) & 1;
    i64 rm = (w >> 16) & 31;
    i64 rn = (w >> 5) & 31;
    i64 rd = w & 31;
    i64 ds = 32;
    if sf == 1 { ds = 64; }
    // logical (shifted register)
    if (w & 0x1F000000) == 0x0A000000 {
        i64 opc = (w >> 29) & 3;
        i64 type = (w >> 22) & 3;
        i64 inv = (w >> 21) & 1;
        i64 amt = (w >> 10) & 63;
        i64 b = sm_shifted(rm, type, amt, sf);
        if inv == 1 { b = ~b; if sf == 0 { b = sm_mask32(b); } }
        i64 a = sm_getx(rn, sf);
        i64 r = 0;
        if opc == 0 || opc == 3 { r = a & b; } else if opc == 1 { r = a | b; } else { r = a xor b; }
        if opc == 3 {
            sm_fn = (r >> (ds - 1)) & 1;
            sm_fz = 0; if r == 0 { sm_fz = 1; }
            sm_fc = 0;
            sm_fv = 0;
        }
        sm_setx(rd, r, sf);
        return;
    }
    // add / subtract (shifted or extended register)
    if (w & 0x1F000000) == 0x0B000000 {
        i64 sub = (w >> 30) & 1;
        i64 s = (w >> 29) & 1;
        i64 ext = (w >> 21) & 1;
        i64 b = 0;
        i64 a = 0;
        if ext == 0 {
            b = sm_shifted(rm, (w >> 22) & 3, (w >> 10) & 63, sf);
            a = sm_getx(rn, sf);
        } else {
            b = sm_extended(rm, (w >> 13) & 7, (w >> 10) & 7, sf);
            a = sm_getsp(rn, sf);
        }
        i64 carry_in = 0;
        if sub == 1 { b = ~b; carry_in = 1; if sf == 0 { b = sm_mask32(b); } }
        i64 r = sm_addc(a, b, carry_in, sf, s == 1);
        if s == 0 && ext == 1 { sm_setsp(rd, r, sf); } else { sm_setx(rd, r, sf); }
        return;
    }
    // add / subtract with carry
    if (w & 0x1FE00000) == 0x1A000000 {
        i64 sub = (w >> 30) & 1;
        i64 s = (w >> 29) & 1;
        i64 b = sm_getx(rm, sf);
        if sub == 1 { b = ~b; if sf == 0 { b = sm_mask32(b); } }
        sm_setx(rd, sm_addc(sm_getx(rn, sf), b, sm_fc, sf, s == 1), sf);
        return;
    }
    // conditional compare
    if (w & 0x1FE00000) == 0x1A400000 {
        i64 sub = (w >> 30) & 1;
        i64 cond = (w >> 12) & 15;
        i64 b = 0;
        if ((w >> 11) & 1) == 1 { b = rm; } else { b = sm_getx(rm, sf); }
        i64 a = sm_getx(rn, sf);
        if sm_cond_ok(cond) {
            i64 carry_in = 0;
            if sub == 1 { b = ~b; carry_in = 1; if sf == 0 { b = sm_mask32(b); } }
            sm_addc(a, b, carry_in, sf, true);
        } else {
            i64 nzcv = w & 15;
            sm_fn = (nzcv >> 3) & 1;
            sm_fz = (nzcv >> 2) & 1;
            sm_fc = (nzcv >> 1) & 1;
            sm_fv = nzcv & 1;
        }
        return;
    }
    // conditional select
    if (w & 0x1FE00000) == 0x1A800000 {
        i64 op = (w >> 30) & 1;
        i64 o2 = (w >> 10) & 1;
        i64 cond = (w >> 12) & 15;
        i64 r = 0;
        if sm_cond_ok(cond) { r = sm_getx(rn, sf); }
        else {
            i64 m = sm_getx(rm, sf);
            if op == 0 && o2 == 0 { r = m; }
            else if op == 0 && o2 == 1 { r = m + 1; }
            else if op == 1 && o2 == 0 { r = ~m; }
            else { r = 0 - m; }
        }
        sm_setx(rd, r, sf);
        return;
    }
    // data processing, 3 sources
    if (w & 0x1F000000) == 0x1B000000 {
        i64 op31 = (w >> 21) & 7;
        i64 o0 = (w >> 15) & 1;
        i64 ra = (w >> 10) & 31;
        i64 a = sm_getx(rn, sf);
        i64 b = sm_getx(rm, sf);
        i64 c = sm_getx(ra, sf);
        if op31 == 0 {                                  // madd, msub
            if o0 == 0 { sm_setx(rd, c + a * b, sf); } else { sm_setx(rd, c - a * b, sf); }
        } else if op31 == 1 {                           // smaddl, smsubl
            i64 p = sm_sx(sm_mask32(a), 32) * sm_sx(sm_mask32(b), 32);
            if o0 == 0 { sm_setx(rd, sm_getx(ra, 1) + p, 1); } else { sm_setx(rd, sm_getx(ra, 1) - p, 1); }
        } else if op31 == 5 {                           // umaddl, umsubl
            i64 p = sm_mask32(a) * sm_mask32(b);
            if o0 == 0 { sm_setx(rd, sm_getx(ra, 1) + p, 1); } else { sm_setx(rd, sm_getx(ra, 1) - p, 1); }
        } else if op31 == 6 {                           // umulh
            sm_setx(rd, sm_umulh(sm_getx(rn, 1), sm_getx(rm, 1)), 1);
        } else if op31 == 2 {                           // smulh
            i64 x = sm_getx(rn, 1);
            i64 y = sm_getx(rm, 1);
            i64 hi = sm_umulh(x, y);
            if x < 0 { hi = hi - y; }
            if y < 0 { hi = hi - x; }
            sm_setx(rd, hi, 1);
        } else { sm_bad(w, "multiply"); }
        return;
    }
    // data processing, 1 and 2 sources (bits 28:21 = 11010110)
    if ((w >> 21) & 255) == 214 {
        i64 bit30 = (w >> 30) & 1;
        i64 opcode = (w >> 10) & 63;
        i64 a = sm_getx(rn, sf);
        i64 b = sm_getx(rm, sf);
        if bit30 == 0 {
            if opcode == 2 {                            // udiv
                if b == 0 { sm_setx(rd, 0, sf); }
                else if sf == 1 { sm_setx(rd, sm_udiv64(a, b), 1); }
                else { sm_setx(rd, sm_mask32(a) / sm_mask32(b), 0); }
            } else if opcode == 3 {                     // sdiv
                if b == 0 { sm_setx(rd, 0, sf); }
                else if sf == 1 {
                    if a == (1 << 63) && b == 0 - 1 { sm_setx(rd, a, 1); } else { sm_setx(rd, a / b, 1); }
                } else { sm_setx(rd, sm_sx(a, 32) / sm_sx(b, 32), 0); }
            } else if opcode >= 8 && opcode <= 11 {     // lslv, lsrv, asrv, rorv
                i64 amt = b % ds;
                sm_setx(rd, sm_shifted(rn, opcode - 8, amt, sf), sf);
            } else { sm_bad(w, "two-source"); }
        } else {
            if opcode == 0 {                            // rbit
                i64 r = 0;
                for i in 0..ds { if ((a >> i) & 1) == 1 { r = r | (1 << (ds - 1 - i)); } }
                sm_setx(rd, r, sf);
            } else if opcode == 1 {                     // rev16: the two bytes of every 16 bits change places
                sm_setx(rd, (sm_lsr(a, 8) & 0x00FF00FF00FF00FF) | ((a & 0x00FF00FF00FF00FF) << 8), sf);
            } else if opcode == 2 && sf == 1 {          // rev32: the bytes of each half turn round
                i64 r = 0;
                for i in 0..4 { r = r | (((a >> (8 * i)) & 255) << (8 * (3 - i))) | (((a >> (32 + 8 * i)) & 255) << (32 + 8 * (3 - i))); }
                sm_setx(rd, r, sf);
            } else if (opcode == 2 && sf == 0) || (opcode == 3 && sf == 1) {     // rev
                i64 r = 0;
                i64 nb = ds / 8;
                for i in 0..nb { r = r | (((a >> (8 * i)) & 255) << (8 * (nb - 1 - i))); }
                sm_setx(rd, r, sf);
            } else if opcode == 5 {                     // cls
                i64 n = 0;
                i64 sign = (a >> (ds - 1)) & 1;
                for i in 1..ds { if ((a >> (ds - 1 - i)) & 1) == sign { n += 1; } else { break; } }
                sm_setx(rd, n, sf);
            } else if opcode == 4 {                     // clz
                i64 n = 0;
                for i in 0..ds { if ((a >> (ds - 1 - i)) & 1) == 0 { n += 1; } else { break; } }
                sm_setx(rd, n, sf);
            } else { sm_bad(w, "one-source"); }
        }
        return;
    }
    sm_bad(w, "data processing, register");
}

i64 sm_fetch(i64 at) {
    if sm_mmu_on() {
        i64 pa = sm_xlate(at, 2);
        if pa < 0 { return 0; }
        at = pa;
    }
    i64 h = sm_host_of(at, 4);
    if h == 0 { h = sm_fault(at, "fetch an instruction from"); }
    u32^ p = (u32^)h;
    return (i64)p[0];
}

bool sm_s86_count;                  // count the kinds of instructions (stats)
i64 sm_skinds[20];

// ---------------------------------------------------------------- Advanced SIMD (NEON): what compilers use for loops over arrays
i64 sm_vlo;                                       // the result that is being built
i64 sm_vhi;

i64 sm_ones(i64 bits) { if bits >= 64 { return 0 - 1; } return (1 << bits) - 1; }
// lane i of `bits` bits of register r
i64 sm_lane(i64 r, i64 i, i64 bits) {
    i64 per = 64 / bits;
    i64 half = sm_VL[r];
    if i >= per { half = sm_VH[r]; i -= per; }
    return sm_lsr(half, i * bits) & sm_ones(bits);
}
void sm_put(i64 i, i64 bits, i64 v) {
    i64 per = 64 / bits;
    bool high = i >= per;
    if high { i -= per; }
    i64 mask = sm_ones(bits) << (i * bits);
    i64 part = (v & sm_ones(bits)) << (i * bits);
    if high { sm_vhi = (sm_vhi & (mask xor (0 - 1))) | part; } else { sm_vlo = (sm_vlo & (mask xor (0 - 1))) | part; }
}
void sm_vdone(i64 rd, i64 q) {
    sm_VL[rd] = sm_vlo;
    if q == 1 { sm_VH[rd] = sm_vhi; } else { sm_VH[rd] = 0; }
}
double sm_vf(i64 bits_value, i64 bits) { if bits == 32 { return sm_s_to_d(bits_value); } return Math::from_bits(bits_value); }
i64 sm_vb(double d, i64 bits) { if bits == 32 { return sm_d_to_s(d); } return Math::to_bits(d); }

// ---------------------------------------------------------------- NEON loads and stores of structures: ld1 .. ld4, st1 .. st4 (whole vectors, interleaved), single lanes and ld1r .. ld4r; with a post-index
// element e of a register: sm_elem_get / sm_elem_set (any size of 8, 16, 32 or 64 bits)
i64 sm_elem_get(i64 r, i64 i, i64 bits) { return sm_lane(r, i, bits); }
void sm_elem_set(i64 r, i64 i, i64 bits, i64 v) {
    sm_vlo = sm_VL[r]; sm_vhi = sm_VH[r];
    sm_put(i, bits, v);
    sm_VL[r] = sm_vlo; sm_VH[r] = sm_vhi;
}
void sm_do_vstruct(i64 w) {
    i64 q = (w >> 30) & 1; i64 load = (w >> 22) & 1; i64 post = (w >> 23) & 1;
    i64 rm = (w >> 16) & 31; i64 rn = (w >> 5) & 31; i64 rt = w & 31;
    i64 addr = sm_getsp(rn, 1); i64 start = addr; i64 total = 0;
    if (w & 0x01000000) == 0 {                                              // multiple structures
        i64 opc = (w >> 12) & 15; i64 size = (w >> 10) & 3;
        i64 rpt = 1; i64 selem = 1;
        if opc == 0 { rpt = 1; selem = 4; } else if opc == 2 { rpt = 4; selem = 1; } else if opc == 4 { rpt = 1; selem = 3; } else if opc == 6 { rpt = 3; selem = 1; }
        else if opc == 7 { rpt = 1; selem = 1; } else if opc == 8 { rpt = 1; selem = 2; } else if opc == 10 { rpt = 2; selem = 1; } else { sm_bad(w, "vector structure"); return; }
        i64 esize = 8 << size; i64 eb = esize / 8; i64 elems = (64 << q) / esize;
        for r in 0..rpt { for e in 0..elems { for sl in 0..selem {
            i64 tt = (rt + r + sl) & 31;
            if load == 1 {
                i64 v = sm_ld(addr, 8);
                if eb < 8 { v = sm_ld(addr, eb); }
                if e == 0 && sl >= 0 && (r + sl) >= 0 { }
                sm_elem_set(tt, e, esize, v);
            } else { i64 v = sm_elem_get(tt, e, esize); sm_st(addr, eb, v); }
            addr += eb;
        } } }
        if load == 1 && q == 0 { for r in 0..rpt { for sl in 0..selem { sm_VH[(rt + r + sl) & 31] = 0; } } }
        total = addr - start;
    } else {                                                                // one structure: a lane, or (load only) replicated into every lane
        i64 opc = (w >> 13) & 7; i64 sbit = (w >> 12) & 1; i64 size = (w >> 10) & 3; i64 rbit = (w >> 21) & 1;
        i64 selem = (((opc & 1) << 1) | rbit) + 1;
        i64 scale = opc >> 1;
        if scale == 3 {                                                      // ldNr
            i64 esize = 8 << size; i64 eb = esize / 8; i64 elems = (64 << q) / esize;
            for sl in 0..selem {
                i64 v = sm_ld(addr, eb); addr += eb;
                i64 tt = (rt + sl) & 31;
                sm_vlo = 0; sm_vhi = 0;
                for e in 0..elems { sm_put(e, esize, v); }
                sm_vdone(tt, q);
            }
        } else {
            i64 esize = 8; i64 index = (q << 3) | (sbit << 2) | size;
            if scale == 1 { esize = 16; index = (q << 2) | (sbit << 1) | (size >> 1); }
            else if scale == 2 { if (size & 1) == 0 { esize = 32; index = (q << 1) | sbit; } else { esize = 64; index = q; } }
            i64 eb = esize / 8;
            for sl in 0..selem {
                i64 tt = (rt + sl) & 31;
                if load == 1 { i64 v = sm_ld(addr, eb); sm_elem_set(tt, index, esize, v); } else { sm_st(addr, eb, sm_elem_get(tt, index, esize)); }
                addr += eb;
            }
        }
        total = addr - start;
    }
    if post == 1 { if rm == 31 { sm_setsp(rn, start + total, 1); } else { sm_setsp(rn, start + sm_getx(rm, 1), 1); } }
}

// true: the instruction was done
bool sm_do_vec(i64 w) {
    i64 rd = w & 31;
    i64 rn = (w >> 5) & 31;
    i64 rm = (w >> 16) & 31;
    i64 q = (w >> 30) & 1;
    i64 imm5 = rm;
    i64 bits = 8;
    if (imm5 & 1) == 0 { bits = 16; if (imm5 & 2) == 0 { bits = 32; if (imm5 & 4) == 0 { bits = 64; } } }
    i64 shift = 1;
    if bits == 16 { shift = 2; } else if bits == 32 { shift = 3; } else if bits == 64 { shift = 4; }
    sm_vlo = 0;
    sm_vhi = 0;
    if (w & 0xBFE0FC00) == 0x0E000C00 {                     // dup Vd.T, Rn
        i64 v = sm_getx(rn, 1);
        i64 n = (64 << q) / bits;
        for i in 0..n { sm_put(i, bits, v); }
        sm_vdone(rd, q);
        return true;
    }
    if (w & 0xFFE0FC00) == 0x4E001C00 {                     // ins Vd.T[i], Rn
        sm_vlo = sm_VL[rd];
        sm_vhi = sm_VH[rd];
        sm_put(imm5 >> shift, bits, sm_getx(rn, 1));
        sm_vdone(rd, 1);
        return true;
    }
    if (w & 0xBFE0FC00) == 0x0E003C00 {                     // umov Rd, Vn.T[i]
        i64 sf = 0;
        if bits == 64 { sf = 1; }
        sm_setx(rd, sm_lane(rn, imm5 >> shift, bits), sf);
        return true;
    }
    if (w & 0xBFE0FC00) == 0x0E002C00 {                     // smov Rd, Vn.T[i]
        i64 v = sm_sx(sm_lane(rn, imm5 >> shift, bits), bits);
        sm_setx(rd, v, q);
        return true;
    }
    if (w & 0x9FF80C00) == 0x0F000400 {                     // movi / mvni with an immediate of bytes or words
        i64 imm8 = (((w >> 16) & 7) << 5) | ((w >> 5) & 31);
        i64 cmode = (w >> 12) & 15;
        i64 op = (w >> 29) & 1;
        if cmode == 14 && op == 0 { for i in 0..(8 << q) { sm_put(i, 8, imm8); } sm_vdone(rd, q); return true; }
        if cmode == 14 && op == 1 {
            i64 v = 0;
            for k in 0..8 { if ((imm8 >> k) & 1) == 1 { v = v | (255 << (8 * k)); } }
            sm_vlo = v; sm_vhi = v; sm_vdone(rd, q); return true;
        }
        if (cmode & 9) == 0 {
            i64 v = imm8 << (8 * (cmode >> 1));
            if op == 1 { v = v xor (0 - 1); }
            for i in 0..(2 << q) { sm_put(i, 32, v); }
            sm_vdone(rd, q);
            return true;
        }
        return false;
    }
    if (w & 0xBFE0FC00) == 0x0E809400 {                     // sdot Vd.2s/4s, Vn.8b/16b, Vm.8b/16b
        for i in 0..(2 << q) {
            i64 sum = sm_lane(rd, i, 32);
            for k in 0..4 { sum += sm_sx(sm_lane(rn, i * 4 + k, 8), 8) * sm_sx(sm_lane(rm, i * 4 + k, 8), 8); }
            sm_put(i, 32, sum);
        }
        sm_vdone(rd, q);
        return true;
    }
    if (w & 0xBFFFFC00) == 0x0E205800 {                     // cnt: the bits set in each byte
        for i in 0..(8 << q) {
            i64 v = sm_lane(rn, i, 8);
            i64 c = 0;
            for k in 0..8 { c += (v >> k) & 1; }
            sm_put(i, 8, c);
        }
        sm_vdone(rd, q);
        return true;
    }
    if (w & 0xBF3FFC00) == 0x0E31B800 {                     // addv: the sum of the lanes
        i64 b = 8 << ((w >> 22) & 3);
        i64 sum = 0;
        for i in 0..((64 << q) / b) { sum += sm_lane(rn, i, b); }
        sm_VL[rd] = sum & sm_ones(b);
        sm_VH[rd] = 0;
        return true;
    }
    if (w & 0x9F200400) == 0x0E200400 {                     // three registers of the same kind
        i64 u = (w >> 29) & 1;
        i64 size = (w >> 22) & 3;
        i64 opc = (w >> 11) & 31;
        if opc == 3 {                                       // and bic orr orn / eor bsl bit bif, on the whole register
            i64 al = sm_VL[rn]; i64 ah = sm_VH[rn]; i64 bl = sm_VL[rm]; i64 bh = sm_VH[rm]; i64 dl = sm_VL[rd]; i64 dh = sm_VH[rd];
            if u == 0 && size == 0 { sm_vlo = al & bl; sm_vhi = ah & bh; }
            else if u == 0 && size == 1 { sm_vlo = al & (bl xor (0 - 1)); sm_vhi = ah & (bh xor (0 - 1)); }
            else if u == 0 && size == 2 { sm_vlo = al | bl; sm_vhi = ah | bh; }
            else if u == 0 { sm_vlo = al | (bl xor (0 - 1)); sm_vhi = ah | (bh xor (0 - 1)); }
            else if size == 0 { sm_vlo = al xor bl; sm_vhi = ah xor bh; }
            else if size == 1 { sm_vlo = bl xor ((bl xor al) & dl); sm_vhi = bh xor ((bh xor ah) & dh); }
            else if size == 2 { sm_vlo = dl xor ((dl xor al) & bl); sm_vhi = dh xor ((dh xor ah) & bh); }
            else { sm_vlo = dl xor ((dl xor al) & (bl xor (0 - 1))); sm_vhi = dh xor ((dh xor ah) & (bh xor (0 - 1))); }
            sm_vdone(rd, q);
            return true;
        }
        if opc >= 24 {                                      // floating point: 4s / 2s / 2d
            i64 b = 32;
            if (size & 1) == 1 { b = 64; }
            i64 high = size >> 1;
            for i in 0..((64 << q) / b) {
                double x = sm_vf(sm_lane(rn, i, b), b);
                double y = sm_vf(sm_lane(rm, i, b), b);
                double r = 0.0;
                if opc == 26 && u == 0 && high == 0 { r = x + y; }
                else if opc == 26 && u == 0 { r = x - y; }
                else if opc == 27 && u == 1 { r = x * y; }
                else if opc == 31 && u == 1 && high == 0 { r = x / y; }
                else if opc == 25 && u == 0 && high == 0 { r = sm_vf(sm_lane(rd, i, b), b) + x * y; }
                else if opc == 25 && u == 0 { r = sm_vf(sm_lane(rd, i, b), b) - x * y; }
                else if opc == 30 && u == 0 && high == 0 { r = x; if y > x { r = y; } }
                else if opc == 30 && u == 0 { r = x; if y < x { r = y; } }
                else if opc == 26 && u == 1 && high == 1 { r = x - y; if r < 0.0 { r = 0.0 - r; } }
                else { return false; }
                sm_put(i, b, sm_vb(r, b));
            }
            sm_vdone(rd, q);
            return true;
        }
        i64 b = 8 << size;
        for i in 0..((64 << q) / b) {
            i64 x = sm_lane(rn, i, b);
            i64 y = sm_lane(rm, i, b);
            i64 sx = sm_sx(x, b);
            i64 sy = sm_sx(y, b);
            i64 r = 0;
            if opc == 16 && u == 0 { r = x + y; }
            else if opc == 16 { r = x - y; }
            else if opc == 19 && u == 0 { r = x * y; }
            else if opc == 18 && u == 0 { r = sm_lane(rd, i, b) + x * y; }
            else if opc == 18 { r = sm_lane(rd, i, b) - x * y; }
            else if opc == 17 && u == 1 { if x == y { r = 0 - 1; } }
            else if opc == 17 { if (x & y) != 0 { r = 0 - 1; } }
            else if opc == 6 && u == 0 { if sx > sy { r = 0 - 1; } }
            else if opc == 7 && u == 0 { if sx >= sy { r = 0 - 1; } }
            else if opc == 6 { if sm_ult(y, x) { r = 0 - 1; } }
            else if opc == 7 { if !sm_ult(x, y) { r = 0 - 1; } }
            else if opc == 12 && u == 0 { r = x; if sy > sx { r = y; } }
            else if opc == 13 && u == 0 { r = x; if sy < sx { r = y; } }
            else if opc == 12 { r = x; if sm_ult(x, y) { r = y; } }
            else if opc == 13 { r = x; if sm_ult(y, x) { r = y; } }
            else if opc == 8 {                              // sshl / ushl: the amount is the signed low byte
                i64 by = sm_sx(y & 255, 8);
                if by >= 64 { r = 0; }
                else if by >= 0 { r = x << by; }
                else if u == 0 { if by <= 0 - 64 { by = 0 - 63; } r = sx >> (0 - by); }
                else if by <= 0 - 64 { r = 0; }
                else { r = sm_lsr(x, 0 - by); }
            }
            else { return false; }
            sm_put(i, b, r);
        }
        sm_vdone(rd, q);
        return true;
    }
    return false;
}

// ---------------------------------------------------------------- more NEON: two-register misc (rev, cls, clz, not, rbit, abs, neg, xtn), permutes (zip, uzp, trn, ext), shifts by an immediate (shl, sshr, ushr, ssra, usra, sli, sri, shrn, sshll, ushll)
i64 sm_clz_bits(i64 x, i64 b) { i64 n = 0; for k in 0..b { if ((x >> (b - 1 - k)) & 1) == 1 { return n; } n += 1; } return n; }
bool sm_scvt_ok(i64 w) { i64 opc = (w >> 12) & 31; i64 b23 = (w >> 23) & 1; if opc == 27 { return b23 == 1; } return b23 == 0; }
bool sm_do_vec2(i64 w) {
    i64 rd = w & 31; i64 rn = (w >> 5) & 31; i64 rm = (w >> 16) & 31;
    i64 q = (w >> 30) & 1; i64 u = (w >> 29) & 1; i64 size = (w >> 22) & 3;
    sm_vlo = 0; sm_vhi = 0;
    if (w & 0xDF3E0C00) == 0x5E200800 && (((w >> 12) & 31) == 27 || ((w >> 12) & 31) == 29) && sm_scvt_ok(w) {   // scalar fcvtzs / fcvtzu (opcode 27, size 1x), scvtf / ucvtf (opcode 29, size 0x) on S and D registers
        i64 dbl = (w >> 22) & 1; i64 opc = (w >> 12) & 31; i64 un = (w >> 29) & 1;
        i64 v = sm_VL[rn];
        if opc == 27 {
            double x = 0.0; if dbl == 1 { x = Math::from_bits(v); } else { x = sm_s_to_d(v & 0xFFFFFFFF); }
            i64 r = 0;
            if x == x {
                if un == 0 {
                    if dbl == 1 { if x >= 9.223372036854775807e18 { r = 0x7FFFFFFFFFFFFFFF; } else if x <= -9.223372036854775808e18 { r = 1 << 63; } else { r = (i64)x; } }
                    else { if x >= 2147483647.0 { r = 2147483647; } else if x <= -2147483648.0 { r = 0 - 2147483648; } else { r = (i64)x; } r = r & 0xFFFFFFFF; }
                } else {
                    if x <= 0.0 { r = 0; }
                    else if dbl == 1 { if x >= 1.8446744073709552e19 { r = 0 - 1; } else if x >= 9.223372036854775808e18 { r = ((i64)(x - 9.223372036854775808e18)) + (1 << 63); } else { r = (i64)x; } }
                    else { if x >= 4294967295.0 { r = 0xFFFFFFFF; } else { r = (i64)x; } }
                }
            }
            sm_VL[rd] = r; sm_VH[rd] = 0; return true;
        }
        double d = 0.0;
        if dbl == 1 { if un == 0 { d = (double)v; } else if v >= 0 { d = (double)v; } else { d = 2.0 * (double)(sm_lsr(v, 1) | (v & 1)); } sm_VL[rd] = Math::to_bits(d); }
        else { i64 iv = v & 0xFFFFFFFF; if un == 0 { iv = sm_sx(iv, 32); } d = (double)iv; sm_VL[rd] = sm_d_to_s(d) & 0xFFFFFFFF; }
        sm_VH[rd] = 0; return true;
    }
    if (w & 0xFFFF0C00) == 0x4E280800 { return sm_do_aes(w); }
    if (w & 0xFFE08C00) == 0x5E000000 || (w & 0xFFFFFC00) == 0x5E280800 || (w & 0xFFFFFC00) == 0x5E281800 || (w & 0xFFFFFC00) == 0x5E282800 { return sm_do_sha(w); }
    if (w & 0x9F3E0C00) == 0x0E200800 {                                      // two-register misc
        i64 opc = (w >> 12) & 31; i64 b = 8 << size; i64 n = (64 << q) / b;
        if opc == 18 && u == 0 {                                              // xtn, xtn2
            if q == 1 { sm_vlo = sm_VL[rd]; sm_vhi = sm_VH[rd]; }
            i64 h = 64 / b; i64 sb = b * 2; if sb > 64 { return false; }
            for i in 0..h { sm_put(i + q * h, b, sm_lane(rn, i, sb)); }
            sm_vdone(rd, 1); if q == 0 { sm_VH[rd] = 0; }
            return true;
        }
        if (opc == 0 && u == 0) || (opc == 0 && u == 1) || (opc == 1 && u == 0) {       // rev64, rev32, rev16
            i64 cont = 64; if opc == 0 && u == 1 { cont = 32; } if opc == 1 { cont = 16; }
            if b >= cont { return false; }
            i64 per = cont / b;
            for i in 0..n { i64 g = i / per; i64 k = i % per; sm_put(i, b, sm_lane(rn, g * per + per - 1 - k, b)); }
            sm_vdone(rd, q); return true;
        }
        if opc == 4 || opc == 11 || (opc == 5 && u == 1) {
            if opc == 5 && size == 1 { for i in 0..(8 << q) { i64 x = sm_lane(rn, i, 8); i64 r = 0; for k in 0..8 { if ((x >> k) & 1) == 1 { r = r | (1 << (7 - k)); } } sm_put(i, 8, r); } sm_vdone(rd, q); return true; }
            if opc == 5 && size != 0 { return false; }
            for i in 0..n {
                i64 x = sm_lane(rn, i, b); i64 r = 0;
                if opc == 4 && u == 1 { r = sm_clz_bits(x, b); }
                else if opc == 4 { i64 sgn = (x >> (b - 1)) & 1; i64 y = x; if sgn == 1 { y = (~x) & sm_ones(b); } r = sm_clz_bits(y, b) - 1; }
                else if opc == 5 { r = ~x; }
                else if u == 0 { i64 sx = sm_sx(x, b); r = sx; if sx < 0 { r = 0 - sx; } }
                else { r = 0 - x; }
                sm_put(i, b, r);
            }
            sm_vdone(rd, q); return true;
        }
        return false;
    }
    if (w & 0xFFE08400) == 0x6E000400 {                                       // ins Vd.T[i], Vn.T[j]
        i64 imm5 = (w >> 16) & 31; i64 bits = 8; i64 sh = 1;
        if (imm5 & 1) == 0 { bits = 16; sh = 2; if (imm5 & 2) == 0 { bits = 32; sh = 3; if (imm5 & 4) == 0 { bits = 64; sh = 4; } } }
        i64 j = ((w >> 11) & 15) >> (sh - 1);
        sm_vlo = sm_VL[rd]; sm_vhi = sm_VH[rd];
        sm_put(imm5 >> sh, bits, sm_lane(rn, j, bits));
        sm_vdone(rd, 1); return true;
    }
    if (w & 0xBFE0FC00) == 0x0E000400 {                                       // dup Vd.T, Vn.T[i]
        i64 imm5 = (w >> 16) & 31; i64 bits = 8; i64 sh = 1;
        if (imm5 & 1) == 0 { bits = 16; sh = 2; if (imm5 & 2) == 0 { bits = 32; sh = 3; if (imm5 & 4) == 0 { bits = 64; sh = 4; } } }
        i64 v = sm_lane(rn, imm5 >> sh, bits);
        for i in 0..((64 << q) / bits) { sm_put(i, bits, v); }
        sm_vdone(rd, q); return true;
    }
    if (w & 0xBF208C00) == 0x0E000800 {                                       // uzp1 trn1 zip1 uzp2 trn2 zip2
        i64 opc = (w >> 12) & 7; i64 b = 8 << size; i64 n = (64 << q) / b;
        if opc == 0 || opc == 4 { return false; }
        for i in 0..n {
            i64 r = 0; i64 half = n / 2;
            if opc == 1 || opc == 5 { i64 o = 0; if opc == 5 { o = 1; } if i < half { r = sm_lane(rn, 2 * i + o, b); } else { r = sm_lane(rm, 2 * (i - half) + o, b); } }
            else if opc == 2 || opc == 6 { i64 o = 0; if opc == 6 { o = 1; } i64 pr = i & (0 - 2); if (i & 1) == 0 { r = sm_lane(rn, pr + o, b); } else { r = sm_lane(rm, pr + o, b); } }
            else { i64 o = 0; if opc == 7 { o = half; } if (i & 1) == 0 { r = sm_lane(rn, o + i / 2, b); } else { r = sm_lane(rm, o + i / 2, b); } }
            sm_put(i, b, r);
        }
        sm_vdone(rd, q); return true;
    }
    if (w & 0xBFE08400) == 0x2E000000 {                                       // ext
        i64 pos = (w >> 11) & 15; i64 n = 8 << q;
        for i in 0..n { i64 j = i + pos; i64 r = 0; if j < n { r = sm_lane(rn, j, 8); } else { r = sm_lane(rm, j - n, 8); } sm_put(i, 8, r); }
        sm_vdone(rd, q); return true;
    }
    if (w & 0x9F800400) == 0x0F000400 && ((w >> 19) & 15) != 0 {              // shifts by an immediate
        i64 immh = (w >> 19) & 15; i64 imm = (w >> 16) & 127 | (immh << 3);
        i64 immhb = ((w >> 16) & 127);
        i64 b = 8; if (immh & 8) != 0 { b = 64; } else if (immh & 4) != 0 { b = 32; } else if (immh & 2) != 0 { b = 16; }
        i64 opc = (w >> 11) & 31; i64 n = (64 << q) / b;
        i64 rsh = 2 * b - immhb; i64 lsh = immhb - b;
        if opc == 0 || opc == 2 {                                               // sshr / ushr, ssra / usra
            for i in 0..n { i64 x = sm_lane(rn, i, b); i64 r = 0;
                if u == 1 { if rsh >= 64 { r = 0; } else { r = sm_lsr(x, rsh); } } else { i64 sx = sm_sx(x, b); if rsh >= 64 { rsh = 63; } r = sx >> rsh; }
                if opc == 2 { r = r + sm_lane(rd, i, b); }
                sm_put(i, b, r); }
            sm_vdone(rd, q); return true;
        }
        if opc == 10 {                                                          // shl (u = 0) and sli (u = 1 and opc 10)
            for i in 0..n { i64 x = sm_lane(rn, i, b); i64 r = x << lsh; if u == 1 { i64 mk = sm_ones(b) & (sm_ones(b) << lsh); r = (sm_lane(rd, i, b) & ((~mk) & sm_ones(b))) | (r & mk); } sm_put(i, b, r); }
            sm_vdone(rd, q); return true;
        }
        if opc == 8 && u == 1 {                                                 // sri
            for i in 0..n { i64 x = sm_lane(rn, i, b); i64 r = 0; i64 mk = 0; if rsh < 64 { r = sm_lsr(x, rsh); mk = sm_lsr(sm_ones(b), rsh); } r = (sm_lane(rd, i, b) & ((~mk) & sm_ones(b))) | (r & mk); sm_put(i, b, r); }
            sm_vdone(rd, q); return true;
        }
        if opc == 16 && u == 0 {                                                // shrn, shrn2 (the source lanes are twice as wide)
            i64 sb = b * 2; i64 h = 64 / b; if sb > 64 { return false; }
            if q == 1 { sm_vlo = sm_VL[rd]; sm_vhi = sm_VH[rd]; }
            for i in 0..h { i64 x = sm_lane(rn, i, sb); sm_put(i + q * h, b, sm_lsr(x, rsh)); }
            sm_vdone(rd, 1); if q == 0 { sm_VH[rd] = 0; }
            return true;
        }
        if opc == 20 {                                                          // sshll / ushll (sxtl / uxtl when the shift is 0), the "2" forms take the upper source half
            i64 db = b * 2; if db > 64 { return false; }
            i64 h = 128 / db;
            for i in 0..h { i64 x = sm_lane(rn, i + q * h, b); i64 v = x; if u == 0 { v = sm_sx(x, b); } sm_put(i, db, v << lsh); }
            sm_vdone(rd, 1); return true;
        }
    }
    return false;
}

// ---------------------------------------------------------------- the AES instructions of ARM64: aese, aesd, aesmc, aesimc (the state: byte i = row i % 4, column i / 4)
i64 sm_aes_sbox[256]; i64 sm_aes_inv[256]; bool sm_aes_ready;
i64 sm_aes_gmul(i64 a, i64 b) {
    i64 p = 0;
    for k in 0..8 { if (b & 1) != 0 { p = p xor a; } i64 hi = a & 128; a = (a << 1) & 255; if hi != 0 { a = a xor 0x1b; } b = b >> 1; }
    return p;
}
void sm_aes_make() {                                                         // the S-box from its definition: the inverse in GF(2^8) (x^254) and the affine map
    for x in 0..256 {
        i64 inv = 0;
        if x != 0 { i64 y = 1; for k in 0..254 { y = sm_aes_gmul(y, x); } inv = y; }
        i64 b = inv;
        i64 v = b xor (((b << 1) | (b >> 7)) & 255) xor (((b << 2) | (b >> 6)) & 255) xor (((b << 3) | (b >> 5)) & 255) xor (((b << 4) | (b >> 4)) & 255) xor 0x63;
        sm_aes_sbox[x] = v & 255; sm_aes_inv[v & 255] = x;
    }
    sm_aes_ready = true;
}
bool sm_do_aes(i64 w) {
    i64 rd = w & 31; i64 rn = (w >> 5) & 31;
    i64 op = (w >> 12) & 15;                                                 // 4 aese, 5 aesd, 6 aesmc, 7 aesimc
    if op < 4 || op > 7 { return false; }
    if !sm_aes_ready { sm_aes_make(); }
    i64 st[16]; i64 t[16];
    for i in 0..16 { if op <= 5 { st[i] = sm_lane(rd, i, 8) xor sm_lane(rn, i, 8); } else { st[i] = sm_lane(rn, i, 8); } }
    if op == 4 || op == 5 {
        for c in 0..4 { for rw in 0..4 { if op == 5 { t[4 * ((c + rw) % 4) + rw] = st[4 * c + rw]; } else { t[4 * c + rw] = st[4 * ((c + rw) % 4) + rw]; } } }
        for i in 0..16 { if op == 5 { st[i] = sm_aes_inv[t[i]]; } else { st[i] = sm_aes_sbox[t[i]]; } }
    } else {
        i64 m0 = 2; i64 m1 = 3; i64 m2 = 1; i64 m3 = 1;
        if op == 7 { m0 = 14; m1 = 11; m2 = 13; m3 = 9; }
        for c in 0..4 {
            i64 a0 = st[4 * c]; i64 a1 = st[4 * c + 1]; i64 a2 = st[4 * c + 2]; i64 a3 = st[4 * c + 3];
            t[4 * c] = sm_aes_gmul(a0, m0) xor sm_aes_gmul(a1, m1) xor sm_aes_gmul(a2, m2) xor sm_aes_gmul(a3, m3);
            t[4 * c + 1] = sm_aes_gmul(a0, m3) xor sm_aes_gmul(a1, m0) xor sm_aes_gmul(a2, m1) xor sm_aes_gmul(a3, m2);
            t[4 * c + 2] = sm_aes_gmul(a0, m2) xor sm_aes_gmul(a1, m3) xor sm_aes_gmul(a2, m0) xor sm_aes_gmul(a3, m1);
            t[4 * c + 3] = sm_aes_gmul(a0, m1) xor sm_aes_gmul(a1, m2) xor sm_aes_gmul(a2, m3) xor sm_aes_gmul(a3, m0);
        }
        for i in 0..16 { st[i] = t[i]; }
    }
    sm_vlo = 0; sm_vhi = 0;
    for i in 0..16 { sm_put(i, 8, st[i]); }
    sm_vdone(rd, 1);
    return true;
}

// ---------------------------------------------------------------- SHA-1 and SHA-256 instructions of ARM64: sha1c/p/m, sha1h, sha1su0/1, sha256h, sha256h2, sha256su0/1 (the words of the Arm manual pseudocode)
i64 sm_rol32(i64 x, i64 n) { x = x & 0xFFFFFFFF; return ((x << n) | (x >> (32 - n))) & 0xFFFFFFFF; }
i64 sm_ror32(i64 x, i64 n) { return sm_rol32(x, 32 - n); }
void sm_sha_put(i64 rd, i64^ e) { sm_vlo = (e[0] & 0xFFFFFFFF) | (e[1] << 32); sm_vhi = (e[2] & 0xFFFFFFFF) | (e[3] << 32); sm_vdone(rd, 1); }
bool sm_do_sha(i64 w) {
    i64 rd = w & 31; i64 rn = (w >> 5) & 31; i64 rm = (w >> 16) & 31;
    i64 x[4]; i64 y[4]; i64 ww[4]; i64 r[4];
    if (w & 0xFFFFFC00) == 0x5E280800 || (w & 0xFFFFFC00) == 0x5E281800 || (w & 0xFFFFFC00) == 0x5E282800 {
        i64 k = (w >> 12) & 15;
        for i in 0..4 { x[i] = sm_lane(rd, i, 32); y[i] = sm_lane(rn, i, 32); }
        if k == 0 { for i in 0..4 { r[i] = 0; } r[0] = sm_rol32(y[0], 30); sm_sha_put(rd, @r[0]); return true; }                  // sha1h Sd, Sn
        if k == 1 {                                                                                                          // sha1su1: T = Vd xor (Vn >> 32)
            i64 t[4]; for i in 0..4 { t[i] = x[i]; if i < 3 { t[i] = t[i] xor y[i + 1]; } }
            r[0] = sm_rol32(t[0], 1); r[1] = sm_rol32(t[1], 1); r[2] = sm_rol32(t[2], 1); r[3] = sm_rol32(t[3], 1) xor sm_rol32(t[0], 2);
            sm_sha_put(rd, @r[0]); return true;
        }
        for i in 0..4 {                                                                                                      // sha256su0: T = Vn[0] : Vd[3..1]
            i64 t = 0; if i < 3 { t = x[i + 1]; } else { t = y[0]; }
            r[i] = (x[i] + (sm_ror32(t, 7) xor sm_ror32(t, 18) xor (t >> 3))) & 0xFFFFFFFF;
        }
        sm_sha_put(rd, @r[0]); return true;
    }
    i64 opc = (w >> 12) & 7;
    for i in 0..4 { x[i] = sm_lane(rd, i, 32); y[i] = sm_lane(rn, i, 32); ww[i] = sm_lane(rm, i, 32); }
    if opc <= 2 {                                                                                                            // sha1c, sha1p, sha1m: X = Qd, Y = Sn, W = Vm
        i64 yy = y[0];
        for e in 0..4 {
            i64 f = 0;
            i64 b = x[1]; i64 c = x[2]; i64 d = x[3];
            if opc == 0 { f = (b & c) xor ((~b) & d); } else if opc == 1 { f = b xor c xor d; } else { f = (b & c) xor (b & d) xor (c & d); }
            yy = (yy + sm_rol32(x[0], 5) + (f & 0xFFFFFFFF) + ww[e]) & 0xFFFFFFFF;
            x[1] = sm_rol32(x[1], 30);
            i64 top = x[3];                                                                                                  // <Y, X> = ROL(Y : X, 32)
            x[3] = x[2]; x[2] = x[1]; x[1] = x[0]; x[0] = yy; yy = top;
        }
        sm_sha_put(rd, @x[0]); return true;
    }
    if opc == 3 {                                                                                                            // sha1su0: (Vn<63:0> : Vd<127:64>) xor Vd xor Vm
        i64 t[4]; t[0] = x[2]; t[1] = x[3]; t[2] = y[0]; t[3] = y[1];
        for i in 0..4 { r[i] = t[i] xor x[i] xor ww[i]; }
        sm_sha_put(rd, @r[0]); return true;
    }
    if opc == 4 || opc == 5 {                                                                                                // sha256h (X = Qd, Y = Qn) and sha256h2 (X = Qn, Y = Qd)
        i64 xs[4]; i64 ys[4];
        for i in 0..4 { if opc == 4 { xs[i] = x[i]; ys[i] = y[i]; } else { xs[i] = y[i]; ys[i] = x[i]; } }
        for e in 0..4 {
            i64 chs = (ys[0] & ys[1]) xor ((~ys[0]) & ys[2]);
            i64 maj = (xs[0] & xs[1]) xor (xs[0] & xs[2]) xor (xs[1] & xs[2]);
            i64 t = (ys[3] + (sm_ror32(ys[0], 6) xor sm_ror32(ys[0], 11) xor sm_ror32(ys[0], 25)) + (chs & 0xFFFFFFFF) + ww[e]) & 0xFFFFFFFF;
            xs[3] = (t + xs[3]) & 0xFFFFFFFF;
            ys[3] = (t + (sm_ror32(xs[0], 2) xor sm_ror32(xs[0], 13) xor sm_ror32(xs[0], 22)) + (maj & 0xFFFFFFFF)) & 0xFFFFFFFF;
            i64 ox3 = xs[3]; i64 oy3 = ys[3];                                                                                // <Y, X> = ROL(Y : X, 32): the words move up by one, the top word of Y comes to X0
            xs[3] = xs[2]; xs[2] = xs[1]; xs[1] = xs[0]; xs[0] = oy3;
            ys[3] = ys[2]; ys[2] = ys[1]; ys[1] = ys[0]; ys[0] = ox3;
        }
        if opc == 4 { sm_sha_put(rd, @xs[0]); } else { sm_sha_put(rd, @ys[0]); }
        return true;
    }
    if opc == 6 {                                                                                                            // sha256su1: Vd, Vn, Vm
        i64 t0[4]; t0[0] = y[1]; t0[1] = y[2]; t0[2] = y[3]; t0[3] = ww[0];                                                  // T0 = Vm<31:0> : Vn<127:32>
        i64 t1[2]; t1[0] = ww[2]; t1[1] = ww[3];
        for e in 0..2 { i64 v = t1[e]; r[e] = (x[e] + (sm_ror32(v, 17) xor sm_ror32(v, 19) xor (v >> 10)) + t0[e]) & 0xFFFFFFFF; }
        for e in 2..4 { i64 v = r[e - 2]; r[e] = (x[e] + (sm_ror32(v, 17) xor sm_ror32(v, 19) xor (v >> 10)) + t0[e]) & 0xFFFFFFFF; }
        sm_sha_put(rd, @r[0]); return true;
    }
    return false;
}

// ---------------------------------------------------------------- more NEON integer: abs difference, saturating add / sub, sqdmulh, addp (three same), across lanes (addv, smaxv ...), long operations (smull, smlal, saddl, pmull ...), tbl / tbx, pairwise widening add, compare with zero
i64 sm_ssat(i64 v, i64 b) { i64 hi = (1 << (b - 1)) - 1; i64 lo = 0 - hi - 1; if v > hi { return hi; } if v < lo { return lo; } return v; }
bool sm_do_vec3(i64 w) {
    i64 rd = w & 31; i64 rn = (w >> 5) & 31; i64 rm = (w >> 16) & 31;
    i64 q = (w >> 30) & 1; i64 u = (w >> 29) & 1; i64 size = (w >> 22) & 3;
    sm_vlo = 0; sm_vhi = 0;
    if (w & 0x9F200400) == 0x0E200400 {                                       // three registers, the same size
        i64 opc = (w >> 11) & 31; i64 b = 8 << size; i64 n = (64 << q) / b;
        if opc == 23 && u == 0 {                                              // addp: the sums of neighbours of Vn, then of Vm
            for i in 0..n { i64 j = i; i64 src = rn; if i >= n / 2 { j = i - n / 2; src = rm; } sm_put(i, b, sm_lane(src, 2 * j, b) + sm_lane(src, 2 * j + 1, b)); }
            sm_vdone(rd, q); return true;
        }
        if opc == 14 || opc == 15 || opc == 1 || opc == 5 || (opc == 22 && size >= 1 && size <= 2) {
            for i in 0..n {
                i64 x = sm_lane(rn, i, b); i64 y = sm_lane(rm, i, b); i64 sx = sm_sx(x, b); i64 sy = sm_sx(y, b); i64 r = 0;
                if opc == 14 || opc == 15 {
                    if u == 0 { r = sx - sy; if r < 0 { r = 0 - r; } } else { if sm_ult(x, y) { r = y - x; } else { r = x - y; } }
                    if opc == 15 { r = r + sm_lane(rd, i, b); }
                } else if opc == 22 {                                         // sqdmulh (u = 0) and sqrdmulh (u = 1): (2 x y [+ half]) >> b, saturated
                    i64 prod = sx * sy; i64 sh = b - 1;
                    if u == 1 { prod = prod + (1 << (b - 2)); }
                    r = prod >> sh; i64 hi = (1 << (b - 1)) - 1; if r > hi { r = hi; }
                } else if b < 64 {
                    if opc == 1 && u == 0 { r = sm_ssat(sx + sy, b); }
                    else if opc == 1 { r = x + y; if r > sm_ones(b) { r = sm_ones(b); } }
                    else if u == 0 { r = sm_ssat(sx - sy, b); }
                    else { r = x - y; if r < 0 { r = 0; } }
                } else {
                    if opc == 1 && u == 0 { r = x + y; if ((x xor r) & (y xor r)) < 0 { r = 0x7FFFFFFFFFFFFFFF; if x < 0 { r = 1 << 63; } } }
                    else if opc == 1 { r = x + y; if sm_ult(r, x) { r = 0 - 1; } }
                    else if u == 0 { r = x - y; if ((x xor y) & (x xor r)) < 0 { r = 0x7FFFFFFFFFFFFFFF; if x < 0 { r = 1 << 63; } } }
                    else { if sm_ult(x, y) { r = 0; } else { r = x - y; } }
                }
                sm_put(i, b, r);
            }
            sm_vdone(rd, q); return true;
        }
        return false;
    }
    if (w & 0x9F3E0C00) == 0x0E300800 {                                       // across the lanes
        i64 opc = (w >> 12) & 31; i64 b = 8 << size; i64 n = (64 << q) / b;
        if opc == 3 || opc == 10 || opc == 26 || (opc == 27 && u == 0) {
            i64 acc = 0; i64 rb = b;
            for i in 0..n {
                i64 x = sm_lane(rn, i, b); i64 sx = sm_sx(x, b);
                if opc == 3 { if u == 0 { acc = acc + sx; } else { acc = acc + x; } rb = 2 * b; }
                else if opc == 27 { acc = acc + x; }
                else if i == 0 { acc = x; if u == 0 { acc = sx; } }
                else if opc == 10 { if u == 0 { if sx > acc { acc = sx; } } else if sm_ult(acc, x) { acc = x; } }
                else { if u == 0 { if sx < acc { acc = sx; } } else if sm_ult(x, acc) { acc = x; } }
            }
            sm_VL[rd] = acc & sm_ones(rb); sm_VH[rd] = 0; return true;
        }
        return false;
    }
    if (w & 0x9F200C00) == 0x0E200000 {                                       // three registers, different sizes (long and wide)
        i64 opc = (w >> 12) & 15; i64 b = 8 << size; if b > 32 { if !(opc == 14 && size == 3) { return false; } }
        if opc == 14 {                                                         // pmull: 8 bit to 16 bit lanes, or 64 bit to 128 bit
            if size == 0 { for i in 0..8 { i64 x = sm_lane(rn, i + 8 * q, 8); i64 y = sm_lane(rm, i + 8 * q, 8); i64 r = 0; for k in 0..8 { if ((y >> k) & 1) == 1 { r = r xor (x << k); } } sm_put(i, 16, r); } sm_vdone(rd, 1); return true; }
            if size == 3 { i64 x = sm_lane(rn, q, 64); i64 y = sm_lane(rm, q, 64); i64 lo = 0; i64 hi = 0; for k in 0..64 { if ((y >> k) & 1) == 1 { lo = lo xor (x << k); if k > 0 { hi = hi xor sm_lsr(x, 64 - k); } } } sm_VL[rd] = lo; sm_VH[rd] = hi; return true; }
            return false;
        }
        if !(opc <= 3 || opc == 5 || opc == 7 || opc == 8 || opc == 10 || opc == 12) { return false; }
        i64 h = 64 / b; i64 db = 2 * b;
        for i in 0..h {
            i64 xs = 0; i64 ys = 0;
            if opc == 1 || opc == 3 { xs = sm_lane(rn, i, db); if u == 0 { xs = sm_sx(xs, db); } }                // the wide operand Vn
            else { xs = sm_lane(rn, i + q * h, b); if u == 0 { xs = sm_sx(xs, b); } }
            ys = sm_lane(rm, i + q * h, b); if u == 0 { ys = sm_sx(ys, b); }
            i64 r = 0;
            if opc == 0 || opc == 1 { r = xs + ys; } else if opc == 2 || opc == 3 { r = xs - ys; }
            else if opc == 5 || opc == 7 { r = xs - ys; if r < 0 { r = 0 - r; } if opc == 5 { r = r + sm_lane(rd, i, db); } }
            else if opc == 8 { r = sm_lane(rd, i, db) + xs * ys; } else if opc == 10 { r = sm_lane(rd, i, db) - xs * ys; } else { r = xs * ys; }
            sm_put(i, db, r);
        }
        sm_vdone(rd, 1); return true;
    }
    if (w & 0xBFE08C00) == 0x0E000000 {                                       // tbl, tbx
        i64 len = ((w >> 13) & 3) + 1; i64 isx = (w >> 12) & 1; i64 n = 8 << q;
        if q == 1 { sm_vlo = 0; sm_vhi = 0; }
        if isx == 1 { sm_vlo = sm_VL[rd]; sm_vhi = sm_VH[rd]; }
        for i in 0..n {
            i64 idx = sm_lane(rm, i, 8); i64 r = 0;
            if idx < 16 * len { r = sm_lane((rn + idx / 16) & 31, idx % 16, 8); sm_put(i, 8, r); } else if isx == 0 { sm_put(i, 8, 0); }
        }
        sm_vdone(rd, q); return true;
    }
    if (w & 0x9F3E0C00) == 0x0E200800 {                                       // two-register misc, the rest: widening pair sums, compare with zero
        i64 opc = (w >> 12) & 31; i64 b = 8 << size; i64 n = (64 << q) / b;
        if opc == 2 || opc == 6 {                                              // saddlp / uaddlp, sadalp / uadalp
            if b > 32 { return false; }
            for i in 0..(n / 2) { i64 x = sm_lane(rn, 2 * i, b); i64 y = sm_lane(rn, 2 * i + 1, b); if u == 0 { x = sm_sx(x, b); y = sm_sx(y, b); } i64 r = x + y; if opc == 6 { r = r + sm_lane(rd, i, 2 * b); } sm_put(i, 2 * b, r); }
            sm_vdone(rd, q); return true;
        }
        if opc >= 8 && opc <= 10 {                                             // cmgt / cmge #0, cmeq / cmle #0, cmlt #0
            for i in 0..n { i64 sx = sm_sx(sm_lane(rn, i, b), b); bool t = false;
                if opc == 8 && u == 0 { t = sx > 0; } else if opc == 8 { t = sx >= 0; } else if opc == 9 && u == 0 { t = sx == 0; } else if opc == 9 { t = sx <= 0; } else if u == 0 { t = sx < 0; } else { return false; }
                i64 r = 0; if t { r = 0 - 1; } sm_put(i, b, r); }
            sm_vdone(rd, q); return true;
        }
    }
    return false;
}

// ---------------------------------------------------------------- NEON floating point, the rest: two-register (abs, neg, sqrt, convert, round, estimate, compare with zero), three-same (pairwise, compare, maxnm, recps, mulx), by element, across lanes, fcvtn / fcvtl, scalar faddp
// (frecpe and frsqrte give the exact 1/x and 1/sqrt(x), not the 8 bit estimate of a chip: a program that does the Newton steps (frecps, frsqrts) gets the right result)
double sm_h2d(i64 h) {
    i64 sg = (h >> 15) & 1; i64 e = (h >> 10) & 31; i64 m = h & 1023;
    if e == 31 { return Math::from_bits((sg << 63) | (2047 << 52) | (m << 42)); }
    if e == 0 { double v = (double)m * 5.960464477539063e-8; if sg == 1 { v = 0.0 - v; } return v; }
    return Math::from_bits((sg << 63) | ((e - 15 + 1023) << 52) | (m << 42));
}
i64 sm_d2h(double d) {                                                       // double to half float, round to nearest even
    i64 fb = sm_d_to_s(d) & 0xFFFFFFFF;
    i64 sg = (fb >> 31) & 1; i64 e = (fb >> 23) & 255; i64 m = fb & 0x7fffff; i64 hs = sg << 15;
    if e == 255 { if m == 0 { return hs | 0x7c00; } return hs | 0x7e00 | (m >> 13); }
    i64 ex = e - 127 + 15;
    if ex >= 31 { return hs | 0x7c00; }
    if ex <= 0 {
        i64 full = m | 0x800000; i64 sh = 14 - ex;
        if sh > 24 || e == 0 { return hs; }
        i64 h = sm_lsr(full, sh); i64 rem = full & ((1 << sh) - 1); i64 half = 1 << (sh - 1);
        if rem > half || (rem == half && (h & 1) == 1) { h = h + 1; }
        return hs | h;
    }
    i64 h = (ex << 10) | (m >> 13); i64 rem = m & 0x1fff;
    if rem > 4096 || (rem == 4096 && (h & 1) == 1) { h = h + 1; }
    return hs | h;
}
bool sm_do_vec4(i64 w) {
    i64 rd = w & 31; i64 rn = (w >> 5) & 31; i64 rm = (w >> 16) & 31;
    i64 q = (w >> 30) & 1; i64 u = (w >> 29) & 1; i64 a = (w >> 23) & 1; i64 sz = (w >> 22) & 1;
    sm_vlo = 0; sm_vhi = 0;
    if (w & 0xFFBFFC00) == 0x7E30D800 {                                       // faddp Sd / Dd, Vn.2S / 2D
        i64 b = 32 << sz;
        double r = sm_vf(sm_lane(rn, 0, b), b) + sm_vf(sm_lane(rn, 1, b), b);
        sm_VL[rd] = sm_vb(r, b) & sm_ones(b); sm_VH[rd] = 0; return true;
    }
    i64 b = 32 << sz; i64 n = (64 << q) / b;
    if (w & 0x9F3E0C00) == 0x0E200800 {                                       // two-register, floating point
        i64 opc = (w >> 12) & 31;
        if opc == 22 && u == 0 && a == 0 {                                    // fcvtn, fcvtn2: Vn.4S -> Vd.4H, Vn.2D -> Vd.2S
            i64 db = 16 << sz; i64 h = 64 / db;
            if q == 1 { sm_vlo = sm_VL[rd]; sm_vhi = sm_VH[rd]; }
            for i in 0..h { double x = sm_vf(sm_lane(rn, i, 2 * db), 2 * db); i64 v = 0; if db == 16 { v = sm_d2h(x); } else { v = sm_d_to_s(x) & 0xFFFFFFFF; } sm_put(i + q * h, db, v); }
            sm_vdone(rd, 1); if q == 0 { sm_VH[rd] = 0; }
            return true;
        }
        if opc == 23 && u == 0 && a == 0 {                                    // fcvtl, fcvtl2: Vn.4H -> Vd.4S, Vn.2S -> Vd.2D
            i64 sb = 16 << sz; i64 h = 64 / (2 * sb);
            for i in 0..(64 / sb / 2 * 2 / 2 + 0) { }
            i64 cnt = 64 / (2 * sb) * 1; cnt = 128 / (2 * sb);
            for i in 0..cnt { i64 e = sm_lane(rn, i + q * cnt, sb); double x = 0.0; if sb == 16 { x = sm_h2d(e); } else { x = sm_vf(e, 32); } sm_put(i, 2 * sb, sm_vb(x, 2 * sb)); }
            sm_vdone(rd, 1); h = h + 0; return true;
        }
        if opc == 22 && u == 1 && a == 0 && sz == 1 {                         // fcvtxn (round to odd is done as round to nearest: the last bit of the result may differ)
            i64 h = 2; if q == 1 { sm_vlo = sm_VL[rd]; sm_vhi = sm_VH[rd]; }
            for i in 0..h { sm_put(i + q * h, 32, sm_d_to_s(sm_vf(sm_lane(rn, i, 64), 64)) & 0xFFFFFFFF); }
            sm_vdone(rd, 1); if q == 0 { sm_VH[rd] = 0; }
            return true;
        }
        if sz == 1 && q == 0 { return false; }
        bool known = false; i64 sf = 0; if b == 64 { sf = 1; }
        for i in 0..n {
            i64 raw = sm_lane(rn, i, b); double x = sm_vf(raw, b); double r = 0.0; i64 ir = 0; bool isint = false; known = true;
            if opc == 15 && a == 1 { if u == 0 { r = x; if x < 0.0 || (x == 0.0 && (raw >> (b - 1)) == 1) { r = 0.0 - x; } } else { r = 0.0 - x; } if u == 0 { ir = raw & (sm_ones(b - 1)); isint = true; } else { ir = raw xor (1 << (b - 1)); isint = true; } }
            else if opc == 31 && u == 1 && a == 1 { r = Math::sqrt(x); }
            else if opc == 29 && a == 0 { isint = false; if u == 0 { r = (double)sm_sx(raw, b); } else if b == 64 && raw < 0 { r = 2.0 * (double)(sm_lsr(raw, 1) | (raw & 1)); } else { r = (double)raw; } }
            else if opc == 26 || opc == 27 || (opc == 28 && a == 0) {                      // fcvtn, fcvtp (26), fcvtm, fcvtz (27), fcvta (28): round, then to an integer, saturating
                double t = x;
                if opc == 26 && a == 0 { t = sm_fround_even(x); } else if opc == 26 { t = sm_fceil(x); } else if opc == 27 && a == 0 { t = sm_ffloor(x); } else if opc == 27 { t = sm_ftrunc(x); } else { t = sm_fround_away(x); }
                ir = sm_f_to_int(t, sf, u == 1); isint = true;
            }
            else if opc == 24 || opc == 25 {
                if u == 0 && a == 0 && opc == 24 { r = sm_fround_even(x); } else if u == 0 && a == 0 { r = sm_ffloor(x); }
                else if u == 0 && a == 1 && opc == 24 { r = sm_fceil(x); } else if u == 0 && a == 1 { r = sm_ftrunc(x); }
                else if u == 1 && a == 0 && opc == 24 { r = sm_fround_away(x); } else if u == 1 { r = sm_fround_even(x); }
            }
            else if opc == 29 && a == 1 && u == 0 { r = 1.0 / x; }
            else if opc == 29 && a == 1 && u == 1 { r = 1.0 / Math::sqrt(x); }
            else if opc >= 12 && opc <= 14 && a == 1 {                         // compare with 0.0: 12 gt / ge, 13 eq / le, 14 lt
                bool t = false;
                if opc == 12 && u == 0 { t = x > 0.0; } else if opc == 12 { t = x >= 0.0; } else if opc == 13 && u == 0 { t = x == 0.0; } else if opc == 13 { t = x <= 0.0; } else if u == 0 { t = x < 0.0; } else { return false; }
                if t { ir = 0 - 1; } isint = true;
            }
            else { known = false; return false; }
            if isint { sm_put(i, b, ir); } else { sm_put(i, b, sm_vb(r, b)); }
        }
        sm_vdone(rd, q); return known;
    }
    if (w & 0x9F200400) == 0x0E200400 {                                       // three-same, floating point (the opcodes of the older code are done earlier)
        i64 opc = (w >> 11) & 31;
        if opc < 24 { return false; }
        if opc == 26 && u == 1 && a == 0 {                                     // faddp
            if sz == 1 && q == 0 { return false; }
        for i in 0..n { i64 j = i; i64 src = rn; if i >= n / 2 { j = i - n / 2; src = rm; } sm_put(i, b, sm_vb(sm_vf(sm_lane(src, 2 * j, b), b) + sm_vf(sm_lane(src, 2 * j + 1, b), b), b)); }
            sm_vdone(rd, q); return true;
        }
        if opc == 30 && u == 1 {                                               // fmaxp (a = 0), fminp (a = 1)
            for i in 0..n { i64 j = i; i64 src = rn; if i >= n / 2 { j = i - n / 2; src = rm; } double x = sm_vf(sm_lane(src, 2 * j, b), b); double y = sm_vf(sm_lane(src, 2 * j + 1, b), b); double r = x; if a == 0 { if y > x { r = y; } } else { if y < x { r = y; } } sm_put(i, b, sm_vb(r, b)); }
            sm_vdone(rd, q); return true;
        }
        for i in 0..n {
            double x = sm_vf(sm_lane(rn, i, b), b); double y = sm_vf(sm_lane(rm, i, b), b); double r = 0.0; i64 ir = 0; bool isint = false; bool isnan = x != x || y != y;
            if opc == 24 && u == 0 { if x != x { r = y; } else if y != y { r = x; } else if a == 0 { r = x; if y > x { r = y; } } else { r = x; if y < x { r = y; } } }
            else if opc == 28 && u == 0 && a == 0 { if !isnan && x == y { ir = 0 - 1; } isint = true; }
            else if opc == 28 && u == 1 && a == 0 { if !isnan && x >= y { ir = 0 - 1; } isint = true; }
            else if opc == 28 && u == 1 && a == 1 { if !isnan && x > y { ir = 0 - 1; } isint = true; }
            else if (opc == 29 && u == 1) { double ax = x; if ax < 0.0 { ax = 0.0 - ax; } double ay = y; if ay < 0.0 { ay = 0.0 - ay; } if a == 0 { if !isnan && ax >= ay { ir = 0 - 1; } } else { if !isnan && ax > ay { ir = 0 - 1; } } isint = true; }
            else if opc == 31 && u == 0 && a == 0 { r = 2.0 - x * y; }
            else if opc == 31 && u == 0 && a == 1 { r = (3.0 - x * y) / 2.0; }
            else if opc == 27 && u == 0 && a == 0 { r = x * y; }
            else { return false; }
            if isint { sm_put(i, b, ir); } else { sm_put(i, b, sm_vb(r, b)); }
        }
        sm_vdone(rd, q); return true;
    }
    if (w & 0x9F000400) == 0x0F000000 && sz >= 0 && ((w >> 22) & 3) >= 2 {   // by element: fmla, fmls, fmul, fmulx
        i64 opc = (w >> 12) & 15; i64 size = (w >> 22) & 3;
        if !(opc == 1 || opc == 5 || opc == 9) { return false; }
        i64 bb = 32; i64 idx = (((w >> 11) & 1) << 1) | ((w >> 21) & 1); if size == 3 { bb = 64; idx = (w >> 11) & 1; }
        i64 rmm = ((w >> 20) & 1) << 4 | rm; if size != 3 { rmm = (((w >> 20) & 1) << 4) | (rm & 15); }
        double y = sm_vf(sm_lane(rmm & 31, idx, bb), bb);
        i64 nn = (64 << q) / bb; if bb == 64 && q == 0 { return false; }
        for i in 0..nn {
            double x = sm_vf(sm_lane(rn, i, bb), bb); double r = x * y;
            if opc == 1 { r = sm_vf(sm_lane(rd, i, bb), bb) + x * y; } else if opc == 5 { r = sm_vf(sm_lane(rd, i, bb), bb) - x * y; }
            sm_put(i, bb, sm_vb(r, bb));
        }
        sm_vdone(rd, q); return true;
    }
    if (w & 0x9F3E0C00) == 0x0E300800 {                                       // fmaxv, fminv, fmaxnmv, fminnmv (4S only)
        i64 opc = (w >> 12) & 31;
        if !(u == 1 && (opc == 15 || opc == 12) && sz == 0 && q == 1) { return false; }
        double acc = sm_vf(sm_lane(rn, 0, 32), 32);
        for i in 1..4 { double x = sm_vf(sm_lane(rn, i, 32), 32); if a == 0 { if x > acc || acc != acc { acc = x; } } else { if x < acc || acc != acc { acc = x; } } }
        sm_VL[rd] = sm_vb(acc, 32) & 0xFFFFFFFF; sm_VH[rd] = 0; return true;
    }
    return false;
}

void sm_step() {
    if sm_sysmode { if sm_check_irq() { sm_pc = sm_next_pc; } }
    i64 w = 0;
    if sm_sysmode {
        w = sm_fetch(sm_pc);
        if sm_aborted { sm_aborted = false; sm_pc = sm_next_pc; return; }
    } else { w = sm_ld(sm_pc, 4); }
    sm_next_pc = sm_pc + 4;
    sm_icount += 1;
    if sm_s86_count { sm_skinds[sm_a64_kind(w)] += 1; }
    i64 op0 = (w >> 25) & 15;
    if (op0 >> 1) == 4 {                                // 100x: data processing, immediate
        i64 opi = (w >> 23) & 7;
        if opi <= 1 { sm_do_pcrel(w); }
        else if opi == 2 { sm_do_addsub_imm(w); }
        else if opi == 4 { sm_do_logic_imm(w); }
        else if opi == 5 { sm_do_movewide(w); }
        else if opi == 6 { sm_do_bitfield(w); }
        else if opi == 7 { sm_do_extract(w); }
        else { sm_bad(w, "immediate"); }
    }
    else if (op0 >> 1) == 5 { sm_do_branch_misc(w); }      // 101x: branches and system
    else if (op0 & 5) == 4 { sm_do_loadstore(w); }         // x1x0: loads and stores
    else if (op0 & 7) == 5 { sm_do_dp_register(w); }       // x101: data processing, register
    else if (w & 0x7E000000) == 0x1E000000 { sm_do_fp(w); }                  // scalar floating point
    else if !sm_do_vec(w) { if !sm_do_vec2(w) { if !sm_do_vec3(w) { if !sm_do_vec4(w) { sm_bad(w, "vector instruction"); } } } }
    if sm_aborted { sm_aborted = false; }                       // a failed access: next_pc is the vector (the instruction is tried again after eret)
    if sm_s86_broke { return; }                              // pc stays on the instruction that failed
    sm_pc = sm_next_pc;
}

// ---------------------------------------------------------------- the ELF program
i64 sm_rd32(char^ b, i64 at) { return (b[at] & 255) | ((b[at + 1] & 255) << 8) | ((b[at + 2] & 255) << 16) | ((b[at + 3] & 255) << 24); }
i64 sm_rd64(char^ b, i64 at) { return sm_rd32(b, at) | (sm_rd32(b, at + 4) << 32); }


// the kinds of instructions in words
String sm_kind_name(i64 k) {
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

// the kind of an arm64 instruction word
i64 sm_a64_kind(i64 insn) {
    i64 g = (insn >> 25) & 15;
    i64 rdz = 0;
    if (insn & 31) == 31 { rdz = 1; }
    if g == 10 || g == 11 {
        if (insn & 0xfc000000) == 0x94000000 { return 12; }
        if (insn & 0xfc000000) == 0x14000000 { return 11; }
        if (insn & 0xff000010) == 0x54000000 || (insn & 0x7e000000) == 0x34000000 || (insn & 0x7e000000) == 0x36000000 { return 10; }
        if (insn & 0xfffffc1f) == 0xd65f0000 { return 13; }
        if (insn & 0xfffffc1f) == 0xd63f0000 { return 12; }
        if (insn & 0xfffffc1f) == 0xd61f0000 { return 11; }
        if (insn & 0xffe0001f) == 0xd4000001 { return 14; }
        if insn == 0xd503201f { return 19; }
        return 18;
    }
    if g == 8 || g == 9 {
        if (insn & 0x1f000000) == 0x11000000 { if rdz == 1 && ((insn >> 29) & 1) == 1 { return 3; } return 2; }
        if (insn & 0x1f800000) == 0x12800000 { return 8; }
        if (insn & 0x1f800000) == 0x12000000 { return 4; }
        if (insn & 0x1f800000) == 0x13000000 || (insn & 0x1f800000) == 0x13800000 { return 5; }
        if (insn & 0x1f000000) == 0x10000000 { return 9; }
        return 18;
    }
    if g == 5 || g == 13 {
        if (insn & 0x1f000000) == 0x0b000000 { if rdz == 1 && ((insn >> 29) & 1) == 1 { return 3; } return 2; }
        if (insn & 0x1f000000) == 0x0a000000 { if ((insn >> 29) & 3) == 1 && ((insn >> 5) & 31) == 31 { return 8; } return 4; }
        if (insn & 0x1f000000) == 0x1b000000 { return 6; }
        if (insn & 0x5fe00000) == 0x1ac00000 { i64 op = (insn >> 10) & 63; if op == 2 || op == 3 { return 7; } return 5; }
        if (insn & 0x1fe00000) == 0x1a800000 { return 15; }
        if (insn & 0x1fe00000) == 0x1a400000 { return 3; }
        return 18;
    }
    if g == 4 || g == 6 || g == 12 || g == 14 {
        if ((insn >> 26) & 1) == 1 { return 17; }
        if (insn & 0x3b000000) == 0x18000000 { return 0; }
        if (insn & 0x3a000000) == 0x28000000 { if ((insn >> 22) & 1) == 1 { return 0; } return 1; }
        if ((insn >> 22) & 3) == 0 { return 1; }
        return 0;
    }
    return 17;
}


// ================================================================ the interface: struct Simu
i64[] sm_breaks;
String sm_path;
String[] sm_argv;
i64 sm_ram_wanted;
bool sm_ready;
bool sm_want_board;

void sm_clear() {
    sm_reg_start = arr(16); sm_reg_size = arr(16); sm_reg_host = arr(16);
    sm_last_reg = 0;
    for i in 0..32 { sm_X[i] = 0; sm_VL[i] = 0; sm_VH[i] = 0; }
    sm_pc = 0; sm_next_pc = 0; sm_sp = 0; sm_fn = 0; sm_fz = 0; sm_fc = 0; sm_fv = 0;
    sm_done = 0; sm_exit_code = 0; sm_icount = 0; sm_tpidr = 0; sm_excl_addr = 0;
    sm_sysmode = false; sm_el = 0; sm_sp_el0 = 0; sm_sp_el1 = 0; sm_vbar = 0; sm_elr = 0; sm_spsr = 0; sm_esr = 0; sm_far = 0; sm_sctlr = 0; sm_tpidr_el1 = 0; sm_daif = 0;
    sm_gicd_ctlr = 0; sm_gicc_ctlr = 0; sm_gicc_pmr = 0; sm_gicc_bpr = 0; sm_gic_enable = 0; sm_gic_active = 0; sm_gic_pend = 0; sm_timer_ctl = 0; sm_timer_cmp = 0; sm_ttbr0 = 0; sm_ttbr1 = 0; sm_tcr = 0; sm_mair = 0; sm_aborted = false; sm_rx_have = false; sm_rx_has_pending = false;
    sm_fb_addr = 0; sm_fb_flushes = 0; sm_disk_fd = 0 - 1; sm_disk_sectors = 0; sm_kshift = 0; sm_max_steps = 0;
    sm_s86_broke = false;
    for i in 0..20 { sm_skinds[i] = 0; }
}

// read sm_path into a fresh machine: "" or what is wrong
String sm_load_now() {
    sm_ready = false;
    sm_clear();
    String path = sm_path + "";
    Result<i64, Error> sz = Fs::size(path + "");
    if !sz.is_ok() { return "cannot read " + path; }
    i64 fsize = sz.take();
    char^ file = (char^)Mem::alloc(fsize + 80);
    Mem::set(file, 0, fsize + 80);
    i64 fd = Sys::open_read(path.c());
    i64 got = 0;
    while got < fsize { i64 n = Sys::read(fd, file + got, fsize - got); if n <= 0 { break; } got += n; }
    Sys::close(fd);
    String wrong = sm_place(file, fsize);
    Mem::free(file);
    if wrong.len == 0 { sm_ready = true; }
    return wrong;
}

String sm_place(char^ file, i64 fsize) {
    bool elf = fsize >= 64 && file[0] == 127 && file[1] == 'E' && file[2] == 'L' && file[3] == 'F';
    if fsize >= 64 && file[0] == 'M' && file[1] == 'Z' { return sm_path + " is a Windows program (PE): the prompt loads ARM64 programs only; run it with  simucli run " + sm_path; }
    if !elf { return sm_path + " is not a program (ELF)"; }
    i64 machine = (file[18] & 255) | ((file[19] & 255) << 8);
    if machine == 62 { return "this is an x86-64 program: the prompt loads ARM64 programs only; run it with  simucli run FILE"; }
    if machine != 183 || file[4] != 2 { return "this is not an ARM64 (64-bit) program"; }
    i64 etype = (file[16] & 255) | ((file[17] & 255) << 8);
    if etype != 2 { return "this program is dynamic (it needs a loader and libraries); static programs run"; }
    i64 entry = sm_rd64(file, 24);
    // a bare program of `#target virt` lives in the RAM of the machine at 1 GB; a raw kernel may be linked low: its host says so (force_board)
    sm_is_board = sm_want_board || entry >= 0x40000000;
    i64 phoff = sm_rd64(file, 32);
    i64 phentsize = (file[54] & 255) | ((file[55] & 255) << 8);
    i64 phnum = (file[56] & 255) | ((file[57] & 255) << 8);
    i64 top = 0;
    i64 ram_end = 0;                                       // the empty machine: its RAM is made first, and what the program has there is copied into it
    if sm_is_board {
        sm_ram_mb = sm_ram_wanted;
        sm_add_ram(0x40000000, sm_ram_mb * 1048576);
        ram_end = 0x40000000 + sm_ram_mb * 1048576;
    }
    for i in 0..phnum {
        i64 ph = phoff + i * phentsize;
        if ph < 0 || ph + 56 > fsize { break; }
        if sm_rd32(file, ph) != 1 { continue; }                       // PT_LOAD
        i64 off = sm_rd64(file, ph + 8);
        i64 vaddr = sm_rd64(file, ph + 16);
        i64 filesz = sm_rd64(file, ph + 32);
        i64 memsz = sm_rd64(file, ph + 40);
        if off < 0 || filesz < 0 || off + filesz > fsize || memsz < filesz || memsz > 1073741824 { return "the program file is damaged"; }
        i64 start = vaddr & ~4095;
        i64 end = (vaddr + memsz + 4095) & ~4095;
        bool in_ram = sm_is_board && start >= 0x40000000 && end <= ram_end;          // two places for one address would split the memory in two
        if sm_is_board && !in_ram && start < ram_end && end > 0x40000000 { return "the program does not fit in the RAM of the machine (" + stg(sm_ram_mb) + " MB): set a larger one"; }
        if !in_ram { sm_add_region(start, end - start); }
        if filesz > 0 { Mem::copy((char^)sm_host_of(vaddr, filesz), file + off, filesz); }
        if end > top { top = end; }
    }
    sm_brk_base = top + 65536;
    sm_brk_now = sm_brk_base;
    sm_brk_end = sm_brk_base + 4194304;
    if !sm_is_board { sm_add_region(sm_brk_base, 4194304); }          // an empty machine has no system calls that grow the data
    sm_next_map = 1073741824;
    i64 stack_top = 2147352576;
    i64 stack_size = 8388608;
    if sm_is_board && ram_end > stack_top - stack_size { stack_top = ram_end; }          // a very large RAM reaches there: the first stack is its top
    else { sm_add_region(stack_top - stack_size, stack_size); }
    if sm_is_board {                                       // the empty machine: the kernel starts at EL1, no arguments
        sm_sysmode = true;
        sm_tlb = (i64^)Mem::alloc(8 * 192);
        sm_tlb_flush();
        sm_el = 1;
        sm_sp_el1 = stack_top - 4096;
        sm_sp = sm_sp_el1;
        sm_pc = entry;
        return "";
    }
    i64 na = sm_argv.len;                                  // a Linux program: the arguments and the environment on the stack
    i64 strs = stack_top - 65536;
    i64 n_env = 0;
    while Sys::arg(Sys::argc() + 1 + n_env) != null { n_env += 1; }
    i64 words = 1 + na + 1 + n_env + 1;
    i64 sp0 = (strs - words * 8 - 4096) & ~15;
    i64 at = sp0;
    sm_st(at, 8, na);
    at += 8;
    i64 sp_str = strs;
    for i in 0..na {
        String a = sm_argv[i] + "";
        sm_st(at, 8, sp_str);
        at += 8;
        Mem::copy((char^)sm_host_of(sp_str, a.len + 1), a.c(), a.len + 1);
        sp_str += (a.len + 8) & ~7;
    }
    sm_st(at, 8, 0);
    at += 8;
    for i in 0..n_env {
        char^ e = Sys::arg(Sys::argc() + 1 + i);
        i64 len = 0;
        while e[len] != 0 { len += 1; }
        sm_st(at, 8, sp_str);
        at += 8;
        Mem::copy((char^)sm_host_of(sp_str, len + 1), e, len + 1);
        sp_str += (len + 8) & ~7;
    }
    sm_st(at, 8, 0);
    sm_sp = sp0;
    sm_pc = entry;
    return "";
}

struct Simu {
    static String version() { return "0.2.0"; }

    // call once at the start of your program
    static fnv init() {
        sm_X = (i64^)Mem::alloc(8 * 32);
        sm_VL = (i64^)Mem::alloc(8 * 32);
        sm_VH = (i64^)Mem::alloc(8 * 32);
        sm_breaks = arr(8);
        sm_argv = arr(8);
        sm_s86_stay = true;                       // a fault stops the machine, not your program
    }

    // load a static ARM64 program; args are what a Linux program receives; ram_mb is the memory of an empty machine. "" or what is wrong
    static String load(String path, String[] args, i64 ram_mb) {
        sm_path = path + "";
        sm_argv = arr(8);
        for i in 0..args.len { sm_argv.push(args[i] + ""); }
        if ram_mb < 1 || ram_mb > 1024 { ram_mb = 64; }
        sm_ram_wanted = ram_mb;
        return sm_load_now();
    }
    static fnv force_board(bool on) { sm_want_board = on; }       // before load: run it on the empty machine even when it is linked low
    static String reload() { return sm_load_now(); }              // start the same program again
    static bool loaded() { return sm_ready; }
    static bool board() { return sm_is_board; }                   // an empty machine (#target), else a Linux program

    // one instruction; false when the machine has stopped
    static bool step() {
        if !sm_ready || sm_done != 0 { return false; }
        sm_step();
        return sm_done == 0;
    }
    // run to the end (0), to a break point (1) or for `limit` instructions (2; 0: no limit)
    static i64 run(i64 limit) {
        if !sm_ready { return 0; }
        i64 start = sm_icount;
        if sm_is_board { sm_tty_raw_on(); }
        i64 why = 0;
        std_sig_seen[2] = 0;
        Signal::watch(2);                                         // Ctrl-C stops the run (it does not end simucli)
        if sm_breaks.len == 0 && limit == 0 {
            while sm_done == 0 {
                sm_step();
                if (sm_icount & 1023) == 0 && std_sig_seen[2] == 1 { why = 3; break; }
            }
        } else {
            while sm_done == 0 {
                if (sm_icount & 1023) == 0 && std_sig_seen[2] == 1 { why = 3; break; }
                if sm_icount > start && sm_breaks.len > 0 && Simu::is_break(sm_pc) { why = 1; break; }
                sm_step();
                if limit > 0 && sm_icount - start >= limit && sm_done == 0 { why = 2; break; }
            }
        }
        Signal::restore(2);
        sm_tty_restore();
        if sm_is_board { sm_gfx_end(); }
        return why;
    }
    static bool ended() { return sm_done != 0; }
    static bool faulted() { return sm_s86_broke; }                // stopped by a bad address or an instruction that is not simulated
    static i64 exit_code() { return sm_exit_code; }
    static i64 count() { return sm_icount; }                      // instructions run since load

    static fnv add_break(i64 address) { sm_breaks.push(address); }
    static fnv clear_breaks() { sm_breaks = arr(8); }
    static i64 breaks() { return sm_breaks.len; }
    static i64 break_at(i64 i) { return sm_breaks[i]; }
    static bool is_break(i64 address) {
        for i in 0..sm_breaks.len { if sm_breaks[i] == address { return true; } }
        return false;
    }

    // the registers
    static i64 pc() { return sm_pc; }
    static i64 sp() { return sm_sp; }
    static i64 reg(i64 i) { if i < 0 || i > 30 { return 0; } return sm_X[i]; }
    static fnv set_reg(i64 i, i64 v) { if i >= 0 && i <= 30 { sm_X[i] = v; } }
    static fnv set_pc(i64 v) { sm_pc = v; }
    static i64 flag_n() { return sm_fn; }
    static i64 flag_z() { return sm_fz; }
    static i64 flag_c() { return sm_fc; }
    static i64 flag_v() { return sm_fv; }
    static i64 level() { return sm_el; }                          // the exception level of the empty machine
    static i64 vbar() { return sm_vbar; }

    // the memory (physical addresses; -1: there is no memory there)
    static i64 byte(i64 address) {
        i64 h = sm_host_of(address, 1);
        if h == 0 { return 0 - 1; }
        char^ c = (char^)h;
        return c[0] & 255;
    }
    static bool set_byte(i64 address, i64 v) {
        i64 h = sm_host_of(address, 1);
        if h == 0 { return false; }
        char^ c = (char^)h;
        c[0] = (char)(v & 255);
        return true;
    }
    // the instruction word at an address, -1 when it cannot be read (the MMU is on, or no memory)
    static i64 word(i64 address) {
        if sm_mmu_on() { return 0 - 1; }
        i64 h = sm_host_of(address, 4);
        if h == 0 { return 0 - 1; }
        u32^ p = (u32^)h;
        return (i64)p[0];
    }

    // what the program does: kinds of instructions
    static fnv count_kinds(bool on) { sm_s86_count = on; }
    static i64 kinds() { return 20; }
    static i64 kind_of(i64 word) { return sm_a64_kind(word); }
    static String kind_name(i64 kind) { return sm_kind_name(kind); }
    static i64 kind_count(i64 kind) { if kind < 0 || kind >= 20 { return 0; } return sm_skinds[kind]; }

    static String hex(i64 v) { return sm_hex(v); }                // 16 hex digits
}
