# SM-6: a key typed at the prompt while a PC boot sector runs reaches the program (INT 16h). The test starts simucli on a pseudo terminal, loads tests/mk_boot7.py's image
# (it waits for a key and prints "key=" and the key), runs it, waits until it is waiting, types "q" and reads the screen: "key=q" must be there and the program must end.
# python3 -I tests/pty_pc_key_test.py [PATH-OF-SIMUCLI] [PATH-OF-THE-IMAGE]      (exit 0: good)
import os, pty, select, subprocess, sys, tempfile, time
here = os.path.dirname(os.path.abspath(__file__))
S = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(here, "..", "_out", "simucli"))
tmp = tempfile.mkdtemp(prefix="pckey")
img = sys.argv[2] if len(sys.argv) > 2 else os.path.join(tmp, "boot7.bin")
if len(sys.argv) <= 2: subprocess.check_call([sys.executable, "-I", os.path.join(here, "mk_boot7.py"), img])
env = dict(os.environ, HOME=tmp, SIMUCLI_NOSETUP="1", TERM="xterm")
pid, fd = pty.fork()
if pid == 0:
    os.execve(S, ["simucli"], env)
def rd(t):
    out = b""
    end = time.time() + t
    while time.time() < end:
        if select.select([fd], [], [], 0.1)[0]:
            try: d = os.read(fd, 8192)
            except OSError: break
            if not d: break
            out += d
    return out.decode(errors="replace")
def until(word, t):                                  # read until the word shows (or t seconds): a loaded phone is slow
    out = ""; end = time.time() + t
    while time.time() < end and word not in out: out += rd(0.3)
    return out
bad = 0
def check(name, ok, got=""):
    global bad
    print(("PASS  " if ok else "FAIL  ") + name + ("" if ok else "   got: " + repr(got[-300:])))
    if not ok: bad += 1
rd(1.0)
os.write(fd, ("/load " + img + "\r").encode()); t = until("PC boot sector", 10)
check("the image is loaded as a PC boot sector", "PC boot sector" in t, t)
os.write(fd, b"/run\r"); t = rd(2.0)
check("the program is waiting: no key= yet", "key=" not in t, t)
os.write(fd, b"q"); t = until("ended", 15)
check("the key typed while it runs reaches the program: key=q", "key=q" in t, t)
check("the program ended", "ended" in t, t)
os.write(fd, b"/quit\r"); rd(0.5)
try: os.close(fd)
except OSError: pass
try: os.waitpid(pid, 0)
except OSError: pass
print("pty_pc_key_test: " + ("all PASS" if bad == 0 else "FAILED %d" % bad))
sys.exit(1 if bad else 0)
