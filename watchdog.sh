#!/bin/zsh
# Watchdog: keeps the war room awake without a paid babysitter. Start/check it with ./wake.sh
# Every minute: a real, direct reply (quick-reply.sh) if the owner has waited BOSS_WAIT seconds with no answer, and a lead job
#               is started right away if none runs (claude-lead.sh: daily cap, night block, disk check, pause flags still apply);
#               stop a test/build run a builder job left running past STUCK_TEST_SECS (15 min, LONG_RUN_OK allows longer);
#               start the phone web page and its tunnel if present (webui/).
# Every CHECK_EVERY s: restart the orchestrator (agy) if gone or frozen (not if AGY_OFF exists); end a lead job frozen 45+ min with
#                      nothing running under it (FROZEN_KILL_OFF switches that off); note other frozen builder jobs; keep the Mac awake.
# Stop: pkill -f watchdog.sh        Log: logs/watchdog.log
source "${0:A:h}/agent-activity.sh"
cd "$AWR_DIR"
LOG=${WATCHDOG_LOG:-$AWR_HOME/logs/watchdog.log}; ST=${STATE_DIR:-$AWR_DIR/.watchdog-state};   # WATCHDOG_LOG / STATE_DIR: tests only
 PLAN=$AWR_DIR/TODAY-PLAN.md
WR=$WARROOM_LOG
CAFFEINATE=${CAFFEINATE:-caffeinate}
POST=$AWR_DIR/warroom/post.sh
mkdir -p $ST; touch $ST/boss-seen $ST/boss-first $ST/claude-noted $ST/stuck-reported $ST/frozen-killed $WR
[[ -f $PLAN ]] || cp $AWR_DIR/examples/TODAY-PLAN.example.md $PLAN
say() { echo "$(date '+%Y-%m-%d %H:%M')  $*" >> $LOG; }
post() { [[ -n $NO_POST ]] || $POST "$WATCHDOG_NAME" "$*"; }

kill_tree() { local c; for c in $(pgrep -P $1); do kill_tree $c; done; kill $1 2>/dev/null; }

stop_proc() { # SIGTERM this one process (and its own children), SIGKILL after ~5 s if still alive. Never a builder (claude) process.
  local p=$1 c i; local -a kids
  [[ $p == <-> ]] && (( p > 1 )) || return 1
  kids=($(pgrep -P $p))
  kill -TERM $p $kids 2>/dev/null
  for i in 1 2 3 4 5; do kill -0 $p 2>/dev/null || break; sleep 1; done
  kill -0 $p 2>/dev/null && kill -KILL $p 2>/dev/null
  for c in $kids; do kill -0 $c 2>/dev/null && kill -KILL $c 2>/dev/null; done
  return 0; }

quota_recent() { # true if an orchestrator log ended on a quota message in the last 30 min
  local f
  local -a logs
  logs=(${(f)"$(main_agy_pids | while read p; do agy_log_for $p; done)"})
  [[ -s $ST/last-agy-log ]] && logs+=("$(cat $ST/last-agy-log)")
  for f in $logs; do
    [[ -f $f ]] && tail -c 3000 "$f" | grep -qiE 'quota reached|RESOURCE_EXHAUSTED|rate limit' && (( $(now) - $(mtime $f) < QUOTA_PAUSE )) && return 0
  done
  return 1
}

launch_agy() { # $1 reason, $2 war-room sentence
  local n log
  n=$(grep -c "^$(date +%Y-%m-%d).*relaunched orchestrator" $LOG); n=${n:-0}
  if (( n >= MAX_RELAUNCH )); then
    grep -q "$(date +%F)" $ST/cap 2>/dev/null || { say "relaunch cap reached ($MAX_RELAUNCH today), not restarting"; date +%F > $ST/cap; }
    return; fi
  if quota_recent; then
    [[ -f $ST/quota-noted ]] && (( $(now) - $(mtime $ST/quota-noted) < QUOTA_PAUSE )) || { say "orchestrator hit its quota, waiting before restarting"; touch $ST/quota-noted; }
    return; fi
  log=$AWR_HOME/logs/agy-$(date +%Y%m%d-%H%M).log
  # The prompt is the ONE plan file, re-read at every relaunch, so a restart never uses stale instructions.
  ( cd "$AWR_REPO" && nohup $AGY_CMD --dangerously-skip-permissions --model $ORCH_MODEL -p="$(cat $PLAN)" > "$log" 2>&1 & )
  echo $log > $ST/last-agy-log
  say "relaunched orchestrator ($1), log $log, prompt TODAY-PLAN.md"
  post "$2"
}

check_agy() {
  [[ -e $AWR_HOME/AGY_OFF ]] && return   # orchestrator is off (e.g. out of usage); never start/restart/stop it
  local -a working frozen
  working=(${(f)"$(agy_status | awk '$2=="working" {print $1}')"})
  frozen=(${(f)"$(agy_status | awk '$2=="frozen" {print $1" "$3}')"})
  working=(${working:#}); frozen=(${frozen:#})
  local e p idle
  for e in $frozen; do
    p=${e%% *}; idle=${e##* }
    agy_log_for $p > $ST/last-agy-log
    kill_tree $p
    say "stopped frozen orchestrator pid $p (no output for $(mins $idle) min)"
    (( ${#working} > 0 )) && post "an old ${ORCH_NAME} run had been frozen for $(mins $idle) min, so I stopped it. Another one is working."
  done
  if (( ${#working} > 0 )); then
    for p in $working; do
      pgrep -f "caffeinate -i -w $p\$" >/dev/null || ( nohup caffeinate -i -w $p >/dev/null 2>&1 & )
    done
    return
  fi
  if (( ${#frozen} > 0 )); then
    idle=${frozen[1]##* }
    launch_agy "was frozen" "${ORCH_NAME} was frozen $(mins $idle) min, restarted it with today's plan."
  else
    launch_agy "not running" "${ORCH_NAME} was not running, started it with today's plan."
  fi
}

# A1: a test/build run (a command matching STUCK_TEST_REGEX) under a builder job that runs past STUCK_TEST_SECS
# (STUCK_TEST_SECS, default 900 s; longer only if LONG_RUN_OK allows it) is stopped. The builder job, its shell and `time` wrapper are left alone:
# the wrapper ends by itself when the test dies, so the job sees a failed command and carries on.
check_stuck() {
  local pid secs cwd br lim key
  test_runs | while read -r pid secs cwd br; do
    lim=$(long_run_secs "$br $cwd")
    (( secs > lim )) || continue
    key="$pid|$(ps -o lstart= -p $pid 2>/dev/null)"
    grep -qxF "$key" $ST/stuck-reported && continue
    echo "$key" >> $ST/stuck-reported
    stop_proc $pid
    say "stopped stuck test/build run pid $pid in $br: ran $(mins $secs) min (limit $(mins $lim) min)"
    post "stopped a test/build run that was stuck for $(( (lim + 59) / 60 ))+ min in $br; the job can carry on."
  done
}

# A3: a builder LEAD job ($LEAD_PREFIX...) frozen 45+ min (claude_status) with no child work (only the t3-claude wrapper and
# github-mcp-server under it) is ended: SIGTERM to that job's own claude process only, SIGKILL after ~10 s. Once per job id.
# Off switch: touch FROZEN_KILL_OFF in the war-room folder. Returns 0 if the job was ended.
end_frozen_lead() { # id branch idle_seconds
  local id=$1 br=$2 idle=$3 jp jw p="" c k i busy=0
  [[ -e $AWR_HOME/FROZEN_KILL_OFF ]] && return 1
  [[ $br == ${LEAD_PREFIX}* ]] || return 1
  grep -qxF "$id" $ST/frozen-killed && return 1
  ps_snapshot
  while read -r jp jw; do cwd_is_job "$jw" "$br" && { p=$jp; break; }; done < <(claude_job_pids)
  [[ -n $p ]] || return 1
  for k in $(descendants $p); do
    c=$CMD_OF[$k]
    [[ $c == *"trap '' TERM"* || $c == *github-mcp-server* || $c == *t3-claude* || $c == *caffeinate* ]] && continue
    busy=1
  done
  (( busy )) && return 1
  echo "$id" >> $ST/frozen-killed
  kill -TERM $p 2>/dev/null
  for i in 1 2 3 4 5 6 7 8 9 10; do kill -0 $p 2>/dev/null || break; sleep 1; done
  kill -0 $p 2>/dev/null && kill -KILL $p 2>/dev/null
  say "ended frozen builder lead job $br ($id, pid $p): no file changes for $(mins $idle) min, nothing running under it"
  post "ended ${BUILDER_NAME} job $br; it had been frozen for $(mins $idle) min with nothing running under it. A fresh lead job can start."
  return 0
}

check_claude() {
  claude_status | grep -q ' working ' && ( nohup $CAFFEINATE -i -t 400 >/dev/null 2>&1 & )
  claude_status | while read id br state idle; do
    [[ $state == frozen ]] || continue
    end_frozen_lead "$id" "$br" "$idle" && continue
    grep -qxF "$id" $ST/claude-noted && continue
    echo "$id" >> $ST/claude-noted
    say "builder job $br ($id) looks frozen: no file changes for $(mins $idle) min (not killed)"
    post "${BUILDER_NAME}'s job on $br has shown no activity for $(mins $idle) min. I left it alone; someone should look."
  done
}

# B1: an owner line (OWNER_LABEL, default BOSS) is answered only by a LATER ${QUICK_NAME} line that starts with the owner label (a real
# reply from quick-reply.sh). A vague agent line that merely mentions the owner does not count. Exactly one reply per owner line,
# BOSS_WAIT s after the watchdog first saw it; state = boss-seen, keyed "line number|text", so it is never repeated.
# B3: when a reply is due, claude-lead.sh is kicked (LEAD_BOSS_KICK=1: skips only the gap) with the owner text in
# .watchdog-state/boss-priority; it still starts nothing if a lead job runs, or at the cap / night / disk / pause limits.
# B4: a quick-reply.sh older than 5 min is treated as stale and does not block (anchored match, so a shell that merely
# mentions the file name does not either).
quick_reply_running() {
  local pid c
  ps_snapshot
  for pid c in ${(kv)CMD_OF}; do
    [[ $c =~ '^(/bin/(ba|z)?sh |zsh )?([^ ]*/)?quick-reply\.sh( |$)' ]] || continue
    (( $(etime_secs $ET_OF[$pid]) < ${QR_STALE_SECS:-300} )) && return 0
    say "ignoring stale quick-reply.sh pid $pid (running $(mins $(etime_secs $ET_OF[$pid])) min)"
  done
  return 1
}
boss_check() {
  local n line key first age msg before after held
  rm -f $ST/boss-due $ST/boss-due-msgs
  grep -n '' $WR | tail -80 | grep -E "^[0-9]+:\[[0-9:]+\] ${OWNER_LABEL}:" | while IFS= read -r line; do
    n=${line%%:*}; line=${line#*:}
    key="$n|$line"
    grep -qxF "$key" $ST/boss-seen && continue
    if tail -n +$((n+1)) $WR | grep -qE "^\[[0-9:]+\] ${QUICK_NAME}: ${OWNER_LABEL}"; then
      echo "$key" >> $ST/boss-seen; say "owner line $n already got a ${QUICK_NAME} reply"; continue; fi
    first=$(grep -F "$key|" $ST/boss-first | tail -1); first=${first##*|}
    if [[ -z $first ]]; then first=$(now); echo "$key|$first" >> $ST/boss-first; fi
    age=$(( $(now) - first ))
    (( age < BOSS_WAIT )) && continue
    print -r -- "$key" >> $ST/boss-due
    print -r -- "${line#*${OWNER_LABEL}: }" >> $ST/boss-due-msgs
  done
  [[ -s $ST/boss-due ]] || return
  if quick_reply_running; then say "quick reply already running, will check again"; rm -f $ST/boss-due $ST/boss-due-msgs; return; fi
  cat $ST/boss-due >> $ST/boss-seen
  cp $ST/boss-due-msgs $ST/boss-msgs-now; msg=$(awk '{print "- " $0}' $ST/boss-due-msgs)
  rm -f $ST/boss-due $ST/boss-due-msgs
  say "owner message(s) waited ${BOSS_WAIT}s+ with no real reply: $(echo $msg | cut -c1-150)"
  # a standing instruction quick-reply.sh queued earlier must survive this kick (claude-lead.sh deletes boss-priority when a job starts with it)
  held=$ST/boss-priority-held; rm -f $held; [[ -s $ST/boss-priority ]] && mv $ST/boss-priority $held
  { [[ -s $held ]] && cat $held; cat $ST/boss-msgs-now; } > $ST/boss-priority
  before=$(wc -l < $ST/lead-starts.log 2>/dev/null); before=${before:-0}
  LEAD_BOSS_KICK=1 $AWR_DIR/claude-lead.sh
  rm -f $ST/boss-priority
  after=$(wc -l < $ST/lead-starts.log 2>/dev/null); after=${after:-0}
  local kicked=0; (( after > before )) && { kicked=1; say "owner kick: started a lead job right away"; }
  if (( kicked )); then rm -f $held; else [[ -s $held ]] && mv $held $ST/boss-priority; fi   # no job started: keep the queued instruction for the next one
  say "starting one reply (direct answer from the cheap model + live facts)"
  if [[ -n $BOSS_SYNC ]]; then BOSS_KICKED=$kicked $AWR_DIR/quick-reply.sh $ST/boss-msgs-now
  else ( BOSS_KICKED=$kicked nohup $AWR_DIR/quick-reply.sh $ST/boss-msgs-now >/dev/null 2>&1 & ); fi
}

if [[ $1 == once ]]; then boss_check; check_stuck; check_agy; check_claude; $AWR_DIR/claude-lead.sh; exit 0; fi
if [[ $1 == boss ]]; then boss_check; exit 0; fi
if [[ $1 == stuck ]]; then check_stuck; exit 0; fi     # tests: only the stuck test/build check
if [[ $1 == frozen ]]; then check_claude; exit 0; fi   # tests: only the 5-min builder check
say "watchdog started (pid $$)"
last5=0
while true; do
  boss_check
  check_stuck
  [[ -x $AWR_DIR/webui/start.sh ]] && $AWR_DIR/webui/start.sh      # phone page + tunnel (optional; each is safe to call every minute)
  [[ -x $AWR_DIR/webui/tunnel.sh ]] && $AWR_DIR/webui/tunnel.sh
  $AWR_DIR/claude-lead.sh
  if (( $(now) - last5 >= CHECK_EVERY )); then check_agy; check_claude; last5=$(now); fi
  sleep 60
done
