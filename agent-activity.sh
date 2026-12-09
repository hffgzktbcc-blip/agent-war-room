#!/bin/zsh
# Shared helpers for watchdog.sh, wake.sh, quiet-shutdown.sh. Source it; it does nothing by itself.
# Tells whether each agent is WORKING or FROZEN (process alive but nothing written for a while).
source "${0:A:h}/lib.sh"
AGY_PAT=${AGY_PAT:-"^([^ ]*/)?${AGY_CMD} --dangerously-skip-permissions --model ${ORCH_MODEL}"}
now() { date +%s; }
mtime() { stat -f %m "$1" 2>/dev/null || echo 0; }
newest_mtime() { local m=0 f t; for f in "$@"; do [[ -e $f ]] || continue; t=$(mtime "$f"); (( t > m )) && m=$t; done; echo $m; }
mins() { echo $(( $1 / 60 )); }

main_agy_pids() { ps -axo pid=,command= | awk -v p="$AGY_PAT" '{ pid=$1; sub(/^ *[0-9]+ +/, ""); if ($0 ~ p) print pid }'; }

# The orchestrator's output log = the logs/agy-*.log file the process has open. Internal CLI logs keep
# ticking with network chatter even when the agent is frozen, so they are NOT used as a signal.
agy_log_for() {
  lsof -a -p $1 -Fn 2>/dev/null | sed -n 's/^n//p' | grep -E "^$AWR_HOME/logs/agy-[^/]*\.log$" | head -1
}
agy_last_activity() { newest_mtime "$(agy_log_for $1)"; }
agy_quota_hit() { local log=$(agy_log_for $1); [[ -n $log ]] && tail -c 3000 "$log" | grep -qiE 'quota reached|RESOURCE_EXHAUSTED|rate limit'; }

# One line per orchestrator: "<pid> <working|frozen> <idle_seconds> <log>"
agy_status() {
  local p last idle
  for p in $(main_agy_pids); do
    last=$(agy_last_activity $p); idle=$(( $(now) - last ))
    if (( idle >= AGY_STALE )); then echo "$p frozen $idle $(agy_log_for $p)"; else echo "$p working $idle $(agy_log_for $p)"; fi
  done
}

# Builder T3 jobs: "<id> <branch> <working|frozen> <idle_seconds>"
claude_status() {
  local id br slug wt last idle
  "$AWR_DIR/claude-job.sh" list 2>/dev/null | grep -v '^import:' | awk '$2 ~ /^(running|starting|pending)$/ { id=$1; $1=""; $2=""; sub(/^ +/,""); print id "|" $0 }' | while IFS='|' read id br; do
    slug=${br//\//-}
    wt=$(ls -d "$T3_WORKTREES/${AWR_REPO:t}/${slug[1,24]}"* 2>/dev/null | head -1)
    if [[ -n $wt ]]; then
      last=$(find "$wt" -type f -not -path '*/target/*' -not -path '*/node_modules/*' -mmin -$(( CLAUDE_STALE / 60 )) -print -quit 2>/dev/null)
      if [[ -n $last ]]; then idle=0; else
        last=$(find "$wt" -type f -not -path '*/target/*' -print0 2>/dev/null | xargs -0 stat -f %m 2>/dev/null | sort -n | tail -1)
        idle=$(( $(now) - ${last:-0} )); fi
    else idle=0; fi
    if (( idle >= CLAUDE_STALE )); then echo "$id $br frozen $idle"; else echo "$id $br working $idle"; fi
  done
}
