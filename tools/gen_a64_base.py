#!/usr/bin/env python3
"""tools/gen_a64_base.py: writes tests/a64_base.c, the VALUE test of the ARM64 base instructions (the probe only checks that an instruction runs).
For each instruction the C file has a table of inputs and a table of expected results made HERE by plain Python integer arithmetic (the Arm manual rules written out), and a loop that executes the
instruction through inline assembly and compares. Run: python3 tools/gen_a64_base.py > tests/a64_base.c"""
M64 = (1 << 64) - 1; M32 = (1 << 32) - 1
VALS = [0, 1, 2, 3, 7, 0xFF, 0x7FFFFFFF, 0x80000000, 0xFFFFFFFF, 0x100000000, 0x7FFFFFFFFFFFFFFF, 0x8000000000000000, M64, 0x123456789ABCDEF0, 0xFEDCBA9876543210, 63, 64, 65, 0x8000, 0xFF00FF00FF00FF00]
def s64(x): x &= M64; return x - (1 << 64) if x >> 63 else x
def s32(x): x &= M32; return x - (1 << 32) if x >> 31 else x
def sdiv(a, b, bits):
    if b == 0: return 0
    q = abs(a) // abs(b)
    if (a < 0) != (b < 0): q = -q
    return q
def ror(x, n, bits): n %= bits; m = (1 << bits) - 1; x &= m; return ((x >> n) | (x << (bits - n))) & m
def clz(x, bits): x &= (1 << bits) - 1; return bits - x.bit_length()
def cls(x, bits):
    x &= (1 << bits) - 1; sgn = (x >> (bits - 1)) & 1
    y = (~x & ((1 << bits) - 1)) if sgn else x
    return clz(y, bits) - 1
def rbit(x, bits): return int(format(x & ((1 << bits) - 1), "0%db" % bits)[::-1], 2)
def rev(x, bits, unit):
    b = (x & ((1 << bits) - 1)).to_bytes(bits // 8, "little"); out = b""
    for i in range(0, len(b), unit // 8): out += b[i:i + unit // 8][::-1]
    return int.from_bytes(out, "little")
def flags_sub(a, b, bits):                      # N Z C V of a - b
    m = (1 << bits) - 1; a &= m; b &= m; r = (a - b) & m
    n = r >> (bits - 1); z = int(r == 0); c = int(a >= b)
    sa = a >> (bits - 1); sb = b >> (bits - 1); v = int(sa != sb and (r >> (bits - 1)) != sa)
    return n, z, c, v
def flags_add(a, b, cin, bits):
    m = (1 << bits) - 1; a &= m; b &= m; t = a + b + cin; r = t & m
    n = r >> (bits - 1); z = int(r == 0); c = int(t > m)
    sa = a >> (bits - 1); sb = b >> (bits - 1); v = int(sa == sb and (r >> (bits - 1)) != sa)
    return n, z, c, v
def cond(c, f):
    n, z, cc, v = f
    t = {"eq": z == 1, "ne": z == 0, "cs": cc == 1, "cc": cc == 0, "mi": n == 1, "pl": n == 0, "vs": v == 1, "vc": v == 0,
         "hi": cc == 1 and z == 0, "ls": not (cc == 1 and z == 0), "ge": n == v, "lt": n != v, "gt": z == 0 and n == v, "le": not (z == 0 and n == v)}
    return t[c]
CONDS = ["eq", "ne", "cs", "cc", "mi", "pl", "vs", "vc", "hi", "ls", "ge", "lt", "gt", "le"]
ops = []          # (name, template with %0 result, %1 a, %2 b, python function(a, b) -> 64 bit result)
def op(name, tmpl, fn): ops.append((name, tmpl, fn))
x = lambda f: (lambda a, b: f(a, b) & M64)
w = lambda f: (lambda a, b: f(a & M32, b & M32) & M32)
op("add", "add %0, %1, %2", x(lambda a, b: a + b)); op("sub", "sub %0, %1, %2", x(lambda a, b: a - b)); op("and", "and %0, %1, %2", x(lambda a, b: a & b)); op("orr", "orr %0, %1, %2", x(lambda a, b: a | b))
op("eor", "eor %0, %1, %2", x(lambda a, b: a ^ b)); op("bic", "bic %0, %1, %2", x(lambda a, b: a & ~b)); op("orn", "orn %0, %1, %2", x(lambda a, b: a | ~b)); op("eon", "eon %0, %1, %2", x(lambda a, b: a ^ ~b))
op("mul", "mul %0, %1, %2", x(lambda a, b: a * b)); op("udiv", "udiv %0, %1, %2", x(lambda a, b: a // b if b else 0)); op("sdiv", "sdiv %0, %1, %2", x(lambda a, b: sdiv(s64(a), s64(b), 64)))
op("smulh", "smulh %0, %1, %2", x(lambda a, b: (s64(a) * s64(b)) >> 64)); op("umulh", "umulh %0, %1, %2", x(lambda a, b: (a * b) >> 64))
op("lslv", "lsl %0, %1, %2", x(lambda a, b: a << (b % 64))); op("lsrv", "lsr %0, %1, %2", x(lambda a, b: a >> (b % 64))); op("asrv", "asr %0, %1, %2", x(lambda a, b: s64(a) >> (b % 64))); op("rorv", "ror %0, %1, %2", x(lambda a, b: ror(a, b, 64)))
op("smull", "smull %0, %w1, %w2", x(lambda a, b: s32(a) * s32(b))); op("umull", "umull %0, %w1, %w2", x(lambda a, b: (a & M32) * (b & M32))); op("smnegl", "smnegl %0, %w1, %w2", x(lambda a, b: -(s32(a) * s32(b))))
op("add_w", "add %w0, %w1, %w2", w(lambda a, b: a + b)); op("sub_w", "sub %w0, %w1, %w2", w(lambda a, b: a - b)); op("mul_w", "mul %w0, %w1, %w2", w(lambda a, b: a * b))
op("udiv_w", "udiv %w0, %w1, %w2", w(lambda a, b: a // b if b else 0)); op("sdiv_w", "sdiv %w0, %w1, %w2", w(lambda a, b: sdiv(s32(a), s32(b), 32)))
op("lslv_w", "lsl %w0, %w1, %w2", w(lambda a, b: a << (b % 32))); op("lsrv_w", "lsr %w0, %w1, %w2", w(lambda a, b: a >> (b % 32))); op("asrv_w", "asr %w0, %w1, %w2", w(lambda a, b: s32(a) >> (b % 32))); op("rorv_w", "ror %w0, %w1, %w2", w(lambda a, b: ror(a, b, 32)))
op("add_uxtb", "add %0, %1, %w2, uxtb", x(lambda a, b: a + (b & 0xFF))); op("add_sxth2", "add %0, %1, %w2, sxth #2", x(lambda a, b: a + (((b & 0xFFFF) - (1 << 16) if b & 0x8000 else b & 0xFFFF) << 2)))
op("add_sxtw3", "add %0, %1, %w2, sxtw #3", x(lambda a, b: a + (s32(b) << 3))); op("sub_lsl4", "sub %0, %1, %2, lsl #4", x(lambda a, b: a - (b << 4))); op("add_asr7", "add %0, %1, %2, asr #7", x(lambda a, b: a + (s64(b) >> 7)))
op("orr_ror13", "orr %0, %1, %2, ror #13", x(lambda a, b: a | ror(b, 13, 64))); op("eor_lsr9", "eor %0, %1, %2, lsr #9", x(lambda a, b: a ^ (b >> 9)))
op("extr7", "extr %0, %1, %2, #7", x(lambda a, b: ((a << 64 | b) >> 7))); op("extr_w5", "extr %w0, %w1, %w2, #5", w(lambda a, b: ((a & M32) << 32 | (b & M32)) >> 5))
op("csel_cs", "cmp %1, %2\n csel %0, %1, %2, hs", x(lambda a, b: a if (a & M64) >= (b & M64) else b)); op("csinc_lt", "cmp %1, %2\n csinc %0, %1, %2, lt", x(lambda a, b: a if s64(a) < s64(b) else b + 1))
op("csinv_ne", "cmp %1, %2\n csinv %0, %1, %2, ne", x(lambda a, b: a if a != b else ~b)); op("csneg_gt", "cmp %1, %2\n csneg %0, %1, %2, gt", x(lambda a, b: a if s64(a) > s64(b) else -b))
op("csel_w_ls", "cmp %w1, %w2\n csel %w0, %w1, %w2, ls", w(lambda a, b: a if a <= b else b))
op("adc", "cmp %1, %2\n adc %0, %1, %2", x(lambda a, b: a + b + int((a & M64) >= (b & M64)))); op("sbc", "cmp %1, %2\n sbc %0, %1, %2", x(lambda a, b: a - b - 1 + int((a & M64) >= (b & M64))))
op("adc_w_nocarry", "adds xzr, xzr, xzr\n adc %w0, %w1, %w2", w(lambda a, b: a + b)); op("sbc_nocarry", "adds xzr, xzr, xzr\n sbc %0, %1, %2", x(lambda a, b: a - b - 1))
# flags: the NZCV after the instruction, read with mrs, as 4 bits NZCV
def nzcv(f): return (f[0] << 3) | (f[1] << 2) | (f[2] << 1) | f[3]
op("cmp_flags", "cmp %1, %2\n mrs %0, nzcv\n lsr %0, %0, #28", lambda a, b: nzcv(flags_sub(a, b, 64))); op("cmp_flags_w", "cmp %w1, %w2\n mrs %0, nzcv\n lsr %0, %0, #28", lambda a, b: nzcv(flags_sub(a, b, 32)))
op("cmn_flags", "cmn %1, %2\n mrs %0, nzcv\n lsr %0, %0, #28", lambda a, b: nzcv(flags_add(a, b, 0, 64))); op("cmn_flags_w", "cmn %w1, %w2\n mrs %0, nzcv\n lsr %0, %0, #28", lambda a, b: nzcv(flags_add(a, b, 0, 32)))
op("tst_flags", "tst %1, %2\n mrs %0, nzcv\n lsr %0, %0, #28", lambda a, b: ((((a & b & M64) >> 63) << 3) | (int((a & b & M64) == 0) << 2)))
op("adds_sum", "adds %0, %1, %2", x(lambda a, b: a + b)); op("subs_diff", "subs %0, %1, %2", x(lambda a, b: a - b))
for c in CONDS:
    op("cset_" + c, "cmp %1, %2\n cset %0, " + c, (lambda c: lambda a, b: int(cond(c, flags_sub(a, b, 64))))(c))
    op("cset_w_" + c, "cmp %w1, %w2\n cset %0, " + c, (lambda c: lambda a, b: int(cond(c, flags_sub(a, b, 32))))(c))
op("ccmp_eq", "cmp %1, %2\n ccmp %1, %2, #5, eq\n mrs %0, nzcv\n lsr %0, %0, #28", lambda a, b: nzcv(flags_sub(a, b, 64)) if a == b else 5)
op("ccmn_ne", "cmp %1, %2\n ccmn %1, %2, #10, ne\n mrs %0, nzcv\n lsr %0, %0, #28", lambda a, b: nzcv(flags_add(a, b, 0, 64)) if a != b else 10)
un = []           # (name, template %0 result, %1 input, fn)
def u(name, tmpl, fn): un.append((name, tmpl, fn))
for bits, r in ((64, "%1"), (32, "%w1")):
    sfx = "" if bits == 64 else "_w"; d = "%0" if bits == 64 else "%w0"; m = (1 << bits) - 1
    u("clz" + sfx, "clz %s, %s" % (d, r), (lambda bits: lambda a: clz(a, bits))(bits)); u("cls" + sfx, "cls %s, %s" % (d, r), (lambda bits: lambda a: cls(a, bits))(bits))
    u("rbit" + sfx, "rbit %s, %s" % (d, r), (lambda bits: lambda a: rbit(a, bits))(bits)); u("rev" + sfx, "rev %s, %s" % (d, r), (lambda bits: lambda a: rev(a, bits, bits))(bits))
    u("rev16" + sfx, "rev16 %s, %s" % (d, r), (lambda bits: lambda a: rev(a, bits, 16))(bits))
u("rev32", "rev32 %0, %1", lambda a: rev(a, 64, 32))
u("sxtb", "sxtb %0, %w1", lambda a: (a & 0xFF) - 256 if a & 0x80 else a & 0xFF); u("sxth", "sxth %0, %w1", lambda a: (a & 0xFFFF) - 65536 if a & 0x8000 else a & 0xFFFF); u("sxtw", "sxtw %0, %w1", lambda a: s32(a))
u("uxtb", "uxtb %w0, %w1", lambda a: a & 0xFF); u("uxth", "uxth %w0, %w1", lambda a: a & 0xFFFF)
u("ubfx_8_12", "ubfx %0, %1, #8, #12", lambda a: (a >> 8) & 0xFFF); u("sbfx_8_12", "sbfx %0, %1, #8, #12", lambda a: ((a >> 8) & 0xFFF) - 4096 if (a >> 19) & 1 else (a >> 8) & 0xFFF)
u("ubfx_w_4_5", "ubfx %w0, %w1, #4, #5", lambda a: (a >> 4) & 31); u("sbfx_w_4_5", "sbfx %w0, %w1, #4, #5", lambda a: (((a >> 4) & 31) - 32) & M32 if (a >> 8) & 1 else (a >> 4) & 31)
u("lsl_imm", "lsl %0, %1, #13", lambda a: a << 13); u("lsr_imm", "lsr %0, %1, #13", lambda a: a >> 13); u("asr_imm", "asr %0, %1, #13", lambda a: s64(a) >> 13); u("ror_imm", "ror %0, %1, #13", lambda a: ror(a, 13, 64))
u("lsl_imm_w", "lsl %w0, %w1, #5", lambda a: a << 5); u("asr_imm_w", "asr %w0, %w1, #5", lambda a: s32(a) >> 5)
u("bfi_pre", "mov %0, #-1\n bfi %0, %1, #12, #8", lambda a: (M64 & ~(0xFF << 12)) | ((a & 0xFF) << 12)); u("bfxil_pre", "mov %0, #-1\n lsl %0, %0, #8\n bfxil %0, %1, #4, #6", lambda a: ((M64 << 8) & M64 & ~63) | ((a >> 4) & 63))
u("neg", "neg %0, %1", lambda a: -a); u("mvn", "mvn %0, %1", lambda a: ~a); u("add_imm", "add %0, %1, #4095", lambda a: a + 4095); u("sub_imm_lsl12", "sub %0, %1, #3, lsl #12", lambda a: a - 3 * 4096)
u("and_imm", "and %0, %1, #0x00ff00ff00ff00ff", lambda a: a & 0x00FF00FF00FF00FF); u("orr_imm", "orr %0, %1, #0xf0f0f0f0f0f0f0f0", lambda a: a | 0xF0F0F0F0F0F0F0F0); u("eor_imm_w", "eor %w0, %w1, #0x0000ffff", lambda a: a ^ 0xFFFF)
u("movz", "movz %0, #0x1234, lsl #32", lambda a: 0x1234 << 32); u("movn", "movn %0, #0x1234, lsl #16", lambda a: ~(0x1234 << 16)); u("movk", "mov %0, %1\n movk %0, #0xABCD, lsl #16", lambda a: (a & ~(0xFFFF << 16)) | (0xABCD << 16))
tri = []          # three inputs: madd, msub, smaddl...
def t(name, tmpl, fn): tri.append((name, tmpl, fn))
t("madd", "madd %0, %1, %2, %3", lambda a, b, c: a * b + c); t("msub", "msub %0, %1, %2, %3", lambda a, b, c: c - a * b)
t("smaddl", "smaddl %0, %w1, %w2, %3", lambda a, b, c: s32(a) * s32(b) + c); t("umsubl", "umsubl %0, %w1, %w2, %3", lambda a, b, c: c - (a & M32) * (b & M32)); t("umaddl", "umaddl %0, %w1, %w2, %3", lambda a, b, c: (a & M32) * (b & M32) + c)
t("madd_w", "madd %w0, %w1, %w2, %w3", lambda a, b, c: ((a & M32) * (b & M32) + (c & M32)) & M32)
def cname(n): return n.replace("-", "_")
out = []
out.append('// GENERATED by tools/gen_a64_base.py: do not edit. The value test of the ARM64 base instructions: each instruction is executed through inline assembly for every pair of inputs of a table\n// and the result is compared with the number made by Python integer arithmetic (the Arm manual rules written out in the generator), which is a different program from the code under test. Prints "PASS n/n".\n')
out.append('typedef unsigned long u64;\nvoid *memcpy(void *d, const void *s, unsigned long n) { char *a = d; const char *b = s; while (n--) *a++ = *b++; return d; }\n')
out.append('static void wr(const char *s, long n) { register long x0 __asm__("x0") = 1; register const char *x1 __asm__("x1") = s; register long x2 __asm__("x2") = n; register long x8 __asm__("x8") = 64; __asm__ volatile("svc #0" : "+r"(x0) : "r"(x1), "r"(x2), "r"(x8) : "memory"); }\nstatic void out(const char *s) { long n = 0; while (s[n]) n++; wr(s, n); }\nstatic void hex(u64 v) { char b[17]; for (int i = 15; i >= 0; i--) { b[i] = "0123456789abcdef"[v & 15]; v >>= 4; } b[16] = 0; out(b); }\nstatic void num(long v) { char b[24]; int i = 23; b[i] = 0; if (v == 0) b[--i] = \'0\'; while (v > 0) { b[--i] = \'0\' + v % 10; v /= 10; } out(b + i); }\nstatic long n_run, n_bad;\nstatic void bad(const char *name, u64 a, u64 b, u64 c, u64 got, u64 want) { n_bad++; if (n_bad < 40) { out("FAIL "); out(name); out(" a="); hex(a); out(" b="); hex(b); out(" c="); hex(c); out(" got="); hex(got); out(" want="); hex(want); out("\\n"); } }\n')
out.append("static const u64 V[%d] = {%s};\n" % (len(VALS), ", ".join("0x%XUL" % v for v in VALS)))
n = len(VALS)
for name, tmpl, fn in ops:
    exp = [fn(a, b) & M64 for a in VALS for b in VALS]
    out.append("static const u64 E_%s[%d] = {%s};\n" % (cname(name), len(exp), ", ".join("0x%XUL" % e for e in exp)))
    asm = tmpl.replace("\n", "\\n\\t")
    out.append('static void t_%s(void) { for (int i = 0; i < %d; i++) for (int j = 0; j < %d; j++) { u64 r; u64 a = V[i], b = V[j]; __asm__ volatile("%s" : "=&r"(r) : "r"(a), "r"(b) : "cc"); n_run++; if (r != E_%s[i * %d + j]) bad("%s", a, b, 0, r, E_%s[i * %d + j]); } }\n' % (cname(name), n, n, asm, cname(name), n, name, cname(name), n))
for name, tmpl, fn in un:
    exp = [fn(a) & (M32 if "%w0" in tmpl else M64) for a in VALS]
    out.append("static const u64 E_%s[%d] = {%s};\n" % (cname(name), len(exp), ", ".join("0x%XUL" % e for e in exp)))
    asm = tmpl.replace("\n", "\\n\\t")
    out.append('static void t_%s(void) { for (int i = 0; i < %d; i++) { u64 r; u64 a = V[i]; __asm__ volatile("%s" : "=&r"(r) : "r"(a) : "cc"); n_run++; if (r != E_%s[i]) bad("%s", a, 0, 0, r, E_%s[i]); } }\n' % (cname(name), n, asm, cname(name), name, cname(name)))
T3 = [0, 1, 7, 0xFFFFFFFF, 0x8000000000000000, M64, 0x123456789ABCDEF0, 0x80000000]
for name, tmpl, fn in tri:
    exp = [fn(a, b, c) & (M32 if name.endswith("_w") else M64) for a in T3 for b in T3 for c in T3]
    out.append("static const u64 T3[%d] = {%s};\n" % (len(T3), ", ".join("0x%XUL" % v for v in T3))) if name == "madd" else None
    out.append("static const u64 E_%s[%d] = {%s};\n" % (cname(name), len(exp), ", ".join("0x%XUL" % e for e in exp)))
    asm = tmpl.replace("\n", "\\n\\t")
    out.append('static void t_%s(void) { for (int i = 0; i < %d; i++) for (int j = 0; j < %d; j++) for (int k = 0; k < %d; k++) { u64 r; u64 a = T3[i], b = T3[j], c = T3[k]; __asm__ volatile("%s" : "=&r"(r) : "r"(a), "r"(b), "r"(c)); n_run++; if (r != E_%s[(i * %d + j) * %d + k]) bad("%s", a, b, c, r, E_%s[(i * %d + j) * %d + k]); } }\n' % (cname(name), len(T3), len(T3), len(T3), asm, cname(name), len(T3), len(T3), name, cname(name), len(T3), len(T3)))
out.append("int main(void) {\n")
for name, _, _ in ops + un + tri: out.append("    t_%s();\n" % cname(name))
out.append('    out(n_bad ? "FAILED " : "PASS "); num(n_bad ? n_bad : n_run); out(n_bad ? " of " : "/"); num(n_run); out("\\n");\n    return n_bad != 0;\n}\n__asm__(".globl _start\\n_start:\\n mov x0, #0\\n bl main\\n mov x8, #93\\n svc #0\\n");\n')
import sys
sys.stdout.write("".join(out))
