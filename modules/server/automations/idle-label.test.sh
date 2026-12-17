#!/usr/bin/env bash
# Tests for idle-label.sh. Run: just test-idle-label (needs jq).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fails=0
check() {
  if [[ "$2" == "$3" ]]; then
    printf 'ok   %s\n' "$1"
  else
    printf 'FAIL %s\n  want %s\n  got  %s\n' "$1" "$3" "$2"
    fails=$((fails + 1))
  fi
}
# shellcheck source=idle-label.sh
source "$here/idle-label.sh"
idle_label=idle

cutoff=2026-12-14T00:00:00Z
flag=2026-12-10T06:00:03Z

# --- stale ids: who loses the label ---
labelled='[
 {"id":"quiet","updatedAt":"2026-12-10T06:00:01.5Z","labels":["a","idle"]},
 {"id":"touched","updatedAt":"2026-12-12T09:00:00Z","labels":["idle"]},
 {"id":"commented","updatedAt":"2026-12-01T00:00:00Z","labels":["b","idle","c"]},
 {"id":"noflag-old","updatedAt":"2026-12-01T00:00:00Z","labels":["idle"]},
 {"id":"noflag-new","updatedAt":"2026-12-15T00:00:00Z","labels":["idle"]}
]'
last='{"quiet":"2026-12-10T06:00:01Z","commented":"2026-12-11T10:00:00Z","noflag-old":"2026-12-02T00:00:00Z"}'
marks="{\"quiet\":\"$flag\",\"touched\":\"$flag\",\"commented\":\"$flag\"}"
check "label stays on a task quiet since its own flag, goes on later activity or comment" \
  "$(idle_label_stale_ids "$labelled" "$last" "$marks" "$cutoff" | tr '\n' ';')" \
  $'touched\t;commented\tb,c;noflag-new\t;'

# --- select: lastActivity and which tasks count as idle ---
tasks='[
 {"id":"quiet","projectId":"p1","updatedAt":"2026-12-10T06:00:01.5Z","labels":["idle"]},
 {"id":"fresh","projectId":"p1","updatedAt":"2026-12-15T00:00:00Z","labels":[]},
 {"id":"plain","projectId":"p2","updatedAt":"2026-12-01T00:00:00Z","labels":[]},
 {"id":"nolabel","projectId":"p2","updatedAt":"2026-12-10T06:00:01Z","labels":[]}
]'
since='{"quiet":"2026-12-05T06:00:00Z"}'
projects='{"p1":"Kong-a","p2":"Kong-b"}'
out=$(idle_label_select "$tasks" "$last" "$marks" "$since" "$projects" "$cutoff")
check "kept: quiet labelled (spell start), plain old, unlabelled idle by its own dates" \
  "$(jq -r 'map(.id + "=" + .lastActivity) | join(",")' <<< "$out")" \
  "quiet=2026-12-05T06:00:00Z,plain=2026-12-01T00:00:00Z,nolabel=2026-12-10T06:00:01Z"
check "fresh task is dropped" "$(jq -r 'map(.id) | index("fresh")' <<< "$out")" "null"
check "project names added" "$(jq -r 'map(.projectName) | join(",")' <<< "$out")" "Kong-a,Kong-b,Kong-b"
check "empty cutoff keeps everything" "$(idle_label_select "$tasks" '{}' '{}' '{}' "$projects" "" | jq 'length')" "4"
check "labelled task with no since entry falls back to the flag time" \
  "$(idle_label_select "$tasks" "$last" "$marks" '{}' "$projects" "$cutoff" | jq -r '.[0].lastActivity')" "$flag"

# --- label list helpers ---
check "with adds once and sorts" "$(idle_label_with '["z","idle","a"]')" "a,idle,z"
check "with on empty" "$(idle_label_with '[]')" "idle"
printf 'commented\n' > /tmp/idle-label-test-ids.$$
check "strip removes the label only from listed ids" \
  "$(idle_label_strip "$labelled" /tmp/idle-label-test-ids.$$ | jq -c 'map({(.id): .labels}) | add | {commented, quiet}')" \
  '{"commented":["b","c"],"quiet":["a","idle"]}'
rm -f /tmp/idle-label-test-ids.$$

if [ "$fails" -gt 0 ]; then
  printf '%s failed\n' "$fails"
  exit 1
fi
printf 'all passed\n'
