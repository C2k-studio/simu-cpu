import pty, os, select, subprocess, shutil
S="/home/khubun/w/sc_b13"
shutil.rmtree("/tmp/b13h",ignore_errors=True); os.makedirs("/tmp/b13h")
env=dict(os.environ, HOME="/tmp/b13h", SIMUCLI_NOSETUP="1")
r=subprocess.run([S,"-c","/set"],capture_output=True,text=True,env=env); print("no tty /set:",r.returncode,r.stderr.strip()[:140])
r=subprocess.run([S,"-c","/video fps 90"],capture_output=True,text=True,env=env); print("/video fps 90:",r.returncode,r.stdout.strip())
pid,fd=pty.fork()
if pid==0:
    os.environ.update(env); os.execv(S,["simucli"])
def rd(t=0.5):
    o=b""
    while select.select([fd],[],[],t)[0]:
        try: d=os.read(fd,8192)
        except OSError: break
        if not d: break
        o+=d
    return o.decode(errors="replace")
rd(); os.write(fd,b"/set\r"); t=rd()
# steps: cpu -> x86-64 (down 2: auto,arm64,x86-64)
down=b"\x1b[B"
os.write(fd,down+down+b"\r"); t+=rd()          # cpu x86-64
os.write(fd,down+down+b"\r"); t+=rd()          # model: generic,intel,amd -> amd
os.write(fd,b"\r"); t+=rd()                    # os: windows (first)
os.write(fd,b"\r"); t+=rd()                    # board: pc only
os.write(fd,b"\r"); t+=rd()                    # ram: 64 (current) keep
os.write(fd,b"\r"); t+=rd()                    # disk none
os.write(fd,b"\r"); t+=rd()                    # boot auto
os.write(fd,down+b"\r"); t+=rd()               # graphics window
os.write(fd,b"\r"); t+=rd()                    # audio none
os.write(fd,down+b"\r"); t+=rd(1)              # net user
print(t[-700:].replace("\x1b[K","").replace("\r",""))
os.write(fd,b"/video\r"); t2=rd(); os.write(fd,b"\r"); t2+=rd(); os.write(fd,b"\x1b[B\r"); t2+=rd()
os.write(fd,b"/distro\r"); t2+=rd(); os.write(fd,b"\x1b[B\r"); t2+=rd()
print("----"); print(t2[-500:].replace("\x1b[K","").replace("\r",""))
print(open("/tmp/b13h/.config/simucli/config").read())
