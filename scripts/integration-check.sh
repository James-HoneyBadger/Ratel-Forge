#!/usr/bin/env bash
# Run the Python planning core's vertical slice in a disposable Linux
# container. This is the only supported way to get real execution evidence on
# a macOS development machine: the host is never modified.
#
# Usage: scripts/integration-check.sh [image]
#   image defaults to $RF_TEST_IMAGE or python:3.12-slim-bookworm
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

image="${1:-${RF_TEST_IMAGE:-python:3.12-slim-bookworm}}"

if ! command -v docker >/dev/null 2>&1; then
    printf 'docker is required for integration checks; skipping\n' >&2
    exit 0
fi
if ! docker info >/dev/null 2>&1; then
    printf 'docker daemon is not running; skipping integration checks\n' >&2
    exit 0
fi

printf 'Running the planning-core vertical slice in %s\n' "$image"
docker run --rm \
    -v "$PWD":/forge:ro \
    -w /forge \
    "$image" \
    bash scripts/container-checks.sh
