# shellcheck shell=bash
# omarig rig: OpenRig's rig CLI in the VM.

# Runs OpenRig's rig CLI in the VM with the arguments unchanged.
cmd_rig() {
  require_running
  [ $# -gt 0 ] || set -- --help
  vm_exec rig "$@"
}
