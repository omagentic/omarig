# shellcheck shell=bash
# omarig restart: restarts a team's Claude seats, or those of every team and
# the kernel, in the same conversations once the team is quiet. The VM helper
# reports each seat in fixed words and restarts one seat per call with resume's
# steps; the host checks every field and says it in its own sentences (A42).
# The parts: restart-wait.sh (the quiet check), restart-seats.sh (the restarts)
# and restart-report.sh (the report at the end).

# Stops with restart's usage line.
# Outputs:
#   The error it stops with to stderr.
restart::usage() {
  die "Usage: omarig restart [<team> | --all] [--now]  (teams: omarig open)"
}

# Fills RESTART_RIGS with the rigs to restart: the named team, every team and
# the kernel last (--all), or the only team. Otherwise it lists the teams and
# stops.
# Globals:
#   PICK_NAME, RIGS_TEAMS, VM_HELPER_STALE (read)
#   RESTART_RIGS (changed)
# Arguments:
#   $1: the team the user named, or empty
#   $2: 1 for --all
# Outputs:
#   The teams to stdout and the error it stops with to stderr, if it stops.
restart::rigs() {
  local rc=0 i
  load_rigs || rc=$?
  case ${rc} in
    0) ;;
    2) die "${VM_HELPER_STALE}" ;;
    *) die "Could not list the VM's teams ($(omarig_cmd) doctor)" ;;
  esac
  RESTART_RIGS=()
  if [[ "$2" = 1 ]]; then
    [[ "${#PICK_NAME[@]}" -gt 0 ]] || die "No team runs in this VM."
    RESTART_RIGS=("${PICK_NAME[@]}")
    return 0
  fi
  if [[ -n "$1" ]]; then
    for ((i = 0; i < ${#PICK_NAME[@]}; i++)); do
      if [[ "${PICK_NAME[i]}" = "$1" ]]; then
        RESTART_RIGS=("$1")
        return 0
      fi
    done
    restart::list
    die "No team named $1 runs in this VM."
  fi
  if [[ "${RIGS_TEAMS}" = 1 ]]; then
    RESTART_RIGS=("${PICK_NAME[0]}")
    return 0
  fi
  restart::list
  die "Name the team to restart, or --all for every team and the kernel."
}

# Loads every seat of RESTART_RIGS from omarig-vm restart-status into the RS_*
# arrays, one entry per seat (A42). A line that doesn't match the fixed shape
# is skipped; at most RESTART_SEATS_MAX seats per rig.
# Globals:
#   RESTART_RIGS (read)
#   RS_KIND, RS_MODEL, RS_ROWS, RS_SEAT, RS_STATE, RS_VER (changed)
# Returns:
#   0 on success; 1 if the VM could not be reached, 2 if its helper is out of
#   date, 3 if the OpenRig daemon did not answer, 4 for an answer not
#   understood.
restart::load() {
  local rig rc
  RS_SEAT=() RS_KIND=() RS_STATE=() RS_ROWS=() RS_VER=() RS_MODEL=()
  for rig in "${RESTART_RIGS[@]}"; do
    rc=0
    restart::status "${rig}" || rc=$?
    [[ "${rc}" = 0 ]] || return "${rc}"
  done
}

# Stops with the sentence for restart::load's status.
# Arguments:
#   $1: the status
# Outputs:
#   The error it stops with to stderr.
restart::fail() {
  local o
  o=$(omarig_cmd)
  case $1 in
    1) die "The VM could not be reached over SSH (${o} doctor)" ;;
    2) die "The VM's helper is out of date; run ${o} setup" ;;
    3) die "The OpenRig daemon did not answer; nothing changed (${o} doctor)" ;;
    *)
      die "The VM's answer was not understood; run ${o} setup (the helper" \
        "may be out of date), then ${o} doctor"
      ;;
  esac
}

# Stops unless a Claude seat of RESTART_RIGS has a live session.
# Globals:
#   RESTART_RIGS, RS_KIND, RS_STATE (read)
# Outputs:
#   The error it stops with to stderr.
# Returns:
#   0 if there is one.
restart::require_seats() {
  local i
  for ((i = 0; i < ${#RS_SEAT[@]}; i++)); do
    [[ "${RS_KIND[i]} ${RS_STATE[i]}" != "claude stopped" ]] || continue
    [[ "${RS_KIND[i]}" != claude ]] || return 0
  done
  die "No Claude seat is running in ${RESTART_RIGS[*]}: $(omarig_cmd) rigs up"
}

# Prints the VM's teams and the kernel, each as the command that restarts it.
# Globals:
#   PICK_NAME (read)
# Outputs:
#   Its result to stdout.
# Returns:
#   0.
restart::list() {
  local i o
  o=$(omarig_cmd)
  [[ "${#PICK_NAME[@]}" -gt 0 ]] || return 0
  printf '%s\n' "Teams in this VM:"
  for ((i = 0; i < ${#PICK_NAME[@]}; i++)); do
    printf '  %s restart %s\n' "${o}" "${PICK_NAME[i]}"
  done
}

# Adds the seats of one rig to the RS_* arrays (see restart::load).
# Globals:
#   DOCTOR_SEAT_NAME_MAX, RESTART_SEATS_MAX, RESTART_MODEL_RE,
#   RESTART_VERSION_RE, VM_LINES, VM_LINES_STATUS (read)
#   RS_KIND, RS_MODEL, RS_ROWS, RS_SEAT, RS_STATE, RS_VER (changed)
# Arguments:
#   $1: the rig
# Returns:
#   As restart::load.
restart::status() {
  local tag seat kind state rows ver model extra n=0 LC_ALL=C
  vm_lines "$(vm_command omarig-vm restart-status "$1")" </dev/null || true
  case ${VM_LINES_STATUS} in
    0) ;;
    255) return 1 ;;
    2 | 127) return 2 ;;
    *)
      [[ "${VM_LINES}" = no-daemon ]] && return 3
      return 4
      ;;
  esac
  while read -r tag seat kind state rows ver model extra; do
    [[ "${n}" -lt "${RESTART_SEATS_MAX}" ]] || break
    [[ "${tag}" = seat ]] && [[ -z "${extra}" ]] || continue
    [[ "${#seat}" -le "${DOCTOR_SEAT_NAME_MAX}" ]] && valid_seat "${seat}" \
      && [[ "${seat#*@}" = "$1" ]] || continue
    case "${kind} ${state}" in
      claude\ quiet | claude\ working | claude\ unknown | claude\ rows) ;;
      claude\ input | claude\ stopped) ;;
      other\ quiet | other\ working | other\ unknown | other\ rows) ;;
      other\ input | other\ stopped) ;;
      *) continue ;;
    esac
    [[ "${rows}" =~ ^([0-9]{1,9}|-)$ ]] || continue
    [[ "${ver}" = - ]] || [[ "${ver}" =~ ${RESTART_VERSION_RE} ]] || continue
    [[ "${model}" = - ]] || [[ "${model}" =~ ${RESTART_MODEL_RE} ]] || continue
    RS_SEAT[${#RS_SEAT[@]}]=${seat}
    RS_KIND[${#RS_KIND[@]}]=${kind}
    RS_STATE[${#RS_STATE[@]}]=${state}
    RS_ROWS[${#RS_ROWS[@]}]=${rows}
    RS_VER[${#RS_VER[@]}]=${ver}
    RS_MODEL[${#RS_MODEL[@]}]=${model}
    n=$((n + 1))
  done <<<"${VM_LINES}"
  return 0
}

# Prints restart's entry in omarig --help (help::usage puts it under its group's
# heading).
# Outputs:
#   Its result to stdout.
restart::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  restart [<team> | --all] [--now]
                     Restart a team's Claude seats (--all: every team and
                     the kernel) once it is quiet, same conversations; e.g.
                     after a Claude Code update or rig seat set-model.
                     --now: don't wait for a quiet team
EOF
  printf '%s' "${text}"
}

# Restarts the Claude seats of a team (or of every team and the kernel) once
# they are quiet, then prints what runs in each. Nothing reaches the VM before
# the team name passed valid_rig.
# Globals:
#   DOCTOR_SEAT_NAME_MAX, RESTART_FAILED (read)
#   RESTART_ARG (changed)
# Arguments:
#   $@: [<team> | --all] [--now]
# Outputs:
#   Progress and the report to stdout; the error it stops with to stderr.
# Returns:
#   0 when every Claude seat was restarted; otherwise 1.
restart::main() {
  local team="" all=0 now=0 a rc=0
  for a in "$@"; do
    case ${a} in
      --all) all=1 ;;
      --now) now=1 ;;
      -*) restart::usage ;;
      *)
        [[ -z "${team}" ]] || restart::usage
        team=${a}
        ;;
    esac
  done
  [[ "${all}" = 0 ]] || [[ -z "${team}" ]] || restart::usage
  if [[ -n "${team}" ]]; then
    # The same 200-character cap as doctor's seat names (A10, A42).
    if [[ "${#team}" -gt "${DOCTOR_SEAT_NAME_MAX}" ]] \
      || ! valid_rig "${team}"; then
      restart::usage
    fi
  fi
  require_running
  restart::rigs "${team}" "${all}"
  RESTART_ARG="${RESTART_RIGS[0]} "
  # shellcheck disable=SC2034 # read by restart::wait_quiet (restart-wait.sh)
  [[ "${all}" = 0 ]] || RESTART_ARG="--all "
  restart::load || rc=$?
  [[ "${rc}" = 0 ]] || restart::fail "${rc}"
  restart::require_seats
  if [[ "${now}" = 1 ]]; then
    warn "--now: restarting seats that are busy; a turn in progress is lost" \
      "(their conversations continue)"
  else restart::wait_quiet; fi
  restart::seats "${now}"
  restart::report
  [[ "${RESTART_FAILED}" = 0 ]]
}
