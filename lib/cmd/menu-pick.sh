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
# Arguments:
#   $1: the picker's title
# Returns:
#   0 on success, 1 otherwise.
menu::pick_rig() {
  menu::load_rigs || return 1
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

# Loads the VM's rigs into PICK_NAME and PICK_INFO, the kernel last, from
# omarig-vm rig-list. The names come from the VM and are untrusted: only plain
# names are kept. A21 (docs/security.md#attack-patterns). An out-of-date helper
# is said on the page.
# Globals:
#   MENU_NAME_RE, VM_LINES (read)
#   PICK_INFO, PICK_NAME (changed)
# Outputs:
#   Progress lines and text to stdout.
# Returns:
#   0 on success, 1 if the helper is out of date (the user saw why).
menu::load_rigs() {
  PICK_NAME=() PICK_INFO=()
  local out name run total info rc=0
  vm_helper rig-list </dev/null || rc=$?
  if [[ "${rc}" = 2 ]]; then
    menu::helper_stale
    return 1
  fi
  out=""
  [[ "${rc}" != 0 ]] || out=${VM_LINES}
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
