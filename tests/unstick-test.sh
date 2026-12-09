#!/bin/zsh
# Tests for the auto-unstick helpers, the lead-loop limits and the owner-line handling. Run: tests/unstick-test.sh
# Fake status files and a fake builder process under a temp folder; never touches a real job.
AWR=${0:A:h:h}; T=$(cd $(mktemp -d) && pwd -P); trap 'kill $(jobs -p) 2>/dev/null; rm -rf $T' EXIT
export WARROOM_LOG=$T/WARROOM.log STATE_DIR=$T/st WATCHDOG_LOG=$T/wd.log NO_POST=1 AWR_REPO=$T/repo STUCK_CLAUDE_ROOTS=$T/jobs/ LONG_RUN_FILE=$T/LONG_RUN_OK CAFFEINATE=true
export AWR_HOME=$T/home; mkdir -p $AWR_HOME $STATE_DIR $T/jobs/lead-20261209-1000 $T/repo; : > $WARROOM_LOG; : > $STATE_DIR/lead-starts.log
pass=0; fail=0
ok() { if eval "$2"; then pass=$((pass+1)); echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1"; fi }
source $AWR/agent-activity.sh

# --- long_run_secs: default 15 min, LONG_RUN_OK override, expiry ---
ok "default limit is 15 min" '[[ $(long_run_secs "lead/x") == 900 ]]'
print "lead/x 70" > $LONG_RUN_FILE
ok "LONG_RUN_OK raises the limit for a matching branch" '[[ $(long_run_secs "lead/x /tmp") == 4200 ]]'
ok "...but not for another branch" '[[ $(long_run_secs "lead/y") == 900 ]]'
print "2020-01-01 10:00 lead/x 70" > $LONG_RUN_FILE
ok "an old timestamped line is ignored" '[[ $(long_run_secs "lead/x") == 900 ]]'
ok "etime parsing" '[[ $(etime_secs 01:02:03) == 3723 && $(etime_secs 2-00:00:05) == 172805 && $(etime_secs 05:09) == 309 ]]'

# --- check_stuck: a fake "claude" job (cwd under the fake root) with a child that matches the test regex ---
mkdir -p $T/bin
# the child must look like a runaway test: name it pytest
cat > $T/bin/pytest <<'X'
#!/bin/zsh
exec -a pytest sleep 600
X
chmod +x $T/bin/pytest
( cd $T/jobs/lead-20261209-1000 && exec -a claude zsh -c "$T/bin/pytest & sleep 600 & wait" ) >/dev/null 2>&1 </dev/null & jobpid=$!
sleep 2
export STUCK_TEST_SECS=1
ok "test_runs sees the runaway test under the builder job" '[[ -n $(test_runs) ]]'
zsh $AWR/watchdog.sh stuck
sleep 1
ok "the runaway test run was stopped" '[[ -z $(test_runs) ]] && grep -q "stopped stuck test/build run" $WATCHDOG_LOG'
ok "the builder job itself was left alone" 'kill -0 $jobpid 2>/dev/null'
kill $jobpid 2>/dev/null

# --- frozen lead job with nothing under it is ended; FROZEN_KILL_OFF stops that ---
echo "job1 lead/20261209-1000 frozen 3000" > $T/status; export CLAUDE_STATUS_FILE=$T/status
( cd $T/jobs/lead-20261209-1000 && exec -a claude sleep 600 ) >/dev/null 2>&1 </dev/null & fp=$!
sleep 1
touch $AWR_HOME/FROZEN_KILL_OFF
zsh $AWR/watchdog.sh frozen
ok "FROZEN_KILL_OFF: frozen lead job is only noted, not killed" 'kill -0 $fp 2>/dev/null && grep -q "not killed" $WATCHDOG_LOG'
rm -f $AWR_HOME/FROZEN_KILL_OFF
zsh $AWR/watchdog.sh frozen; sleep 1
ok "frozen lead job with no children is ended" '! kill -0 $fp 2>/dev/null && grep -q "ended frozen builder lead job" $WATCHDOG_LOG'
kill $fp 2>/dev/null

# --- claude-lead.sh limits (dry run) ---
export LEAD_DRY_RUN=1 CLAUDE_STATUS_FILE=/dev/null; unset STUCK_CLAUDE_ROOTS
echo "go" > $T/lead.md; export LEAD_PROMPT=$T/lead.md NIGHT_START=2400 NIGHT_END=0000 LEAD_MIN_FREE_GB=0
out=$(zsh $AWR/claude-lead.sh); ok "starts one job when none runs (default cap 100)" '[[ $out == *"would start lead/"* && $out == *"of 100 today"* ]]'
echo "$(date +%F) 00:01 $(( $(date +%s) - 10 )) x lead/old" >> $STATE_DIR/lead-starts.log
out=$(zsh $AWR/claude-lead.sh); ok "60 s gap: a start 10 s ago blocks the next one" '[[ -z $out ]]'
out=$(LEAD_BOSS_KICK=1 zsh $AWR/claude-lead.sh); ok "owner kick skips only the gap" '[[ $out == *"would start lead/"* && $out == *"gap ignored"* ]]'
out=$(LEAD_MAX_DAY=1 LEAD_BOSS_KICK=1 zsh $AWR/claude-lead.sh); ok "daily cap still applies to a kick" '[[ $out == *"daily cap of 1"* ]]'
touch $AWR_HOME/LEAD_OFF; out=$(LEAD_BOSS_KICK=1 zsh $AWR/claude-lead.sh); rm -f $AWR_HOME/LEAD_OFF
ok "LEAD_OFF pause flag blocks even a kick" '[[ -z $out ]]'
out=$(NIGHT_START=0000 NIGHT_END=2400 LEAD_BOSS_KICK=1 zsh $AWR/claude-lead.sh); ok "night window blocks even a kick" '[[ -z $out ]]'
echo $(( $(date +%s) + 600 )) > $STATE_DIR/lead-pause-until; out=$(LEAD_BOSS_KICK=1 zsh $AWR/claude-lead.sh); rm -f $STATE_DIR/lead-pause-until
ok "usage-limit pause blocks even a kick" '[[ -z $out ]]'
echo "job9 lead/20261209-1000 working 5" > $T/status2; out=$(CLAUDE_STATUS_FILE=$T/status2 LEAD_BOSS_KICK=1 zsh $AWR/claude-lead.sh)
ok "a lead job already running blocks a kick" '[[ -z $out ]]'
echo "BOSS-note" > $STATE_DIR/boss-priority; out=$(LEAD_DRY_RUN=1 LEAD_BOSS_KICK=1 zsh $AWR/claude-lead.sh); rm -f $STATE_DIR/boss-priority
ok "owner text goes on top of the prompt as a PRIORITY note" '[[ $out == *"PRIORITY: the owner asked"* ]]'

# --- owner line: a normal agent line is not an answer; only "<QUICK_NAME>: BOSS..." is ---
export LEAD_DRY_RUN=1 CLAUDE_STATUS_FILE=/dev/null   # dry run: the owner-line test must never start a real job
cat > $T/qr.sh <<'X'
#!/bin/zsh
echo "called" >> $STATE_DIR/qr-called
X
chmod +x $T/qr.sh
print "[10:00] BOSS: please look at the build" > $WARROOM_LOG
print "[10:01] Claude: BOSS is mentioned here but this is not a reply" >> $WARROOM_LOG
rm -f $STATE_DIR/boss-*; : > $STATE_DIR/boss-seen
export BOSS_WAIT=0 BOSS_SYNC=1 NIGHT_START=2400 NIGHT_END=0000
zsh $AWR/watchdog.sh boss; sleep 1; zsh $AWR/watchdog.sh boss
ok "owner line mentioned by a vague agent line still gets a real reply" 'grep -q "starting one reply" $WATCHDOG_LOG || { echo "--- log:"; cat $WATCHDOG_LOG; false; }'
print "[10:09] BOSS: second question" >> $WARROOM_LOG
print "[10:10] Quick reply: BOSS, real answer. Status: x" >> $WARROOM_LOG
: > $WATCHDOG_LOG; zsh $AWR/watchdog.sh boss
ok "a ${QUICK_NAME:-Quick reply} line starting with BOSS counts as the answer" 'grep -q "already got a" $WATCHDOG_LOG && ! grep -q "starting one reply" $WATCHDOG_LOG'

echo "$pass passed, $fail failed"; (( fail == 0 ))
