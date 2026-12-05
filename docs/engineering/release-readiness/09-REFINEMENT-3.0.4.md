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
