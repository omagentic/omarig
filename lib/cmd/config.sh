# shellcheck shell=bash
# omarig config: finds, reads and changes a VM's settings (OMARIG-44). The
# file is chosen as for every command (config::choose). `set` checks the value
# before the file changes (write_setting, A34). config runs before
# load_config, so a wrong value in the file doesn't stop path or set.

# Stops unless $1 is a known setting. A pin or an unknown name stops with the
# one line that says where to look.
# Arguments:
#   $1: the setting's name
# Outputs:
#   The error it stops with to stderr.
# Returns:
#   0 if the name is known.
config::known() {
  local n
  while read -r n; do
    [[ "${n}" != "$1" ]] || return 0
  done <<<"$(config::names)"
  die "unknown setting; omarig config list shows them (pins are in" \
    "versions.env)"
}

# Prints one setting's value as omarig uses it: the file's, else the default. A
# wrong value is printed too: reading is never refused.
# Globals:
#   CONFIG_FILE and the settings (set by config::read and ::defaults)
# Arguments:
#   $1: the setting's name (known)
# Outputs:
#   Its result to stdout.
config::get() {
  config::read
  config::defaults
  printf '%s\n' "${!1}"
}

# Prints every known setting with its value, marked # file when the settings
# file sets it and # default otherwise.
# Globals:
#   CONFIG_FILE and the settings (set by config::read and ::defaults)
# Outputs:
#   Its result to stdout.
config::list() {
  local n from="" src
  config::read
  while read -r n; do
    [[ -z "${!n:-}" ]] || from="${from} ${n} "
  done <<<"$(config::names)"
  config::defaults
  printf '%s\n' \
    "# No secrets: tokens use omarig secret set, forge-login or git-token."
  while read -r n; do
    case " ${from} " in
      *" ${n} "*) src="file" ;;
      *) src="default" ;;
    esac
    printf '%s="%s"  # %s\n' "${n}" "${!n}" "${src}"
  done <<<"$(config::names)"
}

# Writes one setting and says what changed, with the next step. An unchanged
# value says so and writes nothing.
# Globals:
#   CONFIG_FILE, VM_NAME (changed or read)
# Arguments:
#   $1: the setting's name
#   $2: the value
# Outputs:
#   Its result to stdout; the error it stops with to stderr.
config::set() {
  local out state word
  config::choose
  out=$(write_setting "$1" "$2")
  read -r state word <<<"${out}"
  case ${state} in
    unchanged)
      printf '%s is already %s in %s; nothing changed.\n' \
        "$1" "$2" "${CONFIG_FILE}"
      ;;
    *)
      printf '%s is now %s in %s.\n' "$1" "$2" "${CONFIG_FILE}"
      config::next_step "${word}"
      ;;
  esac
}

# Prints the known setting names, one per line (lib/py/config_edit.py).
# Globals:
#   REPO_ROOT (read)
# Outputs:
#   Its result to stdout.
config::names() {
  python3 -I "${REPO_ROOT}/lib/py/config_edit.py" names
}

# Prints the sentence after a setting's result, for the word config_edit.py
# gave.
# Globals:
#   VM_NAME (read)
# Arguments:
#   $1: the next-step word (rigs, restart, setup, new or host)
# Outputs:
#   Its result to stdout.
config::next_step() {
  local c
  c=$(omarig_cmd)
  case $1 in
    rigs)
      printf 'Next: %s setup, then %s rigs pull\n' "${c}" "${c}"
      ;;
    restart)
      printf 'Next: %s setup (it restarts the VM; it asks first)\n' "${c}"
      ;;
    setup) printf 'Next: %s setup\n' "${c}" ;;
    new)
      printf '%s\n' \
        'Only a VM created afterwards uses it; this VM keeps its disk.'
      ;;
    host) printf 'Takes effect with the next omarig command.\n' ;;
  esac
}

# Prints config's entry in omarig --help (help::usage puts it under Setup).
# Outputs:
#   Its result to stdout.
config::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  config path|get|set|list
                     Find, read or change a VM's settings; no secrets here.
                     set checks a value first, then names the next step.
EOF
  printf '%s' "${text}"
}

# Runs `omarig config path|get|set|list`; other arguments stop with the usage.
# Globals:
#   CONFIG_FILE and the settings (changed)
# Arguments:
#   $1: the subcommand
#   $@: its arguments (after shift)
# Outputs:
#   Its result to stdout; the error it stops with to stderr.
config::main() {
  local cmd=${1:-} usage
  usage="Usage: omarig [--vm <vm>] config path | get <NAME> |"
  usage="${usage} set <NAME> <value> | list"
  [[ $# -gt 0 ]] && shift
  case ${cmd}:$# in
    path:0)
      config::choose
      printf '%s\n' "${CONFIG_FILE}"
      ;;
    get:1)
      config::known "$1"
      config::get "$1"
      ;;
    list:0) config::list ;;
    set:2) config::set "$1" "$2" ;;
    *) die "${usage}" ;;
  esac
}
