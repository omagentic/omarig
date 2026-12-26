# shellcheck shell=bash
# omarig restart, part 2: waits until no Claude seat of the rigs is busy, and
# says in the host's words why a seat is.

# Asks the VM again every RESTART_POLL_SECONDS until no Claude seat is busy, at
# most RESTART_WAIT_SECONDS; prints a line when the busy seats change. Stops
# with the list, having restarted nothing, when the time is up.
# Globals:
#   RESTART_ARG, RESTART_BUSY, RESTART_NBUSY, RESTART_POLL_SECONDS,
#   RESTART_RIGS, RESTART_WAIT_SECONDS, SECONDS (read)
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
restart::wait_quiet() {
  local deadline=$((SECONDS + RESTART_WAIT_SECONDS)) shown="" rc
  while restart::busy; do
    if [[ "${RESTART_BUSY}" != "${shown}" ]]; then
      printf 'Waiting for a quiet team (%s busy: %s); Ctrl-C to cancel\n' \
        "${RESTART_NBUSY}" "${RESTART_BUSY}"
      shown=${RESTART_BUSY}
    fi
    if [[ "$((SECONDS + RESTART_POLL_SECONDS))" -gt "${deadline}" ]]; then
      die "${RESTART_RIGS[*]} is not quiet: ${RESTART_BUSY}. Nothing was" \
        "restarted. Run it again later, or restart anyway: $(omarig_cmd)" \
        "restart ${RESTART_ARG}--now"
    fi
    sleep "${RESTART_POLL_SECONDS}"
    rc=0
    restart::load || rc=$?
    [[ "${rc}" = 0 ]] || restart::fail "${rc}"
  done
}

# Puts the busy Claude seats into RESTART_BUSY, each with the host's words for
# why, and their number into RESTART_NBUSY.
# Globals:
#   RS_KIND, RS_ROWS, RS_SEAT, RS_STATE (read)
#   RESTART_BUSY, RESTART_NBUSY (changed)
# Returns:
#   0 if a seat is busy, 1 if all are quiet.
restart::busy() {
  local i why
  RESTART_BUSY="" RESTART_NBUSY=0
  for ((i = 0; i < ${#RS_SEAT[@]}; i++)); do
    [[ "${RS_KIND[i]}" = claude ]] || continue
    why=$(restart::why "${RS_SEAT[i]}" "${RS_STATE[i]}" "${RS_ROWS[i]}")
    [[ -n "${why}" ]] || continue
    RESTART_BUSY="${RESTART_BUSY:+${RESTART_BUSY}; }${why}"
    RESTART_NBUSY=$((RESTART_NBUSY + 1))
  done
  [[ "${RESTART_NBUSY}" -gt 0 ]]
}

# Prints the host's words for why a seat is busy; nothing for a quiet or
# stopped one.
# Arguments:
#   $1: the seat
#   $2: its state word
#   $3: its rows in progress (a number or -)
# Outputs:
#   Its result to stdout.
restart::why() {
  case $2 in
    working) printf '%s is working' "$1" ;;
    input) printf '%s is waiting for an answer' "$1" ;;
    unknown) printf "OpenRig can't tell whether %s is working" "$1" ;;
    rows)
      case $3 in
        1) printf '%s has 1 row in progress' "$1" ;;
        -) printf '%s has rows in progress' "$1" ;;
        *) printf '%s has %s rows in progress' "$1" "$3" ;;
      esac
      ;;
    *) ;;
  esac
}
