#!/bin/zsh
# Exercise post.sh against a private log, without the user's config or preset.
set -eu
root=${0:A:h:h}
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export AWR_HOME="$tmp" AWR_KEYS_DIR="$tmp" AWR_CONFIG_FILE="$tmp/config.sh"
export WARROOM_LOG="$tmp/posts.log"
post="$root/warroom/post.sh"

reject() {
  if zsh "$post" "$@" 2>"$tmp/error"; then
    print -u2 'Expected invalid input to fail'
    exit 1
  fi
  [[ $(<"$tmp/error") == 'usage: warroom/post.sh <Name> "<message>"' ]]
  [[ ! -s "$WARROOM_LOG" ]]
}

reject
reject Bob
reject '' hello
reject '  ' hello
reject Bob ''
reject Bob $' \t\r\n'

zsh "$post" Bob hello
zsh "$post" 'Quick reply' $'one\ntwo\r\nthree\rfour'
zsh "$post" $'Agent\n2' 'use \n literally'
[[ $(wc -l < "$WARROOM_LOG") -eq 3 ]]
diff -u - <(sed -E 's/^\[[0-9]{2}:[0-9]{2}\] //' "$WARROOM_LOG") <<'EXPECTED'
Bob: hello
Quick reply: one two three four
Agent 2: use \n literally
EXPECTED
print 'post.sh tests passed'
