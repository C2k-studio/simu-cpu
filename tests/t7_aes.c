// SIM-CPU group 7: AES-NI and PCLMULQDQ. (1) the example of FIPS-197 appendix C.1 (AES-128): key 000102..0f, plaintext 00112233..ff gives 69c4e0d86a7b0430d8cdb78070b4c55a: the key is
// expanded with aeskeygenassist, the block is encrypted with aesenc / aesenclast and decrypted with aesimc / aesdec / aesdeclast (the expected values are the numbers of the standard);
// (2) every instruction on seven patterns, compared with qemu-x86_64 (test_x86.sh compares the whole output at five optimisation levels).
#include <immintrin.h>
#include "rt.h"
#define T __attribute__((target("aes,pclmul,sse4.2"), noinline))
static u64 pat[][2] = {{0, 0}, {1, 2}, {0x8000000000000000UL, 0x7fffffffffffffffUL}, {0x123456789abcdef0UL, 0xfedcba9876543210UL}, {0xffffffffffffffffUL, 0xffffffffffffffffUL},
                       {0x00ff00ff80008000UL, 0x7f7f808001010202UL}, {0x0000800000007fffUL, 0xffff8000ffff7fffUL}};
#define NP (sizeof(pat) / sizeof(pat[0]))
static void pr(const char *n, __m128i v) { u64 o[2]; _mm_storeu_si128((__m128i *)o, v); puts_(n); puts_(" "); putx(o[1]); puts_(" "); putx(o[0]); nl(); }
static __m128i ld(int i) { return _mm_loadu_si128((const __m128i *)pat[i]); }
T static __m128i expand(__m128i k, __m128i t) { t = _mm_shuffle_epi32(t, 0xff); __m128i r = _mm_slli_si128(k, 4); k = _mm_xor_si128(k, r); r = _mm_slli_si128(r, 4); k = _mm_xor_si128(k, r); r = _mm_slli_si128(r, 4); k = _mm_xor_si128(k, r); return _mm_xor_si128(k, t); }
T static void fips(void) {
    u8 key[16], pt[16];
    for (int i = 0; i < 16; i++) { key[i] = (u8)i; pt[i] = (u8)(i * 0x11); }
    __m128i rk[11];
    rk[0] = _mm_loadu_si128((__m128i *)key);
    rk[1] = expand(rk[0], _mm_aeskeygenassist_si128(rk[0], 0x01)); rk[2] = expand(rk[1], _mm_aeskeygenassist_si128(rk[1], 0x02));
    rk[3] = expand(rk[2], _mm_aeskeygenassist_si128(rk[2], 0x04)); rk[4] = expand(rk[3], _mm_aeskeygenassist_si128(rk[3], 0x08));
    rk[5] = expand(rk[4], _mm_aeskeygenassist_si128(rk[4], 0x10)); rk[6] = expand(rk[5], _mm_aeskeygenassist_si128(rk[5], 0x20));
    rk[7] = expand(rk[6], _mm_aeskeygenassist_si128(rk[6], 0x40)); rk[8] = expand(rk[7], _mm_aeskeygenassist_si128(rk[7], 0x80));
    rk[9] = expand(rk[8], _mm_aeskeygenassist_si128(rk[8], 0x1b)); rk[10] = expand(rk[9], _mm_aeskeygenassist_si128(rk[9], 0x36));
    __m128i b = _mm_xor_si128(_mm_loadu_si128((__m128i *)pt), rk[0]);
    for (int r = 1; r < 10; r++) b = _mm_aesenc_si128(b, rk[r]);
    b = _mm_aesenclast_si128(b, rk[10]);
    u8 ct[16]; _mm_storeu_si128((__m128i *)ct, b);
    puts_("fips encrypt "); for (int i = 0; i < 16; i++) { static const char *h = "0123456789abcdef"; char c[2] = {h[ct[i] >> 4], h[ct[i] & 15]}; wr(c, 2); } nl();
    static const u8 want[16] = {0x69, 0xc4, 0xe0, 0xd8, 0x6a, 0x7b, 0x04, 0x30, 0xd8, 0xcd, 0xb7, 0x80, 0x70, 0xb4, 0xc5, 0x5a};
    int ok = 1; for (int i = 0; i < 16; i++) if (ct[i] != want[i]) ok = 0;
    say("fips encrypt equals the standard", ok);
    b = _mm_xor_si128(b, rk[10]);
    for (int r = 9; r >= 1; r--) b = _mm_aesdec_si128(b, _mm_aesimc_si128(rk[r]));
    b = _mm_aesdeclast_si128(b, rk[0]);
    u8 back[16]; _mm_storeu_si128((__m128i *)back, b);
    int ok2 = 1; for (int i = 0; i < 16; i++) if (back[i] != pt[i]) ok2 = 0;
    say("fips decrypt gives the plaintext", ok2);
}
T static void run(int i, int j) {
    __m128i a = ld(i), b = ld(j);
    pr("aesenc", _mm_aesenc_si128(a, b)); pr("aesenclast", _mm_aesenclast_si128(a, b)); pr("aesdec", _mm_aesdec_si128(a, b)); pr("aesdeclast", _mm_aesdeclast_si128(a, b));
    pr("pclmul00", _mm_clmulepi64_si128(a, b, 0x00)); pr("pclmul01", _mm_clmulepi64_si128(a, b, 0x01)); pr("pclmul10", _mm_clmulepi64_si128(a, b, 0x10)); pr("pclmul11", _mm_clmulepi64_si128(a, b, 0x11));
}
T static void run1(int i) {
    __m128i a = ld(i);
    pr("aesimc", _mm_aesimc_si128(a)); pr("aeskeygenassist0", _mm_aeskeygenassist_si128(a, 0)); pr("aeskeygenassist1b", _mm_aeskeygenassist_si128(a, 0x1b));
}
int main(void) {
    fips();
    for (int i = 0; i < (int)NP; i++) { run1(i); for (int j = 0; j < (int)NP; j++) run(i, j); }
    return 0;
}
