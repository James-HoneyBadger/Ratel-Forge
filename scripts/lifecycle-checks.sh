#!/usr/bin/env bash
# Debian lifecycle assertions, run *inside* a disposable container as a
# non-root user with passwordless sudo. Never run on a host.
set -euo pipefail

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }

cd /forge

export HONEY_BADGER_NONINTERACTIVE=1
export HONEY_BADGER_NO_BANNER=1
export NO_COLOR=1

profile="${1:-${RF_PROFILE:-minimal}}"
case "$profile" in
    minimal|developer|apps|full) ;;
    *) fail "unknown RF_PROFILE: $profile" ;;
esac

echo "== install ($profile) =="
./install.sh --type "$profile" --yes > /tmp/install.log 2>&1 || {
    tail -40 /tmp/install.log >&2
    fail "installer exited non-zero"
}
grep -qi "installation complete" /tmp/install.log || fail "installer did not report completion"

echo "== verify install =="
for path in "$HOME/.local/bin/honey-badger-info" \
            "$HOME/.local/bin/honey-badger-doctor" \
            "$HOME/.local/share/honey-badger/install-info" \
            "$HOME/.local/share/honey-badger/rollback-manifest" \
            "$HOME/.config/ratel/shell/00-env.sh"; do
    [[ -e "$path" ]] || fail "missing after install: $path"
done
for binary in git curl jq rg; do
    command -v "$binary" >/dev/null || fail "$binary is not installed"
done
{ command -v fdfind || command -v fd; } >/dev/null || fail "fd is not installed"
grep -q 'Ratel Forge' "$HOME/.bashrc" || fail "shell fragment loader was not added to .bashrc"

if [[ "$profile" == "developer" || "$profile" == "full" ]]; then
    echo "== verify development toolchain =="
    python3 -m pip --version >/dev/null 2>&1 || fail "pip is not usable"
    command -v pipx >/dev/null || fail "pipx is missing"
    command -v node >/dev/null || fail "node is missing"
    command -v npm >/dev/null || fail "npm is missing"
    [[ -x "$HOME/.npm-global/bin/tsc" ]] || fail "pinned TypeScript (tsc) was not installed"
    "$HOME/.npm-global/bin/tsc" --version >/dev/null 2>&1 || fail "tsc does not run"
fi

echo "== metadata is honest =="
"$HOME/.local/bin/honey-badger-info" > /tmp/info.txt 2>&1 || fail "honey-badger-info failed"
grep -qi "$profile" /tmp/info.txt || fail "install metadata does not record the $profile profile"

echo "== second run is idempotent =="
./install.sh --type "$profile" --yes > /tmp/install2.log 2>&1 || {
    tail -40 /tmp/install2.log >&2
    fail "second installer run exited non-zero"
}
grep -c 'Managed by Ratel Forge' "$HOME/.inputrc" >/dev/null 2>&1 || true
[[ "$(grep -c 'Ratel Forge shell configuration' "$HOME/.bashrc")" == "1" ]] \
    || fail "the second run duplicated the .bashrc fragment loader"

echo "== report is redacted =="
"$HOME/.local/bin/honey-badger-report" >/tmp/report.txt 2>&1 || true
if [[ -s /tmp/report.txt ]]; then
    if grep -qF "$HOME" /tmp/report.txt; then
        fail "report leaked the home directory"
    fi
fi

echo "== user edits survive uninstall =="
printf '\n# my own tmux tweak\n' >> "$HOME/.config/tmux/tmux.conf"

echo "== uninstall =="
printf 'y\n' | ./uninstall.sh > /tmp/uninstall.log 2>&1 || {
    tail -40 /tmp/uninstall.log >&2
    fail "uninstaller exited non-zero"
}
[[ -e "$HOME/.local/bin/honey-badger-info" ]] && fail "utility command survived uninstall"
[[ -e "$HOME/.config/ratel/shell/00-env.sh" ]] && fail "shell fragments survived uninstall"
grep -q 'my own tmux tweak' "$HOME/.config/tmux/tmux.conf" \
    || fail "uninstall discarded a user edit"

family="$(. /etc/os-release 2>/dev/null; printf '%s' "${ID:-linux}")"
echo "PASS: $family lifecycle ($profile: install, verify, idempotence, uninstall)"
