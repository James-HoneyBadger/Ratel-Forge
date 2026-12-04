#!/usr/bin/env bash
# Ratel Forge - Debian/Ubuntu Post-Install Script
# Supports: Debian, Ubuntu, Linux Mint, Pop!_OS, Elementary, Zorin

set -euo pipefail

# Source shared library
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/lib/common.sh"

# ── Banner ───────────────────────────────────────────────────────────────────
show_banner() {
    hb_show_banner "Debian/Ubuntu" "Debian-based provisioning"
}

# ── System check ─────────────────────────────────────────────────────────────
check_debian_system() {
    if [[ -f /etc/os-release ]]; then
        # shellcheck source=/dev/null
        source /etc/os-release
        log_info "Detected: ${PRETTY_NAME:-Debian}"
    fi
}

# ── System update ────────────────────────────────────────────────────────────
update_system() {
    hb_next_step "Updating system packages..."
    hb_sudo apt update
    if [[ "${HONEY_BADGER_SYSTEM_UPGRADE:-0}" == "1" ]]; then
        hb_sudo apt upgrade -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold
        hb_outcome "Would upgrade existing system packages" "System packages upgraded"
    else
        log_info "Existing system packages will not be upgraded (use --allow-system-upgrade)"
        hb_outcome "Would leave existing system packages unchanged" "Existing system packages left unchanged"
    fi
    hb_sudo apt install -y software-properties-common apt-transport-https ca-certificates gnupg lsb-release
}

# ── Repository setup (secured) ──────────────────────────────────────────────
# Print every apt source file that already mentions <url substring>.
# Both the deb822 *.sources form and the legacy *.list form have to be checked.
_hb_apt_source_files() {
    local url="$1" apt_dir="${2:-/etc/apt}" file
    for file in "$apt_dir/sources.list" "$apt_dir"/sources.list.d/*.list "$apt_dir"/sources.list.d/*.sources; do
        [[ -f "$file" ]] || continue
        grep -qF "$url" "$file" 2>/dev/null || continue
        printf '%s\n' "$file"
    done
}

_hb_vscode_source_files() {
    _hb_apt_source_files 'packages.microsoft.com/repos/code' "${1:-/etc/apt}"
}

# Repository-specific keyrings live in apt's dedicated directory; they are
# scoped to their source with signed-by and never added to a global trust store.
_hb_keyring_dir() {
    printf '%s/keyrings' "${1:-/etc/apt}"
}

# A source file is only ours when its content matches what this installer
# writes: the vendor URL *and* our keyring path. A familiar filename alone is
# not evidence of ownership.
_hb_source_is_ours() {
    local file="$1" url="$2" keyring="$3"
    [[ -f "$file" ]] || return 1
    # Never remove a mixed source file, even if it contains our URL and key.
    [[ ! -L "$file" ]] || return 1
    # Ownership is proven by one active line whose URL field and signed-by
    # option match exactly what this installer writes. Substring matches (in a
    # comment, a different host, or a similarly named keyring) prove nothing.
    awk -v url="$url" -v key="$keyring" '
        BEGIN {
            nkey = split(key, keyparts, "/")
            keybase = keyparts[nkey]
        }
        /^[[:space:]]*($|#)/ { next }
        {
            count++
            if (count > 1 || $1 != "deb") bad = 1
            url_found = 0
            key_found = 0
            for (i = 2; i <= NF; i++) {
                token = $i
                gsub(/^\[/, "", token)
                gsub(/\]$/, "", token)
                n = split(token, parts, ",")
                for (j = 1; j <= n; j++) {
                    if (parts[j] == url) url_found = 1
                    if (parts[j] == "signed-by=" key) {
                        key_found = 1
                    } else if (index(parts[j], "signed-by=") == 1) {
                        nval = split(substr(parts[j], 11), valparts, "/")
                        if (nval > 0 && valparts[nval] == keybase) key_found = 1
                    }
                }
            }
            if (!url_found || !key_found) bad = 1
        }
        END { exit !(count == 1 && !bad) }
    ' "$file"
}

# Install a downloaded armored key as a scoped, world-readable keyring.
_hb_install_keyring() {
    local key_file="$1" keyring="$2"
    gpg --batch --yes --dearmor <"$key_file" | hb_sudo tee "$keyring" >/dev/null || return 1
    # apt reads keyrings as the unprivileged _apt user.
    hb_sudo chmod 0644 "$keyring"
}

# Record a repository in the managed registry.
_hb_record_repository() {
    local publisher="$1" url="$2" source_file="$3" keyring="$4" verification="$5"
    local compat="unknown"
    if [[ -r /etc/os-release ]]; then
        # shellcheck source=/dev/null
        compat="$(. /etc/os-release 2>/dev/null; printf '%s-%s' "${ID:-unknown}" "${VERSION_CODENAME:-${VERSION_ID:-unknown}}")"
    fi
    [[ "${_HB_VERIFIED_FINGERPRINT:--}" != "-" ]] || verification="unverified"
    if ! hb_repo_record "$publisher" "$url" "$compat" "${_HB_VERIFIED_FINGERPRINT:--}" \
        "$verification" "$source_file" "$keyring"; then
        # The repository itself is usable; only later ownership is uncertain.
        log_warning "Could not record $publisher in the managed-repository registry"
        hb_json_add_error "repository registry write failed: $publisher"
    fi
}

# Configure the VS Code apt repository exactly once. apt refuses to merge two
# definitions of the same source that disagree on Signed-By ("Conflicting
# values set for option Signed-By"), which breaks every subsequent apt call.
# An existing definition is reused; the installer's own legacy vscode.list is
# the only file it will ever remove.
# shellcheck disable=SC2120  # callers and tests may pass a custom apt directory
_hb_add_vscode_repository() {
    local apt_dir="${1:-/etc/apt}"
    local -a existing_sources=()
    local keyring_dir keyring source_file legacy
    keyring_dir="$(_hb_keyring_dir "$apt_dir")"
    keyring="$keyring_dir/packages.microsoft.gpg"
    source_file="$apt_dir/sources.list.d/vscode.list"
    mapfile -t existing_sources < <(_hb_vscode_source_files "$apt_dir")

    if [[ ${#existing_sources[@]} -gt 0 ]]; then
        # Keep every independent definition. Never remove the only source.
        legacy="$source_file"
        local -a keep=()
        local file preferred
        for file in "${existing_sources[@]}"; do
            [[ "$file" == "$legacy" ]] || keep+=("$file")
        done

        if [[ ${#keep[@]} -gt 0 && -f "$legacy" ]]; then
            # Removing a source file requires evidence of ownership: content
            # that matches exactly what we write.
            if _hb_source_is_ours "$legacy" 'https://packages.microsoft.com/repos/code' "$keyring"; then
                hb_sudo rm -f "$legacy"
                hb_repo_forget "$legacy" 2>/dev/null || true
                log_info "Removed duplicate VS Code source definition: $legacy"
                hb_json_add_config "removed-source:$legacy"
            else
                log_warning "Leaving unrecognised VS Code source file in place: $legacy"
            fi
        fi

        # Prefer the deb822 format maintained by VS Code when reporting.
        preferred="${keep[0]:-$legacy}"
        for file in "${keep[@]}"; do
            [[ "$file" == *.sources ]] && preferred="$file"
        done
        log_info "VS Code repository already configured: $preferred"
        return 0
    fi

    log_info "Adding VS Code repository..."
    local gpg_tmp
    gpg_tmp="$(mktemp)"
    hb_register_temp "$gpg_tmp"
    if hb_download "https://packages.microsoft.com/keys/microsoft.asc" "$gpg_tmp" \
        "${HONEY_BADGER_VSCODE_KEY_SHA256:-}"; then
        if ! _hb_key_is_trusted vscode "$gpg_tmp"; then
            rm -f "$gpg_tmp"
            return 0
        fi
        mkdir -p "$keyring_dir" 2>/dev/null || hb_sudo mkdir -p "$keyring_dir"
        if _hb_install_keyring "$gpg_tmp" "$keyring"; then
            printf 'deb [arch=amd64,arm64,armhf signed-by=%s] https://packages.microsoft.com/repos/code stable main\n' "$keyring" \
                | hb_sudo tee "$source_file" >/dev/null
            _hb_record_repository "Microsoft (Visual Studio Code)" \
                "https://packages.microsoft.com/repos/code" \
                "$source_file" "$keyring" "fingerprint"
        else
            log_warning "Failed to install the VS Code signing keyring"
            hb_json_add_error "VS Code keyring install failed"
        fi
    else
        log_warning "Failed to download the VS Code signing key"
        hb_json_add_error "VS Code key download failed"
    fi
    rm -f "$gpg_tmp"
}

# Install NodeSource's apt repository without executing their setup script.
# The major version is pinned (HONEY_BADGER_NODE_MAJOR) so the source URL is
# reproducible; the signing key must match a pinned fingerprint.
# shellcheck disable=SC2120  # callers and tests may pass a custom apt directory
_hb_add_nodesource_repository() {
    local apt_dir="${1:-/etc/apt}"
    local major="${HONEY_BADGER_NODE_MAJOR:-24}"
    [[ "$major" =~ ^[0-9]+$ ]] || major=24

    local -a existing=()
    mapfile -t existing < <(_hb_apt_source_files 'deb.nodesource.com' "$apt_dir") || true
    if [[ ${#existing[@]} -gt 0 ]]; then
        log_info "Node.js repository already configured: ${existing[0]}"
        return 0
    fi

    log_info "Adding Node.js repository..."
    local key_tmp keyring_dir keyring source_file
    keyring_dir="$(_hb_keyring_dir "$apt_dir")"
    keyring="$keyring_dir/nodesource.gpg"
    source_file="$apt_dir/sources.list.d/nodesource.list"
    key_tmp="$(mktemp)"
    hb_register_temp "$key_tmp"
    if ! hb_download "https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key" \
        "$key_tmp" "${HONEY_BADGER_NODE_KEY_SHA256:-}"; then
        log_warning "Failed to download the NodeSource signing key"
        hb_json_add_error "NodeSource key download failed"
        rm -f "$key_tmp"
        return 0
    fi
    if ! _hb_key_is_trusted node "$key_tmp"; then
        rm -f "$key_tmp"
        return 0
    fi
    mkdir -p "$keyring_dir" 2>/dev/null || hb_sudo mkdir -p "$keyring_dir"
    if ! _hb_install_keyring "$key_tmp" "$keyring"; then
        log_warning "Failed to install the NodeSource signing keyring"
        hb_json_add_error "NodeSource keyring install failed"
        rm -f "$key_tmp"
        return 0
    fi
    printf 'deb [signed-by=%s] https://deb.nodesource.com/node_%s.x nodistro main\n' \
        "$keyring" "$major" \
        | hb_sudo tee "$source_file" >/dev/null
    _hb_record_repository "NodeSource (Node.js)" \
        "https://deb.nodesource.com/node_${major}.x" \
        "$source_file" "$keyring" "fingerprint"
    rm -f "$key_tmp"
    hb_outcome "Would add the Node.js repository" "Node.js repository added"
}

# ── Third-party repository authorization ────────────────────────────────────
# Signing-key fingerprints published by each vendor. Only values documented by
# the publisher belong here; the download URL alone proves nothing about who
# produced the key.
_HB_GITHUB_CLI_KEY_FINGERPRINTS=(
    "2C6106201985B60E6C7AC87323F3D4EA75716059"
    "7F38BBB59D064DBCB3D84D725612B36462313325"
)

_hb_third_party_repos_authorized() {
    [[ "${HONEY_BADGER_ALLOW_THIRD_PARTY_REPOS:-0}" == "1" ]] && return 0
    if is_noninteractive || [[ "${HONEY_BADGER_ASSUME_YES:-0}" == "1" ]]; then
        return 1
    fi
    hb_confirm "Add third-party apt repositories (Node.js, GitHub CLI, VS Code)?" no
}

# Fingerprint verified by the last successful _hb_key_is_trusted call, so the
# repository registry can say which key was actually trusted.
_HB_VERIFIED_FINGERPRINT=""

# Accept a downloaded signing key only when its fingerprint is known.
# usage: _hb_key_is_trusted <vscode|node|github-cli> <key-file>
_hb_key_is_trusted() {
    _HB_VERIFIED_FINGERPRINT=""
    local vendor="$1" key_file="$2" env_name="" hint_env=""
    local -a allowed_list=()

    case "$vendor" in
        github-cli)
            allowed_list=("${_HB_GITHUB_CLI_KEY_FINGERPRINTS[@]}")
            env_name="HONEY_BADGER_GITHUB_CLI_KEY_FINGERPRINT"
            ;;
        vscode)
            env_name="HONEY_BADGER_VSCODE_KEY_FINGERPRINT"
            ;;
        node)
            env_name="HONEY_BADGER_NODE_KEY_FINGERPRINT"
            ;;
        *)
            log_error "Unknown signing-key vendor: $vendor"
            return 1
            ;;
    esac
    hint_env="$env_name"
    if [[ -n "${!env_name:-}" ]]; then
        allowed_list=("${!env_name}")
    fi

    if [[ ${#allowed_list[@]} -eq 0 ]]; then
        if [[ "${HONEY_BADGER_ALLOW_UNVERIFIED_KEYS:-0}" == "1" ]]; then
            log_warning "Installing the $vendor signing key without fingerprint verification (HONEY_BADGER_ALLOW_UNVERIFIED_KEYS=1)"
            _HB_VERIFIED_FINGERPRINT="-"
            return 0
        fi
        log_warning "Skipping the $vendor repository: no published signing-key fingerprint is pinned"
        log_info "Set $hint_env=<fingerprint> to enable it."
        hb_json_add_error "$vendor repository skipped: signing key not verified"
        return 1
    fi

    if ! hb_verify_keyring_fingerprint "$key_file" "${allowed_list[@]}"; then
        log_warning "Skipping the $vendor repository: signing-key fingerprint mismatch"
        hb_json_add_error "$vendor repository skipped: key fingerprint mismatch"
        return 1
    fi

    local candidate normalized_expected
    while IFS= read -r candidate; do
        [[ "$candidate" =~ ^[0-9A-Fa-f]{40,64}$ ]] || continue
        for expected in "${allowed_list[@]}"; do
            normalized_expected="${expected//[[:space:]]/}"
            if [[ "${candidate^^}" == "${normalized_expected^^}" ]]; then
                _HB_VERIFIED_FINGERPRINT="${candidate^^}"
                break 2
            fi
        done
    done < <(gpg --batch --with-colons --show-keys "$key_file" 2>/dev/null |
        awk -F: '$1 == "fpr" { print $10 }')

    log_debug "Verified the $vendor signing-key fingerprint"
    return 0
}

add_repositories() {
    hb_next_step "Adding additional repositories..."

    # Repository setup fetches keys and rewrites apt sources; skip the
    # whole step in dry-run so the preview stays compact.
    if hb_dry_run; then
        log_info "[DRY-RUN] Would ask before adding the Node.js, GitHub CLI, and VS Code repositories"
        return 0
    fi

    local universe_added=0

    # Add universe repository for Ubuntu
    if command -v add-apt-repository >/dev/null 2>&1; then
        if lsb_release -i 2>/dev/null | grep -q Ubuntu; then
            hb_sudo add-apt-repository universe -y
            universe_added=1
            log_info "Added Ubuntu universe repository"
        fi
    fi

    if ! _hb_third_party_repos_authorized; then
        log_warning "Skipping third-party repositories (Node.js, GitHub CLI, VS Code)"
        log_info "Pass --allow-third-party-repos to enable them."
        hb_outcome "Would ask before adding third-party repositories" "Third-party repositories skipped"
        [[ $universe_added -eq 1 ]] && hb_sudo apt update
        return 0
    fi
    export HONEY_BADGER_ALLOW_THIRD_PARTY_REPOS=1

    # Node.js: configure NodeSource's apt repository directly. Running their
    # setup script as root would execute unverified remote code, so the signing
    # key and the source entry are installed like every other repository.
    local node_major=""
    if command -v nodejs >/dev/null 2>&1; then
        node_major="$(nodejs --version 2>/dev/null | sed -n 's/^v\([0-9][0-9]*\).*/\1/p')"
        [[ "$node_major" =~ ^[0-9]+$ ]] || node_major=0
    fi
    if [[ -z "$node_major" ]] || (( node_major < 20 )); then
        _hb_add_nodesource_repository
    fi

    # Docker: install the distribution's packages (docker.io/docker-compose).
    # Using Docker's own repository here previously conflicted with docker.io
    # and broke on derivatives whose codename is not an Ubuntu codename
    # (Mint, Elementary, Zorin, Kali).
    # GitHub CLI repository
    log_info "Adding GitHub CLI repository..."
    local gh_key_tmp
    gh_key_tmp="$(mktemp)"
    hb_register_temp "$gh_key_tmp"
    local gh_keyring_dir gh_keyring gh_source
    gh_keyring_dir="$(_hb_keyring_dir /etc/apt)"
    gh_keyring="$gh_keyring_dir/githubcli-archive-keyring.gpg"
    gh_source="/etc/apt/sources.list.d/github-cli.list"
    if hb_download "https://cli.github.com/packages/githubcli-archive-keyring.gpg" \
        "$gh_key_tmp" "${HONEY_BADGER_GITHUB_CLI_KEY_SHA256:-}"; then
        if _hb_key_is_trusted github-cli "$gh_key_tmp"; then
            mkdir -p "$gh_keyring_dir" 2>/dev/null || hb_sudo mkdir -p "$gh_keyring_dir"
            # The vendor publishes a binary keyring, not armored text.
            if hb_sudo install -m 0644 "$gh_key_tmp" "$gh_keyring" 2>/dev/null; then
                printf 'deb [arch=%s signed-by=%s] https://cli.github.com/packages stable main\n' \
                    "$(dpkg --print-architecture)" "$gh_keyring" \
                    | hb_sudo tee "$gh_source" >/dev/null
                _hb_record_repository "GitHub (CLI)" \
                    "https://cli.github.com/packages" \
                    "$gh_source" "$gh_keyring" "fingerprint"
            else
                log_warning "Failed to install the GitHub CLI keyring"
                hb_json_add_error "GitHub CLI keyring install failed"
            fi
        fi
    else
        log_warning "Failed to download GitHub CLI GPG key"
        hb_json_add_error "GitHub CLI GPG key download failed"
    fi

    # VS Code repository (if not using Snap)
    if ! snap list code >/dev/null 2>&1; then
        _hb_add_vscode_repository
    fi

    hb_sudo apt update
    hb_outcome "Would add additional repositories" "Additional repositories added"
}

# ── Package installation ────────────────────────────────────────────────────
# `apt-cache show` succeeds for virtual packages that have no installation
# candidate (mysql-client on Debian 12), so ask for the candidate explicitly.
hb_apt_has_candidate() {
    local package="$1" candidate
    candidate="$(apt-cache policy "$package" 2>/dev/null |
        awk '/^  Candidate:/ { print $2; exit }')"
    [[ -n "$candidate" && "$candidate" != "(none)" ]]
}
install_apt_packages() {
    local -n packages_ref=$1
    local package_type="$2"
    if ! hb_component_allowed "$package_type"; then
        log_info "Skipping $package_type (component disabled by --components)"
        return 0
    fi
    if [[ ${#packages_ref[@]} -eq 0 ]]; then
        log_info "No $package_type packages to install"
        return 0
    fi
    hb_next_step "Installing $package_type packages..."
    local -a available_packages=()
    local package
    for package in "${packages_ref[@]}"; do
        if dpkg -l "$package" 2>/dev/null | grep -q "^ii"; then
            log_info "$package already installed"
        elif hb_apt_has_candidate "$package"; then
            available_packages+=("$package")
        else
            log_warning "$package not available in repositories"
        fi
    done
    if [[ ${#available_packages[@]} -eq 0 ]]; then
        log_info "All $package_type packages already installed or unavailable"
        return 0
    fi

    local -a failed_packages=()
    if hb_sudo apt install -y \
        -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold \
        "${available_packages[@]}"; then
        for package in "${available_packages[@]}"; do hb_json_add_package "$package"; done
        hb_outcome "Would install $package_type packages" "Installed $package_type packages"
        return 0
    fi

    # A single unacceptable name aborts the whole batch, which would silently
    # leave every other package uninstalled. Retry one at a time so one bad
    # entry costs one package, not the profile.
    log_warning "Batch install of $package_type packages failed; retrying individually"
    for package in "${available_packages[@]}"; do
        if hb_sudo apt install -y \
            -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold \
            "$package" >/dev/null 2>&1; then
            hb_json_add_package "$package"
        else
            log_warning "Could not install $package"
            failed_packages+=("$package")
        fi
    done

    if [[ ${#failed_packages[@]} -eq 0 ]]; then
        hb_outcome "Would install $package_type packages" "Installed $package_type packages"
    else
        hb_json_add_error "$package_type packages failed: ${failed_packages[*]}"
        log_warning "Some $package_type packages failed to install: ${failed_packages[*]}"
    fi
}

install_snap_packages() {
    local -n packages_ref=$1
    local package_type="$2"
    if ! hb_component_allowed "$package_type"; then
        log_info "Skipping $package_type (component disabled by --components)"
        return 0
    fi
    if ! command -v snap >/dev/null 2>&1; then
        log_info "Installing snapd..."
        if ! hb_sudo apt install -y snapd; then
            log_warning "Could not install snapd; Snap packages will be unavailable"
            hb_json_add_error "snapd installation failed"
            return 0
        fi
        hb_sudo systemctl enable --now snapd.socket 2>/dev/null || true
    fi
    if [[ ${#packages_ref[@]} -eq 0 ]]; then return 0; fi
    hb_next_step "Installing $package_type Snap packages..."
    for entry in "${packages_ref[@]}"; do
        local package_name flags_str
        local -a flags=()
        package_name="${entry%% *}"
        flags_str="${entry#"$package_name"}"
        [[ -n "$flags_str" ]] && read -r -a flags <<< "$flags_str"

        if snap list "$package_name" >/dev/null 2>&1; then
            log_info "$package_name already installed"
            continue
        fi
        if hb_sudo snap install "$package_name" ${flags[@]+"${flags[@]}"} 2>/dev/null; then
            hb_json_add_package "snap:$package_name"
        else
            log_warning "Failed to install snap $package_name"
        fi
    done
}

install_flatpak_packages() {
    local -n packages_ref=$1
    local package_type="$2"
    if ! hb_component_allowed "$package_type"; then
        log_info "Skipping $package_type (component disabled by --components)"
        return 0
    fi
    if ! command -v flatpak >/dev/null 2>&1; then
        log_info "Installing Flatpak..."
        hb_sudo apt install -y flatpak
    fi
    # Idempotent, and also repairs a host where flatpak exists without Flathub.
    if command -v flatpak >/dev/null 2>&1; then
        hb_sudo flatpak remote-add --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo
    fi
    if [[ ${#packages_ref[@]} -eq 0 ]]; then return 0; fi
    hb_next_step "Installing $package_type Flatpak packages..."
    for package in "${packages_ref[@]}"; do
        if flatpak list 2>/dev/null | grep -qF "$package"; then
            log_info "$package already installed"
            continue
        fi
        if hb_sudo flatpak install -y flathub "$package" 2>/dev/null; then
            hb_json_add_package "flatpak:$package"
        else
            log_warning "Failed to install $package"
        fi
    done
}

# ── Main installation by type ───────────────────────────────────────────────
install_packages_by_type() {
    local install_type="${HONEY_BADGER_INSTALL_TYPE:-full}"
    log_info "Installation type: $install_type"
    add_repositories
    install_apt_packages BASE_PACKAGES "base"
    install_apt_packages CLI_TOOLS_PACKAGES "base tools"
    case "$install_type" in
        "full")
            install_apt_packages DEVELOPER_PACKAGES "developer"
            install_apt_packages APPLICATIONS_PACKAGES "applications"
            install_snap_packages SNAP_PACKAGES "Snap"
            install_flatpak_packages FLATPAK_PACKAGES "Flatpak"
            ;;
        "developer")
            install_apt_packages DEVELOPER_PACKAGES "developer"
            local -a dev_snaps=("postman")
            install_snap_packages dev_snaps "development Snap"
            ;;
        "apps")
            install_apt_packages APPLICATIONS_PACKAGES "applications"
            install_snap_packages SNAP_PACKAGES "Snap"
            install_flatpak_packages FLATPAK_PACKAGES "Flatpak"
            ;;
        "minimal")
            log_info "Minimal installation - CLI tools only"
            ;;
        *)
            log_error "Unknown installation type: $install_type"
            exit 1
            ;;
    esac
}

# ── Main ─────────────────────────────────────────────────────────────────────
main() {
    hb_init_distro_log "debian"

    # Data lives in config/packages/debian.conf so package changes are reviewable
    # without touching shell logic. Loaded into BASE_PACKAGES, DEVELOPER_PACKAGES, …
    hb_load_package_manifest "$HONEY_BADGER_ROOT/config/packages/debian.conf"

    if is_noninteractive; then
        # Never stop for a debconf or config-file question in unattended runs.
        export DEBIAN_FRONTEND=noninteractive
        export APT_LISTCHANGES_FRONTEND=none
    fi

    echo "Ratel Forge - Debian/Ubuntu Installation Log" > "$LOG_FILE"
    echo "Started: $(date)" >> "$LOG_FILE"
    hb_json_init
    hb_rollback_init
    hb_repo_init
    export HONEY_BADGER_DISTRO="debian"
    local install_type="${HONEY_BADGER_INSTALL_TYPE:-full}"
    if hb_skip_active; then
        # Skips and component filters change the step count; show [n] instead
        # of a fraction that would not add up.
        hb_set_total_steps 0
    else
        case "$install_type" in
            full)      hb_set_total_steps 14 ;;
            developer) hb_set_total_steps 12 ;;
            apps)      hb_set_total_steps 10 ;;
            minimal)   hb_set_total_steps 7 ;;
        esac
    fi
    hb_phases_init "$install_type"
    show_banner
    check_debian_system
    hb_phase update update_system
    hb_phase packages install_packages_by_type
    hb_phase nano setup_nano
    hb_phase shell setup_shell
    hb_phase utilities create_utility_scripts \
        "sudo apt update && sudo apt upgrade -y" \
        "sudo apt install -y" \
        "sudo apt autoremove -y && sudo apt autoclean" \
        "apt-cache search" \
        "sudo apt purge -y" \
        "apt list --upgradable 2>/dev/null"
    if [[ "$install_type" == "full" || "$install_type" == "developer" ]]; then
        hb_phase dev setup_development_environment
    fi
    show_post_install
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi
