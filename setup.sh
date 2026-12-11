#!/bin/bash
# Pick a starter team. One code path for the command line and the phone web UI.
# Usage: ./setup.sh [--list|--status|--undo]
#        ./setup.sh --preset <zero-dollar|budget|heavyweight|student-teacher> [--dry-run]
#        ./setup.sh --set-key <name>        (reads the value from stdin, never echoes it)
#        ./setup.sh --custom                (copy the active team's values into config.sh)
#        ./setup.sh --presets-json | --setup-json        (machine-readable, for webui)
# Keys are files in AWR_KEYS_DIR (default ~/.awr). Switching never touches them.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
KEYS_DIR="${AWR_KEYS_DIR:-$HOME/.awr}"
CFG="${AWR_CONFIG_FILE:-$HERE/config.sh}"
PRESET_ORDER="zero-dollar budget heavyweight student-teacher"
ALL_KEYS="gemini-key openrouter-key nvidia-key opencode-key cloudflare-key cloudflare-account-id"
OPENCODE_CMD="${OPENCODE_CMD:-opencode}"
GEMINI_CMD="${GEMINI_CMD:-gemini}"
KIMI_CMD="${KIMI_CMD:-kimi}"
COPILOT_CMD="${COPILOT_CMD:-copilot}"
MODE=menu; PRESET=""; DRY=0; JSONMODE=0; KEYNAME=""

usage() { sed -n '2,8p' "$0"; }

is_preset() { case " $PRESET_ORDER " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }
active_id() { head -n 1 "$KEYS_DIR/active-preset" 2>/dev/null | tr -d '[:space:]'; }
have_key() { [ -s "$KEYS_DIR/$1" ]; }
have_bin() { command -v "$1" >/dev/null 2>&1; }

# ---- preset metadata (presets are plain shell files) -----------------------
preset_meta() { # id field
  ( set +u; . "$HERE/presets/$1.sh"; eval "printf '%s' \"\${$2:-}\"" )
}
preset_tiers() { # tiers as written in the preset
  ( set +u; . "$HERE/presets/$1.sh"; printf '%s' "${FALLBACK_TIERS:-}" )
}

# Load order: defaults -> preset -> config.sh. Returns one requested value.
effective() { # id field
  ( set +u; AWR_DIR="$HERE"; . "$HERE/config.example.sh"
    . "$HERE/presets/$1.sh"
    [ -f "$CFG" ] && . "$CFG"
    eval "printf '%s' \"\${$2:-}\"" )
}

tier_keys() { # which key files a tier needs
  case "$1" in
    oc-free|go) echo opencode-key ;;
    nvidia) echo nvidia-key ;;
    or-free|or-paid) echo openrouter-key ;;
    cloudflare) echo "cloudflare-key cloudflare-account-id" ;;
    gemini-lite|gemini-extra) echo gemini-key ;;
  esac
}
tier_tool() {
  case "$1" in
    oc-free|go|nvidia|or-free|or-paid|cloudflare) echo "$OPENCODE_CMD" ;;
    gemini-lite|gemini-extra) echo "$GEMINI_CMD" ;;
    kimi) echo "$KIMI_CMD" ;;
    copilot) echo "$COPILOT_CMD" ;;
  esac
}
tier_label() {
  case "$1" in
    oc-free) echo "OpenCode free" ;;
    nvidia) echo "NVIDIA free" ;;
    or-free) echo "OpenRouter free" ;;
    cloudflare) echo "Cloudflare Workers AI" ;;
    gemini-lite) echo "Gemini Flash-Lite" ;;
    go) echo "OpenCode Go" ;;
    or-paid) echo "OpenRouter paid" ;;
    gemini-extra) echo "Gemini extra" ;;
    kimi) echo "Kimi CLI" ;;
    copilot) echo "GitHub Copilot" ;;
    *) echo "$1" ;;
  esac
}
tier_models() { # first/default model list from the defaults + config
  ( set +u; AWR_DIR="$HERE"; . "$HERE/config.example.sh"
    [ -f "$CFG" ] && . "$CFG"
    case "$1" in
      oc-free) printf '%s' "${FALLBACK_OC_FREE_MODELS:-}" ;;
      nvidia) printf '%s' "${FALLBACK_NVIDIA_MODELS:-}" ;;
      or-free) printf '%s' "${FALLBACK_OR_FREE_MODELS:-}" ;;
      cloudflare) printf '%s' "${FALLBACK_CF_MODELS:-}" ;;
      gemini-lite) printf '%s' "${FALLBACK_GEMINI_MODELS:-}" ;;
      go) printf '%s' "${FALLBACK_GO_MODELS:-}" ;;
      or-paid) printf '%s' "${FALLBACK_OR_PAID_MODELS:-}" ;;
      gemini-extra) printf '%s' "${FALLBACK_GEMINI_EXTRA_MODELS:-}" ;;
    esac )
}
tier_has_key() {
  local k
  for k in $(tier_keys "$1"); do have_key "$k" || return 1; done
  return 0
}
tier_available() { # ready for smoke/apply: tool + keys (or no key needed)
  local tool; tool="$(tier_tool "$1")"
  [ -n "$tool" ] && have_bin "$tool" || return 1
  tier_has_key "$1"
}
preset_has_free_path() {
  local t
  for t in $(preset_tiers "$1"); do
    if [ "$t" = copilot ] || [ "$t" = kimi ]; then have_bin "$(tier_tool "$t")" && return 0
    else tier_has_key "$t" && return 0; fi
  done
  return 1
}

# ---- plain preview ----------------------------------------------------------
key_line() {
  local k states=""
  for k in $ALL_KEYS; do
    if have_key "$k"; then states="$states $k=set"; else states="$states $k=missing"; fi
  done
  echo "${states# }"
}
overrides() { # config.sh values that beat the preset
  local v pv ev
  [ -f "$CFG" ] || return 0
  for v in PLANNER_MODEL BUILDER_MODEL BUILDER_MODEL_ID FALLBACK_ONLY FALLBACK_ON_CLAUDE_RESTING FALLBACK_TIERS; do
    pv="$(preset_meta "$1" "$v")"; [ -n "$pv" ] || continue
    grep -Eq "^[[:space:]]*${v}=" "$CFG" || continue
    ev="$(effective "$1" "$v")"
    [ "$ev" = "$pv" ] || printf '%s=%s (preset had %s)\n' "$v" "$ev" "$pv"
  done
}
show_preview() { # id
  local id="$1" t
  echo "Team: $(preset_meta "$id" PRESET_NAME) ($(preset_meta "$id" PRESET_COST))"
  echo "$(preset_meta "$id" PRESET_DESC)"
  echo "Tiers in order:"
  for t in $(preset_tiers "$id"); do
    echo "  - $(tier_label "$t")"
  done
  echo "Keys: $(key_line)"
  t="$(overrides "$id")"; [ -z "$t" ] || { echo "Your config.sh overrides:"; printf '%s\n' "$t"; }
}
show_status() {
  local id; id="$(active_id)"
  if [ -z "$id" ] || ! is_preset "$id"; then
    echo "No team selected. Run ./setup.sh to pick one."
    echo "Keys: $(key_line)"
    return 0
  fi
  echo "Active team: $(preset_meta "$id" PRESET_NAME) ($id)"
  echo "Tiers in order:"
  local t; for t in $(effective "$id" FALLBACK_TIERS); do echo "  - $(tier_label "$t")"; done
  echo "Keys: $(key_line)"
  local o; o="$(overrides "$id")"; [ -z "$o" ] || { echo "Your config.sh overrides:"; printf '%s\n' "$o"; }
}
list_presets() {
  local id; echo "Teams:"
  for id in $PRESET_ORDER; do
    printf '  %-16s %-24s %s\n' "$id" "$(preset_meta "$id" PRESET_NAME)" "$(preset_meta "$id" PRESET_COST)"
    printf '  %-16s %s\n' "" "$(preset_meta "$id" PRESET_DESC)"
  done
}

# ---- keys -------------------------------------------------------------------
write_key() { # name, value read by caller
  local name="$1" val="$2"
  case " $ALL_KEYS " in *" $name "*) ;; *) echo "unknown key: $name" >&2; return 2 ;; esac
  [ -n "$val" ] || { echo "empty value: nothing written" >&2; return 2; }
  mkdir -p "$KEYS_DIR" || return 1
  chmod 700 "$KEYS_DIR" 2>/dev/null || true
  ( umask 077; printf '%s\n' "$val" > "$KEYS_DIR/$name" ) || return 1
  chmod 600 "$KEYS_DIR/$name" 2>/dev/null || true
  return 0
}

# ---- apply / undo -----------------------------------------------------------
apply_preset() { # id
  local id="$1" cur prev
  is_preset "$id" || { echo "unknown team: $id" >&2; return 2; }
  if [ "$DRY" = 1 ]; then
    echo "Dry run: would switch the active team to $id (nothing written)."
    show_preview "$id"
    return 0
  fi
  if { [ "$id" = zero-dollar ] || [ "$id" = student-teacher ]; } && ! preset_has_free_path "$id"; then
    echo "No free key found for $id. Add at least one free key first (see ./setup.sh)." >&2
    return 2
  fi
  mkdir -p "$KEYS_DIR"; chmod 700 "$KEYS_DIR" 2>/dev/null || true
  cur="$(active_id)"
  if [ -n "$cur" ] && [ "$cur" != "$id" ]; then printf '%s\n' "$cur" > "$KEYS_DIR/previous-preset"; fi
  printf '%s\n' "$id" > "$KEYS_DIR/active-preset"
  echo "Switched to $(preset_meta "$id" PRESET_NAME). A running job stays on the old team; this applies from the next job."
  show_preview "$id"
  [ "$JSONMODE" = 1 ] || smoke_all "$id"
}
custom_preset() {
  local id val tmp v
  id="$(active_id)"; is_preset "$id" || { echo "No active team to copy." >&2; return 2; }
  [ -f "$CFG" ] || cp "$HERE/config.example.sh" "$CFG"
  tmp="$(mktemp)"
  awk '/^# >>> team preset values/{skip=1;next} /^# <<< team preset values/{skip=0;next} !skip' "$CFG" > "$tmp"
  {
    printf '# >>> team preset values (%s)\n' "$id"
    for v in PLANNER_MODEL BUILDER_MODEL BUILDER_MODEL_ID FALLBACK_ONLY FALLBACK_ON_CLAUDE_RESTING FALLBACK_TIERS; do
      val="$(preset_meta "$id" "$v")"; [ -n "$val" ] && printf '%s=%s\n' "$v" "$(printf '%q' "$val")"
    done
    printf '# <<< team preset values\n'
  } >> "$tmp"
  mv "$tmp" "$CFG"
  echo "Copied $id values into $CFG. Edit it by hand; your config.sh now wins over the preset."
}

undo_preset() {
  local cur prev
  cur="$(active_id)"; prev="$(head -n 1 "$KEYS_DIR/previous-preset" 2>/dev/null | tr -d '[:space:]')"
  if [ -z "$prev" ] || ! is_preset "$prev"; then echo "No previous team to go back to." >&2; return 2; fi
  printf '%s\n' "$prev" > "$KEYS_DIR/active-preset"
  [ -n "$cur" ] && printf '%s\n' "$cur" > "$KEYS_DIR/previous-preset"
  echo "Went back to $(preset_meta "$prev" PRESET_NAME)."
  show_preview "$prev"
}

# ---- smoke test -------------------------------------------------------------
smoke_export_keys() {
  case "$1" in
    oc-free|go) export OPENCODE_API_KEY="$(tr -d '[:space:]' < "$KEYS_DIR/opencode-key" 2>/dev/null)" ;;
    nvidia) export NVIDIA_API_KEY="$(tr -d '[:space:]' < "$KEYS_DIR/nvidia-key" 2>/dev/null)" ;;
    or-free|or-paid) export OPENROUTER_API_KEY="$(tr -d '[:space:]' < "$KEYS_DIR/openrouter-key" 2>/dev/null)" ;;
    cloudflare) export CLOUDFLARE_API_KEY="$(tr -d '[:space:]' < "$KEYS_DIR/cloudflare-key" 2>/dev/null)"
                export CLOUDFLARE_ACCOUNT_ID="$(tr -d '[:space:]' < "$KEYS_DIR/cloudflare-account-id" 2>/dev/null)" ;;
  esac
}
smoke_call() { # tier model promptfile
  case "$1" in
    oc-free|go|nvidia|or-free|or-paid|cloudflare) ( smoke_export_keys "$1"; "$OPENCODE_CMD" run --model "$2" ) <"$3" ;;
    gemini-lite|gemini-extra) "$GEMINI_CMD" -m "$2" <"$3" ;;
    kimi) "$KIMI_CMD" <"$3" ;;
    copilot) "$COPILOT_CMD" -p <"$3" ;;
    *) return 127 ;;
  esac
}
smoke_one() { # tier
  local tier="$1" label model pf out secs pid rc
  label="$(tier_label "$tier")"
  model="$(tier_models "$tier" | awk '{print $1}')"
  if ! tier_has_key "$tier" && [ "$tier" != kimi ] && [ "$tier" != copilot ]; then
    echo "$label: skipped (no key set)"
    return 0
  fi
  if [ -n "${SETUP_SMOKE_CMD:-}" ]; then
    out="$(printf 'yes' | SETUP_TIER="$tier" SETUP_MODEL="$model" sh -c "$SETUP_SMOKE_CMD" 2>/dev/null | head -n1)"
    echo "$label: ${out:-could not check}"
    return 0
  fi
  if ! tier_available "$tier" || [ -z "$model" ]; then echo "$label: could not check"; return 0; fi
  pf="$(mktemp)"; printf 'Reply with the single word yes.\n' > "$pf"
  out="$(mktemp)"
  smoke_call "$tier" "$model" "$pf" >"$out" 2>&1 &
  pid=$!; secs=0
  while kill -0 "$pid" 2>/dev/null && [ "$secs" -lt 60 ]; do sleep 1; secs=$((secs + 1)); done
  if kill -0 "$pid" 2>/dev/null; then kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; rc=124; else wait "$pid" 2>/dev/null; rc=$?; fi
  if [ "$rc" = 0 ] && grep -qi yes "$out" 2>/dev/null; then
    echo "$label: answered in ${secs}s: yes"
  else
    echo "$label: could not check"
  fi
  rm -f "$pf" "$out"
}
smoke_all() { # id
  local t; echo "Smoke test (one tiny call per ready tier):"
  for t in $(preset_tiers "$1"); do smoke_one "$t"; done
}

# ---- JSON for the web UI ----------------------------------------------------
emit_json() {
  python3 -c '
import sys, json
out = {"active": None, "presets": [], "tiers": [], "keys": {}, "overrides": [], "changed": [], "smoke": []}
for line in sys.stdin:
    p = line.rstrip("\n").split("\t")
    if not p or not p[0]:
        continue
    k = p[0]
    if k == "active": out["active"] = p[1] if len(p) > 1 and p[1] else None
    elif k == "preset": out["presets"].append({"id": p[1], "name": p[2], "cost": p[3], "description": p[4]})
    elif k == "tier": out["tiers"].append(p[1])
    elif k == "key": out["keys"][p[1]] = p[2]
    elif k == "override": out["overrides"].append(p[1])
    elif k == "changed": out["changed"].append(p[1])
    elif k == "smoke": out["smoke"].append(p[1])
    elif k == "name": out["name"] = p[1]
    elif k == "cost": out["cost"] = p[1]
    elif k == "description": out["description"] = p[1]
    elif k == "ok": out["ok"] = (p[1] == "1")
    elif k == "error": out["error"] = p[1]
print(json.dumps(out))
'
}
json_keys() {
  local k; for k in $ALL_KEYS; do
    if have_key "$k"; then printf 'key\t%s\tset\n' "$k"; else printf 'key\t%s\tmissing\n' "$k"; fi
  done
}
json_presets() {
  { printf 'active\t%s\n' "$(active_id)"
    local id; for id in $PRESET_ORDER; do
      printf 'preset\t%s\t%s\t%s\t%s\n' "$id" "$(preset_meta "$id" PRESET_NAME)" \
        "$(preset_meta "$id" PRESET_COST)" "$(preset_meta "$id" PRESET_DESC)"
    done; } | emit_json
}
json_setup() { # id (default active)
  local id="${1:-$(active_id)}"
  { printf 'active\t%s\n' "$id"
    if is_preset "$id"; then
      printf 'name\t%s\n' "$(preset_meta "$id" PRESET_NAME)"
      printf 'cost\t%s\n' "$(preset_meta "$id" PRESET_COST)"
      printf 'description\t%s\n' "$(preset_meta "$id" PRESET_DESC)"
      local t; for t in $(effective "$id" FALLBACK_TIERS); do printf 'tier\t%s\n' "$t"; done
    fi
    json_keys
    local o; while IFS= read -r o; do [ -z "$o" ] || printf 'override\t%s\n' "$o"; done < <(overrides "$id")
  } | emit_json
}
json_apply() { # id
  local id="$1"
  { printf 'active\t%s\n' "$id"
    printf 'ok\t1\n'
    printf 'name\t%s\n' "$(preset_meta "$id" PRESET_NAME)"
    printf 'cost\t%s\n' "$(preset_meta "$id" PRESET_COST)"
    printf 'description\t%s\n' "$(preset_meta "$id" PRESET_DESC)"
    local t; for t in $(preset_tiers "$id"); do printf 'tier\t%s\n' "$t"; done
    json_keys
    if [ "$DRY" = 0 ]; then printf 'changed\tactive-preset=%s\n' "$id"; else printf 'changed\twould switch active-preset to %s\n' "$id"; fi
    local o; while IFS= read -r o; do [ -z "$o" ] || printf 'override\t%s\n' "$o"; done < <(overrides "$id")
  } | emit_json
}

# ---- interactive menu -------------------------------------------------------
prompt_missing_keys() { # id
  local t k val
  for t in $(preset_tiers "$1"); do
    for k in $(tier_keys "$t"); do
      have_key "$k" && continue
      printf 'Paste %s (hidden, blank to skip): ' "$k"
      IFS= read -rs val; echo
      [ -n "$val" ] && write_key "$k" "$val"
    done
  done
}
menu() {
  local id choice n i
  list_presets
  printf '\nChoose a team 1-4 (q to quit): '
  IFS= read -r choice
  case "$choice" in q|Q|"") return 0 ;; esac
  n=0; id=""
  for i in $PRESET_ORDER; do n=$((n + 1)); [ "$n" = "$choice" ] && id="$i"; done
  [ -n "$id" ] || { echo "Not a choice."; return 2; }
  prompt_missing_keys "$id"
  echo
  show_preview "$id"
  printf '\nApply this team? [y/N] '
  IFS= read -r choice
  case "$choice" in y|Y) apply_preset "$id" ;; *) echo "Nothing changed." ;; esac
}

# ---- arguments --------------------------------------------------------------
while [ $# -gt 0 ]; do
  case "$1" in
    --list) MODE=list ;;
    --status) MODE=status ;;
    --undo) MODE=undo ;;
    --custom) MODE=custom ;;
    --preset) shift; PRESET="${1:-}"; MODE=apply ;;
    --dry-run) DRY=1 ;;
    --json) JSONMODE=1 ;;
    --presets-json) MODE=json_presets ;;
    --setup-json) MODE=json_setup ;;
    --set-key) shift; KEYNAME="${1:-}"; MODE=setkey ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

case "$MODE" in
  list) list_presets ;;
  status) show_status ;;
  undo) undo_preset ;;
  custom) custom_preset ;;
  apply)
    if [ -z "$PRESET" ]; then echo "--preset needs a team id" >&2; exit 2; fi
    if [ "$JSONMODE" = 1 ]; then
      if ! is_preset "$PRESET"; then
        printf 'ok\t0\nerror\t%s\n' "unknown team" | emit_json; exit 2
      fi
      if [ "$DRY" = 0 ] && ! apply_preset "$PRESET" >/dev/null; then
        printf 'ok\t0\nerror\t%s\n' "no free key set" | emit_json; exit 2
      fi
      json_apply "$PRESET"
    else
      apply_preset "$PRESET"
    fi ;;
  setkey)
    val="$(cat)"
    if write_key "$KEYNAME" "$(printf '%s' "$val" | tr -d '\r\n')"; then
      if [ "$JSONMODE" = 1 ]; then printf 'ok\t1\nkey\t%s\tset\n' "$KEYNAME" | emit_json; else echo "$KEYNAME: set"; fi
    else
      if [ "$JSONMODE" = 1 ]; then printf 'ok\t0\nerror\t%s\n' "unknown or empty key" | emit_json; else exit 2; fi
    fi ;;
  json_presets) json_presets ;;
  json_setup) json_setup ;;
  menu) menu ;;
esac
