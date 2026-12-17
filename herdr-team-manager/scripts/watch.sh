#!/bin/bash
# Watch Herdr agents and exit when one needs the manager's attention.
# Trigger: a pane transitions from "working" to "done", "blocked" or "unknown".
#   - The first observation of each pane only records its state (a pane that is
#     already done/blocked when the watch starts does not trigger).
#   - "idle" is not a trigger.
#   - A pane that disappears ("gone") also triggers.
# Usage: watch.sh <pane_id> [<pane_id> ...]   (run in the background)
# Prints "<pane_id> <from>-><to> <time>" on exit.
set -u
if [ $# -eq 0 ]; then echo "usage: $0 <pane_id>..." >&2; exit 2; fi
interval=${WATCH_INTERVAL:-10}
declare -A prev
while true; do
  st=$(herdr agent list 2>/dev/null) || { sleep "$interval"; continue; }
  for p in "$@"; do
    s=$(printf '%s' "$st" | jq -r --arg p "$p" '.result.agents[]|select(.pane_id==$p)|.agent_status')
    if [ -z "$s" ]; then echo "$p ${prev[$p]:-?}->gone $(date +%T)"; exit 0; fi
    if [ "${prev[$p]:-}" = "working" ]; then
      case "$s" in
        done|blocked|unknown) echo "$p working->$s $(date +%T)"; exit 0 ;;
      esac
    fi
    prev[$p]=$s
  done
  sleep "$interval"
done
