# Compatibility and evidence

Ratel Forge supports seven distribution families. "Supported" here means the
repository contains a provisioner for the family. It does **not** mean every
family has been run end to end on a real installation.

This page records what has actually been exercised, so a support claim never
outruns its evidence. Latest container pass: **2026-12-04**.

## Tiers

| Tier | Meaning |
|------|---------|
| **Certified** | End-to-end provisioning has been performed on a disposable installation of the distribution, including repeat runs and uninstall. |
| **Tested (partial)** | Some real work has been executed and verified on the distribution, but not the full lifecycle. |
| **Experimental** | A provisioner exists and its scripts pass static and dry-run checks. Real provisioning has not been recorded. Expect gaps. |

## Current status

| Family | Tier | Evidence |
|--------|------|----------|
| Debian (12) | Tested (partial) | Full lifecycle of the Bash installer in a disposable `debian:12` container as a non-root user with sudo, for `minimal`, `developer`, and `apps`: install, verify metadata, second run makes no duplicate changes, environment report is redacted, a user edit survives uninstall, and uninstall removes what it created (`make lifecycle`, `RF_PROFILE=developer make lifecycle`). The `developer` run also verified pip, pipx, node, npm, and the pinned TypeScript install, and the `apps` profile completed the full lifecycle including Snap and Flatpak package installation (no GUI was launched). The Python planning core installed packages, proved idempotence, and confirmed `verify` reported every capability satisfied (`make integration`). |
| Ubuntu (24.04) | Tested (partial) | The Debian-family lifecycle also passed in a disposable `ubuntu:24.04` container for `minimal` and `developer`, using the same install, idempotence, redacted-report, edit-preservation, and uninstall assertions (`RF_LIFECYCLE_IMAGE=ubuntu:24.04 make lifecycle`). Ubuntu inherits the Debian family mapping but was exercised directly. |
| Fedora (41) | Tested (partial) | Full lifecycle of the Bash installer in a disposable `fedora:41` container for `minimal` and `developer`: install, verify, idempotence, redacted report, edit preservation, uninstall. `RF_LIFECYCLE_IMAGE=fedora:41 make lifecycle`. Fedora 41 no longer publishes a package named `wget`; the provisioner warns and continues (the `wget2-wget` package provides the command). |
| Arch | Experimental | Static checks, manifest validation, and dry runs only. A lifecycle job runs in CI on native x86-64; it has not been recorded locally because the Arch image publishes no arm64 build and emulated `pacman` sync is unreliable. |
| openSUSE Tumbleweed | Tested (partial) | Full `minimal` lifecycle in a disposable `opensuse/tumbleweed:latest` container on 2026-12-04: install, verify, idempotence, redacted report, edit preservation, uninstall. `developer` was not run. |
| Void (glibc) | Tested (partial) | Full `minimal` lifecycle in a disposable `ghcr.io/void-linux/void-glibc:latest` container on 2026-12-04: install, verify, idempotence, redacted report, edit preservation, uninstall. `developer` was not run. The harness bootstraps bash, `gawk`, `sudo`, and `pwconv` in the minimal image. |
| Gentoo | Experimental | Static checks and dry runs only. Package names are not verified against live trees. |
| Slackware | Experimental | Static checks and dry runs only. Several tools come from SBo, and `sbopkg` needs a pinned checksum. |

Other Debian derivatives inherit the Debian family mapping but have not been
exercised directly; Ubuntu 24.04 has.

## What "dry run" proves

A dry run exercises argument parsing, distribution detection, pre-flight checks,
plan construction, phase orchestration, and output formatting. It does not
download packages, install anything, or confirm that a package name exists in
the distribution's repositories.

A dry run also leaves the user's home directory untouched: no lock file,
checkpoint, phase state, log, or configuration is written. This is asserted by
`verify_advanced.sh`, not merely intended.

## Defects found by running it

The first real Debian runs found and fixed four defects that no dry run exposed:

1. `pip install --user` failed on Debian 12 under PEP 668, aborting the
   `developer` profile. pip and pipx now come from distribution packages.
2. `mysql-client` is a virtual package with no candidate; naming it aborted the
   entire developer package batch. The manifest now uses `default-mysql-client`,
   and availability is decided by the installation candidate.
3. A single bad package could leave every other package uninstalled. Failed
   batches now fall back to per-package installs and report exactly what failed.
4. `systemctl start docker` failed in a container without systemd and aborted a
   finished install. Service management now checks that systemd is running, and
   a service that will not start is recorded as a partial failure instead of
   destroying the run.

The 2026-12-04 pass found one more: the installer's private `umask 077` leaked
into `sudo`, so `dnf5` wrote `/usr/lib/sysimage/libdnf5/packages.toml` as
`0600`. Every later unprivileged `dnf info` failed, so the Fedora provisioner
silently treated every package as unavailable. `hb_sudo` now runs privileged
commands with `umask 022`; the Fedora `minimal` and `developer` lifecycles pass.

## Interrupted-run recovery

Recorded on 2026-11-27 in `debian:12` (`make resume`): an install is interrupted
mid-package-phase through its whole process group after the update phase has
completed. The interrupted package phase is *not* marked done; `--resume` skips
the recorded phase, finishes the interrupted one, and the final environment is
verified complete.

## Promotion criteria

A family moves from Experimental to Tested when:

1. A disposable installation is provisioned end to end with at least the
   `developer` profile.
2. The resulting environment is inspected and the expected tools are present.
3. A second run makes no unnecessary changes.
4. Uninstall removes what it created and preserves user edits.

Moving to Certified additionally requires an interrupted-run recovery test and
a recorded uninstall on a second machine.

## Running the lifecycle on another family

```bash
RF_LIFECYCLE_IMAGE=fedora:41 make lifecycle
RF_PROFILE=developer RF_LIFECYCLE_IMAGE=fedora:41 make lifecycle
RF_DOCKER_PLATFORM=linux/amd64 RF_LIFECYCLE_IMAGE=archlinux:latest make lifecycle
```

`RF_DOCKER_PLATFORM` selects an emulated architecture for images that publish
only one (Arch publishes x86-64 only). Emulated runs are slow and prove less
about native behaviour, so record the platform with the result.

## Recording new evidence

Run the check, then update this page with the date, the environment, the exact
profile, and the observed result. Do not mark a family as tested because the
scripts look correct.
