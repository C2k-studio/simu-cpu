// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
// distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
// simu-core/host.j -- the Host: what the front end (simucli, simugui, a test) gives to the engine, so that the engine does not know the front end
// (docs/plan-simu-interface.md, step S0). The engine writes its messages with host_prefix() and reads its options with host_option(NAME);
// the front end sets host_name and host_env at its start. (More of the Host follows: the console, the keys, the files, the clock, the signals.)
String host_name;                          // the name in front of a message: "simucli: ..." (the front end sets it; empty: "simu")
String host_env;                           // the beginning of the names of the environment variables that carry the options (empty: "SIMU_")

String host_prefix() { String n = host_name; if n.len == 0 { n = "simu"; } return n + ": "; }
Option<String> host_option(String name) { String e = host_env; if e.len == 0 { e = "SIMU_"; } return Env::get(e + name); }
