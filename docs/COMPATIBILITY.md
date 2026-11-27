# Compatibility and evidence

Ratel Forge supports seven distribution families. "Supported" here means the
repository contains a provisioner for the family. It does **not** mean every
family has been run end to end on a real installation.

This page records what has actually been exercised, so a support claim never
outruns its evidence.

## Tiers

| Tier | Meaning |
|------|---------|
| **Certified** | End-to-end provisioning has been performed on a disposable installation of the distribution, including repeat runs and uninstall. |
| **Tested (partial)** | Some real work has been executed and verified on the distribution, but not the full lifecycle. |
| **Experimental** | A provisioner exists and its scripts pass static and dry-run checks. Real provisioning has not been recorded. Expect gaps. |

## Current status

| Family | Tier | Evidence |
|--------|------|----------|
| Debian (12) | Tested (partial) | Full lifecycle of the Bash installer in a disposable `debian:12` container as a non-root user with sudo, for both `minimal` and `developer`: install, verify metadata, second run makes no duplicate changes, environment report is redacted, a user edit survives uninstall, and uninstall removes what it created (`make lifecycle`, `RF_PROFILE=developer make lifecycle`). The `developer` run also verified pip, pipx, node, npm, and the pinned TypeScript install. The Python planning core separately installed packages and proved idempotence (`make integration`). |
| Arch | Experimental | Static checks, manifest validation, and dry runs only. |
| Fedora | Experimental | Static checks, manifest validation, and dry runs only. |
| openSUSE | Experimental | Static checks, manifest validation, and dry runs only. |
| Void | Experimental | Static checks, manifest validation, and dry runs only. |
| Gentoo | Experimental | Static checks and dry runs only. Package names are not verified against live trees. |
| Slackware | Experimental | Static checks and dry runs only. Several tools come from SBo, and `sbopkg` needs a pinned checksum. |

Ubuntu and other Debian derivatives inherit the Debian row, but only Debian
itself has been exercised.

## What "dry run" proves

A dry run exercises argument parsing, distribution detection, pre-flight checks,
plan construction, phase orchestration, and output formatting. It does not
download packages, install anything, or confirm that a package name exists in
the distribution's repositories.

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

## Promotion criteria

A family moves from Experimental to Tested when:

1. A disposable installation is provisioned end to end with at least the
   `developer` profile.
2. The resulting environment is inspected and the expected tools are present.
3. A second run makes no unnecessary changes.
4. Uninstall removes what it created and preserves user edits.

Moving to Certified additionally requires an interrupted-run recovery test and
a recorded uninstall on a second machine.

## Recording new evidence

Run the check, then update this page with the date, the environment, the exact
profile, and the observed result. Do not mark a family as tested because the
scripts look correct.
