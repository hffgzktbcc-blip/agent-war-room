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
  # CLAUDE_STATUS_FILE (tests only): print that file's lines instead of asking T3.
  [[ -n $CLAUDE_STATUS_FILE ]] && { cat "$CLAUDE_STATUS_FILE" 2>/dev/null; return 0; }
  "$AWR_DIR/claude-job.sh" list 2>/dev/null | grep -v '^import:' | awk '$2 ~ /^(running|starting|pending)$/ { id=$1; $1=""; $2=""; sub(/^ +/,""); print id "|" $0 }' | while IFS='|' read id br; do
    slug=${br//\//-}
    wt=$(setopt localoptions nullglob; ls -d "$T3_WORKTREES/${AWR_REPO:t}/${slug[1,24]}"*(N) 2>/dev/null | head -1)
    if [[ -n $wt ]]; then
      last=$(find "$wt" -type f -not -path '*/target/*' -not -path '*/node_modules/*' -mmin -$(( CLAUDE_STALE / 60 )) -print -quit 2>/dev/null)
      if [[ -n $last ]]; then idle=0; else
        last=$(find "$wt" -type f -not -path '*/target/*' -print0 2>/dev/null | xargs -0 stat -f %m 2>/dev/null | sort -n | tail -1)
        idle=$(( $(now) - ${last:-0} )); fi
    else idle=0; fi
    if (( idle >= CLAUDE_STALE )); then echo "$id $br frozen $idle"; else echo "$id $br working $idle"; fi
  done
}

# ---------------------------------------------------------------------------------------------
# Process helpers for the auto-unstick checks (watchdog.sh: stuck test/build runs, frozen lead jobs) and quick-reply.sh (live facts).
# A "builder job" = a `claude` process whose cwd is under $T3_WORKTREES/<repo name>/ (T3 job), or a fallback `claude -p` whose cwd is
# $AWR_REPO. STUCK_CLAUDE_ROOTS (space separated dirs) replaces both: tests only, so a test can never match a real job.
# STUCK_TEST_REGEX (config.sh) says which command lines count as a test/build run. It is only ever applied to processes that
# descend from a builder job, so nothing else on the machine is touched.
typeset -gA PP_OF CMD_OF ET_OF KIDS
etime_secs() { # ps etime ([[dd-]hh:]mm:ss) -> seconds
  local e=$1 d=0 h=0 m=0 s=0; local -a p
  [[ $e == *-* ]] && { d=${e%%-*}; e=${e#*-}; }
  p=(${(s.:.)e})
  case ${#p} in 3) h=$p[1]; m=$p[2]; s=$p[3];; 2) m=$p[1]; s=$p[2];; 1) s=$p[1];; esac
  echo $(( 10#$d*86400 + 10#$h*3600 + 10#$m*60 + 10#$s )); }
ps_snapshot() { # fills PP_OF CMD_OF ET_OF KIDS from one ps call
  local pid pp et cmd
  PP_OF=(); CMD_OF=(); ET_OF=(); KIDS=()
  while read -r pid pp et cmd; do
    [[ $pid == <-> ]] || continue
    PP_OF[$pid]=$pp; CMD_OF[$pid]=$cmd; ET_OF[$pid]=$et; KIDS[$pp]="$KIDS[$pp] $pid"
  done < <(ps -axo pid=,ppid=,etime=,command= 2>/dev/null); }
descendants() { local c; for c in ${=KIDS[$1]}; do echo $c; descendants $c; done; }
pid_cwd() { lsof -a -p $1 -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' | head -1; }
job_branch() { # cwd -> branch name (or a label)
  local b
  [[ $1 == $AWR_REPO ]] && { echo "claude -p job"; return; }
  b=$(git -C "$1" symbolic-ref --short -q HEAD 2>/dev/null); echo ${b:-${1:t}}; }
claude_job_pids() { # needs ps_snapshot first; prints "<pid> <cwd>" per builder job process
  local pid c w r roots
  roots=${STUCK_CLAUDE_ROOTS:-$T3_WORKTREES/${AWR_REPO:t}/}
  for pid c in ${(kv)CMD_OF}; do
    [[ ${c%% *} == claude || ${c%% *} == */claude ]] || continue
    w=$(pid_cwd $pid); [[ -n $w ]] || continue
    for r in ${=roots}; do r=${r%/}/; [[ $w/ == $r* ]] && { echo "$pid $w"; continue 2; }; done
    [[ -z $STUCK_CLAUDE_ROOTS && $w == $AWR_REPO && $c == "claude -p"* ]] && echo "$pid $w"
  done; return 0; }
# test_runs: one line "<pid> <running_seconds> <job cwd> <git branch>" for every process matching STUCK_TEST_REGEX that descends
# from a builder job process. Nothing else is ever listed.
test_runs() {
  local jp jw pid c a j n; typeset -A JOBCWD
  ps_snapshot
  while read -r jp jw; do [[ -n $jp ]] && JOBCWD[$jp]=$jw; done < <(claude_job_pids)
  (( ${#JOBCWD} )) || return 0
  for pid c in ${(kv)CMD_OF}; do
    [[ $c =~ $STUCK_TEST_REGEX ]] || continue
    a=$PP_OF[$pid]; j=""; n=0
    while [[ -n $a && $a != 0 && $a != 1 ]] && (( n++ < 30 )); do
      [[ -n $JOBCWD[$a] ]] && { j=$a; break; }; a=$PP_OF[$a]; done
    [[ -n $j ]] || continue
    echo "$pid $(etime_secs $ET_OF[$pid]) $JOBCWD[$j] $(job_branch $JOBCWD[$j])"
  done; return 0; }
# cwd_is_job <cwd> <thread title e.g. lead/20261209-1146>: the T3 worktree dir name starts with the title slug (same rule as claude_status).
cwd_is_job() { local slug=${2//\//-}; [[ ${1:t} == ${slug[1,24]}* ]]; }
# long_run_secs <"branch cwd">: how long a test/build run in that job may go. Default STUCK_TEST_SECS (900 = 15 min).
# $LONG_RUN_FILE (default: LONG_RUN_OK in the war-room folder) lets a planned long run go longer. One line each:
#   [YYYY-MM-DD HH:MM ]<branch-or-substring> <max-minutes>     e.g.  lead/20261209-1146 70
# A line with a timestamp is ignored once it is older than 3 hours; a line without one never expires (delete it when done).
long_run_secs() {
  local base=$STUCK_TEST_SECS best l t mins sub f=${LONG_RUN_FILE:-$AWR_HOME/LONG_RUN_OK}
  best=$base
  [[ -f $f ]] || { echo $base; return; }
  while IFS= read -r l; do
    [[ -z $l || $l == \#* ]] && continue
    if [[ $l =~ '^([0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}) (.*)$' ]]; then
      t=$(date -j -f '%Y-%m-%d %H:%M' "$match[1]" +%s 2>/dev/null) || continue
      l=$match[2]; (( $(now) - t > 10800 )) && continue
    fi
    mins=${l##* }; sub=${l% *}
    [[ $mins == <-> && -n $sub && ( $1 == *${sub}* || $1 == *${sub//\//-}* ) ]] || continue
    (( mins*60 > best )) && best=$(( mins*60 ))
  done < $f
  echo $best; }
