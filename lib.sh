# Shared loader. Source it:  source "$(dirname "$0")/lib.sh"  (scripts do this for you).
# Works in zsh and bash. Loads config.sh if present, else config.example.sh.
_awr_self="${BASH_SOURCE[0]:-${(%):-%x}}"
AWR_DIR="$(cd "$(dirname "$_awr_self")" && pwd)"
if [ -f "$AWR_DIR/config.sh" ]; then . "$AWR_DIR/config.sh"; else . "$AWR_DIR/config.example.sh"; fi
AWR_HOME="${AWR_HOME:-$AWR_DIR}"
export AWR_HOME
mkdir -p "$AWR_HOME/logs" "$AWR_HOME/inbox" "$AWR_HOME/prompts" "$(dirname "$WARROOM_LOG")"
