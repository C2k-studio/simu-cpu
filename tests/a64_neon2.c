// ARM64 NEON, the third part: absolute difference (+ accumulate), saturating add / sub, sqdmulh / sqrdmulh, addp, across the lanes (addv, maxv, minv, addlv), long operations (addl, addw, subl, abdl, mull, mlal, mlsl, pmull), tbl / tbx,
// pairwise widening adds (addlp, adalp), compare with zero. Self-checking: the expected lanes come from plain C loops written by hand from the Arm manual rules, not from the code under test. Prints "PASS n/n".
#include <arm_neon.h>
typedef unsigned char u8; typedef signed char s8; typedef unsigned short u16; typedef short s16; typedef unsigned u32; typedef int s32; typedef unsigned long u64; typedef long s64;
void *memcpy(void *d, const void *s, unsigned long n) { char *a = d; const char *b = s; while (n--) *a++ = *b++; return d; }
static void wr(const char *s, long n) { register long x0 __asm__("x0") = 1; register const char *x1 __asm__("x1") = s; register long x2 __asm__("x2") = n; register long x8 __asm__("x8") = 64; __asm__ volatile("svc #0" : "+r"(x0) : "r"(x1), "r"(x2), "r"(x8) : "memory"); }
static void out(const char *s) { long n = 0; while (s[n]) n++; wr(s, n); }
static void num(long v) { char b[24]; int i = 23; b[i] = 0; int neg = v < 0; if (neg) v = -v; if (v == 0) b[--i] = '0'; while (v > 0) { b[--i] = '0' + v % 10; v /= 10; } if (neg) b[--i] = '-'; out(b + i); }
static int n_run, n_bad;
static void chk(const char *name, const void *got, const void *want, int n) { n_run++; const u8 *a = got, *b = want; for (int i = 0; i < n; i++) if (a[i] != b[i]) { n_bad++; out("FAIL "); out(name); out(" byte "); num(i); out(" got "); num(a[i]); out(" want "); num(b[i]); out("\n"); return; } }
static u8 A[16], B[16];
static void init(int k) { for (int i = 0; i < 16; i++) { A[i] = (u8)(i * 37 + 11 + k * 101); B[i] = (u8)(i * 91 + 5 + k * 53); } if (k & 1) { A[0] = 0x7F; A[1] = 0x80; A[2] = 0xFF; A[3] = 0x80; B[0] = 0x7F; B[1] = 0x80; B[2] = 0x01; B[3] = 0x7F; A[8] = 0x7F; A[9] = 0xFF; A[10] = 0x00; A[11] = 0x80; B[8] = 0xFF; B[9] = 0x7F; B[10] = 0x80; B[11] = 0x80; } }
static s64 sat(s64 v, int b) { s64 hi = (1LL << (b - 1)) - 1, lo = -hi - 1; return v > hi ? hi : v < lo ? lo : v; }
static s64 gets(const u8 *p, int bytes) { u64 v = 0; for (int c = bytes - 1; c >= 0; c--) v = (v << 8) | p[c]; return (s64)(v << (64 - 8 * bytes)) >> (64 - 8 * bytes); }
static u64 getu(const u8 *p, int bytes) { u64 v = 0; for (int c = bytes - 1; c >= 0; c--) v = (v << 8) | p[c]; return v; }
static void putv(u8 *p, int bytes, u64 v) { for (int c = 0; c < bytes; c++) p[c] = (u8)(v >> (8 * c)); }
int main(void) {
    for (int k = 0; k < 4; k++) {
        init(k); u8 got[32], want[32];
        uint8x16_t a = vld1q_u8(A), b = vld1q_u8(B);
        // absolute difference and accumulate
        vst1q_u8(got, vabdq_u8(a, b)); for (int i = 0; i < 16; i++) want[i] = A[i] > B[i] ? A[i] - B[i] : B[i] - A[i]; chk("uabd b", got, want, 16);
        vst1q_s8((s8 *)got, vabdq_s8(vreinterpretq_s8_u8(a), vreinterpretq_s8_u8(b))); for (int i = 0; i < 16; i++) { int x = (s8)A[i], y = (s8)B[i]; want[i] = (u8)(x > y ? x - y : y - x); } chk("sabd b", got, want, 16);
        vst1q_u16((u16 *)got, vabaq_u16(vreinterpretq_u16_u8(b), vreinterpretq_u16_u8(a), vreinterpretq_u16_u8(b))); for (int i = 0; i < 8; i++) { u32 x = getu(A + 2 * i, 2), y = getu(B + 2 * i, 2); putv(want + 2 * i, 2, (u16)(y + (x > y ? x - y : y - x))); } chk("uaba h", got, want, 16);
        // saturating
        vst1q_s8((s8 *)got, vqaddq_s8(vreinterpretq_s8_u8(a), vreinterpretq_s8_u8(b))); for (int i = 0; i < 16; i++) want[i] = (u8)sat((s8)A[i] + (s8)B[i], 8); chk("sqadd b", got, want, 16);
        vst1q_u8(got, vqaddq_u8(a, b)); for (int i = 0; i < 16; i++) { int v = A[i] + B[i]; want[i] = v > 255 ? 255 : v; } chk("uqadd b", got, want, 16);
        vst1q_s8((s8 *)got, vqsubq_s8(vreinterpretq_s8_u8(a), vreinterpretq_s8_u8(b))); for (int i = 0; i < 16; i++) want[i] = (u8)sat((s8)A[i] - (s8)B[i], 8); chk("sqsub b", got, want, 16);
        vst1q_u8(got, vqsubq_u8(a, b)); for (int i = 0; i < 16; i++) { int v = A[i] - B[i]; want[i] = v < 0 ? 0 : v; } chk("uqsub b", got, want, 16);
        vst1q_s16((s16 *)got, vqaddq_s16(vreinterpretq_s16_u8(a), vreinterpretq_s16_u8(b))); for (int i = 0; i < 8; i++) putv(want + 2 * i, 2, (u64)sat(gets(A + 2 * i, 2) + gets(B + 2 * i, 2), 16)); chk("sqadd h", got, want, 16);
        vst1q_s32((s32 *)got, vqsubq_s32(vreinterpretq_s32_u8(a), vreinterpretq_s32_u8(b))); for (int i = 0; i < 4; i++) putv(want + 4 * i, 4, (u64)sat(gets(A + 4 * i, 4) - gets(B + 4 * i, 4), 32)); chk("sqsub s", got, want, 16);
        // sqdmulh, sqrdmulh
        vst1q_s16((s16 *)got, vqdmulhq_s16(vreinterpretq_s16_u8(a), vreinterpretq_s16_u8(b))); for (int i = 0; i < 8; i++) putv(want + 2 * i, 2, (u64)sat((2 * gets(A + 2 * i, 2) * gets(B + 2 * i, 2)) >> 16, 16)); chk("sqdmulh h", got, want, 16);
        vst1q_s16((s16 *)got, vqrdmulhq_s16(vreinterpretq_s16_u8(a), vreinterpretq_s16_u8(b))); for (int i = 0; i < 8; i++) putv(want + 2 * i, 2, (u64)sat((2 * gets(A + 2 * i, 2) * gets(B + 2 * i, 2) + (1 << 15)) >> 16, 16)); chk("sqrdmulh h", got, want, 16);
        vst1q_s32((s32 *)got, vqdmulhq_s32(vreinterpretq_s32_u8(a), vreinterpretq_s32_u8(b))); for (int i = 0; i < 4; i++) { s64 p = gets(A + 4 * i, 4) * gets(B + 4 * i, 4); s64 r = (p * 2) >> 32; if (gets(A + 4 * i, 4) == -2147483648LL && gets(B + 4 * i, 4) == -2147483648LL) r = 2147483647; putv(want + 4 * i, 4, (u64)r); } chk("sqdmulh s", got, want, 16);
        // addp
        vst1q_u8(got, vpaddq_u8(a, b)); for (int i = 0; i < 8; i++) { want[i] = A[2 * i] + A[2 * i + 1]; want[8 + i] = B[2 * i] + B[2 * i + 1]; } chk("addp b", got, want, 16);
        vst1q_u32((u32 *)got, vpaddq_u32(vreinterpretq_u32_u8(a), vreinterpretq_u32_u8(b))); for (int i = 0; i < 2; i++) { putv(want + 4 * i, 4, getu(A + 8 * i, 4) + getu(A + 8 * i + 4, 4)); putv(want + 8 + 4 * i, 4, getu(B + 8 * i, 4) + getu(B + 8 * i + 4, 4)); } chk("addp s", got, want, 16);
        { uint8x8_t x = vld1_u8(A), y = vld1_u8(B); vst1_u8(got, vpadd_u8(x, y)); for (int i = 0; i < 4; i++) { want[i] = A[2 * i] + A[2 * i + 1]; want[4 + i] = B[2 * i] + B[2 * i + 1]; } chk("addp 8b", got, want, 8); }
        // across the lanes
        { u32 sum = 0; int mx = -128, mn = 127; unsigned umx = 0, umn = 255; for (int i = 0; i < 16; i++) { sum += A[i]; if ((s8)A[i] > mx) mx = (s8)A[i]; if ((s8)A[i] < mn) mn = (s8)A[i]; if (A[i] > umx) umx = A[i]; if (A[i] < umn) umn = A[i]; }
          chk("addv b", (u8[]){vaddvq_u8(a)}, (u8[]){(u8)sum}, 1); chk("addlv b", (u16[]){vaddlvq_u8(a)}, (u16[]){(u16)sum}, 2);
          chk("smaxv b", (u8[]){(u8)vmaxvq_s8(vreinterpretq_s8_u8(a))}, (u8[]){(u8)mx}, 1); chk("sminv b", (u8[]){(u8)vminvq_s8(vreinterpretq_s8_u8(a))}, (u8[]){(u8)mn}, 1);
          chk("umaxv b", (u8[]){vmaxvq_u8(a)}, (u8[]){(u8)umx}, 1); chk("uminv b", (u8[]){vminvq_u8(a)}, (u8[]){(u8)umn}, 1);
          u32 s32v = 0; for (int i = 0; i < 4; i++) s32v += (u32)getu(A + 4 * i, 4); chk("addv s", (u32[]){vaddvq_u32(vreinterpretq_u32_u8(a))}, (u32[]){s32v}, 4);
          s32 smx = -2147483647 - 1; for (int i = 0; i < 4; i++) if ((s32)gets(A + 4 * i, 4) > smx) smx = (s32)gets(A + 4 * i, 4); chk("smaxv s", (s32[]){vmaxvq_s32(vreinterpretq_s32_u8(a))}, (s32[]){smx}, 4);
          s64 sl = 0; for (int i = 0; i < 16; i++) sl += (s8)A[i]; chk("saddlv b", (s16[]){vaddlvq_s8(vreinterpretq_s8_u8(a))}, (s16[]){(s16)sl}, 2); }
        // long operations
        vst1q_u16((u16 *)got, vaddl_u8(vld1_u8(A), vld1_u8(B))); for (int i = 0; i < 8; i++) putv(want + 2 * i, 2, A[i] + B[i]); chk("uaddl", got, want, 16);
        vst1q_s16((s16 *)got, vsubl_s8(vld1_s8((s8 *)A), vld1_s8((s8 *)B))); for (int i = 0; i < 8; i++) putv(want + 2 * i, 2, (u64)((s8)A[i] - (s8)B[i])); chk("ssubl", got, want, 16);
        vst1q_u16((u16 *)got, vaddw_u8(vreinterpretq_u16_u8(a), vld1_u8(B))); for (int i = 0; i < 8; i++) putv(want + 2 * i, 2, getu(A + 2 * i, 2) + B[i]); chk("uaddw", got, want, 16);
        vst1q_u16((u16 *)got, vabdl_u8(vld1_u8(A), vld1_u8(B))); for (int i = 0; i < 8; i++) putv(want + 2 * i, 2, A[i] > B[i] ? A[i] - B[i] : B[i] - A[i]); chk("uabdl", got, want, 16);
        vst1q_u16((u16 *)got, vmull_u8(vld1_u8(A), vld1_u8(B))); for (int i = 0; i < 8; i++) putv(want + 2 * i, 2, A[i] * B[i]); chk("umull b", got, want, 16);
        vst1q_s16((s16 *)got, vmull_high_s8(vreinterpretq_s8_u8(a), vreinterpretq_s8_u8(b))); for (int i = 0; i < 8; i++) putv(want + 2 * i, 2, (u64)((s8)A[8 + i] * (s8)B[8 + i])); chk("smull2 b", got, want, 16);
        vst1q_s32((s32 *)got, vmull_s16(vld1_s16((s16 *)A), vld1_s16((s16 *)B))); for (int i = 0; i < 4; i++) putv(want + 4 * i, 4, (u64)(gets(A + 2 * i, 2) * gets(B + 2 * i, 2))); chk("smull h", got, want, 16);
        vst1q_u64((u64 *)got, vmull_u32(vld1_u32((u32 *)A), vld1_u32((u32 *)B))); for (int i = 0; i < 2; i++) putv(want + 8 * i, 8, getu(A + 4 * i, 4) * getu(B + 4 * i, 4)); chk("umull s", got, want, 16);
        vst1q_s32((s32 *)got, vmlal_s16(vreinterpretq_s32_u8(a), vld1_s16((s16 *)A), vld1_s16((s16 *)B))); for (int i = 0; i < 4; i++) putv(want + 4 * i, 4, (u64)(gets(A + 4 * i, 4) + gets(A + 2 * i, 2) * gets(B + 2 * i, 2))); chk("smlal h", got, want, 16);
        vst1q_u32((u32 *)got, vmlsl_u16(vreinterpretq_u32_u8(b), vld1_u16((u16 *)A), vld1_u16((u16 *)B))); for (int i = 0; i < 4; i++) putv(want + 4 * i, 4, getu(B + 4 * i, 4) - getu(A + 2 * i, 2) * getu(B + 2 * i, 2)); chk("umlsl h", got, want, 16);
        { poly8x8_t x = vld1_p8(A), y = vld1_p8(B); poly16x8_t r = vmull_p8(x, y); vst1q_p16((poly16_t *)got, r); for (int i = 0; i < 8; i++) { u16 v = 0; for (int j = 0; j < 8; j++) if ((B[i] >> j) & 1) v ^= (u16)A[i] << j; putv(want + 2 * i, 2, v); } chk("pmull 8b", got, want, 16); }
        { poly128_t r = vmull_p64(getu(A, 8), getu(B, 8)); u64 lo = 0, hi = 0, x = getu(A, 8), y = getu(B, 8); for (int j = 0; j < 64; j++) if ((y >> j) & 1) { lo ^= x << j; if (j) hi ^= x >> (64 - j); } u64 g[2] = {(u64)r, (u64)(r >> 64)}; u64 w2[2] = {lo, hi}; chk("pmull 1q", g, w2, 16); }
        // tbl, tbx
        { u8 idx[16]; for (int i = 0; i < 16; i++) idx[i] = (u8)(B[i] % 40); uint8x16_t ix = vld1q_u8(idx);
          vst1q_u8(got, vqtbl1q_u8(a, ix)); for (int i = 0; i < 16; i++) want[i] = idx[i] < 16 ? A[idx[i]] : 0; chk("tbl1", got, want, 16);
          uint8x16x2_t t2 = {{a, b}}; vst1q_u8(got, vqtbl2q_u8(t2, ix)); for (int i = 0; i < 16; i++) want[i] = idx[i] < 16 ? A[idx[i]] : idx[i] < 32 ? B[idx[i] - 16] : 0; chk("tbl2", got, want, 16);
          vst1q_u8(got, vqtbx1q_u8(b, a, ix)); for (int i = 0; i < 16; i++) want[i] = idx[i] < 16 ? A[idx[i]] : B[i]; chk("tbx1", got, want, 16);
          vst1_u8(got, vtbl1_u8(vld1_u8(A), vld1_u8(idx))); for (int i = 0; i < 8; i++) want[i] = idx[i] < 8 ? A[idx[i]] : 0; chk("tbl 8b", got, want, 8); }
        // pairwise widening
        vst1q_u16((u16 *)got, vpaddlq_u8(a)); for (int i = 0; i < 8; i++) putv(want + 2 * i, 2, A[2 * i] + A[2 * i + 1]); chk("uaddlp", got, want, 16);
        vst1q_s16((s16 *)got, vpaddlq_s8(vreinterpretq_s8_u8(a))); for (int i = 0; i < 8; i++) putv(want + 2 * i, 2, (u64)((s8)A[2 * i] + (s8)A[2 * i + 1])); chk("saddlp", got, want, 16);
        vst1q_u32((u32 *)got, vpadalq_u16(vreinterpretq_u32_u8(b), vreinterpretq_u16_u8(a))); for (int i = 0; i < 4; i++) putv(want + 4 * i, 4, getu(B + 4 * i, 4) + getu(A + 4 * i, 2) + getu(A + 4 * i + 2, 2)); chk("uadalp", got, want, 16);
        // compare with zero
        vst1q_u8(got, vceqzq_s8(vreinterpretq_s8_u8(a))); for (int i = 0; i < 16; i++) want[i] = A[i] == 0 ? 255 : 0; chk("cmeq 0", got, want, 16);
        vst1q_u8(got, vcgtzq_s8(vreinterpretq_s8_u8(a))); for (int i = 0; i < 16; i++) want[i] = (s8)A[i] > 0 ? 255 : 0; chk("cmgt 0", got, want, 16);
        vst1q_u8(got, vcgezq_s8(vreinterpretq_s8_u8(a))); for (int i = 0; i < 16; i++) want[i] = (s8)A[i] >= 0 ? 255 : 0; chk("cmge 0", got, want, 16);
        vst1q_u8(got, vclezq_s8(vreinterpretq_s8_u8(a))); for (int i = 0; i < 16; i++) want[i] = (s8)A[i] <= 0 ? 255 : 0; chk("cmle 0", got, want, 16);
        vst1q_u32((u32 *)got, vcltzq_s32(vreinterpretq_s32_u8(a))); for (int i = 0; i < 4; i++) putv(want + 4 * i, 4, gets(A + 4 * i, 4) < 0 ? 0xFFFFFFFF : 0); chk("cmlt 0 s", got, want, 16);
    }
    out(n_bad ? "FAILED " : "PASS "); num(n_bad ? n_bad : n_run); out(n_bad ? " of " : "/"); num(n_run); out("\n");
    return n_bad;
}
__asm__(".globl _start\n_start:\n mov x0, #0\n bl main\n mov x8, #93\n svc #0\n");
