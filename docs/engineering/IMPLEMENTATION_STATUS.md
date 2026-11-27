# Ratel Forge Implementation Status

## Baseline

- Repository revision: `dbe6cef`
- Release: `3.0.2`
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

## Verification

- Bash syntax validation passed.
- `verify_scripts.sh`: 174/174 passed.
- `verify_advanced.sh`: 40/40 passed.
- `test_final.sh`: 98/98 passed on macOS with a synthetic inventory for distribution detection.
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
- 35 unit tests cover catalog validation, profile composition and cycles,
  inventory parsing, planner behaviour, executor blocking/failure paths, and CLI output.
- CI runs the tests on Python 3.9 and 3.13.

The Python core is not yet wired into `install.sh` and has not been run against
a disposable Linux machine. The shell installer remains the supported path.

## Architecture decision

The existing Bash implementation remains the supported implementation for stabilization. It will be retained until a tested vertical Python slice can provide equivalent or better safety and lifecycle behavior.

## Remaining limitations

- No disposable Linux distribution integration certification has been performed by this pass.
- System package removal remains intentionally manual.
- No complete real plan/replay engine exists yet.
- Distribution support status remains best-effort until end-to-end provisioning is tested in disposable environments.
- NodeSource and VS Code do not publish signing-key fingerprints in their install documentation, so those repositories are skipped unless a fingerprint is supplied. Their packages still come from distribution repositories when available.
- The Python core has no real execution evidence on Linux yet and does not
  replace the Bash provisioner.
- A formal release has not been created.

## Next priorities

1. Add a managed-resource registry so repository definitions, keyrings, and package state are recorded with ownership.
2. Expand resumable operations to bind completed operations to a complete immutable plan.
3. Run the Python core against disposable Debian and Fedora environments and record real execution evidence.
