// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
// distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
// machine.j -- the machine profiles of simucli: the files  machine/*.machine  (the format: machine/README.md).
//   machine list              the profiles, their state (works | partial | planned) and what they are
//   machine info NAME         the whole profile
//   machine use NAME          choose it: the settings of simucli (target, ram, board) are made from it; a planned machine says that it is not built
// The folder is found in this order: $SIMUCLI_MACHINES, machine/ next to the program, machine/ one folder above it (a clone of the repository), ./machine, the folder of the settings.

String[] mp_keys;                          // the profile that was read last: "section.key" (no section for the first lines) and the value
String[] mp_vals;

String mtrim(String s) {
    i64 a = 0;
    i64 b = s.len;
    while a < b && (s[a] == ' ' || s[a] == 9 || s[a] == 13) { a += 1; }
    while b > a && (s[b - 1] == ' ' || s[b - 1] == 9 || s[b - 1] == 13) { b -= 1; }
    return s.slice(a, b) + "";
}

String machine_dir() {
    switch Env::get("SIMUCLI_MACHINES") {
        Option::Some(v): { String ev = v + ""; if ev.len > 0 { if Dir::exists(ev) { return ev; } } }
        Option::None: { }
    }
    String self = stg(Sys::arg(0));
    i64 cut = -1;
    for i in 0..self.len { if self[i] == '/' { cut = i; } }
    String base = ".";
    if cut > 0 { base = self.slice(0, cut) + ""; }
    if Dir::exists(base + "/machine") { return base + "/machine"; }
    if Dir::exists(base + "/../machine") { return base + "/../machine"; }
    if Dir::exists("machine") { return "machine"; }
    String c = cfg_dir() + "/machine";
    if Dir::exists(c + "") { return c + ""; }
    return "";
}

bool machine_read(String path) {
    mp_keys = arr(16);
    mp_vals = arr(16);
    Result<String, Error> r = Fs::read_bytes(path + "");
    if !r.is_ok() { return false; }
    String text = r.unwrap();
    String[] lines = text.split("\n");
    String sect = "";
    for i in 0..lines.len {
        String ln = mtrim(lines[i] + "");
        if ln.len == 0 || ln.starts_with("#") { continue; }
        if ln.starts_with("[") { sect = ln.slice(1, ln.len - 1) + ""; continue; }
        i64 eq = ln.find("=");
        if eq < 0 { continue; }
        String k = mtrim(ln.slice(0, eq) + "");
        String v = mtrim(ln.slice(eq + 1, ln.len) + "");
        i64 hs = v.find("#");
        if hs > 0 { v = mtrim(v.slice(0, hs) + ""); }
        String key = k + "";
        if sect.len > 0 { key = sect + "." + k; }
        mp_keys.push(key + "");
        mp_vals.push(v + "");
    }
    return true;
}

String mget(String key) {
    for i in 0..mp_keys.len { if mp_keys[i] == key { return mp_vals[i] + ""; } }
    return "";
}

String[] machine_names(String dir) {
    String[] out = arr(8);
    Result<String[], Error> r = Dir::list(dir + "");
    if r.is_err() { return out; }
    String[] names = r.take();
    for i in 0..names.len {
        String n = names[i] + "";
        if n.ends_with(".machine") { out.push(n.slice(0, n.len - 8) + ""); }
    }
    for i in 1..out.len {                                   // a sorted list (insertion)
        String x = out[i] + "";
        i64 j = i - 1;
        while j >= 0 && out[j] > x { out[j + 1] = out[j] + ""; j -= 1; }
        out[j + 1] = x + "";
    }
    return out;
}

void machine_run(String[] w) {
    String dir = machine_dir();
    String sub = "list";
    if w.len > 1 { sub = w[1] + ""; }
    if dir.len == 0 { jerr << host_prefix() << "there is no folder machine/ (it comes with the repository; SIMUCLI_MACHINES=FOLDER says where it is)\n"; return; }
    if sub == "list" {
        String[] names = machine_names(dir + "");
        String cur = cfg("machine");
        jout << "machines (" << dir << "):\n";
        for i in 0..names.len {
            String n = names[i] + "";
            if machine_read(dir + "/" + n + ".machine") {
                String mark = "  ";
                if n == cur { mark = "* "; }
                jout << "  " << mark << n << "  " << mget("state") << "  " << mget("about") << "\n";
            }
        }
        jout << "choose one: machine use NAME      all of one: machine info NAME\n";
        return;
    }
    if w.len < 3 { jerr << host_prefix() << "machine " << sub << " needs a name (machine list shows them)\n"; return; }
    String name = w[2] + "";
    if !machine_read(dir + "/" + name + ".machine") { jerr << host_prefix() << "there is no machine '" << name << "' (machine list shows them)\n"; return; }
    if sub == "info" {
        String lastsec = "";
        for i in 0..mp_keys.len {
            String k = mp_keys[i] + "";
            i64 dot = k.find(".");
            String sec = "";
            if dot > 0 { sec = k.slice(0, dot) + ""; }
            if sec != lastsec { jout << "[" << sec << "]\n"; lastsec = sec + ""; }
            jout << "  " << k << " = " << mp_vals[i] << "\n";
        }
        return;
    }
    if sub == "use" {
        String st = mget("state");
        if st != "works" && st != "partial" {
            jout << name << ": " << st << " - not built yet: " << mget("about") << "\n";
            return;
        }
        cfg_set("machine", name + "");
        String kind = mget("kind");
        if kind == "arm64" { cfg_set("target", "virt"); }
        if kind == "pc" { cfg_set("board", "pc"); }
        String ram = mget("memory.ram");
        if ram.len > 1 && ram.ends_with("M") {
            bool okm = false;
            i64 mb = number_of(ram.slice(0, ram.len - 1) + "", @okm);
            if okm && mb >= 1 && mb <= 1024 { cfg_set("ram", ram.slice(0, ram.len - 1) + ""); }
        }
        jout << "machine " << name << " chosen: " << mget("about") << "\n";
        if kind == "pc" { jout << "(a PC: load a boot sector or a CD:  simucli pc IMAGE;  the prompt takes the PC in step 1.3 of the plan)\n"; }
        return;
    }
    jerr << host_prefix() << "machine list | info NAME | use NAME\n";
}
