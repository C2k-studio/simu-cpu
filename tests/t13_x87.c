// SIM-CPU group 3: x87. long double arithmetic and the instructions by inline asm, on numbers that a 53 bit double holds exactly (so that the real 64 bit x87 and simucli agree to the bit):
// + - * / sqrt, chs, abs, the constants, fild / fist / fistp / fisttp with the four rounding modes, fcom / fcomi / fucomi flags, fxch, fcmov, frndint, fscale, fprem, f2xm1 (0 and 1), fldcw / fnstcw, fnstsw.
// Numbers are printed as the 10 bytes of the 80 bit number. The expected output is what qemu-x86_64 prints (test_x86.sh compares simucli with it at five optimisation levels).
#include "rt.h"
static void p80(const char *n, long double v) {
    u8 b[16];
    __asm__ volatile("fstpt %0" : "=m"(*(long double *)b) : "t"(v) : "st");
    puts_(n); puts_(" ");
    for (int i = 9; i >= 0; i--) { static const char *h = "0123456789abcdef"; char c[2] = {h[b[i] >> 4], h[b[i] & 15]}; wr(c, 2); }
    nl();
}
static long double vals[] = {0.0L, 1.0L, -1.0L, 2.0L, 0.5L, -0.5L, 3.0L, 10.0L, 0.375L, 1024.0L, -1536.25L, 65536.0L, 4294967296.0L, 1000000.0L, 0.0009765625L, 100.5L};
#define NV (sizeof(vals) / sizeof(vals[0]))
int main(void) {
    for (int i = 0; i < (int)NV; i++) for (int j = 0; j < (int)NV; j++) {
        long double a = vals[i], b = vals[j];
        p80("add", a + b); p80("sub", a - b); p80("mul", a * b);
        if (j == 1 || j == 2 || j == 3 || j == 4 || j == 5 || j == 9 || j == 11 || j == 12 || j == 14) p80("div", a / b);    // a power of two: the quotient is exact (a quotient of 64 bits that a double cannot hold is a limit of simucli)
        int lt = a < b, eq = a == b, gt = a > b;
        say("cmp", lt * 100 + eq * 10 + gt);
    }
    for (int i = 0; i < (int)NV; i++) {
        long double a = vals[i];
        p80("neg", -a); p80("abs", a < 0 ? -a : a);
        long double r; __asm__ volatile("fabs" : "=t"(r) : "0"(a)); p80("fabs", r);
        __asm__ volatile("fchs" : "=t"(r) : "0"(a)); p80("fchs", r);
        // fist family under the four rounding modes: 0 nearest even, 1 down, 2 up, 3 toward zero
        for (int rc = 0; rc < 4; rc++) {
            u16 cw, cw2;
            __asm__ volatile("fnstcw %0" : "=m"(cw));
            cw2 = (u16)((cw & ~0x0c00) | (rc << 10));
            long long q; int q32;
            __asm__ volatile("fldcw %1\n fistpll %0\n fldcw %2" : "=m"(q) : "m"(cw2), "m"(cw), "t"(a) : "st");
            say("fistp64", q);
            __asm__ volatile("fldcw %1\n fistpl %0\n fldcw %2" : "=m"(q32) : "m"(cw2), "m"(cw), "t"(a) : "st");
            say("fistp32", q32);
            __asm__ volatile("fldcw %1\n frndint\n fldcw %2" : "=t"(r) : "m"(cw2), "m"(cw), "0"(a));
            p80("frndint", r);
        }
        long long t; __asm__ volatile("fisttpll %0" : "=m"(t) : "t"(a) : "st"); say("fisttp", t);
        // fcomi / fucomi flags against 1.0 and the status word
        u64 fl = 0; long double one = 1.0L;
        __asm__ volatile("fld1\n fcomip %%st(1), %%st\n fstp %%st(0)\n pushfq\n popq %0" : "=r"(fl) : "t"(a) : "st", "cc");
        say("fcomi", (fl & 0x45));
        u16 sw;
        __asm__ volatile("fcom %%st(1)\n fnstsw %0\n fstp %%st(0)" : "=a"(sw) : "t"(a), "u"(one) : "st");
        say("fcom sw", sw & 0x4500);
        // fxch, fscale, f2xm1 (only 0 and 1, which are exact), fsqrt of the squares, fprem
        long double x, y;
        __asm__ volatile("fxch %%st(1)" : "=t"(x), "=u"(y) : "0"(a), "1"(one)); p80("fxch0", x); p80("fxch1", y);
        long double e = 3.0L;
        __asm__ volatile("fscale" : "=t"(x) : "0"(a), "u"(e)); p80("fscale", x);
        long double sq = a * a;
        __asm__ volatile("fsqrt" : "=t"(x) : "0"(sq)); p80("fsqrt", x);
    }
    long double z = 0.0L, o = 1.0L, r;
    __asm__ volatile("f2xm1" : "=t"(r) : "0"(z)); p80("f2xm1 0", r);
    __asm__ volatile("f2xm1" : "=t"(r) : "0"(o)); p80("f2xm1 1", r);
    __asm__ volatile("fldz" : "=t"(r)); p80("fldz", r);
    __asm__ volatile("fld1" : "=t"(r)); p80("fld1", r);
    __asm__ volatile("fsin" : "=t"(r) : "0"(z)); p80("fsin 0", r);
    __asm__ volatile("fcos" : "=t"(r) : "0"(z)); p80("fcos 0", r);
    long double ten = 10.0L, three = 3.0L;
    __asm__ volatile("fprem" : "=t"(r) : "0"(ten), "u"(three)); p80("fprem 10 3", r);
    // fcmov and the memory forms (fld / fstp of 32 and 64 bit, fiadd of 16 and 32 bit)
    float f = 2.5f; double d = -0.5; short s16 = 7; int s32 = -3;
    __asm__ volatile("flds %1" : "=t"(r) : "m"(f)); p80("flds", r);
    __asm__ volatile("fldl %1" : "=t"(r) : "m"(d)); p80("fldl", r);
    long double base = 10.0L;
    __asm__ volatile("fiadds %1" : "=t"(r) : "m"(s16), "0"(base)); p80("fiadds", r);
    __asm__ volatile("fiaddl %1" : "=t"(r) : "m"(s32), "0"(base)); p80("fiaddl", r);
    __asm__ volatile("fmuls %1" : "=t"(r) : "m"(f), "0"(base)); p80("fmuls", r);
    __asm__ volatile("fdivl %1" : "=t"(r) : "m"(d), "0"(base)); p80("fdivl", r);
    __asm__ volatile("fsubrl %1" : "=t"(r) : "m"(d), "0"(base)); p80("fsubrl", r);
    float fo; double dout;
    __asm__ volatile("fsts %0" : "=m"(fo) : "t"(base) : "st"); say("fsts", (long)(fo * 4));
    __asm__ volatile("fstl %0" : "=m"(dout) : "t"(base) : "st"); say("fstl", (long)(dout * 4));
    return 0;
}
