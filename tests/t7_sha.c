// SIM-CPU group 7: the SHA extensions (SHA1RNDS4 with the four imm values, SHA1NEXTE, SHA1MSG1, SHA1MSG2, SHA256RNDS2, SHA256MSG1, SHA256MSG2) through the intrinsics on patterns of 128 bits.
// The expected output is what qemu-x86_64 prints (test_x86.sh compares simucli with it at five optimisation levels).
#include <immintrin.h>
#include "rt.h"
#define T __attribute__((target("sha,sse4.1"), noinline))
static u64 pat[][2] = {{0, 0}, {1, 2}, {0x8000000000000000UL, 0x7fffffffffffffffUL}, {0x123456789abcdef0UL, 0xfedcba9876543210UL}, {0xffffffffffffffffUL, 0xffffffffffffffffUL},
                       {0x00ff00ff80008000UL, 0x7f7f808001010202UL}, {0x67452301efcdab89UL, 0x98badcfe10325476UL}};
#define NP (sizeof(pat) / sizeof(pat[0]))
static void pr(const char *n, __m128i v) { u64 o[2]; _mm_storeu_si128((__m128i *)o, v); puts_(n); puts_(" "); putx(o[1]); puts_(" "); putx(o[0]); nl(); }
static __m128i ld(int i) { return _mm_loadu_si128((const __m128i *)pat[i]); }
T static void run(int i, int j) {
    __m128i a = ld(i), b = ld(j);
    pr("sha1rnds4_0", _mm_sha1rnds4_epu32(a, b, 0)); pr("sha1rnds4_1", _mm_sha1rnds4_epu32(a, b, 1));
    pr("sha1rnds4_2", _mm_sha1rnds4_epu32(a, b, 2)); pr("sha1rnds4_3", _mm_sha1rnds4_epu32(a, b, 3));
    pr("sha1nexte", _mm_sha1nexte_epu32(a, b)); pr("sha1msg1", _mm_sha1msg1_epu32(a, b)); pr("sha1msg2", _mm_sha1msg2_epu32(a, b));
    pr("sha256rnds2", _mm_sha256rnds2_epu32(a, b, ld((i + j) % NP))); pr("sha256msg1", _mm_sha256msg1_epu32(a, b)); pr("sha256msg2", _mm_sha256msg2_epu32(a, b));
}
int main(void) {
    for (int i = 0; i < (int)NP; i++) for (int j = 0; j < (int)NP; j++) run(i, j);
    return 0;
}
