# shellcheck shell=bash
# The keyboard menu's actions: confirm, run a command, run one in a new window.

# Prints an entry's command: as it is, or for an add-on that is off its command
# without a seat, which then names how to turn the add-on on (OMARIG-67).
# Globals:
#   DIFF_PORT_FORWARD (read)
# Arguments:
#   $1: the entry's command
# Outputs:
#   Its result to stdout.
menu::addon_args() {
  if [[ "$1" = "diff <seat>" ]] && [[ "${DIFF_PORT_FORWARD}" != on ]]; then
    printf '%s\n' diff
  else
    printf '%s\n' "$1"
  fi
}

# Asks a yes/no question with one key; anything but y means no.
# Globals:
#   KEY (read)
# Arguments:
#   $1: the question
# Outputs:
#   Its result to stdout.
# Returns:
#   0 on success, 1 otherwise.
menu::confirm() {
  printf '\n %s [y/N] ' "$1"
  menu::key || return 1
  printf '\n'
  [[ "${KEY}" = y ]]
}

# Runs omarig with the arguments (several commands joined by &&), by the entry's
# run mode.
# Globals:
#   MENU_POPUP, REPO_ROOT (read)
#   MENU_QUIT (changed)
# Arguments:
#   $1: the mode
#   $2: the rest
# Outputs:
#   Its result to stdout.
menu::run() {
  local mode=$1 rest=$2 part rc=0
  menu::restore_terminal
  [[ -t 1 ]] && printf '\033[H\033[2J'
  if [[ "${mode}" = take ]]; then
    set -f
    # shellcheck disable=SC2086 # unquoted on purpose: the words of one validated command line
    set -- ${rest}
    set +f
    if [[ "${MENU_POPUP}" = 1 ]] \
      && command -v omarchy-launch-tui >/dev/null 2>&1; then
      # The command gets a normal terminal window of its own (not the floating
      # menu's app id). The launcher stays in the foreground until that window
      # is closed, so it is detached (setsid -f) and ignores the hangup that
      # comes when the menu's window closes right after. An error stays readable
      # until a key is pressed.
      # shellcheck disable=SC2016 # single quotes on purpose: the new terminal's bash expands this
      (
        trap '' HUP
        # long-line: one quoted bash program
        setsid -f omarchy-launch-tui --app-id=org.omarchy.omarig bash -c '"$@" || { echo; read -rsn1 -p "Press any key to close "; }' _ "${REPO_ROOT}/bin/omarig" --vm "${VM_NAME}" "$@" </dev/null >/dev/null 2>&1
      )
      MENU_QUIT=1
      return 0
    fi
    exec "${REPO_ROOT}/bin/omarig" --vm "${VM_NAME}" "$@"
  fi
  while [[ -n "${rest}" ]] && [[ "${rc}" -eq 0 ]]; do
    case ${rest} in *" && "*)
      part=${rest%% && *}
      rest=${rest#* && }
      ;;
    *)
      part=${rest}
      rest=""
      ;;
    esac
    menu::run_one "${part}" || rc=$?
  done
  if [[ "${mode}" = close ]] && [[ "${rc}" -eq 0 ]]; then
    MENU_QUIT=1
    return 0
  fi
  printf '\n Press any key to return to the menu '
  # shellcheck disable=SC2034 # read in menu.sh
  menu::key || MENU_QUIT=1
  [[ -t 1 ]] && printf '\033[?25l'
  return 0
}

# Runs one omarig command line (words split on spaces); without a terminal on
# stdin it gets none.
# Globals:
#   REPO_ROOT (read)
# Arguments:
#   $1: one omarig command line, its words split on spaces
menu::run_one() {
  set -f
  # shellcheck disable=SC2086 # unquoted on purpose: the words of one validated command line
  set -- $1
  set +f
  if [[ -t 0 ]]; then
    "${REPO_ROOT}/bin/omarig" --vm "${VM_NAME}" "$@"
  else
    "${REPO_ROOT}/bin/omarig" --vm "${VM_NAME}" "$@" </dev/null
  fi
}

# Replaces the menu with another VM's menu (key V): this checkout's bin/omarig
# with --vm <name>, or an old second checkout's bin/omarig. The arguments stay
# separate, never split into words like a table command (A29).
# Globals:
#   MENU_POPUP (read)
# Arguments:
#   $@: the command: a bin/omarig checked by lib/py/other_vms.py, and
#     --vm <name> (valid_vm_name) for a VM of this checkout
menu::run_vm() {
  menu::restore_terminal
  [[ -t 1 ]] && printf '\033[H\033[2J'
  [[ "${MENU_POPUP}" != 1 ]] || exec "$@" menu --popup
  exec "$@" menu
}
