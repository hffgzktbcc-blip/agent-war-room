#!/bin/zsh
# Run the learner if the disk has room. Good to call from cron/launchd every few hours.
set -euo pipefail
AVAIL_KB=$(df -k / | awk 'NR==2 {print $4}')
if (( AVAIL_KB < 8388608 )); then echo "Low disk (<8 GB free), skipping learner run" >&2; exit 1; fi
python3 "${0:A:h}/observe.py" --post
