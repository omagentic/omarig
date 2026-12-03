# shellcheck shell=bash
# omarig vm: the VMs of this checkout (add, list, remove). The commands are in
# vm-add.sh, vm-list.sh and vm-remove.sh.

# Prints vm's entry in omarig --help (help::usage puts it under its group's
# heading).
# Outputs:
#   Its result to stdout.
vm::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  vm add <name> [--rigs-repo <url>] [--ui-port <port>] [--memory <size>] [--cpus <n>]
                     Add a VM to this checkout: writes its settings file with a free port and
                     a size that fits the host, runs setup for it, prints the next steps
  vm list            Every omarig VM of this host: name, state, port, where its settings are
  vm remove <name>   Delete a VM like self-destroy (after confirmation), and its settings file
                     and SSH config; not the default VM
EOF
  printf '%s' "${text}"
}

# Runs vm add, list or remove; these act on the whole checkout, not on a VM
# chosen with --vm.
# Globals:
#   DEFAULT_VM, SELECTED_VM (read)
# Arguments:
#   $1: add, list or remove; the rest goes to it
# Outputs:
#   The error it stops with to stderr.
vm::main() {
  [[ -z "${SELECTED_VM}" ]] || [[ "${SELECTED_VM}" = "${DEFAULT_VM}" ]] \
    || die "omarig vm is for all VMs of this checkout: leave out --vm"
  local sub=${1:-}
  [[ $# -gt 0 ]] && shift
  case ${sub} in
    add) vm::add "$@" ;;
    list)
      [[ $# -eq 0 ]] || die "Usage: omarig vm list"
      vm::list
      ;;
    remove)
      [[ $# -eq 1 ]] || die "Usage: omarig vm remove <name>"
      vm::remove "$1"
      ;;
    *) die "Usage: omarig vm add|list|remove (omarig --help)" ;;
  esac
}
