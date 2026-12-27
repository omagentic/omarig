# shellcheck shell=bash
# omarig restart, part 3: restarts the Claude seats one after another through
# omarig-vm restart-seat and says what came of each in the host's own words
# (A42).

# Restarts the Claude seats of RESTART_RIGS one after another, rig by rig, and
# prints a line per seat. Ctrl-C names the seat it was in and those not
# reached.
# Globals:
#   RESTART_RIGS, RS_KIND, RS_SEAT, RS_STATE (read)
#   RESTART_AT, RESTART_FAILED, RS_RESULT (changed)
# Arguments:
#   $1: 1 for --now
# Outputs:
#   A line per rig and per seat to stdout.
restart::seats() {
  local rig i n seats
  RS_RESULT=() RESTART_FAILED=0 RESTART_AT=-1
  for ((i = 0; i < ${#RS_SEAT[@]}; i++)); do RS_RESULT[i]=""; done
  trap 'restart::interrupted' INT
  for rig in "${RESTART_RIGS[@]}"; do
    n=0
    for ((i = 0; i < ${#RS_SEAT[@]}; i++)); do
      [[ "${RS_SEAT[i]#*@}" = "${rig}" ]] && [[ "${RS_KIND[i]}" = claude ]] \
        && [[ "${RS_STATE[i]}" != stopped ]] && n=$((n + 1))
    done
    if [[ "${n}" = 0 ]]; then
      printf '%s\n' "No Claude seat is running in ${rig}; nothing to restart."
      continue
    fi
    seats="Claude seats"
    [[ "${n}" != 1 ]] || seats="Claude seat"
    if [[ "$1" = 1 ]]; then
      printf 'Restarting %s: %s %s.\n' "${rig}" "${n}" "${seats}"
    else
      printf 'Restarting %s: %s %s, all quiet.\n' "${rig}" "${n}" "${seats}"
    fi
    for ((i = 0; i < ${#RS_SEAT[@]}; i++)); do
      [[ "${RS_SEAT[i]#*@}" = "${rig}" ]] || continue
      RESTART_AT=${i}
      restart::seat "${i}" "$1"
    done
  done
  RESTART_AT=-1
  trap - INT
}

# On Ctrl-C during the restarts: names the seat that was being restarted and
# the seats not reached, then exits 130.
# Globals:
#   RESTART_AT, RS_KIND, RS_RESULT, RS_SEAT, RS_STATE (read)
# Outputs:
#   The lines to stderr.
restart::interrupted() {
  local i rest=""
  trap - INT
  if [[ "${RESTART_AT}" -ge 0 ]]; then
    printf '%s %s\n' "Interrupted while restarting ${RS_SEAT[RESTART_AT]};" \
      "check it: $(omarig_cmd) rig ps --nodes --rig ${RS_SEAT[RESTART_AT]#*@}" \
      >&2
    for ((i = RESTART_AT + 1; i < ${#RS_SEAT[@]}; i++)); do
      [[ "${RS_KIND[i]}" = claude ]] && [[ "${RS_STATE[i]}" != stopped ]] \
        && rest="${rest:+${rest}, }${RS_SEAT[i]}"
    done
    [[ -z "${rest}" ]] || printf 'Not restarted: %s\n' "${rest}" >&2
  fi
  exit 130
}

# Restarts one seat through omarig-vm restart-seat, or names why not, and
# prints its line.
# Globals:
#   RS_KIND, RS_SEAT, RS_STATE, VM_LINES, VM_LINES_STATUS (read)
#   RESTART_FAILED, RS_RESULT (changed)
# Arguments:
#   $1: the seat's index in RS_SEAT
#   $2: 1 for --now
# Outputs:
#   One line to stdout.
restart::seat() {
  local s=${RS_SEAT[$1]} rest word
  if [[ "${RS_KIND[$1]}" != claude ]]; then
    restart::say "$1" not-claude ""
    return 0
  fi
  if [[ "${RS_STATE[$1]}" = stopped ]]; then
    restart::say "$1" not-running ""
    return 0
  fi
  if [[ "$2" = 1 ]]; then
    vm_lines "$(vm_command omarig-vm restart-seat "${s}" --now)" </dev/null \
      || true
  else
    vm_lines "$(vm_command omarig-vm restart-seat "${s}")" </dev/null || true
  fi
  word=${VM_LINES%%$'\n'*}
  rest=${VM_LINES#*$'\n'}
  [[ "${rest}" != "${VM_LINES}" ]] || rest=''
  case ${VM_LINES_STATUS} in
    255) word=unreachable ;;
    127) word=no-helper ;;
    *) ;;
  esac
  restart::say "$1" "${word}" "${rest%%$'\n'*}"
}

# Prints the host's own line for the VM's word and records the result. The
# VM's text appears only as OpenRig's reason after stop-failed, through
# strip_ctl and cut at 200 characters (A42, as A33).
# Globals:
#   RS_SEAT (read)
#   RESTART_FAILED, RS_RESULT (changed)
# Arguments:
#   $1: the seat's index in RS_SEAT
#   $2: the VM's word (the first line of its answer)
#   $3: the second line of its answer (a reason after stop-failed or busy)
# Outputs:
#   One line to stdout.
restart::say() {
  local s=${RS_SEAT[$1]} o r result="not restarted" line why
  r=${s#*@}
  o=$(omarig_cmd)
  case $2 in
    resumed-bound)
      result=restarted
      line="restarted"
      ;;
    resumed-unbound)
      result="restarted, not bound yet"
      line="restarted in the same conversation, but OpenRig does not show it"
      line="${line} as bound yet; wait a moment and run ${o} doctor"
      ;;
    resumed-fresh)
      result="new conversation"
      line="started again, but in a new conversation: OpenRig had no"
      line="${line} conversation to resume for it in its snapshot"
      ;;
    no-snapshot)
      line="not restarted: OpenRig has not saved this team yet (it does that"
      line="${line} a few minutes after a start); wait a few minutes and run"
      line="${line} ${o} restart ${r} again, or save it now with ${o} rig"
      line="${line} snapshot ${r}"
      ;;
    no-conversation)
      line="not restarted: OpenRig has no saved conversation for it"
      ;;
    stop-failed)
      why=$(printf '%s\n' "$3" | strip_ctl)
      why=${why:-no reason given}
      line="not restarted: OpenRig could not stop it, nothing was launched."
      line="${line} OpenRig said: ${why:0:200}"
      ;;
    launch-failed)
      result="stopped"
      line="stopped, but it did not start again; its conversation is kept:"
      line="${line} ${o} rig ps --nodes --rig ${r}, then ${o} rig launch ${r}"
      line="${line} <logical id>"
      ;;
    busy)
      why=$(restart::why "${s}" "$3" -)
      line="not restarted: it became busy (${why:-busy}); ${o} restart ${r}"
      line="${line} --now restarts it anyway"
      ;;
    not-claude) line="not restarted: not a Claude seat" ;;
    not-running) line="not restarted: OpenRig shows no live session for it" ;;
    no-seat) line="not restarted: OpenRig no longer lists it" ;;
    no-daemon)
      line="not restarted: the OpenRig daemon did not answer (${o} doctor)"
      ;;
    unreachable)
      line="not restarted: the VM could not be reached over SSH (${o} doctor)"
      ;;
    no-helper) line="not restarted: the VM has no omarig helper (${o} setup)" ;;
    *)
      line="not restarted: the VM's answer was not understood (${o} setup,"
      line="${line} then ${o} doctor)"
      ;;
  esac
  case $2 in
    not-claude) result="not a Claude seat" ;;
    not-running) result="not running" ;;
    resumed-bound) ;;
    *)
      # shellcheck disable=SC2034 # read by restart::main in restart.sh
      RESTART_FAILED=1
      ;;
  esac
  # shellcheck disable=SC2034 # read by restart::report (restart-report.sh)
  RS_RESULT[$1]=${result}
  printf '  %s: %s\n' "${s}" "${line}"
}
