# shellcheck shell=bash
# omarig bridge: the web UI's open buttons.

# Starts the bridge in the background unless it runs or the OPEN_IN app is
# missing. One bridge per VM: if one runs, it keeps that one and ends the
# others of this VM (left by an older omarig), since each would open every
# request again (A9).
# Globals:
#   PYTHON3_HINT, REPO_ROOT, VM_NAME (read)
# Outputs:
#   Progress lines to stdout; warnings to stderr.
# Returns:
#   0 on success, else the status of the step that failed.
bridge::start() {
  command -v "$(open_in_cmd)" >/dev/null 2>&1 || return 0
  if ! have_python3; then
    warn "bridge not started: ${PYTHON3_HINT}. Until then the web UI's open" \
      "buttons do nothing."
    return 0
  fi
  local pid
  pid=$(bridge::pid) || pid=$(bridge::pids | sed -n 1p)
  mkdir -p "$(bridge::state_dir)"
  if [[ -n "${pid}" ]]; then
    bridge::end_others "${pid}"
    echo "${pid}" >"$(bridge::pid_file)"
    info "bridge is running (pid ${pid})"
    return 0
  fi
  nohup "${REPO_ROOT}/bin/omarig" --vm "${VM_NAME}" bridge run \
    >>"$(bridge::log_file)" 2>&1 </dev/null &
  echo $! >"$(bridge::pid_file)"
  info "bridge started: OpenRig's open buttons open seats in $(open_in_cmd)" \
    "(log: $(bridge::log_file))"
}

# Stops the bridge and its child processes, and every other bridge of this
# checkout and this VM (left by an older omarig).
# Outputs:
#   Progress lines to stdout.
bridge::stop() {
  local pid other others n=0
  others=$(bridge::pids)
  if pid=$(bridge::pid); then
    bridge::kill_tree "${pid}"
    n=1
  fi
  for other in ${others}; do
    [[ "${other}" != "${pid}" ]] || continue
    bridge::kill_tree "${other}"
    n=$((n + 1))
  done
  if [[ "${n}" = 1 ]]; then
    info "bridge stopped"
  elif [[ "${n}" -gt 1 ]]; then
    info "bridge stopped (${n} bridges of this VM were running)"
  fi
  rm -f "$(bridge::pid_file)"
}

# Follows the VM's request file over SSH and opens each valid request with
# omarig open (bridge::handle). Reconnects when the VM stops or the connection
# is lost.
# Globals:
#   BRIDGE_QUEUE, OPEN_IN, PYTHON3_HINT (read)
# Outputs:
#   Its result to stdout; the error it stops with to stderr.
bridge::run() {
  command -v "$(open_in_cmd)" >/dev/null 2>&1 \
    || die "$(open_in_cmd) is not installed (OPEN_IN=${OPEN_IN}); the bridge" \
      "opens seats there"
  have_python3 || die "${PYTHON3_HINT}"
  local line last="" last_at=0 window_start=0 count=0
  while :; do
    # long-line: one command string for the VM
    vm_ssh "mkdir -p ~/.local/state/omarig && touch ${BRIDGE_QUEUE} && exec tail -n 0 -F ${BRIDGE_QUEUE}" </dev/null 2>/dev/null \
      | while IFS= read -r line; do
        bridge::handle "${line}"
      done
    # VM stopped or connection lost: try again.
    sleep 5
  done
}

# Prints the bridge's pid if it runs.
# Globals:
#   VM_NAME (read)
# Outputs:
#   Its result to stdout.
# Returns:
#   0 on success, 1 otherwise.
bridge::pid() {
  local pid
  pid=$(cat "$(bridge::pid_file)" 2>/dev/null) || return 1
  case ${pid} in '' | *[!0-9]*) return 1 ;; esac
  kill -0 "${pid}" 2>/dev/null || return 1
  # After a reboot the pid may belong to another process: only this VM's
  # bridge counts (bridge::start runs it with --vm, also for the default VM).
  ps -o command= -p "${pid}" 2>/dev/null \
    | grep -qF -- "--vm ${VM_NAME} bridge run" || return 1
  echo "${pid}"
}

# Prints the bridge's log file.
# Globals:
#   VM_NAME (read)
bridge::log_file() { echo "$(bridge::state_dir)/bridge-${VM_NAME}.log"; }

# Prints the pid of each bridge of this checkout and this VM: every process
# whose command line ends in exactly "<checkout>/bin/omarig --vm <vm> bridge
# run" and whose parent is not one too (a bridge's subshells have its command
# line). From the host's process list (ps works so on Linux and macOS), no
# regex and never a pid from the VM; leaves out this process. A9
# (docs/security.md#attack-patterns).
# Globals:
#   REPO_ROOT, VM_NAME (read)
# Outputs:
#   Its result to stdout.
bridge::pids() {
  local me="${REPO_ROOT}/bin/omarig --vm ${VM_NAME} bridge run"
  local pid ppid cmd found
  found=$(ps -axww -o pid=,ppid=,command= 2>/dev/null \
    | while read -r pid ppid cmd; do
      case " ${cmd}" in *" ${me}") echo "${pid} ${ppid}" ;; esac
    done) || true
  while read -r pid ppid; do
    [[ -n "${pid}" ]] && [[ "${pid}" != "$$" ]] || continue
    case $'\n'"${found}"$'\n' in *$'\n'"${ppid} "*) continue ;; esac
    echo "${pid}"
  done <<<"${found}"
}

# Prints omarig's state directory on the host.
bridge::state_dir() { echo "${XDG_STATE_HOME:-${HOME}/.local/state}/omarig"; }

# Ends every bridge of this checkout and this VM except the given one.
# Arguments:
#   $1: the pid of the bridge to keep
bridge::end_others() {
  local pid
  for pid in $(bridge::pids); do
    [[ "${pid}" = "$1" ]] || bridge::kill_tree "${pid}"
  done
}

# Prints the bridge's pid file.
# Globals:
#   VM_NAME (read)
bridge::pid_file() { echo "$(bridge::state_dir)/bridge-${VM_NAME}.pid"; }

# bridge::kill_tree <pid>: the process and all its descendants (pgrep -P works
# on Linux and macOS).
# Arguments:
#   $1: pid
bridge::kill_tree() {
  local child
  for child in $(pgrep -P "$1" 2>/dev/null); do
    bridge::kill_tree "${child}"
  done
  kill "$1" 2>/dev/null || true
}

# Opens one request from the VM's request file with omarig open. A8, A9
# (docs/security.md#attack-patterns): agents can write that file, so only the
# strict format, only seats `rig ps` lists, never a shell, at most 30 opens a
# minute; anything else is logged and ignored.
# Globals:
#   REPO_ROOT (read)
#   count, last, last_at, window_start (changed; bridge::run's locals)
# Arguments:
#   $1: the request line, <seat@rig> rw|ro
# Outputs:
#   Its result to stdout.
bridge::handle() {
  local line=$1 seat rig mode now
  now=$(date +%s)
  # Strict format; anything else is ignored.
  # long-line: printf's format string is one argument
  if [[ "${#line}" -gt 200 ]] || ! printf '%s\n' "${line}" \
    | grep -Eq \
      '^[A-Za-z0-9][A-Za-z0-9._-]*@[A-Za-z0-9][A-Za-z0-9._-]* (rw|ro)$'; then
    echo "$(date '+%F %T') ignored malformed request"
    return 0
  fi
  # The same request again within 3 s (one click, several calls) opens
  # once.
  if [[ "${line}" = "${last}" ]] && [[ $((now - last_at)) -lt 3 ]]; then
    return 0
  fi
  last=${line} last_at=${now}
  # At most 30 opens per minute.
  if [[ $((now - window_start)) -ge 60 ]]; then
    window_start=${now} count=0
  fi
  count=$((count + 1))
  if [[ "${count}" -gt 30 ]]; then
    echo "$(date '+%F %T') rate limit, ignored: ${line}"
    return 0
  fi
  seat=${line% *} mode=${line##* } rig=${seat#*@}
  # long-line: one command string for the VM
  if ! vm_ssh "rig ps --nodes --rig '${rig}' --json --fields canonicalSessionName" </dev/null 2>/dev/null \
    | python3 -I "${REPO_ROOT}/lib/py/seat_known.py" "${seat}" 2>/dev/null; then
    echo "$(date '+%F %T') unknown seat, ignored: ${seat}"
    return 0
  fi
  echo "$(date '+%F %T') open ${seat} (${mode})"
  if [[ "${mode}" = ro ]]; then
    "${REPO_ROOT}/bin/omarig" --vm "${VM_NAME}" open "${seat}" --read-only \
      </dev/null
  else "${REPO_ROOT}/bin/omarig" --vm "${VM_NAME}" open "${seat}" </dev/null; fi
}

# Prints bridge's entry in omarig --help (help::usage puts it under its
# group's heading).
# Outputs:
#   Its result to stdout.
bridge::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  bridge [start|stop|status]
                     Make the web UI's open buttons (per seat, and "Open in terminal"
                     with herdr or cmux) open seats here as with omarig open.
                     Started by setup, up and login when the OPEN_IN app is installed.
EOF
  printf '%s' "${text}"
}

# Starts, stops or shows the bridge for the web UI's open buttons.
# Arguments:
#   $1: start, stop, run or status (optional, default status)
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
# Returns:
#   0 on success, 1 otherwise.
bridge::main() {
  case ${1:-status} in
    start)
      require_running
      bridge::start
      ;;
    stop) bridge::stop ;;
    run) bridge::run ;;
    status)
      local pid
      if pid=$(bridge::pid); then
        info "bridge is running (pid ${pid}), log: $(bridge::log_file)"
      else
        info "bridge is not running (omarig bridge start)"
        return 1
      fi
      ;;
    *) die "Usage: omarig bridge [start|stop|status|run]" ;;
  esac
}
