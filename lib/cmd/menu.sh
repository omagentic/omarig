# shellcheck shell=bash
# omarig menu: the keyboard menu, its table and its loop.

# Reads the entry table (menu::table) once into parallel arrays.
# Globals:
#   M_ARGS, M_CONF, M_KEY, M_LABEL, M_MODE, M_PAGE (changed)
menu::load_table() {
  M_PAGE=() M_KEY=() M_LABEL=() M_MODE=() M_CONF=() M_ARGS=()
  local p k l m c a
  while IFS='|' read -r p k l m c a; do
    [[ -n "${p}" ]] || continue
    M_PAGE[${#M_PAGE[@]}]=${p}
    M_KEY[${#M_KEY[@]}]=${k}
    M_LABEL[${#M_LABEL[@]}]=${l}
    M_MODE[${#M_MODE[@]}]=${m}
    M_CONF[${#M_CONF[@]}]=${c}
    M_ARGS[${#M_ARGS[@]}]=${a}
  done <<<"$(menu::table)"
}

# Succeeds if the table has a page with this key (main or a category).
# Globals:
#   M_ARGS, M_MODE, M_PAGE (read)
# Arguments:
#   $1: the page's key
# Returns:
#   0 if the table has a page with this key (main or a category), 1 otherwise.
menu::page_exists() {
  local i=0
  [[ "$1" = main ]] && return 0
  while [[ "${i}" -lt "${#M_PAGE[@]}" ]]; do
    [[ "${M_PAGE[${i}]}" = main ]] && [[ "${M_MODE[${i}]}" = page ]] \
      && [[ "${M_ARGS[${i}]}" = "$1" ]] && return 0
    i=$((i + 1))
  done
  return 1
}

# Sets up colors and hides the cursor when stdout is a terminal; restores it on
# every exit path.
# Globals:
#   C_0, C_B, C_D (changed)
# Outputs:
#   Its result to stdout.
# Returns:
#   0 on success, else the status of the step that failed.
menu::start_terminal() {
  C_B="" C_D="" C_0=""
  [[ -t 1 ]] || return 0
  # shellcheck disable=SC2034 # read in menu-view.sh and menu-actions.sh
  C_B=$(tput bold 2>/dev/null || true)
  # shellcheck disable=SC2034 # read in menu-view.sh and menu-actions.sh
  C_D=$(tput dim 2>/dev/null || true)
  # shellcheck disable=SC2034 # read in menu-view.sh and menu-actions.sh
  C_0=$(tput sgr0 2>/dev/null || true)
  trap 'menu::restore_terminal' EXIT
  trap 'exit 130' INT TERM
  printf '\033[?25l'
}

# Draws a page, reads one key and acts on it until the user quits.
# Globals:
#   KEY, KEY_BACK, MENU_QUIT (read)
#   MENU_NEXT (changed)
# Arguments:
#   $1: the page
# Outputs:
#   Its result to stdout.
# Returns:
#   0 on success, else the status of the step that failed.
menu::loop() {
  local page=$1
  MENU_NEXT="" MENU_QUIT=0
  while :; do
    menu::draw "${page}"
    menu::key || return 0
    case ${KEY} in
      "") ;;
      q) return 0 ;;
      '?') menu::help_page ;;
      "${KEY_BACK}") page=main ;;
      *)
        if menu::dispatch "${page}" "${KEY}"; then
          [[ -z "${MENU_NEXT}" ]] || {
            page=${MENU_NEXT}
            MENU_NEXT=""
          }
          [[ "${MENU_QUIT}" != 1 ]] || return 0
        elif [[ "${KEY}" = h ]] && [[ "${page}" != main ]]; then
          page=main
        elif [[ -t 1 ]]; then printf '\a'; fi
        ;;
    esac
  done
}

# Prints the menu's entries, one per line: page|key|label|mode|confirm|args.
# Over 40 lines on purpose: it is data, one line per entry, with no logic.
# Outputs:
#   Its result to stdout.
menu::table() {
  cat <<'TABLE'
main||Work with teams|section||
main|o|Open a team in herdr-app|close||open <rig>
main|a|Attach one agent in this terminal|take||attach <seat>
main|d|Dashboard|take||dashboard
main|w|Web UI in the browser|close||ui
main|s|Status|show||status
main||Start and stop|section||
main|u|Start the teams|show||rigs up
main|p|Fetch the team rigs repo, start|show||rigs pull && rigs up
main|x|Stop a team|show|Stop @?|rig down <rig>
main||More|section||
main|t|Teams and agents …|page||t
main|g|Sign-in and git …|page||g
main|v|VM …|page||v
main|m|omarig itself …|page||m
main|l|Logs and checks …|page||l
main||Other VMs|section||
main|V|Menu of another VM …|vms||
t|r|All rigs|show||rig ps
t|n|A rig's agents|show||rig ps --nodes --rig <rig>
t|p|A team side by side|close||open <rig> --panes
t|w|Watch an agent (read-only)|close||open <seat> --read-only
t|d|An agent's changes in the browser|show||diff <seat>
t|f|Send a file to a team|take||put
t|e|Start and open the example team|close||rigs up --example && open example-team
t|s|Snapshot a rig|show||rig snapshot <rig>
t|b|Back to the last state of a rig|show||rig up <rig> --existing
g|l|Sign in to Claude Code|take||login
g|t|Sign in with a token|take||login --token
g|s|Sign-in status|show||login --status
g|h|GitHub account of the agents|take||forge-login github
g|g|GitLab account of the agents|take||forge-login gitlab
g|a|Which accounts|show||forge-login --status
g|k|Secrets in the VM (names)|show||secret list
v|u|Start the VM|show||up
v|d|Stop the VM|show|Stop the VM?|down
v|s|Shell in the VM|take||shell
v|a|Admin shell|take||shell --admin
v|c|VS Code|show||editor
v|z|Zed|show||editor zed
m|s|Setup, re-provision the VM|take||setup
m|u|Update omarig|take||self-update
m|c|Check everything|show||doctor
m|X|Delete the VM|take||self-destroy
l|c|Check everything|show||doctor
l|l|Daemon log, follow|take||logs -f
l|j|Daemon journal|show||logs --journal
l|b|Bridge state|show||bridge status
l|k|Daemon dead? Recovery verdict|show||rig crash-cart
TABLE
}

# Shows the cursor again.
# Outputs:
#   Its result to stdout.
menu::restore_terminal() {
  [[ -t 1 ]] && printf '\033[?25h'
  return 0
}

# Runs the entry with this key on this page; fails if there is none.
# Globals:
#   M_ARGS, M_CONF, M_KEY, M_MODE, M_PAGE (read)
#   PICKED (read; changed for a digits-only team in open)
#   MENU_NEXT (changed)
# Arguments:
#   $1: the page
#   $2: the key
# Returns:
#   0 on success, 1 otherwise.
menu::dispatch() {
  local i=0 args name conf
  while [[ "${i}" -lt "${#M_PAGE[@]}" ]]; do
    if [[ "${M_PAGE[${i}]}" = "$1" ]] && [[ "${M_KEY[${i}]}" = "$2" ]] \
      && [[ "${M_MODE[${i}]}" != section ]] && menu::visible "${i}"; then
      case ${M_MODE[${i}]} in
        page)
          MENU_NEXT=${M_ARGS[${i}]}
          return 0
          ;;
        vms)
          menu::open_vm
          return 0
          ;;
      esac
      args=$(menu::addon_args "${M_ARGS[${i}]}")
      name=""
      case ${args} in *"<seat>"*)
        menu::pick_seat || return 0
        args=${args//<seat>/${PICKED}}
        name=${PICKED}
        ;;
      esac
      case ${args} in *"<rig>"*)
        menu::pick_rig "Which team?" || return 0
        name=${PICKED}
        case ${args} in open\ *) menu::open_arg ;; esac
        args=${args//<rig>/${PICKED}}
        ;;
      esac
      conf=${M_CONF[${i}]}
      if [[ -n "${conf}" ]] && ! menu::confirm "${conf/@/${name}}"; then
        return 0
      fi
      menu::run "${M_MODE[${i}]}" "${args}"
      return 0
    fi
    i=$((i + 1))
  done
  return 1
}

# Prints menu's entry in omarig --help (help::usage puts it under its
# group's heading).
# Outputs:
#   Its result to stdout.
menu::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  menu [--page <key>] [--popup]
                     Every command on one key, with pickers for teams and agents; ? lists
                     the keys. --page v opens the VM page. --popup: commands that need a
                     terminal (attach, shell, login, …) open in a new terminal window (Omarchy). On Omarchy, setup offers the
                     hotkey Super+Alt+O and a bar icon (OMARIG_MENU_KEY). With several VMs it
                     lists the others; V opens another VM's menu.
EOF
  printf '%s' "${text}"
}

# Opens the keyboard menu: one key per command, pickers for rigs and seats.
# Globals:
#   MENU_POPUP (changed; menu::load_vms sets MENU_STATE and the other VMs)
# Arguments:
#   $1: --page or --popup
#   $2: the page
# Outputs:
#   The error it stops with to stderr.
menu::main() {
  local page=main
  MENU_POPUP=0
  while [[ $# -gt 0 ]]; do
    # shellcheck disable=SC2034 # MENU_POPUP is read in menu-actions.sh
    case $1 in
      --page)
        [[ $# -ge 2 ]] || die "Usage: omarig menu [--page <key>] [--popup]"
        page=$2
        shift
        ;;
      --popup) MENU_POPUP=1 ;;
      *) die "Usage: omarig menu [--page <key>] [--popup]" ;;
    esac
    shift
  done
  menu::load_table
  menu::page_exists "${page}" || page=main
  # No ssh before the first page, and one limactl call for all VMs: it says
  # whether this VM and the others run. How many rigs run is status's (key s).
  menu::load_vms
  [[ "${MENU_STATE}" != missing ]] || page=main
  menu::start_terminal
  menu::loop "${page}"
}
