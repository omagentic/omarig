# shellcheck shell=bash
# omarig open in cmux.

# Opens seats in cmux: one workspace per rig, one surface per seat, reused when
# still there. Uses only the cmux commands OpenRig's own cmux adapter uses
# (tested against cmux 0.63/0.64).
# Globals:
#   SSH_ALIAS, SSH_CONF (read)
# Arguments:
#   $1: the rig
#   $2: 1 to attach read-only, empty otherwise
#   $@: the seats (after shift 2)
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
open::cmux_open() {
  local rig=$1 ro=$2 ws out seat key surf first="" attach title
  shift 2
  title=$(space_name "${rig}")
  open::cmux_workspace "${rig}" "${title}"
  for seat in "$@"; do
    key="${seat}${ro:+:ro}"
    surf=$(open::cmux_state get "surface:${key}")
    if [[ -n "${surf}" ]] \
      && cmux focus-panel --panel "${surf}" --workspace "${ws}" >/dev/null \
        2>&1; then
      info "already open: ${key}"
      continue
    fi
    if [[ -n "${first}" ]]; then
      surf=${first} first=""
    else
      out=$(cmux new-surface --type terminal --workspace "${ws}" --json) \
        || die "cmux: creating a surface failed"
      surf=$(open::cmux_ref surface "${out}")
      [[ -n "${surf}" ]] || die "cmux did not return a surface: ${out}"
    fi
    # long-line: one quoted value
    attach="ssh -F '${SSH_CONF}' -t ${SSH_ALIAS} rig terminal attach ${seat}${ro:+ --read-only}"
    cmux send --surface "${surf}" --workspace "${ws}" "${attach}
" >/dev/null || die "cmux: sending the attach command failed"
    cmux focus-panel --panel "${surf}" --workspace "${ws}" >/dev/null 2>&1 \
      || true
    open::cmux_state set "surface:${key}" "${surf}"
    info "opened ${seat}${ro:+ (read-only)} in cmux (workspace ${title})"
  done
}

# Sets open::cmux_open's ws to the rig's workspace: the remembered one if cmux
# still has it, else a new one, whose empty surface it puts in first.
# Globals:
#   first, ws (changed; open::cmux_open's locals)
# Arguments:
#   $1: the rig
#   $2: the workspace's title
# Outputs:
#   The error it stops with to stderr.
open::cmux_workspace() {
  local rig=$1 title=$2 out
  ws=$(open::cmux_state get "workspace:${rig}")
  if [[ -n "${ws}" ]] && ! cmux list-workspaces --json 2>/dev/null \
    | grep -qF "\"${ws}\""; then
    ws=""
  fi
  if [[ -z "${ws}" ]]; then
    out=$(cmux rpc workspace.create "{\"title\":$(open::json_str \
      "${title}")}") || die "cmux: creating a workspace failed"
    ws=$(open::cmux_ref workspace "${out}")
    [[ -n "${ws}" ]] || die "cmux did not return a workspace: ${out}"
    open::cmux_state set "workspace:${rig}" "${ws}"
    # A new workspace comes with one empty surface: use it for the first seat.
    first=$(open::cmux_ref surface "$(cmux list-panels --workspace "${ws}" \
      --json 2>/dev/null || true)")
  fi
}

# Reads or writes one cmux handle in this VM's cmux state file.
# Arguments:
#   $@: all arguments, passed on to open::cmux_state
open::cmux_state() { open::kv_state "$(open::cmux_state_file)" "$@"; }

# open::cmux_ref <workspace|surface> <reply>: the handle in a cmux reply, read
# like OpenRig does
# Arguments:
#   $1: workspace|surface
#   $2: reply
open::cmux_ref() {
  # long-line: one quoted python3 program
  python3 -c '
import json, re, sys
kind, raw = sys.argv[1], sys.argv[2]
keys = {"workspace": ["workspace_ref", "workspace_id", "ref", "id"],
        "surface": ["created_surface_ref", "created_surface_id", "surface_ref", "surface_id", "ref", "id"]}[kind]
try:
    data = json.loads(raw)
except ValueError:
    data = raw
if isinstance(data, dict):
    rows = data.get("surfaces") or data.get("panels") or data.get("pane_surfaces")
    if isinstance(rows, list) and rows:
        data = rows[0]
    for k in keys:
        if isinstance(data.get(k), str) and data[k].strip():
            print(data[k].strip()); break
else:
    m = re.search(kind + r":\S+", str(data))
    print(m.group(0) if m else "")
' "$1" "$2"
}

# Prints the file with this VM's cmux workspace and surface handles.
# Globals:
#   VM_NAME (read)
open::cmux_state_file() { echo "$(bridge::state_dir)/cmux-${VM_NAME}.json"; }
