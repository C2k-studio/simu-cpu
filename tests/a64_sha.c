// ARM64 SHA-1 and SHA-256 instructions. Expected: the FIPS 180-4 / RFC 3174 digests of "abc": SHA-1 a9993e36 4706816a ba3e2571 7850c26c 9cd0d89d; SHA-256 ba7816bf 8f01cfea 414140de 5dae2223 b00361a3 96177a9c b410ff61 f20015ad.
// The block (padded "abc") is compressed with the instructions; the SHA-256 constants are made from the cube roots of the first 64 primes and the start values from the square roots of the first 8 (the definition in FIPS 180-4), checked at both ends (0x428a2f98, 0xc67178f2).
#include <arm_neon.h>
typedef unsigned char u8; typedef unsigned u32; typedef unsigned long u64;
static void wr(const char *s, long n) { register long x0 __asm__("x0") = 1; register const char *x1 __asm__("x1") = s; register long x2 __asm__("x2") = n; register long x8 __asm__("x8") = 64; __asm__ volatile("svc #0" : "+r"(x0) : "r"(x1), "r"(x2), "r"(x8) : "memory"); }
static void out(const char *s) { long n = 0; while (s[n]) n++; wr(s, n); }
static void num(long v) { char b[24]; int i = 23; b[i] = 0; if (v == 0) b[--i] = '0'; while (v > 0) { b[--i] = '0' + v % 10; v /= 10; } out(b + i); }
static int n_run, n_bad;
static void chk(const char *name, const u32 *got, const u32 *want, int n) { n_run++; for (int i = 0; i < n; i++) if (got[i] != want[i]) { n_bad++; out("FAIL "); out(name); out(" word "); num(i); out(" got "); num(got[i]); out(" want "); num(want[i]); out("\n"); return; } }
static double root(double v, int k) { double x = v > 1 ? v / k : 1.0; for (int i = 0; i < 200; i++) { double p = 1; for (int j = 0; j < k - 1; j++) p *= x; x = ((k - 1) * x + v / p) / k; } return x; }
static u32 frac32(double x) { x -= (double)(u64)x; return (u32)(u64)(x * 4294967296.0); }
static u32 K[64], H0[8];
int main(void) {
    int pr[64], n = 0; for (int c = 2; n < 64; c++) { int ok = 1; for (int d = 2; d * d <= c; d++) if (c % d == 0) ok = 0; if (ok) pr[n++] = c; }
    for (int i = 0; i < 64; i++) K[i] = frac32(root(pr[i], 3)); for (int i = 0; i < 8; i++) H0[i] = frac32(root(pr[i], 2));
    chk("K[0]", K, (u32[]){0x428a2f98}, 1); chk("K[63]", K + 63, (u32[]){0xc67178f2}, 1); chk("H0[0]", H0, (u32[]){0x6a09e667}, 1); chk("H0[1]", H0 + 1, (u32[]){0xbb67ae85}, 1); chk("H0[7]", H0 + 7, (u32[]){0x5be0cd19}, 1); chk("K[1..3]", K + 1, (u32[]){0x71374491, 0xb5c0fbcf, 0xe9b5dba5}, 3); chk("K[16]", K + 16, (u32[]){0xe49b69c1}, 1); chk("K[32]", K + 32, (u32[]){0x27b70a85}, 1);
    u32 blk[16]; for (int i = 0; i < 16; i++) blk[i] = 0; blk[0] = 0x61626380; blk[15] = 24;       // "abc" + 0x80, length 24 bits (big endian words)
    // SHA-256 with the instructions
    {
        u32 wv[16]; for (int i = 0; i < 16; i++) wv[i] = blk[i];                                   // the message words of FIPS 180-4 (numbers, already big-endian read)
        uint32x4_t m0 = vld1q_u32(wv), m1 = vld1q_u32(wv + 4), m2 = vld1q_u32(wv + 8), m3 = vld1q_u32(wv + 12);
        uint32x4_t s0 = vld1q_u32(H0), s1 = vld1q_u32(H0 + 4), a0 = s0, a1 = s1;
        uint32x4_t mm[4] = {m0, m1, m2, m3};
        for (int r = 0; r < 16; r++) {
            uint32x4_t cur = mm[r % 4];
            if (r >= 4) { cur = vsha256su1q_u32(vsha256su0q_u32(mm[r % 4], mm[(r + 1) % 4]), mm[(r + 2) % 4], mm[(r + 3) % 4]); mm[r % 4] = cur; }
            uint32x4_t t = vaddq_u32(cur, vld1q_u32(K + 4 * r));
            uint32x4_t o = s0; s0 = vsha256hq_u32(s0, s1, t); s1 = vsha256h2q_u32(s1, o, t);
        }
        s0 = vaddq_u32(s0, a0); s1 = vaddq_u32(s1, a1);
        u32 d[8]; vst1q_u32(d, s0); vst1q_u32(d + 4, s1);
        chk("sha256 abc", d, (u32[]){0xba7816bf, 0x8f01cfea, 0x414140de, 0x5dae2223, 0xb00361a3, 0x96177a9c, 0xb410ff61, 0xf20015ad}, 8);
    }
    // SHA-1 with the instructions
    {
        u32 wv[16]; for (int i = 0; i < 16; i++) wv[i] = blk[i];
        uint32x4_t mm[4] = {vld1q_u32(wv), vld1q_u32(wv + 4), vld1q_u32(wv + 8), vld1q_u32(wv + 12)};
        u32 init[4] = {0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476}; uint32x4_t abcd = vld1q_u32(init); u32 e0 = 0xc3d2e1f0; u32 e = e0;
        uint32x4_t abcd0 = abcd; u32 kk[4] = {0x5a827999, 0x6ed9eba1, 0x8f1bbcdc, 0xca62c1d6};
        for (int r = 0; r < 20; r++) {
            uint32x4_t cur = mm[r % 4];
            if (r >= 4) { cur = vsha1su1q_u32(vsha1su0q_u32(mm[r % 4], mm[(r + 1) % 4], mm[(r + 2) % 4]), mm[(r + 3) % 4]); mm[r % 4] = cur; }
            uint32x4_t t = vaddq_u32(cur, vdupq_n_u32(kk[r / 5]));
            u32 ne = vsha1h_u32(vgetq_lane_u32(abcd, 0));
            if (r < 5) abcd = vsha1cq_u32(abcd, e, t); else if (r < 10) abcd = vsha1pq_u32(abcd, e, t); else if (r < 15) abcd = vsha1mq_u32(abcd, e, t); else abcd = vsha1pq_u32(abcd, e, t);
            e = ne;
        }
        u32 d[5]; abcd = vaddq_u32(abcd, abcd0); vst1q_u32(d, abcd); d[4] = e + e0;
        chk("sha1 abc", d, (u32[]){0xa9993e36, 0x4706816a, 0xba3e2571, 0x7850c26c, 0x9cd0d89d}, 5);
    }
    out(n_bad ? "FAILED " : "PASS "); num(n_bad ? n_bad : n_run); out(n_bad ? " of " : "/"); num(n_run); out("\n");
    return n_bad;
}
void *memcpy(void *d, const void *s, unsigned long n) { char *a = d; const char *b = s; while (n--) *a++ = *b++; return d; }
__asm__(".globl _start\n_start:\n mov x0, #0\n bl main\n mov x8, #93\n svc #0\n");
