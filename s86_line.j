// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
// distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
// line (from ascode): the line typed at the prompt of a session: the arrows move in it, Home, End, Delete, Up and Down bring back earlier lines, Thai and
// other letters of several bytes are one step; Ctrl-C clears the line and a second one right after it leaves.

String[] ln_history;
bool ln_leave;                       // the person wants to leave

void ln_raw(char^ old, bool on) {
    if !on { Sys::call(29, 0, 21506, (i64)old, 0, 0, 0); return; }
    Sys::call(29, 0, 21505, (i64)old, 0, 0, 0);
    char raw[64];
    for i in 0..64 { raw[i] = old[i]; }
    raw[0] = raw[0] & 0xFA;                       // no ICRNL, no IXON
    raw[1] = raw[1] & 0xFA;
    raw[12] = raw[12] & 0xF4;                     // no ISIG, no ICANON, no ECHO
    raw[23] = 1;
    raw[22] = 0;
    Sys::call(29, 0, 21506, (i64)@raw, 0, 0, 0);
}

int ln_width() {
    char w[8];
    for i in 0..8 { w[i] = 0; }
    Sys::call(29, 1, 21523, (i64)@w, 0, 0, 0);
    int c = (w[2] & 255) | ((w[3] & 255) << 8);
    if c < 12 { c = 80; }
    return c;
}

// the code point that starts at the byte `at` (UTF-8), and how many bytes it takes
int ln_code(String s, int at) {
    int c = s[at] & 255;
    if c < 128 { return c; }
    if c >= 240 && at + 3 < s.len { return ((c & 7) << 18) | ((s[at + 1] & 63) << 12) | ((s[at + 2] & 63) << 6) | (s[at + 3] & 63); }
    if c >= 224 && at + 2 < s.len { return ((c & 15) << 12) | ((s[at + 1] & 63) << 6) | (s[at + 2] & 63); }
    if c >= 192 && at + 1 < s.len { return ((c & 31) << 6) | (s[at + 1] & 63); }
    return c;
}

// the columns of a code point: 0 for marks that sit on the letter before (Thai, combining accents, joiners, variation selectors), 2 for wide (CJK, Hangul, emoji), else 1
int ln_width_of(int code) {
    if code < 768 { return 1; }
    if code >= 768 && code <= 879 { return 0; }                                  // combining accents
    if code == 3633 || (code >= 3636 && code <= 3642) || (code >= 3655 && code <= 3662) { return 0; }   // Thai marks
    if code >= 8203 && code <= 8207 { return 0; }                                // zero width space, joiners, direction marks
    if code >= 8400 && code <= 8447 { return 0; }                                // combining marks for symbols
    if code >= 65024 && code <= 65039 { return 0; }                              // variation selectors
    if code >= 4352 && code <= 4447 { return 2; }                                // Hangul Jamo
    if code >= 11904 && code <= 42191 && code != 12351 { return 2; }             // CJK radicals .. Yi
    if code >= 44032 && code <= 55203 { return 2; }                              // Hangul syllables
    if code >= 63744 && code <= 64255 { return 2; }                              // CJK compatibility
    if code >= 65072 && code <= 65135 { return 2; }
    if code >= 65280 && code <= 65376 { return 2; }                              // full width forms
    if code >= 65504 && code <= 65510 { return 2; }
    if code >= 127744 && code <= 128591 { return 2; }                            // emoji and pictographs
    if code >= 129280 && code <= 129535 { return 2; }                            // more emoji
    if code >= 131072 && code <= 262141 { return 2; }                            // CJK extensions
    return 1;
}

// the first byte of the letter (a code point and the marks after it) before / after the byte `at`
int ln_start(String s, int at) { while at > 0 && (s[at] & 192) == 128 { at -= 1; } return at; }
int ln_prev(String s, int at) {
    if at <= 0 { return 0; }
    at = ln_start(s, at - 1);
    while at > 0 && ln_width_of(ln_code(s, at)) == 0 { at = ln_start(s, at - 1); }
    return at;
}
int ln_next(String s, int at) {
    if at >= s.len { return s.len; }
    at += 1;
    while at < s.len && (s[at] & 192) == 128 { at += 1; }
    while at < s.len && ln_width_of(ln_code(s, at)) == 0 {
        at += 1;
        while at < s.len && (s[at] & 192) == 128 { at += 1; }
    }
    return at;
}

// how many columns the letter that starts at `at` takes
int ln_cols(String s, int at) { return ln_width_of(ln_code(s, at)); }

int ln_span(String s, int from, int to) { int n = 0; int i = from; while i < to { n += ln_cols(s, i); i = ln_next(s, i); } return n; }

// the commands of the prompt that begin with `/`: name, what it does ("name+" when it takes a word after it)
String[] ln_cmds() {
    String[] c = arr(32);
    c.push("/dir+|what is in a folder");
    c.push("/cd+|go to a folder");
    c.push("/load+|build or read a program");
    c.push("/boot+|load on the empty machine");
    c.push("/run|run it (to the end or a stop)");
    c.push("/step+|one instruction (or N)");
    c.push("/regs|the registers");
    c.push("/mem+|memory: ADDRESS [bytes]");
    c.push("/break+|stop at ADDRESS (off: none)");
    c.push("/stats|run and say what it did");
    c.push("/reset|start the program again");
    c.push("/demo|try a small empty machine");
    c.push("/info|what is loaded");
    c.push("/pwd|where am I");
    c.push("/config|the settings");
    c.push("/set+|NAME VALUE: change one");
    c.push("/target+|choose the machine");
    c.push("/ram+|memory of the machine");
    c.push("/ext|devices of the machine");
    c.push("/video+|frame rate of the window");
    c.push("/distro+|a system to try: list, add, login");
    c.push("/defaults|forget the settings");
    c.push("/help|what the commands do");
    c.push("/exit|leave");
    return c;
}

// the entries of the list that begin like s (s starts with / and has no space)
String[] ln_match(String s) {
    String[] all = ln_cmds();
    String[] m = arr(24);
    if s.len == 0 || s[0] != '/' { return m; }
    if s.find(" ") >= 0 {
        ln_files(m, s);
        ln_values(m, s, "/target ", "auto=the file tells,virt=empty ARM64 machine,arm64=Linux ARM64 program,x86-64=x86-64 program,arm32=not supported yet");
        ln_values(m, s, "/video ", "fps=frame rate lock");
        ln_values(m, s, "/ram ", "64=MB,128=MB,256=MB,512=MB,1024=MB");
        ln_values(m, s, "/set ", "target=which machine,ram=MB,cpu=CPU of the program,limit=instructions,regs=changed | all,base=hex | dec,color=on | off,report=on | off,compiler=for .jex files");
        return m;
    }
    for i in 0..all.len {
        String e = all[i] + "";
        if e.starts_with(s) { m.push(e); }
    }
    return m;
}

String ln_name_of(String entry) {
    int bar = entry.find("|");
    String nm = entry.slice(0, bar);
    if nm.ends_with("+") { nm = nm.slice(0, nm.len - 1); }
    return nm;
}

// `/load pro` and Tab: the files and folders that begin with what is typed (folders end with /)
void ln_files(String[] m, String s) {
    int sp = s.find(" ");
    String cmd = s.slice(0, sp);
    if cmd != "/load" && cmd != "/boot" && cmd != "/dir" && cmd != "/ls" && cmd != "/cd" { return; }
    String typed = s.slice(sp + 1, s.len);
    if typed.find(" ") >= 0 { return; }                      // the arguments of a program are not completed
    int cut = 0;
    for i in 0..typed.len { if typed[i] == '/' { cut = i + 1; } }
    String folder = typed.slice(0, cut);
    String start = typed.slice(cut, typed.len);
    String where = ".";
    if cut > 0 { where = real_path(folder + ""); }
    Result<String[], Error> r = Dir::list(where + "");
    if r.is_err() { return; }
    String[] names = r.take();
    bool only_folders = cmd == "/cd";
    for pass in 0..2 {                                        // folders first
        for i in 0..names.len {
            String n = names[i] + "";
            if !n.starts_with(start) { continue; }
            if n.starts_with(".") && !start.starts_with(".") { continue; }
            bool is_folder = Dir::exists(where + "/" + n);
            if is_folder != (pass == 0) || (only_folders && !is_folder) { continue; }
            if is_folder { m.push(cmd + " " + folder + n + "/|folder"); }
            else if cmd == "/load" || cmd == "/boot" { m.push(cmd + " " + folder + n + "|file"); }
        }
    }
}

// the list (at most 6 rows) ABOVE the prompt row, then the prompt row with the part of the line round the cursor
int ln_rows;                          // the rows of the list that are on the screen now

void ln_draw(String s, int at, String[] m, int sel) {
    int w = ln_width();
    jout << "\r";
    if ln_rows > 0 { jout << "\x1b[" << ln_rows << "A"; }
    jout << "\x1b[J";
    int n = m.len;
    if n > 6 { n = 6; }
    int first = 0;
    if sel >= 6 { first = sel - 5; }
    for k in 0..n {
        String e = m[first + k] + "";
        int bar = e.find("|");
        String row = ln_name_of(e) + "  " + e.slice(bar + 1, e.len);
        if row.len > w - 3 { row = row.slice(0, w - 3); }
        if first + k == sel { jout << "\x1b[7m " << row << "\x1b[0m\r\n"; } else { jout << " " << row << "\r\n"; }
    }
    ln_rows = n;
    int room = w - 10;                                          // "simucli> " is 9 columns
    int from = 0;
    while ln_span(s, from, at) > room { from = ln_next(s, from); }
    int to = at;
    while to < s.len && ln_span(s, from, ln_next(s, to)) <= room { to = ln_next(s, to); }
    String shown = s.slice(from, to);
    int right = 9 + ln_span(s, from, at);
    jout << "simucli> " << shown << "\r\x1b[" << right << "C";
    Sys::write(1, null, 0);
}

// the values that a command takes: shown when its name and a space are typed
void ln_values(String[] m, String s, String cmd, String list) {
    String[] v = list.split(",");
    for i in 0..v.len {
        int c = v[i].find("=");
        String full = cmd + v[i].slice(0, c);
        if full.starts_with(s) && full != s { m.push(full + "|" + v[i].slice(c + 1, v[i].len)); }
    }
}

int ln_byte() { char b[2]; i64 n = Sys::read(0, @b, 1); if n <= 0 { return -1; } return b[0] & 255; }

// a line from the person at the prompt; ln_leave is set when they leave (Ctrl-C twice, Ctrl-D, the end of the input)
String read_prompt_line() {
    ln_leave = false;
    if Sys::isatty(0) != 0 {                                    // not a terminal: plain lines
        jout << "simucli> ";
        String plain = read_text_line(false);
        if g_eof && plain.len == 0 { ln_leave = true; }
        return plain;
    }
    char old[64];
    ln_raw(@old, true);
    String s = "";
    int at = 0;
    int pick = ln_history.len;
    bool warned = false;
    int sel = 0;
    bool moved = false;                                         // an arrow chose a row of the list: Enter takes it
    ln_rows = 0;
    ln_draw(s, at, ln_match(s), 0);
    while true {
        int c = ln_byte();
        if c < 0 { ln_leave = true; break; }
        if c == 3 {
            if warned { ln_leave = true; break; }
            warned = true;
            s = ""; at = 0;
            ln_draw(s, at, ln_match(s), 0);
            jout << "\r\x1b[K(Ctrl-C again to leave)\r\n";
            ln_rows = 0;
            ln_draw(s, at, ln_match(s), 0);
            continue;
        }
        warned = false;
        String prev_s = s;
        String[] menu = ln_match(s);
        if sel >= menu.len { sel = 0; }
        if c == 13 || c == 10 {
            // a part of a command (/mo): Enter completes it from the list; a whole command is sent
            bool whole = false;
            for q in 0..menu.len { if ln_name_of(menu[q] + "") == s { whole = true; } }
            // a value that was typed (`/ram 100`) is sent as it is; Tab takes the one from the list
            bool typed_value = s.find(" ") >= 0 && !s.ends_with(" ");
            if moved { whole = false; typed_value = false; }
            if menu.len > 0 && !whole && !typed_value {
                String chosen = menu[sel] + "";
                s = ln_name_of(chosen);
                if chosen.find("+|") >= 0 {
                    s = s + " ";                                // it takes a value: the list of values opens
                    at = s.len;
                    sel = 0;
                    ln_draw(s, at, ln_match(s), 0);
                    continue;
                }
                at = s.len;                                     // a command with nothing to add (or a value of the list): Enter runs it at once, as in Claude Code
                ln_draw(s, at, ln_match(s), 0);
            }
            break;
        }
        if c == 9 && menu.len > 0 {
            String chosen2 = menu[sel] + "";
            s = ln_name_of(chosen2);
            if chosen2.find("+|") >= 0 { s = s + " "; }
            at = s.len;
            sel = 0;
            ln_draw(s, at, ln_match(s), 0);
            continue;
        }
        if c == 23 {                                             // Ctrl-W: the word left of the cursor
            int p = at;
            while p > 0 && (s[p - 1] == ' ' || s[p - 1] == '/') { p -= 1; }
            while p > 0 && s[p - 1] != ' ' && s[p - 1] != '/' { p -= 1; }
            String cut = s.slice(0, p); String rest = s.slice(at, s.len); s = cut + rest; at = p;
        } else if c == 11 { s = s.slice(0, at); }                // Ctrl-K: to the end
        else if c == 12 { jout << "\x1b[2J\x1b[H"; ln_rows = 0; }   // Ctrl-L: a clean screen
        if c == 4 { if s.len == 0 { ln_leave = true; break; } continue; }
        if c == 127 || c == 8 {
            if at > 0 { int p = ln_start(s, at - 1); String cut = s.slice(0, p); String rest = s.slice(at, s.len); s = cut + rest; at = p; }
        } else if c == 1 { at = 0; }
        else if c == 5 { at = s.len; }
        else if c == 21 { s = ""; at = 0; }
        else if c == 27 {
            int a = ln_byte();
            if a == '[' || a == 'O' {
                int num = 0;
                int k = ln_byte();
                while k >= 0 && (k == ';' || (k >= '0' && k <= '9')) { if k != ';' { num = num * 10 + (k - '0'); } k = ln_byte(); }
                if k == 'D' { at = ln_prev(s, at); }
                else if k == 'C' { at = ln_next(s, at); }
                else if k == 'H' || (k == '~' && (num == 1 || num == 7)) { at = 0; }
                else if k == 'F' || (k == '~' && (num == 4 || num == 8)) { at = s.len; }
                else if k == '~' && num == 3 { if at < s.len { int q = ln_next(s, at); String cut = s.slice(0, at); String rest = s.slice(q, s.len); s = cut + rest; } }
                else if (k == 'A' || k == 'B') && menu.len > 1 {
                    moved = true;
                    if k == 'A' { sel -= 1; if sel < 0 { sel = menu.len - 1; } } else { sel += 1; if sel >= menu.len { sel = 0; } }
                }
                else if k == 'A' || k == 'B' {
                    if k == 'A' && pick > 0 { pick -= 1; } else if k == 'B' && pick < ln_history.len { pick += 1; }
                    if pick < ln_history.len { s = ln_history[pick] + ""; } else { s = ""; }
                    at = s.len;
                }
            }
        } else if c >= 32 {
            String one = "";
            one.push((char)c);
            int more = 0;
            if c >= 240 { more = 3; } else if c >= 224 { more = 2; } else if c >= 192 { more = 1; }
            for i in 0..more { int d = ln_byte(); if d >= 0 { one.push((char)d); } }
            String left = s.slice(0, at);
            String right = s.slice(at, s.len);
            s = left + one + right;
            at += one.len;
        }
        if s != prev_s { sel = 0; moved = false; }
        String[] shown_menu = ln_match(s);
        if sel >= shown_menu.len { sel = 0; }
        ln_draw(s, at, shown_menu, sel);
    }
    String[] none = arr(1);
    ln_draw(s, s.len, none, 0);                   // the whole line stays on the screen; the list above it goes
    ln_raw(@old, false);
    jout << nl;
    bool again = ln_history.len > 0 && ln_history[ln_history.len - 1] == s;
    if s.len > 0 && !ln_leave && !again { ln_history.push(s + ""); }
    return s;
}
