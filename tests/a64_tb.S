// tbz / tbnz on bit 0: x8 = 0 (tbnz not taken: x0 = 11), x8 = 1 (tbnz taken: no +20), x8 = 2 (tbz taken: no +40). Exit code 11 is expected (it was 60 when the branches were inverted).
.globl _start
_start:
 mov x8, #0
 mov x0, #0
 tbnz w8, #0, 1f
 mov x0, #11
1: mov x8, #1
 tbnz w8, #0, 2f
 add x0, x0, #20
2: mov x8, #2
 tbz w8, #0, 3f
 add x0, x0, #40
3: mov x8, #93
 svc #0
