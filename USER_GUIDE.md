# Ratel Forge — Quick Start

This is a short path from a fresh install to a working environment. Every
option, utility, and troubleshooting step lives in the
[User Manual](docs/USER_MANUAL.md); this page does not duplicate it.

## Before you start

- Run as your normal user. **Never** run `sudo ./install.sh`; privileged steps
  are requested individually.
- Review what would change first: `./install.sh --type developer --dry-run`.
- Read [Compatibility](docs/COMPATIBILITY.md) to see which distributions have
  recorded evidence. Debian has partial evidence; the other families are
  experimental.

## Install

```bash
git clone https://github.com/James-HoneyBadger/Ratel-Forge.git
cd Ratel-Forge
./install.sh
```

The interactive menu offers four profiles:

| Profile | Includes | Size |
|---------|----------|------|
| **Full** | Toolchains, containers, editors, CLI utilities, GUI developer apps | 5–8 GB |
| **Developer** | Languages, build tools, containers, editors, DB clients — no GUI apps | 2–4 GB |
| **Applications** | GUI developer apps, browsers, media — no toolchains | 3–5 GB |
| **Minimal** | CLI tools, monitoring, nano, Ratel Forge commands | 0.5–1.0 GB |

Useful invocations:

```bash
./install.sh --list-types                 # show the profiles and exit
./install.sh --type minimal --check       # pre-flight only, no changes
./install.sh --type developer --dry-run   # full preview
./install.sh --type developer --yes       # unattended
./install.sh --resume                     # continue an interrupted run
```

Some changes need explicit permission and are never implied by `--yes`:

| Change | Opt-in |
|--------|--------|
| Upgrade existing Debian/Ubuntu packages | `--allow-system-upgrade` |
| Add your user to the `docker` group (root-equivalent) | `--allow-docker-group` |
| Add third-party apt repositories | `--allow-third-party-repos` |
| Accept a repository key without a pinned fingerprint | `--allow-unverified-keys` |

## After installation

```bash
source ~/.bashrc          # load shell fragments and PATH
honey-badger-info         # what is installed
honey-badger-doctor       # diagnose problems, including configuration drift
```

The utilities are `honey-badger-info`, `-update`, `-install`, `-report`,
`-doctor`, and `-uninstall`. See the [User Manual](docs/USER_MANUAL.md#11-utility-commands)
for their flags.

## Planning core

```bash
python3 -m ratelforge inspect                 # describe this machine
python3 -m ratelforge plan --profile full     # review a plan
python3 -m ratelforge apply --profile core    # dry run (default)
```

The core plans before it acts and requires explicit authorization for
consequential changes. See [README](README.md#planning-core-python).

## Logs and recovery

- Per-run logs: `~/.local/share/honey-badger/logs/` (last five kept)
- Install summary: `~/.local/share/honey-badger/summary.json`
- Managed files and repositories: `~/.local/share/honey-badger/`
- Uninstall: `honey-badger-uninstall` or `bash uninstall.sh` (add `--dry-run`
  to preview). Files you edited after installation are preserved, and package
  removal remains your package manager's job.

## Getting help

1. `honey-badger-doctor` — most problems are reported there.
2. `honey-badger-report` — a redacted environment report you can attach to an
   issue.
3. [Troubleshooting](docs/USER_MANUAL.md#15-troubleshooting) in the manual.
4. Open an issue: <https://github.com/James-HoneyBadger/Ratel-Forge/issues>
