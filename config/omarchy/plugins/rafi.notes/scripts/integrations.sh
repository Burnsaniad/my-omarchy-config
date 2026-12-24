#!/usr/bin/env bash
# The optional extras of Notes: the command on your PATH, a skill that
# teaches coding agents to use it, and a keyboard shortcut for the board.
#
# Usage: integrations.sh install|remove [cli|skill|keybinding ...]
#        integrations.sh status [--json]
#
# With nothing named, install and remove take all three. Only what this plugin
# made is ever changed or removed; anything else in the way is left alone.

set -euo pipefail

readonly PLUGIN_ID="rafi.notes"
readonly NAME="omarchy-notes"
readonly SKILL="notes"
readonly ITEMS="cli skill keybinding"

# The plugin folder as it was named, not what it resolves to: a folder that is
# itself a link stays followed to wherever it later points.
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
readonly ROOT

readonly CONFIG_HOME=${XDG_CONFIG_HOME:-$HOME/.config}
readonly BIN_DIR=${OMARCHY_NOTES_BIN_DIR:-$HOME/.local/bin}
readonly CLI_LINK="$BIN_DIR/$NAME"
readonly HYPRCTL=${OMARCHY_NOTES_HYPRCTL:-hyprctl}

readonly BINDINGS="$CONFIG_HOME/hypr/bindings.lua"
readonly KEYS="SUPER + ALT + N"
# Hyprland's modifier bits for SUPER (64) and ALT (8).
readonly KEY_MODMASK=72
readonly KEY_NAME="N"
readonly BLOCK_BEGIN="-- >>> $SKILL (added by $NAME setup)"
readonly BLOCK_END="-- <<< $SKILL"
readonly BLOCK_BIND="o.bind(\"$KEYS\", \"Notes\", \"omarchy-shell shell toggle $PLUGIN_ID\")"

die() {
  echo "$NAME: $*" >&2
  exit 1
}

complain() {
  echo "$NAME: $*" >&2
}

# ------------------------------------------------------------------- links

# Whether $1 is a link this plugin made to its own $2: to this copy of it, or
# to the copy in a plugin folder of this id, even one since removed.
ours() {
  [[ -L $1 ]] || return 1
  [[ $1 -ef $ROOT/$2 ]] && return 0
  [[ $(readlink -- "$1") == */"$PLUGIN_ID/$2" ]]
}

# installed, stale, conflict or missing.
link_state() {
  if [[ -L $1 && $1 -ef $ROOT/$2 ]]; then
    echo installed
  elif ours "$1" "$2"; then
    echo stale
  elif [[ -e $1 || -L $1 ]]; then
    echo conflict
  else
    echo missing
  fi
}

# ---------------------------------------------------------------- command line

on_path() {
  [[ :$PATH: == *:"$BIN_DIR":* ]]
}

cli_state() {
  link_state "$CLI_LINK" "bin/$NAME"
}

cli_install() {
  case $(cli_state) in
    conflict)
      complain "$CLI_LINK exists and was not made by this plugin; it is left as it is"
      return 1
      ;;
    installed) ;;
    *)
      mkdir -p -- "$BIN_DIR" && ln -sfn -- "$ROOT/bin/$NAME" "$CLI_LINK" || return 1
      ;;
  esac
  echo "Command line: $CLI_LINK"
  on_path || complain "$BIN_DIR is not on your PATH"
}

cli_remove() {
  case $(cli_state) in
    installed | stale)
      rm -f -- "$CLI_LINK" || return 1
      echo "Removed $CLI_LINK"
      ;;
    conflict) complain "$CLI_LINK was not made by this plugin; it is left as it is" ;;
    missing) echo "Command line: nothing to remove" ;;
  esac
}

# ----------------------------------------------------------------- agent skill

claude_home() { echo "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"; }
codex_home() { echo "${CODEX_HOME:-$HOME/.codex}"; }
pi_home() { echo "$HOME/.pi/agent"; }

# Where a skill goes: the folder agents share, and that of each agent that is
# set up on this machine.
skill_folders() {
  local home
  echo "$HOME/.agents/skills"
  for home in "$(claude_home)" "$(codex_home)" "$(pi_home)"; do
    [[ -d $home ]] && echo "$home/skills"
  done
  return 0
}

# The state of the skill over all those folders. A folder holding someone
# else's skill of this name only counts once nothing is left to do elsewhere.
skill_state() {
  local folder installed=0 missing=0 stale=0 conflict=0
  while IFS= read -r folder; do
    case $(link_state "$folder/$SKILL" "skills/$SKILL") in
      installed) installed=$((installed + 1)) ;;
      missing) missing=$((missing + 1)) ;;
      stale) stale=$((stale + 1)) ;;
      conflict) conflict=$((conflict + 1)) ;;
    esac
  done < <(skill_folders)
  if ((stale)); then
    echo stale
  elif ((missing && installed)); then
    echo partial
  elif ((missing)); then
    echo missing
  elif ((conflict)); then
    echo conflict
  else
    echo installed
  fi
}

skill_install() {
  local folder link failed=0
  [[ -f $ROOT/skills/$SKILL/SKILL.md ]] || {
    complain "the skill is missing from $ROOT"
    return 1
  }
  while IFS= read -r folder; do
    link="$folder/$SKILL"
    case $(link_state "$link" "skills/$SKILL") in
      conflict)
        complain "$link was not made by this plugin; it is left as it is"
        failed=1
        continue
        ;;
      installed) ;;
      *)
        if ! { mkdir -p -- "$folder" && ln -sfn -- "$ROOT/skills/$SKILL" "$link"; }; then
          failed=1
          continue
        fi
        ;;
    esac
    echo "Agent skill: $link"
  done < <(skill_folders)
  return "$failed"
}

skill_remove() {
  local folder link removed=0
  # Every place it could have been put, whether or not that agent is still here.
  for folder in "$HOME/.agents" "$(claude_home)" "$(codex_home)" "$(pi_home)"; do
    link="$folder/skills/$SKILL"
    if ours "$link" "skills/$SKILL"; then
      rm -f -- "$link" || return 1
      echo "Removed $link"
      removed=1
    fi
  done
  ((removed)) || echo "Agent skill: nothing to remove"
}

# ------------------------------------------------------------ keyboard shortcut

has_line() {
  grep -qxF -e "$1" -- "$BINDINGS"
}

# The bindings file without its comment lines.
live_lines() {
  grep -v '^[[:space:]]*--' -- "$BINDINGS" || true
}

# A binding of the user's own that already toggles the board.
own_binding() {
  live_lines | grep -F -e "toggle $PLUGIN_ID" | head -n 1
}

# What already uses the shortcut, or nothing.
shortcut_user() {
  local from_hyprland="" line
  if command -v "$HYPRCTL" >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
    from_hyprland=$("$HYPRCTL" binds -j 2>/dev/null |
      jq -r --argjson mod "$KEY_MODMASK" --arg key "$KEY_NAME" \
        'first(.[] | select(.modmask == $mod and (.key | ascii_upcase) == $key)
          | if (.description // "") == "" then "another binding" else .description end) // empty' 2>/dev/null) || true
  fi
  if [[ -n $from_hyprland ]]; then
    echo "$from_hyprland"
    return
  fi
  # Not loaded yet, or no Hyprland to ask: the file itself.
  line=$(live_lines | grep -E 'bind[a-z_]*\([[:space:]]*"SUPER *\+ *ALT *\+ *N"' | head -n 1) || true
  [[ -z $line ]] || echo "a binding in $BINDINGS"
}

# installed, custom, conflict, broken, unavailable or missing.
keybinding_state() {
  [[ -f $BINDINGS ]] || {
    echo unavailable
    return
  }
  local begins=0 ends=0
  has_line "$BLOCK_BEGIN" && begins=1
  has_line "$BLOCK_END" && ends=1
  if ((begins && ends)); then
    echo installed
  elif ((begins || ends)); then
    echo broken
  elif [[ -n $(own_binding) ]]; then
    echo custom
  elif [[ -n $(shortcut_user) ]]; then
    echo conflict
  else
    echo missing
  fi
}

# The shortcut that is in the file now, which may have been changed by hand.
keybinding_keys() {
  local line=""
  if [[ -f $BINDINGS ]]; then line=$(own_binding) || true; fi
  if [[ $line =~ bind[a-z_]*\([[:space:]]*\"([^\"]+)\" ]]; then
    echo "${BASH_REMATCH[1]}"
  else
    echo "$KEYS"
  fi
}

reload_hyprland() {
  command -v "$HYPRCTL" >/dev/null 2>&1 && "$HYPRCTL" reload >/dev/null 2>&1
  return 0
}

keybinding_install() {
  case $(keybinding_state) in
    installed) echo "Keyboard shortcut: $(keybinding_keys)" ;;
    custom) echo "Keyboard shortcut: $(keybinding_keys), from your own bindings" ;;
    unavailable)
      complain "$BINDINGS was not found; add a binding to your Hyprland config by hand"
      return 1
      ;;
    broken)
      complain "the $SKILL block in $BINDINGS is damaged; fix or delete it by hand"
      return 1
      ;;
    conflict)
      complain "$KEYS is already used by $(shortcut_user); nothing was changed"
      return 1
      ;;
    missing)
      cp -- "$BINDINGS" "$BINDINGS.$SKILL.bak" || return 1
      # A file that does not end its last line would have ours joined to it.
      [[ -z $(tail -c 1 -- "$BINDINGS") ]] || printf '\n' >>"$BINDINGS" || return 1
      printf '\n%s\n%s\n%s\n' "$BLOCK_BEGIN" "$BLOCK_BIND" "$BLOCK_END" >>"$BINDINGS" || return 1
      reload_hyprland
      echo "Keyboard shortcut: $KEYS"
      ;;
  esac
}

keybinding_remove() {
  case $(keybinding_state) in
    installed)
      cp -- "$BINDINGS" "$BINDINGS.$SKILL.bak" || return 1
      local without
      without=$(mktemp) || return 1
      # Nothing is written back unless the new text was made in full.
      # Drops the block and the one blank line put before it.
      awk -v begin="$BLOCK_BEGIN" -v end="$BLOCK_END" '
        $0 == begin { inside = 1; blank = 0; next }
        inside { if ($0 == end) inside = 0; next }
        $0 == "" { if (blank) print ""; blank = 1; next }
        { if (blank) print ""; blank = 0; print }
        END { if (blank) print "" }
      ' "$BINDINGS" >"$without" || {
        rm -f -- "$without"
        return 1
      }
      # Written into the file rather than over it, so a link stays a link.
      cat -- "$without" >"$BINDINGS" || {
        complain "could not write $BINDINGS; a copy is in $BINDINGS.$SKILL.bak"
        return 1
      }
      rm -f -- "$without"
      reload_hyprland
      echo "Removed the shortcut from $BINDINGS"
      ;;
    broken)
      complain "the $SKILL block in $BINDINGS is damaged; delete it by hand"
      return 1
      ;;
    custom) echo "Keyboard shortcut: yours, in $BINDINGS; it is left as it is" ;;
    *) echo "Keyboard shortcut: nothing to remove" ;;
  esac
}

# ---------------------------------------------------------------------- status

skill_paths() {
  local folder
  while IFS= read -r folder; do
    echo "$folder/$SKILL"
  done < <(skill_folders)
}

status_json() {
  command -v jq >/dev/null 2>&1 || die "'jq' is not installed"
  local path=false keys used="" state
  on_path && path=true
  state=$(keybinding_state)
  keys=$(keybinding_keys)
  [[ $state != conflict ]] || used=$(shortcut_user)
  jq -cn \
    --arg cli "$(cli_state)" --arg link "$CLI_LINK" --argjson onPath "$path" \
    --arg skill "$(skill_state)" --arg paths "$(skill_paths)" \
    --arg binding "$state" --arg keys "$keys" --arg file "$BINDINGS" --arg used "$used" \
    '{
      cli: { state: $cli, link: $link, onPath: $onPath },
      skill: { state: $skill, paths: ($paths | split("\n")) },
      keybinding: { state: $binding, keys: $keys, file: $file, usedBy: $used }
    }'
}

status_text() {
  printf 'Command line       %-11s %s\n' "$(cli_state)" "$CLI_LINK"
  printf 'Agent skill        %-11s %s\n' "$(skill_state)" "$(skill_paths | paste -sd ' ')"
  printf 'Keyboard shortcut  %-11s %s\n' "$(keybinding_state)" "$(keybinding_keys)"
  on_path || echo "$BIN_DIR is not on your PATH"
}

# ------------------------------------------------------------------------ main

main() {
  local action=${1:-}
  (($#)) && shift
  case $action in
    status)
      if [[ ${1:-} == --json ]]; then status_json; else status_text; fi
      ;;
    install | remove)
      local items=("$@") item failed=0
      ((${#items[@]})) || read -ra items <<<"$ITEMS"
      for item in "${items[@]}"; do
        [[ " $ITEMS " == *" $item "* && $item != *" "* ]] || {
          complain "unknown item '$item' (${ITEMS// /, })"
          exit 2
        }
      done
      # One that cannot be done does not stop the others.
      for item in "${items[@]}"; do
        "${item}_$action" || failed=1
      done
      exit "$failed"
      ;;
    *) die "usage: integrations.sh install|remove|status" ;;
  esac
}

main "$@"
