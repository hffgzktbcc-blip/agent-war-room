# Shared loader. Source it:  source "$(dirname "$0")/lib.sh"  (scripts do this for you).
# Load order: defaults -> active team preset -> config.sh -> original environment.
_awr_self="${BASH_SOURCE[0]:-${(%):-%x}}"
AWR_DIR="$(cd "$(dirname "$_awr_self")" && pwd)"
_awr_dir="$AWR_DIR"
_awr_env_overrides="$(export -p)"
_awr_keys_dir="${AWR_KEYS_DIR:-$HOME/.awr}"
. "$AWR_DIR/config.example.sh"
if [ -f "$_awr_keys_dir/active-preset" ]; then
  _awr_active="$(head -n 1 "$_awr_keys_dir/active-preset" 2>/dev/null)"
  case "$_awr_active" in
    zero-dollar|budget|heavyweight|student-teacher)
      [ -f "$AWR_DIR/presets/$_awr_active.sh" ] && . "$AWR_DIR/presets/$_awr_active.sh"
      ;;
  esac
fi
_awr_config="${AWR_CONFIG_FILE:-$AWR_DIR/config.sh}"
[ -f "$_awr_config" ] && . "$_awr_config"
# Values exported by the caller win over every file, just as config.sh wins over a preset.
eval "$_awr_env_overrides"
AWR_DIR="$_awr_dir"
AWR_HOME="${AWR_HOME:-$AWR_DIR}"
AWR_KEYS_DIR="${AWR_KEYS_DIR:-$HOME/.awr}"
export AWR_HOME AWR_KEYS_DIR
mkdir -p "$AWR_HOME/logs" "$AWR_HOME/inbox" "$AWR_HOME/prompts" "$(dirname "$WARROOM_LOG")"
unset _awr_self _awr_dir _awr_env_overrides _awr_keys_dir _awr_active _awr_config
