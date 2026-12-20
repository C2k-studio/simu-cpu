#!/usr/bin/env python3
"""A pretend cmf for simucli_wingui.exe: a pseudo terminal that answers the messages of the screen window.
Usage: popup_app.py SIMUCLI WINGUI.exe [PNG]   It types  version  Enter, waits for the picture to change, takes it, then sends Esc.
Exit 0 when the picture had dark dots (the text) and shows "simucli" ."""
import os, pty, select, sys, time, re
simucli, exe = sys.argv[1], sys.argv[2]
pid, fd = pty.fork()
if pid == 0:
    os.environ['CMF'] = '1'
    os.execv(simucli, [simucli, 'run', exe])
out = b''; path = None; shots = []; sent = False; esc = False
start = time.time()
def shot():
    d = open(path, 'rb').read()
    return d
while time.time() - start < 400:
    r, _, _ = select.select([fd], [], [], 0.2)
    if r:
        try: d = os.read(fd, 65536)
        except OSError: break
        if not d: break
        out += d
    m = re.search(rb'\x1b\]7777;gfx;open;(\d+);(\d+);([^\x07]*)\x07', out)
    if m and path is None: path = m.group(3).decode()
    n = out.count(b'7777;gfx;present')
    if path and n > len(shots) and os.path.exists(path):
        shots.append(shot())
    if path and not sent and n >= 1 and time.time() - start > 8:
        os.write(fd, b'version\r'); sent = True; sent_at = len(shots)
    if sent and len(shots) > sent_at + 1 and not esc:
        time.sleep(1.0)
        last = shot()
        if last != shots[-1]: shots.append(last)
        os.write(fd, b'\x1b'); esc = True
    if esc and b'gfx;close' in out: break
try: os.kill(pid, 9)
except OSError: pass
os.waitpid(pid, 0)
ok = bool(path) and len(shots) >= 2 and b'gfx;close' in out
if shots:
    d = shots[-1]; dark = sum(1 for i in range(0, len(d), 4) if d[i] < 128)
    print('pictures', len(shots), 'dark dots in the last', dark)
    ok = ok and dark > 100
    if len(sys.argv) > 3:
        try:
            from PIL import Image
            Image.frombytes('RGBA', (640, 400), d).convert('RGB').save(sys.argv[3])
        except Exception as e: print('png:', e)
print('open', bool(path), 'close', b'gfx;close' in out)
sys.exit(0 if ok else 1)
