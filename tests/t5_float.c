#include "rt.h"
// floating point: add, sub, mul, div, sqrt, compare, convert, bits (the numbers are printed as integers and bit patterns)
static double dsqrt(double x) { double r; __asm__("sqrtsd %1, %0" : "=x"(r) : "x"(x)); return r; }
static float fsqrt_(float x) { float r; __asm__("sqrtss %1, %0" : "=x"(r) : "x"(x)); return r; }
typedef union { double d; u64 u; } du;
typedef union { float f; u32 u; } fu;
static u64 dbits(double d) { du x; x.d = d; return x.u; }
static u32 fbits(float f) { fu x; x.f = f; return x.u; }
static double series(int n) { double s = 0.0; for (int i = 1; i <= n; i++) s += 1.0 / (double)(i * i); return s; }
static float fseries(int n) { float s = 0.0f; for (int i = 1; i <= n; i++) s += 1.0f / (float)(i * i); return s; }
static double dmax(double a, double b) { return a > b ? a : b; }
static double dmin(double a, double b) { return a < b ? a : b; }
int main(void) {
    double a = 3.25, b = 1.5;
    sayx("add", dbits(a + b)); sayx("sub", dbits(a - b)); sayx("mul", dbits(a * b)); sayx("div", dbits(a / b));
    sayx("sqrt", dbits(dsqrt(2.0)));
    float c = 3.25f, d = 1.5f;
    sayx("fadd", fbits(c + d)); sayx("fsub", fbits(c - d)); sayx("fmul", fbits(c * d)); sayx("fdiv", fbits(c / d));
    sayx("fsqrt", fbits(fsqrt_(2.0f)));
    sayx("series", dbits(series(1000))); sayx("fseries", fbits(fseries(1000)));
    say("trunc", (i64)(a * 1000.0)); say("trunc_neg", (i64)(-a * 1000.0)); say("int32", (int)(b * 10.0));
    say("from_int", (i64)(((double)12345) * 2.0)); say("from_neg", (i64)((double)(-7) * 3.0));
    sayx("f2d", dbits((double)c)); sayx("d2f", fbits((float)(a / 3.0)));
    say("lt", a < b); say("gt", a > b); say("eq", a == a); say("ne", a != b); say("le", b <= b);
    double nanv = 0.0; nanv = nanv / nanv;
    say("nan_eq", nanv == nanv); say("nan_ne", nanv != nanv); say("nan_lt", nanv < 1.0);
    sayx("max", dbits(dmax(a, b))); sayx("min", dbits(dmin(a, b)));
    double arr[4]; for (int i = 0; i < 4; i++) arr[i] = (double)i * 0.5;
    double sum = 0.0; for (int i = 0; i < 4; i++) sum += arr[i];
    sayx("arr", dbits(sum));
    double neg = -a; sayx("neg", dbits(neg)); sayx("abs", dbits(neg < 0.0 ? -neg : neg));
    return 0;
}
