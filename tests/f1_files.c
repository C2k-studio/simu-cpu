#include "rt.h"
// files: open, read, lseek, fstat, close and getcwd on a file of the tests folder (the program is started in the folder of jx86)
int main(void) {
    char buf[64]; for (int i = 0; i < 64; i++) buf[i] = 0;
    long fd = sys4(SYS_OPENAT, -100, (long)"tests/rt.h", 0, 0);
    say("opened", fd >= 3);
    long n = sys3(SYS_READ, fd, (long)buf, 16);
    say("read", n); wr(buf, 16); nl();
    long end = sys3(SYS_LSEEK, fd, 0, 2);
    say("size by lseek", end > 100);
    long back = sys3(SYS_LSEEK, fd, 4, 0);
    say("seek back", back);
    n = sys3(SYS_READ, fd, (long)buf, 8);
    say("read again", n); wr(buf, 8); nl();
    char st[160]; for (int i = 0; i < 160; i++) st[i] = 0;
    long r = sys3(SYS_FSTAT, fd, (long)st, 0);
    say("fstat", r);
    long mode, size;
#if defined(__aarch64__)
    mode = *(unsigned int *)(st + 16); size = *(long *)(st + 48);
#else
    mode = *(unsigned int *)(st + 24); size = *(long *)(st + 48);
#endif
    say("regular file", (mode & 0170000) == 0100000);
    say("size matches lseek", size == end);
    say("close", sys3(SYS_CLOSE, fd, 0, 0));
    long bad = sys4(SYS_OPENAT, -100, (long)"tests/no-such-file", 0, 0);
    say("missing file", bad);
    char cwd[256]; for (int i = 0; i < 256; i++) cwd[i] = 0;
    long c = sys3(SYS_GETCWD, (long)cwd, 255, 0);
    say("getcwd works", c > 0 && cwd[0] == '/');
    return 0;
}
