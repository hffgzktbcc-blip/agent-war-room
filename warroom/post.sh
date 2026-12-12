#!/bin/zsh
# usage: warroom/post.sh <Name> "<message>"   appends one line to the war-room log
if (( $# < 2 )) || [[ -z ${1//[[:space:]]/} || -z ${2//[[:space:]]/} ]]; then
  print -u2 -- 'usage: warroom/post.sh <Name> "<message>"'
  exit 1
fi

source "${0:A:h}/../lib.sh"
line="$1: $2"
line=${line//$'\r\n'/ }
line=${line//[$'\r\n']/ }
print -r -- "[$(date +%H:%M)] $line" >> "$WARROOM_LOG"
