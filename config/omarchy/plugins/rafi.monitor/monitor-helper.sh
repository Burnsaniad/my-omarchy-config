#!/bin/bash

set -euo pipefail

MONITOR_LUA="${OMARCHY_MONITORS_LUA:-$HOME/.config/hypr/monitors.lua}"

print_state() {
  local monitors_json
  monitors_json=$(hyprctl monitors all -j)

  omarchy-monitor-state | sed -n '1,7p'

  local tmpdir
  tmpdir=$(mktemp -d)
  trap 'rm -rf "$tmpdir"' RETURN

  local -a names=()
  mapfile -t names < <(printf '%s\n' "$monitors_json" | jq -r '.[] | select(.disabled != true) | .name')

  local name
  for name in "${names[@]}"; do
    [[ $name =~ ^[A-Za-z0-9._-]+$ ]] || continue
    (
      local val=""
      val=$(omarchy-brightness-display --monitor "$name" 2>/dev/null | head -n 1 | tr -d '[:space:]') || true
      if [[ $val =~ ^[0-9]+$ ]]; then
        printf '%s\n' "$val" >"$tmpdir/$name"
      fi
    ) &
  done
  wait

  local bmap="{"
  local first=1
  for name in "${names[@]}"; do
    if [[ -r $tmpdir/$name ]]; then
      local bval
      bval=$(<"$tmpdir/$name")
      if (( ! first )); then bmap+=","; fi
      bmap+="\"$name\":$bval"
      first=0
    fi
  done
  bmap+="}"

  printf '%s\n' "$monitors_json" | jq -c --argjson bmap "$bmap" \
    '[.[] | {
      name,
      enabled: (.disabled != true),
      focused: (.focused == true),
      width,
      height,
      x,
      y,
      scale,
      transform,
      refreshRate,
      mirrorOf,
      availableModes: (.availableModes // []),
      brightness: ($bmap[.name] // null)
    }]'
}

clean_scale() {
  awk -v scale="$1" -v width="$2" -v height="$3" '
    function gcd(a, b, t) { while (b) { t = a % b; a = b; b = t } return a }
    BEGIN {
      g = gcd(width * 120, height * 120)
      k = int(scale * 120 + 0.5)
      if (k > g) k = g
      while (g % k != 0) k++
      printf "%g\n", k / 120
    }'
}

persist_positions() {
  local monitor_lua="$1"
  shift
  # Remaining args: "name|pos|scale|transform" in left-to-right order
  [[ -f $monitor_lua ]] || return 0

  local target tmp entries_tsv=""
  local entry name pos scale transform
  for entry in "$@"; do
    IFS='|' read -r name pos scale transform <<<"$entry"
    entries_tsv+="${name}"$'\t'"${pos}"$'\t'"${scale}"$'\t'"${transform}"$'\n'
  done

  target="$(readlink -f "$monitor_lua")"
  tmp="$(mktemp "$target.XXXXXX")" || return 0

  if ! awk -v entries="$entries_tsv" '
    BEGIN {
      n = split(entries, rows, "\n")
      for (i = 1; i <= n; i++) {
        if (rows[i] == "") continue
        split(rows[i], f, "\t")
        order[++count] = f[1]
        pos_map[f[1]] = f[2]
        scale_map[f[1]] = f[3]
        transform_map[f[1]] = f[4]
      }
    }
    function rule(name) { return "hl.monitor({ output = \"" name "\"," }
    function whole_line() { return $0 ~ /\}\)[[:space:]]*(--.*)?$/ }
    function extract_output(    code, value) {
      code = $0
      sub(/--.*/, "", code)
      if (!match(code, /output[[:space:]]*=[[:space:]]*"[^"]*"/)) return ""
      value = substr(code, RSTART, RLENGTH)
      sub(/^[^"]*"/, "", value)
      sub(/"$/, "", value)
      return value
    }
    function replace_position(line, new_pos,    tail, head, rest) {
      if (new_pos == "") return line
      if (match(line, /[{, ]position = ("[^"]*"|[A-Za-z0-9_.]+) *[,}]/)) {
        tail = substr(line, RSTART, RLENGTH)
        sub(/^[{, ]position = ("[^"]*"|[A-Za-z0-9_.]+)/, "", tail)
        return substr(line, 1, RSTART) "position = \"" new_pos "\"" tail substr(line, RSTART + RLENGTH)
      }
      if (match(line, /[[:space:]]*\}\)[[:space:]]*(--.*)?$/)) {
        head = substr(line, 1, RSTART - 1)
        rest = substr(line, RSTART)
        return head ", position = \"" new_pos "\"" rest
      }
      return line
    }
    function replace_scale(line, new_scale,    tail, head, rest) {
      if (new_scale == "") return line
      if (match(line, /[{, ]scale = ("[^"]*"|[A-Za-z0-9_.]+) *[,}]/)) {
        tail = substr(line, RSTART, RLENGTH)
        sub(/^[{, ]scale = ("[^"]*"|[A-Za-z0-9_.]+)/, "", tail)
        return substr(line, 1, RSTART) "scale = " new_scale tail substr(line, RSTART + RLENGTH)
      }
      if (match(line, /[[:space:]]*\}\)[[:space:]]*(--.*)?$/)) {
        head = substr(line, 1, RSTART - 1)
        rest = substr(line, RSTART)
        return head ", scale = " new_scale rest
      }
      return line
    }
    {
      out = extract_output()
      if (out != "" && (out in pos_map)) {
        if (seen[out] || index($0, rule(out)) != 1 || !whole_line()) {
          skip = 1
          exit
        }
        $0 = replace_position($0, pos_map[out])
        $0 = replace_scale($0, scale_map[out])
        seen[out] = 1
      } else if (!catch_all && index($0, rule("")) == 1) {
        catch_all = NR
        catch_all_whole = whole_line()
      }
      lines[NR] = $0
    }
    END {
      if (skip) exit 1
      inserted_missing = 0
      for (i = 1; i <= NR; i++) {
        print lines[i]
        if (i == catch_all && catch_all_whole) {
          for (j = 1; j <= count; j++) {
            m = order[j]
            if (!seen[m]) {
              p = (pos_map[m] != "" ? pos_map[m] : "auto")
              extra = (transform_map[m] != "" && transform_map[m] != "0") ? ", transform = " transform_map[m] : ""
              print "hl.monitor({ output = \"" m "\", mode = \"preferred\", position = \"" p "\", scale = " scale_map[m] extra " })"
              seen[m] = 1
            }
          }
          inserted_missing = 1
        }
      }
      if (!inserted_missing) {
        for (j = 1; j <= count; j++) {
          m = order[j]
          if (!seen[m]) {
            p = (pos_map[m] != "" ? pos_map[m] : "auto")
            extra = (transform_map[m] != "" && transform_map[m] != "0") ? ", transform = " transform_map[m] : ""
            print "hl.monitor({ output = \"" m "\", mode = \"preferred\", position = \"" p "\", scale = " scale_map[m] extra " })"
          }
        }
      }
    }
  ' "$target" >"$tmp"; then
    rm -f "$tmp"
    return 0
  fi

  chmod --reference="$target" "$tmp"
  mv "$tmp" "$target"
}

update_gdk_scale() {
  local monitor_lua="$1"
  local gdk_scale="$2"
  [[ -f $monitor_lua ]] || return 0
  local target
  target="$(readlink -f "$monitor_lua")"
  sed -i -E \
    -e "s|^local omarchy_gdk_scale = .*|local omarchy_gdk_scale = ${gdk_scale}|" \
    -e 's|^hl\.env\("GDK_SCALE", "[^"]*"\)|hl.env("GDK_SCALE", "'"$gdk_scale"'")|' \
    "$target"
}

arrange_monitors() {
  if (( $# < 2 )); then
    echo "Usage: monitor-helper.sh arrange <monitor1> <monitor2> [...]" >&2
    exit 1
  fi

  local name
  for name in "$@"; do
    if [[ ! $name =~ ^[A-Za-z0-9._-]+$ ]]; then
      echo "Refusing unsafe monitor name: $name" >&2
      exit 1
    fi
  done

  local monitors_json
  monitors_json=$(hyprctl monitors -j)

  local x=0
  local eval_expr=""
  local -a persist_entries=()

  for name in "$@"; do
    local info
    info=$(printf '%s\n' "$monitors_json" | jq -e -c --arg name "$name" \
      '.[] | select(.name == $name and .disabled != true and (.mirrorOf == null or .mirrorOf == "none"))') || continue

    local width height refresh scale transform phys_w logical_w pos extra
    width=$(printf '%s\n' "$info" | jq -r '.width')
    height=$(printf '%s\n' "$info" | jq -r '.height')
    refresh=$(printf '%s\n' "$info" | jq -r '.refreshRate')
    scale=$(printf '%s\n' "$info" | jq -r '.scale')
    transform=$(printf '%s\n' "$info" | jq -r '.transform // 0')

    if (( transform % 2 == 1 )); then
      phys_w="$height"
    else
      phys_w="$width"
    fi

    logical_w=$(awk -v w="$phys_w" -v s="$scale" 'BEGIN { if (s <= 0) s = 1; printf "%d", (w / s) + 0.5 }')
    pos="${x}x0"
    x=$((x + logical_w))

    extra=""
    if (( transform != 0 )); then
      extra=", transform = $transform"
    fi

    if [[ -n $eval_expr ]]; then
      eval_expr+="; "
    fi
    eval_expr+="hl.monitor({ output = \"$name\", mode = \"${width}x${height}@${refresh}\", position = \"$pos\", scale = $scale$extra })"
    persist_entries+=("$name|$pos|$scale|$transform")
  done

  if (( ${#persist_entries[@]} < 2 )); then
    exit 0
  fi

  hyprctl eval "$eval_expr" >/dev/null
  persist_positions "$MONITOR_LUA" "${persist_entries[@]}"
}

set_monitor_scale() {
  local target_monitor="${1:-}"
  local requested_scale="${2:-}"

  if [[ ! $target_monitor =~ ^[A-Za-z0-9._-]+$ ]]; then
    echo "Refusing unsafe monitor name: $target_monitor" >&2
    exit 1
  fi
  if [[ ! $requested_scale =~ ^[0-9]+([.][0-9]+)?$ ]] ||
    ! awk -v s="$requested_scale" 'BEGIN { exit !(s >= 1 && s <= 4) }'; then
    echo "Invalid scale: $requested_scale" >&2
    exit 1
  fi

  local monitors_json
  monitors_json=$(hyprctl monitors -j)

  local info
  info=$(printf '%s\n' "$monitors_json" | jq -e -c --arg name "$target_monitor" \
    '.[] | select(.name == $name and .disabled != true)') || exit 1

  local width height refresh transform new_scale new_gdk_scale
  width=$(printf '%s\n' "$info" | jq -r '.width')
  height=$(printf '%s\n' "$info" | jq -r '.height')
  refresh=$(printf '%s\n' "$info" | jq -r '.refreshRate')
  transform=$(printf '%s\n' "$info" | jq -r '.transform // 0')
  new_scale=$(clean_scale "$requested_scale" "$width" "$height")

  new_gdk_scale=$(printf '%s\n' "$monitors_json" | jq -r --arg name "$target_monitor" --argjson scale "$new_scale" '
    [.[] | select(.disabled != true) | if .name == $name then $scale else .scale end]
    | min | . + 0.5 | floor | if . < 1 then 1 else . end')

  local -a ordered=()
  mapfile -t ordered < <(printf '%s\n' "$monitors_json" | jq -r '
    [.[] | select(.disabled != true and (.mirrorOf == null or .mirrorOf == "none"))]
    | sort_by(.x, .y, .name) | .[].name')

  if (( ${#ordered[@]} >= 2 )); then
    local x=0 eval_expr=""
    local -a persist_entries=()
    local m
    for m in "${ordered[@]}"; do
      local m_info m_w m_h m_ref m_scale m_tr phys_w logical_w pos extra
      m_info=$(printf '%s\n' "$monitors_json" | jq -e -c --arg name "$m" '.[] | select(.name == $name)')
      m_w=$(printf '%s\n' "$m_info" | jq -r '.width')
      m_h=$(printf '%s\n' "$m_info" | jq -r '.height')
      m_ref=$(printf '%s\n' "$m_info" | jq -r '.refreshRate')
      m_tr=$(printf '%s\n' "$m_info" | jq -r '.transform // 0')
      if [[ $m == "$target_monitor" ]]; then
        m_scale="$new_scale"
      else
        m_scale=$(printf '%s\n' "$m_info" | jq -r '.scale')
      fi

      if (( m_tr % 2 == 1 )); then
        phys_w="$m_h"
      else
        phys_w="$m_w"
      fi

      logical_w=$(awk -v w="$phys_w" -v s="$m_scale" 'BEGIN { if (s <= 0) s = 1; printf "%d", (w / s) + 0.5 }')
      pos="${x}x0"
      x=$((x + logical_w))

      extra=""
      if (( m_tr != 0 )); then
        extra=", transform = $m_tr"
      fi

      if [[ -n $eval_expr ]]; then
        eval_expr+="; "
      fi
      eval_expr+="hl.monitor({ output = \"$m\", mode = \"${m_w}x${m_h}@${m_ref}\", position = \"$pos\", scale = $m_scale$extra })"
      persist_entries+=("$m|$pos|$m_scale|$m_tr")
    done

    hyprctl eval "$eval_expr" >/dev/null
    persist_positions "$MONITOR_LUA" "${persist_entries[@]}"
    update_gdk_scale "$MONITOR_LUA" "$new_gdk_scale"
  else
    local extra=""
    if (( transform != 0 )); then
      extra=", transform = $transform"
    fi
    hyprctl eval "hl.monitor({ output = \"$target_monitor\", mode = \"${width}x${height}@${refresh}\", position = \"auto\", scale = $new_scale$extra })" >/dev/null
    persist_positions "$MONITOR_LUA" "$target_monitor||$new_scale|$transform"
    update_gdk_scale "$MONITOR_LUA" "$new_gdk_scale"
  fi
}

apply_all_configs() {
  local payload="${1:-}"
  [[ -n $payload ]] || exit 1

  local eval_expr
  eval_expr=$(python3 - "$payload" "$MONITOR_LUA" <<'PYEOF'
import json, math, os, re, sys, tempfile

payload = json.loads(sys.argv[1])
lua_path = sys.argv[2]

eval_parts = []
entries = []
scales = []

for m in payload:
    name = str(m.get("name", ""))
    if not re.match(r"^[A-Za-z0-9._-]+$", name):
        continue
    enabled = bool(m.get("enabled", True))
    w = int(m.get("width", 1920))
    h = int(m.get("height", 1080))
    ref = float(m.get("refreshRate", 60.0))
    x = int(round(float(m.get("x", 0))))
    y = int(round(float(m.get("y", 0))))
    scale = float(m.get("scale", 1.0))
    transform = int(m.get("transform", 0))

    mode_str = f"{w}x{h}@{ref:.2f}"
    pos_str = f"{x}x{y}"
    scale_str = f"{scale:g}"

    if not enabled:
        eval_parts.append(f'hl.monitor({{ output = "{name}", disabled = true }})')
    else:
        scales.append(scale)
        extra = f", transform = {transform}" if transform != 0 else ""
        eval_parts.append(
            f'hl.monitor({{ output = "{name}", mode = "{mode_str}", position = "{pos_str}", scale = {scale_str}{extra} }})'
        )
    entries.append((name, enabled, mode_str, pos_str, scale_str, transform))

if os.path.isfile(lua_path):
    target = os.path.realpath(lua_path)
    with open(target, "r", encoding="utf-8") as f:
        lines = f.read().splitlines()

    new_gdk = max(1, math.floor(min(scales) + 0.5)) if scales else 1
    by_name = {e[0]: e for e in entries}
    seen = set()
    out_lines = []
    catch_all_idx = -1

    for line in lines:
        stripped = line.strip()
        if line.startswith("local omarchy_gdk_scale = "):
            line = f"local omarchy_gdk_scale = {new_gdk}"
        elif line.startswith('hl.env("GDK_SCALE"'):
            line = f'hl.env("GDK_SCALE", "{new_gdk}")'
        else:
            m_out = re.search(r'output\s*=\s*"([^"]*)"', line.split("--")[0])
            if m_out and stripped.startswith("hl.monitor("):
                out_name = m_out.group(1)
                if out_name == "":
                    catch_all_idx = len(out_lines)
                elif out_name in by_name:
                    _, en, mode_s, pos_s, sc_s, tr = by_name[out_name]
                    seen.add(out_name)
                    if not en:
                        line = f'hl.monitor({{ output = "{out_name}", disabled = true }})'
                    else:
                        extra = f", transform = {tr}" if tr != 0 else ""
                        line = f'hl.monitor({{ output = "{out_name}", mode = "{mode_s}", position = "{pos_s}", scale = {sc_s}{extra} }})'
        out_lines.append(line)

    missing_lines = []
    for name, en, mode_s, pos_s, sc_s, tr in entries:
        if name not in seen:
            if not en:
                missing_lines.append(f'hl.monitor({{ output = "{name}", disabled = true }})')
            else:
                extra = f", transform = {tr}" if tr != 0 else ""
                missing_lines.append(f'hl.monitor({{ output = "{name}", mode = "{mode_s}", position = "{pos_s}", scale = {sc_s}{extra} }})')

    if missing_lines:
        insert_at = catch_all_idx + 1 if catch_all_idx >= 0 else len(out_lines)
        out_lines = out_lines[:insert_at] + missing_lines + out_lines[insert_at:]

    fd, tmp_path = tempfile.mkstemp(dir=os.path.dirname(target), prefix=".monitors.")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write("\n".join(out_lines) + "\n")
    os.chmod(tmp_path, os.stat(target).st_mode & 0o777)
    os.replace(tmp_path, target)

print("; ".join(eval_parts))
PYEOF
  )

  if [[ -n $eval_expr ]]; then
    hyprctl eval "$eval_expr" >/dev/null
  fi
}

case "${1:-}" in
  state)
    print_state
    ;;
  arrange)
    shift
    arrange_monitors "$@"
    ;;
  set-scale)
    shift
    set_monitor_scale "$@"
    ;;
  apply-all)
    shift
    apply_all_configs "$@"
    ;;
  *)
    echo "Usage: $(basename "$0") {state|arrange <m1> <m2> [...]|set-scale <monitor> <scale>|apply-all <json>}" >&2
    exit 1
    ;;
esac
