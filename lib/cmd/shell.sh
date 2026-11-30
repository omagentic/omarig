# shellcheck shell=bash
# omarig shell.

# Opens a shell in the VM as the agent user (or the admin with --admin), or runs
# a command there.
# Globals:
#   VM_NAME (read)
# Arguments:
#   $1: --admin for the admin shell (optional)
#   $@: a command to run in the VM instead of a shell (optional)
# Outputs:
#   Warnings to stderr.
shell::main() {
  if [[ "${1:-}" = --admin ]]; then
    shift
    require_running
    warn "Admin shell with sudo (Lima's default user). Seats never run as" \
      "this user."
    exec limactl shell "${VM_NAME}" "$@"
  fi
  require_running
  if [[ $# -eq 0 ]]; then vm_ssh_t; else vm_ssh_t "$@"; fi
}
