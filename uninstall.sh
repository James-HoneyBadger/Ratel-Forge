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
    [[ -n "$target" && "$target" != "/" ]] || return 1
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

# A privileged path from the registry is only actionable when it is a regular
# file whose real parent is the expected directory. This rejects symlinks and
# ".." traversal planted in a user-writable registry.
_path_under() {
    local path="$1" parent="$2" resolved
    [[ -f "$path" && ! -L "$path" ]] || return 1
    resolved="$(cd -P "$(dirname "$path")" 2>/dev/null && pwd -P)" || return 1
    [[ "$resolved" == "$parent" && "${path##*/}" != *[!A-Za-z0-9._-]* ]]
}

# Re-prove ownership from content: one active legacy line whose URL field and
# signed-by option match the recorded values exactly.
_source_matches_record() {
    local file="$1" url="$2" keyring="$3"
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

# Restore a pre-install backup only while the installed file is still ours.
# A file edited after installation is preserved, and the backup is left next
# to it so nothing the user wrote can be lost.
#   $2 (optional) digest recorded at install time; when present it is
#   authoritative, because a marker survives edits while content does not.
do_restore_or_remove() {
    local target="$1" expected="${2:-}"
    # Manifest entries are files. Never recurse into a directory because a
    # stale or hand-edited entry names one.
    if [[ ! -f "$target" && ! -L "$target" ]]; then
        return 0
    fi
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
        local tmp
        tmp="$(mktemp "${HOME}/.bashrc.hb.XXXXXX" 2>/dev/null)" || {
            log_warning "Could not create a temporary file to clean ~/.bashrc"
            return 0
        }
        local rc=0
        if [[ "$mode" == "regex" ]]; then
            grep -Ev "$pattern" "$HOME/.bashrc" > "$tmp" || rc=$?
        else
            grep -Fxv "$pattern" "$HOME/.bashrc" > "$tmp" || rc=$?
        fi
        # grep exits 1 when no lines are left, which is the intended outcome.
        if [[ $rc -gt 1 ]]; then
            log_warning "Could not read ~/.bashrc; leaving it unchanged"
            rm -f "$tmp"
            return 0
        fi
        chmod --reference="$HOME/.bashrc" "$tmp" 2>/dev/null || chmod 0644 "$tmp"
        if ! mv -f "$tmp" "$HOME/.bashrc"; then
            rm -f "$tmp"
            log_warning "Could not update ~/.bashrc"
            return 0
        fi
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
                elif sudo gpasswd -d "$user" "$group" 2>/dev/null; then
                    log_success "Removed $user from group $group"
                else
                    log_warning "Could not remove $user from group $group"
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
# Only the fragments directory is ours. Remove known fragment files through
# the manifest/legacy checks, then the directory itself only when empty.
if [[ -d "$HOME/.config/ratel/shell" ]]; then
    for fragment in 00-env.sh 10-aliases.sh 20-tools.sh; do
        if [[ -z "${HANDLED[$HOME/.config/ratel/shell/$fragment]:-}" ]]; then
            do_remove_if_managed "$HOME/.config/ratel/shell/$fragment"
        fi
    done
    rmdir "$HOME/.config/ratel/shell" 2>/dev/null || true
fi
rmdir "$HOME/.config/ratel" 2>/dev/null || true
# Nano's backup directory is removed only while empty; user snippets survive.
rmdir "$HOME/.nano/backups" 2>/dev/null || true
rmdir "$HOME/.nano" 2>/dev/null || true
if [[ -z "${HANDLED[$HOME/.config/git/ignore]:-}" ]]; then
    do_remove_if_managed "$HOME/.config/git/ignore"
fi

# ── Remove shell completion ─────────────────────────────────────────────────
log_info "Checking shell completion..."
completion="${BASH_COMPLETION_USER_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/bash-completion}/completions/honey-badger"
if [[ -z "${HANDLED[$completion]:-}" && -f "$completion" ]] &&
   grep -q 'honey-badger' "$completion" 2>/dev/null; then
    do_remove "$completion"
elif [[ -n "${HANDLED[$completion]:-}" ]]; then
    : # handled from its recorded digest above
fi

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
            /etc/apt/sources.list.d/*.list)
                [[ -f "$source_file" ]] || continue
                if ! _path_under "$source_file" /etc/apt/sources.list.d; then
                    log_warning "Leaving unsafe repository path: $source_file"
                    continue
                fi
                if [[ "$keyring_file" != "-" ]] &&
                   ! _source_matches_record "$source_file" "$url" "$keyring_file"; then
                    log_warning "Leaving $source_file (content no longer matches the registry record)"
                    continue
                fi
                if [[ $DRY_RUN -eq 1 ]]; then
                    log_info "Would remove repository source: $source_file ($publisher)"
                elif sudo rm -f -- "$source_file" 2>/dev/null; then
                    log_success "Removed repository source: $source_file ($publisher)"
                else
                    log_warning "Could not remove repository source: $source_file"
                    continue
                fi
                removed=$((removed + 1))
                ;;
            *)
                log_warning "Leaving unmanaged repository path: $source_file"
                continue
                ;;
        esac

        case "$keyring_file" in
            /etc/apt/keyrings/*|/usr/share/keyrings/*)
                [[ -f "$keyring_file" ]] || continue
                keyring_parent=""
                case "$keyring_file" in
                    /etc/apt/keyrings/*)   keyring_parent=/etc/apt/keyrings ;;
                    *)                     keyring_parent=/usr/share/keyrings ;;
                esac
                if ! _path_under "$keyring_file" "$keyring_parent"; then
                    log_warning "Leaving unsafe keyring path: $keyring_file"
                    continue
                fi
                if grep -RqsF "$keyring_file" /etc/apt/sources.list /etc/apt/sources.list.d 2>/dev/null; then
                    log_info "Keeping $keyring_file (still used by another source)"
                    continue
                fi
                if [[ $DRY_RUN -eq 1 ]]; then
                    log_info "Would remove keyring: $keyring_file"
                elif sudo rm -f -- "$keyring_file" 2>/dev/null; then
                    log_success "Removed keyring: $keyring_file"
                else
                    log_warning "Could not remove keyring: $keyring_file"
                    continue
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
