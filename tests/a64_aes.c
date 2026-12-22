// ARM64 AES instructions (aese, aesd, aesmc, aesimc). Expected: FIPS-197 Appendix C.1 (AES-128): key 000102..0f, plaintext 00112233..ff -> ciphertext 69c4e0d8 6a7b0430 d8cdb780 70b4c55a; decryption gives the plaintext back.
// The key schedule is done in plain C with its own S-box (made from the definition), the rounds with the instructions.
#include <arm_neon.h>
typedef unsigned char u8; typedef unsigned long u64;
static void wr(const char *s, long n) { register long x0 __asm__("x0") = 1; register const char *x1 __asm__("x1") = s; register long x2 __asm__("x2") = n; register long x8 __asm__("x8") = 64; __asm__ volatile("svc #0" : "+r"(x0) : "r"(x1), "r"(x2), "r"(x8) : "memory"); }
static void out(const char *s) { long n = 0; while (s[n]) n++; wr(s, n); }
static void num(long v) { char b[24]; int i = 23; b[i] = 0; if (v == 0) b[--i] = '0'; while (v > 0) { b[--i] = '0' + v % 10; v /= 10; } out(b + i); }
static int n_run, n_bad;
static void chk(const char *name, const u8 *got, const u8 *want, int n) { n_run++; for (int i = 0; i < n; i++) if (got[i] != want[i]) { n_bad++; out("FAIL "); out(name); out(" byte "); num(i); out(" got "); num(got[i]); out(" want "); num(want[i]); out("\n"); return; } }
static u8 sbox[256];
static u8 gm(u8 a, u8 b) { u8 p = 0; for (int k = 0; k < 8; k++) { if (b & 1) p ^= a; u8 hi = a & 0x80; a <<= 1; if (hi) a ^= 0x1b; b >>= 1; } return p; }
static void mk(void) { for (int x = 0; x < 256; x++) { u8 inv = 0; if (x) { u8 y = 1; for (int k = 0; k < 254; k++) y = gm(y, (u8)x); inv = y; } u8 v = inv ^ (u8)((inv << 1) | (inv >> 7)) ^ (u8)((inv << 2) | (inv >> 6)) ^ (u8)((inv << 3) | (inv >> 5)) ^ (u8)((inv << 4) | (inv >> 4)) ^ 0x63; sbox[x] = v; } }
static u8 rk[11][16];
static void expand(const u8 *key) { for (int i = 0; i < 16; i++) rk[0][i] = key[i]; u8 rc = 1; for (int r = 1; r <= 10; r++) { u8 t[4] = { sbox[rk[r-1][13]] ^ rc, sbox[rk[r-1][14]], sbox[rk[r-1][15]], sbox[rk[r-1][12]] }; for (int i = 0; i < 4; i++) rk[r][i] = rk[r-1][i] ^ t[i]; for (int i = 4; i < 16; i++) rk[r][i] = rk[r-1][i] ^ rk[r][i-4]; rc = gm(rc, 2); } }
int main(void) {
    u8 key[16], pt[16], ct[16] = {0x69,0xc4,0xe0,0xd8,0x6a,0x7b,0x04,0x30,0xd8,0xcd,0xb7,0x80,0x70,0xb4,0xc5,0x5a}, got[16];
    for (int i = 0; i < 16; i++) { key[i] = i; pt[i] = i * 0x11; }
    mk(); chk("sbox[0]", (u8[]){sbox[0]}, (u8[]){0x63}, 1); chk("sbox[0x53]", (u8[]){sbox[0x53]}, (u8[]){0xed}, 1); expand(key);
    chk("last round key", rk[10], (u8[]){0x13,0x11,0x1d,0x7f,0xe3,0x94,0x4a,0x17,0xf3,0x07,0xa7,0x8b,0x4d,0x2b,0x30,0xc5}, 16);
    uint8x16_t s = vld1q_u8(pt);
    for (int r = 0; r < 9; r++) { s = vaeseq_u8(s, vld1q_u8(rk[r])); s = vaesmcq_u8(s); }
    s = vaeseq_u8(s, vld1q_u8(rk[9])); s = veorq_u8(s, vld1q_u8(rk[10]));
    vst1q_u8(got, s); chk("FIPS-197 C.1 encrypt", got, ct, 16);
    // the inverse cipher written as the standard says: add rk10, inverse shift + inverse sub (= aesd with a zero key after the xor), then for each round: xor the round key, inverse mix columns, inverse shift + sub
    uint8x16_t zero = vdupq_n_u8(0);
    s = vaesdq_u8(vld1q_u8(ct), vld1q_u8(rk[10]));
    for (int r = 9; r >= 1; r--) { s = vaesimcq_u8(veorq_u8(s, vld1q_u8(rk[r]))); s = vaesdq_u8(s, zero); }
    s = veorq_u8(s, vld1q_u8(rk[0]));
    vst1q_u8(got, s); chk("FIPS-197 C.1 decrypt", got, pt, 16);
    out(n_bad ? "FAILED " : "PASS "); num(n_bad ? n_bad : n_run); out(n_bad ? " of " : "/"); num(n_run); out("\n");
    return n_bad;
}
void *memcpy(void *d, const void *s, unsigned long n) { char *a = d; const char *b = s; while (n--) *a++ = *b++; return d; }
__asm__(".globl _start\n_start:\n mov x0, #0\n bl main\n mov x8, #93\n svc #0\n");
