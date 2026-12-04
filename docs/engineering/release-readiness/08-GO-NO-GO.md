# Release readiness — GO/NO-GO

Date: 2026-12-04
Scope: the release-candidate commit containing this report, based on local
merge commit `1cd3493` (`origin/main` branding commits merged), Bash release
`3.0.3`, experimental Python package `0.1.0`.

## Decision

**GO for maintainer review and CI. NO-GO for publication or tagging until the
exact commit passes remote CI and the maintainer approves.**

The local release blockers from the previous pass are resolved:

1. `origin/main` is merged locally at `1cd3493` (0 behind, 20 ahead). No push
   has been made.
2. Bash version is `3.0.3`, and `CHANGELOG.md` records the release dated
   2026-12-04. The experimental Python package remains `0.1.0`; no Python
   release is being made.
3. The GPG primary/subkey regression test passed in a disposable Debian 12
   container with gnupg (advanced suite 67/67).
4. Debian `full` and `apps` completed the lifecycle; openSUSE Tumbleweed and
   Void glibc completed `minimal`.

The only remaining release gate is external: the new CI matrix has not been
observed on the remote repository, and no push, tag, or publication is
authorised by this pass.

## Gate results

| Gate | Result | Evidence |
|------|--------|----------|
| ShellCheck and syntax | PASS | `make lint` exit 0, ShellCheck 0.11.0 with no findings |
| Structural suite | PASS | `verify_scripts.sh` 175/175 |
| Advanced/security suite | PASS | `verify_advanced.sh` 67/67 in Debian 12 with gnupg; 65/65 on macOS (2 gpg checks skipped) |
| Smoke suite | PASS | `test_final.sh` 104/104 |
| Python unit tests | PASS | 55/55 on Python 3.9.2, 3.13.6, and 3.15.0 |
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
| Branch reconciliation | PASS (local) | `origin/main` merged at `1cd3493`; 0 behind, 20 ahead |
| Version decision | PASS | Bash `3.0.3`, Python `0.1.0`, changelog dated 2026-12-04 |
| GPG fingerprint test | PASS | Debian 12 + gnupg, 67/67 |
| Remote CI | NOT RUN | no push performed |

Full commands, durations, image digests, and artifact checksums are in
[07-EVIDENCE-2026-12-04.md](07-EVIDENCE-2026-12-04.md).

## Release blockers

1. **Remote CI unobserved.** The expanded lifecycle matrix (Debian, Ubuntu,
   Fedora, openSUSE, Void) must pass on the remote repository.
2. **Approval.** No push, tag, GitHub release, package publication, or external
   announcement has been made. Maintainer approval is required.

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

Documentation: `README.md`, `CHANGELOG.md`, `VERIFICATION_REPORT.md`,
`docs/{COMPATIBILITY,TECHNICAL_REFERENCE,USER_MANUAL,INSTRUCTIONS}.md`,
`docs/engineering/IMPLEMENTATION_STATUS.md`, and this evidence/go-no-go pair.

Untracked local items preserved and not modified: `.vscode/`,
`RatelForge.code-workspace`.

## Conditions for a GO

1. Maintainer reviews the diff and approves the security/ownership changes.
2. The reconciled branch is pushed and the full CI matrix passes, including the
   gpg fingerprint test.
3. A final `make check` and the container matrix are run on the exact commit to
   be tagged.
4. Maintainer approves the tag/release and performs it.
