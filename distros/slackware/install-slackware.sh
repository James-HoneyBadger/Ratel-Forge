#!/usr/bin/env bash
# Ratel Forge - Slackware Post-Install Script
# Supports: Slackware Linux (14.2+, 15.0+, -current)

set -euo pipefail

# Source shared library
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/lib/common.sh"

hb_init_distro_log "slackware"

# ── Package lists ────────────────────────────────────────────────────────────
# Data lives in config/packages/slackware.conf so package changes are reviewable
# without touching shell logic. Loaded into BASE_PACKAGES, DEVELOPER_PACKAGES, …
hb_load_package_manifest "$HONEY_BADGER_ROOT/config/packages/slackware.conf"

# ── Banner ──────────────────────────────────────────────────────────────────
show_banner() {
    hb_show_banner "Slackware" "Slackware provisioning"
}

# ── System check ────────────────────────────────────────────────────────────
check_slackware_system() {
    if [[ -f /etc/slackware-version ]]; then
        log_info "Detected: $(cat /etc/slackware-version)"
    fi
}

# ── slackpkg setup ──────────────────────────────────────────────────────────
setup_slackpkg() {
    hb_next_step "Configuring slackpkg mirrors..."
    if hb_dry_run; then
        log_info "[DRY-RUN] Would configure slackpkg mirrors and refresh metadata"
        return 0
    fi
    # Ensure at least one mirror is uncommented in /etc/slackpkg/mirrors
    if ! grep -q '^[^#]' /etc/slackpkg/mirrors 2>/dev/null; then
        log_warning "No active mirrors in /etc/slackpkg/mirrors"
        if is_noninteractive; then
            # Auto-enable the first commented mirror for the detected version
            local slack_ver
            slack_ver=$(sed -n 's/.*Slackware \([0-9.]*\).*/\1/p' /etc/slackware-version 2>/dev/null || echo "current")
            log_info "Non-interactive: attempting to auto-enable a mirror for Slackware ${slack_ver}"
            hb_sudo sed -i "0,/^#.*mirrors.slackware.com.*${slack_ver}/s/^#//" /etc/slackpkg/mirrors 2>/dev/null || \
            hb_sudo sed -i '0,/^#.*http/s/^#//' /etc/slackpkg/mirrors 2>/dev/null || \
            log_warning "Could not auto-enable a mirror; slackpkg may fail"
        else
            log_info "Please uncomment a mirror in /etc/slackpkg/mirrors before continuing"
            read -rp "Press Enter after configuring a mirror, or Ctrl-C to abort..."
        fi
    fi
    hb_sudo slackpkg update gpg 2>/dev/null || true
    hb_sudo slackpkg update
    hb_outcome "Would configure slackpkg" "slackpkg configured"
}

# ── System update ───────────────────────────────────────────────────────────
update_system() {
    hb_next_step "Updating system packages..."
    local status=0
    if is_noninteractive; then
        # batch mode: auto-accept
        echo "Y" | hb_sudo slackpkg upgrade-all || status=$?
    else
        hb_sudo slackpkg upgrade-all || status=$?
    fi
    if [[ $status -ne 0 ]]; then
        log_warning "slackpkg upgrade-all exited $status; the system may be partially updated"
        hb_json_add_error "system package upgrade failed (exit $status)"
    fi
    hb_outcome "Would update system packages" "System updated"
}

# ── Disk set installation ───────────────────────────────────────────────────
install_disk_sets() {
    local -n sets_ref=$1
    local set_type="$2"
    if ! hb_component_allowed "$set_type"; then
        log_info "Skipping $set_type (component disabled by --components)"
        return 0
    fi
    hb_next_step "Installing $set_type disk sets..."
    local failed=0 disk_set
    for disk_set in "${sets_ref[@]}"; do
        log_info "Installing disk set: $disk_set"
        if is_noninteractive; then
            echo "Y" | hb_sudo slackpkg install-new "$disk_set" 2>/dev/null || failed=$((failed + 1))
        else
            hb_sudo slackpkg install-new "$disk_set" || failed=$((failed + 1))
        fi
    done
    if [[ $failed -gt 0 ]]; then
        log_warning "$failed $set_type disk set(s) could not be installed"
        hb_json_add_error "$failed $set_type disk set(s) failed"
    fi
    hb_outcome "Would install $set_type disk sets" "Installed $set_type disk sets"
}

# ── Package installation ───────────────────────────────────────────────────
install_slack_packages() {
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
    local installed=0
    local failed=0
    for package in "${packages_ref[@]}"; do
        # Check if already installed
        if ls /var/log/packages/"${package}"-* >/dev/null 2>&1; then
            log_info "$package already installed"
            continue
        fi
        # Try slackpkg first
        if is_noninteractive; then
            if echo "Y" | hb_sudo slackpkg install "$package" 2>/dev/null; then
                hb_json_add_package "$package"
                installed=$((installed + 1))
            else
                # Try sbopkg if available
                if command -v sbopkg >/dev/null 2>&1; then
                    if hb_sudo sbopkg -i "$package" -B 2>/dev/null; then
                        hb_json_add_package "$package"
                        installed=$((installed + 1))
                    else
                        log_warning "Failed to install: $package"
                        failed=$((failed + 1))
                    fi
                else
                    log_warning "Failed to install: $package (sbopkg not available)"
                    failed=$((failed + 1))
                fi
            fi
        else
            if hb_sudo slackpkg install "$package" 2>/dev/null; then
                hb_json_add_package "$package"
                installed=$((installed + 1))
            else
                log_warning "Failed to install: $package"
                failed=$((failed + 1))
            fi
        fi
    done
    if [[ $failed -gt 0 ]]; then
        log_warning "Installed $installed $package_type packages ($failed failed)"
        hb_json_add_error "$failed $package_type packages failed"
    else
        hb_outcome "Would install $installed $package_type packages" "Installed $installed $package_type packages"
    fi
}

# ── sbopkg setup ────────────────────────────────────────────────────────────
setup_sbopkg() {
    hb_next_step "Setting up sbopkg (SlackBuilds.org package tool)..."
    if hb_dry_run; then
        log_info "[DRY-RUN] Would install sbopkg and sync its repository"
        return 0
    fi
    if command -v sbopkg >/dev/null 2>&1; then
        log_info "sbopkg already installed"
        hb_sudo sbopkg -r 2>/dev/null || true
        return 0
    fi
    # Pinned release: following "latest" installs whatever the upstream
    # account publishes next, as root, with no way to review the change.
    local sbopkg_version="${HONEY_BADGER_SBOPKG_VERSION:-0.38.2}"
    local sbopkg_url="https://github.com/sbopkg/sbopkg/releases/download/${sbopkg_version}/sbopkg-${sbopkg_version}-noarch-1_wsr.tgz"
    # Compiled-in digest for the default release, so the common path is
    # verified out of the box. Another version needs its own digest.
    local default_digest="c302e306523b234bb025f1a74ee66d3037cfd25f2cc6ffd5f909e4d6278b5db6"
    local expected_sha256="${HONEY_BADGER_SBOPKG_SHA256:-}"
    if [[ -z "$expected_sha256" && "${HONEY_BADGER_ALLOW_UNVERIFIED_DOWNLOADS:-0}" != "1" ]]; then
        if [[ "$sbopkg_version" == "0.38.2" ]]; then
            expected_sha256="$default_digest"
        else
            log_warning "Refusing to install sbopkg ${sbopkg_version} without a pinned checksum."
            log_info "Set HONEY_BADGER_SBOPKG_SHA256=<sha256 of ${sbopkg_url##*/}> to enable it,"
            log_info "or HONEY_BADGER_ALLOW_UNVERIFIED_DOWNLOADS=1 to accept the download as-is."
            hb_json_add_error "sbopkg skipped: no checksum supplied"
            return 0
        fi
    fi
    if [[ -z "$expected_sha256" ]]; then
        log_warning "Installing sbopkg without checksum verification (HONEY_BADGER_ALLOW_UNVERIFIED_DOWNLOADS=1)"
    fi

    local tmp_pkg
    tmp_pkg=$(mktemp /tmp/sbopkg.XXXXXX.tgz)
    hb_register_temp "$tmp_pkg"
    if hb_download "$sbopkg_url" "$tmp_pkg" "$expected_sha256"; then
        hb_sudo installpkg "$tmp_pkg"
        rm -f "$tmp_pkg"
        hb_sudo sbopkg -r 2>/dev/null || true
        log_success "sbopkg installed and repository synced"
    else
        rm -f "$tmp_pkg"
        log_warning "Could not download sbopkg; some packages may not be available"
    fi
}

# ── Main installation by type ──────────────────────────────────────────────
install_packages_by_type() {
    local install_type="${HONEY_BADGER_INSTALL_TYPE:-full}"
    log_info "Installation type: $install_type"
    install_disk_sets BASE_SETS "base system"
    install_slack_packages BASE_PACKAGES "base utilities"
    install_slack_packages CLI_TOOLS_PACKAGES "base tools"
    case "$install_type" in
        "full")
            install_disk_sets DEVELOPER_SETS "development"
            install_slack_packages DEVELOPER_PACKAGES "developer"
            install_slack_packages APPLICATIONS_PACKAGES "applications"
            ;;
        "developer")
            install_disk_sets DEVELOPER_SETS "development"
            install_slack_packages DEVELOPER_PACKAGES "developer"
            ;;
        "apps")
            install_slack_packages APPLICATIONS_PACKAGES "applications"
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

# ── Docker setup (Slackware-specific) ──────────────────────────────────────
setup_docker_slackware() {
    if ! hb_component_enabled dev; then
        log_info "Skipping setup_docker_slackware (dev component disabled)"
        return 0
    fi

    if ! hb_skip_component docker; then
        hb_next_step "Setting up Docker for Slackware..."
        if ! command -v docker >/dev/null 2>&1; then
            log_info "Docker not found; attempting sbopkg install..."
            if command -v sbopkg >/dev/null 2>&1; then
                hb_sudo sbopkg -i docker -B 2>/dev/null ||
                    log_warning "Docker installation via sbopkg failed"
            else
                log_warning "Docker not available and sbopkg not installed"
            fi
        fi
        if command -v docker >/dev/null 2>&1 && [[ -x /etc/rc.d/rc.docker ]]; then
            hb_sudo chmod +x /etc/rc.d/rc.docker
            if ! hb_sudo /etc/rc.d/rc.docker start 2>/dev/null; then
                log_warning "Docker is installed but /etc/rc.d/rc.docker start failed"
                hb_json_add_error "Docker service start failed"
            fi
        fi
    fi

    setup_development_environment
}

# ── Main ────────────────────────────────────────────────────────────────────
main() {
    echo "Ratel Forge - Slackware Installation Log" > "$LOG_FILE"
    echo "Started: $(date)" >> "$LOG_FILE"
    hb_json_init
    hb_rollback_init
    export HONEY_BADGER_DISTRO="slackware"
    local install_type="${HONEY_BADGER_INSTALL_TYPE:-full}"
    if hb_skip_active; then
        # Skips and component filters change the step count; show [n] instead
        # of a fraction that would not add up.
        hb_set_total_steps 0
    else
        case "$install_type" in
            full)      hb_set_total_steps 16 ;;
            developer) hb_set_total_steps 15 ;;
            apps)      hb_set_total_steps 10 ;;
            minimal)   hb_set_total_steps 9 ;;
        esac
    fi
    hb_phases_init "$install_type"
    show_banner
    check_slackware_system
    hb_phase slackpkg setup_slackpkg
    hb_phase sbopkg setup_sbopkg
    hb_phase update update_system
    hb_phase packages install_packages_by_type
    hb_phase nano setup_nano
    hb_phase shell setup_shell
    hb_phase utilities create_utility_scripts \
        "sudo slackpkg update && sudo slackpkg upgrade-all" \
        "sudo slackpkg install" \
        "echo 'Slackware keeps no package cache to clean'" \
        "slackpkg search" \
        "sudo slackpkg remove" \
        ""

    if [[ "$install_type" == "full" || "$install_type" == "developer" ]]; then
        hb_phase dev setup_docker_slackware
    fi
    show_post_install
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi
