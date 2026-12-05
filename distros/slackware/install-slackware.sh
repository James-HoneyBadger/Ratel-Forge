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

# Never guess the release or architecture by uncommenting a random mirror.
slackware_mirror_configured() {
    [[ -r "$1" ]] && awk '
        /^[[:space:]]*(https?|ftp|file):\/\// { count++ }
        END { exit count != 1 }
    ' "$1"
}

slackware_pkg() {
    if is_noninteractive; then
        hb_sudo slackpkg -batch=on -default_answer=y -dialog=off "$@"
    else
        hb_sudo slackpkg "$@"
    fi
}

# slackpkg uses grep -w against the entire cached row, not an exact
# name match. Anchor the pattern to its second (name) field.
slackware_package_pattern() {
    local name="$1"
    [[ "$name" =~ ^[a-zA-Z0-9][a-zA-Z0-9+._-]*$ ]] || return 1
    printf '^[^[:space:]][^[:space:]]*[[:space:]][[:space:]]*%s[[:space:]].*$\n' "${name//./[.]}"
}

# Slackware package records end in version-architecture-build.
slackware_package_installed() {
    local name="$1" dir entry stem
    shift
    for dir in "$@"; do
        for entry in "$dir"/"$name"-*; do
            [[ -f "$entry" ]] || continue
            stem="${entry##*/}"
            stem="${stem%-*}"
            stem="${stem%-*}"
            stem="${stem%-*}"
            [[ "$stem" == "$name" ]] && return 0
        done
    done
    return 1
}

slackware_installed() {
    slackware_package_installed "$1" /var/lib/pkgtools/packages /var/log/packages
}

# The cached package list is used only to decide whether to attempt optional
# tools. It is not evidence that a package can actually be installed.
slackware_cached_package() {
    [[ -r /var/lib/slackpkg/pkglist ]] &&
        awk -v name="$1" '$2 == name { found=1 } END { exit !found }' /var/lib/slackpkg/pkglist
}

slackware_needs_metadata() {
    [[ "${HONEY_BADGER_SYSTEM_UPGRADE:-0}" == 1 ||
       "${HONEY_BADGER_ALLOW_THIRD_PARTY_REPOS:-0}" == 1 ]] && return 0
    local package
    local -a requested=("${BASE_PACKAGES[@]}")
    case "${HONEY_BADGER_INSTALL_TYPE:-full}" in
        full|developer)
            if hb_component_allowed developer; then requested+=("${DEVELOPER_PACKAGES[@]}"); fi ;;
    esac
    case "${HONEY_BADGER_INSTALL_TYPE:-full}" in
        full|apps)
            if hb_component_allowed applications; then requested+=("${APPLICATIONS_PACKAGES[@]}"); fi ;;
    esac
    for package in "${requested[@]}"; do
        if ! slackware_installed "$package"; then return 0; fi
    done
    for package in "${CLI_TOOLS_PACKAGES[@]}"; do
        if ! slackware_installed "$package" && slackware_cached_package "$package"; then return 0; fi
    done
    return 1
}

# ── slackpkg setup ──────────────────────────────────────────────────────────
setup_slackpkg() {
    hb_next_step "Checking slackpkg metadata requirements..."
    if ! slackware_needs_metadata; then
        log_info "Required packages already installed; no package metadata refresh needed."
        return 0
    fi
    if hb_dry_run; then
        log_info "[DRY-RUN] Would configure slackpkg mirrors and refresh metadata"
        return 0
    fi
    if ! hb_slackware_tool slackpkg >/dev/null; then
        log_error "Install Slackware's slackpkg package before provisioning."
        return 1
    fi
    if ! slackware_mirror_configured /etc/slackpkg/mirrors; then
        log_error "Select exactly one mirror for your installed Slackware release in /etc/slackpkg/mirrors as root."
        return 1
    fi
    slackware_pkg update gpg || return 1
    slackware_pkg update || return 1
    hb_outcome "Would configure slackpkg" "slackpkg configured"
}

# ── System update ───────────────────────────────────────────────────────────
update_system() {
    hb_next_step "Updating system packages..."
    if [[ "${HONEY_BADGER_SYSTEM_UPGRADE:-0}" != 1 ]]; then
        log_info "Leaving installed system packages unchanged (use --allow-system-upgrade)."
        return 0
    fi
    local status=0
    slackware_pkg upgrade-all || status=$?
    # Newer slackpkg releases return 20 when no upgrades are available.
    if [[ $status == 20 ]]; then
        log_info "No system upgrades available"
        return 0
    fi
    if [[ $status -ne 0 ]]; then
        log_warning "slackpkg upgrade-all exited $status; the system may be partially updated"
        hb_json_add_error "system package upgrade failed (exit $status)"
        return "$status"
    fi
    hb_outcome "Would update system packages" "System updated"
}

# ── Package installation ───────────────────────────────────────────────────
install_slack_packages() {
    local -n packages_ref=$1
    local package_type="$2"
    local optional="${3:-0}"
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
    local failed=0 package pattern
    for package in "${packages_ref[@]}"; do
        # Check if already installed
        if slackware_installed "$package"; then
            log_info "$package already installed"
            continue
        fi
        if [[ "$optional" == 1 && "${HONEY_BADGER_ALLOW_THIRD_PARTY_REPOS:-0}" != 1 ]] &&
           ! slackware_cached_package "$package"; then
            log_warning "Optional tool $package is not in cached native repositories; skipped."
            continue
        fi
        if ! pattern=$(slackware_package_pattern "$package"); then
            log_error "Invalid Slackware package name: $package"
            return 1
        fi
        if slackware_pkg install "$pattern" &&
           { hb_dry_run || slackware_installed "$package"; }; then
            hb_json_add_package "$package"
            installed=$((installed + 1))
        elif [[ "${HONEY_BADGER_ALLOW_THIRD_PARTY_REPOS:-0}" == 1 ]] &&
             hb_slackware_tool sbopkg >/dev/null 2>&1 &&
             hb_sudo sbopkg -i "$package" -B &&
             slackware_installed "$package"; then
            hb_json_add_package "$package"
            installed=$((installed + 1))
        else
            log_warning "Could not confirm installation of $package"
            failed=$((failed + 1))
        fi
    done
    if [[ $failed -gt 0 ]]; then
        log_warning "Installed $installed $package_type packages ($failed failed)"
        hb_json_add_error "$failed $package_type packages failed"
        return 1
    else
        hb_outcome "Would install $installed $package_type packages" "Installed $installed $package_type packages"
    fi
}

# ── sbopkg setup ────────────────────────────────────────────────────────────
setup_sbopkg() {
    hb_next_step "Setting up sbopkg (SlackBuilds.org package tool)..."
    if [[ "${HONEY_BADGER_ALLOW_THIRD_PARTY_REPOS:-0}" != 1 ]]; then
        log_info "Skipping SlackBuilds.org setup (use --allow-third-party-repos)"
        return 0
    fi
    if hb_dry_run; then
        log_info "[DRY-RUN] Would install sbopkg and sync its repository"
        return 0
    fi
    if hb_slackware_tool sbopkg >/dev/null 2>&1; then
        log_info "sbopkg already installed"
        hb_sudo sbopkg -r || return 1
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
            return 1
        fi
    fi
    if [[ -z "$expected_sha256" ]]; then
        log_warning "Installing sbopkg without checksum verification (HONEY_BADGER_ALLOW_UNVERIFIED_DOWNLOADS=1)"
    fi

    local tmp_pkg
    tmp_pkg=$(mktemp /tmp/sbopkg.XXXXXX.tgz)
    hb_register_temp "$tmp_pkg"
    if hb_download "$sbopkg_url" "$tmp_pkg" "$expected_sha256"; then
        hb_sudo installpkg "$tmp_pkg" || return 1
        rm -f "$tmp_pkg"
        hb_sudo sbopkg -r || return 1
        log_success "sbopkg installed and repository synced"
    else
        rm -f "$tmp_pkg"
        log_warning "Could not download sbopkg; some packages may not be available"
        hb_json_add_error "sbopkg download failed"
        return 1
    fi
}

# ── Main installation by type ──────────────────────────────────────────────
install_packages_by_type() {
    local install_type="${HONEY_BADGER_INSTALL_TYPE:-full}"
    log_info "Installation type: $install_type"
    install_slack_packages BASE_PACKAGES "base utilities" || return 1
    install_slack_packages CLI_TOOLS_PACKAGES "base tools" 1 || return 1
    case "$install_type" in
        "full")
            install_slack_packages DEVELOPER_PACKAGES "developer" || return 1
            install_slack_packages APPLICATIONS_PACKAGES "applications" || return 1
            ;;
        "developer")
            install_slack_packages DEVELOPER_PACKAGES "developer" || return 1
            ;;
        "apps")
            install_slack_packages APPLICATIONS_PACKAGES "applications" || return 1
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
    if ! hb_component_enabled dev || hb_skip_component docker; then
        log_info "Skipping Docker setup"
        return 0
    fi

    hb_next_step "Setting up Docker for Slackware..."
    if ! command -v docker >/dev/null 2>&1; then
        if [[ "${HONEY_BADGER_ALLOW_THIRD_PARTY_REPOS:-0}" != 1 ]]; then
            log_info "Skipping Docker: installing from SlackBuilds.org requires authorization."
            return 0
        fi
        if ! hb_dry_run && ! hb_slackware_tool sbopkg >/dev/null 2>&1; then
            hb_json_add_error "Docker installation requires sbopkg"
            log_error "Docker installation requires sbopkg."
            return 1
        fi
        if ! hb_sudo sbopkg -i docker -B ||
           { ! hb_dry_run && ! command -v docker >/dev/null 2>&1; }; then
            hb_json_add_error "Docker installation via sbopkg failed"
            log_error "Could not confirm Docker installation."
            return 1
        fi
    fi

    if hb_dry_run; then
        log_info "[DRY-RUN] Would enable and start the Docker service"
        return 0
    fi
    if [[ ! -f /etc/rc.d/rc.docker ]] ||
       ! hb_sudo chmod +x /etc/rc.d/rc.docker ||
       ! hb_sudo /etc/rc.d/rc.docker start; then
        log_error "Could not enable and start the Docker service."
        hb_json_add_error "Docker service setup failed"
        return 1
    fi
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
            full)      hb_set_total_steps 14 ;;
            developer) hb_set_total_steps 13 ;;
            apps)      hb_set_total_steps 9 ;;
            minimal)   hb_set_total_steps 8 ;;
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
        hb_phase docker setup_docker_slackware
        if hb_component_enabled dev; then
            hb_phase dev setup_development_environment
        fi
    fi
    show_post_install
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi
