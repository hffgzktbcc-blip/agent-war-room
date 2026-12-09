#!/bin/zsh
# usage: warroom/post.sh <Name> "<message>"   appends one line to the war-room log
source "${0:A:h}/../lib.sh"
print -r -- "[$(date +%H:%M)] $1: $2" >> "$WARROOM_LOG"
