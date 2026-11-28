#!/usr/bin/env bash
# Interrupted-run recovery assertions, run *inside* a disposable container.
# Never run on a host.
set -euo pipefail

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }

cd /forge
export HONEY_BADGER_NONINTERACTIVE=1
export HONEY_BADGER_NO_BANNER=1
export NO_COLOR=1

state="$HOME/.local/share/honey-badger"

echo "== start an install and interrupt it after packages =="
# setsid makes this a process-group leader so the interrupt reaches the
# provisioner too, exactly as a terminal Ctrl+C would.
setsid ./install.sh --type minimal --yes > /tmp/first.log 2>&1 &
pid=$!

# Interrupt deterministically: as soon as the package phase starts, the update
# phase is already recorded as done, so resume has real work to skip. Killing
# any later risks the whole run finishing first on a fast machine.
reached=0
for _ in $(seq 1 1200); do
    if grep -q 'Installing base packages' /tmp/first.log 2>/dev/null; then
        reached=1
        break
    fi
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.2
done
[[ $reached -eq 1 ]] || {
    grep -qi 'installation complete' /tmp/first.log && fail "run finished before it could be interrupted"
    fail "installer did not reach the shell phase"
}

kill -TERM -"$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
wait "$pid" 2>/dev/null || true
# Give any orphaned child a moment to observe the signal before inspecting state.
sleep 2

echo "== the interruption is visible =="
[[ -f "$state/phases" ]] || fail "no phase state was recorded"
grep -q '^update$' "$state/phases" || fail "the completed update phase was not recorded"
if grep -q '^packages$' "$state/phases"; then
    fail "the interrupted package phase was recorded as done"
fi

echo "== resume completes without redoing finished work =="
./install.sh --type minimal --yes --resume > /tmp/resume.log 2>&1 || {
    tail -30 /tmp/resume.log >&2
    fail "resumed run exited non-zero"
}
grep -qi 'installation complete' /tmp/resume.log || fail "resumed run did not complete"
grep -q "Resume: skipping completed phase 'update'" /tmp/resume.log \
    || fail "resume did not skip the completed update phase"
grep -q 'Installing base packages' /tmp/resume.log \
    || fail "resume did not finish the interrupted package phase"

echo "== the final state is complete =="
for path in "$HOME/.local/bin/honey-badger-info" \
            "$HOME/.local/share/honey-badger/install-info" \
            "$HOME/.config/ratel/shell/00-env.sh"; do
    [[ -e "$path" ]] || fail "missing after resume: $path"
done
command -v git >/dev/null || fail "git is missing after resume"

echo "PASS: interrupted run recovers with --resume"
