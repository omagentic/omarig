# shellcheck shell=bash
# omarig attach.

# Attaches this terminal to a seat in the VM.
# Arguments:
#   $1: the seat
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
attach::main() {
  local seat="" ro=""
  while [[ $# -gt 0 ]]; do
    case $1 in
      -r | --read-only) ro=--read-only ;;
      -*) die "unknown option: $1" ;;
      *)
        [[ -z "${seat}" ]] \
          || die "Usage: omarig attach <seat@rig> [--read-only]"
        seat=$1
        ;;
    esac
    shift
  done
  valid_seat "${seat}" \
    || die \
      "Usage: omarig attach <seat@rig> [--read-only]  (seats: omarig rig ps" \
      "--nodes --rig <rig>)"
  require_running
  info "Leave without stopping the seat: Ctrl-b, then d"
  # shellcheck disable=SC2086 # unquoted on purpose: $ro is empty or --read-only
  vm_exec rig terminal attach "${seat}" ${ro}
}
