// SIM-CPU group 1, the VEX coded part: BMI1 (ANDN, BEXTR, BLSI, BLSMSK, BLSR) and BMI2 (BZHI, MULX, PDEP, PEXT, RORX, SARX, SHLX, SHRX), 32 and 64 bit, with the flags (ZF SF CF OF) of those that set them.
// The expected output is what qemu-x86_64 prints (test_x86.sh compares simucli with it at five optimisation levels).
#include "rt.h"
static u64 vals[] = {0, 1, 2, 3, 0x80, 0xff, 0x100, 0x7fffffff, 0x80000000, 0xffffffff, 0x123456789abcdef0UL, 0x8000000000000000UL, 0xfedcba9876543210UL, 0xffffffffffffffffUL, 0xaaaaaaaaaaaaaaaaUL, 0x5555555555555555UL};
#define NV (sizeof(vals) / sizeof(vals[0]))
static u64 flags_of(void) { u64 f; __asm__ volatile("pushfq\n popq %0" : "=r"(f)); return f & 0x8c5; }       // CF (1), PF (4), ZF (0x40), SF (0x80), OF (0x800): masked below
#define FL(r, f) do { sayx(r, 0); } while (0)
int main(void) {
    for (int i = 0; i < (int)NV; i++) {
        u64 a = vals[i];
        u64 r, f;
        u32 r32;
        __asm__ volatile("blsiq %2, %0\n pushfq\n popq %1" : "=r"(r), "=r"(f) : "r"(a) : "cc"); puts_("blsi "); putx(r); puts_(" "); putx(f & 0x8c1); nl();
        __asm__ volatile("blsmskq %2, %0\n pushfq\n popq %1" : "=r"(r), "=r"(f) : "r"(a) : "cc"); puts_("blsmsk "); putx(r); puts_(" "); putx(f & 0x8c1); nl();
        __asm__ volatile("blsrq %2, %0\n pushfq\n popq %1" : "=r"(r), "=r"(f) : "r"(a) : "cc"); puts_("blsr "); putx(r); puts_(" "); putx(f & 0x8c1); nl();
        __asm__ volatile("blsil %k2, %k0\n pushfq\n popq %1" : "=r"(r32), "=r"(f) : "r"((u32)a) : "cc"); puts_("blsi32 "); putx(r32); puts_(" "); putx(f & 0x8c1); nl();
        __asm__ volatile("blsrl %k2, %k0\n pushfq\n popq %1" : "=r"(r32), "=r"(f) : "r"((u32)a) : "cc"); puts_("blsr32 "); putx(r32); puts_(" "); putx(f & 0x8c1); nl();
        for (int j = 0; j < (int)NV; j++) {
            u64 b = vals[j];
            __asm__ volatile("andnq %3, %2, %0\n pushfq\n popq %1" : "=r"(r), "=r"(f) : "r"(a), "r"(b) : "cc"); puts_("andn "); putx(r); puts_(" "); putx(f & 0x8c1); nl();
            __asm__ volatile("bextrq %2, %3, %0\n pushfq\n popq %1" : "=r"(r), "=r"(f) : "r"(a), "r"(b) : "cc"); puts_("bextr "); putx(r); puts_(" "); putx(f & 0x8c1); nl();
            __asm__ volatile("bzhiq %2, %3, %0\n pushfq\n popq %1" : "=r"(r), "=r"(f) : "r"(a), "r"(b) : "cc"); puts_("bzhi "); putx(r); puts_(" "); putx(f & 0x8c1); nl();
            __asm__ volatile("pdepq %2, %1, %0" : "=r"(r) : "r"(a), "r"(b)); puts_("pdep "); putx(r); nl();
            __asm__ volatile("pextq %2, %1, %0" : "=r"(r) : "r"(a), "r"(b)); puts_("pext "); putx(r); nl();
            __asm__ volatile("sarxq %2, %1, %0" : "=r"(r) : "r"(a), "r"(b)); puts_("sarx "); putx(r); nl();
            __asm__ volatile("shlxq %2, %1, %0" : "=r"(r) : "r"(a), "r"(b)); puts_("shlx "); putx(r); nl();
            __asm__ volatile("shrxq %2, %1, %0" : "=r"(r) : "r"(a), "r"(b)); puts_("shrx "); putx(r); nl();
            u64 hi, lo;
            __asm__ volatile("movq %2, %%rdx\n mulxq %3, %0, %1" : "=&r"(lo), "=&r"(hi) : "r"(a), "r"(b) : "rdx"); puts_("mulx "); putx(hi); puts_(" "); putx(lo); nl();
            __asm__ volatile("andnl %k3, %k2, %k0\n pushfq\n popq %1" : "=r"(r32), "=r"(f) : "r"((u32)a), "r"((u32)b) : "cc"); puts_("andn32 "); putx(r32); puts_(" "); putx(f & 0x8c1); nl();
            __asm__ volatile("bextrl %k1, %k2, %k0" : "=r"(r32) : "r"((u32)a), "r"((u32)b) : "cc"); puts_("bextr32 "); putx(r32); nl();
            __asm__ volatile("bzhil %k1, %k2, %k0" : "=r"(r32) : "r"((u32)a), "r"((u32)b) : "cc"); puts_("bzhi32 "); putx(r32); nl();
            __asm__ volatile("pdepl %k2, %k1, %k0" : "=r"(r32) : "r"((u32)a), "r"((u32)b)); puts_("pdep32 "); putx(r32); nl();
            __asm__ volatile("pextl %k2, %k1, %k0" : "=r"(r32) : "r"((u32)a), "r"((u32)b)); puts_("pext32 "); putx(r32); nl();
            __asm__ volatile("sarxl %k2, %k1, %k0" : "=r"(r32) : "r"((u32)a), "r"((u32)b)); puts_("sarx32 "); putx(r32); nl();
            __asm__ volatile("shlxl %k2, %k1, %k0" : "=r"(r32) : "r"((u32)a), "r"((u32)b)); puts_("shlx32 "); putx(r32); nl();
            __asm__ volatile("shrxl %k2, %k1, %k0" : "=r"(r32) : "r"((u32)a), "r"((u32)b)); puts_("shrx32 "); putx(r32); nl();
            u32 hi32, lo32;
            __asm__ volatile("movl %k2, %%edx\n mulxl %k3, %k0, %k1" : "=&r"(lo32), "=&r"(hi32) : "r"((u32)a), "r"((u32)b) : "rdx"); puts_("mulx32 "); putx(hi32); puts_(" "); putx(lo32); nl();
        }
        __asm__ volatile("rorxq $13, %1, %0" : "=r"(r) : "r"(a)); puts_("rorx "); putx(r); nl();
        __asm__ volatile("rorxq $0, %1, %0" : "=r"(r) : "r"(a)); puts_("rorx0 "); putx(r); nl();
        __asm__ volatile("rorxl $7, %k1, %k0" : "=r"(r32) : "r"((u32)a)); puts_("rorx32 "); putx(r32); nl();
    }
    return 0;
}
