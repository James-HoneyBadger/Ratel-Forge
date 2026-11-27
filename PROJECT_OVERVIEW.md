# Ratel Forge — Project Overview

Ratel Forge is a **declarative provisioning toolkit for Linux developer
workstations**. It runs on top of the distribution you already trust and makes
it a working development environment.

It is not a distribution, an operating system, a replacement package manager, a
desktop-environment installer, or an orchestration platform.

> Formerly **Honey Badger OS**. Environment variables (`HONEY_BADGER_*`) and
> command names (`honey-badger-*`) are unchanged for compatibility.

## Where to read more

This repository keeps one canonical document per topic; use these rather than
duplicating content.

| Question | Document |
|----------|----------|
| How do I use it? | [README](README.md) and [docs/USER_MANUAL.md](docs/USER_MANUAL.md) |
| What has actually been tested? | [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) |
| How does it work internally? | [docs/TECHNICAL_REFERENCE.md](docs/TECHNICAL_REFERENCE.md) |
| How do I change it? | [CONTRIBUTING.md](CONTRIBUTING.md) and [docs/INSTRUCTIONS.md](docs/INSTRUCTIONS.md) |
| What is planned or in progress? | [docs/engineering/IMPLEMENTATION_STATUS.md](docs/engineering/IMPLEMENTATION_STATUS.md) |
| What was verified, and how? | [VERIFICATION_REPORT.md](VERIFICATION_REPORT.md) |

## Design principles

These are enforced by tests or by a CI guard, not merely intended.

- **Inspect before modifying.** `--dry-run` and `--check` exist so a user can
  see the plan first; the Python core defaults to a dry run.
- **Authorization is granular.** System upgrades, Docker group membership, and
  third-party repositories each need their own explicit opt-in.
- **Ownership is recorded, not guessed.** Managed files keep a SHA-256 of what
  was written, and repositories keep a registry row; uninstall acts only on
  evidence. A familiar filename is never enough.
- **Verification is real.** Signing keys must match a pinned fingerprint, and
  downloads must match a digest when one is supplied.
- **Failures are reported.** A suppressed command is never rounded up to
  success, in the shell or in the Python core.
- **Desktop scope is enforced.** `scripts/check-no-desktop-layer.sh` fails CI if
  XFCE-family packages, display managers, greeters, session files, boot-target
  changes, or theming reappear.
- **Support claims match evidence.** `docs/COMPATIBILITY.md` records what has
  been exercised; the installer warns when a family has no recorded evidence.

## Repository map

```
install.sh            entry point: detection, pre-flight, plan summary, dispatch
lib/common.sh         shared runtime: config, logging, sudo, state, JSON summary
lib/ui.sh             colours, glyphs, layout, prompts
lib/packages.sh       manifest loader (sections become arrays, no eval)
lib/repos.sh          managed third-party repository registry
lib/editor.sh         nano configuration and editor defaults
lib/shell.sh          shell fragments, readline, CLI tool configuration
lib/utilities.sh      honey-badger-* command generation, post-install report
distros/<family>/     one provisioner per distribution family
config/packages/      package manifests, one per family
ratelforge/           Python planning core (inventory, plan, execute, verify)
tests/python/         unit tests for the planning core
docs/                 user manual, technical reference, compatibility, ADRs
```

## Status

The Bash installer is the supported provisioning path. The Python planning core
is a tested vertical slice: it plans and executes package installation on Debian
with real container evidence, and does not yet replace the installer. See
[IMPLEMENTATION_STATUS](docs/engineering/IMPLEMENTATION_STATUS.md) for what is
done, what is not, and what comes next.

## License

MIT — see [LICENSE](LICENSE).
