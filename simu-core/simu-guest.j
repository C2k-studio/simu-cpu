// simu-guest.j -- THE PLACE WHERE A CPU CORE AND AN OS LAYER MEET (simu-core: it imports nothing of the other parts).
// An OS layer ("personality": the Windows layer siwin-x86 today, a Linux one later) must not know the CPU core, and the core must not know the OS layer
// (owner, 2026-12-21: "separate the cores, do not mix, in layers"; docs/plan-simucli-refactor.md S1). They meet here, and the front end (simucli) joins them:
//   * GuestState: what the core lends to the layer: the memory, the registers and the few cells that the layer reads and writes. They are POINTERS into the core, so the
//     layer reads and writes the real cells and nothing is copied (no call for each access).
//   * Personality: what the layer gives to the core: it says whether a file is for it, loads it, says the address of its page of hooks, and answers a call of a hook.
struct GuestState {
    char^ mem;            // the guest memory: the guest address a is mem[a] (the whole memory, flat)
    i64 size;             // its size in bytes
    i64^ regs;            // 16 registers: rax rcx rdx rbx rsp rbp rsi rdi r8 .. r15
    i64^ rip;             // the instruction pointer
    i64^ fsbase;          // the base of FS (the thread block of Windows)
    i64^ running;         // 1 while the program runs; the layer writes 0 to stop it
    i64^ exit_code;       // the exit code (139 after a fault)
    i64^ brk_start;       // the start and the end of the heap of the program
    i64^ brk_cur;
    i64^ mmap_next;       // the next free address for a map
}

itf Personality {
    // true when the file (its bytes) is a program for this layer
    bool recognises(self, String data);
    // takes the state of the core; called before load
    fnv bind(self, GuestState^ g);
    // the words after the program name (the layer keeps its own copy)
    fnv set_args(self, String[] args);
    // puts the program in the memory and sets the registers; 0 when it cannot (the layer says why)
    i64 load(self, String path, String data);
    // true after a successful load: the program is run by this layer
    bool active(self);
    // the address of the page of hooks: the core calls `call` when the instruction pointer is in 4096 bytes from here
    i64 hook_address(self);
    fnv call(self);
}
