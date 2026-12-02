# shellcheck shell=bash
# omarig logs.

# Prints logs's entry in omarig --help (help::usage puts it under its
# group's heading).
# Outputs:
#   Its result to stdout.
logs::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  logs [-n N] [-f] [--journal]
                     Daemon log (~/.openrig/daemon.log), or its systemd journal
EOF
  printf '%s' "${text}"
}

# Shows the daemon log or its systemd journal.
# Globals:
#   SSH_ALIAS, SSH_CONF (read)
# Arguments:
#   $@: -f or --follow, -n <lines>, --journal
# Outputs:
#   The error it stops with to stderr.
logs::main() {
  local n=100 follow="" journal=0
  while [[ $# -gt 0 ]]; do
    case $1 in
      -f | --follow) follow=-f ;;
      -n)
        [[ $# -ge 2 ]] || die "-n needs a number"
        n=$2
        shift
        ;;
      --journal) journal=1 ;;
      *) die "Usage: omarig logs [-n N] [-f] [--journal]" ;;
    esac
    shift
  done
  case ${n} in '' | *[!0-9]*) die "-n needs a number" ;; esac
  require_running
  local cmd
  # shellcheck disable=SC2086 # unquoted on purpose: $follow is empty or -f
  if [[ "${journal}" = 1 ]]; then
    cmd=$(vm_command journalctl --user -u openrig-daemon -n "${n}" ${follow} \
      --no-pager)
  else cmd=$(vm_command tail -n "${n}" ${follow} .openrig/daemon.log); fi
  # The log is VM output (A11): stdout and stderr go through strip_ctl. Follow
  # mode on a terminal gets a pty, so Ctrl-C reaches the remote tail.
  if [[ -n "${follow}" ]] && [[ -t 0 ]]; then
    ssh -tt -F "${SSH_CONF}" "${SSH_ALIAS}" "${cmd}" 2>&1 | strip_ctl
  else vm_ssh "${cmd}" 2>&1 | strip_ctl; fi
}
