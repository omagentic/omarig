# shellcheck shell=bash
# omarig open in herdr-app: one space per rig, a tab (or pane) per seat, and the
# state file that finds them again.

# Opens the seats in herdr-app: one space per rig, one tab per seat (or one tab
# with a pane per seat), reused on every call.
# Arguments:
#   $1: the rig
#   $2: 1 for read-only, else empty
#   $3: 1 for one tab with a pane per seat, else 0
#   $@: the seats (after shift 3)
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
open::herdr_open() {
  local rig=$1 ro=$2 panes=$3 seats
  shift 3
  seats=$*
  # One space per rig, one tab per seat, reused on every call. They are found by
  # the ids in herdr-<vm>.json; names are labels only: the space names the team,
  # a tab only its seat, the VM name only for a non-default VM_NAME (space_name,
  # short_name).
  local sf space_label state space focus_tab=""
  sf=$(open::herdr_state_file)
  space_label=$(space_name "${rig}")
  space=$(open::kv_state "${sf}" get "space:${rig}")
  state=""
  [[ -z "${space}" ]] || state=$(open::herdr_state "${space}")
  printf '%s\n' "${state}" | grep -q '^space ' || space=""
  # A space named the way omarig did before (omarig:<rig>) gets the new name;
  # one you renamed keeps yours.
  if [[ -n "${space}" ]] && printf '%s\n' "${state}" \
    | grep -qxF "space ${space} omarig:${rig}$(name_suffix)"; then
    herdr-app "do" space.rename "{\"id\":$(open::json_str \
      "${space}"),\"name\":$(open::json_str "${space_label}")}" >/dev/null \
      2>&1 || true
  fi
  open::herdr_tabs
}

# Prints the file with this VM's herdr-app space and tab ids.
# Globals:
#   VM_NAME (read)
open::herdr_state_file() { echo "$(bridge::state_dir)/herdr-${VM_NAME}.json"; }

# Current herdr state of one space (by id), as lines "space <id> <name>" and
# "tab <id> <live 0|1>". Live means the attach still runs: when it ends,
# herdr-app leaves a host shell in the tab. A tab from before omarig-vm attach
# counts as ended, so omarig open replaces it with one that reports the seat's
# status.
# Arguments:
#   $1: id
# Returns:
#   0 on success, else the status of the step that failed.
open::herdr_state() {
  local ls_json
  ls_json=$(herdr-app ls 2>/dev/null) || return 0
  # long-line: one quoted python3 program
  python3 -c '
import json, subprocess, sys
sid, ls_json = sys.argv[1], sys.argv[2]
def attached(term):
    try:
        t = json.loads(subprocess.run(["hc", "get", term], capture_output=True, text=True).stdout)
    except (OSError, ValueError):
        return False
    fg = " ".join((t.get("foreground") or {}).get("argv") or [])
    return t.get("state") == "live" and "omarig-vm attach" in fg
for sp in json.loads(ls_json).get("spaces", []):
    if sp.get("id") != sid:
        continue
    print("space", sp["id"], sp.get("name") or "")
    for tab in sp.get("tabs", []):
        terms = [t.get("terminal") for t in tab.get("terminals", [])]
        print("tab", tab["id"], int(bool(terms) and all(attached(t) for t in terms)))
    break
' "$1" "${ls_json}"
}

# Opens a tab per seat, or one tab with a pane per seat (--panes), reusing live
# ones, then shows the rig's space and the first tab.
# Globals:
#   focus_tab, panes, rig, ro, seats, space, space_label (read;
#   open::herdr_open's locals)
# Outputs:
#   Progress lines to stdout.
open::herdr_tabs() {
  local seat key label first=1
  if [[ "${panes}" = 1 ]]; then
    key="all@${rig}${ro:+:ro}"
    label="all$(name_suffix "${ro}")"
    if ! open::reuse_or_replace "${key}"; then
      for seat in ${seats}; do
        if [[ "${first}" = 1 ]]; then
          open::new_terminal "${key}" "${label}" "${seat}"
          herdr-app "do" tab.select \
            "{\"id\":$(open::json_str "${focus_tab}")}" >/dev/null
        else open::new_terminal "${key}" "${label}" "${seat}" split; fi
        first=0
        info "opened ${seat}${ro:+ (read-only)}"
      done
    fi
  else
    for seat in ${seats}; do
      key="${seat}${ro:+:ro}"
      open::reuse_or_replace "${key}" && continue
      label="$(short_name "${seat%@*}")$(name_suffix "${ro}")"
      open::new_terminal "${key}" "${label}" "${seat}"
      info "opened ${seat}${ro:+ (read-only)} as '${label}'"
    done
  fi
  # Show the rig's space and the requested (or first) tab.
  [[ -z "${space}" ]] \
    || herdr-app "do" space.select "{\"id\":$(open::json_str "${space}")}" \
      >/dev/null 2>&1 || true
  [[ -z "${focus_tab}" ]] \
    || herdr-app "do" tab.select "{\"id\":$(open::json_str "${focus_tab}")}" \
      >/dev/null 2>&1 || true
  info "herdr space '${space_label}'. Leave a seat without stopping it:" \
    "Ctrl-b, then d."
}

# Succeeds if the seat's tab is live (remembered for focus); else closes a dead
# one and fails, so the caller opens a new one.
# Globals:
#   sf, state (read; open::herdr_open's locals)
#   focus_tab (changed; open::herdr_open's local)
# Arguments:
#   $1: the tab's key in the state file
# Outputs:
#   Progress lines to stdout.
# Returns:
#   0 if the tab is live, 1 otherwise.
open::reuse_or_replace() {
  local tab live
  tab=$(open::kv_state "${sf}" get "tab:$1")
  [[ -n "${tab}" ]] || return 1
  live=$(printf '%s\n' "${state}" \
    | awk -v t="${tab}" '$1 == "tab" && $2 == t {print $3; exit}')
  if [[ "${live}" = 1 ]]; then
    [[ -n "${focus_tab}" ]] || focus_tab=${tab}
    info "already open: $1"
    return 0
  fi
  # long-line: shfmt keeps a [[ ]] test on one line
  [[ -z "${live}" ]] \
    || herdr-app "do" tab.close \
      "{\"id\":$(open::json_str "${tab}"),\"confirmed\":true}" >/dev/null 2>&1 \
    || true
  return 1
}

# Creates the space, a tab or a pane for one seat, and remembers its tab.
# Globals:
#   rig, ro, sf, space_label (read; open::herdr_open's locals)
#   focus_tab, space (changed; open::herdr_open's locals)
# Arguments:
#   $1: the tab's key in the state file
#   $2: the tab's label
#   $3: the seat
#   $4: split for a pane in the current tab (optional)
# Outputs:
#   The error it stops with to stderr.
open::new_terminal() {
  local argv out tab=""
  argv=$(open::attach_argv "$3" "${ro}")
  if [[ "${4:-}" = split ]]; then
    herdr-app "do" pane.split "{\"direction\":\"right\",\"argv\":${argv}}" \
      >/dev/null
    return
  elif [[ -z "${space}" ]]; then
    out=$(herdr-app "do" space.new "{\"name\":$(open::json_str \
      "${space_label}"),\"tab\":$(open::json_str "$2"),\"argv\":${argv}}")
    space=$(printf '%s' "${out}" | tr -d '\n ' \
      | sed -n 's/.*"space":"\([^"]*\)".*/\1/p')
    [[ -n "${space}" ]] || die "herdr-app did not return a space: ${out}"
    open::kv_state "${sf}" set "space:${rig}" "${space}"
  else
    out=$(herdr-app "do" tab.new "{\"name\":$(open::json_str \
      "$2"),\"space\":$(open::json_str \
        "${space}"),\"focus\":false,\"argv\":${argv}}")
  fi
  tab=$(printf '%s' "${out}" | tr -d '\n ' \
    | sed -n 's/.*"tab":"\([^"]*\)".*/\1/p')
  [[ -n "${tab}" ]] || die "herdr-app did not return a tab: ${out}"
  open::kv_state "${sf}" set "tab:$1" "${tab}"
  [[ -n "${focus_tab}" ]] || focus_tab=${tab}
}

# argv (JSON array) that attaches to a seat over SSH. -F keeps it working
# without the include in ~/.ssh/config. omarig-vm attach adds the seat's status
# for herdr-app (working, waiting, done). When the attach ends (detach, VM
# stopped), herdr-app leaves a host shell in the tab: reset the modes the seat
# turned on (mouse, bracketed paste, alternate screen), or every click lands in
# that shell as text.
# Globals:
#   SSH_ALIAS, SSH_CONF, VM_NAME (read)
# Arguments:
#   $1: the seat (<pod>-<member>@<rig>)
#   $2: 1 to attach read-only, empty otherwise
# Outputs:
#   Its result to stdout.
open::attach_argv() {
  local cmd=omarig script
  [[ "${VM_NAME}" = omarig ]] || cmd="omarig-${VM_NAME}"
  # $5 (--read-only) is passed only when set: herdr-app drops empty arguments.
  # shellcheck disable=SC2016 # $ in single quotes is expanded by the sh -c on the host's terminal, not here
  # long-line: printf's format string is one argument
  script='ssh -F "$1" -t "$2" omarig-vm attach "$3" ${5:+"$5"}; printf "\033[?1000l\033[?1002l\033[?1003l\033[?1006l\033[?2004l\033[?1049l\033[?25h"; echo "$3 is no longer attached here. Open it again: $4 open $3"'
  printf '["sh","-c",%s,"sh",%s,%s,%s,%s%s]' "$(open::json_str "${script}")" \
    "$(open::json_str "${SSH_CONF}")" "$(open::json_str "${SSH_ALIAS}")" \
    "$(open::json_str "$1")" "$(open::json_str "${cmd}")" \
    "${2:+,\"--read-only\"}"
}
