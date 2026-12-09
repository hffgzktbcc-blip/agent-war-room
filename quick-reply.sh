#!/bin/zsh
# Direct reply to owner lines nobody answered. Started by watchdog.sh (boss_check). Posts as QUICK_NAME (default "Quick reply").
# usage: quick-reply.sh <file-with-the-owner-messages>
# The reply = "<OWNER_LABEL>, " + a DIRECT ANSWER (1-3 short sentences from the cheap model via ASK_CMD, given the live facts) + a brief
# "Status:" of FACTS built by this script. A vague nudge ("answer me", "anyone?") is answered by re-answering the earlier question that
# only got a status line. An instruction is queued in .watchdog-state/boss-priority (claude-lead.sh picks it up). A decision / human-only
# item says "This needs a decision: ..." and is never queued as work. The same reply is never posted twice in a row. If the model call
# fails, an honest fallback says so (it does not pretend). The API key is only used inside gemini-ask.sh and never printed.
# Env (tests): ASK_CMD=<script that stands in for the model>, QUICK_REPLY_DRY=1 print instead of post; QUICK_REPLY_NO_GEMINI=1 skip the
#   model; WARROOM_LOG, STATE_DIR, WATCHDOG_LOG, CLAUDE_STATUS_FILE, FACTS_NO_FETCH=1 (no git fetch). BOSS_KICKED=1 = the watchdog just
#   started a lead job.
source "${0:A:h}/agent-activity.sh"
cd "$AWR_DIR"
OWN=$OWNER_LABEL; QN=$QUICK_NAME; BN=$BUILDER_NAME
WR=$WARROOM_LOG; PLAN=$AWR_DIR/TODAY-PLAN.md; LOG=${WATCHDOG_LOG:-$AWR_HOME/logs/watchdog.log}
ST=${STATE_DIR:-$AWR_DIR/.watchdog-state}; REPO=$AWR_REPO; MAX_DAY=$LEAD_MAX_DAY
ASK=$ASK_CMD; [[ $ASK == */* ]] || ASK=$AWR_DIR/$ASK
POSTSH=$AWR_DIR/warroom/post.sh
clip() { (( ${#1} > $2 )) && echo "${1[1,$2-3]}..." || echo "$1"; }
say() { echo "$(date '+%Y-%m-%d %H:%M') $*" >> $LOG; }
msgs=$(cat "$1" 2>/dev/null); [[ -n $msgs ]] || exit 0

# Why no lead job can start right now (same limits as claude-lead.sh); empty if none applies.
block_reason() {
  local hm=$((10#$(date +%H%M))) n
  [[ -e $AWR_HOME/LEAD_OFF ]] && { echo "lead jobs are paused by hand"; return; }
  (( hm >= 10#$NIGHT_START || hm < 10#$NIGHT_END )) && { echo "it is the night window ($NIGHT_START-$NIGHT_END)"; return; }
  [[ -f $ST/lead-pause-until ]] && (( $(now) < $(cat $ST/lead-pause-until) )) && { echo "lead jobs are paused after a Claude usage-limit message"; return; }
  n=$(grep -c "^$(date +%F) " $ST/lead-starts.log 2>/dev/null)
  (( ${n:-0} >= MAX_DAY )) && { echo "today's $MAX_DAY lead jobs are used up"; return; }
}

last_merge() { # newest commit on origin/main (squash merges are plain commits): "HH:MM, subject (#N)"
  if [[ -z $FACTS_NO_FETCH ]]; then
    local f=$REPO/.git/FETCH_HEAD fp i
    if [[ ! -e $f ]] || (( $(now) - $(mtime $f) > 120 )); then   # quick fetch, give up after 6 s
      git -C $REPO fetch -q origin main >/dev/null 2>&1 & fp=$!
      for i in 1 2 3 4 5 6; do kill -0 $fp 2>/dev/null || break; sleep 1; done
      kill -0 $fp 2>/dev/null && kill $fp 2>/dev/null
    fi
  fi
  local l pr
  l=$(git -C $REPO log origin/main -1 --format='%cd %s' --date=format:'%H:%M' 2>/dev/null) || return
  l=$(print -r -- "$l" | sed -E 's/^([0-9:]+) Merge pull request #([0-9]+) from [^\/ ]+\/(.*)$/\1 \3 (#\2)/')
  pr=$(print -r -- "$l" | grep -oE '\(#[0-9]+\)$' | tr -d '()')
  l=$(print -r -- "$l" | sed -E 's/ \(#[0-9]+\)$//; s/^([0-9:]+) /\1\t/')
  print -r -- "${l%%$'\t'*}, ${pr:+PR $pr, }$(clip "${l#*$'\t'}" 80)"
}

job_line() { # id branch state idle -> "lead/... since HH:MM (what it is on; test run; frozen)"
  local id=$1 br=$2 state=$3 idle=$4 ls=$ST/lead-starts.log since nxt on extra="" n m lim p s c b2 tag
  since=$(awk -v i="$id" '$4==i {print $2}' $ls 2>/dev/null | tail -1)
  [[ -n $since ]] || since="?"
  nxt=$(awk -v d="$(date +%F)" -v s="$since" '$1==d && $2>s {print $2; exit}' $ls 2>/dev/null); nxt=${nxt:-99:99}
  # what it is on: its "Lead job: picking up ..." line posted after its start and before the next job's start, else its newest CLAUDE line there
  on=$(tail -400 $WR | awk -v a="$since" -v b="$nxt" '
    /^\[[0-9][0-9]:[0-9][0-9]\] '"$BN"': / { t=substr($0,2,5); if (t>=a && t<b) { if ($0 ~ /'"$BN"': Lead job: picking up /) p=$0; l=$0 } }
    END { print (p!="" ? p : l) }' | sed -E 's/^\[[0-9:]+\] [A-Za-z-]+: //; s/^Lead job: picking up //' | head -1)
  [[ -n $on ]] && extra=$(clip "$on" 100)
  n=$(print -r -- "$TR" | while read -r p s c b2; do [[ -n $c ]] && cwd_is_job "$c" "$br" && echo "$s"; done | sort -n | tail -1)
  if [[ -n $n ]]; then
    m=$(( n / 60 )); lim=$(long_run_secs "$br"); tag="a test run going for $m min"
    (( n > lim )) && tag="a test run that looks stuck, $m min"
    extra="${extra:+$extra; }$tag"
  fi
  [[ $state == frozen ]] && extra="${extra:+$extra; }no file changes for $(mins $idle) min"
  echo "$br since $since${extra:+ ($extra)}"
}

boss_facts() {
  local ls=$ST/lead-starts.log id br state idle on last lt lid lbr out lm today
  local -a jobs; local -A seen
  TR=$(test_runs)
  today=$(grep -c "^$(date +%F) " $ls 2>/dev/null); today=${today:-0}
  while read -r id br state idle; do
    [[ $br == lead/* ]] || continue
    seen[$id]=1
    jobs+=("$(job_line $id $br $state $idle)")
  done < <(claude_status)
  # a job the watchdog started under 3 min ago may not show in the T3 list yet
  last=$(tail -1 $ls 2>/dev/null); lt=${${=last}[3]}; lid=${${=last}[4]}; lbr=${${=last}[5]}
  if [[ -n $lid && -z $seen[$lid] ]] && (( $(now) - ${lt:-0} < 180 )); then jobs+=("$lbr since ${${=last}[2]} (just started)"); fi
  if (( ${#jobs} == 0 )); then
    out="no Claude lead job is running right now"
    if [[ -n $BOSS_KICKED ]]; then out="$out; I am starting one now"
    else on=$(block_reason); out="$out${on:+ ($on)}"; fi
    out="$out."
  else
    out="${#jobs} Claude lead job$( (( ${#jobs} > 1 )) && echo s) running: ${(j:; :)jobs}."
  fi
  lm=$(last_merge)
  [[ -n $lm ]] && out="$out Last merge to main: $lm"
  [[ $out == *. ]] || out="$out."
  echo "$out Lead jobs today: $today of $MAX_DAY."
}

facts=$(boss_facts | sed "s#$HOME#~#g")
nl=$'\n'

# --- understand the message --------------------------------------------------------------------------------------------------
lc() { print -r -- "$1" | tr '[:upper:]' '[:lower:]'; }
lmsgs=$(lc "$msgs")
vague=""   # a nudge with no question of its own: "answer me", "anyone?", "hello"
if (( $(print -r -- "$msgs" | wc -w) <= 7 )) && print -r -- "$lmsgs" | grep -qE 'answer|anyone|anybody|someone|respond|reply|ignor|hear me|is anybody|hello|^hey|^hi$|ping|^\?+$'; then vague=1; fi

# Earlier ${OWN} blocks (consecutive ${OWN} lines) that never got a REAL answer: a ${QN}/OPERATOR line starting "${OWN}" answers
# everything above it, except the old automatic "${OWN}, [you asked about X.] Status: ..." template, which answered nothing.
unans=$(awk 'NR==FNR { cur[$0]=1; next }
  /^\[[0-9:]+\] '"$OWN"': / { t=$0; sub(/^\[[0-9:]+\] '"$OWN"': /,"",t)
    if (!inb) { nb++; blk[nb]=substr($0,1,7); txt[nb]=t; hit[nb]=0; inb=1 } else txt[nb]=txt[nb] " " t
    if (t in cur) hit[nb]=1; next }
  { inb=0 }
  /^\[[0-9:]+\] ('"$QN"'|OPERATOR): '"$OWN"'/ { if ($0 !~ /: '"$OWN"', (you asked about[^.]*\. )?Status:/) for (i=1;i<=nb;i++) ans[i]=1 }
  END { c=0; for (i=nb;i>=1 && c<3;i--) if (!ans[i] && !hit[i]) out[++c]=blk[i] " " substr(txt[i],1,300); for (i=c;i>=1;i--) print out[i] }' \
  <(print -r -- "$msgs") <(tail -300 $WR))
ctx=$(tail -300 $WR | grep -E '^\[[0-9:]+\] '"$OWN"': ' | tail -8 | cut -c1-240)
lastreply=$(grep -E '^\[[0-9:]+\] '"$QN"': '"$OWN"'' $WR | tail -1)
lastbody=${lastreply#*${QN}: }; lasttime=${lastreply[2,6]}

# what he is really asking about (for the decision check): his message, plus the earlier question if this is only a nudge
target="$msgs"; [[ -n $vague && -n $unans ]] && target="$unans"
ltarget=$(lc "$target")
needs_decision=""   # things only the owner or the operator can do
print -r -- "$ltarget" | grep -qE 'install|curl |wget |\| *(ba)?sh|sudo|sign.?in|password|api key|purchase|payment|money|subscri|upgrade plan|billing|credit card|tweet|publish|announc|post (it|this) (on|to)|crates\.io|marketplace|reddit|hacker news|social media|linkedin|email (them|everyone)|(^|[^a-z])(buy|pay|login|release)([^a-z]|$)' && needs_decision=1
instruction=""
print -r -- "$ltarget" | grep -qE 'priority|i want|make (this|it|sure)|please |fix |add |build |implement|do this|start |work on|focus' && [[ -z $needs_decision ]] && instruction=1

# --- the answer (Gemini) ---------------------------------------------------------------------------------------------------
answer=""; kind=""; task=""
unans_for_prompt="(not needed: his new message has its own question or instruction)"
prompt_ctx=$ctx
[[ -n $vague ]] && { unans_for_prompt=${unans:-(none)}; prompt_ctx="(see the earlier messages above; do not mention anything else he said)"; }
if [[ -z $QUICK_REPLY_NO_GEMINI ]]; then
  prompt="You are ${QN} in the war room. The owner (${OWN}) is not an engineer and feels ignored: answer him DIRECTLY, in plain English.

His new message(s):
$msgs

Earlier messages of his that only got an automatic status line and never a real answer (oldest first, may be empty):
$unans_for_prompt

His recent lines, for context:
${prompt_ctx:-(none)}

Live facts (true; use them, never contradict them):
$facts

My previous reply (do not repeat it): ${lastbody:-(none)}

Rules:
- Answer his NEW message. Words like \"this\" or \"it\" refer to his recent lines below. Only if the new message is a bare nudge (\"answer me\", \"anyone?\") answer the earlier unanswered message(s) above instead, directly.
- Answer the question or instruction itself FIRST, in one to three short sentences, no jargon, no markdown, no status report (a status line is added after yours).
- Never claim something is done, fixed, merged, tested, installed or running unless the live facts say so.
- If he gave an instruction (for example make something top priority), say what will happen: the next Claude lead job gets it first; the job running now is not interrupted.
- If it needs his decision, or something only the operator (the human who runs this machine) can do - installing or running a new tool or script from the internet, sign-ins, money, public posts - start with: This needs a decision: and say plainly what is needed. Do not pretend it is handled.

Output exactly these lines and nothing else:
ANSWER: <your direct answer>
KIND: QUESTION or INSTRUCTION or DECISION
TASK: <only for INSTRUCTION: one self-contained line telling a coding agent what to do, with the details it needs>"
  if ans=$(print -r -- "$prompt" | $ASK 2>&1); then
    answer=$(print -r -- "$ans" | awk '/^KIND:/ {exit} /^TASK:/ {exit} {print}' | sed -E '1s/^ANSWER: *//; s/^'"$OWN"', *//I' | tr '\n' ' ' | sed -E 's/  +/ /g; s/ +$//')
    kind=$(print -r -- "$ans" | grep -m1 '^KIND:' | sed -E 's/^KIND: *//' | tr -dc 'A-Za-z' | tr '[:lower:]' '[:upper:]')
    task=$(print -r -- "$ans" | grep -m1 '^TASK:' | cut -c7-400 | sed -E 's/^ +//')
    [[ $answer == "ANSWER:"* ]] && answer=${answer#ANSWER: }
  else say "quick reply: Gemini failed ($(print -r -- "$ans" | head -1 | cut -c1-80)), posting an honest fallback"; fi
fi
[[ $kind == DECISION ]] && needs_decision=1
[[ $kind == INSTRUCTION && -z $needs_decision ]] && instruction=1
[[ $kind == QUESTION ]] && instruction=""
answer=$(clip "$answer" 420)

if [[ -z $answer ]]; then   # honest fallback: no invented answer
  q=$(clip "${${target//$'\n'/ / }#\[*\] }" 160)
  if [[ -n $needs_decision ]]; then answer="This needs a decision: your message ('$q') asks for something only you or the operator can do or approve (installing a tool, a sign-in, money or a public post), so nothing has been done. My answer helper is down, so the operator will reply directly."
  elif [[ -n $instruction ]]; then answer="Noted: I could not write a fuller answer just now (the answer helper is down), but your instruction ('$q') is recorded."
  else answer="I could not write an answer to '$q' just now (the answer helper is down). the operator or the lead job will answer it directly; it is not forgotten."; fi
fi
if [[ -n $needs_decision ]]; then
  instruction=""; task=""
  [[ $answer == *"needs a decision"* ]] || answer="This needs a decision: $answer"
fi
if [[ -n $instruction ]]; then
  [[ -n $task ]] || task="Owner instruction: $(print -r -- "$target" | tr '\n' ' ' | cut -c1-300) (his recent lines for what 'this' means: $(print -r -- "$ctx" | sed -E 's/^\[[0-9:]+\] ${OWN}: //' | tr '\n' ' ' | cut -c1-500))"
  answer="$answer It is queued as the top priority: the next Claude lead job picks it up first (the job running now is not interrupted)."
fi

# --- compose; never the same reply twice in a row -------------------------------------------------------------------------
factline=$(clip "$facts" 330)
reply="${OWN}, $answer Status: $factline"
reply=$(print -r -- "$reply" | sed "s#/Use[r]s/[^/ ]*#~#g" | tr '\n' ' ' | cut -c1-950)
if [[ -n $lastbody && ${${lastbody#${OWN}, }%% Status:*} == ${${reply#${OWN}, }%% Status:*} ]]; then
  reply="${OWN}, nothing new on that since my last reply at $lasttime (${${${lastbody#${OWN}, }%% Status:*}[1,120]}...). the operator has been asked to answer you directly. Status: $(clip "$facts" 250)"
  reply=$(print -r -- "$reply" | sed "s#/Use[r]s/[^/ ]*#~#g" | tr '\n' ' ' | cut -c1-950)
  say "quick reply: same answer as my last one, posting a short 'nothing new' instead"
fi

if [[ -n $QUICK_REPLY_DRY ]]; then print -r -- "$reply"; [[ -n $task && -n $instruction ]] && print -r -- "PRIORITY QUEUED: $task"; exit 0; fi
$POSTSH ${QN} "$reply"
if [[ -n $instruction ]]; then   # claude-lead.sh puts this first in the next lead job's prompt and deletes it once a job started with it
  mkdir -p $ST
  grep -qxF "PRIORITY $task" $ST/boss-priority 2>/dev/null || { print -r -- "PRIORITY $task"; print -r -- "$msgs"; } >> $ST/boss-priority
fi
if [[ -z $WARROOM_LOG ]]; then   # real war room only: the plan is not touched by tests
  [[ -n $task && -n $instruction ]] && print -r -- "Owner ask $(date +%H:%M) (via ${QN}): $task" >> $PLAN
fi
say "direct reply posted by ${QN}${kind:+ ($kind)}${instruction:+, queued in boss-priority}${needs_decision:+, flagged as needing a decision}"
