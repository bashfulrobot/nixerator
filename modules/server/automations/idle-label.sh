# Idle label helpers for the td-query jobs. Read into the job script by
# default.nix after activity-cache.sh, so it carries no shebang and no `set`
# line. Needs jq.
#
# A flagged task carries the label (idle_label, "idle") next to its idle-flag
# comment, so Todoist can show every idle task through one filter. The runner
# writes the label BEFORE the comment, so the label edit (which moves updatedAt
# and adds a task event) is never later than the flag comment. Any activity
# after the newest flag comment therefore means someone touched the task.
#
# Maps used below, all keyed by task id, built from the activity feed:
#   last   latest non-flag event (any task event, any comment but a flag)
#   marks  time of the newest idle-flag comment
#   since  when the idle spell started: marks minus the "Idle Nd" in that comment

# idle_label_stale_ids <labelled tasks json> <last> <marks> <cutoff>
# Prints "<id><TAB><labels without idle, comma separated>" for each labelled task
# that is no longer idle: activity after its newest flag, or, with no flag in the
# feed, any activity since the cutoff.
idle_label_stale_ids() {
  jq -r --argjson last "$2" --argjson marks "$3" --arg cutoff "$4" --arg label "${idle_label:-idle}" '
    .[]
    | .id as $id
    | ([.updatedAt // "", ($last[$id] // "")] | max) as $act
    | ($marks[$id] // "") as $m
    | select(($m != "" and $act > $m) or ($m == "" and $act >= $cutoff))
    | [$id, ((.labels // []) - [$label] | join(","))]
    | @tsv' <<< "$1"
}

# idle_label_select <tasks json> <last> <marks> <since> <projects> <cutoff>
# Adds lastActivity and projectName, drops tasks active since the cutoff, and
# sorts by project then oldest activity. A task that carries the label, has a
# flag in the feed and nothing after it is still idle: its updatedAt is only the
# label edit, so the idle spell comes from the since map and the task is kept.
idle_label_select() {
  jq -c --argjson last "$2" --argjson marks "$3" --argjson since "$4" --argjson projects "$5" --arg cutoff "$6" --arg label "${idle_label:-idle}" '
    [.[]
     | .id as $id
     | ([.updatedAt // "", ($last[$id] // "")] | max) as $act
     | ($marks[$id] // "") as $m
     | (((.labels // []) | index($label)) != null and $m != "" and $act <= $m) as $quiet
     | . + {lastActivity: (if $quiet then ($since[$id] // $m) else $act end),
            projectName: ($projects[.projectId] // "unknown project")}
     | select($cutoff == "" or $quiet or .lastActivity < $cutoff)]
    | sort_by(.projectName, .lastActivity)' <<< "$1"
}

# idle_label_with <labels json array> prints the comma list with the idle label
# added once.
idle_label_with() {
  jq -r --arg label "${idle_label:-idle}" '(. + [$label]) | unique | join(",")' <<< "$1"
}

# idle_label_strip <tasks json> <file of task ids, one per line>
# Removes the label from the labels of the listed tasks, so a task that just lost
# it counts as unlabelled for the rest of the run.
idle_label_strip() {
  jq -c --rawfile ids "$2" --arg label "${idle_label:-idle}" '
    ($ids | split("\n") | map(select(. != ""))) as $gone
    | map(if (.id as $id | $gone | index($id)) then .labels = ((.labels // []) - [$label]) else . end)' <<< "$1"
}
