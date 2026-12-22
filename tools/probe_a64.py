#!/usr/bin/env python3
"""tools/probe_a64.py [SIMUCLI] [--group N]: which ARM64 (AArch64) instructions does simucli run? One tiny freestanding program per instruction (assembled and linked with clang + lld),
run with simucli: ok (ran to the end), UNIMPL (simucli says the instruction is unknown), FAULT (other failure). Registers x0..x3 are small numbers, x4 / x5 point to a 256 byte scratch area (the vector registers are not loaded: the core has no NEON load yet).
It checks only that the instruction is known and runs (the VALUES are for the tests of each group). Output: a table per group, and "N of M run (ok)" for the gap table reports/SIM-CPU-gaps.md."""
import os, subprocess, sys, tempfile
here = os.path.dirname(os.path.abspath(__file__))
S = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 and not sys.argv[1].startswith("--") else os.path.join(here, "..", "_out", "simucli"))
only = int(sys.argv[sys.argv.index("--group") + 1]) if "--group" in sys.argv else None
env = dict(os.environ, LD_LIBRARY_PATH="/data/data/com.termux/files/usr/lib")
PRE = """.globl _start
_start:
 mov x0, #1
 mov x1, #3
 mov x2, #2
 mov x3, #7
 sub x4, sp, #512
 and x4, x4, #-64
 sub x5, sp, #256
 and x5, x5, #-64
"""
POST = """
 mov x8, #93
 mov x0, #0
 svc #0
"""
G = {
 1: ("base integer, branches, loads and stores, bitfields, flags", [
  "add x0, x1, x2", "adds x0, x1, x2", "sub x0, x1, x2, lsl #2", "adc x0, x1, x2", "sbc x0, x1, x2", "neg x0, x1", "mul x0, x1, x2", "madd x0, x1, x2, x3", "msub x0, x1, x2, x3",
  "smulh x0, x1, x2", "umulh x0, x1, x2", "smull x0, w1, w2", "umull x0, w1, w2", "smaddl x0, w1, w2, x3", "udiv x0, x1, x2", "sdiv x0, x1, x2", "and x0, x1, x2", "orr x0, x1, #0xff",
  "eor x0, x1, x2", "bic x0, x1, x2", "orn x0, x1, x2", "eon x0, x1, x2", "ands x0, x1, x2", "tst x0, x1", "mvn x0, x1", "lsl x0, x1, x2", "lsr x0, x1, #3", "asr x0, x1, x2", "ror x0, x1, #5",
  "extr x0, x1, x2, #7", "ubfx x0, x1, #2, #5", "sbfx x0, x1, #2, #5", "bfi x0, x1, #4, #8", "bfxil x0, x1, #4, #8", "sxtb x0, w1", "sxth x0, w1", "sxtw x0, w1", "uxtb w0, w1", "uxth w0, w1",
  "clz x0, x1", "cls x0, x1", "rbit x0, x1", "rev x0, x1", "rev16 x0, x1", "rev32 x0, x1", "csel x0, x1, x2, eq", "csinc x0, x1, x2, ne", "csinv x0, x1, x2, lt", "csneg x0, x1, x2, ge", "cset x0, eq",
  "ccmp x1, x2, #4, eq", "ccmn x1, #3, #0, ne", "cmp x1, x2", "cmn x1, x2", "movz x0, #5, lsl #16", "movk x0, #5, lsl #32", "movn x0, #5", "adr x0, .", "adrp x0, .",
  "b 1f; 1:", "bl 1f; 1:", "br x4", "blr x4", "ret x30", "cbz x0, 1f; 1:", "cbnz x0, 1f; 1:", "tbz x0, #3, 1f; 1:", "tbnz x0, #3, 1f; 1:", "b.eq 1f; 1:",
  "ldr x0, [x4]", "ldr w0, [x4, #4]", "ldrb w0, [x4]", "ldrh w0, [x4]", "ldrsb x0, [x4]", "ldrsh x0, [x4]", "ldrsw x0, [x4]", "str x0, [x4]", "strb w0, [x4]", "strh w0, [x4]",
  "ldr x0, [x4, x1, lsl #3]", "ldr x0, [x4, #8]!", "ldr x0, [x4], #8", "ldp x0, x1, [x4]", "stp x0, x1, [x4, #16]!", "ldp x0, x1, [x4], #16", "ldpsw x0, x1, [x4]", "ldur x0, [x4, #1]", "stur x0, [x4, #1]",
  "ldr x0, 1f; 1: nop", "ldtr x0, [x4]", "prfm pldl1keep, [x4]", "ldxr x0, [x4]", "stxr w1, x0, [x4]", "ldaxr x0, [x4]", "stlxr w1, x0, [x4]", "ldar x0, [x4]", "stlr x0, [x4]", "ldxp x0, x1, [x4]",
  "dmb ish", "dsb sy", "isb", "nop", "yield", "wfe", "sev", "clrex", "mrs x0, nzcv", "msr nzcv, x0", "mrs x0, cntvct_el0", "mrs x0, cntfrq_el0", "mrs x0, tpidr_el0", "msr tpidr_el0, x0",
  "mrs x0, fpcr", "msr fpcr, x0", "mrs x0, fpsr", "mrs x0, midr_el1", "mrs x0, id_aa64isar0_el1", "mrs x0, id_aa64pfr0_el1", "hint #34", "udf #0" ]),
 2: ("scalar floating point", [
  "fadd d0, d1, d2", "fsub s0, s1, s2", "fmul d0, d1, d2", "fdiv d0, d1, d2", "fsqrt d0, d1", "fabs d0, d1", "fneg d0, d1", "fmax d0, d1, d2", "fmin d0, d1, d2", "fmaxnm d0, d1, d2", "fminnm d0, d1, d2",
  "fmadd d0, d1, d2, d3", "fmsub d0, d1, d2, d3", "fnmadd d0, d1, d2, d3", "fnmsub d0, d1, d2, d3", "fcmp d0, d1", "fcmp d0, #0.0", "fcmpe d0, d1", "fccmp d0, d1, #4, eq", "fcsel d0, d1, d2, eq",
  "fmov d0, x0", "fmov x0, d0", "fmov d0, #1.0", "fmov d0, d1", "fmov v0.d[1], x0", "fmov x0, v0.d[1]", "fcvt s0, d1", "fcvt d0, s1", "fcvt h0, s1", "fcvt s0, h1", "scvtf d0, x0", "ucvtf d0, x0", "scvtf d0, w0, #4",
  "fcvtzs x0, d1", "fcvtzu x0, d1", "fcvtns x0, d1", "fcvtms x0, d1", "fcvtps x0, d1", "fcvtas x0, d1", "frintn d0, d1", "frintm d0, d1", "frintp d0, d1", "frintz d0, d1", "frinta d0, d1", "frinti d0, d1", "frintx d0, d1",
  "frint32z d0, d1", "frint64x d0, d1", "fjcvtzs w0, d1", "fmadd h0, h1, h2, h3", "fadd h0, h1, h2", "bfcvt h0, s1" ]),
 3: ("NEON (Advanced SIMD): integer, logic, compare, shifts, permutes", [
  "add v0.16b, v1.16b, v2.16b", "add v0.2d, v1.2d, v2.2d", "sub v0.4s, v1.4s, v2.4s", "mul v0.4s, v1.4s, v2.4s", "mla v0.4s, v1.4s, v2.4s", "mls v0.8h, v1.8h, v2.8h", "and v0.16b, v1.16b, v2.16b", "orr v0.16b, v1.16b, v2.16b",
  "eor v0.16b, v1.16b, v2.16b", "bic v0.16b, v1.16b, v2.16b", "orn v0.16b, v1.16b, v2.16b", "bsl v0.16b, v1.16b, v2.16b", "bit v0.16b, v1.16b, v2.16b", "bif v0.16b, v1.16b, v2.16b", "not v0.16b, v1.16b",
  "cmeq v0.4s, v1.4s, v2.4s", "cmgt v0.4s, v1.4s, v2.4s", "cmge v0.4s, v1.4s, #0", "cmhi v0.4s, v1.4s, v2.4s", "cmtst v0.4s, v1.4s, v2.4s", "abs v0.4s, v1.4s", "neg v0.4s, v1.4s", "smax v0.4s, v1.4s, v2.4s", "umin v0.4s, v1.4s, v2.4s",
  "saba v0.4s, v1.4s, v2.4s", "uabd v0.4s, v1.4s, v2.4s", "shl v0.4s, v1.4s, #3", "ushr v0.4s, v1.4s, #3", "sshr v0.4s, v1.4s, #3", "ssra v0.4s, v1.4s, #3", "sli v0.4s, v1.4s, #3", "sri v0.4s, v1.4s, #3", "ushl v0.4s, v1.4s, v2.4s", "sshl v0.4s, v1.4s, v2.4s",
  "shrn v0.4h, v1.4s, #3", "sshll v0.2d, v1.2s, #3", "uxtl v0.2d, v1.2s", "sxtl v0.2d, v1.2s", "xtn v0.4h, v1.4s", "xtn2 v0.8h, v1.4s", "sqxtn v0.4h, v1.4s", "uqxtun v0.4h, v1.4s", "sqadd v0.4s, v1.4s, v2.4s", "uqsub v0.4s, v1.4s, v2.4s",
  "sqdmulh v0.4s, v1.4s, v2.4s", "sqrdmulh v0.4s, v1.4s, v2.4s", "smull v0.2d, v1.2s, v2.2s", "umull2 v0.2d, v1.4s, v2.4s", "smlal v0.2d, v1.2s, v2.2s", "pmull v0.8h, v1.8b, v2.8b", "pmull v0.1q, v1.1d, v2.1d",
  "uaddlv h0, v1.16b", "addv s0, v1.4s", "addp v0.4s, v1.4s, v2.4s", "addp d0, v1.2d", "smaxv s0, v1.4s", "uminv b0, v1.16b", "saddlp v0.2d, v1.4s", "uadalp v0.2d, v1.4s", "cnt v0.16b, v1.16b", "cls v0.4s, v1.4s", "clz v0.4s, v1.4s", "rbit v0.16b, v1.16b",
  "rev64 v0.4s, v1.4s", "rev32 v0.8h, v1.8h", "zip1 v0.4s, v1.4s, v2.4s", "zip2 v0.16b, v1.16b, v2.16b", "uzp1 v0.4s, v1.4s, v2.4s", "uzp2 v0.2d, v1.2d, v2.2d", "trn1 v0.4s, v1.4s, v2.4s", "trn2 v0.8h, v1.8h, v2.8h", "ext v0.16b, v1.16b, v2.16b, #5",
  "tbl v0.16b, {v1.16b}, v2.16b", "tbl v0.16b, {v1.16b, v2.16b}, v3.16b", "tbx v0.16b, {v1.16b}, v2.16b", "dup v0.4s, w0", "dup v0.4s, v1.s[2]", "ins v0.s[1], w0", "ins v0.s[1], v1.s[2]", "umov w0, v1.s[1]", "smov x0, v1.b[3]", "movi v0.4s, #1", "movi v0.2d, #0xff00ff00ff00ff00", "mvni v0.4s, #1", "fmov v0.4s, #1.0",
  "ld1 {v0.4s}, [x4]", "ld1 {v0.4s, v1.4s}, [x4]", "ld1 {v0.s}[1], [x4]", "ld1r {v0.4s}, [x4]", "ld2 {v0.4s, v1.4s}, [x4]", "ld3 {v0.16b, v1.16b, v2.16b}, [x4]", "ld4 {v0.4s, v1.4s, v2.4s, v3.4s}, [x4]", "st1 {v0.4s}, [x4]", "st2 {v0.4s, v1.4s}, [x4]", "st4 {v0.4s, v1.4s, v2.4s, v3.4s}, [x4]",
  "ldr q0, [x4]", "str q0, [x4]", "ldp q0, q1, [x4]", "stp q0, q1, [x4]", "ldr d0, [x4]", "ldr s0, [x4]", "ldr b0, [x4]", "mov v0.16b, v1.16b", "addhn v0.4h, v1.4s, v2.4s", "raddhn v0.4h, v1.4s, v2.4s", "sdot v0.4s, v1.16b, v2.16b", "udot v0.4s, v1.16b, v2.4b[1]", "smmla v0.4s, v1.16b, v2.16b", "bfdot v0.4s, v1.8h, v2.8h" ]),
 4: ("NEON floating point", [
  "fadd v0.4s, v1.4s, v2.4s", "fadd v0.2d, v1.2d, v2.2d", "fsub v0.4s, v1.4s, v2.4s", "fmul v0.4s, v1.4s, v2.4s", "fmul v0.4s, v1.4s, v2.s[1]", "fdiv v0.2d, v1.2d, v2.2d", "fmla v0.4s, v1.4s, v2.4s", "fmls v0.2d, v1.2d, v2.2d", "fmla v0.4s, v1.4s, v2.s[2]",
  "fsqrt v0.4s, v1.4s", "fabs v0.4s, v1.4s", "fneg v0.2d, v1.2d", "fmax v0.4s, v1.4s, v2.4s", "fmin v0.4s, v1.4s, v2.4s", "fmaxnm v0.4s, v1.4s, v2.4s", "fmaxp v0.4s, v1.4s, v2.4s", "faddp v0.4s, v1.4s, v2.4s", "faddp s0, v1.2s", "fmaxv s0, v1.4s", "fmaxnmv s0, v1.4s",
  "fcmeq v0.4s, v1.4s, v2.4s", "fcmgt v0.4s, v1.4s, #0.0", "facgt v0.4s, v1.4s, v2.4s", "fcvtzs v0.4s, v1.4s", "fcvtzu v0.2d, v1.2d", "fcvtzs v0.4s, v1.4s, #4", "scvtf v0.4s, v1.4s", "ucvtf v0.2d, v1.2d", "fcvtn v0.4h, v1.4s", "fcvtl v0.4s, v1.4h", "fcvtn v0.2s, v1.2d", "fcvtl v0.2d, v1.2s", "fcvtxn v0.2s, v1.2d",
  "frintn v0.4s, v1.4s", "frintz v0.2d, v1.2d", "frecpe v0.4s, v1.4s", "frecps v0.4s, v1.4s, v2.4s", "frsqrte v0.4s, v1.4s", "frsqrts v0.4s, v1.4s, v2.4s", "urecpe v0.4s, v1.4s", "fabd v0.4s, v1.4s, v2.4s", "fmulx v0.4s, v1.4s, v2.4s", "fcadd v0.4s, v1.4s, v2.4s, #90", "fcmla v0.4s, v1.4s, v2.4s, #90",
  "fadd v0.8h, v1.8h, v2.8h", "fmla v0.8h, v1.8h, v2.8h", "fmlal v0.4s, v1.4h, v2.4h", "bfmmla v0.4s, v1.8h, v2.8h", "bfcvtn v0.4h, v1.4s", "fmov d0, v1.d[1]", "fcsel s0, s1, s2, eq" ]),
 5: ("atomics (LSE), CRC, crypto, v8.x extras", [
  "ldadd x0, x1, [x4]", "ldadda x0, x1, [x4]", "ldaddal x0, x1, [x4]", "ldaddb w0, w1, [x4]", "stadd x0, [x4]", "ldclr x0, x1, [x4]", "ldset x0, x1, [x4]", "ldeor x0, x1, [x4]", "ldsmax x0, x1, [x4]", "ldumin x0, x1, [x4]", "swp x0, x1, [x4]", "swpal x0, x1, [x4]",
  "cas x0, x1, [x4]", "casal x0, x1, [x4]", "casp x0, x1, x2, x3, [x4]", "casb w0, w1, [x4]", "caslh w0, w1, [x4]", "ldaprb w0, [x4]", "ldapr x0, [x4]", "ldapur x0, [x4]", "stlur x0, [x4]", "ldlar x0, [x4]", "stllr x0, [x4]",
  "crc32b w0, w1, w2", "crc32w w0, w1, w2", "crc32x w0, w1, x2", "crc32cb w0, w1, w2", "crc32cx w0, w1, x2",
  "aese v0.16b, v1.16b", "aesd v0.16b, v1.16b", "aesmc v0.16b, v1.16b", "aesimc v0.16b, v1.16b", "sha1c q0, s1, v2.4s", "sha1h s0, s1", "sha1su0 v0.4s, v1.4s, v2.4s", "sha1su1 v0.4s, v1.4s", "sha256h q0, q1, v2.4s", "sha256h2 q0, q1, v2.4s", "sha256su0 v0.4s, v1.4s", "sha256su1 v0.4s, v1.4s, v2.4s",
  "sha512h q0, q1, v2.2d", "sha512su0 v0.2d, v1.2d", "sha3 eor3 v0.16b, v1.16b, v2.16b, v3.16b".replace("sha3 ", ""), "rax1 v0.2d, v1.2d, v2.2d", "xar v0.2d, v1.2d, v2.2d, #5", "bcax v0.16b, v1.16b, v2.16b, v3.16b", "sm3ss1 v0.4s, v1.4s, v2.4s, v3.4s", "sm4e v0.4s, v1.4s", "sm4ekey v0.4s, v1.4s, v2.4s",
  "sqrdmlah v0.4s, v1.4s, v2.4s", "sqrdmlsh v0.4s, v1.4s, v2.4s", "pacia x0, x1", "autia x0, x1", "paciasp", "autiasp", "xpaci x0", "pacga x0, x1, x2", "bti c", "irg x0, x1", "addg x0, x1, #16, #1", "ldg x0, [x4]", "stg x0, [x4]", "gmi x0, x1, x2",
  "rmif x0, #1, #3", "setf8 w0", "cfinv", "axflag", "xaflag", "mrs x0, rndr", "sb", "ssbs", "dit", "csdb", "esb", "psb csync", "wfet x0", "tcommit" ]),
}
def run(ins):
    d = tempfile.mkdtemp(prefix="pa64.", dir=os.path.join(here, "..", "..", "scratch") if os.path.isdir(os.path.join(here, "..", "..", "scratch")) else None)
    s, o = os.path.join(d, "p.s"), os.path.join(d, "p")
    open(s, "w").write(PRE + " " + ins.replace("; ", "\n ") + "\n" + POST)
    r = subprocess.run(["clang", "--target=aarch64-linux-gnu", "-march=armv9.4-a+crypto+sha3+sm4+fp16+bf16+i8mm+fp16fml+rcpc+rng+memtag+ssbs+sb+predres+flagm+jscvt+fcma+dotprod+lse+rdm+pauth", "-nostdlib", "-static", "-fuse-ld=lld", s, "-o", o], capture_output=True, text=True, env=env)
    if r.returncode != 0:
        return "ASM-ERR " + r.stderr.strip().split("\n")[0][:60]
    r = subprocess.run([S, "run", o], capture_output=True, text=True, timeout=60)
    t = (r.stdout + r.stderr).strip().replace("\n", " ")
    if r.returncode == 0: return "ok"
    if "unknown" in t or "undefined" in t or "not implemented" in t.lower(): return "UNIMPL " + t[:70]
    return "FAULT " + t[:70]
tot = 0; good = 0; asm = 0
for g, (name, items) in G.items():
    if only is not None and g != only: continue
    ok = 0; bad = []; n = 0
    for ins in items:
        res = run(ins)
        if res.startswith("ASM-ERR"): asm += 1; bad.append("- `%s`: %s (the assembler does not know it: not counted)" % (ins, res)); continue
        n += 1
        if res == "ok": ok += 1
        else: bad.append("- `%s`: %s" % (ins, res))
    print("group %d: %s\n%d of %d run (ok); the rest:" % (g, name, ok, n)); print("\n".join(bad)); tot += n; good += ok
print("total %d of %d" % (good, tot))
