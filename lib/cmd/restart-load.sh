# shellcheck shell=bash
# omarig restart, the loading part: puts the seats of the chosen rigs from the
# VM into the RS_* arrays and checks every field (A42). omarig update-claude
# uses it too.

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

# Tells whether a Claude seat of the loaded ones has a live session.
# Globals:
#   RS_KIND, RS_SEAT, RS_STATE (read)
# Returns:
#   0 if there is one, 1 otherwise.
restart::has_seats() {
  local i
  for ((i = 0; i < ${#RS_SEAT[@]}; i++)); do
    [[ "${RS_KIND[i]}" != claude ]] || [[ "${RS_STATE[i]}" = stopped ]] \
      || return 0
  done
  return 1
}
