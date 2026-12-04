#!/usr/bin/env bash
# Advanced Ratel Forge Script Verification
# Tests for runtime functionality, security, and potential issues

set -euo pipefail

readonly GREEN='\033[0;32m'
readonly RED='\033[0;31m'
readonly YELLOW='\033[0;33m'
readonly CYAN='\033[0;36m'
readonly NC='\033[0m'

PASSED_TESTS=0
FAILED_TESTS=0

log_test() {
    echo -e "${CYAN}[TEST]${NC} $1"
}

log_pass() {
    echo -e "${GREEN}[PASS]${NC} $1"
    PASSED_TESTS=$((PASSED_TESTS + 1))
}

log_fail() {
    echo -e "${RED}[FAIL]${NC} $1"
    FAILED_TESTS=$((FAILED_TESTS + 1))
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

# ── Security scanning ───────────────────────────────────────────────────────
test_security() {
    echo -e "\n=== SECURITY SCANNING ==="

    # S1: eval injection
    log_test "No eval usage in scripts"
    local eval_found=false
    for script in distros/*/install-*.sh lib/*.sh; do
        if grep -nE '^\s*eval\s' "$script" 2>/dev/null; then
            log_fail "eval found in $(basename "$script")"
            eval_found=true
        fi
    done
    if ! $eval_found; then
        log_pass "No eval injection vectors found"
    fi

    # S2: curl|bash pattern
    log_test "No curl|bash (download-and-execute) patterns"
    local curl_bash_found=false
    for script in distros/*/install-*.sh lib/*.sh; do
        if grep -nE 'curl.*\|\s*(sudo\s+)?bash|wget.*\|\s*(sudo\s+)?bash' "$script" 2>/dev/null; then
            log_fail "curl|bash found in $(basename "$script")"
            curl_bash_found=true
        fi
    done
    if ! $curl_bash_found; then
        log_pass "No curl|bash patterns found"
    fi

    # S3: World-writable temp files
    log_test "No insecure temp file usage"
    local insecure_tmp=false
    for script in distros/*/install-*.sh lib/*.sh; do
        # Flag: writing to /tmp with predictable names without mktemp
        if grep -nE '>/tmp/[a-zA-Z]' "$script" 2>/dev/null | grep -v 'LOG_FILE\|honeybadger-' >/dev/null 2>&1; then
            log_warn "Predictable /tmp file in $(basename "$script")"
            insecure_tmp=true
        fi
    done
    if ! $insecure_tmp; then
        log_pass "Temp files use mktemp or honeybadger- prefix"
    fi

    # S4: chmod 777
    log_test "No chmod 777 usage"
    local chmod_777=false
    for script in distros/*/install-*.sh lib/*.sh install.sh; do
        if grep -nE 'chmod\s+777' "$script" 2>/dev/null; then
            log_fail "chmod 777 in $(basename "$script")"
            chmod_777=true
        fi
    done
    if ! $chmod_777; then
        log_pass "No chmod 777 usage"
    fi

    # S5: Unverified downloads
    log_test "Downloads use verification (checksums, gpg, or https)"
    local unverified=false
    for script in distros/*/install-*.sh lib/*.sh; do
        if grep -nE 'curl.*http://' "$script" 2>/dev/null | grep -v '#' >/dev/null 2>&1; then
            log_warn "HTTP (non-HTTPS) download in $(basename "$script")"
            unverified=true
        fi
    done
    if ! $unverified; then
        log_pass "All downloads use HTTPS"
    fi

    # S6: sudo rm -rf /
    log_test "No dangerous recursive delete on root"
    local danger_rm=false
    for script in distros/*/install-*.sh lib/*.sh install.sh; do
        if grep -nE 'rm\s+(-rf|-fr)\s+/\s*$' "$script" 2>/dev/null; then
            log_fail "Dangerous rm -rf / in $(basename "$script")"
            danger_rm=true
        fi
    done
    if ! $danger_rm; then
        log_pass "No dangerous recursive deletes"
    fi
}

# ── Package name validation ─────────────────────────────────────────────────
test_package_names() {
    echo -e "\n=== PACKAGE NAME VALIDATION ==="

    log_test "Checking for common package name typos"
    local typos=(
        "\\<firefx\\>" "\\<chronium\\>" "\\<libreofice\\>" "\\<thunderbrd\\>"
        "\\<pytho\\>" "\\<nodjs\\>" "\\<vs-code\\>" "\\<vscoe\\>"
    )
    local found_typos=false
    for script in distros/*/install-*.sh; do
        for typo in "${typos[@]}"; do
            if grep -Eqi "$typo" "$script" 2>/dev/null; then
                log_fail "Possible typo in $(basename "$script"): $typo"
                found_typos=true
            fi
        done
    done
    if ! $found_typos; then
        log_pass "No common typos detected in package names"
    fi
}

# ── Sudo usage patterns ─────────────────────────────────────────────────────
test_sudo_usage() {
    echo -e "\n=== SUDO USAGE VALIDATION ==="

    log_test "Checking for unsafe sudo patterns"
    local unsafe_patterns=(
        "sudo[[:space:]].*rm[[:space:]].*-rf[[:space:]]+/$"
        "sudo[[:space:]].*chmod[[:space:]].*777"
        "sudo[[:space:]].*chown[[:space:]].*-R[[:space:]].* /$"
    )
    local found_unsafe=false
    for script in distros/*/install-*.sh lib/*.sh; do
        for pattern in "${unsafe_patterns[@]}"; do
            if grep -Eq "$pattern" "$script" 2>/dev/null; then
                log_fail "Unsafe sudo pattern in $(basename "$script")"
                found_unsafe=true
            fi
        done
    done
    if ! $found_unsafe; then
        log_pass "No unsafe sudo patterns detected"
    fi

    log_test "Distro scripts use hb_sudo wrapper"
    local using_hb_sudo=0
    for script in distros/*/install-*.sh; do
        if grep -q "hb_sudo" "$script"; then
            using_hb_sudo=$((using_hb_sudo + 1))
        fi
    done
    local total_distros
    total_distros=$(find distros/*/install-*.sh -maxdepth 0 2>/dev/null | wc -l | tr -d ' ')
    if [[ $using_hb_sudo -eq $total_distros ]]; then
        log_pass "All $total_distros distro scripts use hb_sudo wrapper"
    else
        log_fail "Only $using_hb_sudo/$total_distros distro scripts use hb_sudo"
    fi
}

# ── Service management ──────────────────────────────────────────────────────
test_service_management() {
    echo -e "\n=== SERVICE MANAGEMENT VALIDATION ==="

    log_test "Checking for service management in distro scripts"
    local has_service_mgmt=0
    for script in distros/*/install-*.sh; do
        if grep -q "systemctl\|sv\|rc\.d\|runit\|enable_runit" "$script"; then
            has_service_mgmt=$((has_service_mgmt + 1))
        fi
    done
    if [[ $has_service_mgmt -gt 0 ]]; then
        log_pass "$has_service_mgmt scripts manage services"
    else
        log_warn "No scripts manage services"
    fi
}

# ── Environment variable handling ────────────────────────────────────────────
test_environment_handling() {
    echo -e "\n=== ENVIRONMENT VARIABLE HANDLING ==="

    log_test "Checking for default value handling"
    local scripts_with_defaults=0
    for script in distros/*/install-*.sh lib/*.sh; do
        if grep -q '\${.*:-.*}' "$script"; then
            scripts_with_defaults=$((scripts_with_defaults + 1))
        fi
    done
    if [[ $scripts_with_defaults -gt 0 ]]; then
        log_pass "$scripts_with_defaults scripts use parameter expansion with defaults"
    else
        log_warn "No scripts use parameter expansion with defaults"
    fi
}

# ── Error handling robustness ────────────────────────────────────────────────
test_error_robustness() {
    echo -e "\n=== ERROR HANDLING ROBUSTNESS ==="

    log_test "Checking for command existence verification"
    local scripts_checking_commands=0
    for script in distros/*/install-*.sh lib/*.sh; do
        if grep -q "command -v" "$script"; then
            scripts_checking_commands=$((scripts_checking_commands + 1))
        fi
    done
    if [[ $scripts_checking_commands -gt 0 ]]; then
        log_pass "$scripts_checking_commands scripts verify command existence"
    else
        log_fail "No scripts verify command existence before use"
    fi

    log_test "Checking for trap handlers"
    local scripts_with_trap=0
    for script in distros/*/install-*.sh install.sh lib/*.sh; do
        if grep -q "trap " "$script"; then
            scripts_with_trap=$((scripts_with_trap + 1))
        fi
    done
    if [[ $scripts_with_trap -gt 0 ]]; then
        log_pass "$scripts_with_trap scripts have trap handlers"
    else
        log_warn "No scripts have trap handlers"
    fi

    log_test "Shared library has signal trap (INT/TERM)"
    if grep -qE "trap.*INT|trap.*TERM" lib/*.sh; then
        log_pass "shared library traps INT/TERM signals"
    else
        log_fail "shared library missing INT/TERM signal traps"
    fi
}

# ── File operations safety ───────────────────────────────────────────────────
test_file_operations() {
    echo -e "\n=== FILE OPERATIONS SAFETY ==="

    log_test "Checking for file existence verification"
    local scripts_checking_files=0
    for script in distros/*/install-*.sh lib/*.sh; do
        if grep -q '\[\[.*-f.*\]\]\|\[\[.*-d.*\]\]' "$script"; then
            scripts_checking_files=$((scripts_checking_files + 1))
        fi
    done
    if [[ $scripts_checking_files -gt 0 ]]; then
        log_pass "$scripts_checking_files scripts verify file/directory existence"
    else
        log_fail "No scripts verify file/directory existence"
    fi
}

# ── Installation type completeness ───────────────────────────────────────────
test_installation_completeness() {
    echo -e "\n=== INSTALLATION TYPE COMPLETENESS ==="

    local install_types=("full" "developer" "apps" "minimal")
    for install_type in "${install_types[@]}"; do
        log_test "Checking $install_type installation type support"
        local scripts_supporting=0
        for script in distros/*/install-*.sh; do
            if grep -q "\"$install_type\"" "$script"; then
                scripts_supporting=$((scripts_supporting + 1))
            fi
        done
        local total_distros
        total_distros=$(find distros/*/install-*.sh -maxdepth 0 2>/dev/null | wc -l | tr -d ' ')
        if [[ $scripts_supporting -eq $total_distros ]]; then
            log_pass "All $total_distros scripts support '$install_type'"
        elif [[ $scripts_supporting -gt 0 ]]; then
            log_warn "$scripts_supporting/$total_distros scripts support '$install_type'"
            log_fail "Not all scripts support '$install_type' type"
        else
            log_fail "No scripts support '$install_type' type"
        fi
    done
}

# ── JSON output support ─────────────────────────────────────────────────────
test_json_output() {
    echo -e "\n=== JSON OUTPUT SUPPORT ==="

    log_test "Distro scripts use JSON output functions"
    local json_support=0
    for script in distros/*/install-*.sh; do
        if grep -q "hb_json_init\|hb_json_write" "$script"; then
            json_support=$((json_support + 1))
        fi
    done
    local total_distros
    total_distros=$(find distros/*/install-*.sh -maxdepth 0 2>/dev/null | wc -l | tr -d ' ')
    if [[ $json_support -eq $total_distros ]]; then
        log_pass "All $total_distros distro scripts support JSON output"
    else
        log_fail "Only $json_support/$total_distros distro scripts support JSON output"
    fi
}

# ── Config backup & temp file registration ───────────────────────────────────
test_backup_and_temp_registration() {
    echo -e "\n=== BACKUP & TEMP FILE REGISTRATION ==="

    log_test "Shared library has hb_backup_file function"
    if grep -qE "^hb_backup_file\(\)" lib/*.sh; then
        log_pass "hb_backup_file is defined"
    else
        log_fail "hb_backup_file is not defined"
    fi

    log_test "Shared library has hb_register_temp function"
    if grep -qE "^hb_register_temp\(\)" lib/*.sh; then
        log_pass "hb_register_temp is defined"
    else
        log_fail "hb_register_temp is not defined"
    fi

    log_test "Distro scripts use hb_register_temp for temp files"
    local reg_count=0
    for script in distros/*/install-*.sh; do
        if grep -q "hb_register_temp" "$script"; then
            reg_count=$((reg_count + 1))
        fi
    done
    if [[ $reg_count -gt 0 ]]; then
        log_pass "$reg_count distro scripts register temp files"
    else
        log_warn "No distro scripts register temp files"
    fi

    log_test "Distro scripts never modify login or session configuration"
    if grep -qE '/etc/inittab|\.xinitrc|graphical\.target|lightdm|display-manager' \
        distros/*/install-*.sh 2>/dev/null; then
        log_fail "A provisioner modifies login or session configuration"
    else
        log_pass "No login or session configuration is modified"
    fi
}

# ── Apt source reconciliation ───────────────────────────────────────────────
# VS Code ships its own deb822 vscode.sources. Writing a legacy vscode.list
# alongside it makes every apt call fail with
# "Conflicting values set for option Signed-By regarding source ...".
test_apt_source_reconciliation() {
    echo -e "\n=== APT SOURCE RECONCILIATION ==="

    local apt_dir
    apt_dir="$(mktemp -d)"

    run_vscode_repo_helper() {
        # shellcheck source=/dev/null
        source distros/debian/install-debian.sh
        # Tests operate on disposable fixtures, never invoke real sudo.
        hb_sudo() { "$@"; }
        hb_repo_recorded() { return 1; }
        hb_repo_forget() { return 0; }
        _hb_add_vscode_repository "$apt_dir"
    }

    reset_apt_dir() {
        rm -rf "${apt_dir:?}"/* 2>/dev/null || true
        mkdir -p "$apt_dir/sources.list.d" "$apt_dir/trusted.gpg.d"
        : > "$apt_dir/sources.list"
    }

    log_test "Duplicate VS Code sources are collapsed to one"
    reset_apt_dir
    cat > "$apt_dir/sources.list.d/vscode.sources" <<'EOF'
Types: deb
URIs: https://packages.microsoft.com/repos/code
Suites: stable
Components: main
Signed-By: /usr/share/keyrings/microsoft.gpg
EOF
    echo 'deb [arch=amd64,arm64,armhf signed-by=/etc/apt/keyrings/packages.microsoft.gpg] https://packages.microsoft.com/repos/code stable main' \
        > "$apt_dir/sources.list.d/vscode.list"
    echo 'deb [signed-by=/k] https://cli.github.com/packages stable main' > "$apt_dir/sources.list.d/github-cli.list"

    if ( run_vscode_repo_helper ) >/dev/null 2>&1 \
        && [[ ! -e "$apt_dir/sources.list.d/vscode.list" ]] \
        && [[ -f "$apt_dir/sources.list.d/vscode.sources" ]] \
        && [[ -f "$apt_dir/sources.list.d/github-cli.list" ]] \
        && [[ $(grep -rl 'packages\.microsoft\.com/repos/code' "$apt_dir" | wc -l) -eq 1 ]]; then
        log_pass "Conflicting legacy source removed, deb822 source kept"
    else
        log_fail "Duplicate VS Code source definitions were not reconciled"
    fi

    log_test "An existing VS Code source is never duplicated"
    reset_apt_dir
    echo 'deb [signed-by=/k] https://packages.microsoft.com/repos/code stable main' > "$apt_dir/sources.list"
    if ( run_vscode_repo_helper ) >/dev/null 2>&1 \
        && [[ ! -e "$apt_dir/sources.list.d/vscode.list" ]] \
        && [[ -f "$apt_dir/sources.list" ]]; then
        log_pass "Existing source definition reused"
    else
        log_fail "Existing VS Code source definition was duplicated"
    fi

    log_test "The system sources.list is never deleted"
    reset_apt_dir
    printf 'deb http://deb.debian.org/debian trixie main\n%s\n' \
        'deb [signed-by=/k] https://packages.microsoft.com/repos/code stable main' > "$apt_dir/sources.list"
    echo 'deb [signed-by=/etc/apt/keyrings/packages.microsoft.gpg] https://packages.microsoft.com/repos/code stable main' \
        > "$apt_dir/sources.list.d/vscode.list"
    cat > "$apt_dir/sources.list.d/vscode.sources" <<'EOF'
Types: deb
URIs: https://packages.microsoft.com/repos/code
Suites: stable
Components: main
Signed-By: /usr/share/keyrings/microsoft.gpg
EOF
    if ( run_vscode_repo_helper ) >/dev/null 2>&1 \
        && grep -q 'deb.debian.org' "$apt_dir/sources.list" \
        && [[ ! -e "$apt_dir/sources.list.d/vscode.list" ]] \
        && [[ -f "$apt_dir/sources.list.d/vscode.sources" ]]; then
        log_pass "Only the installer's own vscode.list is reconciled away"
    else
        log_fail "Reconciliation removed files it does not own"
    fi

    log_test "A sole legacy VS Code source is retained"
    reset_apt_dir
    echo 'deb [signed-by=/etc/apt/keyrings/packages.microsoft.gpg] https://packages.microsoft.com/repos/code stable main' > "$apt_dir/sources.list.d/vscode.list"
    if ( run_vscode_repo_helper ) >/dev/null 2>&1 && [[ -f "$apt_dir/sources.list.d/vscode.list" ]]; then
        log_pass "Sole legacy source retained"
    else
        log_fail "Sole source removed"
    fi

    log_test "Mixed legacy source files are not deleted"
    echo 'deb https://example.invalid/repo stable main' >> "$apt_dir/sources.list.d/vscode.list"
    echo 'URIs: https://packages.microsoft.com/repos/code' > "$apt_dir/sources.list.d/vscode.sources"
    if ( run_vscode_repo_helper ) >/dev/null 2>&1 && grep -q 'example.invalid' "$apt_dir/sources.list.d/vscode.list"; then
        log_pass "Mixed source retained"
    else
        log_fail "Mixed source removed"
    fi

    log_test "A symlinked source file is never treated as ours"
    reset_apt_dir
    printf 'deb [signed-by=/etc/apt/keyrings/packages.microsoft.gpg] https://packages.microsoft.com/repos/code stable main\n' \
        > "$apt_dir/real-vscode.list"
    ln -s ../real-vscode.list "$apt_dir/sources.list.d/vscode.list"
    cat > "$apt_dir/sources.list.d/vscode.sources" <<'EOF'
Types: deb
URIs: https://packages.microsoft.com/repos/code
Suites: stable
Components: main
Signed-By: /usr/share/keyrings/microsoft.gpg
EOF
    if ( run_vscode_repo_helper ) >/dev/null 2>&1 \
        && [[ -L "$apt_dir/sources.list.d/vscode.list" ]] \
        && [[ -f "$apt_dir/real-vscode.list" ]]; then
        log_pass "Symlinks are left alone"
    else
        log_fail "A symlinked source was removed or followed"
    fi

    log_test "Apt keyrings are installed world-readable"
    if grep -Eq 'install -m 0644|chmod 0644' distros/debian/install-debian.sh \
        && ! grep -qE 'hb_sudo cp "[^"]*" /usr/share/keyrings/' distros/debian/install-debian.sh; then
        log_pass "Keyrings are readable by the _apt user"
    else
        log_fail "A keyring may keep mktemp's 0600 mode and break apt"
    fi

    log_test "Third-party repositories require explicit authorization"
    if ( source distros/debian/install-debian.sh
         HONEY_BADGER_NONINTERACTIVE=1
         HONEY_BADGER_ALLOW_THIRD_PARTY_REPOS=0
         ! _hb_third_party_repos_authorized ) >/dev/null 2>&1 \
        && ( source distros/debian/install-debian.sh
             HONEY_BADGER_ALLOW_THIRD_PARTY_REPOS=1
             _hb_third_party_repos_authorized ) >/dev/null 2>&1; then
        log_pass "Third-party repositories are opt-in"
    else
        log_fail "Repository authorization gate did not behave as expected"
    fi

    log_test "A signing key without a pinned fingerprint is refused"
    local fake_key="$apt_dir/fake-key.asc" key_out=""
    printf -- '-----BEGIN PGP PUBLIC KEY BLOCK-----\n\ninvalid\n-----END PGP PUBLIC KEY BLOCK-----\n' \
        > "$fake_key"
    key_out=$( ( source distros/debian/install-debian.sh
        unset HONEY_BADGER_VSCODE_KEY_FINGERPRINT HONEY_BADGER_ALLOW_UNVERIFIED_KEYS
        _hb_key_is_trusted vscode "$fake_key" && echo TRUSTED || echo UNTRUSTED ) 2>&1 || true)
    if [[ "$key_out" == *"UNTRUSTED"* \
          && "$key_out" == *"no published signing-key fingerprint"* ]]; then
        log_pass "An unverified signing key is skipped, not trusted"
    else
        log_fail "An unverified signing key was accepted: $key_out"
    fi

    log_test "Signing-key verification fails closed on unreadable key material"
    if command -v gpg >/dev/null 2>&1; then
        if ( source lib/common.sh
             hb_verify_keyring_fingerprint "$fake_key" "0123456789ABCDEF0123456789ABCDEF01234567" ) \
            >/dev/null 2>&1; then
            log_fail "Verification accepted a file with no usable key"
        else
            log_pass "Verification rejects a file with no matching key"
        fi
    else
        log_warn "gpg is unavailable; skipping fingerprint verification test"
    fi

    log_test "Fingerprint verification accepts the primary key, not a subkey"
    if command -v gpg >/dev/null 2>&1; then
        local gnupg key_file primary subkey
        gnupg="$(mktemp -d)"
        key_file="$apt_dir/test-key.asc"
        if GNUPGHOME="$gnupg" gpg --batch --quiet --pinentry-mode loopback \
            --passphrase '' --quick-gen-key "Ratel Test <ratel-test@example.invalid>" \
            default default never >/dev/null 2>&1; then
            mapfile -t _fprs < <(GNUPGHOME="$gnupg" gpg --batch --with-colons --list-keys 2>/dev/null |
                awk -F: '$1 == "fpr" { print $10 }')
            primary="${_fprs[0]:-}"
            subkey="${_fprs[1]:-}"
            GNUPGHOME="$gnupg" gpg --batch --armor --export > "$key_file" 2>/dev/null
            if [[ -n "$primary" && -n "$subkey" ]] \
                && ( source lib/common.sh
                     hb_verify_keyring_fingerprint "$key_file" "$primary" ) >/dev/null 2>&1 \
                && ! ( source lib/common.sh
                       hb_verify_keyring_fingerprint "$key_file" "$subkey" ) >/dev/null 2>&1; then
                log_pass "Only the primary key fingerprint is trusted"
            else
                log_fail "A subkey fingerprint satisfied primary-key verification"
            fi
        else
            log_warn "Could not generate a temporary key; skipping primary-fingerprint test"
        fi
        rm -rf "$gnupg"
    else
        log_warn "gpg is unavailable; skipping primary-fingerprint test"
    fi

    rm -rf "$apt_dir"
}

# ── State-file and uninstall safety ─────────────────────────────────────────
# Privileged state must not live at a predictable shared path, and uninstall
# must never delete work the user did after installing.
test_state_and_uninstall_safety() {
    echo -e "\n=== STATE FILE AND UNINSTALL SAFETY ==="

    local sandbox
    sandbox="$(mktemp -d)"
    mkdir -p "$sandbox/.config/bat"

    log_test "Runtime state lives under the user's home, not /tmp"
    rm -f /tmp/honeybadger-install.lock 2>/dev/null || true
    if ( HOME="$sandbox"; source lib/common.sh
         hb_acquire_lock; hb_release_lock ) >/dev/null 2>&1 \
        && [[ -f "$sandbox/.local/share/honey-badger/install.lock" ]] \
        && [[ ! -e /tmp/honeybadger-install.lock ]]; then
        log_pass "Lock file is user-scoped"
    else
        log_fail "Lock file is still created at a predictable /tmp path"
    fi

    log_test "Dry run creates no lock or checkpoint under HOME"
    local dry_home="$sandbox/dry-home"
    mkdir -p "$dry_home"
    if ( HOME="$dry_home"; export HONEY_BADGER_ROOT="$PWD" HONEY_BADGER_DRY_RUN=1
         source lib/common.sh >/dev/null 2>&1
         hb_acquire_lock
         _hb_save_checkpoint ) >/dev/null 2>&1 \
        && [[ ! -e "$dry_home/.local/share/honey-badger" ]]; then
        log_pass "Dry run leaves the user's home untouched"
    else
        log_fail "Dry run created runtime state under HOME"
    fi

    log_test "The JSON summary does not follow symlinks"
    printf 'PRECIOUS\n' > "$sandbox/victim.txt"
    ln -sf "$sandbox/victim.txt" "$sandbox/summary.json"
    if ( HOME="$sandbox"; export HONEY_BADGER_ROOT="$PWD"
         source lib/common.sh >/dev/null 2>&1
         hb_json_init; hb_json_write "$sandbox/summary.json" ) >/dev/null 2>&1 \
        && [[ "$(cat "$sandbox/victim.txt")" == "PRECIOUS" ]] \
        && [[ ! -L "$sandbox/summary.json" ]]; then
        log_pass "Summary write replaces the link instead of its target"
    else
        log_fail "Summary write followed a symlink"
    fi

    log_test "Uninstall preserves files edited after installation"
    printf 'ORIGINAL\n' > "$sandbox/.config/bat/config"
    cp "$sandbox/.config/bat/config" "$sandbox/.config/bat/config.hb-backup"
    printf '# Managed by Ratel Forge\n--theme=TwoDark\n' > "$sandbox/.config/bat/config"
    printf '# my tweaks\n--paging=never\n' > "$sandbox/.config/bat/config"
    ( HOME="$sandbox"; bash uninstall.sh <<< "y" ) >/dev/null 2>&1
    if grep -q 'my tweaks' "$sandbox/.config/bat/config"; then
        log_pass "Edited configuration survives uninstall"
    else
        log_fail "Uninstall overwrote user edits"
    fi

    log_test "Uninstall restores an untouched managed file"
    printf 'ORIGINAL2\n' > "$sandbox/.config/ripgrep-config"
    mkdir -p "$sandbox/.config/ripgrep"
    printf 'ORIGINAL2\n' > "$sandbox/.config/ripgrep/config"
    cp "$sandbox/.config/ripgrep/config" "$sandbox/.config/ripgrep/config.hb-backup"
    printf '# Managed by Ratel Forge\n--smart-case\n' > "$sandbox/.config/ripgrep/config"
    ( HOME="$sandbox"; bash uninstall.sh <<< "y" ) >/dev/null 2>&1
    if [[ "$(cat "$sandbox/.config/ripgrep/config" 2>/dev/null)" == "ORIGINAL2" ]]; then
        log_pass "Managed file is restored from its backup"
    else
        log_fail "Managed file was not restored"
    fi

    digest_of() {
        if command -v sha256sum >/dev/null 2>&1; then
            sha256sum "$1" | awk '{print $1}'
        elif command -v shasum >/dev/null 2>&1; then
            shasum -a 256 "$1" | awk '{print $1}'
        else
            openssl dgst -sha256 "$1" | awk '{print $NF}'
        fi
    }

    log_test "Uninstall preserves a marker-bearing file the user edited"
    local managed="$sandbox/.config/bat/config" managed_digest
    mkdir -p "$sandbox/.local/share/honey-badger" "$sandbox/.config/bat"
    printf 'ORIGINAL\n' > "$managed"
    cp "$managed" "$managed.hb-backup"
    printf '# Managed by Ratel Forge\n--theme=TwoDark\n' > "$managed"
    managed_digest="$(digest_of "$managed")"
    printf 'FILE:%s:%s\n' "$managed_digest" "$managed" \
        > "$sandbox/.local/share/honey-badger/rollback-manifest"
    printf '# Managed by Ratel Forge\n--theme=TwoDark\n# my tweak\n' > "$managed"
    ( HOME="$sandbox"; bash uninstall.sh <<< "y" ) >/dev/null 2>&1
    if grep -q 'my tweak' "$managed" && [[ -f "$managed.hb-backup" ]]; then
        log_pass "Recorded digest protects user edits"
    else
        log_fail "Uninstall overwrote a file edited after install"
    fi

    log_test "Uninstall removes an unmodified file whose digest matches"
    rm -f "$managed" "$managed.hb-backup"
    printf '# Managed by Ratel Forge\n--theme=TwoDark\n' > "$managed"
    managed_digest="$(digest_of "$managed")"
    mkdir -p "$sandbox/.local/share/honey-badger"
    printf 'FILE:%s:%s\n' "$managed_digest" "$managed" \
        > "$sandbox/.local/share/honey-badger/rollback-manifest"
    ( HOME="$sandbox"; bash uninstall.sh <<< "y" ) >/dev/null 2>&1
    if [[ ! -e "$managed" ]]; then
        log_pass "Matching digest is removed"
    else
        log_fail "Unmodified managed file was left behind"
    fi

    log_test "Legacy manifest entries without a digest still work"
    rm -f "$managed"
    printf 'ORIGINAL3\n' > "$managed"
    cp "$managed" "$managed.hb-backup"
    printf '# Managed by Ratel Forge\n--theme=TwoDark\n' > "$managed"
    mkdir -p "$sandbox/.local/share/honey-badger"
    printf 'FILE:%s\n' "$managed" \
        > "$sandbox/.local/share/honey-badger/rollback-manifest"
    ( HOME="$sandbox"; bash uninstall.sh <<< "y" ) >/dev/null 2>&1
    if [[ "$(cat "$managed" 2>/dev/null)" == "ORIGINAL3" ]]; then
        log_pass "Pre-digest manifests restore their backup"
    else
        log_fail "Legacy manifest entry was not restored"
    fi
    rm -rf "$sandbox/.local/share/honey-badger"

    log_test "Uninstall without terminal input exits cleanly"
    local status=0
    ( HOME="$sandbox"; bash uninstall.sh </dev/null ) >/dev/null 2>&1 || status=$?
    if [[ $status -eq 0 ]]; then
        log_pass "EOF on the confirmation prompt cancels with status 0"
    else
        log_fail "Uninstall aborted with status $status when stdin was closed"
    fi

    log_test "The Debian provisioner does not execute downloaded scripts"
    if ! grep -q 'hb_sudo bash "\$node_setup"' distros/debian/install-debian.sh \
        && grep -q 'deb.nodesource.com/gpgkey' distros/debian/install-debian.sh \
        && grep -q 'node_%s.x nodistro' distros/debian/install-debian.sh; then
        log_pass "NodeSource is configured as a signed apt repository"
    else
        log_fail "A downloaded script is still executed as root"
    fi

    rm -rf "$sandbox"
}

# ── Provisioning resilience ─────────────────────────────────────────────────
# Defects found by running the installer in a real container, kept fixed.
test_provisioning_resilience() {
    echo -e "\n=== PROVISIONING RESILIENCE ==="

    log_test "systemd is only used when it is actually running"
    if ( source lib/common.sh
         HB_SYSTEMD_RUNTIME_DIR="${TMPDIR:-/tmp}/rf-absent-systemd-runtime"
         ! hb_systemd_running ) >/dev/null 2>&1; then
        log_pass "A host without a systemd runtime directory is detected"
    else
        log_fail "systemd was reported as running without its runtime directory"
    fi
    if ( source lib/common.sh
         HB_SYSTEMD_RUNTIME_DIR="$PWD"
         hb_systemd_running ) >/dev/null 2>&1; then
        log_pass "A present systemd runtime directory is detected"
    else
        log_fail "A running systemd runtime directory was not detected"
    fi
    if grep -q 'hb_systemd_running' lib/common.sh \
        && grep -q 'systemd is not running here' lib/common.sh; then
        log_pass "Service management guards against a missing init system"
    else
        log_fail "Service management still assumes a running systemd"
    fi

    log_test "A package group with nothing available is reported as an error"
    local zypper_errors
    zypper_errors="$(
        source lib/common.sh
        log_info() { :; }
        log_warning() { :; }
        hb_next_step() { :; }
        hb_outcome() { :; }
        hb_component_allowed() { return 0; }
        rpm() { return 1; }
        zypper() { return 1; }
        eval "$(awk '/^install_zypper_packages\(\)/,/^}/' distros/opensuse/install-opensuse.sh)"
        _HB_JSON_ERRORS=()
        packages=(git curl)
        install_zypper_packages packages "base"
        printf '%s' "${_HB_JSON_ERRORS[*]:-}"
    )"
    if [[ "$zypper_errors" == *"No base packages"* ]]; then
        log_pass "Unavailable packages are recorded instead of claimed installed"
    else
        log_fail "A package group with nothing available still reports success"
    fi

    log_test "A Docker service failure is reported, not fatal"
    local docker_body
    docker_body="$(awk '/^setup_docker\(\)/,/^}/' lib/common.sh)"
    if [[ "$docker_body" == *"hb_json_add_error"* && "$docker_body" != *"Docker service start failed"*"return 1"* ]]; then
        log_pass "Docker service problems are recorded without aborting"
    else
        log_fail "A Docker service problem still aborts provisioning"
    fi

    log_test "Virtual packages without a candidate are skipped"
    if grep -q 'apt-cache policy' distros/debian/install-debian.sh \
        && grep -q '(none)' distros/debian/install-debian.sh; then
        log_pass "Availability is decided by the installation candidate"
    else
        log_fail "Availability still trusts apt-cache show"
    fi
    if grep -qx 'default-mysql-client' config/packages/debian.conf \
        && ! grep -qx 'mysql-client' config/packages/debian.conf; then
        log_pass "Debian uses the real MySQL client package"
    else
        log_fail "Debian manifest still names the virtual mysql-client package"
    fi

    log_test "One bad package does not sink the whole batch"
    if grep -q 'retrying individually' distros/debian/install-debian.sh \
        && grep -q 'packages failed:' distros/debian/install-debian.sh; then
        log_pass "Failed batches fall back to per-package installs"
    else
        log_fail "A single bad package can still abort the batch"
    fi

    log_test "Python setup respects PEP 668"
    local python_body
    python_body="$(awk '/^setup_python_dev\(\)/,/^}/' lib/common.sh)"
    if [[ "$python_body" == *"EXTERNALLY-MANAGED"* ]] \
        && [[ "$python_body" != *"pip install --user --disable-pip-version-check --upgrade pip"* ]] \
        && [[ "$python_body" == *"hb_pkg_install pipx"* ]]; then
        log_pass "pip and pipx come from distribution packages when managed"
    else
        log_fail "Python setup still upgrades pip in an externally managed environment"
    fi

    rm -rf /tmp/rf-resilience-$$
}

# ── Managed repository registry ─────────────────────────────────────────────
test_repository_registry() {
    echo -e "\n=== MANAGED REPOSITORY REGISTRY ==="

    local sandbox
    sandbox="$(mktemp -d)"

    log_test "Recording a repository writes a complete row"
    ( export HOME="$sandbox" HONEY_BADGER_ROOT="$PWD"
      source lib/common.sh >/dev/null 2>&1
      hb_repo_record "Vendor" "https://example.invalid/repo" "debian-bookworm" \
          "0123456789ABCDEF0123456789ABCDEF01234567" "fingerprint" \
          "/etc/apt/sources.list.d/vendor.list" "/etc/apt/keyrings/vendor.gpg" ) >/dev/null 2>&1
    local registry="$sandbox/.local/share/honey-badger/repositories.tsv"
    if [[ -f "$registry" ]] \
        && awk -F'\t' '$1 == "Vendor" && $2 == "https://example.invalid/repo" \
                          && $3 == "debian-bookworm" && $4 ~ /^0123456789/ \
                          && $5 == "fingerprint" && $9 == "ratelforge" { found = 1 }
                        END { exit !found }' "$registry"; then
        log_pass "Registry row records publisher, URL, key, and ownership"
    else
        log_fail "Registry row was incomplete: $(cat "$registry" 2>/dev/null)"
    fi

    log_test "Ownership is answered by the registry, not the filename"
    if ( export HOME="$sandbox" HONEY_BADGER_ROOT="$PWD"
         source lib/common.sh >/dev/null 2>&1
         hb_repo_recorded /etc/apt/sources.list.d/vendor.list &&
         ! hb_repo_recorded /etc/apt/sources.list.d/somebody-else.list ) >/dev/null 2>&1; then
        log_pass "Only recorded sources are treated as owned"
    else
        log_fail "Ownership detection did not follow the registry"
    fi

    log_test "Re-recording a source does not duplicate it"
    ( export HOME="$sandbox" HONEY_BADGER_ROOT="$PWD"
      source lib/common.sh >/dev/null 2>&1
      hb_repo_record "Vendor" "https://example.invalid/repo" "debian-bookworm" \
          "-" "none" "/etc/apt/sources.list.d/vendor.list" "/etc/apt/keyrings/vendor.gpg" ) >/dev/null 2>&1
    local rows
    rows="$(awk -F'\t' '$6 == "/etc/apt/sources.list.d/vendor.list"' "$registry" | wc -l | tr -d ' ')"
    if [[ "$rows" == "1" ]]; then
        log_pass "Registry keeps one row per source file"
    else
        log_fail "Registry holds $rows rows for one source file"
    fi

    log_test "A repository outside /etc/apt is never removed by uninstall"
    mkdir -p "$sandbox/etc/opt/vendor" "$sandbox/.local/share/honey-badger"
    printf 'not an apt source\n' > "$sandbox/etc/opt/vendor/repo.list"
    printf '# header\nvendor\thttps://example.invalid/repo\tdebian\t-\tnone\t%s\t-\t2026-01-01T00:00:00Z\tratelforge\n' \
        "$sandbox/etc/opt/vendor/repo.list" > "$registry"
    ( HOME="$sandbox"; bash uninstall.sh <<< "y" ) >/dev/null 2>&1
    if [[ -f "$sandbox/etc/opt/vendor/repo.list" ]]; then
        log_pass "Unexpected repository paths are left alone"
    else
        log_fail "Uninstall removed a path outside /etc/apt"
    fi

    log_test "Uninstall validates registry paths and content before deleting"
    if grep -q '_path_under "$source_file" /etc/apt/sources.list.d' uninstall.sh \
        && grep -q '_source_matches_record "$source_file"' uninstall.sh \
        && ! grep -q '/etc/apt/\*)' uninstall.sh; then
        log_pass "Registry entries are re-validated as apt sources"
    else
        log_fail "Uninstall still trusts arbitrary registry paths"
    fi

    log_test "A registry write failure is reported, not fatal"
    local bad_home="$sandbox/write-failure-home"
    mkdir -p "$bad_home/.local/share"
    : > "$bad_home/.local/share/honey-badger"
    if ( HOME="$bad_home"; HONEY_BADGER_ROOT="$PWD"
         source lib/common.sh >/dev/null 2>&1
         source distros/debian/install-debian.sh >/dev/null 2>&1
         hb_json_init
         _hb_record_repository "Vendor" "https://example.invalid/repo" \
             "/etc/apt/sources.list.d/vendor.list" "/etc/apt/keyrings/vendor.gpg" "fingerprint"
         (( ${#_HB_JSON_ERRORS[@]} > 0 )) ) >/dev/null 2>&1; then
        log_pass "Registry write failure is recorded without aborting"
    else
        log_fail "Registry write failure aborted provisioning or went unrecorded"
    fi

    log_test "System upgrades and docker group changes require authorization"
    local no_upgrade with_upgrade
    no_upgrade=$( ( source distros/debian/install-debian.sh
        hb_sudo() { printf 'SUDO:%s\n' "$*"; }
        HONEY_BADGER_SYSTEM_UPGRADE=0
        update_system ) 2>/dev/null || true)
    with_upgrade=$( ( source distros/debian/install-debian.sh
        hb_sudo() { printf 'SUDO:%s\n' "$*"; }
        HONEY_BADGER_SYSTEM_UPGRADE=1
        update_system ) 2>/dev/null || true)
    if [[ "$no_upgrade" != *"apt upgrade"* && "$with_upgrade" == *"apt upgrade"* ]] \
        && grep -q 'HONEY_BADGER_ALLOW_DOCKER_GROUP:-0' lib/common.sh; then
        log_pass "Consequential package and group changes are opt-in"
    else
        log_fail "An upgrade or group change is not authorization-gated"
    fi

    log_test "Uninstall processes the registry and the doctor reports it"
    local out
    out=$(HOME="$sandbox" bash assets/honey-badger-doctor --json 2>&1 || true)
    if [[ -n "$out" ]]; then
        log_pass "Doctor runs with a registry present"
    else
        log_fail "Doctor produced no output"
    fi

    rm -rf "$sandbox"
}

# ── Managed-file drift reporting ────────────────────────────────────────────
test_managed_file_drift() {
    echo -e "\n=== MANAGED FILE DRIFT ==="

    local sandbox
    sandbox="$(mktemp -d)"
    mkdir -p "$sandbox/.local/share/honey-badger"

    digest_of() {
        if command -v sha256sum >/dev/null 2>&1; then
            sha256sum "$1" | awk '{print $1}'
        elif command -v shasum >/dev/null 2>&1; then
            shasum -a 256 "$1" | awk '{print $1}'
        else
            openssl dgst -sha256 "$1" | awk '{print $NF}'
        fi
    }

    local managed="$sandbox/managed.conf"
    printf '# Managed by Ratel Forge\nv1\n' > "$managed"
    local digest
    digest="$(digest_of "$managed")"
    printf 'FILE:%s:%s\n' "$digest" "$managed" \
        > "$sandbox/.local/share/honey-badger/rollback-manifest"

    log_test "Doctor accepts an unmodified managed file"
    local out
    out=$(HOME="$sandbox" bash assets/honey-badger-doctor --json 2>&1 || true)
    if [[ "$out" == *"Managed files match what Ratel Forge installed"* ]]; then
        log_pass "Unmodified managed file is reported as matching"
    else
        log_fail "Doctor did not confirm the managed file"
    fi

    log_test "Doctor reports a managed file changed after installation"
    printf '# Managed by Ratel Forge\nv2 user edit\n' > "$managed"
    out=$(HOME="$sandbox" bash assets/honey-badger-doctor --json 2>&1 || true)
    if [[ "$out" == *"managed file(s) changed since installation"* ]]; then
        log_pass "Drift is reported as a warning"
    else
        log_fail "Doctor did not report managed-file drift"
    fi

    log_test "Doctor reports a missing managed file"
    rm -f "$managed"
    out=$(HOME="$sandbox" bash assets/honey-badger-doctor --json 2>&1 || true)
    if [[ "$out" == *"managed file(s) are missing"* ]]; then
        log_pass "Missing managed files are reported"
    else
        log_fail "Doctor did not report a missing managed file"
    fi

    rm -rf "$sandbox"
}

# ── Color and verbosity control ──────────────────────────────────────────────
test_color_verbosity() {
    echo -e "\n=== COLOR & VERBOSITY CONTROL ==="

    log_test "Shared library supports NO_COLOR"
    if grep -q "NO_COLOR" lib/*.sh; then
        log_pass "shared library supports NO_COLOR standard"
    else
        log_fail "shared library missing NO_COLOR support"
    fi

    log_test "install.sh supports --no-color flag"
    if grep -q "\-\-no-color" install.sh; then
        log_pass "install.sh handles --no-color"
    else
        log_fail "install.sh missing --no-color flag"
    fi

    log_test "install.sh supports --verbose and --quiet flags"
    if grep -q "\-\-verbose" install.sh && grep -q "\-\-quiet" install.sh; then
        log_pass "install.sh handles --verbose and --quiet"
    else
        log_fail "install.sh missing verbosity flags"
    fi

    log_test "install.sh supports --help flag"
    if grep -q "\-\-help" install.sh; then
        log_pass "install.sh handles --help"
    else
        log_fail "install.sh missing --help flag"
    fi
}

# Main test runner
run_advanced_tests() {
    echo "🦡 Advanced Ratel Forge Script Verification"
    echo "==============================================="

    test_security
    test_package_names
    test_sudo_usage
    test_service_management
    test_environment_handling
    test_error_robustness
    test_file_operations
    test_installation_completeness
    test_json_output
    test_backup_and_temp_registration
    test_apt_source_reconciliation
    test_state_and_uninstall_safety
    test_provisioning_resilience
    test_repository_registry
    test_managed_file_drift
    test_color_verbosity

    local TOTAL_TESTS=$((PASSED_TESTS + FAILED_TESTS))
    echo -e "\n==============================================="
    echo -e "Advanced Test Results:"
    echo -e "${GREEN}Passed: $PASSED_TESTS${NC}"
    echo -e "${RED}Failed: $FAILED_TESTS${NC}"
    echo -e "Total: $TOTAL_TESTS"

    if [[ $FAILED_TESTS -eq 0 ]]; then
        echo -e "\n${GREEN}🦡 Advanced tests passed! Scripts are robust and ready.${NC}"
        return 0
    else
        echo -e "\n${YELLOW}🦡 Some advanced issues detected. Review above.${NC}"
        return 1
    fi
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    run_advanced_tests
fi
