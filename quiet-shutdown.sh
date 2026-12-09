#!/bin/zsh
# Shut the Mac down once all agents are quiet. Only active at night (NIGHT_START-NIGHT_END in config).
# A frozen agent (alive but no output for 30+ min) counts as QUIET, not busy.
# Test without shutting down:  QUIET_DRY_RUN=1 QUIET_SKIP_INITIAL_SLEEP=1 ./quiet-shutdown.sh once
# Stop: pkill -f quiet-shutdown.sh
source "${0:A:h}/agent-activity.sh"
cd "$AWR_DIR"
LOG=$AWR_HOME/logs/quiet-shutdown.log
night() { local hm=$((10#$(date +%H%M))); (( hm >= 10#$NIGHT_START || hm < 10#$NIGHT_END )); }
q=${Q_START:-0}
check() {
  if ! night && [[ -z $QUIET_IGNORE_NIGHT ]]; then q=0; echo "$(date +%H:%M) daytime, not counting" >> $LOG; return; fi
  local busy=""
  agy_status | grep -q ' working ' && busy="orchestrator working"
  pgrep -f 'claude -p' >/dev/null && busy="$busy claude-p"
  claude_status | grep -q ' working ' && busy="$busy builder-job"
  if [[ -n $busy ]]; then q=0; else q=$((q+1)); fi
  local froz=$(agy_status | awk '$2=="frozen"{printf "frozen-agy:%s ", $1}')
  echo "$(date +%H:%M) quiet=$q ${busy:+busy($busy)} $froz" >> $LOG
  if (( q >= QUIET_CHECKS )); then
    if [[ -n $QUIET_DRY_RUN ]]; then echo "$(date +%H:%M) DRY RUN: would post and shut the Mac down now" >> $LOG; return; fi
    warroom/post.sh "$WATCHDOG_NAME" "All agents quiet for $((QUIET_CHECKS * 10)) minutes, shutting the Mac down." >/dev/null 2>&1
    pkill -f night-queue.sh; sleep 5
    osascript -e 'tell application "System Events" to shut down'; exit 0
  fi
}
[[ -z $QUIET_SKIP_INITIAL_SLEEP ]] && sleep $QUIET_INITIAL_SLEEP
if [[ $1 == once ]]; then check; exit 0; fi
while true; do check; sleep 600; done
