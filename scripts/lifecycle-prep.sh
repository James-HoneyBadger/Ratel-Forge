#!/usr/bin/env bash
# Container preparation for the lifecycle check. Runs as root inside the
# disposable container, then hands off to the checks as a normal user with
# passwordless sudo — the way the installer is meant to be used.
set -euo pipefail

profile="${RF_PROFILE:-minimal}"
checks="${RF_CHECKS:-scripts/lifecycle-checks.sh}"

# Bootstrap the one thing the container needs and the installer does not add:
# sudo itself. Everything else is the installer's job.
if command -v apt-get >/dev/null 2>&1; then
    apt-get update -qq
    apt-get install -y -qq --no-install-recommends sudo ca-certificates >/dev/null
elif command -v dnf >/dev/null 2>&1; then
    dnf install -y -q sudo >/dev/null
elif command -v zypper >/dev/null 2>&1; then
    zypper --non-interactive install -y sudo gawk >/dev/null
elif command -v xbps-install >/dev/null 2>&1; then
    xbps-install -Syu xbps >/dev/null 2>&1 || true
    xbps-install -Sy sudo gawk shadow >/dev/null 2>&1 || true
    for cmd in sudo gawk; do
        command -v "$cmd" >/dev/null 2>&1 || { printf 'missing required command: %s\n' "$cmd" >&2; exit 1; }
    done
elif command -v pacman >/dev/null 2>&1; then
    # Under an emulated architecture pacman's seccomp sandbox cannot start.
    if ! grep -q '^DisableSandbox' /etc/pacman.conf 2>/dev/null; then
        sed -i '/^\[options\]/a DisableSandbox' /etc/pacman.conf
    fi
    # A stale keyring, a mirror hiccup, or emulation quirks can make the first
    # sync fail, so refresh the keyring and retry a few times.
    pacman -Sy --noconfirm archlinux-keyring >/dev/null 2>&1 || true
    for attempt in 1 2 3; do
        pacman -Syy --noconfirm sudo >/dev/null 2>&1 && break
        sleep 3
    done
    command -v sudo >/dev/null 2>&1 || { printf 'could not install sudo\n' >&2; exit 1; }
else
    printf 'no supported package manager to bootstrap sudo\n' >&2
    exit 1
fi

# Void's minimal image ships shadow tools but no password database until
# pwconv runs; sudo's PAM account check fails without /etc/shadow.
if [[ ! -e /etc/shadow ]] && command -v pwconv >/dev/null 2>&1; then
    pwconv
fi

if ! id tester >/dev/null 2>&1; then
    useradd -m -s /bin/bash tester
    printf 'tester ALL=(ALL) NOPASSWD:ALL\n' > /etc/sudoers.d/tester
    chmod 0440 /etc/sudoers.d/tester
fi

# `su` is missing from some minimal images (Fedora 41); sudo -u is available on
# every family the installer supports, and -H gives the user their own HOME.
exec sudo -u tester -H bash -c "cd /forge && exec bash $checks '$profile'"
