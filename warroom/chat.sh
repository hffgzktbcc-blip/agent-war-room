#!/bin/zsh
# Simple chat prompt: whatever you type is posted as the owner (BOSS by default).
source "${0:A:h}/../lib.sh"
clear
print "\e[1m=== WAR ROOM MIC ===\e[0m"
print "Type a message and press Enter. It shows in the war room as ${OWNER_LABEL}; agents must answer you first.\n"
while true; do printf "\e[31;1m${OWNER_LABEL}>\e[0m "; IFS= read -r line || break; [[ -n "$line" ]] && "$AWR_DIR/warroom/post.sh" "$OWNER_LABEL" "$line" && print "  (posted)"; done
