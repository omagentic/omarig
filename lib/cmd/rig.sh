# shellcheck shell=bash
# omarig rig: OpenRig's rig CLI in the VM.

# Prints rig's entry in omarig --help (help::usage puts it under its
# group's heading).
# Outputs:
#   Its result to stdout.
rig::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  rig <args…>        Run OpenRig's rig CLI in the VM, e.g. omarig rig ps --nodes,
                     omarig rig send <seat@rig> "…", omarig rig capture <seat@rig>
EOF
  printf '%s' "${text}"
}

# Runs OpenRig's rig CLI in the VM with the arguments unchanged.
# Arguments:
#   $#: the number of arguments is checked
rig::main() {
  require_running
  [[ $# -gt 0 ]] || set -- --help
  vm_exec rig "$@"
}
