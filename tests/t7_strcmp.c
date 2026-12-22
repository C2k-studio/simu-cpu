// SIM-CPU group 4: SSE4.2 string compare (pcmpistri, pcmpistrm, pcmpestri, pcmpestrm) in the four ways (equal any, ranges, equal each, equal ordered), both element sizes, signed and unsigned, every polarity, both outputs.
// The expected output is what qemu-x86_64 prints (test_x86.sh compares simucli with it at five optimisation levels).
#include <nmmintrin.h>
#include "rt.h"
#define T __attribute__((target("sse4.2"), noinline))
static const char *sa[] = {"", "a", "hello world", "abcabcabcabcabc", "0123456789ABCDE", "az09", "needle", "hay needle stack"};
static const char *sb[] = {"", "a", "world hello", "xxabcabcabcabcx", "9876543210EDCBA", "AZ", "hay needle stack", "e"};
T static void rep(const char *n, __m128i m) { u64 o[2]; _mm_storeu_si128((__m128i *)o, m); puts_(n); puts_(" "); putx(o[1]); puts_(" "); putx(o[0]); nl(); }
#define RUN(MODE) { \
    say("i" #MODE, _mm_cmpistri(a, b, MODE)); say("ia" #MODE, _mm_cmpistra(a, b, MODE) * 8 + _mm_cmpistrc(a, b, MODE) * 4 + _mm_cmpistro(a, b, MODE) * 2 + _mm_cmpistrs(a, b, MODE)); say("iz" #MODE, _mm_cmpistrz(a, b, MODE)); \
    rep("m" #MODE, _mm_cmpistrm(a, b, MODE)); say("e" #MODE, _mm_cmpestri(a, la, b, lb, MODE)); say("ec" #MODE, _mm_cmpestrc(a, la, b, lb, MODE) * 4 + _mm_cmpestrz(a, la, b, lb, MODE) * 2 + _mm_cmpestrs(a, la, b, lb, MODE)); rep("em" #MODE, _mm_cmpestrm(a, la, b, lb, MODE)); }
T static void run(int i, int j) {
    __m128i a = _mm_loadu_si128((const __m128i *)sa[i]), b = _mm_loadu_si128((const __m128i *)sb[j]);
    int la = i * 2, lb = (j * 3) % 17;
    RUN(_SIDD_UBYTE_OPS | _SIDD_CMP_EQUAL_ANY | _SIDD_POSITIVE_POLARITY | _SIDD_LEAST_SIGNIFICANT)
    RUN(_SIDD_UBYTE_OPS | _SIDD_CMP_EQUAL_ANY | _SIDD_NEGATIVE_POLARITY | _SIDD_MOST_SIGNIFICANT | _SIDD_UNIT_MASK)
    RUN(_SIDD_UBYTE_OPS | _SIDD_CMP_RANGES | _SIDD_MASKED_NEGATIVE_POLARITY | _SIDD_LEAST_SIGNIFICANT)
    RUN(_SIDD_SBYTE_OPS | _SIDD_CMP_RANGES | _SIDD_POSITIVE_POLARITY | _SIDD_MOST_SIGNIFICANT | _SIDD_BIT_MASK)
    RUN(_SIDD_UBYTE_OPS | _SIDD_CMP_EQUAL_EACH | _SIDD_NEGATIVE_POLARITY | _SIDD_LEAST_SIGNIFICANT)
    RUN(_SIDD_UBYTE_OPS | _SIDD_CMP_EQUAL_EACH | _SIDD_MASKED_POSITIVE_POLARITY | _SIDD_UNIT_MASK)
    RUN(_SIDD_UBYTE_OPS | _SIDD_CMP_EQUAL_ORDERED | _SIDD_POSITIVE_POLARITY | _SIDD_LEAST_SIGNIFICANT)
    RUN(_SIDD_UBYTE_OPS | _SIDD_CMP_EQUAL_ORDERED | _SIDD_MASKED_NEGATIVE_POLARITY | _SIDD_MOST_SIGNIFICANT | _SIDD_UNIT_MASK)
    RUN(_SIDD_UWORD_OPS | _SIDD_CMP_EQUAL_ANY | _SIDD_POSITIVE_POLARITY | _SIDD_LEAST_SIGNIFICANT)
    RUN(_SIDD_SWORD_OPS | _SIDD_CMP_RANGES | _SIDD_NEGATIVE_POLARITY | _SIDD_MOST_SIGNIFICANT | _SIDD_UNIT_MASK)
    RUN(_SIDD_UWORD_OPS | _SIDD_CMP_EQUAL_EACH | _SIDD_POSITIVE_POLARITY | _SIDD_LEAST_SIGNIFICANT)
    RUN(_SIDD_UWORD_OPS | _SIDD_CMP_EQUAL_ORDERED | _SIDD_MASKED_POSITIVE_POLARITY | _SIDD_BIT_MASK)
}
int main(void) {
    for (int i = 0; i < 8; i++) for (int j = 0; j < 8; j++) run(i, j);
    return 0;
}
