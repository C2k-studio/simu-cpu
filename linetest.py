#!/usr/bin/env python3
# linetest.py PROGRAM PROMPT [ARGS]: types a line in a real terminal, moves the cursor in it, and looks at the screen: no letter may disappear.
import os, pty, re, select, sys, time, fcntl, termios, struct, tempfile
prog, prompt, args = sys.argv[1], sys.argv[2], sys.argv[3:]
home = tempfile.mkdtemp()
pid, fd = pty.fork()
if pid == 0:
    os.environ['HOME'] = home
    os.chdir(home)
    os.execv(prog, [prog] + args)
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack('HHHH', 30, 60, 0, 0))
rows, y, x = [''], 0, 0
def feed(t):                                  # the few controls a line editor uses
    global y, x
    for m in re.finditer(r'\x1b\[([0-9;?]*)([A-Za-z])|\x1b.|\r|\n|[^\x1b\r\n]', t):
        s = m.group(0)
        if s == '\r': x = 0
        elif s == '\n':
            y += 1
            if y == len(rows): rows.append('')
        elif m.group(2):
            n = int(m.group(1)) if m.group(1).isdigit() else 0
            k = m.group(2)
            if k == 'K': rows[y] = rows[y][:x]
            elif k == 'J': rows[y] = rows[y][:x]; del rows[y + 1:]
            elif k == 'C': x += n or 1
            elif k == 'A': y = max(0, y - (n or 1))
        elif s[0] != '\x1b':
            line = rows[y].ljust(x)
            rows[y] = line[:x] + s + line[x + 1:]; x += 1
def pump(wait=0.6):
    end = time.time() + wait; got = b''
    while time.time() < end:
        r, _, _ = select.select([fd], [], [], 0.05)
        if r:
            try: got += os.read(fd, 4096)
            except OSError: break
    feed(got.decode('utf-8', 'replace'))
def line(): return [r for r in rows if r.startswith(prompt)][-1].rstrip()
def check(what, want):
    if line() != want:
        print('line editor: %s: the screen shows %r, wanted %r' % (what, line(), want)); os.kill(pid, 9); sys.exit(1)
def send(b): os.write(fd, b); pump()
pump(1.5)
send(b'abcdef');                 check('typing', prompt + ' abcdef')
if x != len(prompt) + 1 + 6: print('FAIL cursor after typing: column %d, wanted %d' % (x, len(prompt) + 7)); sys.exit(1)
send(b'\x1b[D\x1b[D\x1b[D');     check('three times left', prompt + ' abcdef')
send(b'\x1b[H');                 check('Home', prompt + ' abcdef')
send(b'X');                      check('typing at the start', prompt + ' Xabcdef')
send(b'\x1b[C');                 check('right', prompt + ' Xabcdef')
send(b'\x1b[3~');                check('Delete in the middle', prompt + ' Xacdef')
send(b'\r')
if prompt + ' Xacdef' not in [r.rstrip() for r in rows]:
    print('line editor: Enter in the middle: the typed line is not on the screen: %r' % rows[-4:]); os.kill(pid, 9); sys.exit(1)
os.kill(pid, 9); print('line editor: ok')
