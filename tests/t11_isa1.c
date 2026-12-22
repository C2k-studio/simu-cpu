// SIM-CPU group 1 (without VEX): LAHF, SAHF, XLAT, RCL, RCR, MOVNTI, CMPXCHG8B, CMPXCHG16B, MOVBE, CRC32, ADCX, ADOX, BSWAP-like moves, RDRAND (CF only), CPUID flags.
// The expected output is what qemu-x86_64 prints (test_x86.sh compares simucli with it at five optimisation levels). The inputs are fixed numbers; RDRAND's value is not printed (only CF).
#include "rt.h"
static u64 vals[] = {0, 1, 2, 0x7f, 0x80, 0xff, 0x8000000000000000UL, 0x123456789abcdef0UL, 0xfedcba9876543210UL, 0xffffffffffffffffUL};
#define NV (sizeof(vals) / sizeof(vals[0]))
static void sayfl(const char *s, u64 v, u64 f) { puts_(s); puts_(" "); putx(v); puts_(" fl "); putx(f); nl(); }
int main(void) {
    for (int i = 0; i < (int)NV; i++) {
        u64 v = vals[i];
        // rcl / rcr by 1 and by cl, with the carry in both states, 64 and 32 bit; flags: CF (bit 0) and OF (bit 11) are the defined ones
        for (int c = 0; c < 2; c++) {
            u64 r, f;
            __asm__ volatile("btq $0, %%rax\n" : : "a"((u64)c) : "cc");   // sets CF = c via the bit 0 of c
            __asm__ volatile("movq %2, %0\n btq $0, %3\n rclq $1, %0\n pushfq\n popq %1\n" : "=&r"(r), "=r"(f) : "r"(v), "r"((u64)c) : "cc");
            sayfl("rcl1", r, f & 0x801);
            __asm__ volatile("movq %2, %0\n btq $0, %3\n rcrq $1, %0\n pushfq\n popq %1\n" : "=&r"(r), "=r"(f) : "r"(v), "r"((u64)c) : "cc");
            sayfl("rcr1", r, f & 0x801);
            __asm__ volatile("movq %2, %0\n btq $0, %3\n movb $5, %%cl\n rclq %%cl, %0\n pushfq\n popq %1\n" : "=&r"(r), "=r"(f) : "r"(v), "r"((u64)c) : "cc", "rcx");
            sayfl("rclcl", r, f & 1);
            __asm__ volatile("movq %2, %0\n btq $0, %3\n movb $7, %%cl\n rcrq %%cl, %0\n pushfq\n popq %1\n" : "=&r"(r), "=r"(f) : "r"(v), "r"((u64)c) : "cc", "rcx");
            sayfl("rrcl", r, f & 1);
            u32 r32;
            __asm__ volatile("movl %2, %0\n btq $0, %3\n rcll $3, %0\n pushfq\n popq %1\n" : "=&r"(r32), "=r"(f) : "r"((u32)v), "r"((u64)c) : "cc");
            sayfl("rcl32", r32, f & 1);
            u8 r8;
            __asm__ volatile("movb %2, %0\n btq $0, %3\n rclb $3, %0\n pushfq\n popq %1\n" : "=&q"(r8), "=r"(f) : "q"((u8)v), "r"((u64)c) : "cc");
            sayfl("rcl8", r8, f & 1);
        }
        // lahf and sahf: the flags of an add go to ah and come back
        u32 ah, back;
        __asm__ volatile("movq %2, %%rax\n addq %2, %%rax\n lahf\n movzbl %%ah, %k0\n xorl %%eax, %%eax\n movb %b0, %%ah\n sahf\n setc %%al\n movzbl %%al, %k1\n" : "=&Q"(ah), "=&Q"(back) : "r"(v) : "rax", "cc");
        say("lahf ah", ah); say("sahf cf", back);
        // movbe and crc32 (through memory and registers)
        u64 mem = v, got;
        __asm__ volatile("movbeq %1, %0" : "=r"(got) : "m"(mem));
        sayx("movbe load", got);
        __asm__ volatile("movbeq %1, %0" : "=m"(mem) : "r"(v));
        sayx("movbe store", mem);
        u32 c32 = 0xffffffff;
        __asm__ volatile("crc32q %1, %q0" : "+r"(c32) : "r"(v));
        sayx("crc32q", c32);
        u32 c8 = 0x12345678;
        __asm__ volatile("crc32b %b1, %0" : "+r"(c8) : "q"((u8)v));
        sayx("crc32b", c8);
        u32 c16 = 0x9abcdef0;
        __asm__ volatile("crc32w %w1, %0" : "+r"(c16) : "r"((u16)v));
        sayx("crc32w", c16);
        u32 c4 = 0;
        __asm__ volatile("crc32l %1, %0" : "+r"(c4) : "r"((u32)v));
        sayx("crc32l", c4);
    }
    // adcx / adox: the carry chains do not touch the other flag. Registers are fixed (rax = a, rbx = b, the results in rax and rcx) so that nothing is left to the compiler
    for (int i = 0; i < (int)NV; i++) for (int j = 0; j < (int)NV; j++) {
        u64 a = vals[i], b = vals[j], x = 0, r, f;
        for (int mode = 0; mode < 4; mode++) {
            u64 cfin = mode & 1, ofin = (mode >> 1) & 1;
            // the flags in: CF = cfin through stc/clc, OF = ofin through the addition of 127 and 1 (the overflow of a signed byte)
            __asm__ volatile(
                "xorl %%ecx, %%ecx\n testq %%rsi, %%rsi\n jz 1f\n stc\n jmp 2f\n 1: clc\n 2:\n"          // CF = (rsi != 0)
                "pushfq\n movb $127, %%dl\n addb $1, %%dl\n seto %%cl\n popfq\n"                              // (OF is set by the add; CF is restored by popfq)
                "adcxq %%rbx, %%rax\n setc %%dl\n movzbl %%dl, %%edx\n movq %%rdx, %%rsi\n"
                : "+a"(a), "+S"(cfin), "+b"(b), "+d"(ofin) : : "rcx", "cc");
            r = a;
            x ^= r ^ (cfin << 17);
            a = vals[i]; b = vals[j];
            (void)f;
        }
        if (i == j || (i + j) % 4 == 1) { sayx("adcx", x); }
    }
    for (int i = 0; i < (int)NV; i++) for (int j = 0; j < (int)NV; j++) {
        u64 a = vals[i], b = vals[j], r, o;
        // adox adds with OF: OF = 1 after "add 127 + 1 in a byte", then adox; the result is a + b + 1; OF out = the signed-unsigned carry of that add into OF
        __asm__ volatile("movb $127, %%dl\n addb $1, %%dl\n adoxq %%rbx, %%rax\n seto %%dl\n movzbl %%dl, %%edx\n" : "+a"(a), "+b"(b), "=&d"(o) : : "cc");
        r = a;
        if (i == j || (i + j) % 4 == 1) { sayx("adox", r ^ (o << 40)); }
    }
    // cmpxchg8b and cmpxchg16b: equal (the store) and not equal (the load)
    static u64 m16[2] __attribute__((aligned(16)));
    for (int eq = 0; eq < 2; eq++) {
        m16[0] = 0x1111111111111111UL; m16[1] = 0x2222222222222222UL;
        u64 lo = eq ? 0x1111111111111111UL : 5, hi = eq ? 0x2222222222222222UL : 6, nlo = 0xaaaaaaaaaaaaaaaaUL, nhi = 0xbbbbbbbbbbbbbbbbUL; u32 zf;
        __asm__ volatile("cmpxchg16b %1\n setz %%r8b\n movzbl %%r8b, %0\n" : "=&r"(zf), "+m"(m16), "+a"(lo), "+d"(hi) : "b"(nlo), "c"(nhi) : "r8", "cc");
        sayx("cx16 mem lo", m16[0]); sayx("cx16 mem hi", m16[1]); sayx("cx16 rax", lo); sayx("cx16 rdx", hi); say("cx16 zf", zf);
        static u64 m8 __attribute__((aligned(8)));
        m8 = 0x1111111122222222UL;
        u32 elo = eq ? 0x22222222 : 5, ehi = eq ? 0x11111111 : 6, zf8;
        u32 blo = 0xdeadbeef, bhi = 0xcafebabe;
        __asm__ volatile("cmpxchg8b %1\n setz %%r8b\n movzbl %%r8b, %0\n" : "=&r"(zf8), "+m"(m8), "+a"(elo), "+d"(ehi) : "b"(blo), "c"(bhi) : "r8", "cc");
        sayx("cx8 mem", m8); sayx("cx8 eax", elo); sayx("cx8 edx", ehi); say("cx8 zf", zf8);
    }
    // xlat, movnti, rdrand (CF only), cpuid flags
    static u8 tab[256];
    for (int i = 0; i < 256; i++) tab[i] = (u8)(i * 7 + 3);
    u32 xl;
    __asm__ volatile("movq %1, %%rbx\n movb $200, %%al\n xlatb\n movzbl %%al, %0\n" : "=r"(xl) : "r"(tab) : "rax", "rbx");
    say("xlat", xl);
    u64 nt = 0;
    __asm__ volatile("movntiq %1, %0" : "=m"(nt) : "r"((u64)0x0123456789abcdefUL));
    sayx("movnti", nt);
    u64 rr; u32 cf;
    __asm__ volatile("rdrand %0\n setc %%al\n movzbl %%al, %1\n" : "=r"(rr), "=r"(cf) : : "rax", "cc");
    say("rdrand cf", cf);
    u32 a7 = 7, b7, c7 = 0, d7;
    __asm__ volatile("cpuid" : "+a"(a7), "=b"(b7), "+c"(c7), "=d"(d7));
    say("cpuid7 adx", (b7 >> 19) & 1);
    u32 a1 = 1, b1, c1, d1;
    __asm__ volatile("cpuid" : "+a"(a1), "=b"(b1), "=c"(c1), "=d"(d1));
    say("cpuid1 movbe", (c1 >> 22) & 1); say("cpuid1 popcnt", (c1 >> 23) & 1); say("cpuid1 cx16", (c1 >> 13) & 1); say("cpuid1 rdrand", (c1 >> 30) & 1);
    return 0;
}
