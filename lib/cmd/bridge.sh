# shellcheck shell=bash
# omarig bridge: the web UI's open buttons.

# Starts the bridge in the background unless it runs or the OPEN_IN app is
# missing.
# Globals:
#   PYTHON3_HINT, REPO_ROOT (read)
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
  if pid=$(bridge::pid); then
    info "bridge is running (pid ${pid})"
    return 0
  fi
  mkdir -p "$(bridge::state_dir)"
  nohup "${REPO_ROOT}/bin/omarig" bridge run >>"$(bridge::log_file)" 2>&1 \
  </dev/null &
  echo $! >"$(bridge::pid_file)"
  info "bridge started: OpenRig's open buttons open seats in $(open_in_cmd)" \
    "(log: $(bridge::log_file))"
}

# Stops the bridge and its child processes.
# Outputs:
#   Progress lines to stdout.
bridge::stop() {
  local pid
  if pid=$(bridge::pid); then
    bridge::kill_tree "${pid}"
    info "bridge stopped"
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
# Outputs:
#   Its result to stdout.
# Returns:
#   0 on success, 1 otherwise.
bridge::pid() {
  local pid
  pid=$(cat "$(bridge::pid_file)" 2>/dev/null) || return 1
  case ${pid} in '' | *[!0-9]*) return 1 ;; esac
  kill -0 "${pid}" 2>/dev/null || return 1
  # After a reboot the pid may belong to another process: only this bridge
  # counts.
  ps -o command= -p "${pid}" 2>/dev/null | grep -q 'omarig bridge run' \
    || return 1
  echo "${pid}"
}

# Prints the bridge's log file.
# Globals:
#   VM_NAME (read)
bridge::log_file() { echo "$(bridge::state_dir)/bridge-${VM_NAME}.log"; }

# Prints omarig's state directory on the host.
bridge::state_dir() { echo "${XDG_STATE_HOME:-${HOME}/.local/state}/omarig"; }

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
  # long-line: one quoted python3 program
  if ! vm_ssh "rig ps --nodes --rig '${rig}' --json --fields canonicalSessionName" </dev/null 2>/dev/null \
    | python3 -c 'import json,sys
sys.exit(0 if sys.argv[1] in {e.get("canonicalSessionName") for e in json.load(sys.stdin).get("entries", [])} else 1)' "${seat}"; then
    echo "$(date '+%F %T') unknown seat, ignored: ${seat}"
    return 0
  fi
  echo "$(date '+%F %T') open ${seat} (${mode})"
  if [[ "${mode}" = ro ]]; then
    "${REPO_ROOT}/bin/omarig" open "${seat}" --read-only </dev/null
  else "${REPO_ROOT}/bin/omarig" open "${seat}" </dev/null; fi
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
