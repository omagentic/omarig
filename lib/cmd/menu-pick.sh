# shellcheck shell=bash
# The keyboard menu's pickers for rigs and seats, from omarig-vm's queries.

# Picks a rig, then one of its seats, and sets PICKED to <seat>@<rig>.
# Globals:
#   PICKED (read)
# Returns:
#   0 on success, 1 otherwise.
menu::pick_seat() {
  menu::pick_rig "Which team?" || return 1
  menu::load_seats "${PICKED}" || return 1
  menu::pick "Which agent?" seats
}

# Picks a rig and sets PICKED; fails if the user goes back or there is no rig.
# The rigs are load_rigs's: in omarig open's order, so a team's number there is
# its position here. An out-of-date helper is said on the page; a failed query
# leaves the list empty.
# Arguments:
#   $1: the picker's title
# Returns:
#   0 on success, 1 otherwise.
menu::pick_rig() {
  local rc=0
  load_rigs || rc=$?
  if [[ "${rc}" = 2 ]]; then
    menu::helper_stale
    return 1
  fi
  menu::pick "$1" rigs
}

# Loads the seats of one rig into PICK_NAME as <seat>@<rig>, from omarig-vm
# seat-names; names from the VM are validated again (A21,
# docs/security.md#attack-patterns). An out-of-date helper is said on the page.
# Globals:
#   PICK_INFO, PICK_NAME, VM_LINES (changed)
# Arguments:
#   $1: the rig
# Returns:
#   0 on success, 1 if the helper is out of date (the user saw why).
menu::load_seats() {
  PICK_NAME=() PICK_INFO=()
  local seat rc=0
  vm_helper seat-names "$1" </dev/null || rc=$?
  if [[ "${rc}" = 2 ]]; then
    menu::helper_stale
    return 1
  fi
  [[ "${rc}" = 0 ]] || VM_LINES=""
  while IFS= read -r seat; do
    valid_seat "${seat}" || continue
    [[ "${seat#*@}" = "$1" ]] || continue
    PICK_NAME[${#PICK_NAME[@]}]=${seat}
    PICK_INFO[${#PICK_INFO[@]}]=""
  done <<<"${VM_LINES}"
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
        # shellcheck disable=SC2034 # read by menu::loop in menu.sh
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

# Says on a cleared page that the VM helper is out of date, and waits for a key
# (back to the page the picker was opened from).
# Globals:
#   VM_HELPER_STALE (read)
# Outputs:
#   Text to stdout.
menu::helper_stale() {
  [[ -t 1 ]] && printf '\033[H\033[2J'
  printf '\n %s\n\n Press any key to go back ' "${VM_HELPER_STALE}"
  menu::key || true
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

# Replaces a picked team whose name is digits only by its team number: omarig
# open reads such an argument as a number. The rigs are load_rigs's, so the
# position here is the number open computes.
# Globals:
#   PICK_NAME, RIGS_TEAMS (read)
#   PICKED (changed)
menu::open_arg() {
  local i=0
  case ${PICKED} in *[!0-9]*) return 0 ;; esac
  while [[ "${i}" -lt "${RIGS_TEAMS}" ]]; do
    if [[ "${PICK_NAME[${i}]}" = "${PICKED}" ]]; then
      PICKED=$((i + 1))
      return 0
    fi
    i=$((i + 1))
  done
}
