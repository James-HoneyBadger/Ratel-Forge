#!/usr/bin/env bash
# Ratel Forge - openSUSE Post-Install Script
# Supports: openSUSE Tumbleweed, openSUSE Leap, SLES, GeckoLinux

set -euo pipefail

# Source shared library
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/lib/common.sh"

hb_init_distro_log "opensuse"

# ── Package lists ────────────────────────────────────────────────────────────
# Data lives in config/packages/opensuse.conf so package changes are reviewable
# without touching shell logic. Loaded into BASE_PACKAGES, DEVELOPER_PACKAGES, …
hb_load_package_manifest "$HONEY_BADGER_ROOT/config/packages/opensuse.conf"

# ── Banner ───────────────────────────────────────────────────────────────────
show_banner() {
    hb_show_banner "openSUSE" "openSUSE-based provisioning"
}

# ── System check ─────────────────────────────────────────────────────────────
check_opensuse_system() {
    if [[ -f /etc/os-release ]]; then
        # shellcheck source=/dev/null
        source /etc/os-release
        log_info "Detected: ${PRETTY_NAME:-openSUSE}"
    fi
}

# ── System update ────────────────────────────────────────────────────────────
update_system() {
    hb_next_step "Refreshing repositories and updating system..."
    hb_sudo zypper --non-interactive refresh
    hb_sudo zypper --non-interactive update
    hb_outcome "Would update system packages" "System updated successfully"
}

# ── Package installation ────────────────────────────────────────────────────
install_zypper_packages() {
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
    local -a unavailable_packages=()
    for package in "${packages_ref[@]}"; do
        if rpm -q "$package" >/dev/null 2>&1; then
            log_info "$package already installed"
        elif zypper --non-interactive info "$package" >/dev/null 2>&1; then
            available_packages+=("$package")
        else
            unavailable_packages+=("$package")
            log_warning "$package not available in repositories"
        fi
    done
    if [[ ${#available_packages[@]} -gt 0 ]]; then
        if hb_sudo zypper --non-interactive install --no-confirm "${available_packages[@]}"; then
            for p in "${available_packages[@]}"; do hb_json_add_package "$p"; done
            hb_outcome "Would install $package_type packages" "Installed $package_type packages"
        else
            log_warning "Some $package_type packages failed to install"
            hb_json_add_error "Some $package_type packages failed"
        fi
    elif [[ ${#unavailable_packages[@]} -gt 0 ]]; then
        # A partial repository failure leaves every package unresolvable; that is
        # not the same as everything already being present.
        log_warning "No $package_type packages were available in the repositories"
        hb_json_add_error "No $package_type packages were available: ${unavailable_packages[*]}"
    else
        log_info "All $package_type packages already installed"
    fi
}

# ── Packman repository (multimedia codecs) ───────────────────────────────────
setup_packman() {
    hb_next_step "Setting up Packman repository for multimedia codecs..."
    # Packman is a third-party repository. Adding it changes what zypper will
    # trust, so it requires the same explicit authorization as apt repositories.
    if [[ "${HONEY_BADGER_ALLOW_THIRD_PARTY_REPOS:-0}" != "1" ]]; then
        log_info "Skipping the third-party Packman repository (pass --allow-third-party-repos to add it)"
        return 0
    fi
    if [[ -f /etc/os-release ]]; then
        # shellcheck source=/dev/null
        source /etc/os-release
        local repo_url=""
        case "${ID:-}" in
            sles|sled|sle-micro)
                # Packman publishes no repository for SUSE Linux Enterprise.
                log_warning "Packman has no repository for ${ID}; skipping codecs"
                return 0
                ;;
            opensuse-tumbleweed|opensuse-microos)
                repo_url="https://ftp.gwdg.de/pub/linux/misc/packman/suse/openSUSE_Tumbleweed/"
                ;;
            *)
                if [[ -z "${VERSION_ID:-}" ]]; then
                    repo_url="https://ftp.gwdg.de/pub/linux/misc/packman/suse/openSUSE_Tumbleweed/"
                else
                    repo_url="https://ftp.gwdg.de/pub/linux/misc/packman/suse/openSUSE_Leap_${VERSION_ID}/"
                fi
                ;;
        esac
        if ! zypper repos 2>/dev/null | grep -qi packman; then
            if ! hb_sudo zypper ar -cfp 90 "$repo_url" packman 2>/dev/null; then
                log_warning "Could not add the Packman repository"
                hb_json_add_error "Packman repository add failed"
                return 0
            fi
            if ! hb_sudo zypper --non-interactive refresh 2>/dev/null; then
                log_warning "Packman was added but repository metadata refresh failed"
                hb_json_add_error "Packman metadata refresh failed"
            fi
        fi
        hb_outcome "Would configure the Packman repository" "Packman repository configured"
    fi
}

# ── Main installation by type ───────────────────────────────────────────────
install_packages_by_type() {
    local install_type="${HONEY_BADGER_INSTALL_TYPE:-full}"
    log_info "Installation type: $install_type"
    install_zypper_packages BASE_PACKAGES "base"
    install_zypper_packages CLI_TOOLS_PACKAGES "base tools"
    case "$install_type" in
        "full")
            install_zypper_packages DEVELOPER_PACKAGES "developer"
            install_zypper_packages APPLICATIONS_PACKAGES "applications"
            setup_packman
            ;;
        "developer")
            install_zypper_packages DEVELOPER_PACKAGES "developer"
            ;;
        "apps")
            install_zypper_packages APPLICATIONS_PACKAGES "applications"
            setup_packman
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

# ── Development tools (openSUSE-specific) ────────────────────────────────────
setup_dev_opensuse() {
    if ! hb_component_enabled dev; then
        log_info "Skipping setup_dev_opensuse (dev component disabled)"
        return 0
    fi

    hb_next_step "Installing openSUSE development pattern..."
    hb_sudo zypper --non-interactive install -t pattern devel_basis 2>/dev/null || {
        log_warning "The devel_basis pattern could not be installed; continuing with the declared packages"
        hb_json_add_error "openSUSE devel_basis pattern install failed"
    }
    setup_development_environment
}

# ── Main ─────────────────────────────────────────────────────────────────────
main() {
    echo "Ratel Forge - openSUSE Installation Log" > "$LOG_FILE"
    echo "Started: $(date)" >> "$LOG_FILE"
    hb_json_init
    hb_rollback_init
    export HONEY_BADGER_DISTRO="opensuse"
    local install_type="${HONEY_BADGER_INSTALL_TYPE:-full}"
    if hb_skip_active; then
        # Skips and component filters change the step count; show [n] instead
        # of a fraction that would not add up.
        hb_set_total_steps 0
    else
        case "$install_type" in
            full)      hb_set_total_steps 13 ;;
            developer) hb_set_total_steps 11 ;;
            apps)      hb_set_total_steps 8 ;;
            minimal)   hb_set_total_steps 6 ;;
        esac
    fi
    hb_phases_init "$install_type"
    show_banner
    check_opensuse_system
    hb_phase update update_system
    hb_phase packages install_packages_by_type
    hb_phase nano setup_nano
    hb_phase shell setup_shell
    hb_phase utilities create_utility_scripts \
        "sudo zypper --non-interactive update" \
        "sudo zypper --non-interactive install" \
        "sudo zypper --non-interactive clean --all" \
        "zypper search" \
        "sudo zypper --non-interactive remove" \
        "zypper --non-interactive list-updates"

    if [[ "$install_type" == "full" || "$install_type" == "developer" ]]; then
        hb_phase dev setup_dev_opensuse
    fi
    show_post_install
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi
