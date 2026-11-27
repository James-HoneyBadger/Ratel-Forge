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
- Python setup reports pip/pipx failures instead of silently suppressing them.
- Node.js setup no longer changes npm's persistent prefix configuration and uses pinned global tool versions.
- Resume state now includes a provisioning-plan fingerprint derived from distribution, install type, components, and skip flags.
- Rollback ownership now records managed user-home files and utility commands through the rollback manifest.
- The uninstaller processes owned manifest entries without broadly deleting utility command names.
- Lock acquisition is skipped cleanly when `flock` is unavailable.

## Verification

- Bash syntax validation passed.
- `verify_scripts.sh`: 174/174 passed.
- `verify_advanced.sh`: 37/38 passed; the remaining assertion had to be rechecked on the macOS host, where `flock` is unavailable.
- `test_final.sh`: 91/97 passed. The remaining assertions concern report/redaction, interactive menu/disk reporting, and profile-aware doctor output and require isolated follow-up.

## Architecture decision

The existing Bash implementation remains the supported implementation for stabilization. It will be retained until a tested vertical Python slice can provide equivalent or better safety and lifecycle behavior.

## Remaining limitations

- No disposable Linux distribution integration certification has been performed by this pass.
- System package removal remains intentionally manual.
- No complete real plan/replay engine exists yet.
- Distribution support status remains best-effort until end-to-end provisioning is tested in disposable environments.
- A formal release has not been created.

## Next priorities

1. Fix remaining smoke-test failures and add focused safety regressions.
2. Replace remaining broad manifest/config deletion with explicit owned-resource operations.
3. Expand resumable operations to bind completed operations to a complete immutable plan.
4. Build a Python vertical slice beginning with Debian inventory, profile resolution, planning, and mock execution.
