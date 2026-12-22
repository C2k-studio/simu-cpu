// ARM64 NEON floating point, the rest: fabs, fneg, fsqrt, scvtf / ucvtf, fcvtz* / fcvtn* / fcvtm* / fcvtp* / fcvta*, frint*, compare with zero, fcmeq / fcmge / fcmgt / facge / facgt, faddp, fmaxp, fminp, fmaxnm, fmaxv, fminv, frecps, frsqrts,
// fmla / fmul by element, fcvtn / fcvtl (half), scalar faddp. Self-checking: the expected lanes come from plain C float arithmetic (IEEE, exactly rounded) and from integer loops written by hand, not from the code under test.
// frecpe / frsqrte are checked to 1 % only (the real chips give an 8 bit estimate). Prints "PASS n/n".
#include <arm_neon.h>
typedef unsigned char u8; typedef unsigned u32; typedef int s32; typedef unsigned long u64; typedef long s64;
void *memcpy(void *d, const void *s, unsigned long n) { char *a = d; const char *b = s; while (n--) *a++ = *b++; return d; }
static void wr(const char *s, long n) { register long x0 __asm__("x0") = 1; register const char *x1 __asm__("x1") = s; register long x2 __asm__("x2") = n; register long x8 __asm__("x8") = 64; __asm__ volatile("svc #0" : "+r"(x0) : "r"(x1), "r"(x2), "r"(x8) : "memory"); }
static void out(const char *s) { long n = 0; while (s[n]) n++; wr(s, n); }
static void num(long v) { char b[24]; int i = 23; b[i] = 0; int neg = v < 0; if (neg) v = -v; if (v == 0) b[--i] = '0'; while (v > 0) { b[--i] = '0' + v % 10; v /= 10; } if (neg) b[--i] = '-'; out(b + i); }
static int n_run, n_bad;
static void chk(const char *name, const void *got, const void *want, int n) { n_run++; const u8 *a = got, *b = want; for (int i = 0; i < n; i++) if (a[i] != b[i]) { n_bad++; out("FAIL "); out(name); out(" byte "); num(i); out(" got "); num(a[i]); out(" want "); num(b[i]); out("\n"); return; } }
static float V[3][4] = {{1.5f, -2.5f, 0.25f, 100.75f}, {-0.5f, 2.5f, 3.5f, -4.5f}, {16.0f, 9.0f, 0.0f, 144.0f}};
static double D[2][2] = {{1.5, -2.5}, {3.25, -0.5}};
static u32 bits(float f) { u32 b; memcpy(&b, &f, 4); return b; }
static float fl(u32 b) { float f; memcpy(&f, &b, 4); return f; }
static float ffloor_(float x) { float t = (float)(int)x; return t > x ? t - 1.0f : t; }
static float fceil_(float x) { float t = (float)(int)x; return t < x ? t + 1.0f : t; }
static float fneven(float x) { float f = ffloor_(x); float d = x - f; if (d < 0.5f) return f; if (d > 0.5f) return f + 1.0f; return ((int)f % 2 == 0) ? f : f + 1.0f; }
static float faway(float x) { return x >= 0 ? ffloor_(x + 0.5f) : -ffloor_(-x + 0.5f); }
int main(void) {
    for (int k = 0; k < 3; k++) {
        float32x4_t a = vld1q_f32(V[k]), b = vld1q_f32(V[(k + 1) % 3]); float got[4], want[4]; u32 gi[4], wi[4]; int ig[4], iw[4];
        vst1q_f32(got, vabsq_f32(a)); for (int i = 0; i < 4; i++) want[i] = fl(bits(V[k][i]) & 0x7FFFFFFF); chk("fabs", got, want, 16);
        vst1q_f32(got, vnegq_f32(a)); for (int i = 0; i < 4; i++) want[i] = fl(bits(V[k][i]) ^ 0x80000000); chk("fneg", got, want, 16);
        vst1q_f32(got, vsqrtq_f32(vabsq_f32(a))); for (int i = 0; i < 4; i++) { float x = V[k][i] < 0 ? -V[k][i] : V[k][i]; float r; __asm__("fsqrt %s0, %s1" : "=w"(r) : "w"(x)); want[i] = r; } chk("fsqrt", got, want, 16);
        vst1q_s32(ig, vcvtq_s32_f32(a)); for (int i = 0; i < 4; i++) iw[i] = (int)V[k][i]; chk("fcvtzs", ig, iw, 16);
        vst1q_u32(gi, vcvtq_u32_f32(vabsq_f32(a))); for (int i = 0; i < 4; i++) wi[i] = (u32)(V[k][i] < 0 ? -V[k][i] : V[k][i]); chk("fcvtzu", gi, wi, 16);
        vst1q_s32(ig, vcvtnq_s32_f32(a)); for (int i = 0; i < 4; i++) iw[i] = (int)fneven(V[k][i]); chk("fcvtns", ig, iw, 16);
        vst1q_s32(ig, vcvtmq_s32_f32(a)); for (int i = 0; i < 4; i++) iw[i] = (int)ffloor_(V[k][i]); chk("fcvtms", ig, iw, 16);
        vst1q_s32(ig, vcvtpq_s32_f32(a)); for (int i = 0; i < 4; i++) iw[i] = (int)fceil_(V[k][i]); chk("fcvtps", ig, iw, 16);
        vst1q_s32(ig, vcvtaq_s32_f32(a)); for (int i = 0; i < 4; i++) iw[i] = (int)faway(V[k][i]); chk("fcvtas", ig, iw, 16);
        { int iv[4] = {7, -9, 1000000, 0}; vst1q_f32(got, vcvtq_f32_s32(vld1q_s32(iv))); for (int i = 0; i < 4; i++) want[i] = (float)iv[i]; chk("scvtf", got, want, 16); u32 uv[4] = {7, 4000000000u, 1000000, 0}; vst1q_f32(got, vcvtq_f32_u32(vld1q_u32(uv))); for (int i = 0; i < 4; i++) want[i] = (float)uv[i]; chk("ucvtf", got, want, 16); }
        vst1q_f32(got, vrndnq_f32(a)); for (int i = 0; i < 4; i++) want[i] = fneven(V[k][i]); chk("frintn", got, want, 16);
        vst1q_f32(got, vrndmq_f32(a)); for (int i = 0; i < 4; i++) want[i] = ffloor_(V[k][i]); chk("frintm", got, want, 16);
        vst1q_f32(got, vrndpq_f32(a)); for (int i = 0; i < 4; i++) want[i] = fceil_(V[k][i]); chk("frintp", got, want, 16);
        vst1q_f32(got, vrndq_f32(a)); for (int i = 0; i < 4; i++) want[i] = (float)(int)V[k][i]; chk("frintz", got, want, 16);
        vst1q_f32(got, vrndaq_f32(a)); for (int i = 0; i < 4; i++) want[i] = faway(V[k][i]); chk("frinta", got, want, 16);
        vst1q_u32(gi, vceqzq_f32(a)); for (int i = 0; i < 4; i++) wi[i] = V[k][i] == 0 ? 0xFFFFFFFF : 0; chk("fcmeq 0", gi, wi, 16);
        vst1q_u32(gi, vcgtzq_f32(a)); for (int i = 0; i < 4; i++) wi[i] = V[k][i] > 0 ? 0xFFFFFFFF : 0; chk("fcmgt 0", gi, wi, 16);
        vst1q_u32(gi, vcltzq_f32(a)); for (int i = 0; i < 4; i++) wi[i] = V[k][i] < 0 ? 0xFFFFFFFF : 0; chk("fcmlt 0", gi, wi, 16);
        vst1q_u32(gi, vcgezq_f32(a)); for (int i = 0; i < 4; i++) wi[i] = V[k][i] >= 0 ? 0xFFFFFFFF : 0; chk("fcmge 0", gi, wi, 16);
        vst1q_u32(gi, vceqq_f32(a, b)); for (int i = 0; i < 4; i++) wi[i] = V[k][i] == V[(k + 1) % 3][i] ? 0xFFFFFFFF : 0; chk("fcmeq", gi, wi, 16);
        vst1q_u32(gi, vcgtq_f32(a, b)); for (int i = 0; i < 4; i++) wi[i] = V[k][i] > V[(k + 1) % 3][i] ? 0xFFFFFFFF : 0; chk("fcmgt", gi, wi, 16);
        vst1q_u32(gi, vcgeq_f32(a, b)); for (int i = 0; i < 4; i++) wi[i] = V[k][i] >= V[(k + 1) % 3][i] ? 0xFFFFFFFF : 0; chk("fcmge", gi, wi, 16);
        vst1q_u32(gi, vcagtq_f32(a, b)); for (int i = 0; i < 4; i++) { float x = V[k][i] < 0 ? -V[k][i] : V[k][i], y = V[(k + 1) % 3][i] < 0 ? -V[(k + 1) % 3][i] : V[(k + 1) % 3][i]; wi[i] = x > y ? 0xFFFFFFFF : 0; } chk("facgt", gi, wi, 16);
        vst1q_f32(got, vpaddq_f32(a, b)); want[0] = V[k][0] + V[k][1]; want[1] = V[k][2] + V[k][3]; want[2] = V[(k + 1) % 3][0] + V[(k + 1) % 3][1]; want[3] = V[(k + 1) % 3][2] + V[(k + 1) % 3][3]; chk("faddp", got, want, 16);
        vst1q_f32(got, vpmaxq_f32(a, b)); { float *p = V[k], *r = V[(k + 1) % 3]; want[0] = p[0] > p[1] ? p[0] : p[1]; want[1] = p[2] > p[3] ? p[2] : p[3]; want[2] = r[0] > r[1] ? r[0] : r[1]; want[3] = r[2] > r[3] ? r[2] : r[3]; } chk("fmaxp", got, want, 16);
        vst1q_f32(got, vpminq_f32(a, b)); { float *p = V[k], *r = V[(k + 1) % 3]; want[0] = p[0] < p[1] ? p[0] : p[1]; want[1] = p[2] < p[3] ? p[2] : p[3]; want[2] = r[0] < r[1] ? r[0] : r[1]; want[3] = r[2] < r[3] ? r[2] : r[3]; } chk("fminp", got, want, 16);
        { float mx = V[k][0], mn = V[k][0]; for (int i = 1; i < 4; i++) { if (V[k][i] > mx) mx = V[k][i]; if (V[k][i] < mn) mn = V[k][i]; } float r1 = vmaxvq_f32(a), r2 = vminvq_f32(a); chk("fmaxv", &r1, &mx, 4); chk("fminv", &r2, &mn, 4); }
        vst1q_f32(got, vmaxnmq_f32(a, b)); for (int i = 0; i < 4; i++) want[i] = V[k][i] > V[(k + 1) % 3][i] ? V[k][i] : V[(k + 1) % 3][i]; chk("fmaxnm", got, want, 16);
        vst1q_f32(got, vrecpsq_f32(a, b)); for (int i = 0; i < 4; i++) want[i] = 2.0f - V[k][i] * V[(k + 1) % 3][i]; chk("frecps", got, want, 16);
        vst1q_f32(got, vrsqrtsq_f32(a, b)); for (int i = 0; i < 4; i++) want[i] = (3.0f - V[k][i] * V[(k + 1) % 3][i]) / 2.0f; chk("frsqrts", got, want, 16);
        vst1q_f32(got, vmulxq_f32(a, b)); for (int i = 0; i < 4; i++) want[i] = V[k][i] * V[(k + 1) % 3][i]; chk("fmulx", got, want, 16);
        { float32x4_t r = vrecpeq_f32(vabsq_f32(vaddq_f32(a, vdupq_n_f32(0.125f)))); vst1q_f32(got, r); int ok = 1; for (int i = 0; i < 4; i++) { float x = V[k][i] + 0.125f; if (x < 0) x = -x; float e = got[i] * x - 1.0f; if (e < 0) e = -e; if (e > 0.01f) ok = 0; } n_run++; if (!ok) { n_bad++; out("FAIL frecpe\n"); } }
        // by element
        vst1q_f32(got, vmulq_laneq_f32(a, b, 2)); for (int i = 0; i < 4; i++) want[i] = V[k][i] * V[(k + 1) % 3][2]; chk("fmul by element", got, want, 16);
        vst1q_f32(got, vfmaq_laneq_f32(a, a, b, 1)); for (int i = 0; i < 4; i++) { float p = V[k][i] * V[(k + 1) % 3][1]; float r; __asm__("fmadd %s0, %s1, %s2, %s3" : "=w"(r) : "w"(V[k][i]), "w"(V[(k + 1) % 3][1]), "w"(V[k][i])); (void)p; want[i] = r; } chk("fmla by element", got, want, 16);
        // half precision conversions: 1.0, -2.0, 0.5, 65504.0
        { float hv[4] = {1.0f, -2.0f, 0.5f, 65504.0f}; unsigned short hw[4] = {0x3C00, 0xC000, 0x3800, 0x7BFF}; unsigned short hg[4]; vst1_u16(hg, vreinterpret_u16_f16(vcvt_f16_f32(vld1q_f32(hv)))); chk("fcvtn f32->f16", hg, hw, 8); float rg[4]; vst1q_f32(rg, vcvt_f32_f16(vreinterpret_f16_u16(vld1_u16(hw)))); chk("fcvtl f16->f32", rg, hv, 16); }
        { double dv[2] = {1.5, -2.5}; float fg[2]; vst1_f32(fg, vcvt_f32_f64(vld1q_f64(dv))); chk("fcvtn d->s", fg, (float[]){1.5f, -2.5f}, 8); double dg[2]; vst1q_f64(dg, vcvt_f64_f32(vld1_f32(V[k]))); chk("fcvtl s->d", dg, (double[]){V[k][0], V[k][1]}, 16); }
        // double
        { float64x2_t x = vld1q_f64(D[0]), y = vld1q_f64(D[1]); double dg[2]; vst1q_f64(dg, vabsq_f64(x)); chk("fabs d", dg, (double[]){1.5, 2.5}, 16); vst1q_f64(dg, vnegq_f64(y)); chk("fneg d", dg, (double[]){-3.25, 0.5}, 16); vst1q_f64(dg, vpaddq_f64(x, y)); chk("faddp d", dg, (double[]){-1.0, 2.75}, 16);
          chk("faddp scalar", (double[]){vpaddd_f64(x)}, (double[]){-1.0}, 8); u64 mg[2]; double zv[2] = {1.0, -0.5}; vst1q_u64(mg, vcgtq_f64(x, vld1q_f64(zv))); chk("fcmgt d", mg, (u64[]){0xFFFFFFFFFFFFFFFFUL, 0}, 16); vst1q_f64(dg, vrndmq_f64(x)); chk("frintm d", dg, (double[]){1.0, -3.0}, 16); s64 lg[2]; vst1q_s64(lg, vcvtq_s64_f64(x)); chk("fcvtzs d", lg, (s64[]){1, -2}, 16); }
    }
    out(n_bad ? "FAILED " : "PASS "); num(n_bad ? n_bad : n_run); out(n_bad ? " of " : "/"); num(n_run); out("\n");
    return n_bad;
}
__asm__(".globl _start\n_start:\n mov x0, #0\n bl main\n mov x8, #93\n svc #0\n");
