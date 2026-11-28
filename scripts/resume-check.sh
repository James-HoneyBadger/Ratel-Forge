#!/usr/bin/env bash
# Prove that an interrupted install recovers with --resume, in a disposable
# Debian container. Nothing on the host is touched.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

image="${1:-${RF_LIFECYCLE_IMAGE:-debian:12}}"

if ! command -v docker >/dev/null 2>&1; then
    printf 'docker is required for the resume check; skipping\n' >&2
    exit 0
fi
if ! docker info >/dev/null 2>&1; then
    printf 'docker daemon is not running; skipping resume check\n' >&2
    exit 0
fi

printf 'Running the interrupted-run recovery check in %s\n' "$image"
platform_args=()
if [[ -n "${RF_DOCKER_PLATFORM:-}" ]]; then
    platform_args=(--platform "$RF_DOCKER_PLATFORM")
fi

docker run --rm \
    "${platform_args[@]}" \
    -e "RF_CHECKS=scripts/resume-checks.sh" \
    -v "$PWD":/forge:ro \
    -w /forge \
    "$image" \
    bash scripts/lifecycle-prep.sh
