#!/bin/zsh
# Watchdog: keeps the war room awake without a paid babysitter. Start/check it with ./wake.sh
# Every minute: quick (cheap-model) reply if the owner has waited BOSS_WAIT seconds with no answer.
# Every CHECK_EVERY s: restart the orchestrator (agy) if gone or frozen; note frozen builder jobs;
#                      keep the Mac awake while agents work.
# Stop: pkill -f watchdog.sh        Log: logs/watchdog.log
source "${0:A:h}/agent-activity.sh"
cd "$AWR_DIR"
LOG=$AWR_HOME/logs/watchdog.log; ST=$AWR_DIR/.watchdog-state; PLAN=$AWR_DIR/TODAY-PLAN.md
WR=$WARROOM_LOG
POST=$AWR_DIR/warroom/post.sh
mkdir -p $ST; touch $ST/boss-seen $ST/boss-first $ST/claude-noted $WR
[[ -f $PLAN ]] || cp $AWR_DIR/examples/TODAY-PLAN.example.md $PLAN
say() { echo "$(date '+%Y-%m-%d %H:%M')  $*" >> $LOG; }
post() { [[ -n $NO_POST ]] || $POST "$WATCHDOG_NAME" "$*"; }

kill_tree() { local c; for c in $(pgrep -P $1); do kill_tree $c; done; kill $1 2>/dev/null; }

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

check_claude() {
  claude_status | while read id br state idle; do
    [[ $state == frozen ]] || continue
    grep -qxF "$id" $ST/claude-noted && continue
    echo "$id" >> $ST/claude-noted
    say "builder job $br ($id) looks frozen: no file changes for $(mins $idle) min (not killed)"
    post "${BUILDER_NAME}'s job on $br has shown no activity for $(mins $idle) min. I left it alone; someone should look."
  done
}

# --- quick replies to the owner (every minute) ---
# An owner line counts as answered if a later line is from one of REPLY_AGENTS.
boss_check() {
  local n line key first age msg
  grep -n '' $WR | tail -80 | grep -E "^[0-9]+:\[[0-9:]+\] ${OWNER_LABEL}:" | while IFS= read -r line; do
    n=${line%%:*}; line=${line#*:}
    key="$n|$line"
    grep -qxF "$key" $ST/boss-seen && continue
    if tail -n +$((n+1)) $WR | grep -E "^\[[0-9:]+\] (${REPLY_AGENTS}):" | grep -q .; then
      echo "$key" >> $ST/boss-seen; say "owner line $n was answered by an agent"; continue; fi
    first=$(grep -F "$key|" $ST/boss-first | tail -1); first=${first##*|}
    if [[ -z $first ]]; then echo "$key|$(now)" >> $ST/boss-first; continue; fi
    age=$(( $(now) - first ))
    (( age < BOSS_WAIT )) && continue
    print -r -- "$key" >> $ST/boss-due
    print -r -- "${line#*${OWNER_LABEL}: }" >> $ST/boss-due-msgs
  done
  [[ -s $ST/boss-due ]] || return
  if pgrep -f "${AGY_CMD} .*quick replier for the war room" >/dev/null; then say "quick reply already running, will check again"; rm -f $ST/boss-due $ST/boss-due-msgs; return; fi
  cat $ST/boss-due >> $ST/boss-seen
  msg=$(awk '{print "- " $0}' $ST/boss-due-msgs)
  rm -f $ST/boss-due $ST/boss-due-msgs
  say "owner message(s) unanswered for ${BOSS_WAIT}s+, starting one quick reply ($CHEAP_MODEL): $(echo $msg | cut -c1-150)"
  ( cd "$AWR_REPO" && nohup $AGY_CMD --dangerously-skip-permissions --model $CHEAP_MODEL --print-timeout 3m -p="You are the quick replier for the war room. The owner (${OWNER_LABEL}) said this in the war room and nobody has answered yet:
$msg
Reply in plain English within a minute: acknowledge, answer if you can, and say who will do it. Post exactly ONE line covering all of the above with: $POST \"${QUICK_NAME}\" \"${OWNER_LABEL}, <your reply>\"
If any of it is a task, add one short line per task under 'Pick up unfinished work:' in $PLAN.
For context read the last 30 lines of $WR and $PLAN. Do not change code, open PRs, merge, or change repo access. Then exit." > $AWR_HOME/logs/quickreply-$(date +%Y%m%d-%H%M%S).log 2>&1 & )
}

if [[ $1 == once ]]; then boss_check; check_agy; check_claude; exit 0; fi
if [[ $1 == boss ]]; then boss_check; exit 0; fi
say "watchdog started (pid $$)"
last5=0
while true; do
  boss_check
  if (( $(now) - last5 >= CHECK_EVERY )); then check_agy; check_claude; last5=$(now); fi
  sleep 60
done
