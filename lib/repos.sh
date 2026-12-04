#!/usr/bin/env bash
# shellcheck disable=SC2034  # Variables are consumed by the sourcing script
# Ratel Forge - managed repository registry
# ---------------------------------------------------------------------------
# Third-party repositories are consequential system modifications: they change
# which software the package manager will trust. Every repository Ratel Forge
# adds is recorded here, with enough information to explain it later and to
# remove exactly what we created — never a file that merely looks familiar.
#
# The registry is tab-separated, one row per repository, under the user's data
# directory:
#   publisher  url  distributions  key_fingerprint  verification  source_file
#   keyring_file  added_at  owner
#
# Sourced by lib/common.sh; do not source directly.
# ---------------------------------------------------------------------------

[[ -n "${_HB_REPOS_LOADED:-}" ]] && return 0
readonly _HB_REPOS_LOADED=1

_HB_REPO_REGISTRY="${HOME}/.local/share/honey-badger/repositories.tsv"

_hb_repo_registry_header() {
    printf '# Ratel Forge managed repositories\n'
    printf '# publisher\turl\tdistributions\tkey_fingerprint\tverification\tsource_file\tkeyring_file\tadded_at\towner\n'
}

# Create the registry with its header. Idempotent; dry runs write nothing.
hb_repo_init() {
    [[ "${HONEY_BADGER_DRY_RUN:-0}" == "1" ]] && return 0
    [[ -f "$_HB_REPO_REGISTRY" ]] && return 0
    mkdir -p "$(dirname "$_HB_REPO_REGISTRY")" 2>/dev/null || return 0
    _hb_repo_registry_header > "$_HB_REPO_REGISTRY"
}

# hb_repo_record <publisher> <url> <distributions> <fingerprint> <verification> <source> <keyring>
# <fingerprint> may be "-" when verification was explicitly waived; that fact
# is recorded rather than hidden.
hb_repo_record() {
    [[ "${HONEY_BADGER_DRY_RUN:-0}" == "1" ]] && return 0
    local publisher="$1" url="$2" distros="$3" fingerprint="$4" verification="$5"
    local source_file="$6" keyring_file="$7"
    hb_repo_init

    # Replace an existing row for the same source so a re-run cannot duplicate it.
    if hb_repo_recorded "$source_file"; then
        hb_repo_forget "$source_file"
    fi

    if ! printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$publisher" "$url" "$distros" "${fingerprint:--}" "${verification:-none}" \
        "$source_file" "${keyring_file:--}" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "ratelforge" \
        >> "$_HB_REPO_REGISTRY"; then
        log_error "Could not write the managed-repository registry"
        return 1
    fi
    log_debug "Recorded repository: $publisher ($source_file)"
}

# Succeed when Ratel Forge recorded this exact source file.
hb_repo_recorded() {
    local source_file="$1"
    [[ -f "$_HB_REPO_REGISTRY" ]] || return 1
    awk -F'\t' -v want="$source_file" \
        'NR > 1 && $6 == want && $9 == "ratelforge" { found = 1 } END { exit !found }' \
        "$_HB_REPO_REGISTRY"
}

# Print the keyring recorded for a source file, or nothing.
hb_repo_keyring_for() {
    local source_file="$1"
    [[ -f "$_HB_REPO_REGISTRY" ]] || return 0
    awk -F'\t' -v want="$source_file" '$6 == want { print $7; exit }' "$_HB_REPO_REGISTRY"
}

# Print every recorded source file, one per line.
hb_repo_sources() {
    [[ -f "$_HB_REPO_REGISTRY" ]] || return 0
    awk -F'\t' 'NR > 1 && $9 == "ratelforge" && $6 != "-" { print $6 }' "$_HB_REPO_REGISTRY"
}

# Print a human-readable summary of recorded repositories.
hb_repo_list() {
    [[ -f "$_HB_REPO_REGISTRY" ]] || return 0
    awk -F'\t' 'NR > 1 { printf "%-10s %-42s %-12s %s\n", $1, $2, $5, $6 }' "$_HB_REPO_REGISTRY"
}

# Drop a record by source file. Does not touch the file on disk.
hb_repo_forget() {
    [[ "${HONEY_BADGER_DRY_RUN:-0}" == "1" ]] && return 0
    local source_file="$1" tmp
    [[ -f "$_HB_REPO_REGISTRY" ]] || return 0
    tmp="$(mktemp "${_HB_REPO_REGISTRY}.XXXXXX" 2>/dev/null)" || return 0
    awk -F'\t' -v want="$source_file" 'NR == 1 || $6 != want' \
        "$_HB_REPO_REGISTRY" > "$tmp" && mv -f "$tmp" "$_HB_REPO_REGISTRY"
}
