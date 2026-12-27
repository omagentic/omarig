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

# Starts the VM, waits until the OpenRig daemon and the seats are back
# (vm_wait_ready) and starts the bridge.
# Globals:
#   VM_NAME (read)
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
up::main() {
  case "$(vm_status)" in
    Running) info "VM ${VM_NAME} is already running" ;;
    "") die "VM ${VM_NAME} does not exist. Run first: omarig setup" ;;
    *) limactl start --tty=false "${VM_NAME}" ;;
  esac
  vm_wait_ready
  bridge::start
}
