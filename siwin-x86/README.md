# siwin-x86 — the Windows layer on x86-64

`siwin-x86.j` (the PE loader and the functions of `kernel32` and others that a program calls), `siwin-x86-threads.j` (threads, the last error, the virtual window and its mouse and keys),
`win_font.j` (the 8x16 font of the virtual window). It runs a Windows `.exe` on the x86-64 core of `simu-x86` **without Windows**: a program that uses the console, files, threads and a window of pictures.
Not a copy of Windows: the calls that are not written answer with an error and the name of the call. State: 364 programs of the Jex x86 kit give the expected output; **real Windows is not tried** (the kit is made for that).
The Windows convention (Microsoft x64: rcx rdx r8 r9, 32 bytes of shadow space) is kept apart from the Linux one (System V). Window picture: `SIMUCLI_SCREENSHOT=FILE` writes a PPM file.
