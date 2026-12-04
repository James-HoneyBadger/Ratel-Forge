#!/usr/bin/env bash
# Assertions that run *inside* a disposable Debian container.
# Invoked by scripts/integration-check.sh; never run on a host.
set -euo pipefail

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }

cd "$(dirname "${BASH_SOURCE[0]}")/.."

echo "== inspect =="
python -m ratelforge inspect | tee /tmp/inspect.txt
grep -q 'Family         debian' /tmp/inspect.txt || fail "inventory did not detect debian"

echo "== plan =="
python -m ratelforge plan --profile core --json > /tmp/plan.json
python - <<'PY' || fail "plan content was wrong"
import json, sys
plan = json.load(open('/tmp/plan.json'))
kinds = [a['kind'] for a in plan['actions']]
assert plan['distro_family'] == 'debian', plan['distro_family']
assert kinds.count('sync') == 1, kinds
assert kinds.count('install') >= 2, kinds
# Metadata was never fetched, so availability must be reported as unverified
# rather than as "nothing exists".
assert any('could not be verified' in a for a in plan['advisories']), plan['advisories']
PY

echo "== apply (real) =="
python -m ratelforge apply --profile core --yes > /tmp/apply1.txt
grep -q 'Result         ok' /tmp/apply1.txt || fail "first apply did not report success"
grep -q 'executed' /tmp/apply1.txt || fail "first apply reported no executed actions"

echo "== verify installed =="
for binary in git curl wget tmux jq; do
    command -v "$binary" >/dev/null || fail "$binary is missing after install"
done
# Debian ships these under different names.
command -v rg >/dev/null || fail "ripgrep is missing after install"
{ command -v fdfind || command -v fd; } >/dev/null || fail "fd is missing after install"
{ command -v batcat || command -v bat; } >/dev/null || fail "bat is missing after install"

echo "== verify command (read-only) =="
python -m ratelforge verify --profile core --json > /tmp/verify.json || fail "verify failed after a successful apply"
python - <<'PY' || fail "verify did not confirm the installed profile"
import json
results = json.load(open('/tmp/verify.json'))
assert results, results
assert all(item['status'] == 'satisfied' for item in results), results
PY

echo "== apply again (idempotence) =="
python -m ratelforge apply --profile core --yes > /tmp/apply2.txt
grep -q 'Result         ok' /tmp/apply2.txt || fail "second apply failed"
grep -q 'satisfied' /tmp/apply2.txt || fail "second apply did not report satisfied capabilities"
if grep -q 'executed' /tmp/apply2.txt; then
    fail "second apply executed work that was already done"
fi
if grep -q 'sync ' /tmp/apply2.txt; then
    fail "second apply refreshed repository metadata unnecessarily"
fi

echo "PASS: Debian vertical slice (inventory, plan, execute, verify, idempotence)"
