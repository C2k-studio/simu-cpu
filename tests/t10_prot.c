// SM-3: page rights. mprotect and mmap with PROT_NONE / PROT_READ: a write to a read-only page and any access to a PROT_NONE page raise SIGSEGV (si_code SEGV_ACCERR = 2, si_addr = the
// address); a handler that gives the page the rights back lets the instruction run again (the kernel runs the same instruction after the handler returns), and the data of the page is kept.
// The expected output is what qemu-x86_64 prints (test_x86.sh compares simucli with it at five optimisation levels).
#include "rt.h"
struct ksa { u64 handler; u64 flags; u64 restorer; u64 mask; };
#define SA_RESTORER 0x04000000UL
#define SA_SIGINFO 4UL
__asm__(".text\n.globl rt_restorer\nrt_restorer:\n movq $15, %rax\n syscall\n");
void rt_restorer(void);
static long sigact(long sig, void *h) { struct ksa a = {(u64)h, SA_RESTORER | SA_SIGINFO, (u64)rt_restorer, 0}; return sys4(13, sig, (long)&a, 0, 8); }
static long mprot(void *p, long len, long prot) { return sys3(10, (long)p, len, prot); }
static void *map(long len, long prot) { return (void *)sys4(9, 0, len, prot, 0x22); }      // MAP_PRIVATE | MAP_ANONYMOUS, then fd -1 and offset 0 are not read by the simulator: pass them below
static volatile long faults; static volatile long last_code; static volatile u64 last_addr; static volatile long fix_prot = 3; static volatile u64 fix_page;
static void h(long sig, void *si, void *uc) {
    faults++; last_code = *(i32 *)((char *)si + 8); last_addr = *(u64 *)((char *)si + 16);
    mprot((void *)(last_addr & ~4095UL), 4096, fix_prot);
}
int main(void) {
    sigact(11, h);
    long *p = (long *)sys4(9, 0, 8192, 3, 0x22);          // two pages, read and write (fd and offset are ignored for MAP_ANONYMOUS: sys4 passes 4 arguments)
    say("map ok", (long)p != -1 && ((u64)p & 4095) == 0);
    p[0] = 7; p[512] = 8;
    say("write before", p[0]);
    say("mprotect read-only", mprot(p, 4096, 1));
    say("read of a read-only page", p[0]); say("faults", faults);
    p[512] = 9;                                          // the second page is still writable
    say("second page writes", p[512]); say("faults still", faults);
    fix_prot = 3;
    p[0] = 11;                                           // write to the read-only page: SIGSEGV, the handler gives the rights back, the write runs again
    say("write after the handler", p[0]); say("faults", faults); say("si_code", last_code); say("si_addr is the page", (long)(last_addr == (u64)p));
    say("mprotect none", mprot(p, 4096, 0));
    fix_prot = 3;
    say("read of a PROT_NONE page gives the data back", p[0]); say("faults", faults); say("si_code", last_code);
    say("mprotect none again", mprot(p, 4096, 0));
    fix_prot = 1;
    long v = p[5];                                       // a read: the handler makes it read-only, the read runs again
    say("read of the data", v); say("faults", faults);
    fix_prot = 3;
    p[5] = 21; say("write to the read-only page after the handler", p[5]); say("faults", faults);
    say("mprotect rw", mprot(p, 4096, 3)); p[1] = 33; say("rw again", p[1]); say("faults (no new one)", faults);
    // a page that is made with PROT_NONE
    fix_prot = 3;
    long *q = (long *)sys4(9, 0, 4096, 0, 0x22);
    long r = q[0]; say("a new PROT_NONE page reads 0 after the handler", r); say("faults", faults);
    // refusals
    say("mprotect not aligned", mprot((char *)p + 8, 4096, 3));
    // the stack and the code are not marked: this call and its returns work (the test is running)
    say("pages are still plain for the rest", p[512]);
    return 0;
}
