// SIM-CPU groups 5 and 6: AVX, AVX2 and FMA3 through the intrinsics (256 bit and 128 bit forms): moves, broadcasts, packed integer arithmetic / logic / compare / min / max / multiply / shifts, shuffles, unpack / pack,
// permutes, blends, insert / extract of 128 bits, packed and scalar floats, movemask, ptest, FMA (all forms). The expected output is what qemu-x86_64 prints (test_x86.sh compares simucli with it at five optimisation levels).
#include <immintrin.h>
#include "rt.h"
#define T __attribute__((target("avx2,fma,f16c"), noinline))
static u64 pat[][4] = {{0, 0, 0, 0}, {1, 2, 3, 4}, {0x8000000000000000UL, 0x7fffffffffffffffUL, 0x0123456789abcdefUL, 0xfedcba9876543210UL}, {0xffffffffffffffffUL, 0xffffffffffffffffUL, 0, 0xffffffffffffffffUL},
    {0x00ff00ff80008000UL, 0x7f7f808001010202UL, 0x0000800000007fffUL, 0xffff8000ffff7fffUL}, {0x0000000300000002UL, 0x0000000700000001UL, 0x0000001f0000000fUL, 0x0000002000000005UL}};
#define NP (sizeof(pat) / sizeof(pat[0]))
static float fpat[][8] = {{1.0f, 2.0f, 3.0f, 4.0f, 5.0f, 6.0f, 7.0f, 8.0f}, {0.5f, -2.0f, 0.25f, 8.0f, -1.5f, 100.0f, 0.0f, -0.0f}, {16.0f, 9.0f, 4.0f, 1.0f, 0.0f, 25.0f, 64.0f, 36.0f}};
static double dpat[][4] = {{1.0, 2.0, 3.0, 4.0}, {0.5, -2.0, 0.25, 8.0}, {16.0, 9.0, 4.0, 1.0}};
T static void p8(const char *n, __m256i v) { u64 o[4]; _mm256_storeu_si256((__m256i *)o, v); puts_(n); for (int i = 3; i >= 0; i--) { puts_(" "); putx(o[i]); } nl(); }
static void p4(const char *n, __m128i v) { u64 o[2]; _mm_storeu_si128((__m128i *)o, v); puts_(n); for (int i = 1; i >= 0; i--) { puts_(" "); putx(o[i]); } nl(); }
#define PS(n, v) p8(n, _mm256_castps_si256(v))
#define PD(n, v) p8(n, _mm256_castpd_si256(v))
T static __m256i ld(int i) { return _mm256_loadu_si256((const __m256i *)pat[i]); }
T static void run(int i, int j) {
    __m256i a = ld(i), b = ld(j);
    p8("add8", _mm256_add_epi8(a, b)); p8("add16", _mm256_add_epi16(a, b)); p8("add32", _mm256_add_epi32(a, b)); p8("add64", _mm256_add_epi64(a, b));
    p8("sub8", _mm256_sub_epi8(a, b)); p8("sub16", _mm256_sub_epi16(a, b)); p8("sub32", _mm256_sub_epi32(a, b)); p8("sub64", _mm256_sub_epi64(a, b));
    p8("and", _mm256_and_si256(a, b)); p8("andnot", _mm256_andnot_si256(a, b)); p8("or", _mm256_or_si256(a, b)); p8("xor", _mm256_xor_si256(a, b));
    p8("cmpeq8", _mm256_cmpeq_epi8(a, b)); p8("cmpeq16", _mm256_cmpeq_epi16(a, b)); p8("cmpeq32", _mm256_cmpeq_epi32(a, b)); p8("cmpeq64", _mm256_cmpeq_epi64(a, b));
    p8("cmpgt8", _mm256_cmpgt_epi8(a, b)); p8("cmpgt16", _mm256_cmpgt_epi16(a, b)); p8("cmpgt32", _mm256_cmpgt_epi32(a, b)); p8("cmpgt64", _mm256_cmpgt_epi64(a, b));
    p8("minu8", _mm256_min_epu8(a, b)); p8("mins16", _mm256_min_epi16(a, b)); p8("mins32", _mm256_min_epi32(a, b)); p8("minu32", _mm256_min_epu32(a, b));
    p8("maxu8", _mm256_max_epu8(a, b)); p8("maxs16", _mm256_max_epi16(a, b)); p8("maxs32", _mm256_max_epi32(a, b)); p8("maxu32", _mm256_max_epu32(a, b));
    p8("mullo16", _mm256_mullo_epi16(a, b)); p8("mullo32", _mm256_mullo_epi32(a, b)); p8("mulhi16", _mm256_mulhi_epi16(a, b)); p8("mulhiu16", _mm256_mulhi_epu16(a, b));
    p8("mul32", _mm256_mul_epu32(a, b)); p8("madd16", _mm256_madd_epi16(a, b));
    p8("adds8", _mm256_adds_epi8(a, b)); p8("addsu8", _mm256_adds_epu8(a, b)); p8("subs16", _mm256_subs_epi16(a, b)); p8("subsu16", _mm256_subs_epu16(a, b)); p8("avg8", _mm256_avg_epu8(a, b));
    p8("unpcklo8", _mm256_unpacklo_epi8(a, b)); p8("unpckhi16", _mm256_unpackhi_epi16(a, b)); p8("unpcklo32", _mm256_unpacklo_epi32(a, b)); p8("unpckhi64", _mm256_unpackhi_epi64(a, b));
    p8("packs16", _mm256_packs_epi16(a, b)); p8("packus16", _mm256_packus_epi16(a, b)); p8("packs32", _mm256_packs_epi32(a, b)); p8("packus32", _mm256_packus_epi32(a, b));
    p8("shufb", _mm256_shuffle_epi8(a, b)); p8("shufd", _mm256_shuffle_epi32(a, 0x1b)); p8("alignr", _mm256_alignr_epi8(a, b, 5));
    p8("perm2f", _mm256_permute2x128_si256(a, b, 0x31)); p8("perm2z", _mm256_permute2x128_si256(a, b, 0x80)); p8("perm4x64", _mm256_permute4x64_epi64(a, 0x93)); p8("permd", _mm256_permutevar8x32_epi32(a, b));
    p8("blendd", _mm256_blend_epi32(a, b, 0xa5)); p8("blendw", _mm256_blend_epi16(a, b, 0x5a)); p8("blendvb", _mm256_blendv_epi8(a, b, ld((i + j) % NP)));
    p8("insert128", _mm256_inserti128_si256(a, _mm256_castsi256_si128(b), 1)); p4("extract128", _mm256_extracti128_si256(a, 1));
    p8("sllv32", _mm256_sllv_epi32(a, b)); p8("srlv64", _mm256_srlv_epi64(a, b)); p8("srav32", _mm256_srav_epi32(a, b));
    p8("slli16", _mm256_slli_epi16(a, 3)); p8("srli32", _mm256_srli_epi32(a, 5)); p8("srai16", _mm256_srai_epi16(a, 4)); p8("srli64", _mm256_srli_epi64(a, 9)); p8("slli64", _mm256_slli_epi64(a, 7));
    p8("srli_si", _mm256_srli_si256(a, 5)); p8("slli_si", _mm256_slli_si256(a, 3));
    say("movemask8", _mm256_movemask_epi8(a)); say("testz", _mm256_testz_si256(a, b)); say("testc", _mm256_testc_si256(a, b));
    p8("hadd16", _mm256_hadd_epi16(a, b)); p8("hadd32", _mm256_hadd_epi32(a, b)); p8("hsub16", _mm256_hsub_epi16(a, b)); p8("hsub32", _mm256_hsub_epi32(a, b)); p8("hadds16", _mm256_hadds_epi16(a, b)); p8("hsubs16", _mm256_hsubs_epi16(a, b)); p8("sad", _mm256_sad_epu8(a, b));
    p8("abs8", _mm256_abs_epi8(a)); p8("abs32", _mm256_abs_epi32(a));
    // 128 bit forms (the upper half of the destination is cleared)
    __m128i x = _mm256_castsi256_si128(a), y = _mm256_castsi256_si128(b);
    p4("x_add32", _mm_add_epi32(x, y)); p4("x_xor", _mm_xor_si128(x, y)); p4("x_shufb", _mm_shuffle_epi8(x, y)); p4("x_unpcklo8", _mm_unpacklo_epi8(x, y)); p4("x_mullo32", _mm_mullo_epi32(x, y));
    p8("zext", _mm256_zextsi128_si256(_mm_add_epi8(x, y)));
}
T static void runf(int i, int j) {
    __m256 a = _mm256_loadu_ps(fpat[i]), b = _mm256_loadu_ps(fpat[j]);
    PS("addps", _mm256_add_ps(a, b)); PS("subps", _mm256_sub_ps(a, b)); PS("mulps", _mm256_mul_ps(a, b)); PS("divps", _mm256_div_ps(a, _mm256_add_ps(b, _mm256_set1_ps(1.0f))));
    PS("minps", _mm256_min_ps(a, b)); PS("maxps", _mm256_max_ps(a, b)); PS("sqrtps", _mm256_sqrt_ps(_mm256_mul_ps(b, b)));
    PS("andps", _mm256_and_ps(a, b)); PS("xorps", _mm256_xor_ps(a, b)); PS("orps", _mm256_or_ps(a, b)); PS("andnps", _mm256_andnot_ps(a, b));
    PS("unpcklps", _mm256_unpacklo_ps(a, b)); PS("unpckhps", _mm256_unpackhi_ps(a, b)); PS("shufps", _mm256_shuffle_ps(a, b, 0x4e)); PS("permilps", _mm256_permute_ps(a, 0x1b));
    PS("blendps", _mm256_blend_ps(a, b, 0x93)); PS("perm2f128", _mm256_permute2f128_ps(a, b, 0x20)); PS("roundps", _mm256_round_ps(a, _MM_FROUND_TO_NEG_INF | _MM_FROUND_NO_EXC));
    say("movmskps", _mm256_movemask_ps(b));
    PS("fmadd", _mm256_fmadd_ps(a, b, a)); PS("fmsub", _mm256_fmsub_ps(a, b, a)); PS("fnmadd", _mm256_fnmadd_ps(a, b, a)); PS("fnmsub", _mm256_fnmsub_ps(a, b, a));
    PS("fmaddsub", _mm256_fmaddsub_ps(a, b, a)); PS("fmsubadd", _mm256_fmsubadd_ps(a, b, a));
    __m128 x = _mm256_castps256_ps128(a), y = _mm256_castps256_ps128(b);
    p4("x_addps", _mm_castps_si128(_mm_add_ps(x, y))); p4("x_addss", _mm_castps_si128(_mm_add_ss(x, y))); p4("x_mulss", _mm_castps_si128(_mm_mul_ss(x, y))); p4("x_subss", _mm_castps_si128(_mm_sub_ss(x, y)));
    p4("x_fmaddss", _mm_castps_si128(_mm_fmadd_ss(x, y, x))); p4("x_fnmaddps", _mm_castps_si128(_mm_fnmadd_ps(x, y, x)));
    __m256d c = _mm256_loadu_pd(dpat[i % 3]), d = _mm256_loadu_pd(dpat[j % 3]);
    PD("addpd", _mm256_add_pd(c, d)); PD("subpd", _mm256_sub_pd(c, d)); PD("mulpd", _mm256_mul_pd(c, d)); PD("divpd", _mm256_div_pd(c, _mm256_add_pd(d, _mm256_set1_pd(1.0))));
    PD("minpd", _mm256_min_pd(c, d)); PD("maxpd", _mm256_max_pd(c, d)); PD("sqrtpd", _mm256_sqrt_pd(_mm256_mul_pd(d, d))); PD("xorpd", _mm256_xor_pd(c, d));
    PD("fmaddpd", _mm256_fmadd_pd(c, d, c)); PD("fnmsubpd", _mm256_fnmsub_pd(c, d, c)); PD("fmaddsubpd", _mm256_fmaddsub_pd(c, d, c));
    PD("permpd", _mm256_permute4x64_pd(c, 0x4b)); PD("blendpd", _mm256_blend_pd(c, d, 5)); PD("shufpd", _mm256_shuffle_pd(c, d, 0x5)); PD("unpcklpd", _mm256_unpacklo_pd(c, d));
    __m128d e = _mm256_castpd256_pd128(c), f = _mm256_castpd256_pd128(d);
    p4("x_addsd", _mm_castpd_si128(_mm_add_sd(e, f))); p4("x_divsd", _mm_castpd_si128(_mm_div_sd(e, _mm_add_sd(f, _mm_set_sd(1.0))))); p4("x_fmaddsd", _mm_castpd_si128(_mm_fmadd_sd(e, f, e)));
    PS("cvtdq2ps", _mm256_cvtepi32_ps(_mm256_cvtps_epi32(_mm256_mul_ps(a, b)))); p8("cvtps2dq", _mm256_cvtps_epi32(_mm256_mul_ps(a, _mm256_set1_ps(1.5f)))); p8("cvttps2dq", _mm256_cvttps_epi32(_mm256_mul_ps(b, _mm256_set1_ps(-1.5f))));
    p8("cvtps2dq_big", _mm256_cvtps_epi32(_mm256_mul_ps(a, _mm256_set1_ps(1e10f)))); PD("cvtps2pd", _mm256_cvtps_pd(_mm256_castps256_ps128(b)));
    PS("cmpeq", _mm256_cmp_ps(a, b, _CMP_EQ_OQ)); PS("cmplt", _mm256_cmp_ps(a, b, _CMP_LT_OQ)); PS("cmple", _mm256_cmp_ps(a, b, _CMP_LE_OQ)); PS("cmpneq", _mm256_cmp_ps(a, b, _CMP_NEQ_UQ));
    PS("cmpunord", _mm256_cmp_ps(a, _mm256_div_ps(b, _mm256_setzero_ps()), _CMP_UNORD_Q)); PS("cmpge", _mm256_cmp_ps(a, b, _CMP_GE_OQ)); PS("cmpgt", _mm256_cmp_ps(a, b, _CMP_GT_OQ));
    PD("cmppd", _mm256_cmp_pd(_mm256_loadu_pd(dpat[i % 3]), _mm256_loadu_pd(dpat[j % 3]), _CMP_LT_OQ));
    p4("x_cmpss", _mm_castps_si128(_mm_cmp_ss(x, y, _CMP_LE_OQ))); p4("x_cmpsd", _mm_castpd_si128(_mm_cmp_sd(_mm256_castpd256_pd128(_mm256_loadu_pd(dpat[i % 3])), _mm256_castpd256_pd128(_mm256_loadu_pd(dpat[j % 3])), _CMP_NLT_UQ)));
    say("comiss", _mm_comilt_ss(x, y) * 4 + _mm_comieq_ss(x, y) * 2 + _mm_ucomigt_ss(x, y)); say("comisd", _mm_comilt_sd(_mm256_castpd256_pd128(c), _mm256_castpd256_pd128(d)) * 2 + _mm_comieq_sd(_mm256_castpd256_pd128(c), _mm256_castpd256_pd128(d)));
    say("testps", _mm256_testz_ps(a, b) * 4 + _mm256_testc_ps(a, b) * 2 + _mm256_testz_pd(c, d));
    say("cvtsi2sd", 0); p4("x_cvtsi2ss", _mm_castps_si128(_mm_cvtsi32_ss(x, (int)(i * 1000 - 77)))); p4("x_cvtsi2sd", _mm_castpd_si128(_mm_cvtsi64_sd(e, (long long)i * 1234567890123LL - 5)));
    say("cvttss2si", _mm_cvttss_si32(_mm_mul_ss(y, _mm_set_ss(-3.7f)))); say("cvttsd2si64", _mm_cvttsd_si64(_mm_mul_sd(f, _mm_set_sd(-3.7e10)))); say("cvttss2si_big", _mm_cvttss_si32(_mm_mul_ss(y, _mm_set_ss(1e12f))));
    PS("dpps", _mm256_dp_ps(a, b, 0xf1)); PS("dpps2", _mm256_dp_ps(a, b, 0x7e)); PS("dpps3", _mm256_dp_ps(a, b, 0xff));
    { float ho[8] = {0.0f, 1.0f, -2.5f, 65504.0f, 1e-7f, 0.333333f, 100000.0f, 5.96e-8f}; __m256 hv = _mm256_loadu_ps(ho); __m128i h = _mm256_cvtps_ph(_mm256_mul_ps(hv, _mm256_set1_ps((float)(i + 1))), 0); p4("cvtps2ph", h); PS("cvtph2ps", _mm256_cvtph_ps(h)); PS("cvtph2ps_x", _mm256_cvtph_ps(_mm_set_epi16(0x7c00, (short)0xfc00, 0x3c00, 0x0001, 0x03ff, 0x0400, (short)0x8000, 0x7bff))); }
    { u64 mem[4] = {0x1111111122222222UL, 0x3333333344444444UL, 0x5555555566666666UL, 0x7777777788888888UL}; __m256i mk = ld((i + j) % NP); p8("maskload32", _mm256_maskload_epi32((int *)mem, mk)); p8("maskload64", _mm256_maskload_epi64((long long *)mem, mk)); PS("maskloadps", _mm256_maskload_ps((float *)mem, mk));
      _mm256_maskstore_epi32((int *)mem, mk, ld(i)); p8("maskstored", _mm256_loadu_si256((__m256i *)mem)); _mm256_maskstore_epi64((long long *)mem, mk, ld(j)); p8("maskstoreq", _mm256_loadu_si256((__m256i *)mem)); }
    { int tab[32]; for (int q = 0; q < 32; q++) tab[q] = q * 1000 + 7; long long tq[16]; for (int q = 0; q < 16; q++) tq[q] = (long long)q * 0x100000001LL;
      __m256i ix = _mm256_setr_epi32(3, 0, 31, 5, 8, 8, 1, 30); __m256i mk = ld((i + j) % NP);
      p8("gatherdd", _mm256_i32gather_epi32(tab, ix, 4)); p8("gatherdd_m", _mm256_mask_i32gather_epi32(ld(i), tab, ix, mk, 4)); p8("gatherqd", _mm256_castsi128_si256(_mm256_i64gather_epi32(tab, _mm256_setr_epi64x(1, 30, 2, 9), 4)));
      p8("gatherdq", _mm256_i32gather_epi64(tq, _mm256_castsi256_si128(_mm256_setr_epi32(3, 0, 15, 5, 0, 0, 0, 0)), 8)); p8("gatherqq_m", _mm256_mask_i64gather_epi64(ld(j), tq, _mm256_setr_epi64x(1, 15, 2, 9), mk, 8));
      PS("gatherps", _mm256_i32gather_ps((float *)tab, ix, 4)); }
    PS("bcastss", _mm256_broadcast_ss(&fpat[i][3])); PD("bcastsd", _mm256_broadcast_sd(&dpat[i % 3][1]));
}
int main(void) {
    for (int i = 0; i < (int)NP; i++) for (int j = 0; j < (int)NP; j++) run(i, j);
    for (int i = 0; i < 3; i++) for (int j = 0; j < 3; j++) runf(i, j);
    return 0;
}
