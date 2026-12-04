# Mandatory release gates
Initial evidence Dec 3: 37 Python tests, 175 structural and 60 advanced tests passed after local fixes; final shell suite incomplete/stalled; full lint initially failed, with macOS missing /etc/os-release and other ShellCheck diagnostics. Desktop guard and Python syntax passed. Docker daemon 29.9.3 reachable. Re-run on current source and capture exit codes; do not inherit those counts as final results. Resolve genuine ShellCheck findings, isolate platform-only diagnostics without blanket suppression. All required regression and security tests must pass; integration skips are explicitly not passes. Require real lifecycle evidence for every advertised tested distro/profile, reproducible packaging, review of privileged changes and accurate documentation. Classify unresolved release blockers vs documented experimental limitations. Provide final GO/NO-GO report, changed files, exact test evidence and remaining risks. Release requires maintainer approval.

## Status update — 2026-12-04

The counts above are the initial baseline and are superseded. On the current
working tree: `make check` exits 0; `verify_scripts.sh` 175/175,
`verify_advanced.sh` 66/66 on macOS (remote CI reaches the gpg checks and is
green), `test_final.sh` 104/104, and Python unit tests 56/56 on 3.9, 3.13, and
3.15. Remote CI passed 22/22 jobs on `3bfc4ab` (run 47385099389).
Container lifecycles passed for Debian `minimal`/`developer`/`apps`/`full`,
Ubuntu `minimal`/`developer`, Fedora `minimal`/`developer`, openSUSE
Tumbleweed `minimal`, and Void glibc `minimal`; recovery and integration pass.
See `07-EVIDENCE-2026-12-04.md` and `08-GO-NO-GO.md`.
