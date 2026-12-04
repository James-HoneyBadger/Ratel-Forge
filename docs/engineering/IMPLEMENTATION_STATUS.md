# Ratel Forge Implementation Status

## Baseline

- Repository revision: working tree based on merge commit `1cd3493`
- Bash release: `3.0.3` (supported provisioner)
- Python package: `0.1.0` (experimental planning core, intentionally separate)
- License: MIT
- Current implementation: Bash shell scripts and shared libraries
- Supported distribution families in the repository: Arch, Debian, Fedora, Gentoo, openSUSE, Void, and Slackware
- Distribution support is experimental unless it has passed a disposable-environment integration test.

## Phase I progress

Completed in this pass:

- Configuration values are now parsed and validated without sourcing the configuration file as executable shell.
- Debian package upgrades require explicit `--allow-system-upgrade` authorization; package metadata refresh and required prerequisites continue normally.
- Docker service setup requires separate `--allow-docker-group` authorization before user group membership is changed.
- Third-party apt repositories (Node.js, GitHub CLI, VS Code) require `--allow-third-party-repos`.
- Repository signing keys are verified against pinned fingerprints; unknown keys are refused unless `--allow-unverified-keys` is given. GitHub CLI fingerprints are pinned from the publisher's documentation.
- SHA-256 verification works with `sha256sum`, `shasum`, or `openssl`, so checksum enforcement also functions on macOS development hosts.
- The environment report finds its latest log portably and the doctor treats a missing package manager as a warning on non-Linux hosts.
- `honey-badger-doctor` reports configuration drift by comparing managed files with their recorded digests, without modifying them.
- Entry points use `#!/usr/bin/env bash` so macOS developers can run them with a modern Bash.
- Dry-run JSON summaries are written beside the other state, never to a shared predictable `/tmp` path.
- Python setup reports pip/pipx failures instead of silently suppressing them.
- Node.js setup no longer changes npm's persistent prefix configuration and uses pinned global tool versions.
- Resume state now includes a provisioning-plan fingerprint derived from distribution, install type, components, and skip flags.
- Rollback ownership records managed user-home files and utility commands with
  a SHA-256 of the content Ratel Forge wrote, so uninstall distinguishes an
  untouched managed file from one edited later, even when the marker survives.
- The uninstaller processes owned manifest entries without broadly deleting utility command names.
- Lock acquisition is skipped cleanly when `flock` is unavailable.
- Dry runs create no lock file, checkpoint, log directory, or configuration
  under `$HOME`; this is asserted by `verify_advanced.sh`.
- Keyring verification compares only **primary** key fingerprints; a subkey
  match no longer satisfies a pinned vendor fingerprint.
- Uninstall re-validates every recorded repository path (regular file, canonical
  parent, no symlink or `..`) and re-checks the source content against the
  recorded URL and keyring before deletion.
- The private `umask 077` no longer leaks through `sudo`; privileged package
  managers run with `umask 022`, which fixed Fedora 41 falsely reporting every
  package as unavailable.
- Completion files and utility commands are backed up and recorded by digest
  before being overwritten.

## Verification

- Bash syntax validation passed.
- `verify_scripts.sh`: 175/175 passed.
- `verify_advanced.sh`: 65/65 on macOS (2 gpg tests skipped); 67/67 in a disposable Debian 12 container with gnupg.
- `test_final.sh`: 104/104 passed on macOS with a synthetic inventory for distribution detection.
- Python unit tests: 55/55 passed on Python 3.9, 3.13, and 3.15.
- `make lint`: syntax, ShellCheck (no findings), desktop-layer guard, and Python
  syntax all passed on macOS with ShellCheck 0.11.0.
- Dry runs completed on macOS for all seven provisioners, both `minimal` and `full` (14 runs). This validates control flow only, not real Linux provisioning.
- Fingerprint verification of real key material is exercised on Linux CI, where `gpg` is available; the local macOS host skips that one assertion and reports it.

## Phase II progress (vertical slice)

Started and tested:

- `ratelforge/` package with typed models, catalog/profile loading, inventory,
  Debian/Arch/Fedora/openSUSE/Void/Gentoo/Slackware adapters, planner, executor,
  and `inspect`/`plan`/`apply` CLI.
- Plans carry a content-derived `plan_id`; timestamps and host paths are excluded.
- Execution is dry-run by default; consequential capabilities need
  `--allow-authorization <capability>`.
- Package availability is probed on Debian; other families report it as unknown.
- 55 unit tests cover catalog validation, profile composition and cycles,
  inventory parsing (including dpkg residual/architecture and Void package
  versions), planner overlap/authorization behaviour, executor blocking and
  failure paths, read-only verification, and CLI output.
- `ratelforge verify` exposes truthful `satisfied` / `missing` / `unverifiable`
  outcomes without changing the system.
- A failed package inventory is distinct from an empty one; it makes planning
  treat packages as missing and verification report `unverifiable`.
- An overlapping capability whose packages are already covered by an earlier
  action is reported as `planned`, never `satisfied`.
- An unauthorized consequential capability no longer triggers a metadata sync.
- `apply --yes` refuses synthetic os-release input, an unsupported family, a
  missing package manager, or an unreadable inventory.
- CI runs the tests on Python 3.9 and 3.13.

The Python core is not yet wired into `install.sh` and has not been run against
a disposable Linux machine. The shell installer remains the supported path.

## Documentation consolidation

- `PROJECT_OVERVIEW.md` is now an entry point (principles, repository map,
  status) rather than a second technical reference; the stale duplicated
  support and testing tables are gone.
- `USER_GUIDE.md` is a short quick start linking to `docs/USER_MANUAL.md`, so
  option tables live in one place.
- `CONTRIBUTING.md` and `docs/INSTRUCTIONS.md` point contributors at
  `README.md`, `docs/USER_MANUAL.md`, and `docs/COMPATIBILITY.md` instead of
  three overlapping copies.
- All relative Markdown links across the top-level documents resolve.

## Honest support tiers

- `docs/COMPATIBILITY.md` records, per family, what has actually been run and
  what promotion to "tested" requires.
- `install.sh` warns before approving any change when the detected family has no
  recorded end-to-end evidence; Debian is the only family currently exempt.
- README's support table carries an evidence column instead of implying that
  seven families are equally proven.

## Managed repository registry

- Every third-party repository the Debian provisioner adds is recorded with
  publisher, URL, distribution compatibility, signing-key fingerprint,
  verification method, source file, keyring, timestamp, and ownership.
- Keyrings moved from broad trust stores (`/etc/apt/trusted.gpg.d`,
  `/usr/share/keyrings`) to scoped `/etc/apt/keyrings/` entries referenced with
  `signed-by`.
- Removal requires a registry record **or** content that matches exactly what
  the installer writes; a matching filename is not enough.
- `honey-badger-doctor` reports how many managed repositories exist and how many
  lack fingerprint verification.

## Bash installer lifecycle evidence

Recorded on 2026-11-27 in a disposable `debian:12` container, running as a
non-root user with passwordless sudo (`scripts/lifecycle-check.sh`):

| Profile | Steps exercised |
|---------|-----------------|
| `minimal` | install -> verify metadata and binaries -> second run duplicates nothing -> report is redacted -> user edit preserved -> uninstall removes its own files |
| `developer` | the same, plus pip, pipx, node, npm, and the pinned TypeScript install |
| `apps` | the same lifecycle with Snap and Flatpak package installation; no GUI was launched |

The same lifecycle also passed on **Ubuntu 24.04** for `minimal` and
`developer`, on **Fedora 41** for `minimal` and `developer`, on
**openSUSE Tumbleweed** and **Void glibc** for `minimal`, and on Debian 12 for
`apps` and `full`, all on 2026-12-04. The `apps` and `full` runs installed GUI
packages but did not launch a graphical session.

Four real defects were found and fixed by this exercise: PEP 668 pip installs,
a virtual package (`mysql-client`) aborting the package batch, batch failures
leaving everything uninstalled, and a missing systemd aborting a finished
install. Regression tests for each live in `verify_advanced.sh`.

Reproduce with `make lifecycle` and `RF_PROFILE=developer make lifecycle`.
The container cannot run systemd, so Docker service startup is not verified.

Arch has no local evidence: the official image publishes no arm64 build, and an
emulated x86-64 run could not synchronise `pacman` reliably. An Arch lifecycle
job runs in CI on native x86-64; until it is observed green, Arch stays
experimental.

Interrupted-run recovery is verified separately by `make resume`: the install is
signalled through its process group after the update phase completes, the
interrupted phase is not recorded as done, and `--resume` skips only the
completed phase and finishes the environment.

## Real execution evidence

Recorded on 2026-11-27 in a disposable container
(`python:3.12-slim-bookworm`, Debian 12, arm64):

| Step | Result |
|------|--------|
| `inspect` | detected Debian 12, 105 installed packages |
| `plan --profile core` | 1 `sync` + 2 `install` actions; availability reported as unverified |
| `apply --yes` | `executed` for all three actions, result `ok` |
| Verification | `git`, `curl`, `wget`, `tmux`, `jq`, `rg`, `fdfind`, `batcat` all on PATH |
| Second `apply` | both capabilities `satisfied`, nothing executed, no metadata refresh |

Reproduce with `make integration`. This is Debian only; the other six families
still have no real-execution evidence.

### What this does not prove

- No other distribution has been exercised.
- No configuration layer (shell fragments, editor, repositories) is covered by
  the Python core yet; only package installation.
- CI runs the same check on `ubuntu-latest` with Docker; local macOS runs use
  the same code path.

## Architecture decision

The existing Bash implementation remains the supported implementation for stabilization. It will be retained until a tested vertical Python slice can provide equivalent or better safety and lifecycle behavior.

## Remaining limitations

- No disposable Linux distribution integration certification has been performed by this pass.
- System package removal remains intentionally manual.
- No complete real plan/replay engine exists yet.
- Distribution support status remains best-effort until end-to-end provisioning is tested in disposable environments.
- NodeSource and VS Code do not publish signing-key fingerprints in their install documentation, so those repositories are skipped unless a fingerprint is supplied. Their packages still come from distribution repositories when available.
- The Python core has real execution evidence on Debian 12 in a container
  (`make integration`, including the new `verify` command), but not on other
  families and not for configuration management. It does not replace the Bash
  provisioner yet.
- Arch, Gentoo, and Slackware still have no local end-to-end evidence. The
  official Arch image has no arm64 build, Slackware exposes no arm64 manifest,
  and a Gentoo `emerge` lifecycle was out of scope. openSUSE and Void were
  exercised only at the `minimal` profile.
- A formal release has not been created.

## Next priorities

1. Add a managed-resource registry so repository definitions, keyrings, and package state are recorded with ownership.
2. Expand resumable operations to bind completed operations to a complete immutable plan.
3. Repeat the container vertical slice for Fedora and Arch, then add configuration
   management to the core before considering it a provisioner replacement.
