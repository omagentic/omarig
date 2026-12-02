# shellcheck shell=bash
# omarig up.

# Prints up's entry in omarig --help (help::usage puts it under its
# group's heading).
# Outputs:
#   Its result to stdout.
up::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  up                 Start the VM (the OpenRig daemon starts automatically)
EOF
  printf '%s' "${text}"
}

# Starts the VM and waits for the OpenRig daemon.
# Globals:
#   VM_DAEMON_CHECK, VM_NAME (read)
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
up::main() {
  case "$(vm_status)" in
    Running) info "VM ${VM_NAME} is already running" ;;
    "") die "VM ${VM_NAME} does not exist. Run first: omarig setup" ;;
    *) limactl start --tty=false "${VM_NAME}" ;;
  esac
  info "Waiting for the OpenRig daemon"
  local i
  for i in $(seq 1 60); do
    # long-line: one command string for the VM
    if vm_ssh "systemctl --user is-active --quiet openrig-daemon && ${VM_DAEMON_CHECK}"; then
      info "Daemon is running"
      bridge::start
      return 0
    fi
    [[ "${i}" = 60 ]] || sleep 5
  done
  die "Daemon not ready. Check: omarig shell journalctl --user -u" \
    "openrig-daemon"
}
