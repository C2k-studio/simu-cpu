// SM-2: signals of a Linux x86-64 program: sigaction with a handler, kill of itself, sigprocmask (block, then deliver on unblock), the registers after rt_sigreturn,
// the frame that the handler sees (siginfo, ucontext) and a SIGSEGV handler for a write to address 0 that continues somewhere else by changing the saved rip.
// The expected output is what qemu-x86_64 (the Linux kernel's rules) prints: test_x86.sh compares simucli with it, at five optimisation levels.
#include "rt.h"
struct ksa { u64 handler; u64 flags; u64 restorer; u64 mask; };
#define SA_RESTORER 0x04000000UL
#define SA_SIGINFO 4UL
#define SA_NODEFER 0x40000000UL
__asm__(".text\n.globl rt_restorer\nrt_restorer:\n movq $15, %rax\n syscall\n");
__asm__(".text\n.globl clobber_handler\nclobber_handler:\n movq $0xdead, %rbx\n movq $0xbeef, %r12\n movq $0x77, %rax\n movq $0x88, %rcx\n ret\n");
void rt_restorer(void); void clobber_handler(void);
static long sigact(long sig, void *h, u64 flags, u64 mask) { struct ksa a = {(u64)h, flags | SA_RESTORER | SA_SIGINFO, (u64)rt_restorer, mask}; return sys4(13, sig, (long)&a, 0, 8); }
static long mask_op(long how, u64 set, u64 *old) { return sys4(14, how, (long)&set, (long)old, 8); }
static long self_kill(long sig) { return sys3(62, sys3(39, 0, 0, 0), sig, 0); }
static volatile long hits; static volatile long last_sig; static volatile long last_si; static volatile long ok_ptrs; static volatile long in_handler_blocked;
static void h1(long sig, void *si, void *uc) {
    hits++; last_sig = sig; last_si = *(i32 *)si; ok_ptrs = (si != 0 && uc != 0 && (u64)si > (u64)uc);
    u64 cur = 0; mask_op(0, 0, &cur); in_handler_blocked = (cur >> (sig - 1)) & 1;
}
static void recover(void) { puts_("recovered after the fault\n"); quit(0); }
static volatile long fault_addr; static volatile long fault_sig; static volatile long fault_code;
static void h_segv(long sig, void *si, void *uc) {
    fault_sig = sig; fault_addr = *(long *)((char *)si + 16); fault_code = *(i32 *)((char *)si + 8);
    *(u64 *)((char *)uc + 40 + 16 * 8) = (u64)recover;          // gregs[REG_RIP]
}
int main(void) {
    say("sigaction", sigact(10, h1, 0, 0));
    say("kill", self_kill(10));
    say("hits", hits); say("signo", last_sig); say("si_signo", last_si); say("pointers ok", ok_ptrs); say("blocked inside", in_handler_blocked);
    u64 cur = 99; mask_op(0, 0, &cur); say("mask after the handler", (i64)cur);
    // block, kill, nothing yet; unblock, delivered once
    say("block", mask_op(0, 1UL << 9, 0));
    say("kill blocked", self_kill(10));
    say("hits while blocked", hits);
    u64 old = 0; say("unblock", mask_op(1, 1UL << 9, &old)); say("old mask had the bit", (i64)((old >> 9) & 1));
    say("hits after unblock", hits);
    say("kill again", self_kill(10)); say("hits", hits);
    // a signal that is ignored
    say("ignore", sigact(12, (void *)1, 0, 0)); say("kill ignored", self_kill(12));
    // the old action comes back
    struct ksa old_a = {0, 0, 0, 0}; sys4(13, 10, 0, (long)&old_a, 8);
    say("old handler is ours", old_a.handler == (u64)h1); say("old flags has restorer", (i64)((old_a.flags & SA_RESTORER) != 0));
    // SIGKILL cannot be caught
    say("sigaction SIGKILL", sigact(9, h1, 0, 0));
    // the registers after the handler: the handler clobbers rbx r12 rax rcx; sigreturn must give them back
    sigact(10, clobber_handler, 0, 0);
    long pid = sys3(39, 0, 0, 0), a = 0, b = 0;
    __asm__ volatile("movq $0x1111, %%rbx\n movq $0x2222, %%r12\n movl $62, %%eax\n movl $10, %%esi\n syscall\n movq %%rbx, %0\n movq %%r12, %1" : "=r"(a), "=r"(b) : "D"(pid) : "rax", "rcx", "rsi", "r11", "rbx", "r12", "memory");
    sayx("rbx after", a); sayx("r12 after", b);
    // SIGSEGV for a write to address 0: the handler moves the saved rip to recover()
    say("sigaction SEGV", sigact(11, h_segv, 0, 0));
    *(volatile long *)0 = 5;
    puts_("not reached\n");
    return 1;
}
