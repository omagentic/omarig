# shellcheck shell=bash
# omarig addon (OMARIG-66): add-ons that forward a port to the host, listed and
# switched by name. Each is an opt-in exception to "no extra port forwards"
# (A5); the first one is the OpenRig web UI (web-ui = UI_PORT_FORWARD). The
# table is in lib/py/config_edit.py; switching is `config set` (A34). addon
# runs before load_config, like config.

# Prints every add-on with its state and description. A setting that Lima has
# not applied yet (setup has not restarted the VM) says so and names the
# command that finishes it (A5, OMARIG-92).
# Globals:
#   CONFIG_FILE and the settings (set by config::get); VM_NAME, DEFAULT_VM
#   (set here, for omarig_cmd and addon_forward_state)
# Outputs:
#   Its result to stdout.
addon::list() {
  local n s rest v state pending=""
  # shellcheck disable=SC2034 # read by addon_forward_state
  VM_NAME=$(config::get VM_NAME)
  # shellcheck disable=SC2034 # read by omarig_cmd
  DEFAULT_VM=$(config::get DEFAULT_VM)
  # shellcheck disable=SC2034 # read by addon::host_port
  UI_HOST_PORT=$(config::get UI_HOST_PORT)
  # shellcheck disable=SC2034 # read by addon::host_port and addon_forward_state
  DIFF_HOST_PORT=$(config::get DIFF_HOST_PORT)
  while read -r n s rest; do
    v=$(config::get "${s}")
    state=$(addon_forward_state "$(addon::guest_port "${n}")" \
      "$(addon::host_port "${n}")" "${v}")
    case ${state} in
      leaving)
        v="off (still forwarded until setup restarts the VM)"
        pending=1
        ;;
      arriving)
        v="on (not forwarded until setup restarts the VM)"
        pending=1
        ;;
    esac
    printf '%-8s %-3s %s\n' "${n}" "${v}" "${rest}"
  done <<<"$(addon::table)"
  [[ -z "${pending}" ]] \
    || echo "Finish it: $(omarig_cmd) setup (it asks before restarting;" \
      "--yes restarts without asking)"
  return 0
}

# Switches one add-on on or off through the `config set` path (A34), so the
# value is checked the same way and the next step is named.
# Globals:
#   CONFIG_FILE, VM_NAME (changed or read by config::set)
# Arguments:
#   $1: the add-on's name
#   $2: on or off
# Outputs:
#   Its result to stdout; the error it stops with to stderr.
addon::switch() {
  local setting
  setting=$(addon::setting "$1")
  config::set "${setting}" "$2"
}

# Prints an add-on's guest port, the one Lima forwards to the host; nothing
# for an unknown add-on.
# Arguments:
#   $1: the add-on's name
# Outputs:
#   Its result to stdout.
addon::guest_port() {
  case $1 in
    web-ui) printf '%s' "${UI_PORT}" ;;
    diff) printf '%s' "${DIFF_PORT}" ;;
  esac
}

# Prints an add-on's host port (the port on this computer it is forwarded to);
# nothing for an unknown add-on.
# Arguments:
#   $1: the add-on's name
# Outputs:
#   Its result to stdout.
addon::host_port() {
  case $1 in
    web-ui) printf '%s' "${UI_HOST_PORT}" ;;
    diff) printf '%s' "${DIFF_HOST_PORT}" ;;
  esac
}

# Prints the known add-ons, one per line: name, setting, description.
# Globals:
#   REPO_ROOT (read)
# Outputs:
#   Its result to stdout.
addon::table() {
  python3 -I "${REPO_ROOT}/lib/py/config_edit.py" addons
}

# Prints a known add-on's setting, or stops with the valid names. The name
# given is not echoed (as config::known).
# Arguments:
#   $1: the add-on's name
# Outputs:
#   Its result to stdout; the error it stops with to stderr.
addon::setting() {
  local n s rest names=""
  while read -r n s rest; do
    if [[ "${n}" = "$1" ]]; then
      printf '%s\n' "${s}"
      return 0
    fi
    names="${names:+${names}, }${n}"
  done <<<"$(addon::table)"
  die "unknown add-on; known: ${names} (omarig addon list)"
}

# Prints addon's entry in omarig --help (help::usage puts it under Setup).
# Outputs:
#   Its result to stdout.
addon::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  addon list|enable|disable <name>
                     List the add-ons that forward a port to the host, or
                     switch one: web-ui (the OpenRig web UI) or diff (a
                     seat's changes in the browser)
EOF
  printf '%s' "${text}"
}

# Runs `omarig addon list`, `enable <name>` or `disable <name>`; other
# arguments stop with the usage.
# Arguments:
#   $1: the subcommand
#   $@: its arguments (after shift)
# Outputs:
#   Its result to stdout; the error it stops with to stderr.
addon::main() {
  local cmd=${1:-}
  [[ $# -gt 0 ]] && shift
  case ${cmd}:$# in
    list:0) addon::list ;;
    enable:1) addon::switch "$1" on ;;
    disable:1) addon::switch "$1" off ;;
    *) die "Usage: omarig [--vm <vm>] addon list | enable <name> |" \
      "disable <name>" ;;
  esac
}
