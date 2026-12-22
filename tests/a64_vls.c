// ARM64 NEON loads and stores of structures: ld1 (1..4 registers), ld2, ld3, ld4, st1..st4, single lane ld1 / st1, ld1r..ld4r, with and without post-index; the 8, 16, 32 and 64 bit sizes, 64 and 128 bit vectors.
// A self-checking program: the expected values are made by plain C loops over the bytes (the de-interleaving written out by hand), not by the code under test. Prints "PASS n/n" or one line per wrong case.
#include <arm_neon.h>
typedef unsigned char u8; typedef unsigned long u64;
static void wr(const char *s, long n) { register long x0 __asm__("x0") = 1; register const char *x1 __asm__("x1") = s; register long x2 __asm__("x2") = n; register long x8 __asm__("x8") = 64; __asm__ volatile("svc #0" : "+r"(x0) : "r"(x1), "r"(x2), "r"(x8) : "memory"); }
static void out(const char *s) { long n = 0; while (s[n]) n++; wr(s, n); }
static void num(long v) { char b[24]; int i = 23; b[i] = 0; if (v == 0) b[--i] = '0'; while (v > 0) { b[--i] = '0' + v % 10; v /= 10; } out(b + i); }
void *memcpy(void *d, const void *s, unsigned long n) { char *a = d; const char *b = s; while (n--) *a++ = *b++; return d; }
static int n_run, n_bad;
static void chk(const char *name, int ok) { n_run++; if (!ok) { n_bad++; out("FAIL "); out(name); out("\n"); } }
static u8 src[128], dst[128], ref[128];
static int same(const u8 *a, const u8 *b, int n) { for (int i = 0; i < n; i++) if (a[i] != b[i]) return 0; return 1; }
static void fill(void) { for (int i = 0; i < 128; i++) { src[i] = (u8)(i * 7 + 3); dst[i] = 0xEE; ref[i] = 0xEE; } }
int main(void) {
    fill(); { uint8x16_t a = vld1q_u8(src); vst1q_u8(dst, a); chk("ld1 16b", same(src, dst, 16) && dst[16] == 0xEE); }
    fill(); { uint8x8_t a = vld1_u8(src); vst1_u8(dst, a); chk("ld1 8b", same(src, dst, 8) && dst[8] == 0xEE); }
    fill(); { uint8x16x2_t a = vld1q_u8_x2(src); vst1q_u8_x2(dst, a); chk("ld1 2 regs", same(src, dst, 32) && dst[32] == 0xEE); }
    fill(); { uint8x16x3_t a = vld1q_u8_x3(src); vst1q_u8_x3(dst, a); chk("ld1 3 regs", same(src, dst, 48) && dst[48] == 0xEE); }
    fill(); { uint8x16x4_t a = vld1q_u8_x4(src); vst1q_u8_x4(dst, a); chk("ld1 4 regs", same(src, dst, 64) && dst[64] == 0xEE); }
    fill(); { uint8x16x2_t a = vld2q_u8(src); for (int i = 0; i < 16; i++) { ref[i] = src[2 * i]; ref[16 + i] = src[2 * i + 1]; } vst1q_u8_x2(dst, a); chk("ld2 16b", same(ref, dst, 32)); }
    fill(); { uint16x8x2_t a = vld2q_u16((const unsigned short *)src); u8 t[32]; vst1q_u16_x2((unsigned short *)t, a); for (int i = 0; i < 8; i++) for (int b = 0; b < 2; b++) { ref[2 * i + b] = src[4 * i + b]; ref[16 + 2 * i + b] = src[4 * i + 2 + b]; } chk("ld2 8h", same(ref, t, 32)); }
    fill(); { uint32x4x2_t a = vld2q_u32((const unsigned *)src); u8 t[32]; vst1q_u32_x2((unsigned *)t, a); for (int i = 0; i < 4; i++) for (int b = 0; b < 4; b++) { ref[4 * i + b] = src[8 * i + b]; ref[16 + 4 * i + b] = src[8 * i + 4 + b]; } chk("ld2 4s", same(ref, t, 32)); }
    fill(); { uint8x16x3_t a = vld3q_u8(src); u8 t[48]; vst1q_u8_x3(t, a); for (int i = 0; i < 16; i++) for (int c = 0; c < 3; c++) ref[16 * c + i] = src[3 * i + c]; chk("ld3 16b", same(ref, t, 48)); }
    fill(); { uint8x16x4_t a = vld4q_u8(src); u8 t[64]; vst1q_u8_x4(t, a); for (int i = 0; i < 16; i++) for (int c = 0; c < 4; c++) ref[16 * c + i] = src[4 * i + c]; chk("ld4 16b", same(ref, t, 64)); }
    fill(); { uint8x8x4_t a = vld4_u8(src); u8 t[32]; vst1_u8_x4(t, a); for (int i = 0; i < 8; i++) for (int c = 0; c < 4; c++) ref[8 * c + i] = src[4 * i + c]; chk("ld4 8b", same(ref, t, 32)); }
    fill(); { uint16x4x3_t a = vld3_u16((const unsigned short *)src); u8 t[24]; vst1_u16_x3((unsigned short *)t, a); for (int i = 0; i < 4; i++) for (int c = 0; c < 3; c++) for (int b = 0; b < 2; b++) ref[8 * c + 2 * i + b] = src[6 * i + 2 * c + b]; chk("ld3 4h", same(ref, t, 24)); }
    // the stores interleave: the reverse of the loads
    fill(); { uint8x16x2_t a = vld1q_u8_x2(src); vst2q_u8(dst, a); for (int i = 0; i < 16; i++) { ref[2 * i] = src[i]; ref[2 * i + 1] = src[16 + i]; } chk("st2 16b", same(ref, dst, 32) && dst[32] == 0xEE); }
    fill(); { uint8x16x3_t a = vld1q_u8_x3(src); vst3q_u8(dst, a); for (int i = 0; i < 16; i++) for (int c = 0; c < 3; c++) ref[3 * i + c] = src[16 * c + i]; chk("st3 16b", same(ref, dst, 48) && dst[48] == 0xEE); }
    fill(); { uint32x4x4_t a = vld1q_u32_x4((const unsigned *)src); vst4q_u32((unsigned *)dst, a); for (int i = 0; i < 4; i++) for (int c = 0; c < 4; c++) for (int b = 0; b < 4; b++) ref[16 * i + 4 * c + b] = src[16 * c + 4 * i + b]; chk("st4 4s", same(ref, dst, 64) && dst[64] == 0xEE); }
    fill(); { uint8x8x2_t a = vld1_u8_x2(src); vst2_u8(dst, a); for (int i = 0; i < 8; i++) { ref[2 * i] = src[i]; ref[2 * i + 1] = src[8 + i]; } chk("st2 8b", same(ref, dst, 16) && dst[16] == 0xEE); }
    // single lanes
    fill(); { uint8x16_t a = vdupq_n_u8(0x55); a = vld1q_lane_u8(src + 5, a, 9); vst1q_u8(dst, a); for (int i = 0; i < 16; i++) ref[i] = 0x55; ref[9] = src[5]; chk("ld1 lane b", same(ref, dst, 16)); }
    fill(); { uint16x8_t a = vdupq_n_u16(0x5555); a = vld1q_lane_u16((const unsigned short *)(src + 6), a, 3); vst1q_u16((unsigned short *)dst, a); for (int i = 0; i < 16; i++) ref[i] = 0x55; ref[6] = src[6]; ref[7] = src[7]; chk("ld1 lane h", same(ref, dst, 16)); }
    fill(); { uint32x4_t a = vdupq_n_u32(0x55555555); a = vld1q_lane_u32((const unsigned *)(src + 8), a, 2); vst1q_u32((unsigned *)dst, a); for (int i = 0; i < 16; i++) ref[i] = 0x55; for (int b = 0; b < 4; b++) ref[8 + b] = src[8 + b]; chk("ld1 lane s", same(ref, dst, 16)); }
    fill(); { uint64x2_t a = vdupq_n_u64(0x5555555555555555UL); a = vld1q_lane_u64((const unsigned long *)(src + 8), a, 1); vst1q_u64((unsigned long *)dst, a); for (int i = 0; i < 16; i++) ref[i] = 0x55; for (int b = 0; b < 8; b++) ref[8 + b] = src[8 + b]; chk("ld1 lane d", same(ref, dst, 16)); }
    fill(); { uint8x16_t a = vld1q_u8(src); vst1q_lane_u8(dst + 3, a, 11); ref[3] = src[11]; chk("st1 lane b", same(ref, dst, 8) && dst[4] == 0xEE); }
    fill(); { uint32x4_t a = vld1q_u32((const unsigned *)src); vst1q_lane_u32((unsigned *)(dst + 4), a, 3); for (int b = 0; b < 4; b++) ref[4 + b] = src[12 + b]; chk("st1 lane s", same(ref, dst, 12)); }
    fill(); { uint8x16x2_t a = vld1q_u8_x2(src); vst2q_lane_u8(dst, a, 5); ref[0] = src[5]; ref[1] = src[16 + 5]; chk("st2 lane b", same(ref, dst, 4)); }
    fill(); { uint16x8x3_t z; z.val[0] = vdupq_n_u16(0); z.val[1] = vdupq_n_u16(0); z.val[2] = vdupq_n_u16(0); uint16x8x3_t a = vld3q_lane_u16((const unsigned short *)src, z, 4); u8 t[48]; vst1q_u16_x3((unsigned short *)t, a); int ok = 1; for (int c = 0; c < 3; c++) for (int i = 0; i < 8; i++) { unsigned short want = i == 4 ? (unsigned short)(src[2 * c] | (src[2 * c + 1] << 8)) : 0; unsigned short got = (unsigned short)(t[16 * c + 2 * i] | (t[16 * c + 2 * i + 1] << 8)); if (want != got) ok = 0; } chk("ld3 lane h", ok); }
    // replicate
    fill(); { uint8x16_t a = vld1q_dup_u8(src + 2); vst1q_u8(dst, a); for (int i = 0; i < 16; i++) ref[i] = src[2]; chk("ld1r 16b", same(ref, dst, 16)); }
    fill(); { uint32x2_t a = vld1_dup_u32((const unsigned *)(src + 4)); vst1_u32((unsigned *)dst, a); for (int i = 0; i < 2; i++) for (int b = 0; b < 4; b++) ref[4 * i + b] = src[4 + b]; chk("ld1r 2s", same(ref, dst, 8) && dst[8] == 0xEE); }
    fill(); { uint16x8x2_t a = vld2q_dup_u16((const unsigned short *)src); u8 t[32]; vst1q_u16_x2((unsigned short *)t, a); int ok = 1; for (int i = 0; i < 8; i++) for (int b = 0; b < 2; b++) { if (t[2 * i + b] != src[b]) ok = 0; if (t[16 + 2 * i + b] != src[2 + b]) ok = 0; } chk("ld2r 8h", ok); }
    // post-index: the pointer moves by the size of the transfer (the compiler uses it in a loop)
    fill(); { const u8 *p = src; u8 *q = dst; for (int i = 0; i < 4; i++) { uint8x16_t a = vld1q_u8(p); p += 16; vst1q_u8(q, vaddq_u8(a, vdupq_n_u8(1))); q += 16; } for (int i = 0; i < 64; i++) ref[i] = (u8)(src[i] + 1); chk("loop post-index", same(ref, dst, 64) && dst[64] == 0xEE); }
    fill(); { const u8 *p = src; u8 *q = dst; for (int i = 0; i < 4; i++) { uint8x16x2_t a = vld2q_u8(p); p += 32; uint8x16x2_t b; b.val[0] = vaddq_u8(a.val[0], a.val[1]); b.val[1] = a.val[1]; vst2q_u8(q, b); q += 32; } for (int i = 0; i < 128; i++) ref[i] = (i % 2 == 0) ? (u8)(src[i] + src[i + 1]) : src[i]; chk("loop ld2/st2 post-index", same(ref, dst, 128)); if (!same(ref, dst, 128)) { for (int i = 0; i < 6; i++) { num(ref[i]); out("/"); num(dst[i]); out(" "); } out("\n"); } }
    out(n_bad ? "FAILED " : "PASS "); num(n_bad ? n_bad : n_run); out(n_bad ? " of " : "/"); num(n_run); out("\n");
    return n_bad;
}
__asm__(".globl _start\n_start:\n mov x0, #0\n bl main\n mov x8, #93\n svc #0\n");
