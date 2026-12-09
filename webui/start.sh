#!/bin/zsh
# Start the war-room web page in the background if it isn't already running. Safe to call every minute.
D=${0:A:h}
[[ -f $D/../config.sh ]] && { set -a; source $D/../config.sh; set +a; }   # LEAD_MAX_DAY etc. reach server.py
pid=$(cat $D/server.pid 2>/dev/null)
if [[ -n $pid ]] && kill -0 $pid 2>/dev/null && ps -p $pid -o command= | grep -q 'webui/server\.py'; then exit 0; fi
nohup /usr/bin/python3 $D/server.py >/dev/null 2>&1 &
disown 2>/dev/null
exit 0
