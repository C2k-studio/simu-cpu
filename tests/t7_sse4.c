// SIM-CPU group 4: SSE4.1, SSE4.2 and the rest of SSSE3 through the intrinsics: ptest, pcmpeqq / pcmpgtq, pmin / pmax (b d uw ud), packusdw, psign, pmaddubsw, pmulhrsw, pmovsx / pmovzx, blendv,
// palignr, pblendw, roundps / roundpd, pextr / pinsr (b d q), movntdqa. The expected output is what qemu-x86_64 prints (test_x86.sh compares simucli with it at five optimisation levels).
#include <immintrin.h>
#include "rt.h"
#define T __attribute__((target("sse4.2,ssse3"), noinline))
static u64 pat[][2] = {{0, 0}, {1, 2}, {0x8000000000000000UL, 0x7fffffffffffffffUL}, {0x123456789abcdef0UL, 0xfedcba9876543210UL}, {0xffffffffffffffffUL, 0xffffffffffffffffUL},
                       {0x00ff00ff80008000UL, 0x7f7f808001010202UL}, {0x0000800000007fffUL, 0xffff8000ffff7fffUL}};
#define NP (sizeof(pat) / sizeof(pat[0]))
static void pr(const char *n, __m128i v) { u64 o[2]; _mm_storeu_si128((__m128i *)o, v); puts_(n); puts_(" "); putx(o[1]); puts_(" "); putx(o[0]); nl(); }
static __m128i ld(int i) { return _mm_loadu_si128((const __m128i *)pat[i]); }
T static void run(int i, int j) {
    __m128i a = ld(i), b = ld(j);
    pr("pminsb", _mm_min_epi8(a, b)); pr("pminsd", _mm_min_epi32(a, b)); pr("pminuw", _mm_min_epu16(a, b)); pr("pminud", _mm_min_epu32(a, b));
    pr("pmaxsb", _mm_max_epi8(a, b)); pr("pmaxsd", _mm_max_epi32(a, b)); pr("pmaxuw", _mm_max_epu16(a, b)); pr("pmaxud", _mm_max_epu32(a, b));
    pr("pcmpeqq", _mm_cmpeq_epi64(a, b)); pr("pcmpgtq", _mm_cmpgt_epi64(a, b));
    pr("packusdw", _mm_packus_epi32(a, b));
    pr("psignb", _mm_sign_epi8(a, b)); pr("psignw", _mm_sign_epi16(a, b)); pr("psignd", _mm_sign_epi32(a, b));
    pr("pmaddubsw", _mm_maddubs_epi16(a, b)); pr("pmulhrsw", _mm_mulhrs_epi16(a, b));
    pr("blendvb", _mm_blendv_epi8(a, b, ld((i + j) % NP)));
    pr("blendvps", _mm_castps_si128(_mm_blendv_ps(_mm_castsi128_ps(a), _mm_castsi128_ps(b), _mm_castsi128_ps(ld((i + 2 * j) % NP)))));
    pr("blendvpd", _mm_castpd_si128(_mm_blendv_pd(_mm_castsi128_pd(a), _mm_castsi128_pd(b), _mm_castsi128_pd(ld((2 * i + j) % NP)))));
    pr("palignr3", _mm_alignr_epi8(a, b, 3)); pr("palignr8", _mm_alignr_epi8(a, b, 8)); pr("palignr20", _mm_alignr_epi8(a, b, 20)); pr("palignr0", _mm_alignr_epi8(a, b, 0));
    pr("pblendw", _mm_blend_epi16(a, b, 0xa5));
    say("ptest zf", _mm_testz_si128(a, b)); say("ptest cf", _mm_testc_si128(a, b));
}
T static void run1(int i) {
    __m128i a = ld(i);
    pr("pmovsxwd", _mm_cvtepi16_epi32(a)); pr("pmovzxwd", _mm_cvtepu16_epi32(a)); pr("pmovsxdq", _mm_cvtepi32_epi64(a)); pr("pmovzxdq", _mm_cvtepu32_epi64(a));
    pr("pinsrb", _mm_insert_epi8(a, 0x5a, 5)); pr("pinsrd", _mm_insert_epi32(a, 0x13572468, 2)); pr("pinsrq", _mm_insert_epi64(a, 0x1122334455667788L, 1));
    say("pextrb", _mm_extract_epi8(a, 3)); say("pextrd", _mm_extract_epi32(a, 1)); say("pextrq", _mm_extract_epi64(a, 1));
    __m128 f = _mm_set_ps(2.5f, -1.5f, 0.5f, 7.0f); __m128d d = _mm_set_pd(-2.5, 3.5);
    pr("roundps floor", _mm_castps_si128(_mm_round_ps(f, _MM_FROUND_TO_NEG_INF | _MM_FROUND_NO_EXC)));
    pr("roundps ceil", _mm_castps_si128(_mm_round_ps(f, _MM_FROUND_TO_POS_INF | _MM_FROUND_NO_EXC)));
    pr("roundps trunc", _mm_castps_si128(_mm_round_ps(f, _MM_FROUND_TO_ZERO | _MM_FROUND_NO_EXC)));
    pr("roundps nearest", _mm_castps_si128(_mm_round_ps(f, _MM_FROUND_TO_NEAREST_INT | _MM_FROUND_NO_EXC)));
    pr("roundpd floor", _mm_castpd_si128(_mm_round_pd(d, _MM_FROUND_TO_NEG_INF | _MM_FROUND_NO_EXC)));
    pr("roundpd nearest", _mm_castpd_si128(_mm_round_pd(d, _MM_FROUND_TO_NEAREST_INT | _MM_FROUND_NO_EXC)));
    static u64 mem[2] __attribute__((aligned(16)));
    mem[0] = pat[i][0]; mem[1] = pat[i][1];
    pr("movntdqa", _mm_stream_load_si128((__m128i *)mem));
}
int main(void) {
    for (int i = 0; i < (int)NP; i++) { run1(i); for (int j = 0; j < (int)NP; j++) run(i, j); }
    return 0;
}
