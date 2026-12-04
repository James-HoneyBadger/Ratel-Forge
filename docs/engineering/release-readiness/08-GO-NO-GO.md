# Release readiness — GO/NO-GO

Date: 2026-12-04
Scope: released commit `1cb64c3` on `main` (contains merge commit `1cd3493`
with the `origin/main` branding commits), Bash release `3.0.3`, experimental
Python package `0.1.0`.

## Decision

**RELEASED.** The maintainer approved; `v3.0.3` was tagged on `1cb64c3` and
published on 2026-12-04:
<https://github.com/James-HoneyBadger/RatelForge/releases/tag/v3.0.3>.

All technical release gates are green on the pushed commit:

1. `origin/main` is merged, and `main` is pushed through `1cb64c3` (0 behind,
   0 ahead of `origin/main`).
2. The full CI matrix passed remotely on `1cb64c3`: 22/22 jobs, run
   [47430348794](https://github.com/James-HoneyBadger/RatelForge/actions/runs/47430348794),
   including Python 3.9 and 3.13, the gpg fingerprint test, and the lifecycle
   matrix for Debian, Ubuntu, Fedora, openSUSE, Void, and Arch.
3. Bash version is `3.0.3`, and `CHANGELOG.md` records the release dated
   2026-12-04. The experimental Python package remains `0.1.0`; no Python
   release is being made.
4. Debian `full` and `apps` completed the lifecycle; openSUSE Tumbleweed and
   Void glibc completed `minimal`.

The first push (`eb1c915`) failed three jobs for environment-specific reasons;
`3bfc4ab` fixes them (see the evidence document).

Every gate is closed for this release. Future releases need the same
evidence, including an observed green CI run on the exact commit to be tagged.

## Gate results

| Gate | Result | Evidence |
|------|--------|----------|
| ShellCheck and syntax | PASS | `make lint` exit 0, ShellCheck 0.11.0 with no findings |
| Structural suite | PASS | `verify_scripts.sh` 175/175 |
| Advanced/security suite | PASS | Remote CI Test Suite green (gpg included); 67/67 on macOS (2 gpg checks skipped) |
| Smoke suite | PASS | `test_final.sh` 104/104 |
| Python unit tests | PASS | 56/56 on Python 3.9.2, 3.13.6, and 3.15.0; 56/56 remotely on 3.9 and 3.13 |
| Python real execution | PASS | `make integration` in `python:3.12-slim-bookworm`, including `verify` and idempotence |
| Debian lifecycle | PASS | `minimal` 29 s, `developer` 334 s, `apps` 860 s, `full` 928 s |
| Ubuntu lifecycle | PASS | `minimal` 46 s, `developer` 406 s |
| Fedora lifecycle | PASS | `minimal` 24 s, `developer` 148 s |
| openSUSE lifecycle | PASS | Tumbleweed `minimal` 53 s |
| Void lifecycle | PASS | glibc `minimal` 55 s |
| Interrupted-run recovery | PASS | `make resume`, 33 s |
| Dry-run isolation | PASS | zero entries created under an isolated `HOME` |
| Packaging | PASS | wheel and sdist built; contents and checksums recorded |
| Documentation claims | PASS with limitations | README, manual, technical reference, compatibility, status, changelog updated |
| Branch reconciliation | PASS | `origin/main` merged; `main` pushed through `3bfc4ab`, 0 behind, 0 ahead |
| Version decision | PASS | Bash `3.0.3`, Python `0.1.0`, changelog dated 2026-12-04 |
| GPG fingerprint test | PASS | Debian 12 + gnupg locally; remote CI Test Suite green |
| Remote CI | PASS | run 47385099389 on `3bfc4ab`, 22/22 jobs |

Full commands, durations, image digests, and artifact checksums are in
[07-EVIDENCE-2026-12-04.md](07-EVIDENCE-2026-12-04.md).

## Release blockers

None for `v3.0.3`. Publication of any later release still requires maintainer
approval after a green CI run on its own commit.

## Documented limitations (not release blockers for a partial tier)

- Container evidence cannot validate systemd/OpenRC/runit enablement, Docker
  group membership, desktop sessions, display managers, or login behaviour.
  No native VM test was performed.
- Debian `apps` and `full` completed install/idempotence/uninstall with Snap and
  Flatpak packages, but no graphical application was launched.
- Arch, Gentoo, and Slackware remain experimental. Arch and Slackware expose no
  arm64 image locally; a Gentoo `emerge` lifecycle was out of scope.
- openSUSE and Void have `minimal` evidence only; their `developer` profiles
  were not run.
- The Python core remains experimental, is not wired into `install.sh`, and has
  no configuration-management parity with Bash.
- AUR, Snap, and Flatpak trust is delegated to those ecosystems; the Debian apt
  path is the only one with pinned signing-key fingerprints.

## Remaining security risks

- The managed-repository registry is user-writable. Uninstall now canonicalises
  paths and re-checks source content before `sudo rm`, which limits abuse to a
  same-user attacker who can already run code, but the registry is not a
  cryptographic trust anchor.
- Generated `pm.conf` is sourced and executed by utility commands. It is mode
  `0600` under the installing user; tampering requires that user's privileges.
- Package-manager activity is only as trustworthy as the distribution and
  third-party channels it uses. Debian third-party keys are pinned; AUR and
  Packman (now opt-in) are not fingerprint-pinned by this project.
- Container image tags can move. The digests used are recorded, but future runs
  must record new digests.

## Changed files

Security and installer runtime: `lib/common.sh`, `lib/repos.sh`,
`lib/utilities.sh`, `lib/ui.sh`, `install.sh`, `uninstall.sh`,
`distros/*/install-*.sh`, `assets/honey-badger-info`,
`assets/honey-badger-report`, `config/honey-badger-os.conf`.

Python core: `ratelforge/{cli,executor,inventory,models,planner,verify}.py`,
`tests/python/{test_cli,test_executor,test_inventory,test_planner}.py`, new
`tests/python/test_verify.py`.

Tests and CI: `verify_advanced.sh`, `test_final.sh`,
`scripts/{integration-check,lifecycle-check,lifecycle-prep,resume-check,container-checks}.sh`,
`.github/workflows/ci.yml`, `.gitignore`.

CI follow-up in `3bfc4ab`: `.github/workflows/ci.yml` (pin the Python job to
`ubuntu-24.04`), `ratelforge/inventory.py` and `tests/python/test_inventory.py`
(host probing only for `/etc/os-release`), `lib/common.sh` and
`verify_advanced.sh` (deterministic systemd guard test). A transient openSUSE
lifecycle failure then exposed a dishonest success path in
`distros/opensuse/install-opensuse.sh`, fixed with a behavioural test in
`verify_advanced.sh`.

Documentation: `README.md`, `CHANGELOG.md`, `VERIFICATION_REPORT.md`,
`docs/{COMPATIBILITY,TECHNICAL_REFERENCE,USER_MANUAL,INSTRUCTIONS}.md`,
`docs/engineering/IMPLEMENTATION_STATUS.md`, and this evidence/go-no-go pair.

Untracked local items preserved and not modified: `.vscode/`,
`RatelForge.code-workspace`.

## Conditions for a GO

1. ~~Maintainer reviews the diff and approves the security/ownership changes.~~
   Still required as the human sign-off.
2. ~~The reconciled branch is pushed and the full CI matrix passes, including
   the gpg fingerprint test.~~ Done: `3bfc4ab`, run 47385099389.
3. ~~A final `make check` and the container matrix are run on the exact commit
   to be tagged.~~ Done: `make check` on `3bfc4ab`; CI ran the container matrix
   on the same commit.
4. ~~Maintainer approves the tag/release and performs it.~~ Done: `v3.0.3`
   released on `1cb64c3`.
