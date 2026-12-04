#!/usr/bin/env bash
# Run the Bash installer's full lifecycle in a disposable Debian container.
#
# The container gets a non-root user with passwordless sudo, matching how the
# installer is meant to run. Nothing on the host is touched.
#
# Usage: scripts/lifecycle-check.sh [image]
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

image="${1:-${RF_LIFECYCLE_IMAGE:-debian:12}}"
profile="${RF_PROFILE:-minimal}"

if ! command -v docker >/dev/null 2>&1; then
    printf 'docker is required for the lifecycle check\n' >&2
    exit 1
fi
if ! docker info >/dev/null 2>&1; then
    printf 'docker daemon is not running\n' >&2
    exit 1
fi

printf 'Running the installer lifecycle (%s) in %s\n' "$profile" "$image"
platform_args=()
if [[ -n "${RF_DOCKER_PLATFORM:-}" ]]; then
    platform_args=(--platform "$RF_DOCKER_PLATFORM")
fi

docker run --rm \
    "${platform_args[@]}" \
    -e "RF_PROFILE=$profile" \
    -v "$PWD":/forge:ro \
    -w /forge \
    "$image" \
    sh -c 'if ! command -v bash >/dev/null 2>&1; then
        if command -v xbps-install >/dev/null 2>&1; then
            xbps-install -Syu xbps >/dev/null 2>&1 || true
            xbps-install -Sy bash >/dev/null 2>&1 || true
        fi
    fi
    exec bash scripts/lifecycle-prep.sh' 
