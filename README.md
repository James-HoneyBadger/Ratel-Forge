<p align="center"><img src="hb-classic-banner.svg" alt="Ratel Forge" width="960"></p>

# Ratel Forge

Honey Badger Universe LLC

Ratel Forge prepares a fresh Linux installation for software development:
language toolchains, containers, editors, database clients, and a consistent
set of shell and tool defaults.

It runs on top of the distribution you already use and applies that
distribution's package manager, init system, and conventions. It is not a
distribution, and it is not a desktop installer. No desktop environment,
display manager, greeter, session, boot target, theme, or login behaviour is
touched, and a CI guard fails the build if any of that code appears.

The project was previously called Honey Badger OS. Environment variables
(`HONEY_BADGER_*`) and command names (`honey-badger-*`) are unchanged.

## Supported systems

| Family | Distributions | Package manager | Evidence |
|--------|---------------|-----------------|----------|
| Debian | Debian, Ubuntu, Mint, Pop!\_OS, Elementary, Zorin, Kali | `apt` | Debian 12 and Ubuntu 24.04: `minimal`, `developer`; Debian also `apps` and `full` |
| Fedora | Fedora, RHEL, CentOS, AlmaLinux, Rocky | `dnf` | Fedora 41: `minimal`, `developer` |
| openSUSE | Tumbleweed, Leap, SLES, GeckoLinux | `zypper` | Tumbleweed: `minimal` |
| Void | Void Linux (glibc and musl) | `xbps` | glibc: `minimal` |
| Arch | Arch, Manjaro, EndeavourOS, Artix | `pacman` | Experimental |
| Gentoo | Gentoo, Funtoo | `emerge` | Experimental |
| Slackware | Slackware, Salix | `slackpkg` | Experimental |

Detection reads `/etc/os-release`, then `ID_LIKE`, then the available package
manager, then well-known release files, so derivatives usually work without an
entry of their own.

"Experimental" means a provisioner exists and passes the static and dry-run
checks but has not been run end to end. [Compatibility](docs/COMPATIBILITY.md)
records what has actually been exercised.

## Install

```bash
git clone https://github.com/James-HoneyBadger/RatelForge.git
cd RatelForge
./install.sh --dry-run    # show what would change
./install.sh
```

Run it as your normal user, not with `sudo`; privileged steps request elevation
one at a time. For unattended use:

```bash
./install.sh --type developer --yes
```

| Type | Size | Scope |
|------|------|-------|
| `full` | 5-8 GB | Toolchains, containers, editors, CLI tools, GUI developer apps |
| `developer` | 2-4 GB | Toolchains, containers, editors, database clients, no GUI apps |
| `apps` | 3-5 GB | GUI developer apps, browsers, media tools, no toolchains |
| `minimal` | 0.5-1.0 GB | CLI tools, `nano`, and the Ratel Forge commands |

`./install.sh --list-types` prints the same catalogue, and `./install.sh --help`
lists every flag. The ones used most often:

| Flag | Effect |
|------|--------|
| `--type TYPE` | Select `full`, `developer`, `apps`, or `minimal` without the menu |
| `--dry-run` | Report every step without changing the system |
| `--resume` | Continue an interrupted run from the last completed phase |
| `--check` | Run the pre-flight checks only |
| `--components base,dev,apps` | Narrow a profile to the listed package groups |
| `--skip-docker`, `--skip-python`, `--skip-node` | Leave that piece alone |
| `--allow-system-upgrade` | Allow system upgrades on Debian/Ubuntu and Slackware |
| `--allow-docker-group` | Authorise adding your user to the `docker` group |
| `--allow-third-party-repos` | Allow additional repositories (including SlackBuilds.org on Slackware) |

Environment-variable equivalents and the remaining flags are in the
[technical reference](docs/TECHNICAL_REFERENCE.md).

## What it installs

Base packages are a lean CLI set (git, curl, wget, tmux, rsync, nmap, archives,
OpenSSH) plus a modern toolkit (jq, ripgrep, fd, bat, fzf, zoxide, direnv,
git-delta, shellcheck, shfmt, hyperfine, tokei, ncdu, btop, httpie, yq).
Development installs add Python, Node.js, Go, Rust, OpenJDK, Ruby, PHP, the C
and C++ toolchains, CMake, Ninja, Meson, Docker with Compose, and database
clients. Application installs add browsers, office and media tools, and the
IDEs and API clients each family packages. An unavailable package is reported. The Slackware provisioner treats an
unconfirmed requested package as an incomplete installation. Optional Slackware CLI enhancements absent from
the native catalog are reported and skipped unless third-party access is authorized.

All installs write shell fragments under `~/.config/ratel/shell/`, one
`~/.bashrc` line to source them, an `~/.inputrc` history search, an EditorConfig
file, and configuration for `bat`, `ripgrep`, and `tmux`. Git defaults are
written only when the relevant key is unset, so an existing identity is never
rewritten.

Package lists are data in `config/packages/<family>.conf`, and `base`, `dev`,
and `apps` map to the sections of those files. The
[user manual](docs/USER_MANUAL.md) has the per-family detail.

## Utility commands

| Command | Purpose |
|---------|---------|
| `honey-badger-info [--json]` | OS, kernel, hardware, install type |
| `honey-badger-update [--check] [--dry-run]` | Update packages and Flatpak/Snap, clean caches |
| `honey-badger-install <pkg...>` | Install, search (`--search`), or remove packages |
| `honey-badger-report` | Redacted environment report for bug reports |
| `honey-badger-doctor [--json]` | Diagnose metadata, toolchains, shell setup, managed files |
| `honey-badger-uninstall` | Remove Ratel Forge customisations, keeping packages |

## Documentation

- [User manual](docs/USER_MANUAL.md): profiles, components, settings, troubleshooting
- [Technical reference](docs/TECHNICAL_REFERENCE.md): execution flow, module API, state, schema
- [Instructions](docs/INSTRUCTIONS.md): deploy, add a distribution or phase, release
- [Compatibility](docs/COMPATIBILITY.md): evidence per distribution family
- [Contributing](CONTRIBUTING.md) and [changelog](CHANGELOG.md)

## Planning core

`ratelforge` is an experimental Python core that produces an explicit plan
before anything runs:

```bash
python3 -m ratelforge inspect
python3 -m ratelforge plan --profile full
python3 -m ratelforge verify --profile core
python3 -m ratelforge apply --profile core          # dry run
python3 -m ratelforge apply --profile core --yes    # execute
```

`inspect`, `plan`, and `verify` are read-only. `apply` is a dry run unless
`--yes` is given; a real apply refuses synthetic `--os-release` input and
requires a supported family, a detected package manager, and a readable
inventory. The core is not wired into `install.sh`, and Bash remains the
supported provisioning path.

## Testing

```bash
make check    # lint plus every suite
make test     # verify_scripts.sh, verify_advanced.sh, test_final.sh, Python units
```

The same suites run in CI, together with container lifecycles for the families
listed above.

## Security

- No `eval` and no `curl | bash`. Downloads go to a temporary file, reject
  empty responses, and are verified against a SHA-256 when one is supplied.
- Config files accept a whitelisted set of keys and reject command substitution
  and metacharacters.
- Every privileged step in the installer goes through one helper that honours
  dry-run.
- Repository keys are verified against pinned fingerprints; the Node.js and VS
  Code repositories and `sbopkg` are pinned.
- Runtime state (lock, checkpoint, logs) stays under
  `~/.local/share/honey-badger/`, not a shared temporary path.

The [technical reference](docs/TECHNICAL_REFERENCE.md) covers the full model,
and [HBSS.md](HBSS.md) records the security baseline the project follows.

## License

MIT. See [LICENSE](LICENSE).
