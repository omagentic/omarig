# shellcheck shell=bash
# omarig open in herdr-app: one space per rig, a tab per seat (grid tabs for
# --panes: open-grid.sh), and the state file that finds them again.

# Opens the seats in herdr-app: one space per rig, one tab per seat (or grid
# tabs for --panes), reused on every call.
# Arguments:
#   $1: the rig
#   $2: 1 for read-only, else empty
#   $3: 1 for --panes (grid tabs), else 0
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
  local sf space_label state space focus_tab="" new_pane=""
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
# status. lib/py/herdr_state.py reads herdr-app's answer.
# Globals:
#   REPO_ROOT (read)
# Arguments:
#   $1: id
# Returns:
#   0 on success, else the status of the step that failed.
open::herdr_state() {
  local ls_json
  ls_json=$(herdr-app ls 2>/dev/null) || return 0
  printf '%s' "${ls_json}" \
    | python3 -I "${REPO_ROOT}/lib/py/herdr_state.py" "$1"
}

# Opens a tab per seat, or the seats of --panes in the rig's layout and grid
# tabs, reusing live ones, then shows the rig's space and the first tab.
# Globals:
#   focus_tab, panes, rig, ro, seats, space, space_label (read;
#   open::herdr_open's locals); target (read; open::main's local)
# Outputs:
#   Progress lines to stdout.
open::herdr_tabs() {
  local seat key label
  if [[ "${panes}" = 1 ]]; then
    # A rig's layout.yaml first (open-layout.sh); the seats it leaves out, or
    # all of them without one, fill the grid.
    # shellcheck disable=SC2154 # target: open::main's local
    [[ "${target}" = *@* ]] || open::layout_tabs
    [[ -z "${seats}" ]] || open::grid_tabs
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

# Creates the space or a tab for one seat, remembers its tab, and leaves the
# tab's first pane in new_pane for the grid.
# Globals:
#   rig, ro, sf, space_label (read; open::herdr_open's locals)
#   focus_tab, new_pane, space (changed; open::herdr_open's locals)
# Arguments:
#   $1: the tab's key in the state file
#   $2: the tab's label
#   $3: the seat
#   $4: grid, when the tab's first pane must have an id (optional)
# Outputs:
#   The error it stops with to stderr.
open::new_terminal() {
  local argv out tab="" pane term
  argv=$(open::attach_argv "$3" "${ro}")
  if [[ -z "${space}" ]]; then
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
  term=$(printf '%s' "${out}" | tr -d '\n ' \
    | sed -n 's/.*"terminal":"\([^"]*\)".*/\1/p')
  open::kv_state "${sf}" set "tab:$1" "${tab}"
  [[ -n "${focus_tab}" ]] || focus_tab=${tab}
  pane=""
  if [[ "${4:-}" = grid ]]; then
    # The reply has the first pane's terminal, not its pane id, and pane.split
    # takes a pane id: the pane is the one herdr-app's ls lists for it.
    [[ -n "${term}" ]] || open::grid_fail "$1" terminal "${out}"
    pane=$(open::terminal_pane "${term}")
    [[ -n "${pane}" ]] || open::grid_fail "$1" \
      "pane for terminal ${term} in ls" "${out}"
  fi
  # shellcheck disable=SC2034 # read in open::grid_tab (open-grid.sh)
  new_pane=${pane}
}

# argv (JSON array) that attaches to a seat over SSH. -F keeps it working
# without the include in ~/.ssh/config. omarig-vm attach adds the seat's status
# for herdr-app (working, waiting, done). When the attach ends (detach, VM
# stopped), herdr-app leaves a host shell in the tab: reset the modes the seat
# turned on (mouse, bracketed paste, alternate screen), or every click lands in
# that shell as text.
# Globals:
#   SSH_ALIAS, SSH_CONF (read)
# Arguments:
#   $1: the seat (<pod>-<member>@<rig>)
#   $2: 1 to attach read-only, empty otherwise
# Outputs:
#   Its result to stdout.
open::attach_argv() {
  local cmd script
  cmd=$(omarig_cmd)
  # $5 (--read-only) is passed only when set: herdr-app drops empty arguments.
  # shellcheck disable=SC2016 # $ in single quotes is expanded by the sh -c on the host's terminal, not here
  # long-line: printf's format string is one argument
  script='ssh -F "$1" -t "$2" omarig-vm attach "$3" ${5:+"$5"}; printf "\033[?1000l\033[?1002l\033[?1003l\033[?1006l\033[?2004l\033[?1049l\033[?25h"; echo "$3 is no longer attached here. Open it again: $4 open $3"'
  printf '["sh","-c",%s,"sh",%s,%s,%s,%s%s]' "$(open::json_str "${script}")" \
    "$(open::json_str "${SSH_CONF}")" "$(open::json_str "${SSH_ALIAS}")" \
    "$(open::json_str "$1")" "$(open::json_str "${cmd}")" \
    "${2:+,\"--read-only\"}"
}

# Prints the pane id that herdr-app's ls lists for a terminal; nothing when it
# lists none (or ls fails: the caller stops with the reply).
# Globals:
#   REPO_ROOT (read)
# Arguments:
#   $1: the terminal id
# Outputs:
#   The pane id to stdout.
# Returns:
#   0 always: the caller reads an empty answer as no pane.
open::terminal_pane() {
  local ls_json
  ls_json=$(herdr-app ls 2>/dev/null) || return 0
  printf '%s' "${ls_json}" \
    | python3 -I "${REPO_ROOT}/lib/py/herdr_state.py" --pane "$1" \
      2>/dev/null || true
}
