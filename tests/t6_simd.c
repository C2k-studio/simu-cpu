#include "rt.h"
// loops that the compiler turns into SSE2 integer and float vector code (at -O2 and up)
#define N 64
static int a[N], b[N], c[N];
static unsigned char ba[N * 4], bb[N * 4];
static short s16[N], t16[N];
static float fa[N], fb[N], fc[N];
static double da[N], db[N];
int main(void) {
    for (int i = 0; i < N; i++) { a[i] = i * 3 - 20; b[i] = (i * 7) % 11 - 5; s16[i] = (short)(i * 300 - 9000); t16[i] = (short)(i * 17 + 3); }
    for (int i = 0; i < N * 4; i++) { ba[i] = (unsigned char)(i * 5); bb[i] = (unsigned char)(255 - i); }
    for (int i = 0; i < N; i++) { fa[i] = (float)i * 0.25f; fb[i] = (float)(N - i) * 0.5f; da[i] = (double)i * 1.5; db[i] = (double)(i % 5); }
    for (int i = 0; i < N; i++) c[i] = a[i] + b[i];
    long s = 0; for (int i = 0; i < N; i++) s += c[i]; say("add", s);
    for (int i = 0; i < N; i++) c[i] = a[i] - b[i] * 2;
    s = 0; for (int i = 0; i < N; i++) s += c[i]; say("sub", s);
    for (int i = 0; i < N; i++) c[i] = a[i] * b[i];
    s = 0; for (int i = 0; i < N; i++) s += c[i]; say("mul", s);
    for (int i = 0; i < N; i++) c[i] = a[i] > b[i] ? a[i] : b[i];
    s = 0; for (int i = 0; i < N; i++) s += c[i]; say("max", s);
    for (int i = 0; i < N; i++) c[i] = (a[i] << 2) ^ (b[i] >> 1);
    s = 0; for (int i = 0; i < N; i++) s += c[i]; say("shift", s);
    for (int i = 0; i < N; i++) c[i] = a[i] & 0xff | (b[i] & 0xf0);
    s = 0; for (int i = 0; i < N; i++) s += c[i]; say("logic", s);
    int dot = 0; for (int i = 0; i < N; i++) dot += (int)s16[i] * (int)t16[i]; say("dot16", dot);
    s = 0; for (int i = 0; i < N * 4; i++) s += (unsigned char)(ba[i] + bb[i]); say("add8", s);
    s = 0; for (int i = 0; i < N * 4; i++) s += ba[i] == bb[i]; say("eq8", s);
    for (int i = 0; i < N; i++) fc[i] = fa[i] * fb[i] + 1.0f;
    float fs = 0; for (int i = 0; i < N; i++) fs += fc[i]; sayx("fsum", *(unsigned int *)&fs);
    double ds = 0; for (int i = 0; i < N; i++) ds += da[i] * db[i]; sayx("dsum", *(unsigned long *)&ds);
    s = 0; for (int i = 0; i < N; i++) s += (int)(fa[i] * 3.0f); say("f2i", s);
    s = 0; for (int i = 0; i < N; i++) s += (long)da[i]; say("d2i", s);
    unsigned h = 2166136261u; for (int i = 0; i < N * 4; i++) { h ^= ba[i]; h *= 16777619u; } say("hash", h);
    return 0;
}
