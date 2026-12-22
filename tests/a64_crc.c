// ARM64 CRC32 / CRC32C instructions (crc32b..x, crc32cb..cx). The expected values are the standard check values of the CRC catalogue: CRC-32 ("123456789") = 0xCBF43926 and CRC-32C (Castagnoli) = 0xE3069283,
// and the CRC of the empty string = 0 for both (after the final inversion). Checked with the byte, halfword, word and doubleword forms (the same text fed in pieces of every size).
#include <arm_acle.h>
typedef unsigned char u8; typedef unsigned u32; typedef unsigned long u64;
static void wr(const char *s, long n) { register long x0 __asm__("x0") = 1; register const char *x1 __asm__("x1") = s; register long x2 __asm__("x2") = n; register long x8 __asm__("x8") = 64; __asm__ volatile("svc #0" : "+r"(x0) : "r"(x1), "r"(x2), "r"(x8) : "memory"); }
static void out(const char *s) { long n = 0; while (s[n]) n++; wr(s, n); }
static void num(long v) { char b[24]; int i = 23; b[i] = 0; if (v == 0) b[--i] = '0'; while (v > 0) { b[--i] = '0' + v % 10; v /= 10; } out(b + i); }
static int n_run, n_bad;
static void chk(const char *name, u32 got, u32 want) { n_run++; if (got != want) { n_bad++; out("FAIL "); out(name); out(" got "); num(got); out(" want "); num(want); out("\n"); } }
static const u8 txt[9] = {'1','2','3','4','5','6','7','8','9'};
static u32 byt(int c) { u32 x = 0xFFFFFFFF; for (int i = 0; i < 9; i++) x = c ? __crc32cb(x, txt[i]) : __crc32b(x, txt[i]); return ~x; }
static u32 wide(int c) { u32 x = 0xFFFFFFFF; u64 d = 0; for (int i = 0; i < 8; i++) d |= (u64)txt[i] << (8 * i); x = c ? __crc32cd(x, d) : __crc32d(x, d); x = c ? __crc32cb(x, txt[8]) : __crc32b(x, txt[8]); return ~x; }
static u32 mixed(int c) { u32 x = 0xFFFFFFFF; u32 w = txt[0] | (txt[1] << 8) | (txt[2] << 16) | ((u32)txt[3] << 24); unsigned short h = txt[4] | (txt[5] << 8); x = c ? __crc32cw(x, w) : __crc32w(x, w); x = c ? __crc32ch(x, h) : __crc32h(x, h); for (int i = 6; i < 9; i++) x = c ? __crc32cb(x, txt[i]) : __crc32b(x, txt[i]); return ~x; }
int main(void) {
    chk("crc32 bytes", byt(0), 0xCBF43926); chk("crc32 d+b", wide(0), 0xCBF43926); chk("crc32 w+h+b", mixed(0), 0xCBF43926);
    chk("crc32c bytes", byt(1), 0xE3069283); chk("crc32c d+b", wide(1), 0xE3069283); chk("crc32c w+h+b", mixed(1), 0xE3069283);
    chk("crc32 empty", ~0xFFFFFFFFu, 0); chk("crc32 of a zero byte from 0", __crc32b(0, 0), 0);
    chk("crc32 one byte 0x01 from 0", __crc32b(0, 1), 0x77073096);          // the first entry of the table of the polynomial 0xEDB88320 after 0x00 -> 0x01: table[1] = 0x77073096
    chk("crc32c one byte 0x01 from 0", __crc32cb(0, 1), 0xF26B8303);        // table[1] of the polynomial 0x82F63B78
    out(n_bad ? "FAILED " : "PASS "); num(n_bad ? n_bad : n_run); out(n_bad ? " of " : "/"); num(n_run); out("\n");
    return n_bad;
}
__asm__(".globl _start\n_start:\n mov x0, #0\n bl main\n mov x8, #93\n svc #0\n");
