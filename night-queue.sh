#!/bin/zsh
# Run the planner's jobs one at a time (the next starts only when no builder job is running).
# Files: ${QUEUE_PREFIX}1.md, 2.md ... (see config). Optional first line "BRANCH: name".
# Stop: pkill -f night-queue.sh
source "${0:A:h}/lib.sh"
cd "$AWR_DIR"
busy(){ ./claude-job.sh list 2>/dev/null | grep -v import: | grep -qiE "running|starting|pending" || pgrep -f 'claude -p --model' >/dev/null; }
end=$(( $(date +%s) + QUEUE_MAX_HOURS*3600 ))
for N in ${=QUEUE_JOBS}; do
  f=${QUEUE_PREFIX}$N.md
  while [ ! -f $f ] || busy; do [ $(date +%s) -gt $end ] && exit 0; sleep 120; done
  b=$(grep -m1 '^BRANCH:' $f | sed 's/BRANCH: *//'); [ -z "$b" ] && b=queue/job-$N
  ./claude-job.sh "$b" "$f" >> logs/night-queue.log 2>&1
  warroom/post.sh "Job queue" "Job $N started on $b ($BUILDER_MODEL)." >/dev/null 2>&1
  echo "$(date +%H:%M) started $N $b" >> logs/night-queue.log; sleep 180
done
