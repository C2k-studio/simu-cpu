# Changelog

## 0.2.3
* **Added:** `--help` ends with examples.
## 0.2.2
* **Fixed:** a kernel built for the RAM of the machine (`#target virt`) lost its own code after its first write far up in the RAM (a heap): "the instruction 0x0000000000000000 is not simulated".
* **Added:** a write just past the RAM says where the RAM ends.

## 0.2.1
* **Fixed:** moving the cursor in the typed line made the letters on its right disappear (also when Enter was pressed there).

## 0.2.0
* **Added:** the engine simu 0.2.0: the vector (NEON) instructions that compilers use, `rev16` / `rev32`, more system calls (files, folders, pipes, sockets), so many more programs run.
* **Added:** `install.sh` and releases in this repository.

## 0.1.2
* **Added:** `boot` (`/boot FILE`, `simu86 boot KERNEL.elf`); engine `Simu::force_board`.
* **Fixed:** a raw kernel (`#!library`) was run as a Linux program ("no memory", "msr daifclr is not simulated"): it now runs on the empty machine.

## 0.1.1
* **Added:** `/dir` (also `/ls`), `/cd` and `/pwd` at the prompt, so that a program can be found without leaving; the drive names of the shell (`~/ :/ f:/ 0:/ r:/`) work in them and in `/load`.

## 0.1.0
* **Added:** the first release: the prompt with `/` commands (load, run, step, regs, mem, break, stats, reset, info, demo, config, set, defaults), the same words as commands, settings; the engine `simu` 0.1.0 (ARM64 Linux programs with floating point, the empty `virt` machine, a report of the instructions in words, a fault told in words).
