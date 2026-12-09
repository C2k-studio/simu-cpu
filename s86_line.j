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

// the first byte of the letter before / after the byte `at`
int ln_prev(String s, int at) { if at <= 0 { return 0; } at -= 1; while at > 0 && (s[at] & 192) == 128 { at -= 1; } return at; }
int ln_next(String s, int at) { if at >= s.len { return s.len; } at += 1; while at < s.len && (s[at] & 192) == 128 { at += 1; } return at; }

// how many columns the letter that starts at `at` takes (the Thai marks above and below take none)
int ln_cols(String s, int at) {
    int c = s[at] & 255;
    if c == 224 && at + 2 < s.len {
        int code = ((c & 15) << 12) | ((s[at + 1] & 63) << 6) | (s[at + 2] & 63);
        if code == 3633 || (code >= 3636 && code <= 3642) || (code >= 3655 && code <= 3662) { return 0; }
    }
    return 1;
}

int ln_span(String s, int from, int to) { int n = 0; int i = from; while i < to { n += ln_cols(s, i); i = ln_next(s, i); } return n; }

// one row: the part of the line round the cursor
int ln_draw(String s, int at) {
    int room = ln_width() - 9;
    int from = 0;
    while ln_span(s, from, at) > room { from = ln_next(s, from); }
    int to = at;
    while to < s.len && ln_span(s, from, ln_next(s, to)) <= room { to = ln_next(s, to); }
    String shown = s.slice(from, to);
    jout << "\rsimucli> " << shown << "\x1b[J\r";
    int right = 8 + ln_span(s, from, at);
    if right > 0 { jout << "\x1b[" << right << "C"; }
    Sys::write(1, null, 0);
    return right;
}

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
    c.push("/defaults|forget the settings");
    c.push("/help|what the commands do");
    c.push("/exit|leave");
    return c;
}

// the entries of the list that begin like s (s starts with / and has no space)
String[] ln_match(String s) {
    String[] all = ln_cmds();
    String[] m = arr(24);
    if s.len == 0 || s[0] != '/' || s.find(" ") >= 0 { return m; }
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

// the list under the prompt row (at most 6 rows); the cursor comes back to the row and the column `right`
void ln_menu(String[] m, int sel, int right) {            // right after ln_draw, which cleared below the row
    int n = m.len;
    if n > 6 { n = 6; }
    int first = 0;
    if sel >= 6 { first = sel - 5; }
    int w = ln_width();
    for k in 0..n {
        String e = m[first + k] + "";
        int bar = e.find("|");
        String nm = ln_name_of(e);
        String desc = e.slice(bar + 1, e.len);
        String row = nm + "  " + desc;
        if row.len > w - 3 { row = row.slice(0, w - 3); }
        if first + k == sel { jout << "\r\n\x1b[7m " << row << "\x1b[0m"; } else { jout << "\r\n " << row; }
    }
    if n > 0 { jout << "\x1b[" << n << "A"; }
    jout << "\r";
    if right > 0 { jout << "\x1b[" << right << "C"; }
    Sys::write(1, null, 0);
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
    int right0 = ln_draw(s, at);
    while true {
        int c = ln_byte();
        if c < 0 { ln_leave = true; break; }
        if c == 3 {
            if warned { ln_leave = true; break; }
            warned = true;
            s = ""; at = 0;
            jout << "\r\x1b[K(Ctrl-C again to leave)\r\n";
            ln_draw(s, at);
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
            if menu.len > 0 && !whole {
                String chosen = menu[sel] + "";
                s = ln_name_of(chosen);
                if chosen.find("+|") >= 0 { s = s + " "; }
                at = s.len;
                ln_draw(s, at);
                right0 = ln_draw(s, at);
                String[] again = ln_match(s);
                ln_menu(again, 0, right0);
                continue;
            }
            break;
        }
        if c == 9 && menu.len > 0 {
            String chosen2 = menu[sel] + "";
            s = ln_name_of(chosen2);
            if chosen2.find("+|") >= 0 { s = s + " "; }
            at = s.len;
            sel = 0;
            right0 = ln_draw(s, at);
            ln_menu(ln_match(s), 0, right0);
            continue;
        }
        if c == 4 { if s.len == 0 { ln_leave = true; break; } continue; }
        if c == 127 || c == 8 {
            if at > 0 { int p = ln_prev(s, at); String cut = s.slice(0, p); String rest = s.slice(at, s.len); s = cut + rest; at = p; }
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
        if s != prev_s { sel = 0; }
        right0 = ln_draw(s, at);
        String[] shown_menu = ln_match(s);
        if sel >= shown_menu.len { sel = 0; }
        if shown_menu.len > 0 { ln_menu(shown_menu, sel, right0); }
        // no clearing here: the cursor may stand inside the line, and clearing from it would take the letters on its right
    }
    ln_draw(s, s.len);                            // the whole line stays on the screen; the list below it goes
    ln_raw(@old, false);
    jout << nl;
    if s.len > 0 && !ln_leave { ln_history.push(s + ""); }
    return s;
}
