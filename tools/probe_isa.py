#!/usr/bin/env python3
"""tools/probe_isa.py [SIMUCLI] [--group N]: which x86-64 instructions does simucli run? For each probe a tiny freestanding program is built with clang (the instruction, with the
registers zero or small and a scratch area at rsi / rdi), run with simucli, and the result is one of: ok (it ran to the end), UNIMPL (simucli says that the instruction is unknown), FAULT (any other stop).
It checks that the instruction is KNOWN and runs; the VALUES are checked by the tests of each group (expected values from the manuals), not here. Output: a table per group (markdown)."""
import os, subprocess, sys, tempfile
here = os.path.dirname(os.path.abspath(__file__))
S = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 and not sys.argv[1].startswith("--") else os.path.join(here, "..", "_out", "simucli"))
only = None
if "--group" in sys.argv: only = int(sys.argv[sys.argv.index("--group") + 1])
env = dict(os.environ, LD_LIBRARY_PATH="/data/data/com.termux/files/usr/lib")
PRE = """.intel_syntax noprefix
.globl _start
_start:
 mov eax, 1
 mov ebx, 3
 mov ecx, 2
 xor edx, edx
 lea rsi, [rsp-512]
 and rsi, -64
 lea rdi, [rsp-256]
 and rdi, -64
 lea rbp, [rsp-64]
 movups xmm0, [rsi]
 movups xmm1, [rsi]
 movups xmm2, [rsi]
"""
POST = """
 mov eax, 60
 xor edi, edi
 syscall
"""
G = {
 1: ("integer and flags (ADX, BMI1/2, LZCNT, POPCNT, MOVBE, CMPXCHG16B, XADD, bit ops)", [
  "adcx rax, rbx", "adox rax, rbx", "andn rax, rbx, rcx", "bextr rax, rbx, rcx", "blsi rax, rbx", "blsmsk rax, rbx", "blsr rax, rbx", "bzhi rax, rbx, rcx",
  "lzcnt rax, rbx", "tzcnt rax, rbx", "popcnt rax, rbx", "mulx rax, rbx, rcx", "pdep rax, rbx, rcx", "pext rax, rbx, rcx", "rorx rax, rbx, 3", "sarx rax, rbx, rcx",
  "shlx rax, rbx, rcx", "shrx rax, rbx, rcx", "movbe rax, [rsi]", "movbe [rsi], rax", "cmpxchg16b [rsi]", "xadd [rsi], eax", "xadd eax, ebx", "cmpxchg [rsi], ebx",
  "bt rax, rbx", "bts rax, rbx", "btr rax, rbx", "btc rax, rbx", "bt [rsi], rbx", "bsf rax, rbx", "bsr rax, rbx", "bswap rax", "xchg rax, rbx", "xchg [rsi], eax",
  "cqo", "cdqe", "cwde", "movsx rax, bl", "movzx eax, bx", "movsxd rax, ebx", "imul rax, rbx, 7", "imul rax, rbx", "mul rbx", "div rbx", "idiv rbx", "neg rax", "not rax",
  "rol rax, cl", "ror rax, 3", "rcl rax, 1", "rcr rax, cl", "shld rax, rbx, 4", "shrd rax, rbx, cl", "cmovne rax, rbx", "setne al", "lahf", "sahf", "pushfq; popfq",
  "cld; std; cld", "cmc", "clc; stc", "lea rax, [rbx+rcx*4+8]", "sbb rax, rbx", "adc rax, rbx", "test rax, rbx", "nop; nop dword ptr [rax]", "leave", "bswap eax",
  "cmpxchg8b [rsi]", "xlatb", "popcnt eax, ebx", "tzcnt eax, ebx", "andn eax, ebx, ecx", "movnti [rsi], eax", "rdtsc", "rdtscp", "cpuid", "pause", "mfence", "lfence", "sfence",
  "prefetcht0 [rsi]", "prefetchw [rsi]", "clflush [rsi]", "rdrand eax", "rdseed eax", "crc32 eax, bl", "crc32 rax, rbx", "lock add [rsi], eax", "lock cmpxchg [rsi], ebx",
  "cpuid; xgetbv", "rdfsbase rax", "wrfsbase rax", "rdpid rax", "rdpkru", "clac", "invpcid rax, [rsi]", "sysenter"]),
 2: ("string operations with REP", [
  "mov ecx, 4; rep movsb", "mov ecx, 4; rep movsq", "mov ecx, 4; rep stosb", "mov ecx, 4; rep stosq", "mov ecx, 4; repe cmpsb", "mov ecx, 4; repne scasb",
  "mov ecx, 4; rep lodsb", "movsb", "movsw", "movsd", "stosd", "lodsq", "scasw", "cmpsq", "mov ecx, 4; rep movsd", "std; mov ecx, 4; rep movsb; cld", "mov ecx, 4; rep outsb"]),
 3: ("x87", [
  "fld1", "fldz", "fldpi", "fldl2e", "fld1; fld1; faddp", "fld1; fld1; fmulp", "fld1; fld1; fsubp", "fld1; fld1; fdivp", "fld1; fchs", "fld1; fabs", "fld1; fsqrt",
  "fld1; fsin", "fld1; fcos", "fld1; fptan", "fld1; fld1; fpatan", "fld1; fld1; fyl2x", "fld1; f2xm1", "fld1; frndint", "fld1; fld1; fscale", "fld1; fld1; fprem", "fld1; fld1; fxch",
  "fld1; fld1; fcomip st, st(1); fstp st(0)", "fld1; fld1; fucomip st, st(1); fstp st(0)", "fild dword ptr [rsi]", "fld1; fistp dword ptr [rsi]", "fld1; fstp qword ptr [rsi]",
  "fld1; fstp dword ptr [rsi]", "fld1; fstp tbyte ptr [rsi]", "fnstcw [rsi]; fldcw [rsi]", "fnstsw ax", "fninit", "fwait", "fnstenv [rsi]", "fnsave [rsi]; frstor [rsi]",
  "fld1; fld1; fadd st, st(1); fstp st(0); fstp st(0)", "fld1; fcmovne st, st(0); fstp st(0)", "fld1; fisttp dword ptr [rsi]", "fxsave [rsi]; fxrstor [rsi]", "emms"]),
 4: ("SSE, SSE2, SSE3, SSSE3, SSE4.1, SSE4.2", [
  "movaps xmm0, xmm1", "addps xmm0, xmm1", "mulss xmm0, xmm1", "divsd xmm0, xmm1", "sqrtpd xmm0, xmm1", "cvtsi2sd xmm0, eax", "cvttsd2si eax, xmm0", "cvtps2pd xmm0, xmm1", "cvtdq2ps xmm0, xmm1",
  "pshufd xmm0, xmm1, 27", "shufps xmm0, xmm1, 27", "unpcklps xmm0, xmm1", "punpcklbw xmm0, xmm1", "pshufb xmm0, xmm1", "palignr xmm0, xmm1, 3", "pcmpeqb xmm0, xmm1", "pcmpgtd xmm0, xmm1",
  "pmovmskb eax, xmm0", "movmskps eax, xmm0", "psadbw xmm0, xmm1", "pmaddwd xmm0, xmm1", "pminsd xmm0, xmm1", "pmaxub xmm0, xmm1", "pmulld xmm0, xmm1", "pmuludq xmm0, xmm1", "pmulhw xmm0, xmm1",
  "pblendw xmm0, xmm1, 5", "blendvps xmm0, xmm1, xmm0", "pblendvb xmm0, xmm1, xmm0", "roundsd xmm0, xmm1, 1", "roundps xmm0, xmm1, 1", "dpps xmm0, xmm1, 255", "ptest xmm0, xmm1", "pinsrd xmm0, eax, 1",
  "pextrd eax, xmm0, 1", "pinsrb xmm0, eax, 3", "pextrw eax, xmm0, 2", "movddup xmm0, xmm1", "haddps xmm0, xmm1", "hsubpd xmm0, xmm1", "lddqu xmm0, [rsi]", "pabsd xmm0, xmm1", "psignb xmm0, xmm1",
  "phaddd xmm0, xmm1", "pmaddubsw xmm0, xmm1", "pmulhrsw xmm0, xmm1", "pcmpistri xmm0, xmm1, 12", "pcmpestri xmm0, xmm1, 12", "pcmpistrm xmm0, xmm1, 12", "pcmpgtq xmm0, xmm1", "pmovsxbw xmm0, xmm1",
  "pmovzxdq xmm0, xmm1", "pminuw xmm0, xmm1", "packusdw xmm0, xmm1", "packsswb xmm0, xmm1", "psllq xmm0, 3", "psrldq xmm0, 4", "pslldq xmm0, 4", "psraw xmm0, 2", "pand xmm0, xmm1", "pxor xmm0, xmm0",
  "movd xmm0, eax", "movq rax, xmm0", "movq xmm0, rax", "movdqa xmm0, [rsi]", "movdqu [rsi], xmm0", "movups [rsi], xmm0", "movhps xmm0, [rsi]", "movlpd [rsi], xmm0", "movntps [rsi], xmm0", "maskmovdqu xmm0, xmm1",
  "comisd xmm0, xmm1", "ucomiss xmm0, xmm1", "cmpltps xmm0, xmm1", "cmpeqsd xmm0, xmm1", "minpd xmm0, xmm1", "maxss xmm0, xmm1", "andnps xmm0, xmm1", "xorpd xmm0, xmm1", "rcpps xmm0, xmm1", "rsqrtss xmm0, xmm1",
  "cvtss2sd xmm0, xmm1", "cvtsd2ss xmm0, xmm1", "cvtpd2dq xmm0, xmm1", "cvttps2dq xmm0, xmm1", "cvtsi2ss xmm0, rax", "cvtss2si rax, xmm0", "movshdup xmm0, xmm1", "movsldup xmm0, xmm1", "addsubps xmm0, xmm1",
  "extractps eax, xmm0, 1", "insertps xmm0, xmm1, 16", "pmovmskb eax, xmm0", "pextrq rax, xmm0, 1", "pinsrq xmm0, rax, 1", "stmxcsr [rsi]", "ldmxcsr [rsi]", "pcmpeqq xmm0, xmm1", "movntdqa xmm0, [rsi]", "mpsadbw xmm0, xmm1, 3",
  "phminposuw xmm0, xmm1", "lfence; sfence", "pmaxsd xmm0, xmm1", "pavgb xmm0, xmm1", "psubusb xmm0, xmm1", "paddsw xmm0, xmm1"]),
 5: ("AVX and AVX2", [
  "vaddps ymm0, ymm1, ymm2", "vmulpd ymm0, ymm1, ymm2", "vsubps xmm0, xmm1, xmm2", "vmovups ymm0, [rsi]", "vmovdqu [rsi], ymm0", "vmovdqa ymm0, ymm1", "vpaddd ymm0, ymm1, ymm2", "vpxor ymm0, ymm1, ymm2",
  "vpand ymm0, ymm1, ymm2", "vpermq ymm0, ymm1, 27", "vpermd ymm0, ymm1, ymm2", "vperm2f128 ymm0, ymm1, ymm2, 32", "vperm2i128 ymm0, ymm1, ymm2, 32", "vbroadcastss ymm0, [rsi]", "vbroadcastsd ymm0, xmm1",
  "vpbroadcastd ymm0, xmm1", "vpbroadcastb xmm0, xmm1", "vzeroupper", "vzeroall", "vpshufb ymm0, ymm1, ymm2", "vpshufd ymm0, ymm1, 27", "vinsertf128 ymm0, ymm1, xmm2, 1", "vextractf128 xmm0, ymm1, 1",
  "vinserti128 ymm0, ymm1, xmm2, 1", "vextracti128 xmm0, ymm1, 1", "vpblendvb ymm0, ymm1, ymm2, ymm3", "vblendps ymm0, ymm1, ymm2, 5", "vpmaskmovd ymm0, ymm1, [rsi]", "vmaskmovps ymm0, ymm1, [rsi]",
  "vpsllvd ymm0, ymm1, ymm2", "vpsrlvq ymm0, ymm1, ymm2", "vpsllw ymm0, ymm1, 3", "vpcmpeqd ymm0, ymm1, ymm2", "vpmovmskb eax, ymm0", "vmovmskps eax, ymm0", "vpmulld ymm0, ymm1, ymm2", "vpmaddwd ymm0, ymm1, ymm2",
  "vpunpcklbw ymm0, ymm1, ymm2", "vpacksswb ymm0, ymm1, ymm2", "vpalignr ymm0, ymm1, ymm2, 4", "vpminud ymm0, ymm1, ymm2", "vpabsd ymm0, ymm1", "vphaddd ymm0, ymm1, ymm2", "vcvtdq2ps ymm0, ymm1",
  "vcvtps2pd ymm0, xmm1", "vcvttps2dq ymm0, ymm1", "vsqrtps ymm0, ymm1", "vdivpd ymm0, ymm1, ymm2", "vmaxps ymm0, ymm1, ymm2", "vcmpltps ymm0, ymm1, ymm2", "vandps ymm0, ymm1, ymm2", "vxorps ymm0, ymm1, ymm2",
  "vroundps ymm0, ymm1, 1", "vdpps ymm0, ymm1, ymm2, 255", "vtestps ymm0, ymm1", "vptest ymm0, ymm1", "vpermilps ymm0, ymm1, 27", "vpermpd ymm0, ymm1, 27", "vunpcklps ymm0, ymm1, ymm2", "vshufps ymm0, ymm1, ymm2, 27",
  "vmovd xmm0, eax", "vmovq rax, xmm0", "vmovss xmm0, [rsi]", "vmovsd [rsi], xmm0", "vaddsd xmm0, xmm1, xmm2", "vucomisd xmm0, xmm1", "vcvtsi2sd xmm0, xmm1, rax", "vcvttsd2si rax, xmm0",
  "vpgatherdd ymm0, [rsi+ymm1*4], ymm2", "vgatherdps ymm0, [rsi+ymm1*4], ymm2", "vpgatherqq ymm0, [rsi+ymm1*8], ymm2", "vpmovzxbd ymm0, xmm1", "vpmovsxwd ymm0, xmm1", "vpslldq ymm0, ymm1, 4", "vpsrldq ymm0, ymm1, 4",
  "vlddqu ymm0, [rsi]", "vmovntdq [rsi], ymm0", "vcvtph2ps ymm0, xmm1", "vcvtps2ph xmm0, ymm1, 0", "vmovmskpd eax, ymm0", "vpsadbw ymm0, ymm1, ymm2", "vpavgb ymm0, ymm1, ymm2", "vpcmpgtq ymm0, ymm1, ymm2"]),
 6: ("FMA3", [
  "vfmadd132ps ymm0, ymm1, ymm2", "vfmadd213pd ymm0, ymm1, ymm2", "vfmadd231ss xmm0, xmm1, xmm2", "vfmadd231sd xmm0, xmm1, xmm2", "vfmsub132ps ymm0, ymm1, ymm2", "vfnmadd213pd ymm0, ymm1, ymm2",
  "vfnmsub231ps ymm0, ymm1, ymm2", "vfmaddsub132ps ymm0, ymm1, ymm2", "vfmsubadd213pd ymm0, ymm1, ymm2", "vfmadd231ps ymm0, ymm1, [rsi]"]),
 7: ("AES-NI, PCLMULQDQ, SHA, CRC32", [
  "aesenc xmm0, xmm1", "aesenclast xmm0, xmm1", "aesdec xmm0, xmm1", "aesdeclast xmm0, xmm1", "aesimc xmm0, xmm1", "aeskeygenassist xmm0, xmm1, 1", "pclmulqdq xmm0, xmm1, 0", "pclmulqdq xmm0, xmm1, 17",
  "sha1rnds4 xmm0, xmm1, 1", "sha1nexte xmm0, xmm1", "sha1msg1 xmm0, xmm1", "sha1msg2 xmm0, xmm1", "sha256rnds2 xmm0, xmm1", "sha256msg1 xmm0, xmm1", "sha256msg2 xmm0, xmm1",
  "crc32 eax, bl", "crc32 eax, bx", "crc32 eax, ebx", "crc32 rax, rbx", "vaesenc ymm0, ymm1, ymm2", "vpclmulqdq ymm0, ymm1, ymm2, 0"]),
 9: ("AVX-512 (last: only if a program needs it)", [
  "vaddps zmm0, zmm1, zmm2", "vmovdqu64 zmm0, [rsi]", "vpxord zmm0, zmm1, zmm2", "vpermd zmm0, zmm1, zmm2", "kmovw k1, eax", "vpcmpeqd k1, zmm0, zmm1", "vfmadd231ps zmm0, zmm1, zmm2",
  "vpbroadcastd zmm0, eax", "vcompressps zmm0 {k1}, zmm1", "vpopcntd zmm0, zmm1"]),
}
def build(insn):
    d = tempfile.mkdtemp(prefix="probe", dir=os.environ.get("TMPDIR", "/tmp"))
    src, exe = os.path.join(d, "p.S"), os.path.join(d, "p")
    open(src, "w").write(PRE + " " + insn.replace(";", "\n ") + "\n" + POST)
    r = subprocess.run(["clang", "--target=x86_64-linux-gnu", "-nostdlib", "-static", "-fuse-ld=lld", "-mavx512f", "-mavx512vl", "-mavx512bw", "-mavx512dq", "-msha", "-mvaes", "-mvpclmulqdq", "-mfsgsbase", "-mrdpid", "-mpku", "-mavx512vpopcntdq", src, "-o", exe], capture_output=True, text=True, env=env)
    return exe if r.returncode == 0 else None, r.stderr.strip().split("\n")[0][:80]
def probe(insn):
    exe, err = build(insn)
    if exe is None: return "NOASM", err
    try: r = subprocess.run([S, "run", "--limit", "100000", exe], capture_output=True, text=True, timeout=30, stdin=subprocess.DEVNULL)
    except subprocess.TimeoutExpired: return "FAULT", "timeout"
    msg = (r.stderr or "").strip().split("\n")[0][:90]
    if r.returncode == 0 and "unknown" not in msg.lower() and "unimpl" not in msg.lower(): return "ok", ""
    if "unknown" in msg.lower() or "unimpl" in msg.lower() or "not implemented" in msg.lower() or "undefined" in msg.lower(): return "UNIMPL", msg
    return "FAULT", msg
tot = {}
for g, (title, items) in sorted(G.items()):
    if only and g != only: continue
    print("\n### Group %d: %s" % (g, title))
    res = [(i,) + probe(i) for i in items]
    ok = sum(1 for x in res if x[1] == "ok"); tot[g] = (ok, len(res))
    print("%d of %d run (ok); the rest:" % (ok, len(res)))
    for i, st, msg in res:
        if st != "ok": print("- `%s`: %s %s" % (i, st, msg))
print("\nTOTALS: " + ", ".join("group %d: %d/%d" % (g, a, b) for g, (a, b) in sorted(tot.items())))
