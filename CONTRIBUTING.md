# Contributing to simucli

* Open an issue first for a large change.
* The machine (instructions, devices, speed) is in the folder `simu/` and has its own rules ([simu/CONTRIBUTING.md](simu/CONTRIBUTING.md)); the files outside it are the command line around it. `simu/` must not use anything outside itself.
* One change in one pull request; add a test in `test.sh` that fails without it, and run `sh test.sh`.
* Say in `CHANGELOG.md` what you added and what you fixed.
* Messages and documents are in simple English; lines of the help fit a phone screen (40 columns).
* Your contribution is under the Mozilla Public License 2.0.
