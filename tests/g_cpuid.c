// CPUID and XGETBV: the feature bits that programs read before they use an instruction set. The bit numbers are from the Intel SDM (CPUID leaf 1 ECX/EDX, leaf 7 EBX, XCR0).
// Not compared with qemu (its CPU differs): the file name does not start with t, so test_x86.sh skips it; tests/cpuid_test.sh runs it. Prints "name 1" when the thing is claimed; a program that claims AVX must also have XGETBV saying that the AVX state is enabled. The expected output is in tests/golden/g_cpuid.txt (written by hand from the SDM).
#include "rt.h"
static void cpuid(unsigned leaf, unsigned sub, unsigned *a, unsigned *b, unsigned *c, unsigned *d) { __asm__ volatile("cpuid" : "=a"(*a), "=b"(*b), "=c"(*c), "=d"(*d) : "a"(leaf), "c"(sub)); }
int main(void) {
    unsigned a, b, c, d; cpuid(1, 0, &a, &b, &c, &d);
    say("sse2", (d >> 26) & 1); say("sse3", c & 1); say("pclmul", (c >> 1) & 1); say("ssse3", (c >> 9) & 1); say("fma", (c >> 12) & 1); say("cx16", (c >> 13) & 1); say("sse41", (c >> 19) & 1); say("sse42", (c >> 20) & 1);
    say("movbe", (c >> 22) & 1); say("popcnt", (c >> 23) & 1); say("aes", (c >> 25) & 1); say("osxsave", (c >> 27) & 1); say("avx", (c >> 28) & 1); say("f16c", (c >> 29) & 1); say("rdrand", (c >> 30) & 1);
    unsigned lo, hi; __asm__ volatile("xgetbv" : "=a"(lo), "=d"(hi) : "c"(0)); say("xcr0_sse_avx", (lo & 6) == 6);
    cpuid(7, 0, &a, &b, &c, &d); say("avx2", (b >> 5) & 1); say("bmi1", (b >> 3) & 1); say("bmi2", (b >> 8) & 1); say("sha", (b >> 29) & 1);
    return 0;
}
