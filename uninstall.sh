#!/usr/bin/env bash
# Ratel Forge - Uninstall Script
# Removes Ratel Forge configurations and utility scripts using the rollback manifest.
# Does NOT remove system packages (use your distro's package manager for that).

set -euo pipefail

# ── Color support ────────────────────────────────────────────────────────────
if [[ -n "${NO_COLOR:-}" ]] || [[ ! -t 1 ]]; then
    RED='' GREEN='' YELLOW='' CYAN='' BOLD='' NC=''
else
    RED='\033[0;31m' GREEN='\033[0;32m' YELLOW='\033[0;33m'
    CYAN='\033[0;36m' BOLD='\033[1m' NC='\033[0m'
fi

log_info()    { echo -e "${CYAN}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[SUCCESS]${NC} $1"; }
log_warning() { echo -e "${YELLOW}[WARNING]${NC} $1"; }
log_error()   { echo -e "${RED}[ERROR]${NC} $1"; }

# ── Help ─────────────────────────────────────────────────────────────────────
if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
    cat << 'EOF'
Usage: uninstall.sh [--dry-run]

Removes Ratel Forge customizations:
  • Utility commands (~/.local/bin/honey-badger-*)
  • Shell completion (~/.local/share/bash-completion/completions/honey-badger)
  • Nano configuration (~/.nanorc, ~/.nano/)
  • Shell fragments (~/.config/ratel/shell) and readline settings (~/.inputrc)
  • CLI tool configuration (bat, ripgrep, tmux, EditorConfig)
  • Restores backed-up config files it owns, or preserves them when edited
  • Removes third-party package repositories Ratel Forge recorded as its own
  • Clears Ratel Forge data (~/.local/share/honey-badger/)

This script is also installed as `honey-badger-uninstall`, so removal works
without the Ratel Forge checkout.

Options:
  --dry-run   Show what would be removed without actually doing it
  --help      Show this help message

NOTE: System packages installed by Ratel Forge are NOT removed.
      Use your distribution's package manager to remove them.
EOF
    exit 0
fi

DRY_RUN=0
[[ "${1:-}" == "--dry-run" ]] && DRY_RUN=1

# ── Confirmation ─────────────────────────────────────────────────────────────
echo -e "${BOLD}${YELLOW}🦡 Ratel Forge Uninstaller 🦡${NC}"
echo ""

if [[ $DRY_RUN -eq 1 ]]; then
    log_info "DRY-RUN MODE: showing what would be removed"
    echo ""
fi

if [[ $DRY_RUN -eq 0 ]]; then
    echo -e "${YELLOW}This will remove Ratel Forge customizations from your system.${NC}"
    echo -e "${YELLOW}System packages will NOT be removed.${NC}"
    echo ""
    echo -n "Continue? [y/N]: "
    if ! read -r response; then
        echo ""
        log_info "No answer given (no terminal input); uninstall cancelled."
        exit 0
    fi
    case "$response" in
        [yY]|[yY][eE][sS]) ;;
        *) log_info "Uninstall cancelled."; exit 0 ;;
    esac
    echo ""
fi

removed=0

# ── Helper ───────────────────────────────────────────────────────────────────
# Portable SHA-256; empty when no implementation is available.
file_digest() {
    local file="$1"
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$file" 2>/dev/null | awk '{print $1}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$file" 2>/dev/null | awk '{print $1}'
    elif command -v openssl >/dev/null 2>&1; then
        openssl dgst -sha256 "$file" 2>/dev/null | awk '{print $NF}'
    fi
}

do_remove() {
    local target="$1"
    if [[ -e "$target" || -L "$target" ]]; then
        if [[ $DRY_RUN -eq 1 ]]; then
            log_info "Would remove: $target"
        else
            rm -rf "$target"
            log_success "Removed: $target"
        fi
        removed=$((removed + 1))
    fi
}

# Restore a pre-install backup only while the installed file is still ours.
# A file edited after installation is preserved, and the backup is left next
# to it so nothing the user wrote can be lost.
#   $2 (optional) digest recorded at install time; when present it is
#   authoritative, because a marker survives edits while content does not.
do_restore_or_remove() {
    local target="$1" expected="${2:-}"
    if [[ -n "$expected" && "$expected" != "-" && -f "$target" ]]; then
        local actual
        actual="$(file_digest "$target")"
        if [[ -n "$actual" && "$actual" != "$expected" ]]; then
            log_info "Leaving $target (modified after install); backup kept at ${target}.hb-backup"
            return 0
        fi
        if [[ -f "${target}.hb-backup" ]]; then
            do_restore_backup "${target}.hb-backup"
        else
            do_remove "$target"
        fi
        return 0
    fi
    if [[ ! -f "${target}.hb-backup" ]]; then
        do_remove "$target"
        return 0
    fi
    if [[ -e "$target" && -s "$target" ]] &&
        ! head -n 5 "$target" 2>/dev/null |
            grep -qF -e "Managed by Ratel Forge" -e "Honey Badger OS - Enhanced nano configuration"; then
        log_info "Leaving $target (edited after install); backup kept at ${target}.hb-backup"
        return 0
    fi
    do_restore_backup "${target}.hb-backup"
}

# Remove a file only when Ratel Forge created it. A recorded digest is
# authoritative; the marker check is only a fallback for older installs.
do_remove_if_managed() {
    local target="$1" expected="${2:-}"
    if [[ ! -f "$target" ]]; then
        return 0
    fi
    if [[ -n "$expected" && "$expected" != "-" ]]; then
        local actual
        actual="$(file_digest "$target")"
        if [[ -n "$actual" && "$actual" != "$expected" ]]; then
            log_info "Leaving $target (modified after install)"
            return 0
        fi
        do_remove "$target"
        return 0
    fi
    if head -n 5 "$target" 2>/dev/null | grep -qF "Managed by Ratel Forge"; then
        do_remove "$target"
    else
        log_info "Leaving $target (not managed by Ratel Forge)"
    fi
}

do_restore_backup() {
    local backup="$1"
    local original="${backup%.hb-backup}"
    if [[ -f "$backup" ]]; then
        if [[ $DRY_RUN -eq 1 ]]; then
            log_info "Would restore: $backup -> $original"
        else
            mv "$backup" "$original"
            log_success "Restored: $original"
        fi
        removed=$((removed + 1))
    fi
}

# Remove a managed line from ~/.bashrc. fixed|regex selects the match mode.
clean_bashrc() {
    local label="$1" pattern="$2" mode="${3:-fixed}" matched=0
    if [[ "$mode" == "regex" ]]; then
        grep -Eq "$pattern" "$HOME/.bashrc" 2>/dev/null && matched=1
    else
        grep -Fqx "$pattern" "$HOME/.bashrc" 2>/dev/null && matched=1
    fi
    [[ $matched -eq 1 ]] || return 0

    if [[ $DRY_RUN -eq 1 ]]; then
        log_info "Would remove from .bashrc: $label"
    else
        if [[ "$mode" == "regex" ]]; then
            sed -E "\\|$pattern|d" "$HOME/.bashrc" > "$HOME/.bashrc.tmp" || true
        else
            grep -Fxv "$pattern" "$HOME/.bashrc" > "$HOME/.bashrc.tmp" || true
        fi
        mv "$HOME/.bashrc.tmp" "$HOME/.bashrc"
        log_success "Removed from .bashrc: $label"
    fi
    removed=$((removed + 1))
}

# ── Rollback manifest ───────────────────────────────────────────────────────
# Digest-recording installs are authoritative. Paths handled here are skipped
# by the legacy fixed list below, so an edited file is never second-guessed.
MANIFEST="$HOME/.local/share/honey-badger/rollback-manifest"
declare -A HANDLED=()

if [[ -f "$MANIFEST" ]]; then
    log_info "Processing rollback manifest..."
    while IFS= read -r line; do
        [[ "$line" =~ ^# ]] && continue
        [[ -z "$line" ]] && continue
        rest=""
        digest=""
        target=""
        case "$line" in
            FILE:*)
                # New entries are FILE:<sha256|->:<path>; older ones are FILE:<path>.
                rest="${line#FILE:}"
                digest=""
                if [[ "$rest" =~ ^([0-9a-fA-F]{64}):(.+)$ ]]; then
                    digest="${BASH_REMATCH[1]}"
                    target="${BASH_REMATCH[2]}"
                else
                    target="$rest"
                fi
                case "$target" in
                    "$HOME"/*)
                        HANDLED["$target"]=1
                        if [[ -f "${target}.hb-backup" ]]; then
                            do_restore_or_remove "$target" "$digest"
                        else
                            do_remove_if_managed "$target" "$digest"
                        fi
                        ;;
                    *)
                        log_warning "Leaving manifest entry outside $HOME: $target"
                        ;;
                esac
                ;;
            GROUP:*:*)
                group="${line#GROUP:}"
                user="${group#*:}"
                group="${group%%:*}"
                if [[ $DRY_RUN -eq 1 ]]; then
                    log_info "Would remove user $user from group $group"
                else
                    sudo gpasswd -d "$user" "$group" 2>/dev/null || true
                    log_success "Removed $user from group $group"
                fi
                removed=$((removed + 1))
                ;;
            PACKAGE:*)
                # Log but don't auto-remove packages (safety)
                log_info "Skipping package removal (manual): ${line#PACKAGE:}"
                ;;
        esac
    done < "$MANIFEST"
fi

# Paths from installs predating digest recording. Skipped when the manifest
# already handled them.
log_info "Checking generated configuration..."
for legacy in "$HOME/.nanorc" "$HOME/.inputrc" "$HOME/.editorconfig" \
              "$HOME/.config/bat/config" "$HOME/.config/ripgrep/config" \
              "$HOME/.config/tmux/tmux.conf"; do
    if [[ -z "${HANDLED[$legacy]:-}" ]]; then
        do_restore_or_remove "$legacy"
    fi
done
do_remove "$HOME/.config/ratel"
if [[ -z "${HANDLED[$HOME/.config/git/ignore]:-}" ]]; then
    do_remove_if_managed "$HOME/.config/git/ignore"
fi

# ── Remove shell completion ─────────────────────────────────────────────────
log_info "Checking shell completion..."
do_remove "${BASH_COMPLETION_USER_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/bash-completion}/completions/honey-badger"

# ── Remove managed third-party repositories ────────────────────────────────
# Only repositories recorded with owner=ratelforge are touched, and a keyring
# is removed only when no remaining source still refers to it.
REPO_REGISTRY="$HOME/.local/share/honey-badger/repositories.tsv"
if [[ -f "$REPO_REGISTRY" ]]; then
    log_info "Checking managed third-party repositories..."
    while IFS=$'\t' read -r publisher url compat fingerprint verification source_file keyring_file _owner; do
        [[ "$publisher" == \#* ]] && continue
        [[ -n "$publisher" ]] || continue
        [[ "$_owner" == "ratelforge" ]] || continue

        case "$source_file" in
            /etc/apt/*)
                if [[ -f "$source_file" ]]; then
                    if [[ $DRY_RUN -eq 1 ]]; then
                        log_info "Would remove repository source: $source_file ($publisher)"
                    else
                        sudo rm -f "$source_file" 2>/dev/null || true
                        log_success "Removed repository source: $source_file ($publisher)"
                    fi
                    removed=$((removed + 1))
                fi
                ;;
            *)
                log_warning "Leaving unmanaged repository path: $source_file"
                continue
                ;;
        esac

        case "$keyring_file" in
            /etc/apt/keyrings/*|/usr/share/keyrings/*)
                [[ -f "$keyring_file" ]] || continue
                if grep -RqsF "$keyring_file" /etc/apt/sources.list /etc/apt/sources.list.d 2>/dev/null; then
                    log_info "Keeping $keyring_file (still used by another source)"
                    continue
                fi
                if [[ $DRY_RUN -eq 1 ]]; then
                    log_info "Would remove keyring: $keyring_file"
                else
                    sudo rm -f "$keyring_file" 2>/dev/null || true
                    log_success "Removed keyring: $keyring_file"
                fi
                removed=$((removed + 1))
                ;;
            -) : ;;
            *) log_warning "Leaving unexpected keyring path: $keyring_file" ;;
        esac
    done < "$REPO_REGISTRY"
fi

# ── Remove Ratel Forge data directory ──────────────────────────────────────
log_info "Checking Ratel Forge data..."
do_remove "$HOME/.local/share/honey-badger"

# ── Clean bashrc additions ──────────────────────────────────────────────────
if [[ -f "$HOME/.bashrc" ]]; then
    log_info "Checking bashrc for Ratel Forge additions..."
    # shellcheck disable=SC2016  # patterns are matched literally against ~/.bashrc
    clean_bashrc 'export EDITOR=nano' 'export EDITOR=nano'
    clean_bashrc 'export VISUAL=nano' 'export VISUAL=nano'
    # shellcheck disable=SC2016  # matched literally against ~/.bashrc
    clean_bashrc 'local bin PATH' 'export PATH="$HOME/.local/bin:$PATH"'
    # shellcheck disable=SC2016  # matched literally against ~/.bashrc
    clean_bashrc 'npm global PATH (literal)' 'export PATH=~/.npm-global/bin:$PATH'
    clean_bashrc 'npm global PATH (expanded)' '^export PATH="?.*/\.npm-global/bin:[$]PATH"?$' regex
    clean_bashrc 'shell fragment header' '# Ratel Forge shell configuration'
    # shellcheck disable=SC2016  # matched literally against ~/.bashrc
    clean_bashrc 'shell fragment loader' 'for f in "${XDG_CONFIG_HOME:-$HOME/.config}"/ratel/shell/*.sh; do [ -r "$f" ] && . "$f"; done'

    # Restore the pre-install file only when nothing but managed lines were in
    # it; otherwise keep the current file and leave the backup for inspection.
    if [[ -f "$HOME/.bashrc.hb-backup" ]]; then
        if [[ ! -s "$HOME/.bashrc" ]] || ! grep -q '[^[:space:]]' "$HOME/.bashrc" 2>/dev/null; then
            if [[ $DRY_RUN -eq 1 ]]; then
                log_info "Would restore: $HOME/.bashrc.hb-backup -> $HOME/.bashrc"
            else
                mv "$HOME/.bashrc.hb-backup" "$HOME/.bashrc"
                log_success "Restored: $HOME/.bashrc"
            fi
            removed=$((removed + 1))
        else
            log_info "Left the pre-install backup at ~/.bashrc.hb-backup (current .bashrc has user edits)"
        fi
    fi
fi

# ── Summary ─────────────────────────────────────────────────────────────────
echo ""
if [[ $DRY_RUN -eq 1 ]]; then
    log_info "Dry run complete. $removed items would be affected."
else
    if [[ $removed -gt 0 ]]; then
        log_success "Uninstall complete. $removed items removed."
        log_info "Restart your terminal or run: source ~/.bashrc"
        # Never imply a full rollback: packages stay, and files you edited stay.
        log_info "Installed packages were left in place; remove them with your package manager."
        log_info "Files you edited after installation were kept, with their backups."
    else
        log_info "Nothing to remove — Ratel Forge is not installed or already cleaned up."
    fi
fi
