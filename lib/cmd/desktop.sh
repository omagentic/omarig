# shellcheck shell=bash
# omarig hotkey and bar-icon: the menu's hotkey and the bar icon on the desktop.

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
  export VM_NAME OMARIG_MENU_KEY
  for target in $(if [[ "${what}" = desktop ]]; then
    echo hotkey bar-icon
  else echo "${what}"; fi); do
    "${REPO_ROOT}/host/desktop.sh" "${target}" "$1" || exit $?
  done
}
