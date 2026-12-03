# shellcheck shell=bash
# omarig doctor: the seats' context use and compaction.

# Doctor's seat context section: the VM's compaction settings against
# SEAT_COMPACT_PERCENT, Claude seats far above the threshold, seats whose
# policy restricts compaction, and Claude seats whose Claude was quit (A33).
# Notes only, never failures. Only lines that match the expected form are used
# (A28).
# Globals:
#   SECRET_BYTES_MAX, SECRET_LIST_MAX, SEAT_COMPACT_PERCENT, VM_LINES,
#   VM_LINES_CUT (read)
# Outputs:
#   Check results to stdout.
doctor::seat_context() {
  local line failed=0 enabled="" threshold="" seats="" n=0 LC_ALL=C \
    name actor word \
    re_enabled='^setting enabled (true|false)$' \
    re_threshold='^setting threshold ([1-9][0-9]?|100)$' \
    re_seat='^seat ([^ ]+) ([0-9]|[1-9][0-9]|100) (fresh|stale)$' \
    re_policy='^policy ([^ ]+) (peer|openrig) (deny|helpers)$' \
    re_pane='^pane ([^ ]+) gone$'
  vm_lines 'omarig-vm compact-check' || failed=1
  while IFS= read -r line; do
    if [[ ${line} =~ ${re_enabled} ]]; then
      enabled=${BASH_REMATCH[1]}
    elif [[ ${line} =~ ${re_threshold} ]]; then
      threshold=${BASH_REMATCH[1]}
    elif [[ ${line} =~ ${re_seat} ]] && [[ "${BASH_REMATCH[3]}" = fresh ]]; then
      name=${BASH_REMATCH[1]} n=${BASH_REMATCH[2]}
      doctor::seat_name "${name}" && seats="${seats}${name} ${n}"$'\n'
    elif [[ ${line} =~ ${re_pane} ]]; then
      name=${BASH_REMATCH[1]}
      doctor::seat_name "${name}" && doctor::pane_gone "${name}"
    elif [[ ${line} =~ ${re_policy} ]]; then
      name=${BASH_REMATCH[1]} actor=${BASH_REMATCH[2]} word=${BASH_REMATCH[3]}
      doctor::seat_name "${name}" \
        && doctor::compact_policy "${name}" "${actor}" "${word}"
    fi
  done <<<"${VM_LINES}"
  doctor::compact_setting "${enabled}" "${threshold}"
  if [[ -n "${threshold}" ]]; then
    doctor::seats_high "${threshold}" "${seats}"
  fi
  [[ "${VM_LINES_CUT}" = 0 ]] \
    || doctor::hint \
      "seat context: the VM's answer was longer than ${SECRET_LIST_MAX}" \
      "lines or ${SECRET_BYTES_MAX} bytes; only the start was checked"
  [[ "${failed}" = 0 ]] \
    || doctor::hint "seat context: the VM's answer about the seats failed;" \
      "see the OpenRig section above"
}

# Succeeds if a seat name from the VM is <member>@<rig> (A10/A21's pattern)
# and at most DOCTOR_SEAT_NAME_MAX characters long.
# Globals:
#   DOCTOR_SEAT_NAME_MAX (read)
# Arguments:
#   $1: the name
# Returns:
#   0 if doctor may print it, 1 otherwise.
doctor::seat_name() {
  [[ "${#1}" -le "${DOCTOR_SEAT_NAME_MAX}" ]] && valid_seat "$1"
}

# Prints a note for a Claude seat that runs but shows a shell in its terminal:
# Claude was quit there (A33).
# Arguments:
#   $1: the seat (<member>@<rig>, already checked)
# Outputs:
#   Check results to stdout.
doctor::pane_gone() {
  doctor::hint "$1: Claude is not running here (a shell is in the" \
    "foreground); $(omarig_cmd) resume $1"
}

# Prints a note for a seat whose policy restricts compaction.
# Arguments:
#   $1: the seat (<member>@<rig>, already checked)
#   $2: who is restricted: peer or openrig
#   $3: deny or helpers (only named helpers may)
# Outputs:
#   Check results to stdout.
doctor::compact_policy() {
  case $2:$3 in
    peer:deny) doctor::hint \
      "$1: its policy denies compaction by peers; the lead's rig compact is" \
      "refused (README: Seat compaction)" ;;
    peer:helpers) doctor::hint \
      "$1: its policy lets only named helpers compact it; a lead that isn't" \
      "one is refused (README: Seat compaction)" ;;
    openrig:deny) doctor::hint \
      "$1: its policy denies OpenRig's automatic compaction (README: Seat" \
      "compaction)" ;;
    openrig:helpers) doctor::hint \
      "$1: its policy limits OpenRig's automatic compaction to named" \
      "helpers only (README: Seat compaction)" ;;
  esac
}

# Prints how the VM's compaction settings compare with SEAT_COMPACT_PERCENT.
# Globals:
#   SEAT_COMPACT_PERCENT (read)
# Arguments:
#   $1: the VM's enabled value (true, false or empty if unknown)
#   $2: the VM's threshold (1-100, or empty if unknown)
# Outputs:
#   Check results to stdout.
doctor::compact_setting() {
  if [[ -z "$1" ]]; then
    doctor::hint "seat context: the VM's compaction settings could not be read"
  elif [[ "${SEAT_COMPACT_PERCENT}" = 0 ]]; then
    [[ "$1" = false ]] \
      || doctor::ok "automatic compaction on at ${2:-?} % (set in the VM;" \
        "SEAT_COMPACT_PERCENT=0 leaves it alone)"
  elif [[ "$1" = false ]]; then
    doctor::hint "automatic compaction is off in the VM" \
      "(SEAT_COMPACT_PERCENT=${SEAT_COMPACT_PERCENT} in ${CONFIG_FILE}: run" \
      "$(omarig_cmd) setup)"
  elif [[ "$2" != "${SEAT_COMPACT_PERCENT}" ]]; then
    doctor::hint "automatic compaction is on at ${2:-?} % in the VM" \
      "(SEAT_COMPACT_PERCENT=${SEAT_COMPACT_PERCENT} in ${CONFIG_FILE}: run" \
      "$(omarig_cmd) setup)"
  else
    doctor::ok "automatic compaction on at $2 %"
  fi
}

# Doctor's notes on Claude seats at the margin or more above the threshold, or
# one ok line when there are seats and none is.
# Globals:
#   DOCTOR_COMPACT_MARGIN (read)
# Arguments:
#   $1: the threshold (a checked number)
#   $2: the seats, one "<seat> <percent>" per line (checked)
# Outputs:
#   Check results to stdout.
doctor::seats_high() {
  local line n high=0
  while read -r line n; do
    [[ -n "${line}" ]] || continue
    if [[ "${n}" -ge $(($1 + DOCTOR_COMPACT_MARGIN)) ]]; then
      doctor::hint "${line} is at ${n} % (threshold $1 %)"
      high=$((high + 1))
    fi
  done <<<"$2"
  [[ "${high}" -gt 0 ]] || [[ -z "$2" ]] \
    || doctor::ok "no Claude seat ${DOCTOR_COMPACT_MARGIN} or more points" \
      "above the threshold"
}
