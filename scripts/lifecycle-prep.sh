#!/usr/bin/env bash
# Container preparation for the lifecycle check. Runs as root inside the
# disposable container, then hands off to the checks as a normal user with
# passwordless sudo — the way the installer is meant to be used.
set -euo pipefail

profile="${RF_PROFILE:-minimal}"

apt-get update -qq
apt-get install -y -qq --no-install-recommends sudo ca-certificates >/dev/null

if ! id tester >/dev/null 2>&1; then
    useradd -m -s /bin/bash tester
    printf 'tester ALL=(ALL) NOPASSWD:ALL\n' > /etc/sudoers.d/tester
    chmod 0440 /etc/sudoers.d/tester
fi

exec su - tester -c "cd /forge && bash scripts/lifecycle-checks.sh '$profile'"
