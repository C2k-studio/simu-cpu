#include "rt.h"
// strings and copies (rep movs/stos, memcmp-like loops), 128-bit multiply/divide, atomics, bit tests, conditional moves
static void *mcpy(void *d, const void *s, u64 n) { u8 *a = d; const u8 *b = s; while (n--) *a++ = *b++; return d; }
static void *mset(void *d, int c, u64 n) { u8 *a = d; while (n--) *a++ = (u8)c; return d; }
static int mcmp(const void *x, const void *y, u64 n) { const u8 *a = x, *b = y; for (u64 i = 0; i < n; i++) if (a[i] != b[i]) return a[i] < b[i] ? -1 : 1; return 0; }
volatile u64 av[4] = {0x123456789abcdefUL, 0xfedcba9876543210UL, 3, 0xffffffffffffffffUL};
static u64 counter;
int main(void) {
    static u8 a[200], b[200];
    for (int i = 0; i < 200; i++) a[i] = (u8)(i * 7 + 3);
    mcpy(b, a, 200); say("cmp-same", mcmp(a, b, 200));
    b[150] ^= 1; say("cmp-diff", mcmp(a, b, 200));
    mset(b, 0xAB, 77); sayx("set", b[0] + (u64)b[76] * 256 + b[77] * 65536);
    for (int i = 0; i < 4; i++) for (int j = 0; j < 4; j++) {
        u64 x = av[i], y = av[j];
        unsigned __int128 p = (unsigned __int128)x * y; sayx("mulhi", (u64)(p >> 64)); sayx("mullo", (u64)p);
        __int128 sp = (__int128)(i64)x * (i64)y; sayx("smulhi", (u64)((unsigned __int128)sp >> 64));
        if (y) { sayx("div", x / y); sayx("mod", x % y); say("sdiv", (i64)x / (i64)y); say("smod", (i64)x % (i64)y); }
        sayx("shl", x << (y & 63)); sayx("shr", x >> (y & 63)); sayx("sar", (u64)((i64)x >> (y & 63)));
        sayx("cmov", x > y ? x : y); say("slt", (i64)x < (i64)y); say("ult", x < y);
        say("bit", (x >> (y & 63)) & 1);
    }
    for (int i = 0; i < 100; i++) __atomic_fetch_add(&counter, i, __ATOMIC_SEQ_CST);
    say("atomic-add", counter);
    u64 old = counter, want = 5; say("cas-fail", __atomic_compare_exchange_n(&counter, &old, want + 1, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST)); say("cas-val", counter);
    say("xchg", __atomic_exchange_n(&counter, 99, __ATOMIC_SEQ_CST)); say("after", counter);
    return 0;
}
