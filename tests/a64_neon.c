// ARM64 NEON, the second part: reverse, clz / cls, not, rbit, abs, neg, narrow (xtn), permutes (zip, uzp, trn, ext), shifts by an immediate (shl, shr, sra, sli, sri, shrn, shll, movl).
// Self-checking: the expected lanes are made by plain C loops over arrays (the lane rule written out by hand from the Arm manual), not by the code under test. Prints "PASS n/n" or one line for each wrong case.
#include <arm_neon.h>
typedef unsigned char u8; typedef signed char s8; typedef unsigned short u16; typedef short s16; typedef unsigned u32; typedef int s32; typedef unsigned long u64;
void *memcpy(void *d, const void *s, unsigned long n) { char *a = d; const char *b = s; while (n--) *a++ = *b++; return d; }
static void wr(const char *s, long n) { register long x0 __asm__("x0") = 1; register const char *x1 __asm__("x1") = s; register long x2 __asm__("x2") = n; register long x8 __asm__("x8") = 64; __asm__ volatile("svc #0" : "+r"(x0) : "r"(x1), "r"(x2), "r"(x8) : "memory"); }
static void out(const char *s) { long n = 0; while (s[n]) n++; wr(s, n); }
static void num(long v) { char b[24]; int i = 23; b[i] = 0; if (v == 0) b[--i] = '0'; while (v > 0) { b[--i] = '0' + v % 10; v /= 10; } out(b + i); }
static int n_run, n_bad;
static void chk(const char *name, const void *got, const void *want, int n) { n_run++; const u8 *a = got, *b = want; for (int i = 0; i < n; i++) if (a[i] != b[i]) { n_bad++; out("FAIL "); out(name); out(" byte "); num(i); out(" got "); num(a[i]); out(" want "); num(b[i]); out("\n"); return; } }
static u8 A[16], B[16];
static void init(int k) { for (int i = 0; i < 16; i++) { A[i] = (u8)(i * 37 + 11 + k * 101); B[i] = (u8)(i * 91 + 5 + k * 53); } if (k & 1) { A[3] = 0; A[4] = 0xFF; A[5] = 0x80; A[6] = 0x7F; A[9] = 0; A[10] = 1; } }
static int clz(u64 x, int b) { int n = 0; for (int k = b - 1; k >= 0 && !((x >> k) & 1); k--) n++; return n; }
int main(void) {
    for (int k = 0; k < 4; k++) {
        init(k); u8 got[32], want[32];
        uint8x16_t a = vld1q_u8(A), b = vld1q_u8(B);
        // reverse
        vst1q_u8(got, vrev64q_u8(a)); for (int i = 0; i < 16; i++) want[i] = A[(i / 8) * 8 + 7 - i % 8]; chk("rev64 b", got, want, 16);
        vst1q_u8(got, vrev32q_u8(a)); for (int i = 0; i < 16; i++) want[i] = A[(i / 4) * 4 + 3 - i % 4]; chk("rev32 b", got, want, 16);
        vst1q_u8(got, vrev16q_u8(a)); for (int i = 0; i < 16; i++) want[i] = A[(i / 2) * 2 + 1 - i % 2]; chk("rev16 b", got, want, 16);
        vst1q_u16((u16 *)got, vrev64q_u16(vreinterpretq_u16_u8(a))); for (int i = 0; i < 8; i++) { int g = i / 4, kk = i % 4; int src = g * 4 + 3 - kk; want[2 * i] = A[2 * src]; want[2 * i + 1] = A[2 * src + 1]; } chk("rev64 h", got, want, 16);
        vst1q_u32((u32 *)got, vrev64q_u32(vreinterpretq_u32_u8(a))); for (int i = 0; i < 4; i++) { int src = (i / 2) * 2 + 1 - i % 2; for (int c = 0; c < 4; c++) want[4 * i + c] = A[4 * src + c]; } chk("rev64 s", got, want, 16);
        // clz, cls, not, rbit, abs, neg
        { u32 v[4]; s32 sv[4]; for (int i = 0; i < 4; i++) { v[i] = A[4 * i] | (A[4 * i + 1] << 8) | (A[4 * i + 2] << 16) | ((u32)A[4 * i + 3] << 24); sv[i] = (s32)v[i]; }
          u32 w[4]; vst1q_u32((u32 *)got, vclzq_u32(vld1q_u32(v))); for (int i = 0; i < 4; i++) w[i] = clz(v[i], 32); chk("clz s", got, w, 16);
          vst1q_s32((s32 *)got, vclsq_s32(vld1q_s32(sv))); for (int i = 0; i < 4; i++) { u32 y = sv[i] < 0 ? ~v[i] : v[i]; w[i] = clz(y, 32) - 1; } chk("cls s", got, w, 16);
          vst1q_s32((s32 *)got, vabsq_s32(vld1q_s32(sv))); for (int i = 0; i < 4; i++) w[i] = sv[i] < 0 ? (u32)(0 - (u32)sv[i]) : (u32)sv[i]; chk("abs s", got, w, 16);
          vst1q_s32((s32 *)got, vnegq_s32(vld1q_s32(sv))); for (int i = 0; i < 4; i++) w[i] = 0 - v[i]; chk("neg s", got, w, 16); }
        vst1q_u8(got, vclzq_u8(a)); for (int i = 0; i < 16; i++) want[i] = clz(A[i], 8); chk("clz b", got, want, 16);
        vst1q_u8(got, vmvnq_u8(a)); for (int i = 0; i < 16; i++) want[i] = (u8)~A[i]; chk("not", got, want, 16);
        vst1q_u8(got, vrbitq_u8(a)); for (int i = 0; i < 16; i++) { u8 r = 0; for (int j = 0; j < 8; j++) if ((A[i] >> j) & 1) r |= 1 << (7 - j); want[i] = r; } chk("rbit", got, want, 16);
        vst1q_s8((s8 *)got, vabsq_s8(vreinterpretq_s8_u8(a))); for (int i = 0; i < 16; i++) { s8 x = (s8)A[i]; want[i] = x < 0 ? (u8)(0 - x) : (u8)x; } chk("abs b", got, want, 16);
        vst1q_s16((s16 *)got, vnegq_s16(vreinterpretq_s16_u8(a))); for (int i = 0; i < 8; i++) { u16 x = A[2 * i] | (A[2 * i + 1] << 8); x = (u16)(0 - x); want[2 * i] = x & 255; want[2 * i + 1] = x >> 8; } chk("neg h", got, want, 16);
        // narrow
        vst1_u8(got, vmovn_u16(vreinterpretq_u16_u8(a))); for (int i = 0; i < 8; i++) want[i] = A[2 * i]; chk("xtn 8h", got, want, 8);
        { uint8x16_t t = vmovn_high_u16(vmovn_u16(vreinterpretq_u16_u8(a)), vreinterpretq_u16_u8(b)); vst1q_u8(got, t); for (int i = 0; i < 8; i++) { want[i] = A[2 * i]; want[8 + i] = B[2 * i]; } chk("xtn2", got, want, 16); }
        vst1_u16((u16 *)got, vmovn_u32(vreinterpretq_u32_u8(a))); for (int i = 0; i < 4; i++) { want[2 * i] = A[4 * i]; want[2 * i + 1] = A[4 * i + 1]; } chk("xtn 4s", got, want, 8);
        // permutes
        vst1q_u8(got, vzip1q_u8(a, b)); for (int i = 0; i < 8; i++) { want[2 * i] = A[i]; want[2 * i + 1] = B[i]; } chk("zip1 b", got, want, 16);
        vst1q_u8(got, vzip2q_u8(a, b)); for (int i = 0; i < 8; i++) { want[2 * i] = A[8 + i]; want[2 * i + 1] = B[8 + i]; } chk("zip2 b", got, want, 16);
        vst1q_u32((u32 *)got, vzip1q_u32(vreinterpretq_u32_u8(a), vreinterpretq_u32_u8(b))); for (int i = 0; i < 2; i++) for (int c = 0; c < 4; c++) { want[8 * i + c] = A[4 * i + c]; want[8 * i + 4 + c] = B[4 * i + c]; } chk("zip1 s", got, want, 16);
        vst1q_u8(got, vuzp1q_u8(a, b)); for (int i = 0; i < 8; i++) { want[i] = A[2 * i]; want[8 + i] = B[2 * i]; } chk("uzp1 b", got, want, 16);
        vst1q_u8(got, vuzp2q_u8(a, b)); for (int i = 0; i < 8; i++) { want[i] = A[2 * i + 1]; want[8 + i] = B[2 * i + 1]; } chk("uzp2 b", got, want, 16);
        vst1q_u16((u16 *)got, vuzp1q_u16(vreinterpretq_u16_u8(a), vreinterpretq_u16_u8(b))); for (int i = 0; i < 4; i++) for (int c = 0; c < 2; c++) { want[2 * i + c] = A[4 * i + c]; want[8 + 2 * i + c] = B[4 * i + c]; } chk("uzp1 h", got, want, 16);
        vst1q_u8(got, vtrn1q_u8(a, b)); for (int i = 0; i < 8; i++) { want[2 * i] = A[2 * i]; want[2 * i + 1] = B[2 * i]; } chk("trn1 b", got, want, 16);
        vst1q_u8(got, vtrn2q_u8(a, b)); for (int i = 0; i < 8; i++) { want[2 * i] = A[2 * i + 1]; want[2 * i + 1] = B[2 * i + 1]; } chk("trn2 b", got, want, 16);
        { uint8x8_t x = vld1_u8(A), y = vld1_u8(B); vst1_u8(got, vzip1_u8(x, y)); for (int i = 0; i < 4; i++) { want[2 * i] = A[i]; want[2 * i + 1] = B[i]; } chk("zip1 8b", got, want, 8); }
        vst1q_u8(got, vextq_u8(a, b, 5)); for (int i = 0; i < 16; i++) want[i] = (i + 5 < 16) ? A[i + 5] : B[i + 5 - 16]; chk("ext 5", got, want, 16);
        vst1q_u8(got, vextq_u8(a, b, 15)); for (int i = 0; i < 16; i++) want[i] = (i + 15 < 16) ? A[i + 15] : B[i + 15 - 16]; chk("ext 15", got, want, 16);
        // shifts by an immediate
        { u32 v[4]; for (int i = 0; i < 4; i++) v[i] = A[4 * i] | (A[4 * i + 1] << 8) | (A[4 * i + 2] << 16) | ((u32)A[4 * i + 3] << 24); u32 w[4];
          uint32x4_t x = vld1q_u32(v), y = vreinterpretq_u32_u8(b); u32 yv[4]; for (int i = 0; i < 4; i++) yv[i] = B[4 * i] | (B[4 * i + 1] << 8) | (B[4 * i + 2] << 16) | ((u32)B[4 * i + 3] << 24);
          vst1q_u32((u32 *)got, vshlq_n_u32(x, 5)); for (int i = 0; i < 4; i++) w[i] = v[i] << 5; chk("shl s 5", got, w, 16);
          vst1q_u32((u32 *)got, vshrq_n_u32(x, 7)); for (int i = 0; i < 4; i++) w[i] = v[i] >> 7; chk("ushr s 7", got, w, 16);
          vst1q_s32((s32 *)got, vshrq_n_s32(vreinterpretq_s32_u32(x), 9)); for (int i = 0; i < 4; i++) w[i] = (u32)(((s32)v[i]) >> 9); chk("sshr s 9", got, w, 16);
          vst1q_u32((u32 *)got, vsraq_n_u32(y, x, 3)); for (int i = 0; i < 4; i++) w[i] = yv[i] + (v[i] >> 3); chk("usra s 3", got, w, 16);
          vst1q_s32((s32 *)got, vsraq_n_s32(vreinterpretq_s32_u32(y), vreinterpretq_s32_u32(x), 4)); for (int i = 0; i < 4; i++) w[i] = yv[i] + (u32)(((s32)v[i]) >> 4); chk("ssra s 4", got, w, 16);
          vst1q_u32((u32 *)got, vsliq_n_u32(y, x, 6)); for (int i = 0; i < 4; i++) w[i] = (yv[i] & 0x3F) | (v[i] << 6); chk("sli s 6", got, w, 16);
          vst1q_u32((u32 *)got, vsriq_n_u32(y, x, 6)); for (int i = 0; i < 4; i++) w[i] = (yv[i] & 0xFC000000) | (v[i] >> 6); chk("sri s 6", got, w, 16);
          vst1q_u32((u32 *)got, vshlq_n_u32(x, 0)); chk("shl s 0", got, v, 16);
          vst1q_u32((u32 *)got, vshrq_n_u32(x, 32)); for (int i = 0; i < 4; i++) w[i] = 0; chk("ushr s 32", got, w, 16); }
        vst1q_u8(got, vshlq_n_u8(a, 3)); for (int i = 0; i < 16; i++) want[i] = (u8)(A[i] << 3); chk("shl b", got, want, 16);
        vst1q_s8((s8 *)got, vshrq_n_s8(vreinterpretq_s8_u8(a), 2)); for (int i = 0; i < 16; i++) want[i] = (u8)(((s8)A[i]) >> 2); chk("sshr b", got, want, 16);
        { u64 v[2]; for (int i = 0; i < 2; i++) { v[i] = 0; for (int c = 7; c >= 0; c--) v[i] = (v[i] << 8) | A[8 * i + c]; } u64 w[2];
          vst1q_u64((u64 *)got, vshlq_n_u64(vld1q_u64(v), 13)); for (int i = 0; i < 2; i++) w[i] = v[i] << 13; chk("shl d", got, w, 16);
          vst1q_u64((u64 *)got, vshrq_n_u64(vld1q_u64(v), 40)); for (int i = 0; i < 2; i++) w[i] = v[i] >> 40; chk("ushr d", got, w, 16);
          vst1q_s64((long *)got, vshrq_n_s64(vreinterpretq_s64_u64(vld1q_u64(v)), 17)); for (int i = 0; i < 2; i++) w[i] = (u64)(((long)v[i]) >> 17); chk("sshr d", got, w, 16); }
        vst1_u16((u16 *)got, vshrn_n_u32(vreinterpretq_u32_u8(a), 5)); for (int i = 0; i < 4; i++) { u32 x = A[4 * i] | (A[4 * i + 1] << 8) | (A[4 * i + 2] << 16) | ((u32)A[4 * i + 3] << 24); u16 r = (u16)(x >> 5); want[2 * i] = r & 255; want[2 * i + 1] = r >> 8; } chk("shrn", got, want, 8);
        vst1_u8(got, vshrn_n_u16(vreinterpretq_u16_u8(a), 3)); for (int i = 0; i < 8; i++) { u16 x = A[2 * i] | (A[2 * i + 1] << 8); want[i] = (u8)(x >> 3); } chk("shrn 8", got, want, 8);
        vst1q_u16((u16 *)got, vmovl_u8(vld1_u8(A))); for (int i = 0; i < 8; i++) { want[2 * i] = A[i]; want[2 * i + 1] = 0; } chk("uxtl", got, want, 16);
        vst1q_s16((s16 *)got, vmovl_s8(vld1_s8((const s8 *)A))); for (int i = 0; i < 8; i++) { s16 x = (s8)A[i]; want[2 * i] = (u8)x; want[2 * i + 1] = (u8)(x >> 8); } chk("sxtl", got, want, 16);
        vst1q_u16((u16 *)got, vmovl_high_u8(a)); for (int i = 0; i < 8; i++) { want[2 * i] = A[8 + i]; want[2 * i + 1] = 0; } chk("uxtl2", got, want, 16);
        vst1q_u32((u32 *)got, vshll_n_u16(vld1_u16((const u16 *)A), 4)); for (int i = 0; i < 4; i++) { u32 x = A[2 * i] | (A[2 * i + 1] << 8); x <<= 4; for (int c = 0; c < 4; c++) want[4 * i + c] = (u8)(x >> (8 * c)); } chk("ushll 4", got, want, 16);
        vst1q_s64((long *)got, vmovl_s32(vld1_s32((const s32 *)A))); for (int i = 0; i < 2; i++) { long x = (s32)(A[4 * i] | (A[4 * i + 1] << 8) | (A[4 * i + 2] << 16) | ((u32)A[4 * i + 3] << 24)); for (int c = 0; c < 8; c++) want[8 * i + c] = (u8)(x >> (8 * c)); } chk("sxtl s", got, want, 16);
    }
    out(n_bad ? "FAILED " : "PASS "); num(n_bad ? n_bad : n_run); out(n_bad ? " of " : "/"); num(n_run); out("\n");
    return n_bad;
}
__asm__(".globl _start\n_start:\n mov x0, #0\n bl main\n mov x8, #93\n svc #0\n");
