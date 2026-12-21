# Contributing to simu

* The interface is `struct Simu` in `simu-arm64.j`; keep names of the engine with the prefix `sm_`.
* One change in one pull request, with a test in `test.sh` that fails without it; run `sh test.sh`.
* An instruction that is added: compare its results with a real ARM64 machine in a test program.
* Say in `CHANGELOG.md` what you added and what you fixed. Simple English.
* Your contribution is under the Mozilla Public License 2.0.
