#!/usr/bin/env python3
"""tools/check_layers.py: the layers of simu-cpu must not be mixed (owner 2026-12-21: "separate the cores, do not mix, in layers").
It reads the  #import "name"  lines of every .j / .jex file, finds the folder of each module, and checks the allowed directions:
  simu-core     imports nothing of the others (the interfaces: Host, Cpu, Bus, Device, Firmware, Personality)
  simu-arm64, simu-arm32, simu-x86   (the CPU cores): only simu-core. NEVER another core, never a device, a firmware or an OS layer
  simu-dev (devices), simu-fw (firmware)                       : only simu-core
  siwin-x86, simu-linux (the OS layers, "personalities")        : only simu-core
  simucli, simugui (the front ends)                            : the engine parts (all of the above) and machine/; NEVER each other
  The engine never imports a front end.
python3 tools/check_layers.py            list the violations and the summary (exit 1 when there is one that is not in tools/layers-baseline.txt)
python3 tools/check_layers.py --baseline write tools/layers-baseline.txt (the violations of today: the debt)
"""
import os, re, sys
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PARTS = ["simu-core", "simu-arm64", "simu-arm32", "simu-x86", "simu-dev", "simu-fw", "siwin-x86", "simu-linux", "simucli", "simugui"]
CORES = {"simu-arm64", "simu-arm32", "simu-x86"}
ALLOW = {"simu-core": set(), "simu-dev": {"simu-core"}, "simu-fw": {"simu-core"}, "siwin-x86": {"simu-core"}, "simu-linux": {"simu-core"}}
for c in CORES: ALLOW[c] = {"simu-core"}
ENGINE = {"simu-core", "simu-arm64", "simu-arm32", "simu-x86", "simu-dev", "simu-fw", "siwin-x86", "simu-linux"}
ALLOW["simucli"] = ENGINE; ALLOW["simugui"] = ENGINE
where = {}                                       # module name -> the part that has the file
files = []
for part in PARTS:
    d = os.path.join(root, part)
    if not os.path.isdir(d): continue
    for f in sorted(os.listdir(d)):
        if f.endswith((".j", ".jex")):
            where[f.rsplit(".", 1)[0]] = part; files.append((part, os.path.join(d, f)))
bad = []
for part, path in files:
    for n, ln in enumerate(open(path, errors="replace").read().split("\n"), 1):
        m = re.match(r'^\s*#import\s+"([^"]+)"', ln)
        if not m: continue
        mod = m.group(1).split(".")[-1]
        target = where.get(mod)
        if target and target != part and target not in ALLOW.get(part, set()):
            bad.append("%s:%d: %s imports '%s' of %s (not allowed: %s may use %s)" % (os.path.relpath(path, root), n, part, mod, target, part, ", ".join(sorted(ALLOW.get(part, set()))) or "nothing"))
# the second check: a part must not CALL the names of another part (the names carry the prefix of their part): the coupling without an import
PREFIX = {"sm_": "simu-arm64", "x86_": "simu-x86", "pc_": "simu-x86", "win_": "siwin-x86", "gp_": "siwin-x86", "host_": "simu-core"}
for part, path in files:
    if part in ("simucli", "simugui"): continue                  # a front end may call the engine (the command layer will limit it: step R1)
    src = open(path, errors="replace").read()
    code = "\n".join(l.split("//")[0] for l in src.split("\n"))
    for pre, owner in PREFIX.items():
        if owner == part or owner == "simu-core": continue
        n = len(re.findall(r"(?<![A-Za-z0-9_])" + pre + r"[A-Za-z0-9_]+", code))
        if n: bad.append("%s: %s uses %d names of %s (the prefix %s)" % (os.path.relpath(path, root), part, n, owner, pre))
base_path = os.path.join(root, "tools", "layers-baseline.txt")
if "--baseline" in sys.argv:
    open(base_path, "w").write("\n".join(sorted(re.sub(r":\d+:", ":", b) for b in bad)) + "\n"); print("baseline written: %d" % len(bad)); sys.exit(0)
base = set(open(base_path).read().split("\n")) if os.path.exists(base_path) else set()
new = [b for b in bad if re.sub(r":\d+:", ":", b) not in base]
for b in bad: print(("NEW  " if b in new else "debt ") + b)
print("check_layers: %d imports between parts are not allowed (%d are new)" % (len(bad), len(new)))
sys.exit(1 if new else 0)
