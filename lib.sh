# Shared loader. Source it:  source "$(dirname "$0")/lib.sh"  (scripts do this for you).
# Works in zsh and bash. Loads config.sh if present, else config.example.sh.
_awr_self="${BASH_SOURCE[0]:-${(%):-%x}}"
AWR_DIR="$(cd "$(dirname "$_awr_self")" && pwd)"
# defaults first (so an older config.sh that lacks newer settings still works), then your config.sh
. "$AWR_DIR/config.example.sh"
[ -f "$AWR_DIR/config.sh" ] && . "$AWR_DIR/config.sh"
AWR_HOME="${AWR_HOME:-$AWR_DIR}"
export AWR_HOME
mkdir -p "$AWR_HOME/logs" "$AWR_HOME/inbox" "$AWR_HOME/prompts" "$(dirname "$WARROOM_LOG")"
