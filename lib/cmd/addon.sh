# shellcheck shell=bash
# omarig addon (OMARIG-66): add-ons that forward a port to the host, listed and
# switched by name. Each is an opt-in exception to "no extra port forwards"
# (A5); the first one is the OpenRig web UI (web-ui = UI_PORT_FORWARD). The
# table is in lib/py/config_edit.py; switching is `config set` (A34). addon
# runs before load_config, like config.

# Prints every add-on with its state and description.
# Globals:
#   CONFIG_FILE and the settings (set by config::get)
# Outputs:
#   Its result to stdout.
addon::list() {
  local n s rest v
  while read -r n s rest; do
    v=$(config::get "${s}")
    printf '%-8s %-3s %s\n' "${n}" "${v}" "${rest}"
  done <<<"$(addon::table)"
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
                     switch one. First one: web-ui (the OpenRig web UI)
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
