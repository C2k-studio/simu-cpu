// program.j -- THE STANDARD COMMAND LAYER, step R1 of docs/plan-simucli-refactor.md (owner, 2026-12-21: "the functions like /load must be standard").
// One table of functions for a loaded program of any kind: the prompt and the command line call ONLY this table, never a function of one CPU. A kind is one struct
// that implements `Program` (a CPU core fills the table by calling its own functions); a new CPU or kind is one more struct. The commands move into the table one at a
// time (done: /regs, /mem); each one answers in the same words and layout for every kind, and a kind that cannot do it says so in the same words.
itf Program {
    // the registers (the names and the layout of the CPU)
    fnv regs(self);
    // n bytes of the memory from the address a, as hex and text
    fnv mem(self, i64 a, i64 n);
}

// ARM64 (the engine simu-arm64): the bodies are the ones that were in show_regs / show_mem
struct Arm64Program impl Program {
    fnv init(self) { }
    fnv regs(self) { arm64_regs(); }
    fnv mem(self, i64 a, i64 n) { arm64_mem(a, n); }
}

// x86-64 user mode (Linux programs and, through the Windows layer, Windows programs): the functions of s86_px.j
struct X86Program impl Program {
    fnv init(self) { }
    fnv regs(self) { px_regs(); }
    fnv mem(self, i64 a, i64 n) { px_mem(a, n); }
}

Arm64Program prog_arm64;
X86Program prog_x86;

// the table of the kind that is loaded now
Program^ prog_now() {
    if px_on { return @prog_x86; }
    return @prog_arm64;
}
