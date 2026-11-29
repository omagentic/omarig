# shellcheck shell=bash
# omarig menu: the keyboard menu, its table and its loop.
# shellcheck disable=SC2034 # for the whole file: globals the other menu modules read

# The key that goes back one page (Backspace or a lone Esc).
KEY_BACK=back

# Opens the keyboard menu: one key per command, pickers for rigs and seats.
cmd_menu() {
  local page=main
  MENU_POPUP=0
  while [ $# -gt 0 ]; do
    case $1 in
      --page) [ $# -ge 2 ] || die "Usage: omarig menu [--page <key>] [--popup]"; page=$2; shift ;;
      --popup) MENU_POPUP=1 ;;
      *) die "Usage: omarig menu [--page <key>] [--popup]" ;;
    esac
    shift
  done
  menu_load_table
  menu_page_exists "$page" || page=main
  status_probe
  MENU_STATE=$PROBE_STATE MENU_RIGS=$PROBE_RIGS
  [ "$MENU_STATE" != missing ] || page=main
  menu_start_terminal
  menu_loop "$page"
}

# Reads the entry table once into parallel arrays.
menu_load_table() {
  M_PAGE=() M_KEY=() M_LABEL=() M_MODE=() M_CONF=() M_ARGS=()
  local p k l m c a
  while IFS='|' read -r p k l m c a; do
    [ -n "$p" ] || continue
    M_PAGE[${#M_PAGE[@]}]=$p; M_KEY[${#M_KEY[@]}]=$k; M_LABEL[${#M_LABEL[@]}]=$l
    M_MODE[${#M_MODE[@]}]=$m; M_CONF[${#M_CONF[@]}]=$c; M_ARGS[${#M_ARGS[@]}]=$a
  done <<'TABLE'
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
t|r|All rigs|show||rig ps
t|n|A rig's agents|show||rig ps --nodes --rig <rig>
t|p|A team side by side|close||open <rig> --panes
t|w|Watch an agent (read-only)|close||open <seat> --read-only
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
v|c|VS Code|take||editor
v|z|Zed|take||editor zed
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

# Succeeds if the table has a page with this key (main or a category).
menu_page_exists() {
  local i=0
  [ "$1" = main ] && return 0
  while [ "$i" -lt "${#M_PAGE[@]}" ]; do
    [ "${M_PAGE[$i]}" = main ] && [ "${M_MODE[$i]}" = page ] && [ "${M_ARGS[$i]}" = "$1" ] && return 0
    i=$((i + 1))
  done
  return 1
}

# Sets up colors and hides the cursor when stdout is a terminal; restores it on every exit path.
menu_start_terminal() {
  C_B="" C_D="" C_0=""
  [ -t 1 ] || return 0
  C_B=$(tput bold 2>/dev/null || true)
  C_D=$(tput dim 2>/dev/null || true)
  C_0=$(tput sgr0 2>/dev/null || true)
  trap 'menu_restore_terminal' EXIT
  trap 'exit 130' INT TERM
  printf '\033[?25l'
}

# Draws a page, reads one key and acts on it until the user quits.
menu_loop() {
  local page=$1
  MENU_NEXT="" MENU_QUIT=0
  while :; do
    menu_draw "$page"
    menu_key || return 0
    case $KEY in
      "") ;;
      q) return 0 ;;
      '?') menu_help ;;
      "$KEY_BACK") page=main ;;
      *)
        if menu_dispatch "$page" "$KEY"; then
          [ -z "$MENU_NEXT" ] || { page=$MENU_NEXT; MENU_NEXT=""; }
          [ "$MENU_QUIT" != 1 ] || return 0
        elif [ "$KEY" = h ] && [ "$page" != main ]; then page=main
        elif [ -t 1 ]; then printf '\a'; fi ;;
    esac
  done
}

# Shows the cursor again.
menu_restore_terminal() {
  [ -t 1 ] && printf '\033[?25h'
  return 0
}

# Runs the entry with this key on this page; fails if there is none.
menu_dispatch() {
  local i=0 args name conf
  while [ "$i" -lt "${#M_PAGE[@]}" ]; do
    if [ "${M_PAGE[$i]}" = "$1" ] && [ "${M_KEY[$i]}" = "$2" ] && [ "${M_MODE[$i]}" != section ] && menu_visible "$i"; then
      if [ "${M_MODE[$i]}" = page ]; then MENU_NEXT=${M_ARGS[$i]}; return 0; fi
      args=${M_ARGS[$i]}
      name=""
      case $args in *"<seat>"*) menu_pick_seat || return 0; args=${args//<seat>/$PICKED}; name=$PICKED ;; esac
      case $args in *"<rig>"*) menu_pick_rig "Which team?" || return 0; args=${args//<rig>/$PICKED}; name=$PICKED ;; esac
      conf=${M_CONF[$i]}
      if [ -n "$conf" ] && ! menu_confirm "${conf/@/$name}"; then return 0; fi
      menu_run "${M_MODE[$i]}" "$args"
      return 0
    fi
    i=$((i + 1))
  done
  return 1
}
