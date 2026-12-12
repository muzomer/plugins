#!/usr/bin/env bash
# Wait until a beads-workflow agent has marked its run as finished.
#
# Usage: wait-agent-done.sh <bead-id> <run-id> [timeout-seconds]
#
# Why this exists: a coordinator that ends its turn to "wait for the agent"
# is only woken when a notice arrives, and the notice does not always wake
# it. Run this script in the background instead: its exit is a reliable
# wake-up. The agent's last action is `bd update <id> --set-metadata
# agent_done=<run-id>`; the run ID is fresh for every run, so a marker left
# by an earlier run is never mistaken for this one.
#
# Exit 0: the agent is done. Exit 1: timeout (the agent stalled or died).
set -u

bead="${1:?usage: wait-agent-done.sh <bead-id> <run-id> [timeout-seconds]}"
run="${2:?usage: wait-agent-done.sh <bead-id> <run-id> [timeout-seconds]}"
limit="${3:-1800}"
step=10

# Count polls instead of reading the clock: a laptop that sleeps pauses
# `sleep` too, so a closed lid cannot cause a false timeout.
polls=$((limit / step))
i=0
while [ "$i" -lt "$polls" ]; do
  # A failed `bd show` (database busy, a write in progress) is not a result:
  # treat it as "not done yet" and ask again.
  done_run="$(bd show "$bead" --json 2>/dev/null | jq -r '.[0].metadata.agent_done // empty' 2>/dev/null)"
  if [ "$done_run" = "$run" ]; then
    echo "agent done: $bead $run"
    exit 0
  fi
  i=$((i + 1))
  sleep "$step"
done

echo "TIMEOUT after ${limit}s: $bead $run" >&2
exit 1
