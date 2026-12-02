# shellcheck shell=bash
# omarig down.

# Prints down's entry in omarig --help (help::usage puts it under its
# group's heading).
# Outputs:
#   Its result to stdout.
down::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  down               Stop the VM (daemon and seats are stopped)
EOF
  printf '%s' "${text}"
}

# Stops the bridge and the VM.
# Globals:
#   SSH_ALIAS, SSH_CONF, VM_NAME (read)
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
down::main() {
  bridge::stop
  case "$(vm_status)" in
    Running) limactl stop "${VM_NAME}" ;;
    "") die "VM ${VM_NAME} does not exist" ;;
    *) info "VM ${VM_NAME} is already stopped" ;;
  esac
  # Close a ControlMaster connection that may be left over.
  ssh -F "${SSH_CONF}" -O exit "${SSH_ALIAS}" >/dev/null 2>&1 || true
}
