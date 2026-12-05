#!/usr/bin/env bash
# No actual package installation or privilege escalation.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"
mkdir -p "$HOME"
export HONEY_BADGER_ROOT="$PWD" HONEY_BADGER_DRY_RUN=1 HONEY_BADGER_NONINTERACTIVE=1
source distros/slackware/install-slackware.sh
fail() { echo "FAIL: $*" >&2; exit 1; }
printf '#https://example.invalid/slackware64-15.0/\n\n' > "$tmp/mirrors"
if slackware_mirror_configured "$tmp/mirrors"; then fail "commented mirror"; fi
printf 'https://example.invalid/slackware64-15.0/\n' >> "$tmp/mirrors"
slackware_mirror_configured "$tmp/mirrors" || fail "single mirror"
printf 'https://example.invalid/another/\n' >> "$tmp/mirrors"
if slackware_mirror_configured "$tmp/mirrors"; then fail "multiple mirrors"; fi
mkdir "$tmp/pkgdb"
touch "$tmp/pkgdb/git-extra-1.0-x86_64-1"
if slackware_package_installed git "$tmp/pkgdb"; then fail "false prefix match"; fi
touch "$tmp/pkgdb/git-2.50-x86_64-1"
slackware_package_installed git "$tmp/pkgdb" || fail "exact package missing"
# slackpkg 15.0/current match the whole row with grep -w before
# reading field two. Exact selection must reject matches in other fields.
cat > "$tmp/catalog" <<'EOF'
slackware curl 8.0 x86_64 1 curl-8.0-x86_64-1 slackware/n txz
extra curl-helpers 1 noarch 1 curl-helpers-1-noarch-1 extra/curl txz
extra something 1 noarch 1 something-1-noarch-1 extra/curl txz
extra libsigc++2.0 1 noarch 1 libsigc++2.0-1-noarch-1 extra/l txz
extra libsigc++2x0 1 noarch 1 libsigc++2x0-1-noarch-1 extra/l txz
EOF
for package in curl libsigc++2.0; do
    pattern=$(slackware_package_pattern "$package")
    selected=$(grep -w -- "$pattern" "$tmp/catalog" | cut -f2 -d' ')
    [[ "$selected" == "$package" ]] || fail "imprecise slackpkg selection: $selected"
done
if slackware_package_pattern '-bad'; then fail "invalid package accepted"; fi
export HONEY_BADGER_DRY_RUN=0 HONEY_BADGER_SYSTEM_UPGRADE=0 HONEY_BADGER_ALLOW_THIRD_PARTY_REPOS=0
calls=0
code=0
hb_sudo() { calls=$((calls+1)); return "$code"; }
update_system
setup_sbopkg
[[ "$calls" == 0 ]] || fail "unapproved privileged operation"
export HONEY_BADGER_SYSTEM_UPGRADE=1
code=20
update_system || fail "no-upgrade status"
code=7
if update_system; then fail "failed upgrade accepted"; fi
export HONEY_BADGER_DISTRO=slackware HONEY_BADGER_RESUME=0
hb_phases_init minimal
bad_phase() { return 7; }
if hb_phase bad bad_phase; then fail "failed phase accepted"; fi
if hb_phase_done bad; then fail "failed phase checkpointed"; fi
hb_phase good true
hb_phase_done good || fail "successful phase not recorded"
export HONEY_BADGER_RESUME=1 HONEY_BADGER_ALLOW_THIRD_PARTY_REPOS=1
hb_phases_init minimal
if hb_phase_done good; then fail "changed authorization reused checkpoint"; fi
# A failed SBo install is not a completed Docker phase.
export HONEY_BADGER_RESUME=0 HONEY_BADGER_SYSTEM_UPGRADE=0
hb_phases_init developer
hb_slackware_tool() { return 0; }
command() { if [[ "$*" == "-v docker" ]]; then return 1; fi; builtin command "$@"; }
code=7
if hb_phase docker setup_docker_slackware; then fail "failed Docker install accepted"; fi
if hb_phase_done docker; then fail "failed Docker setup checkpointed"; fi
export HONEY_BADGER_ALLOW_THIRD_PARTY_REPOS=0
calls=0
hb_phase docker setup_docker_slackware
[[ "$calls" == 0 ]] || fail "unapproved Docker install attempted"
unset -f command hb_slackware_tool

# A fully equipped minimal installation needs neither metadata nor install-new.
export HONEY_BADGER_SYSTEM_UPGRADE=0 HONEY_BADGER_ALLOW_THIRD_PARTY_REPOS=0
export HONEY_BADGER_INSTALL_TYPE=minimal
slackware_installed() { [[ "$1" != ripgrep ]]; }
slackware_cached_package() { return 1; }
if slackware_needs_metadata; then fail "unnecessary metadata refresh"; fi
calls=0
install_packages_by_type
[[ "$calls" == 0 ]] || fail "unexpected package installation"
if grep -Eq 'slackware_pkg install-new|hb_sudo slackpkg install-new' distros/slackware/install-slackware.sh; then
    fail "unbounded install-new operation"
fi
echo "PASS: Slackware mirror, package identity, authorization, upgrade status and resume safety"
