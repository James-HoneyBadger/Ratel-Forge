# 3.0.4 refinement checkpoint

The released Bash provisioner remains at 3.0.3. This branch improves the
experimental Python planning core; it is not an approved release.

## Changes

- Required packages missing from configured repositories make the capability
  unavailable, rather than silently producing a partial success.
- Already installed packages remain satisfied when removed from a repository.
- Shared package actions explicitly record their dependencies. The executor
  only credits covered actions when the preceding actions completed, and
  checks separate capability authorization before crediting them.
- Unsupported package sources are reported instead of silently omitted.
  Native repository probes do not claim to verify non-native sources.
- Catalog package identifiers reject option-like tokens, URLs and local paths;
  Gentoo category/package identifiers remain supported.

## Evidence and boundaries

- 63 Python unit tests pass locally on Python 3.13.7.
- Bash syntax, ShellCheck, Python syntax and desktop-layer guard pass.
- Existing uncommitted Bash/Slackware changes in the primary checkout were
  preserved; this branch was made in a separate worktree from origin/main.
- Local Docker daemon unavailable; the disposable container lifecycle matrix
  must be rerun in GitHub CI. No real host provisioning was performed.
- Non-native package inventory and post-install verification still require
  further qualification. The bundled catalog presently uses native packages.
- No new version tag or publication until integration evidence and maintainer
  approval are recorded.

## Slackware and resume safety

- Resolve Slackware administrative commands from system directories, even
  when the normal user's PATH omits sbin. No automatic su fallback.
- Require a single administrator-selected mirror; do not modify it.
- Require explicit authorization for Slackware upgrades and SlackBuilds.org
  setup/fallback. Unattended runs require noninteractive sudo access.
- Recognize the documented slackpkg no-upgrade status and propagate failures.
- Check exact package records, not prefix matches, and require installation
  evidence before reporting package success.
- Failed phases are not checkpointed; resume signatures include consequential
  authorization flags.
- Mocked Slackware safety regressions and local lint passed. Native Slackware
  installation remains experimental; no VM provisioning was performed.
- The previous draft PR's Debian container integration, Arch lifecycle,
  Debian resume, and several other lifecycle checks passed. The new commit
  requires a fresh matrix run.

## Native Slackware ARM64 checkpoint (December 4–5, 2026)

Tested commit `dd46bd4` on an existing Slackware AArch64 -current VM
(`slackpkg` 15.0.10) with a normal user and sudo. Native source inspection
confirmed that `install-new` is not scoped to a requested disk series;
removed those calls and corrected `unzip` to the native `infozip` name.
The required minimal profile was already present; ten optional tools were
absent from the cached native catalog. The configured mirror failed to
connect, while four alternate configured candidates returned HTTP 200.
No mirror configuration or repository trust setting was changed.

- Preflight, minimal dry-run and 63 Python unit tests passed on ARM64.
- Native minimal installation into an isolated temporary home passed.
- Utility metadata, nano configuration and shell fragments were verified.
- Repeat installation did not duplicate the Bash loader.
- Uninstall removed the managed utilities and shell fragments and preserved
  a deliberately edited tmux configuration.
- The system package inventory hash before and after matched. The existing
  user's configuration was not used for the installation lifecycle.
- No actual package download, package installation, full upgrade, or
  SlackBuilds.org build was exercised. Slackware remains experimental for
  those paths and for non-minimal profiles.

CI runs `47472368212` and `47472792698` passed for the previous two commits.
The latest code revision requires another CI pass before release.

## Review follow-up

- Match only the package-name field in slackpkg's catalog before confirming an
  install. Pattern matches in paths and longer names no longer select packages.
- Checkpoint Docker separately from development setup. Failed installation or
  service startup is not recorded as complete; missing authorization is a skip.
- Live Python apply refreshes repository metadata before the package manager
  resolves native packages. Preview still uses the existing cache read-only.
- Native inventory cannot verify a same-named Snap or other foreign package.
  Duplicate catalog references are rejected before planning.
- The Slackware selection and Docker failure tests use fixtures. They do not
  replace a clean installation on supported Slackware releases.
