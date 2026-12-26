# shellcheck shell=bash
# omarig doctor: the SSH sessions on the shared connection.

# Doctor's SSH session line: the VM's effective MaxSessions (sshd -T) against
# vm/omarig-sshd.conf, and the ssh clients on the host that use omarig's config,
# each one session on the shared connection (OMARIG-16). Only a number is taken
# from the VM's answer.
# Globals:
#   REPO_ROOT, VM_NAME (read)
# Outputs:
#   Check results to stdout.
doctor::ssh_sessions() {
  local want limit c
  c=$(omarig_cmd)
  want=$(awk '$1 == "MaxSessions" {print $2; exit}' \
    "${REPO_ROOT}/vm/omarig-sshd.conf")
  # limactl directly, not vm_admin: with_timeout can then end it if the VM
  # hangs.
  limit=$(with_timeout 10 limactl shell --workdir / "${VM_NAME}" sudo sshd -T \
    2>/dev/null </dev/null | awk '$1 == "maxsessions" {print $2; exit}' || true)
  case ${limit} in
    '' | *[!0-9]* | 0?* | ???????*)
      doctor::hint "SSH session limit unknown (sshd -T failed)"
      return
      ;;
  esac
  if [[ "${limit}" -lt "${want}" ]]; then
    doctor::bad \
      "SSH allows only ${limit} sessions per connection; many seat tabs" \
      "print ssh warnings (${c} setup, then ${c} down && ${c} up)"
    return
  fi
  doctor::ssh_sessions_used "${limit}"
}

# The rest of doctor's SSH session line, once the VM's limit is high enough: a
# note if the shared connection is older than the limit, else the sessions in
# use against the limit.
# Globals:
#   SSH_ALIAS, SSH_CONF (read)
# Arguments:
#   $1: the VM's MaxSessions (a checked number)
# Outputs:
#   Check results to stdout.
doctor::ssh_sessions_used() {
  local limit=$1 used master file_age conn_age c
  c=$(omarig_cmd)
  # sshd gives a connection the limit that applied when it opened. The shared
  # connection's age comes from its master process on the host (ssh -O check
  # needs no session, so it works on a full one), the seconds since the drop-in
  # changed from the VM: two durations, no shared clock needed.
  master=$(with_timeout 5 ssh -F "${SSH_CONF}" -O check "${SSH_ALIAS}" 2>&1 \
    </dev/null | sed -n 's/^Master running (pid=\([0-9]\{1,10\}\)).*/\1/p' \
    || true)
  conn_age=""
  [[ -z "${master}" ]] \
    || conn_age=$(doctor::etime_secs "$(ps -o etime= -p "${master}" \
      2>/dev/null || true)")
  if [[ -n "${conn_age}" ]]; then
    # shellcheck disable=SC2016 # expanded in the VM, not here
    # long-line: one quoted value
    file_age=$(with_timeout 10 ssh -F "${SSH_CONF}" -o BatchMode=yes "${SSH_ALIAS}" \
      'echo $(( $(date +%s) - $(stat -c %Y /etc/ssh/sshd_config.d/10-omarig.conf) ))' 2>/dev/null </dev/null || true)
  fi
  if [[ -n "${conn_age}" ]] && doctor::num9 "${file_age}" \
    && [[ "${conn_age}" -gt "${file_age}" ]]; then
    doctor::hint \
      "SSH: the shared connection is older than the limit of ${limit} and" \
      "keeps the old one; ${c} down && ${c} up ends it (and closes" \
      "open tabs)"
    return
  fi
  if ! used=$(doctor::ssh_sessions_in_use); then
    doctor::hint \
      "SSH: ${limit} sessions per connection; sessions in use unknown (ps" \
      "failed)"
    return
  fi
  if [[ $((used * 100)) -ge $((limit * 80)) ]]; then
    doctor::hint \
      "SSH: ${used} of ${limit} sessions in use; close tabs you don't" \
      "need (${c} down ends all)"
  else
    doctor::ok \
      "SSH: ${used} of ${limit} sessions in use on the shared connection"
  fi
}

# Prints ps's elapsed time $1 ([[dd-]hh:]mm:ss, procps and BSD) in seconds;
# nothing if it isn't one.
# Arguments:
#   $1: ps's elapsed time
# Outputs:
#   Its result to stdout.
# Returns:
#   0 on success, else the status of the step that failed.
doctor::etime_secs() {
  local re='^ *(([0-9]{1,5})-)?(([0-9]{1,2}):)?([0-9]{1,2}):([0-9]{2}) *$'
  [[ $1 =~ ${re} ]] || return 0
  # long-line: one arithmetic expression
  echo $((10#${BASH_REMATCH[2]:-0} * 86400 + 10#${BASH_REMATCH[4]:-0} * 3600 + 10#${BASH_REMATCH[5]} * 60 + 10#${BASH_REMATCH[6]}))
}

# Succeeds if $1 is a number of 1 to 9 digits (text from the VM, before any
# arithmetic).
# Arguments:
#   $1: the text to check
# Returns:
#   0 if $1 is a number of 1 to 9 digits (text from the VM, before any
#     arithmetic), 1 otherwise.
doctor::num9() { case $1 in '' | *[!0-9]* | ??????????*) return 1 ;; esac }

# Prints how many ssh clients on the host use omarig's SSH config (ssh -F
# <config> …, also with a path to ssh); fails if ps fails. An upper bound:
# doctor's own ssh calls count too.
# Globals:
#   SSH_CONF (read)
# Outputs:
#   Its result to stdout.
# Returns:
#   0 on success, 1 otherwise.
doctor::ssh_sessions_in_use() {
  local out
  out=$(ps -axww -o command= 2>/dev/null) || return 1
  # long-line: printf's format string is one argument
  printf '%s\n' "${out}" \
    | awk -v f=" -F ${SSH_CONF} " \
      '($1 == "ssh" || $1 ~ /\/ssh$/) && index($0 " ", f) {n++} END {print n + 0}'
}
