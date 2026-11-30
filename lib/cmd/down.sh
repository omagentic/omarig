# shellcheck shell=bash
# omarig down.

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
