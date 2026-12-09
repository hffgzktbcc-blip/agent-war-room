#!/bin/zsh
# Read-only live view of the war room, colour-coded by speaker.
source "${0:A:h}/../lib.sh"
touch "$WARROOM_LOG"
clear
print "\e[1m=== WAR ROOM (live) ===\e[0m"
print "${ORCH_NAME} blue, ${BUILDER_NAME} magenta, ${LEAD_NAME} green, TEST yellow, you (${OWNER_LABEL}) red.  Ctrl-C closes.\n"
tail -n 200 -f "$WARROOM_LOG" | sed -u \
  -e $'s/^\\(\\[[0-9:]*\\] '"$ORCH_NAME"$':\\)/\e[34;1m\\1\e[0m/' \
  -e $'s/^\\(\\[[0-9:]*\\] '"$BUILDER_NAME"$':\\)/\e[35;1m\\1\e[0m/' \
  -e $'s/^\\(\\[[0-9:]*\\] '"$LEAD_NAME"$':\\)/\e[32;1m\\1\e[0m/' \
  -e $'s/^\\(\\[[0-9:]*\\] TEST:\\)/\e[33;1m\\1\e[0m/' \
  -e $'s/^\\(\\[[0-9:]*\\] '"$OWNER_LABEL"$':\\)/\e[31;1m\\1\e[0m/'
