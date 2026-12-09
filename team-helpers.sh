#!/bin/zsh
# Optional daytime helper loop (no paid agent needed):
#  1. job queue: one builder job at a time between DAY_START and DAY_END (QUEUE_DAY in config)
#  2. Mac notifications: merged PRs (needs gh + GITHUB_REPO) and owner messages unanswered for 10 min
#  3. evening digest: the CHEAP model writes a one-page plain-English summary from the war-room log
# Stop: pkill -f team-helpers.sh      Log: logs/team-helpers.log
source "${0:A:h}/lib.sh"
cd "$AWR_DIR"
ST=$AWR_DIR/.helpers-state; LOG=$AWR_HOME/logs/team-helpers.log
mkdir -p $ST; touch $ST/seen $WARROOM_LOG
ping() { osascript -e "display notification \"$2\" with title \"war room: $1\" sound name \"Glass\""; echo "$(date '+%m%d %H:%M') ping $1: $2" >>$LOG; }
once() { grep -qxF "$1" $ST/seen && return 1; echo "$1" >>$ST/seen; }
while true; do
  H=$(date +%H); HM=$(date +%H%M); L=$(./claude-job.sh list 2>/dev/null | grep -v '^import')
  # 1. JOB QUEUE
  if [[ $((10#$H)) -ge $DAY_START && $((10#$H)) -lt $DAY_END ]] && ! echo "$L" | grep -q ' running '; then
    for q in ${=QUEUE_DAY}; do br=${q%%:*}; pf=${q#*:}
      echo "$L" | grep -q " $br\$" && continue
      ./claude-job.sh $br $pf >>$LOG 2>&1
      warroom/post.sh "Job queue" "Builder finished its last job, so I started the next one from the plan: $br."; break
    done
  fi
  # 2. PINGS
  if [[ -n $GITHUB_REPO ]] && command -v gh >/dev/null; then
    gh pr list -R $GITHUB_REPO --state merged -L 5 --json number,title -q '.[]|"\(.number)|\(.title)"' 2>/dev/null | while IFS='|' read n t; do
      [[ -f $ST/primed ]] || { once "m $n"; continue; }; once "m $n" && ping "merged #$n" "$t"; done
  fi
  touch $ST/primed
  last=$(tail -1 $WARROOM_LOG)
  if [[ $last == *"] ${OWNER_LABEL}:"* ]] && [[ $(( $(date +%s) - $(stat -f %m $WARROOM_LOG) )) -gt 600 ]]; then
    once "owner $last" && ping "unanswered" "Your war-room message has had no answer for 10 minutes."; fi
  # 3. EVENING DIGEST (cheap model)
  if [[ $((10#$HM)) -ge $DIGEST_TIME ]] && once "digest $(date +%F)"; then
    D=$AWR_HOME/inbox/digest-$(date +%F).md
    $AGY_CMD --model $CHEAP_MODEL -p="Write a plain-English digest of today's work, max one page: what got done, what is blocked, what's next. Never claim anything not shown below. War room (last 250 lines): $(tail -250 $WARROOM_LOG)" > $D 2>&1
    open -a TextEdit $D; ping "evening digest" "Today's plain summary is open in TextEdit."
  fi
  sleep 300
done
