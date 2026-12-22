// SIM-CPU group 4 (and a fixed old bug: movsldup / movshdup were decoded as movlps / movhps): haddps/pd, hsubps/pd, addsubps/pd, lddqu, rcpps (checked to 12 bits), maskmovdqu, phminposuw, dpps, dppd, mpsadbw. The expected output is what qemu-x86_64 prints (compared at five levels by test_x86.sh).
#include <pmmintrin.h>
#include <smmintrin.h>
#include "rt.h"
#define T __attribute__((target("sse4.1,sse3"), noinline))
static float fa[3][4] = {{1.0f, 2.0f, 3.0f, 4.0f}, {0.5f, -2.0f, 0.25f, 8.0f}, {16.0f, 9.0f, 4.0f, 1.0f}};
static double da[3][2] = {{1.0, 2.0}, {0.5, -2.0}, {16.0, 9.0}};
static unsigned char by[4][16] = {{1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16}, {200,100,50,25,12,6,3,1,255,0,128,64,32,16,8,4}, {0}, {9,8,7,6,5,4,3,2,1,0,255,254,253,252,251,250}};
static unsigned short wd[4][8] = {{5,3,9,3,7,8,3,6}, {65535,65534,1,2,3,4,5,6}, {0,0,0,0,0,0,0,0}, {10,9,8,7,6,5,4,3}};
T static void p4(const char *n, __m128i v) { u64 o[2]; _mm_storeu_si128((__m128i *)o, v); puts_(n); puts_(" "); putx(o[1]); puts_(" "); putx(o[0]); nl(); }
#define PF(n, v) p4(n, _mm_castps_si128(v))
#define PD(n, v) p4(n, _mm_castpd_si128(v))
T static void run(int i, int j) {
    __m128 a = _mm_loadu_ps(fa[i]), b = _mm_loadu_ps(fa[j]); __m128d c = _mm_loadu_pd(da[i]), d = _mm_loadu_pd(da[j]);
    PF("haddps", _mm_hadd_ps(a, b)); PF("hsubps", _mm_hsub_ps(a, b)); PF("addsubps", _mm_addsub_ps(a, b));
    PD("haddpd", _mm_hadd_pd(c, d)); PD("hsubpd", _mm_hsub_pd(c, d)); PD("addsubpd", _mm_addsub_pd(c, d));
    PF("dpps1", _mm_dp_ps(a, b, 0xff)); PF("dpps2", _mm_dp_ps(a, b, 0x71)); PF("dpps3", _mm_dp_ps(a, b, 0xf5)); PD("dppd", _mm_dp_pd(c, d, 0x31)); PD("dppd2", _mm_dp_pd(c, d, 0xff));
    // rcpps is an approximation on a chip: compare to 12 bits
    __m128 rc = _mm_rcp_ps(a), rs = _mm_rsqrt_ps(a); float o[4], q[4]; _mm_storeu_ps(o, rc); _mm_storeu_ps(q, rs);
    for (int k = 0; k < 4; k++) { putx(*(unsigned *)&o[k]); puts_(" "); putx(*(unsigned *)&q[k]); nl(); float e = o[k] * fa[i][k] - 1.0f; if (e < 0) e = -e; float f = q[k] * q[k] * fa[i][k] - 1.0f; if (f < 0) f = -f; say("rcp", e < 0.001f); say("rsqrt", f < 0.001f); }
    PF("moveldup", _mm_moveldup_ps(a)); PF("movehdup", _mm_movehdup_ps(b)); PD("movddup", _mm_movedup_pd(c)); PD("loaddup", _mm_loaddup_pd(&da[j][1]));
    __m128i x = _mm_loadu_si128((const __m128i *)by[i]), y = _mm_loadu_si128((const __m128i *)by[j]), w = _mm_loadu_si128((const __m128i *)wd[i]);
    p4("lddqu", _mm_lddqu_si128((const __m128i *)by[j]));
    p4("mpsad0", _mm_mpsadbw_epu8(x, y, 0)); p4("mpsad5", _mm_mpsadbw_epu8(x, y, 5)); p4("mpsad7", _mm_mpsadbw_epu8(x, y, 7)); p4("phmin", _mm_minpos_epu16(w));
    char buf[16]; for (int k = 0; k < 16; k++) buf[k] = (char)0x5a; _mm_maskmoveu_si128(x, y, buf); p4("maskmov", _mm_loadu_si128((__m128i *)buf));
}
T int main(void) { for (int i = 0; i < 3; i++) for (int j = 0; j < 3; j++) run(i, j); for (int i = 0; i < 4; i++) { __m128i w = _mm_loadu_si128((const __m128i *)wd[i]); p4("phmin2", _mm_minpos_epu16(w)); } return 0; }
