// ARM64 LSE atomics: ldadd, ldclr, ldeor, ldset, swp, cas (8, 16, 32, 64 bit), ldsmax / ldsmin / ldumax / ldumin, casp, ldapr, stlur / ldapur. Self-checking: the expected old and new values are worked out by hand in the C code
// (plain arithmetic on the values), not by the code under test. The builtins __atomic_* make the compiler emit these instructions with -march=armv8.1-a+lse.
typedef unsigned char u8; typedef unsigned short u16; typedef unsigned u32; typedef unsigned long u64; typedef long s64; typedef int s32;
void *memcpy(void *d, const void *s, unsigned long n) { char *a = d; const char *b = s; while (n--) *a++ = *b++; return d; }
static void wr(const char *s, long n) { register long x0 __asm__("x0") = 1; register const char *x1 __asm__("x1") = s; register long x2 __asm__("x2") = n; register long x8 __asm__("x8") = 64; __asm__ volatile("svc #0" : "+r"(x0) : "r"(x1), "r"(x2), "r"(x8) : "memory"); }
static void out(const char *s) { long n = 0; while (s[n]) n++; wr(s, n); }
static void num(long v) { char b[24]; int i = 23; b[i] = 0; int neg = v < 0; if (neg) v = -v; if (v == 0) b[--i] = '0'; while (v > 0) { b[--i] = '0' + v % 10; v /= 10; } if (neg) b[--i] = '-'; out(b + i); }
static int n_run, n_bad;
static void chk(const char *name, u64 got, u64 want) { n_run++; if (got != want) { n_bad++; out("FAIL "); out(name); out(" got "); num(got); out(" want "); num(want); out("\n"); } }
static u64 q; static u32 d; static u16 h; static u8 b;
int main(void) {
    q = 10; chk("ldadd x old", __atomic_fetch_add(&q, 5, __ATOMIC_SEQ_CST), 10); chk("ldadd x new", q, 15);
    d = 0xFFFFFFFF; chk("ldadd w old", __atomic_fetch_add(&d, 2, __ATOMIC_RELAXED), 0xFFFFFFFF); chk("ldadd w wraps", d, 1);
    h = 0xFFFE; chk("ldaddh old", __atomic_fetch_add(&h, 3, __ATOMIC_ACQ_REL), 0xFFFE); chk("ldaddh wraps", h, 1);
    b = 250; chk("ldaddb old", __atomic_fetch_add(&b, 10, __ATOMIC_ACQUIRE), 250); chk("ldaddb wraps", b, 4);
    q = 0xFF; chk("ldclr old", __atomic_fetch_and(&q, 0xF0F, __ATOMIC_SEQ_CST), 0xFF); chk("and new", q, 0xF);
    q = 0xF0; chk("ldset old", __atomic_fetch_or(&q, 0x0F, __ATOMIC_SEQ_CST), 0xF0); chk("or new", q, 0xFF);
    q = 0xFF00; chk("ldeor old", __atomic_fetch_xor(&q, 0x0FF0, __ATOMIC_SEQ_CST), 0xFF00); chk("xor new", q, 0xF0F0);
    q = 7; chk("sub old", __atomic_fetch_sub(&q, 9, __ATOMIC_SEQ_CST), 7); chk("sub new", q, (u64)-2);
    q = 7; chk("swp old", __atomic_exchange_n(&q, 99, __ATOMIC_SEQ_CST), 7); chk("swp new", q, 99);
    d = 5; chk("swp w old", __atomic_exchange_n(&d, 0xFFFFFFFE, __ATOMIC_SEQ_CST), 5); chk("swp w new", d, 0xFFFFFFFE);
    b = 1; chk("swpb old", __atomic_exchange_n(&b, 200, __ATOMIC_SEQ_CST), 1); chk("swpb new", b, 200);
    { u64 e = 15; int ok = __atomic_compare_exchange_n(&q, &e, 1, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST); chk("cas x fails", ok, 0); chk("cas x expected gets old", e, 99); chk("cas x mem unchanged", q, 99);
      e = 99; ok = __atomic_compare_exchange_n(&q, &e, 1, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST); chk("cas x ok", ok, 1); chk("cas x new", q, 1); }
    { u32 e = 0xFFFFFFFE; d = 0xFFFFFFFE; int ok = __atomic_compare_exchange_n(&d, &e, 7, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE); chk("cas w ok", ok, 1); chk("cas w new", d, 7); }
    { u16 e = 1; h = 1; int ok = __atomic_compare_exchange_n(&h, &e, 0x8001, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST); chk("cash ok", ok, 1); chk("cash new", h, 0x8001); e = 5; ok = __atomic_compare_exchange_n(&h, &e, 2, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST); chk("cash fails", ok, 0); chk("cash expected gets old", e, 0x8001); }
    { u8 e = 200; b = 200; int ok = __atomic_compare_exchange_n(&b, &e, 9, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST); chk("casb ok", ok, 1); chk("casb new", b, 9); }
    // signed / unsigned max and min, with inline assembly (the builtins do not make them)
    { s64 old; q = (u64)-5; s64 v = 3; __asm__ volatile("ldsmax %2, %0, [%1]" : "=r"(old) : "r"(&q), "r"(v) : "memory"); chk("ldsmax old", old, (u64)-5); chk("ldsmax new", q, 3); }
    { s64 old; q = (u64)-5; s64 v = 3; __asm__ volatile("ldsmin %2, %0, [%1]" : "=r"(old) : "r"(&q), "r"(v) : "memory"); chk("ldsmin new", q, (u64)-5); chk("ldsmin old", old, (u64)-5); }
    { u64 old; q = (u64)-5; u64 v = 3; __asm__ volatile("ldumax %2, %0, [%1]" : "=r"(old) : "r"(&q), "r"(v) : "memory"); chk("ldumax new", q, (u64)-5); }
    { u64 old; q = (u64)-5; u64 v = 3; __asm__ volatile("ldumin %2, %0, [%1]" : "=r"(old) : "r"(&q), "r"(v) : "memory"); chk("ldumin new", q, 3); chk("ldumin old", old, (u64)-5); }
    { u32 old; d = 0x80000000; u32 v = 1; __asm__ volatile("ldsmax %w2, %w0, [%1]" : "=r"(old) : "r"(&d), "r"(v) : "memory"); chk("ldsmax w new", d, 1); chk("ldsmax w old", old, 0x80000000); }
    { q = 100; __asm__ volatile("stadd %1, [%0]" : : "r"(&q), "r"((u64)7) : "memory"); chk("stadd", q, 107); }
    { q = 0xFF; __asm__ volatile("stset %1, [%0]" : : "r"(&q), "r"((u64)0x100) : "memory"); chk("stset", q, 0x1FF); }
    // casp
    { u64 pair[2] __attribute__((aligned(16))) = {11, 22}; register u64 x0 __asm__("x0") = 11; register u64 x1 __asm__("x1") = 22; register u64 x2 __asm__("x2") = 33; register u64 x3 __asm__("x3") = 44;
      __asm__ volatile("casp x0, x1, x2, x3, [%2]" : "+r"(x0), "+r"(x1) : "r"(pair), "r"(x2), "r"(x3) : "memory"); chk("casp new lo", pair[0], 33); chk("casp new hi", pair[1], 44); chk("casp old lo", x0, 11); chk("casp old hi", x1, 22); }
    { u64 pair[2] __attribute__((aligned(16))) = {11, 22}; register u64 x0 __asm__("x0") = 11; register u64 x1 __asm__("x1") = 23; register u64 x2 __asm__("x2") = 33; register u64 x3 __asm__("x3") = 44;
      __asm__ volatile("casp x0, x1, x2, x3, [%2]" : "+r"(x0), "+r"(x1) : "r"(pair), "r"(x2), "r"(x3) : "memory"); chk("casp fails: lo unchanged", pair[0], 11); chk("casp fails: hi unchanged", pair[1], 22); chk("casp fails: x1 gets old", x1, 22); }
    // ldapr, stlur / ldapur with an offset
    { u8 buf[16]; for (int i = 0; i < 16; i++) buf[i] = i + 1; u64 v; __asm__ volatile("ldapr %0, [%1]" : "=r"(v) : "r"(buf) : "memory"); chk("ldapr x", v, 0x0807060504030201UL);
      u32 w; __asm__ volatile("ldapur %w0, [%1, #-4]" : "=r"(w) : "r"(buf + 8) : "memory"); chk("ldapur w -4", w, 0x08070605);
      __asm__ volatile("stlur %1, [%0, #3]" : : "r"(buf), "r"((u64)0xAABBCCDDEEFF0011UL) : "memory"); chk("stlur byte 3", buf[3], 0x11); chk("stlur byte 10", buf[10], 0xAA); chk("stlur byte 2 untouched", buf[2], 3);
      s64 sv; __asm__ volatile("ldapursb %0, [%1, #3]" : "=r"(sv) : "r"(buf) : "memory"); chk("ldapursb", sv, 0x11); buf[5] = 0x90; __asm__ volatile("ldapursb %0, [%1, #5]" : "=r"(sv) : "r"(buf) : "memory"); chk("ldapursb negative", sv, (u64)-112); }
    out(n_bad ? "FAILED " : "PASS "); num(n_bad ? n_bad : n_run); out(n_bad ? " of " : "/"); num(n_run); out("\n");
    return n_bad;
}
__asm__(".globl _start\n_start:\n mov x0, #0\n bl main\n mov x8, #93\n svc #0\n");
