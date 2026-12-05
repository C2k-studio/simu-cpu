#include "rt.h"
#include <emmintrin.h>
// the SSE2 instructions one by one, with fixed data; every result is printed in hex
static void show(const char *n, __m128i v) { unsigned long x[2]; _mm_storeu_si128((__m128i *)x, v); puts_(n); puts_(" "); putx(x[1]); puts_(" "); putx(x[0]); nl(); }
static void showd(const char *n, __m128d v) { unsigned long x[2]; _mm_storeu_pd((double *)x, v); puts_(n); puts_(" "); putx(x[1]); puts_(" "); putx(x[0]); nl(); }
static void showf(const char *n, __m128 v) { unsigned long x[2]; _mm_storeu_ps((float *)x, v); puts_(n); puts_(" "); putx(x[1]); puts_(" "); putx(x[0]); nl(); }
int main(void) {
    __m128i a = _mm_set_epi8(-128, 127, 1, -1, 100, -100, 55, -55, 7, 8, 9, 10, 200 - 256, 250 - 256, 3, 4);
    __m128i b = _mm_set_epi8(5, -5, 60, 70, -70, 80, 90, -90, 1, 2, 3, 4, 5, 6, 7, 8);
    show("add8", _mm_add_epi8(a, b)); show("add16", _mm_add_epi16(a, b)); show("add32", _mm_add_epi32(a, b)); show("add64", _mm_add_epi64(a, b));
    show("sub8", _mm_sub_epi8(a, b)); show("sub16", _mm_sub_epi16(a, b)); show("sub32", _mm_sub_epi32(a, b)); show("sub64", _mm_sub_epi64(a, b));
    show("adds8", _mm_adds_epi8(a, b)); show("addus8", _mm_adds_epu8(a, b)); show("subs16", _mm_subs_epi16(a, b)); show("subus8", _mm_subs_epu8(a, b));
    show("eq8", _mm_cmpeq_epi8(a, a)); show("gt8", _mm_cmpgt_epi8(a, b)); show("gt16", _mm_cmpgt_epi16(a, b)); show("gt32", _mm_cmpgt_epi32(b, a)); show("eq32", _mm_cmpeq_epi32(a, b));
    show("mullo16", _mm_mullo_epi16(a, b)); show("mulhi16", _mm_mulhi_epi16(a, b)); show("mulhiu16", _mm_mulhi_epu16(a, b)); show("mul32", _mm_mul_epu32(a, b)); show("madd", _mm_madd_epi16(a, b));
    show("min8u", _mm_min_epu8(a, b)); show("max8u", _mm_max_epu8(a, b)); show("min16", _mm_min_epi16(a, b)); show("max16", _mm_max_epi16(a, b)); show("avg8", _mm_avg_epu8(a, b)); show("sad", _mm_sad_epu8(a, b));
    show("and", _mm_and_si128(a, b)); show("or", _mm_or_si128(a, b)); show("xor", _mm_xor_si128(a, b)); show("andnot", _mm_andnot_si128(a, b));
    show("sll16", _mm_slli_epi16(a, 3)); show("sll32", _mm_slli_epi32(a, 5)); show("sll64", _mm_slli_epi64(a, 9)); show("srl16", _mm_srli_epi16(a, 2)); show("srl32", _mm_srli_epi32(a, 7)); show("srl64", _mm_srli_epi64(a, 33));
    show("sra16", _mm_srai_epi16(a, 4)); show("sra32", _mm_srai_epi32(a, 31)); show("sllbytes", _mm_slli_si128(a, 5)); show("srlbytes", _mm_srli_si128(a, 3));
    show("sllx", _mm_sll_epi32(a, _mm_cvtsi32_si128(4))); show("srax", _mm_sra_epi16(a, _mm_cvtsi32_si128(20)));
    show("shufd", _mm_shuffle_epi32(a, 0x1b)); show("shuflo", _mm_shufflelo_epi16(a, 0x39)); show("shufhi", _mm_shufflehi_epi16(a, 0x4e));
    show("unplo8", _mm_unpacklo_epi8(a, b)); show("unphi8", _mm_unpackhi_epi8(a, b)); show("unplo16", _mm_unpacklo_epi16(a, b)); show("unphi32", _mm_unpackhi_epi32(a, b)); show("unplo64", _mm_unpacklo_epi64(a, b)); show("unphi64", _mm_unpackhi_epi64(a, b));
    show("packss16", _mm_packs_epi16(a, b)); show("packus16", _mm_packus_epi16(a, b)); show("packss32", _mm_packs_epi32(a, b));
    say("movemask", _mm_movemask_epi8(a));
    __m128d da = _mm_set_pd(-2.5, 1.25), db = _mm_set_pd(4.0, -0.5);
    showd("addpd", _mm_add_pd(da, db)); showd("mulpd", _mm_mul_pd(da, db)); showd("divpd", _mm_div_pd(da, db)); showd("sqrtpd", _mm_sqrt_pd(_mm_set_pd(9.0, 2.0))); showd("minpd", _mm_min_pd(da, db)); showd("maxpd", _mm_max_pd(da, db));
    showd("cmpltpd", _mm_cmplt_pd(da, db)); showd("cmpeqpd", _mm_cmpeq_pd(da, da)); showd("shufpd", _mm_shuffle_pd(da, db, 1)); showd("unpckhpd", _mm_unpackhi_pd(da, db)); showd("unpcklpd", _mm_unpacklo_pd(da, db));
    say("movmskpd", _mm_movemask_pd(da));
    __m128 fa = _mm_set_ps(1.5f, -2.0f, 3.25f, 0.5f), fb = _mm_set_ps(-1.0f, 4.0f, 0.5f, 8.0f);
    showf("addps", _mm_add_ps(fa, fb)); showf("subps", _mm_sub_ps(fa, fb)); showf("mulps", _mm_mul_ps(fa, fb)); showf("divps", _mm_div_ps(fa, fb)); showf("sqrtps", _mm_sqrt_ps(_mm_set_ps(1.0f, 4.0f, 9.0f, 16.0f)));
    showf("minps", _mm_min_ps(fa, fb)); showf("maxps", _mm_max_ps(fa, fb)); showf("cmpleps", _mm_cmple_ps(fa, fb)); showf("cmpnltps", _mm_cmpnlt_ps(fa, fb)); showf("cmpunordps", _mm_cmpunord_ps(fa, fb));
    showf("shufps", _mm_shuffle_ps(fa, fb, 0x1b)); showf("unpckhps", _mm_unpackhi_ps(fa, fb)); showf("unpcklps", _mm_unpacklo_ps(fa, fb));
    say("movmskps", _mm_movemask_ps(fa));
    show("cvtps2dq", _mm_cvtps_epi32(fa)); show("cvttps2dq", _mm_cvttps_epi32(_mm_set_ps(1.9f, -1.9f, 2.5f, -2.5f))); showf("cvtdq2ps", _mm_cvtepi32_ps(a)); showd("cvtdq2pd", _mm_cvtepi32_pd(a)); showd("cvtps2pd", _mm_cvtps_pd(fa)); showf("cvtpd2ps", _mm_cvtpd_ps(da)); show("cvttpd2dq", _mm_cvttpd_epi32(da));
    return 0;
}
