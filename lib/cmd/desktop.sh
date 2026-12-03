# shellcheck shell=bash
# omarig hotkey and bar-icon: the menu's hotkey and the bar icon on the desktop.

# Prints the entries of hotkey, bar-icon and desktop in omarig --help
# (help::usage puts them under their group's heading).
# Outputs:
#   Its result to stdout.
desktop::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  hotkey add|remove  Add or remove the hotkey for the menu (OMARIG_MENU_KEY); looks at the
                     desktop it runs on and changes only what omarig added
  bar-icon add|remove
                     Add or remove the bar icon (VM state, opens the menu), same rules
  desktop add|remove Both of them in one go (and nothing else). Only the default VM (VM_NAME
                     in config.env) has them; its menu lists the other VMs
EOF
  printf '%s' "${text}"
}

# Adds or removes the menu's hotkey, the bar icon, or both (desktop) on the
# desktop this runs on.
# Globals:
#   REPO_ROOT (read)
# Arguments:
#   $1: hotkey, bar-icon or desktop (the command)
#   $2: add or remove
# Outputs:
#   The error it stops with to stderr.
desktop::main() {
  local what=$1 target
  shift
  case ${1:-} in
    add | remove) ;;
    *) die "Usage: omarig ${what} add|remove" ;;
  esac
  [[ $# -eq 1 ]] || die "Usage: omarig ${what} add|remove"
  export_desktop_env
  for target in $(if [[ "${what}" = desktop ]]; then
    echo hotkey bar-icon
  else echo "${what}"; fi); do
    "${REPO_ROOT}/host/desktop.sh" "${target}" "$1" || exit $?
  done
}
