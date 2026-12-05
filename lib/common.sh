#!/usr/bin/env bash
# shellcheck disable=SC2034  # Variables are consumed by the sourcing script
# shellcheck disable=SC2088  # Tilde strings are human-readable labels, not paths
set -euo pipefail

# Ratel Forge - Shared library entry point
# ---------------------------------------------------------------------------
# Loads the UI layer, runtime configuration, and the editor/utility layers,
# then provides the core runtime: sudo wrapper, progress, locking, checkpoints,
# rollback manifest, JSON summary, network checks, service management, and the
# development-environment helpers.
#
# Source this file at the top of each distro script:
#   source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/lib/common.sh"
# ---------------------------------------------------------------------------

# Prevent double-sourcing
[[ -n "${_HONEY_BADGER_COMMON_LOADED:-}" ]] && return 0
readonly _HONEY_BADGER_COMMON_LOADED=1

# Generated state (logs, registry, metadata, shell fragments) is private to
# the installing user. Explicit `install -m` calls still set public modes where
# a consumer such as bash-completion or apt needs them.
umask 077

# ── Project root detection (needed to locate the layer modules) ─────────────
if [[ -z "${HONEY_BADGER_ROOT:-}" ]]; then
    HONEY_BADGER_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fi

# ── UI layer (colours, glyphs, logging, prompts, banner) ─────────────────────
# shellcheck source=lib/ui.sh
source "$HONEY_BADGER_ROOT/lib/ui.sh"
# shellcheck source=lib/packages.sh
source "$HONEY_BADGER_ROOT/lib/packages.sh"
# shellcheck source=lib/repos.sh
source "$HONEY_BADGER_ROOT/lib/repos.sh"

# ── Source config file (with key validation) ────────────────────────────────
_HB_VALID_CONFIG_KEYS=(
    HONEY_BADGER_VERSION HONEY_BADGER_CODENAME HONEY_BADGER_BUILD_DATE
    EDITOR VISUAL
    HONEY_BADGER_DEV_MODE
    HONEY_BADGER_SKIP_DOCKER HONEY_BADGER_SKIP_PYTHON
    HONEY_BADGER_SKIP_NODE HONEY_BADGER_SKIP_NANO HONEY_BADGER_SKIP_SHELL
    HONEY_BADGER_SKIP_GIT
    HONEY_BADGER_GIT_USERNAME HONEY_BADGER_GIT_EMAIL
    HONEY_BADGER_LOG_COUNT HONEY_BADGER_NETWORK_TIMEOUT
    HONEY_BADGER_MIN_DISK_GB
    HONEY_BADGER_NPM_GLOBAL_PATH
    HONEY_BADGER_SYSTEM_UPGRADE HONEY_BADGER_ALLOW_DOCKER_GROUP
    HONEY_BADGER_ALLOW_THIRD_PARTY_REPOS HONEY_BADGER_ALLOW_UNVERIFIED_KEYS
)

_hb_validate_config() {
    local config_file="$1"
    local line var_name valid key value
    # A value may be a bare word, a single-quoted string, or a double-quoted
    # string holding plain text plus ${VAR} / ${VAR:-default} references.
    # Nothing else is allowed: `KEY=value command` would run a command when
    # the file is sourced, which a metacharacter scan alone does not catch.
    local safe_chars='[A-Za-z0-9_./:@,+~-]'
    # shellcheck disable=SC2016  # literal regex: `$` matches an expansion
    local param_ref='\$(\{[A-Za-z_][A-Za-z0-9_]*\}|[A-Za-z_][A-Za-z0-9_]*)'
    local safe_text="(${safe_chars}|${param_ref})*"
    local default_ref='\$\{[A-Za-z_][A-Za-z0-9_]*(:-'"${safe_text}"')?\}'
    while IFS= read -r line; do
        # Skip comments and blank lines
        [[ "$line" =~ ^[[:space:]]*# ]] && continue
        [[ -z "${line// /}" ]] && continue

        # Only plain assignments are allowed: shell metacharacters could turn a
        # config line into arbitrary commands once the file is sourced.
        # shellcheck disable=SC2016  # these are literal metacharacters
        if [[ "$line" == *'$('* ]] || [[ "$line" == *'`'* ]] ||
           [[ "$line" == *';'* ]] || [[ "$line" == *'|'* ]] ||
           [[ "$line" == *'&'* ]] || [[ "$line" == *'>'* ]] ||
           [[ "$line" == *'<'* ]]; then
            printf 'SECURITY: Rejecting unsafe config line: %s\n' "$line" >&2
            return 1
        fi

        var_name="${line%%=*}"
        var_name="${var_name// /}"
        if [[ ! "$var_name" =~ ^[A-Za-z_][A-Za-z0-9_]*$ || "$line" != *=* ]]; then
            printf 'SECURITY: Rejecting malformed config line: %s\n' "$line" >&2
            return 1
        fi

        value="${line#*=}"
        value="${value%"${value##*[![:space:]]}"}"   # trim trailing whitespace
        if [[ "$value" == *' #'* ]]; then
            value="${value%% #*}"                   # drop an inline comment
        fi
        if [[ ! "$value" =~ ^\"(${safe_text}|${default_ref})*\"$ ]] &&
           [[ ! "$value" =~ ^\'[^\']*\'$ ]] &&
           [[ ! "$value" =~ ^${safe_chars}+$ ]]; then
            printf 'SECURITY: Rejecting unsafe config value: %s\n' "$line" >&2
            return 1
        fi

        valid=false
        for key in "${_HB_VALID_CONFIG_KEYS[@]}"; do
            if [[ "$var_name" == "$key" ]]; then
                valid=true
                break
            fi
        done
        if ! $valid; then
            printf 'SECURITY: Unknown config key %s in %s\n' "$var_name" "$config_file" >&2
            return 1
        fi
    done < "$config_file"
    return 0
}

if [[ -f "$HONEY_BADGER_ROOT/config/honey-badger-os.conf" ]]; then
    if _hb_validate_config "$HONEY_BADGER_ROOT/config/honey-badger-os.conf"; then
        while IFS= read -r line; do
            [[ "$line" =~ ^[[:space:]]*# ]] && continue
            [[ -z "${line//[[:space:]]/}" ]] && continue
            key="${line%%=*}"
            key="${key//[[:space:]]/}"
            value="${line#*=}"
            value="${value%"${value##*[![:space:]]}"}"
            if [[ "$value" == \"*\" || "$value" == \'*\' ]]; then
                value="${value:1:${#value}-2}"
            fi
            if [[ "$value" =~ ^\$\{([A-Za-z_][A-Za-z0-9_]*)(:-([^}]*))?\}$ ]]; then
                env_key="${BASH_REMATCH[1]}"
                default_value="${BASH_REMATCH[3]:-}"
                value="${!env_key:-$default_value}"
            elif [[ "$value" =~ ^\$([A-Za-z_][A-Za-z0-9_]*)$ ]]; then
                env_key="${BASH_REMATCH[1]}"
                value="${!env_key:-}"
            fi
            printf -v "$key" '%s' "$value"
        done < "$HONEY_BADGER_ROOT/config/honey-badger-os.conf"
    else
        echo "ERROR: Config file failed validation, using defaults" >&2
    fi
fi

# ── Verbosity control ───────────────────────────────────────────────────────
# Levels: 0=quiet (errors only), 1=normal (default), 2=verbose (debug output)
HONEY_BADGER_VERBOSITY="${HONEY_BADGER_VERBOSITY:-1}"

# ── Dry-run support ─────────────────────────────────────────────────────────
HONEY_BADGER_DRY_RUN="${HONEY_BADGER_DRY_RUN:-0}"

# ── Dev mode (from config) ──────────────────────────────────────────────────
# When HONEY_BADGER_DEV_MODE=true: skip confirmations, enable verbose logging
if [[ "${HONEY_BADGER_DEV_MODE:-false}" == "true" ]]; then
    HONEY_BADGER_VERBOSITY=2
fi

# ── Logging setup ────────────────────────────────────────────────────────────
# Dry runs must not write under $HOME, so their logs go to a temporary
# directory; real runs keep a rotating history in the data directory.
if [[ "${HONEY_BADGER_DRY_RUN:-0}" == "1" ]]; then
    _HB_LOG_DIR="${TMPDIR:-/tmp}/honeybadger-dry-run-$(id -u)"
    # A predictable shared path could be a symlink planted by another user.
    if [[ -L "$_HB_LOG_DIR" ]]; then
        _HB_LOG_DIR="$(mktemp -d 2>/dev/null || printf '%s' "${TMPDIR:-/tmp}")"
    fi
else
    _HB_LOG_DIR="${HOME}/.local/share/honey-badger/logs"
fi
mkdir -p "$_HB_LOG_DIR" 2>/dev/null || _HB_LOG_DIR="/tmp"

# Configurable log rotation count (default 5); reject non-numeric or zero.
_HB_LOG_KEEP="${HONEY_BADGER_LOG_COUNT:-5}"
if [[ ! "$_HB_LOG_KEEP" =~ ^[0-9]+$ ]] || (( _HB_LOG_KEEP < 1 )); then
    _HB_LOG_KEEP=5
fi

# Rotate logs: keep last N runs
_hb_rotate_logs() {
    local log_dir="$1"
    local keep="${_HB_LOG_KEEP}"
    local -a old_logs=()
    # Collect log files sorted oldest-first
    while IFS= read -r -d '' f; do
        old_logs+=("$f")
    done < <(find "$log_dir" -maxdepth 1 -name 'honeybadger-*.log' -type f -print0 2>/dev/null | sort -z)
    local count=${#old_logs[@]}
    local max_keep=$((keep - 1))
    if [[ $count -gt $max_keep ]]; then
        local to_remove=$((count - max_keep))
        for ((i = 0; i < to_remove; i++)); do
            rm -f "${old_logs[$i]}"
        done
    fi
}

_hb_rotate_logs "$_HB_LOG_DIR"

# Default log file with timestamp. Logging helpers create it on first write,
# so runs that log nothing leave no empty file behind.
: "${LOG_FILE:=${_HB_LOG_DIR}/honeybadger-$(date +%Y%m%d-%H%M%S).log}"

# Administrative tools may be outside a Slackware user's PATH.
hb_slackware_tool() {
    case "$1" in
        slackpkg|sbopkg|installpkg|upgradepkg|removepkg) ;;
        *) return 1 ;;
    esac
    local dir
    for dir in /usr/sbin /sbin /usr/bin /bin; do
        if [[ -x "$dir/$1" ]]; then
            printf '%s\n' "$dir/$1"
            return 0
        fi
    done
    return 1
}

# Wrap sudo: in dry-run mode, print the command instead of executing it
hb_sudo() {
    if [[ "$HONEY_BADGER_DRY_RUN" == "1" ]]; then
        log_info "[DRY-RUN] sudo $*"
        # Drain stdin so pipelines such as `cmd | hb_sudo tee file` do not
        # die with SIGPIPE under `set -o pipefail`.
        if [[ ! -t 0 ]]; then
            cat >/dev/null 2>&1 || true
        fi
        return 0
    fi
    # The installer's private umask (077) must not leak into package managers:
    # dnf5 writes system state that unprivileged queries must still read, and a
    # 0600 state file makes every later `dnf info` fail.
    local tool
    if [[ "${HONEY_BADGER_DISTRO:-}" == slackware ]]; then
        case "$1" in
            slackpkg|sbopkg|installpkg|upgradepkg|removepkg)
                tool=$(hb_slackware_tool "$1") || {
                    log_error "$1 not found in a system administrative directory"
                    return 127
                }
                shift
                set -- "$tool" "$@"
                ;;
        esac
    fi
    ( umask 022; sudo "$@" )
}

# ── Progress tracking ───────────────────────────────────────────────────────
_HB_STEP_CURRENT=0
_HB_STEP_TOTAL=0

hb_set_total_steps() {
    _HB_STEP_TOTAL="$1"
    _HB_STEP_CURRENT=0
}

hb_next_step() {
    _HB_STEP_CURRENT=$((_HB_STEP_CURRENT + 1))
    # Some flows add steps dynamically (AUR helpers, repositories). Keep the
    # denominator honest instead of printing "[13/12]".
    if [[ $_HB_STEP_TOTAL -gt 0 && $_HB_STEP_CURRENT -gt $_HB_STEP_TOTAL ]]; then
        _HB_STEP_TOTAL=$_HB_STEP_CURRENT
    fi
    local prefix=""
    if [[ $_HB_STEP_TOTAL -gt 0 ]]; then
        prefix="[${_HB_STEP_CURRENT}/${_HB_STEP_TOTAL}] "
    elif [[ $_HB_STEP_CURRENT -gt 0 ]]; then
        prefix="[${_HB_STEP_CURRENT}] "
    fi
    log_step "${prefix}$1"
}


# ── Lock file (prevent concurrent runs) ─────────────────────────────────────
# Kept under the user's data directory: a fixed name in /tmp can be pre-created
# as a symlink by another local user, and `>` would then truncate the target.
_HB_LOCK_FILE="${HOME}/.local/share/honey-badger/install.lock"
_HB_LOCK_FD=""

hb_acquire_lock() {
    # A dry run must not create directories or files under the user's home.
    hb_dry_run && return 0
    mkdir -p "$(dirname "$_HB_LOCK_FILE")" 2>/dev/null || true
    # Append mode never truncates, and the file is never unlinked below, so a
    # concurrently starting run always contends for the same inode.
    if ! exec 9>>"$_HB_LOCK_FILE"; then
        log_warning "Cannot open the lock file ($_HB_LOCK_FILE); continuing without it"
        return 0
    fi
    if ! command -v flock >/dev/null 2>&1; then
        log_debug "flock is unavailable; continuing without process locking"
        return 0
    fi
    if ! flock -n 9; then
        log_error "Another Ratel Forge installation is already running."
        log_error "The lock is released when that run exits; wait for it to finish."
        exit 1
    fi
    _HB_LOCK_FD=9
    printf '%s\n' "$$" >&9
    log_debug "Lock acquired (PID $$)"
}

hb_release_lock() {
    if [[ -n "$_HB_LOCK_FD" ]]; then
        flock -u 9 2>/dev/null || true
        log_debug "Lock released"
    fi
}

# ── Signal trapping & cleanup ───────────────────────────────────────────────
declare -a _HB_TEMP_FILES=()

hb_register_temp() {
    _HB_TEMP_FILES+=("$1")
}

_hb_cleanup() {
    local exit_code=$?
    # Remove registered temp files
    for f in "${_HB_TEMP_FILES[@]:-}"; do
        if [[ -n "$f" ]]; then
            # Registered temporaries may be files or disposable directories.
            if [[ -d "$f" && ! -L "$f" ]]; then
                rm -rf -- "$f" 2>/dev/null || true
            else
                rm -f -- "$f" 2>/dev/null || true
            fi
        fi
    done
    # Release lock
    hb_release_lock
    # Save checkpoint on non-zero exit
    if [[ $exit_code -ne 0 && $_HB_STEP_CURRENT -gt 0 ]]; then
        _hb_save_checkpoint
        log_warning "Installation interrupted during step ${_HB_STEP_CURRENT}/${_HB_STEP_TOTAL}"
        log_info "Re-run the installer (add --resume to skip completed phases) to continue."
        log_info "Installation log: ${LOG_FILE}"
    fi
    exit "$exit_code"
}

trap '_hb_cleanup' EXIT
trap 'log_error "Installation interrupted by user (Ctrl+C)"; log_info "Log file: ${LOG_FILE}"; exit 130' INT TERM

# ── Config backup ────────────────────────────────────────────────────────────
# Back up a file before overwriting. Creates <file>.hb-backup if no backup exists yet.
hb_backup_file() {
    local file="$1"
    [[ "${HONEY_BADGER_DRY_RUN:-0}" == "1" ]] && return 0
    if [[ -f "$file" && ! -f "${file}.hb-backup" ]]; then
        cp "$file" "${file}.hb-backup"
        log_debug "Backed up $file -> ${file}.hb-backup"
        hb_json_add_config "backup:${file}.hb-backup"
    fi
}

# ── Checkpoint / resume ─────────────────────────────────────────────────────
_HB_CHECKPOINT_FILE="${HOME}/.local/share/honey-badger/checkpoint"

_hb_save_checkpoint() {
    # Checkpoints are resumable state for real runs; a dry run leaves none.
    hb_dry_run && return 0
    mkdir -p "$(dirname "$_HB_CHECKPOINT_FILE")" 2>/dev/null || true
    cat > "$_HB_CHECKPOINT_FILE" << ENDCP
CHECKPOINT_STEP=${_HB_STEP_CURRENT}
CHECKPOINT_TOTAL=${_HB_STEP_TOTAL}
CHECKPOINT_DISTRO=${HONEY_BADGER_DISTRO:-unknown}
CHECKPOINT_TYPE=${HONEY_BADGER_INSTALL_TYPE:-unknown}
CHECKPOINT_TIME=$(date -u +%Y-%m-%dT%H:%M:%SZ)
ENDCP
}

hb_load_checkpoint() {
    local step=0
    if [[ -f "$_HB_CHECKPOINT_FILE" ]]; then
        # Parse the step instead of sourcing the file: state must never be
        # able to execute, and a truncated file must not abort the installer.
        step="$(sed -n 's/^CHECKPOINT_STEP=\([0-9][0-9]*\)$/\1/p' \
            "$_HB_CHECKPOINT_FILE" 2>/dev/null | head -n1)"
    fi
    [[ "$step" =~ ^[0-9]+$ ]] || step=0
    printf '%s' "$step"
}

hb_clear_checkpoint() {
    rm -f "$_HB_CHECKPOINT_FILE"
}

# ── Phase-level resume ──────────────────────────────────────────────────────
# Checkpoints record how far a run got; phases record which units of work
# completed, so `--resume` can skip them safely on the next run.
_HB_PHASE_FILE="${HOME}/.local/share/honey-badger/phases"

hb_phases_reset() {
    rm -f "$_HB_PHASE_FILE"
}

hb_phase_done() {
    [[ -f "$_HB_PHASE_FILE" ]] || return 1
    grep -Fxq "$1" "$_HB_PHASE_FILE" 2>/dev/null
}

hb_phase_mark_done() {
    local id="$1"
    hb_dry_run && return 0
    mkdir -p "$(dirname "$_HB_PHASE_FILE")" 2>/dev/null || true
    printf '%s\n' "$id" >>"$_HB_PHASE_FILE" 2>/dev/null || true
}

# Prepare resume state. Refuses to reuse state from a different distro or
# install type, because the completed phases would not mean the same thing.
hb_phases_init() {
    local type="$1"
    local distro="${HONEY_BADGER_DISTRO:-unknown}"
    local plan_signature
    plan_signature="${distro}|${type}|$(hb_effective_components)|${HONEY_BADGER_SKIP_DOCKER:-0}|${HONEY_BADGER_SKIP_PYTHON:-0}|${HONEY_BADGER_SKIP_NODE:-0}|${HONEY_BADGER_SKIP_NANO:-0}|${HONEY_BADGER_SKIP_SHELL:-0}|${HONEY_BADGER_SKIP_GIT:-0}|${HONEY_BADGER_SYSTEM_UPGRADE:-0}|${HONEY_BADGER_ALLOW_THIRD_PARTY_REPOS:-0}|${HONEY_BADGER_ALLOW_DOCKER_GROUP:-0}|${HONEY_BADGER_ALLOW_UNVERIFIED_KEYS:-0}|${HONEY_BADGER_ALLOW_UNVERIFIED_DOWNLOADS:-0}"
    if command -v sha256sum >/dev/null 2>&1; then
        plan_signature="$(printf '%s' "$plan_signature" | sha256sum | awk '{print $1}')"
    else
        plan_signature="$(printf '%s' "$plan_signature" | cksum | awk '{print $1}')"
    fi
    _HB_PLAN_SIGNATURE="$plan_signature"
    hb_dry_run && return 0

    if [[ "${HONEY_BADGER_RESUME:-0}" == "1" && -f "$_HB_PHASE_FILE" ]]; then
        if ! grep -Fxq "type:$type" "$_HB_PHASE_FILE" 2>/dev/null ||
           ! grep -Fxq "distro:$distro" "$_HB_PHASE_FILE" 2>/dev/null ||
           ! grep -Fxq "plan:$plan_signature" "$_HB_PHASE_FILE" 2>/dev/null; then
            log_warning "Resume state does not match this distro/type/plan; starting fresh"
            rm -f "$_HB_PHASE_FILE"
        fi
    elif [[ "${HONEY_BADGER_RESUME:-0}" != "1" ]]; then
        rm -f "$_HB_PHASE_FILE"
    fi

    if [[ ! -f "$_HB_PHASE_FILE" ]]; then
        mkdir -p "$(dirname "$_HB_PHASE_FILE")" 2>/dev/null || true
        {
            printf 'type:%s\n' "$type"
            printf 'distro:%s\n' "$distro"
            printf 'plan:%s\n' "$plan_signature"
        } >"$_HB_PHASE_FILE" 2>/dev/null || true
    fi
}

# hb_phase <id> <command> [args...]
# Runs a phase unless it already completed in a resumed run, then records it.
hb_phase() {
    local id="$1"
    shift
    if [[ "${HONEY_BADGER_RESUME:-0}" == "1" ]] && hb_phase_done "$id"; then
        log_info "Resume: skipping completed phase '$id'"
        return 0
    fi
    local status=0
    "$@"
    status=$?
    # Conditional callers can disable Bash errexit. Do not checkpoint failure.
    if (( status != 0 )); then
        log_error "Phase '$id' failed (exit $status)"
        return "$status"
    fi
    hb_phase_mark_done "$id"
}

# ── Rollback manifest ───────────────────────────────────────────────────────
_HB_ROLLBACK_FILE="${HOME}/.local/share/honey-badger/rollback-manifest"

hb_rollback_init() {
    [[ "${HONEY_BADGER_DRY_RUN:-0}" == "1" ]] && return 0
    mkdir -p "$(dirname "$_HB_ROLLBACK_FILE")" 2>/dev/null || true
    # Append a run header instead of truncating: a reinstall with a narrower
    # profile must not forget ownership of files installed by an earlier run.
    printf '# Ratel Forge Rollback Manifest - run %s\n' \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$_HB_ROLLBACK_FILE"
}

hb_rollback_add_group() {
    [[ "${HONEY_BADGER_DRY_RUN:-0}" == "1" ]] && return 0
    echo "GROUP:$1:$2" >> "$_HB_ROLLBACK_FILE"
}

# Record a file whose *current* content Ratel Forge manages. The digest lets
# uninstall tell an untouched managed file from one the user edited later, and
# is computed after the file is written so it describes our output.
hb_rollback_add_file() {
    [[ "${HONEY_BADGER_DRY_RUN:-0}" == "1" ]] && return 0
    local file="$1" digest="-"
    case "$file" in
        "$HOME"/*) ;;
        *) log_warning "Refusing to record rollback file outside the user home: $file"; return 1 ;;
    esac
    if [[ -f "$file" ]]; then
        digest="$(_hb_sha256 "$file")"
        [[ -n "$digest" ]] || digest="-"
    fi
    mkdir -p "$(dirname "$_HB_ROLLBACK_FILE")" 2>/dev/null || true
    printf 'FILE:%s:%s\n' "$digest" "$file" >> "$_HB_ROLLBACK_FILE"
}

# ── Verified downloads ──────────────────────────────────────────────────────
# Print the SHA-256 of a file using whichever implementation is available.
_hb_sha256() {
    local file="$1"
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$file" 2>/dev/null | awk '{print $1}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$file" 2>/dev/null | awk '{print $1}'
    elif command -v openssl >/dev/null 2>&1; then
        openssl dgst -sha256 "$file" 2>/dev/null | awk '{print $NF}'
    fi
}

# hb_verify_keyring_fingerprint <key-file> <fingerprint>...
# Succeeds when the file's primary key matches any expected fingerprint.
# Comparisons ignore case and spaces; the key never leaves the machine.
hb_verify_keyring_fingerprint() {
    local key_file="$1"
    shift
    local -a expected=("$@")
    local -a actual=()
    local homedir line candidate

    [[ -s "$key_file" ]] || { log_error "Signing key file is missing: $key_file"; return 1; }
    (( ${#expected[@]} > 0 )) || { log_error "No expected signing-key fingerprint supplied"; return 1; }
    if ! command -v gpg >/dev/null 2>&1; then
        log_error "gpg is required to verify the signing-key fingerprint"
        return 1
    fi

    homedir="$(mktemp -d 2>/dev/null)" || { log_error "Could not create a temporary GPG home"; return 1; }
    while IFS= read -r line; do
        actual+=("$line")
    done < <(gpg --homedir "$homedir" --batch --with-colons --show-keys "$key_file" 2>/dev/null |
        awk -F: '
            $1 == "pub" { want = 1; next }
            $1 == "sub" { want = 0; next }
            $1 == "fpr" && want { print $10; want = 0 }
        ')
    rm -rf "$homedir"

    if [[ ${#actual[@]} -eq 0 ]]; then
        log_error "Could not read any key fingerprint from $key_file"
        return 1
    fi

    for candidate in "${actual[@]}"; do
        candidate="${candidate// /}"
        candidate="${candidate^^}"
        for line in "${expected[@]}"; do
            line="${line// /}"
            line="${line^^}"
            [[ -n "$line" && "$candidate" == "$line" ]] && return 0
        done
    done

    log_error "Signing-key fingerprint did not match the expected value"
    return 1
}

# hb_download <url> <dest> [sha256]
# Fetches to a file, rejects empty responses, and verifies a SHA-256 when one
# is supplied. Set HONEY_BADGER_REQUIRE_CHECKSUMS=1 to fail closed when callers
# forget to pass one. In dry-run mode nothing is fetched.
hb_download() {
    local url="$1" dest="$2" expected_checksum="${3:-}"
    local timeout="${HONEY_BADGER_NETWORK_TIMEOUT:-3}"

    if hb_dry_run; then
        log_info "[DRY-RUN] Would download $url"
        return 0
    fi

    if command -v curl >/dev/null 2>&1; then
        # Restrict both the request and any redirect to HTTPS so a downgrade
        # cannot serve different content than the URL implies.
        curl -fsSL --retry 2 --proto '=https' --proto-redir '=https' \
            --connect-timeout "$timeout" --max-time 120 \
            "$url" -o "$dest" || { log_error "Download failed: $url"; return 1; }
    elif command -v wget >/dev/null 2>&1; then
        # --https-only refuses a plain-HTTP URL or redirect, matching curl's
        # --proto/--proto-redir restriction. Older wget builds lack the flag;
        # adding it only when advertised avoids turning them into hard failures.
        local -a wget_opts=(-q --max-redirect=5 --timeout="$timeout" --tries=2)
        if wget --help 2>&1 | grep -q -- '--https-only'; then
            wget_opts+=(--https-only)
        fi
        wget "${wget_opts[@]}" -O "$dest" "$url" \
            || { log_error "Download failed: $url"; return 1; }
    else
        log_error "Neither curl nor wget is available"
        return 1
    fi

    if [[ ! -s "$dest" ]]; then
        log_error "Downloaded file is empty: $url"
        rm -f "$dest"
        return 1
    fi

    if [[ -n "$expected_checksum" ]]; then
        local actual
        actual="$(_hb_sha256 "$dest")"
        actual="${actual,,}"
        expected_checksum="${expected_checksum// /}"
        expected_checksum="${expected_checksum,,}"
        if [[ "$actual" != "$expected_checksum" ]]; then
            log_error "Checksum mismatch for $url"
            log_info "expected_checksum: $expected_checksum"
            log_info "actual:   ${actual:-unavailable}"
            rm -f "$dest"
            return 1
        fi
        log_debug "Checksum verified: $url"
    elif [[ "${HONEY_BADGER_REQUIRE_CHECKSUMS:-0}" == "1" ]]; then
        log_error "No checksum supplied for $url (HONEY_BADGER_REQUIRE_CHECKSUMS=1)"
        rm -f "$dest"
        return 1
    fi

    return 0
}

# ── Network connectivity check ──────────────────────────────────────────────
hb_check_network() {
    local timeout="${HONEY_BADGER_NETWORK_TIMEOUT:-3}"
    log_debug "Checking network connectivity (timeout: ${timeout}s)..."
    # Try DNS resolution first (works behind firewalls that block ICMP)
    if command -v getent >/dev/null 2>&1; then
        if getent hosts dns.google >/dev/null 2>&1; then
            log_debug "Network OK (DNS resolution)"
            return 0
        fi
    fi
    # Fall back to host
    if command -v host >/dev/null 2>&1; then
        if host -W "$timeout" dns.google >/dev/null 2>&1; then
            log_debug "Network OK (host lookup)"
            return 0
        fi
    fi
    # Fall back to ping
    if ping -c 1 -W "$timeout" 8.8.8.8 >/dev/null 2>&1; then
        log_debug "Network OK (ping)"
        return 0
    fi
    # Last resort: try to reach a repo directly
    if curl -fsSL --connect-timeout "$timeout" --max-time 10 https://google.com -o /dev/null 2>/dev/null; then
        log_debug "Network OK (curl)"
        return 0
    fi
    log_error "No network connectivity detected"
    log_info "Please check your network connection and try again"
    return 1
}


# ── Unified service enablement (cross-init-system) ─────────────────────────
# systemctl exists in containers and chroots where systemd is not PID 1; the
# runtime directory is the reliable signal that the bus is actually usable.
hb_systemd_running() {
    [[ -d "${HB_SYSTEMD_RUNTIME_DIR:-/run/systemd/system}" ]]
}

hb_enable_service() {
    local service_name="$1"
    if [[ "$HONEY_BADGER_DRY_RUN" == "1" ]]; then
        log_info "[DRY-RUN] Would enable service: $service_name"
        return 0
    fi
    # systemd
    if command -v systemctl >/dev/null 2>&1; then
        if ! hb_systemd_running; then
            log_warning "systemd is not running here; $service_name was not enabled"
            return 0
        fi
        if hb_sudo systemctl enable "$service_name" 2>/dev/null; then
            log_debug "Enabled $service_name via systemd"
        else
            log_warning "systemd could not enable $service_name"
        fi
        return 0
    fi
    # OpenRC
    if command -v rc-update >/dev/null 2>&1; then
        if hb_sudo rc-update add "$service_name" default 2>/dev/null; then
            log_debug "Enabled $service_name via OpenRC"
        else
            log_warning "OpenRC could not enable $service_name"
        fi
        return 0
    fi
    # runit
    if [[ -d /etc/sv/"$service_name" ]]; then
        if hb_sudo ln -sf "/etc/sv/$service_name" /var/service/ 2>/dev/null; then
            log_debug "Enabled $service_name via runit"
        else
            log_warning "runit could not enable $service_name"
        fi
        return 0
    fi
    # SysV init
    if command -v update-rc.d >/dev/null 2>&1; then
        if hb_sudo update-rc.d "$service_name" defaults 2>/dev/null; then
            log_debug "Enabled $service_name via SysV init"
        else
            log_warning "SysV init could not enable $service_name"
        fi
        return 0
    fi
    log_warning "No supported init system found for enabling $service_name"
}

# ── Component selection ─────────────────────────────────────────────────────
# Components describe package groups: base, dev, apps.
# HONEY_BADGER_COMPONENTS is a comma-separated subset; unset means all.
hb_component_enabled() {
    local name="$1"
    # base is the floor of every profile, from the CLI or the environment.
    [[ "$name" == "base" ]] && return 0
    [[ -z "${HONEY_BADGER_COMPONENTS:-}" ]] && return 0
    case ",${HONEY_BADGER_COMPONENTS}," in
        *",$name,"*) return 0 ;;
        *) return 1 ;;
    esac
}

# Map a package-group label ("developer", "applications", …) to a component.
hb_component_for_label() {
    local label="${1,,}"
    case "$label" in
        *base*)                                 printf 'base' ;;
        *developer*|*development*|*dev*)        printf 'dev' ;;
        *application*|*snap*|*flatpak*|*aur*)   printf 'apps' ;;
        *)                                      printf 'base' ;;
    esac
}

hb_component_allowed() {
    hb_component_enabled "$(hb_component_for_label "$1")"
}

# Components actually installed by the selected profile. The install type
# selects the candidate groups and --components narrows them further; base is
# the floor and is always reported.
hb_effective_components() {
    local type="${HONEY_BADGER_INSTALL_TYPE:-full}"
    local candidates
    case "$type" in
        minimal)   candidates="base" ;;
        developer) candidates="base dev" ;;
        apps)      candidates="base apps" ;;
        *)         candidates="base dev apps" ;;
    esac
    local out="" c
    for c in $candidates; do
        hb_component_enabled "$c" && out="${out:+$out,}$c"
    done
    printf '%s' "${out:-base}"
}

# True when any skip flag or component filter is active, which makes the
# static step budget inaccurate.
hb_skip_active() {
    [[ -n "${HONEY_BADGER_COMPONENTS:-}" ]] && return 0
    local var
    for var in HONEY_BADGER_SKIP_DOCKER HONEY_BADGER_SKIP_PYTHON \
               HONEY_BADGER_SKIP_NODE HONEY_BADGER_SKIP_NANO \
               HONEY_BADGER_SKIP_SHELL HONEY_BADGER_SKIP_GIT; do
        [[ "${!var:-0}" == "1" ]] && return 0
    done
    return 1
}

# ── Component skip flags ────────────────────────────────────────────────────
hb_skip_component() {
    local component="$1"
    local var_name="HONEY_BADGER_SKIP_${component^^}"
    [[ "${!var_name:-0}" == "1" ]]
}

# ── Idempotent bashrc helper ────────────────────────────────────────────────
ensure_bashrc_line() {
    local line="$1"
    local bashrc="$HOME/.bashrc"

    if [[ "${HONEY_BADGER_DRY_RUN:-0}" == "1" ]]; then
        log_info "[DRY-RUN] Would ensure ~/.bashrc contains: $line"
        return 0
    fi

    hb_backup_file "$bashrc"
    if ! grep -Fxq "$line" "$bashrc"; then
        printf '%s\n' "$line" >> "$bashrc"
    fi
}

# ── JSON summary output ─────────────────────────────────────────────────────
# Collects installation events and writes a JSON summary at the end
declare -a _HB_JSON_PACKAGES_INSTALLED=()
declare -a _HB_JSON_CONFIGS_CHANGED=()
declare -a _HB_JSON_ERRORS=()
_HB_JSON_START_TIME=""

hb_json_init() {
    _HB_JSON_START_TIME="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}

hb_json_add_package() {
    _HB_JSON_PACKAGES_INSTALLED+=("$1")
}

hb_json_add_config() {
    _HB_JSON_CONFIGS_CHANGED+=("$1")
}

hb_json_add_error() {
    _HB_JSON_ERRORS+=("$1")
}

# Escape a value for inclusion in a JSON string literal.
_hb_json_escape() {
    local value="$1"
    value="${value//\\/\\\\}"
    value="${value//\"/\\\"}"
    value="${value//$'\n'/\\n}"
    value="${value//$'\r'/\\r}"
    value="${value//$'\t'/\\t}"
    printf '%s' "$value"
}

# shellcheck disable=SC2120  # callers and tests may pass an output path
hb_json_write() {
    local output_file="${1:-}"
    if [[ -z "$output_file" ]]; then
        # Real runs keep the summary with the other state; a dry run must not
        # leave state in a shared, predictable location.
        if [[ "${HONEY_BADGER_DRY_RUN:-0}" == "1" ]]; then
            output_file="${_HB_LOG_DIR:-${TMPDIR:-/tmp}}/honeybadger-summary.json"
        else
            output_file="${HOME}/.local/share/honey-badger/summary.json"
        fi
    fi
    local end_time
    end_time="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    local distro="${HONEY_BADGER_DISTRO:-unknown}"
    local install_type="${HONEY_BADGER_INSTALL_TYPE:-unknown}"

    # Build JSON arrays safely
    local pkgs_json="" p
    for p in "${_HB_JSON_PACKAGES_INSTALLED[@]+"${_HB_JSON_PACKAGES_INSTALLED[@]}"}"; do
        pkgs_json="${pkgs_json}\"$(_hb_json_escape "$p")\","
    done
    pkgs_json="[${pkgs_json%,}]"

    local configs_json="" c
    for c in "${_HB_JSON_CONFIGS_CHANGED[@]+"${_HB_JSON_CONFIGS_CHANGED[@]}"}"; do
        configs_json="${configs_json}\"$(_hb_json_escape "$c")\","
    done
    configs_json="[${configs_json%,}]"

    local errors_json="" e
    for e in "${_HB_JSON_ERRORS[@]+"${_HB_JSON_ERRORS[@]}"}"; do
        errors_json="${errors_json}\"$(_hb_json_escape "$e")\","
    done
    errors_json="[${errors_json%,}]"

    local status="success" dry_run="false"
    if [[ "${HONEY_BADGER_DRY_RUN:-0}" == "1" ]]; then
        status="dry-run"
        dry_run="true"
    elif [[ ${#_HB_JSON_ERRORS[@]} -gt 0 ]]; then
        status="partial"
    fi

    # Write to a private temp file and rename it into place: `> /tmp/name`
    # would follow a symlink planted by another local user and truncate it.
    mkdir -p "$(dirname "$output_file")" 2>/dev/null || true
    local tmp_out
    tmp_out="$(mktemp "${output_file}.XXXXXX" 2>/dev/null || mktemp 2>/dev/null)" || {
        log_warning "Could not create a temporary file for the installation summary"
        return 0
    }
    cat > "$tmp_out" << ENDJSON
{
  "honey_badger_version": "$(_hb_json_escape "${HONEY_BADGER_VERSION:-1.0.0}")",
  "distro": "$(_hb_json_escape "$distro")",
  "install_type": "$(_hb_json_escape "$install_type")",
  "components": "$(_hb_json_escape "$(hb_effective_components)")",
  "status": "${status}",
  "dry_run": ${dry_run},
  "start_time": "${_HB_JSON_START_TIME}",
  "end_time": "${end_time}",
  "packages_installed": ${pkgs_json},
  "configs_changed": ${configs_json},
  "errors": ${errors_json}
}
ENDJSON
    if ! mv -f "$tmp_out" "$output_file" 2>/dev/null; then
        rm -f "$tmp_out" 2>/dev/null || true
        log_warning "Could not write the installation summary to $output_file"
        return 0
    fi
    log_info "Installation summary written to $output_file"
}


# ── Git configuration ────────────────────────────────────────────────────────
# Set a global value only when the user has not chosen one already.
_hb_git_default() {
    local key="$1" value="$2"
    if ! git config --global --get "$key" >/dev/null 2>&1; then
        git config --global "$key" "$value"
    fi
}

setup_git() {
    hb_next_step "Configuring Git..."

    if hb_dry_run; then
        log_info "[DRY-RUN] Would configure Git identity, defaults, and pager"
        return 0
    fi

    if hb_skip_component "git"; then
        log_info "Skipping Git configuration (--skip-git)"
        return 0
    fi

    if ! command -v git >/dev/null 2>&1; then
        log_warning "git is not installed; skipping Git configuration"
        return 0
    fi

    if git config --global user.name >/dev/null 2>&1; then
        log_info "Git identity already configured"
    else
        local git_username="" git_email=""
        if is_noninteractive; then
            git_username="${HONEY_BADGER_GIT_USERNAME:-}"
            git_email="${HONEY_BADGER_GIT_EMAIL:-}"
            if [[ -z "$git_username" || -z "$git_email" ]]; then
                log_warning "Skipping Git identity setup in non-interactive mode"
                log_info "Set HONEY_BADGER_GIT_USERNAME and HONEY_BADGER_GIT_EMAIL to configure automatically"
            fi
        else
            git_username="$(hb_prompt "Git user name")"
            git_email="$(hb_prompt "Git email")"
            if [[ -z "$git_username" || -z "$git_email" ]]; then
                log_warning "Git identity left unset (empty input)"
            elif [[ ! "$git_email" =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]]; then
                log_warning "That does not look like an email address; skipping Git identity"
                git_username=""
            fi
        fi

        if [[ -n "$git_username" && -n "$git_email" ]]; then
            git config --global user.name "$git_username"
            git config --global user.email "$git_email"
            hb_json_add_config "~/.gitconfig"
            log_success "Git identity configured"
        fi
    fi

    _hb_git_default init.defaultBranch main
    _hb_git_default pull.rebase false
    _hb_git_default merge.conflictStyle zdiff3
    _hb_git_default rerere.enabled true
    _hb_git_default rebase.autoStash true
    _hb_git_default push.autoSetupRemote true
    _hb_git_default fetch.prune true

    local editor_cmd="" candidate
    for candidate in nano vim vi; do
        if command -v "$candidate" >/dev/null 2>&1; then
            editor_cmd="$candidate"
            break
        fi
    done
    [[ -n "$editor_cmd" ]] && _hb_git_default core.editor "$editor_cmd"

    if command -v delta >/dev/null 2>&1; then
        _hb_git_default core.pager delta
        _hb_git_default interactive.diffFilter "delta --color-only"
        _hb_git_default delta.navigate true
        _hb_git_default delta.line-numbers true
    fi

    local excludes="${XDG_CONFIG_HOME:-$HOME/.config}/git/ignore"
    mkdir -p "$(dirname "$excludes")"
    if [[ ! -f "$excludes" ]]; then
        cat > "$excludes" << 'ENDGITIGNORE'
# Managed by Ratel Forge
.DS_Store
Thumbs.db
*.swp
*.swo
.idea/
.vscode/
ENDGITIGNORE
        hb_rollback_add_file "$excludes"
        hb_json_add_config "~/.config/git/ignore"
    fi
    _hb_git_default core.excludesFile "$excludes"

    log_success "Git defaults applied"
}

# ── Docker setup (with privilege warning) ────────────────────────────────────
setup_docker() {
    hb_next_step "Configuring Docker..."

    if hb_skip_component "docker"; then
        log_info "Skipping Docker setup (--skip-docker)"
        return 0
    fi

    if hb_dry_run; then
        if [[ "${HONEY_BADGER_ALLOW_DOCKER_GROUP:-0}" == "1" ]]; then
            log_info "[DRY-RUN] Would enable Docker and add the user to its group (explicitly authorized)"
        else
            log_info "[DRY-RUN] Would enable Docker; Docker group membership would require separate authorization"
        fi
        return 0
    fi

    if ! command -v docker >/dev/null 2>&1; then
        log_info "Docker not installed, skipping configuration"
        return 0
    fi

    # The image is installed at this point. A service that will not start is a
    # real problem, but aborting would discard an otherwise complete install, so
    # it is recorded as a failure in the summary and reported, not hidden.
    if command -v systemctl >/dev/null 2>&1; then
        if ! hb_systemd_running; then
            log_warning "systemd is not running here; Docker was installed but not started"
            log_info "Start it from your init system, then log in again for group changes"
        elif ! hb_sudo systemctl enable docker; then
            hb_json_add_error "Docker service could not be enabled"
            log_warning "Docker could not be enabled at boot; enable it manually"
        elif ! hb_sudo systemctl start docker; then
            hb_json_add_error "Docker service could not be started"
            log_warning "Docker is installed but not running; start it manually"
        fi
    fi

    # Group membership is root-equivalent; require explicit separate authorization.
    if ! id -nG "$USER" 2>/dev/null | tr ' ' '\n' | grep -qx docker; then
        if [[ "${HONEY_BADGER_ALLOW_DOCKER_GROUP:-0}" != "1" ]]; then
            if [[ "${HONEY_BADGER_NONINTERACTIVE:-0}" == "1" ]] || [[ "${HONEY_BADGER_ASSUME_YES:-0}" == "1" ]]; then
                log_warning "Docker is not adding $USER to the docker group; separate authorization was not provided"
            elif hb_confirm "Add $USER to the docker group? This grants root-equivalent privileges." no; then
                export HONEY_BADGER_ALLOW_DOCKER_GROUP=1
            else
                log_warning "Docker group membership skipped"
            fi
        fi
        if [[ "${HONEY_BADGER_ALLOW_DOCKER_GROUP:-0}" == "1" ]]; then
            log_warning "Adding $USER to the 'docker' group grants root-equivalent privileges."
            hb_sudo usermod -aG docker "$USER"
            hb_rollback_add_group docker "$USER"
            log_success "Docker group membership granted (log out and back in for the change to take effect)"
        fi
    else
        log_info "User already in docker group"
    fi

    hb_json_add_config "docker-group"
}

# ── Distribution package installation ──────────────────────────────────────
# A small, explicit mapping used when a component needs one package outside the
# manifests (for example pipx). Returns non-zero when the manager is unknown or
# the install fails; callers must report that rather than assume success.
hb_pkg_install() {
    if [[ $# -eq 0 ]]; then
        log_error "hb_pkg_install requires at least one package name"
        return 2
    fi
    if hb_dry_run; then
        log_info "[DRY-RUN] Would install packages: $*"
        return 0
    fi

    if command -v apt-get >/dev/null 2>&1; then
        hb_sudo apt-get install -y --no-install-recommends "$@"
    elif command -v dnf >/dev/null 2>&1; then
        hb_sudo dnf install -y "$@"
    elif command -v pacman >/dev/null 2>&1; then
        hb_sudo pacman -S --needed --noconfirm "$@"
    elif command -v zypper >/dev/null 2>&1; then
        hb_sudo zypper --non-interactive install "$@"
    elif command -v xbps-install >/dev/null 2>&1; then
        hb_sudo xbps-install -y "$@"
    elif command -v emerge >/dev/null 2>&1; then
        hb_sudo emerge --ask=n "$@"
    elif hb_slackware_tool slackpkg >/dev/null 2>&1; then
        hb_sudo slackpkg install "$@"
    else
        log_error "No supported package manager found for: $*"
        return 1
    fi
}

# ── Python development setup ────────────────────────────────────────────────
setup_python_dev() {
    if hb_skip_component "python"; then
        log_info "Skipping Python dev setup (--skip-python)"
        return 0
    fi

    if hb_dry_run; then
        log_info "[DRY-RUN] Would ensure pip and pipx are available (distribution packages first)"
        return 0
    fi

    local python_cmd=""
    if command -v python3 >/dev/null 2>&1; then
        python_cmd="python3"
    elif command -v python >/dev/null 2>&1; then
        python_cmd="python"
    else
        log_warning "Python not found, skipping Python dev setup"
        return 0
    fi

    # PEP 668: modern distributions mark the system interpreter as externally
    # managed and refuse user installs. Upgrading pip from PyPI there is exactly
    # the behaviour that rule exists to prevent, so use distro packages instead.
    local externally_managed=false
    if "$python_cmd" -c 'import sysconfig, sys
sys.exit(0 if (__import__("pathlib").Path(sysconfig.get_path("stdlib")) / "EXTERNALLY-MANAGED").exists() else 1)' 2>/dev/null; then
        externally_managed=true
    fi

    if ! "$python_cmd" -m pip --version >/dev/null 2>&1; then
        if ! hb_pkg_install python3-pip; then
            hb_json_add_error "Could not install pip"
            log_error "Could not install pip; Python tooling is incomplete"
            return 1
        fi
    fi

    if ! command -v pipx >/dev/null 2>&1; then
        # Distro packages are preferred: they are tracked by the package
        # manager, updated with the system, and unaffected by PEP 668.
        if hb_pkg_install pipx; then
            log_info "pipx installed from distribution packages"
        elif [[ "$externally_managed" == "false" ]] &&
             "$python_cmd" -m pip install --user --disable-pip-version-check pipx; then
            log_info "pipx installed with user pip"
        else
            hb_json_add_error "pipx installation failed"
            log_error "pipx installation failed"
            return 1
        fi
    fi

    if [[ "$externally_managed" == "true" ]]; then
        log_info "System Python is externally managed; pip, setuptools, and wheel stay as the distribution provides them"
    fi

    log_success "Python development environment configured"
}

# ── Node.js development setup ───────────────────────────────────────────────
setup_node_dev() {
    if hb_skip_component "node"; then
        log_info "Skipping Node.js dev setup (--skip-node)"
        return 0
    fi

    if hb_dry_run; then
        log_info "[DRY-RUN] Would configure the npm prefix and global tools"
        return 0
    fi

    if ! command -v npm >/dev/null 2>&1; then
        log_warning "npm not found, skipping Node.js dev setup"
        return 0
    fi

    local npm_global="${HONEY_BADGER_NPM_GLOBAL_PATH:-$HOME/.npm-global}"
    mkdir -p "$npm_global"
    ensure_bashrc_line "export PATH=\"${npm_global}/bin:\$PATH\""

    local -a npm_tools=(
        "typescript@5.9.3"
        "ts-node@10.9.2"
        "nodemon@3.1.10"
        "eslint@9.39.1"
        "prettier@3.6.2"
    )
    if ! npm install --global --prefix "$npm_global" --fund=false --audit=true "${npm_tools[@]}"; then
        hb_json_add_error "Pinned Node.js global tools installation failed"
        log_error "Pinned Node.js global tools installation failed"
        return 1
    fi
    log_success "Node.js development environment configured"
}

# ── Development environment orchestrator ─────────────────────────────────────
setup_development_environment() {
    hb_next_step "Setting up development environment..."

    if ! hb_component_enabled dev; then
        log_info "Skipping development environment (dev component disabled)"
        return 0
    fi
    setup_git
    setup_docker
    setup_python_dev
    setup_node_dev
    log_success "Development environment setup completed"
}


# ── Editor, shell, and utility layers ────────────────────────────────────────
# shellcheck source=lib/editor.sh
source "$HONEY_BADGER_ROOT/lib/editor.sh"
# shellcheck source=lib/shell.sh
source "$HONEY_BADGER_ROOT/lib/shell.sh"
# shellcheck source=lib/utilities.sh
source "$HONEY_BADGER_ROOT/lib/utilities.sh"
