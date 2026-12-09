#!/bin/zsh
# One command to make sure the war room is awake:  ./wake.sh
# Starts the watchdog if it isn't running, does one check right now, and prints a plain status.
source "${0:A:h}/agent-activity.sh"
cd "$AWR_DIR"
wd_pids() { pgrep -f '(^|/)watchdog\.sh$'; }
if [[ -z $(wd_pids) ]]; then
  ( nohup $AWR_DIR/watchdog.sh >> $AWR_HOME/logs/watchdog.log 2>&1 & )
  sleep 1
  echo "Watchdog: started."
else
  echo "Watchdog: on."
fi
$AWR_DIR/watchdog.sh once

rows=$(agy_status)
if [[ -z $rows ]]; then echo "${ORCH_NAME}: not running (the watchdog will start it)."
else echo "$rows" | while read p state idle log; do
  if [[ $state == working ]]; then echo "${ORCH_NAME}: working (last activity $(mins $idle) min ago)"
  else echo "${ORCH_NAME}: frozen (no activity for $(mins $idle) min)"; fi
done; fi

cl=$(claude_status); n=$(echo "$cl" | grep -c ' working '); f=$(echo "$cl" | grep -c ' frozen ')
echo "${BUILDER_NAME}: $n job(s) running, $f look frozen"
touch $WARROOM_LOG
grep -n '' $WARROOM_LOG | tail -80 | grep -E "^[0-9]+:\[[0-9:]+\] ${OWNER_LABEL}:" | while IFS= read -r l; do
  n=${l%%:*}
  tail -n +$((n+1)) $WARROOM_LOG | grep -E "^\[[0-9:]+\] (${REPLY_AGENTS}):" | grep -q . || echo x
done | wc -l | awk '{print "Owner messages in the recent war room with no reply yet: " $1}'
pgrep -f '(^|/)quiet-shutdown\.sh' >/dev/null && echo "Night shutdown: on (only acts ${NIGHT_START}-${NIGHT_END})." || echo "Night shutdown: off (start it with ./quiet-shutdown.sh &)."
