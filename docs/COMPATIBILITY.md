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
| Debian (12) | Tested (partial) | The Python planning core installed `git curl wget tmux jq ripgrep fd-find bat` in a disposable `python:3.12-slim-bookworm` container, verified the binaries, and re-ran to confirm idempotence (`make integration`). The Bash provisioner has **not** been run end to end. |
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
