// a tiny runtime for freestanding x86_64 test programs: system calls and printing, no libc
typedef unsigned long u64; typedef long i64; typedef unsigned int u32; typedef int i32; typedef unsigned char u8; typedef unsigned short u16; typedef short i16; typedef signed char i8;
#if defined(__aarch64__)
static inline long sys4(long n, long a, long b, long c, long d) { register long x8 __asm__("x8") = n; register long x0 __asm__("x0") = a; register long x1 __asm__("x1") = b; register long x2 __asm__("x2") = c; register long x3 __asm__("x3") = d; __asm__ volatile("svc 0" : "+r"(x0) : "r"(x8), "r"(x1), "r"(x2), "r"(x3) : "memory"); return x0; }
#define SYS_OPENAT 56
#define SYS_CLOSE 57
#define SYS_READ 63
#define SYS_LSEEK 62
#define SYS_FSTAT 80
#define SYS_GETCWD 17
#else
static inline long sys4(long n, long a, long b, long c, long d) { long r; register long r10 __asm__("r10") = d; __asm__ volatile("syscall" : "=a"(r) : "a"(n), "D"(a), "S"(b), "d"(c), "r"(r10) : "rcx", "r11", "memory"); return r; }
#define SYS_OPENAT 257
#define SYS_CLOSE 3
#define SYS_READ 0
#define SYS_LSEEK 8
#define SYS_FSTAT 5
#define SYS_GETCWD 79
#endif
#if defined(__aarch64__)
static inline long sys3(long n, long a, long b, long c) { register long x8 __asm__("x8") = n; register long x0 __asm__("x0") = a; register long x1 __asm__("x1") = b; register long x2 __asm__("x2") = c; __asm__ volatile("svc 0" : "+r"(x0) : "r"(x8), "r"(x1), "r"(x2) : "memory"); return x0; }
#define SYS_WRITE 64
#define SYS_EXIT 93
#else
static inline long sys3(long n, long a, long b, long c) { long r; __asm__ volatile("syscall" : "=a"(r) : "a"(n), "D"(a), "S"(b), "d"(c) : "rcx", "r11", "memory"); return r; }
#define SYS_WRITE 1
#define SYS_EXIT 60
#endif
static void wr(const char *s, long n) { sys3(SYS_WRITE, 1, (long)s, n); }
static void puts_(const char *s) { long n = 0; while (s[n]) n++; wr(s, n); }
static void putu(u64 v) { char b[24]; int i = 24; if (v == 0) b[--i] = '0'; while (v) { b[--i] = '0' + v % 10; v /= 10; } wr(b + i, 24 - i); }
static void puti(i64 v) { if (v < 0) { puts_("-"); putu(0 - (u64)v); } else putu(v); }
static void putx(u64 v) { char b[16]; for (int i = 15; i >= 0; i--) { b[i] = "0123456789abcdef"[v & 15]; v >>= 4; } wr(b, 16); }
static void nl(void) { wr("\n", 1); }
static void say(const char *s, i64 v) { puts_(s); puts_(" "); puti(v); nl(); }
static void sayx(const char *s, u64 v) { puts_(s); puts_(" "); putx(v); nl(); }
__attribute__((noreturn)) static void quit(int c) { for (;;) sys3(SYS_EXIT, c, 0, 0); }
void *memcpy(void *d, const void *s, unsigned long n);
void *memset(void *d, int c, unsigned long n);
void *memcpy(void *d, const void *s, unsigned long n) { unsigned char *a = d; const unsigned char *b = s; while (n--) *a++ = *b++; return d; }
void *memset(void *d, int c, unsigned long n) { unsigned char *a = d; while (n--) *a++ = (unsigned char)c; return d; }
int main(void);
#if defined(__x86_64__)
__attribute__((force_align_arg_pointer))
#endif
void _start(void) { quit(main()); }
