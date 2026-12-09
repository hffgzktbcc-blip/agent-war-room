# agent-war-room configuration.
#   cp config.example.sh config.sh     then edit config.sh (it is gitignored).
# Plain shell variables only (works in zsh and bash). Every script loads config.sh if it
# exists, otherwise these defaults. Environment variables of the same name override both.

# --- Paths -----------------------------------------------------------------
AWR_REPO="${AWR_REPO:-$HOME/Projects/my-project}"   # the git repo your builders work in
# AWR_HOME = this folder (scripts, TODAY-PLAN.md, state, logs). Leave unset to use the repo folder you cloned.
# AWR_HOME="$HOME/agent-war-room"
WARROOM_LOG="${WARROOM_LOG:-${AWR_HOME:-$AWR_DIR}/warroom/WARROOM.log}"   # the shared chat log (plain text)

# --- Names shown in the war-room log ------------------------------------------
OWNER_LABEL="BOSS"            # you, when you type in the war room
ORCH_NAME="Antigravity"       # orchestrator label
BUILDER_NAME="Claude"         # builder label
LEAD_NAME="Lead"              # optional third voice (a human-run or spare agent)
WATCHDOG_NAME="Watchdog"
QUICK_NAME="Quick reply"
# An owner line counts as answered when a LATER line starts with one of these names:
REPLY_AGENTS="${ORCH_NAME}|${BUILDER_NAME}|${LEAD_NAME}|${QUICK_NAME}"

# --- Models -------------------------------------------------------------------
BUILDER_MODEL="sonnet"                  # `claude --model`: builder (fresh, capped runs)
BUILDER_MODEL_ID="claude-sonnet-5-5"    # full id, used when the job goes through the T3 server
PLANNER_MODEL="opus"                    # read-only planner; plans only
ORCH_MODEL="your-orchestrator-model"    # `agy --model` for the orchestrator (see `agy --help`)
CHEAP_MODEL="your-cheap-model"          # `agy --model` for log reading, quick replies, digests
AGY_CMD="agy"                           # Antigravity CLI binary

# --- Turn caps ----------------------------------------------------------------
BUILDER_MAX_TURNS=60          # Sonnet builder cap
BUILDER_STOP_NEAR=45          # told to stop and leave a handoff note near this many turns
PLANNER_MAX_TURNS=20          # Opus planner cap

# --- Watchdog -----------------------------------------------------------------
AGY_STALE=1800                # orchestrator "frozen" = alive but no output for 30 min
CLAUDE_STALE=2700             # builder job "frozen" = no file changes for 45 min
BOSS_WAIT=120                 # seconds an owner message waits before a quick reply is sent
CHECK_EVERY=300               # seconds between orchestrator / builder health checks
MAX_RELAUNCH=8                # max orchestrator relaunches per day
QUOTA_PAUSE=1800              # wait this long after a quota message before relaunching

# --- Night shutdown -----------------------------------------------------------
NIGHT_START=2255              # HHMM. Only acts between NIGHT_START and NIGHT_END
NIGHT_END=0700
QUIET_CHECKS=3                # consecutive quiet checks (10 min apart) before shutdown
QUIET_INITIAL_SLEEP=1200      # grace period after start

# --- Git / T3 -----------------------------------------------------------------
GIT_AUTHOR_NAME_PUBLIC="your-github-handle"   # commit author for agent work
T3_URL="http://127.0.0.1:3773"                # optional headless T3 Code server
T3_WORKTREES="$HOME/.t3/worktrees"            # where T3 puts job worktrees

# --- Job queue (night-queue.sh) -------------------------------------------------
# Prompt files named prompts/job-1.md, job-2.md, ... ; first line "BRANCH: name" optional.
QUEUE_PREFIX="prompts/job-"
QUEUE_JOBS="1 2 3 4"
QUEUE_MAX_HOURS=9

# --- Day helpers (team-helpers.sh) --------------------------------------------
# "branch:prompt-file" pairs, run one at a time between DAY_START and DAY_END (hours).
QUEUE_DAY=""                  # e.g. "feat/one:prompts/job-1.md feat/two:prompts/job-2.md"
DAY_START=7
DAY_END=21
DIGEST_TIME=1830              # HHMM: cheap model writes a plain-English summary of the day
GITHUB_REPO=""                # optional "owner/name" for merged-PR notifications via gh
