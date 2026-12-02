# shellcheck shell=bash
# The keyboard menu's actions and pickers for rigs and seats.

# VM-side snippets of the menu's pickers.
read -r -d '' MENU_RIGS_PY <<'PY' || true
import json, sys
for r in json.load(sys.stdin):
    print(r["name"], r.get("runningCount", 0), r.get("nodeCount", 0), sep="\t")
PY
readonly MENU_RIGS_PY
read -r -d '' MENU_SEATS_PY <<'PY' || true
import json, sys
for e in json.load(sys.stdin).get("entries", []):
    print(e["canonicalSessionName"])
PY
readonly MENU_SEATS_PY

# Picks a rig, then one of its seats, and sets PICKED to <seat>@<rig>.
# Globals:
#   PICKED (read)
# Returns:
#   0 on success, 1 otherwise.
menu::pick_seat() {
  menu::pick_rig "Which team?" || return 1
  menu::load_seats "${PICKED}"
  menu::pick "Which agent?" seats
}

# Picks a rig and sets PICKED; fails if the user goes back or there is no rig.
# Arguments:
#   $1: passed to menu::load_rigs
menu::pick_rig() {
  menu::load_rigs
  menu::pick "$1" rigs
}

# Loads the seats of one rig into PICK_NAME as <seat>@<rig>; names from the VM
# are validated (A21, docs/security.md#attack-patterns).
# Globals:
#   MENU_SEATS_PY (read)
#   PICK_INFO, PICK_NAME (changed)
# Arguments:
#   $1: seat
menu::load_seats() {
  PICK_NAME=() PICK_INFO=()
  local out seat
  out=$(menu::vm_query "${MENU_SEATS_PY}" \
    "rig ps --nodes --rig '$1' --json --fields canonicalSessionName") || out=""
  while IFS= read -r seat; do
    valid_seat "${seat}" || continue
    [[ "${seat#*@}" = "$1" ]] || continue
    PICK_NAME[${#PICK_NAME[@]}]=${seat}
    PICK_INFO[${#PICK_INFO[@]}]=""
  done <<<"${out}"
}

# Shows PICK_NAME as a numbered list, nine per page, and sets PICKED; fails on
# back.
# Globals:
#   KEY, KEY_BACK, PICK_NAME (read)
#   MENU_QUIT, PICKED (changed)
# Arguments:
#   $1: the title
#   $2: what the list holds (for the message when it is empty)
# Outputs:
#   Its result to stdout.
# Returns:
#   0 on success, 1 otherwise.
menu::pick() {
  local title=$1 n=${#PICK_NAME[@]} pg=0 from to
  if [[ "${n}" -eq 0 ]]; then
    [[ -t 1 ]] && printf '\033[H\033[2J'
    # long-line: printf's format string is one argument
    printf '\n No %s found. Are the teams running? (omarig rigs up)\n\n Press any key to go back ' "$2"
    menu::key || true
    return 1
  fi
  if [[ "${n}" -eq 1 ]]; then
    PICKED=${PICK_NAME[0]}
    return 0
  fi
  while :; do
    from=$((pg * 9))
    to=$((from + 9))
    [[ "${to}" -le "${n}" ]] || to=${n}
    menu::pick_page "${title}" "${from}" "${to}" "${n}"
    menu::key || return 1
    case ${KEY} in
      "${KEY_BACK}") return 1 ;;
      q)
        MENU_QUIT=1
        return 1
        ;;
      ']') [[ "${to}" -ge "${n}" ]] || pg=$((pg + 1)) ;;
      '[') [[ "${pg}" -eq 0 ]] || pg=$((pg - 1)) ;;
      [1-9]) if [[ $((from + KEY - 1)) -lt "${to}" ]]; then
        PICKED=${PICK_NAME[$((from + KEY - 1))]}
        return 0
      fi ;;
    esac
  done
}

# Loads the VM's rigs into PICK_NAME and PICK_INFO, the kernel last. The names
# come from the VM and are untrusted: only plain names are kept. A21
# (docs/security.md#attack-patterns).
# Globals:
#   MENU_NAME_RE, MENU_RIGS_PY (read)
#   PICK_INFO, PICK_NAME (changed)
# Outputs:
#   Progress lines and text to stdout.
menu::load_rigs() {
  PICK_NAME=() PICK_INFO=()
  local out name run total info
  out=$(menu::vm_query "${MENU_RIGS_PY}" "rig ps --json") || out=""
  while IFS=$'\t' read -r name run total; do
    printf '%s' "${name}" | grep -qE "${MENU_NAME_RE}" || continue
    [[ "${name}" != kernel ]] || continue
    info=""
    case "${run}${total}" in
      "" | *[!0-9]*)
        ;;
      *)
        info="${run} of ${total} agents running"
        ;;
    esac
    PICK_NAME[${#PICK_NAME[@]}]=${name}
    PICK_INFO[${#PICK_INFO[@]}]=${info}
  done <<<"${out}"
  while IFS=$'\t' read -r name run total; do
    [[ "${name}" = kernel ]] || continue
    PICK_NAME[${#PICK_NAME[@]}]=kernel
    PICK_INFO[${#PICK_INFO[@]}]="OpenRig's own team"
  done <<<"${out}"
}

# Runs a command in the VM and filters its JSON output through a Python snippet
# there; prints the snippet's lines. Fails if the VM is unreachable.
# Arguments:
#   $1: passed to python3
#   $2: passed to vm_ssh
menu::vm_query() {
  vm_ssh "$2 2>/dev/null | python3 -c $(printf '%q' "$1")" </dev/null \
    2>/dev/null
}

# Clears the screen and prints one page of the picker: entries $2 to $3 - 1 of
# PICK_NAME, numbered from 1, and the keys.
# Globals:
#   C_0, C_B, C_D, PICK_INFO, PICK_NAME (read)
# Arguments:
#   $1: the title
#   $2: the first entry's index
#   $3: the index after the last entry
#   $4: the number of entries
# Outputs:
#   Its result to stdout.
menu::pick_page() {
  local from=$2 to=$3 i
  [[ -t 1 ]] && printf '\033[H\033[2J'
  printf '\n %s%s%s\n' "${C_B}" "$1" "${C_0}"
  i=${from}
  while [[ "${i}" -lt "${to}" ]]; do
    printf '   %s  %-24s %s%s%s\n' "$((i - from + 1))" "${PICK_NAME[${i}]}" \
      "${C_D}" "${PICK_INFO[${i}]}" "${C_0}"
    i=$((i + 1))
  done
  printf '\n   Backspace back'
  [[ "$4" -le 9 ]] || printf '   ] next page   [ previous page'
  printf '\n'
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
        setsid -f omarchy-launch-tui --app-id=org.omarchy.omarig bash -c '"$@" || { echo; read -rsn1 -p "Press any key to close "; }' _ "${REPO_ROOT}/bin/omarig" "$@" </dev/null >/dev/null 2>&1
      )
      MENU_QUIT=1
      return 0
    fi
    exec "${REPO_ROOT}/bin/omarig" "$@"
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
    "${REPO_ROOT}/bin/omarig" "$@"
  else
    "${REPO_ROOT}/bin/omarig" "$@" </dev/null
  fi
}
