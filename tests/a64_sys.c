// ARM64 system registers of a user program: nzcv (read and write), fpcr / fpsr (kept), tpidr_el0 (is not changed by a write to another register: it was, before), cntfrq_el0, cntvct_el0 (grows), dczid_el0, id_aa64isar0_el1 bits.
// Expected values: the manual (the NZCV register is bits 31..28; msr of a value sets the flags; cset reads them).
typedef unsigned long u64;
static void wr(const char *s, long n) { register long x0 __asm__("x0") = 1; register const char *x1 __asm__("x1") = s; register long x2 __asm__("x2") = n; register long x8 __asm__("x8") = 64; __asm__ volatile("svc #0" : "+r"(x0) : "r"(x1), "r"(x2), "r"(x8) : "memory"); }
static void out(const char *s) { long n = 0; while (s[n]) n++; wr(s, n); }
static void num(long v) { char b[24]; int i = 23; b[i] = 0; if (v == 0) b[--i] = '0'; while (v > 0) { b[--i] = '0' + v % 10; v /= 10; } out(b + i); }
static int n_run, n_bad;
static void chk(const char *name, u64 got, u64 want) { n_run++; if (got != want) { n_bad++; out("FAIL "); out(name); out(" got "); num(got); out(" want "); num(want); out("\n"); } }
int main(void) {
    u64 v, r;
    __asm__ volatile("msr nzcv, %1\n mrs %0, nzcv" : "=r"(r) : "r"(0xA0000000UL)); chk("nzcv roundtrip", r, 0xA0000000UL);
    __asm__ volatile("msr nzcv, %1\n cset %0, mi" : "=r"(r) : "r"(0x80000000UL) : "cc"); chk("N set: mi", r, 1);
    __asm__ volatile("msr nzcv, %1\n cset %0, eq" : "=r"(r) : "r"(0x80000000UL) : "cc"); chk("Z clear: eq", r, 0);
    __asm__ volatile("msr nzcv, %1\n cset %0, eq" : "=r"(r) : "r"(0x40000000UL) : "cc"); chk("Z set: eq", r, 1);
    __asm__ volatile("msr nzcv, %1\n cset %0, hs" : "=r"(r) : "r"(0x20000000UL) : "cc"); chk("C set: hs", r, 1);
    __asm__ volatile("msr nzcv, %1\n cset %0, vs" : "=r"(r) : "r"(0x10000000UL) : "cc"); chk("V set: vs", r, 1);
    __asm__ volatile("msr nzcv, %1\n cset %0, lt" : "=r"(r) : "r"(0x80000000UL) : "cc"); chk("N set V clear: lt", r, 1);
    __asm__ volatile("cmp %1, %1\n mrs %0, nzcv" : "=r"(r) : "r"(5UL) : "cc"); chk("cmp x, x gives Z and C", r >> 28, 6);
    __asm__ volatile("msr tpidr_el0, %0" : : "r"(0x1234UL)); __asm__ volatile("msr fpcr, %0" : : "r"(0x400000UL)); __asm__ volatile("msr fpsr, %0" : : "r"(0x8UL));
    __asm__ volatile("mrs %0, tpidr_el0" : "=r"(r)); chk("tpidr_el0 kept after msr fpcr / fpsr", r, 0x1234);
    __asm__ volatile("mrs %0, fpcr" : "=r"(r)); chk("fpcr", r, 0x400000); __asm__ volatile("mrs %0, fpsr" : "=r"(r)); chk("fpsr", r, 8);
    __asm__ volatile("mrs %0, cntfrq_el0" : "=r"(r)); chk("cntfrq_el0 is 1 GHz", r, 1000000000UL);
    u64 t1, t2; __asm__ volatile("mrs %0, cntvct_el0" : "=r"(t1)); for (volatile int i = 0; i < 100; i++) {} __asm__ volatile("mrs %0, cntvct_el0" : "=r"(t2)); chk("cntvct_el0 grows", t2 > t1, 1);
    __asm__ volatile("mrs %0, dczid_el0" : "=r"(r)); chk("dczid_el0: dc zva prohibited", (r >> 4) & 1, 1);
    __asm__ volatile("mrs %0, id_aa64isar0_el1" : "=r"(r)); chk("isar0: AES bits", (r >> 4) & 15, 2); chk("isar0: SHA2", (r >> 12) & 15, 1); chk("isar0: CRC32", (r >> 16) & 15, 1); chk("isar0: atomics", (r >> 20) & 15, 2);
    out(n_bad ? "FAILED " : "PASS "); num(n_bad ? n_bad : n_run); out(n_bad ? " of " : "/"); num(n_run); out("\n");
    return n_bad;
}
__asm__(".globl _start\n_start:\n mov x0, #0\n bl main\n mov x8, #93\n svc #0\n");
