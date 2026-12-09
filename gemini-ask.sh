#!/bin/zsh
# Cheap Gemini API call, the default ASK_CMD for quick-reply.sh. Never prints the key.
# usage: echo "prompt" | ./gemini-ask.sh      -> prints the answer; exit 1 and a reason on stderr if it fails.
# Key: the file GEMINI_KEY_FILE (default ~/.awr/gemini-key, one line) or the env var GEMINI_API_KEY. You create it; it is never in the repo.
# Model: GEMINI_MODEL (config.sh). Any other provider works too: set ASK_CMD to a script that reads stdin and prints an answer.
source "${0:A:h}/lib.sh"
K=${GEMINI_API_KEY:-}
[[ -n $K ]] || { [[ -s $GEMINI_KEY_FILE ]] && K=$(tr -d '[:space:]' < $GEMINI_KEY_FILE); }
[[ -n $K ]] || { echo "no key (create $GEMINI_KEY_FILE or set GEMINI_API_KEY)" >&2; exit 1; }
in_prompt=$(cat)
body=$(GP="$in_prompt" python3 -c 'import json,os; print(json.dumps({"contents":[{"parts":[{"text":os.environ["GP"]}]}],"generationConfig":{"maxOutputTokens":2000,"temperature":0.3}}))') || exit 1
# the key goes in a header read from a pipe, so it never appears in the process list
out=$(curl -s --max-time 60 -w '\n%{http_code}' -K <(printf 'header = "x-goog-api-key: %s"\n' "$K") -H 'Content-Type: application/json' -d "$body" "https://generativelanguage.googleapis.com/v1beta/models/${GEMINI_MODEL}:generateContent") || { echo "curl failed" >&2; exit 1; }
code=${out##*$'\n'}; json=${out%$'\n'*}
[[ $code == 200 ]] || { echo "gemini http $code $(print -r -- $json | jq -r '.error.message // empty' 2>/dev/null | cut -c1-160)" >&2; exit 1; }
txt=$(print -r -- $json | jq -r '[.candidates[0].content.parts[]?.text // empty] | join("")' 2>/dev/null)
[[ -n $txt ]] || { echo "gemini empty answer" >&2; exit 1; }
print -r -- "$txt"
