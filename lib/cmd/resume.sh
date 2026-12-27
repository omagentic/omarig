# shellcheck shell=bash
# omarig resume: restarts Claude in a seat where it was quit. The VM helper
# decides and runs rig seat stop and rig launch; the host sends one checked seat
# name and maps the one word it answers to its own sentence (A33).

# Prints the host's own sentence for the VM's word. The VM's text appears only
# as OpenRig's reason after stop-failed, through strip_ctl and cut at 200
# characters. A word it doesn't know ends with a fixed line.
# Arguments:
#   $1: the seat
#   $2: the VM's word (the first line of its answer)
#   $3: the second line of its answer (OpenRig's reason after stop-failed)
# Outputs:
#   One line to stdout, or the error it stops with to stderr.
# Returns:
#   0 for resumed-bound and running; otherwise it stops with status 1.
resume::say() {
  local s=$1 o r=${1#*@} why
  o=$(omarig_cmd)
  case $2 in
    resumed-bound)
      # omarig open reads a name of digits only as a team number.
      case ${r} in
        *[!0-9]*) r="${o} open ${r}" ;;
        *) r="${o} open, then ${o} open <the team's number>," ;;
      esac
      printf '%s %s\n' \
        "${s}: Claude is running again in the same conversation; the seat's" \
        "terminal was recreated, so run ${r} to attach to it again"
      ;;
    running) printf '%s\n' "${s}: Claude is already running; nothing to do" ;;
    resumed-unbound)
      die "${s}: Claude was restarted in the same conversation, but OpenRig" \
        "does not show the seat as bound yet; wait a moment and run" \
        "${o} doctor"
      ;;
    unknown)
      die "${s}: cannot tell what runs in the seat's terminal; nothing" \
        "changed (attach with ${o} attach ${s} and look)"
      ;;
    resumed-fresh)
      die "${s}: Claude started again, but in a new conversation: OpenRig" \
        "had no conversation to resume for the seat in its snapshot"
      ;;
    no-snapshot)
      die "${s}: OpenRig has not saved this team yet (it does that a few" \
        "minutes after a start); nothing changed. Wait a few minutes and" \
        "run ${o} resume ${s} again, or save it now with ${o} rig snapshot" \
        "${r}"
      ;;
    stop-failed)
      why=$(printf '%s\n' "$3" | strip_ctl)
      why=${why:-no reason given}
      die "${s}: OpenRig could not stop the seat to restart it; nothing was" \
        "launched (${o} rig ps --nodes --rig ${r}). OpenRig said:" \
        "${why:0:200}"
      ;;
    launch-failed)
      die "${s}: the seat was stopped but did not start again; its" \
        "conversation is kept: ${o} rig ps --nodes --rig ${r}, then ${o}" \
        "rig launch ${r} <logical id>"
      ;;
    no-seat) die "${s}: no such seat (${o} rig ps --nodes --rig ${r})" ;;
    not-claude)
      die "${s}: only Claude seats can be resumed (this one runs another" \
        "harness)"
      ;;
    no-conversation)
      die "${s}: OpenRig has no saved conversation for this seat"
      ;;
    not-running)
      die "${s}: OpenRig shows no live session for the seat; nothing changed" \
        "(${o} rig ps --nodes --rig ${r})"
      ;;
    no-session)
      die "${s}: the seat has no terminal session (stopped? ${o} rig up)"
      ;;
    no-daemon)
      die "${s}: the OpenRig daemon did not answer; nothing changed" \
        "(${o} doctor)"
      ;;
    *)
      die "${s}: the VM's answer was not understood; run ${o} setup (the" \
        "helper may be out of date), then ${o} doctor"
      ;;
  esac
}

# Prints resume's entry in omarig --help (help::usage puts it under its group's
# heading).
# Outputs:
#   Its result to stdout.
resume::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  resume <seat@rig>  Restart Claude in a seat where it was quit, same
                     conversation and address
EOF
  printf '%s' "${text}"
}

# Asks the VM helper to restart Claude in the seat and says what happened in
# one line. Nothing reaches the VM before the seat name passed valid_seat.
# Globals:
#   DOCTOR_SEAT_NAME_MAX, VM_LINES, VM_LINES_STATUS (read)
# Arguments:
#   $1: the seat (<member>@<rig>)
# Outputs:
#   One line to stdout; the error it stops with to stderr.
# Returns:
#   0 when Claude runs (again or still); otherwise it stops with status 1.
resume::main() {
  # The same 200-character cap as doctor's seat names (A10, A33).
  if [[ $# -ne 1 ]] || [[ "${#1}" -gt "${DOCTOR_SEAT_NAME_MAX}" ]] \
    || ! valid_seat "$1"; then
    die "Usage: omarig resume <seat@rig>  (seats: omarig rig ps --nodes" \
      "--rig <rig>)"
  fi
  local seat=$1
  require_running
  vm_lines "$(vm_command omarig-vm resume-seat "${seat}")" || true
  case ${VM_LINES_STATUS} in
    255)
      die "${seat}: the VM could not be reached over SSH" \
        "($(omarig_cmd) doctor)"
      ;;
    127) die "${seat}: the VM has no omarig helper; run $(omarig_cmd) setup" ;;
  esac
  local rest=${VM_LINES#*$'\n'}
  [[ "${rest}" != "${VM_LINES}" ]] || rest=''
  resume::say "${seat}" "${VM_LINES%%$'\n'*}" "${rest%%$'\n'*}"
}
