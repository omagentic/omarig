# shellcheck shell=bash
# The keyboard menu's drawing, key reading and help page.

# Clears the screen and prints a page: header, entries, footer.
# Globals:
#   C_0, C_B, MENU_STATE, VM_NAME (read)
# Arguments:
#   $1: the page
# Outputs:
#   Its result to stdout.
menu::draw() {
  local page=$1 cols=80 wide=0 title="omarig"
  [[ -t 1 ]] && printf '\033[H\033[2J'
  [[ -t 1 ]] && cols=${COLUMNS:-$(tput cols 2>/dev/null || echo 80)}
  [[ "${cols}" -lt 100 ]] || wide=1
  if [[ "${page}" != main ]]; then title=$(menu::page_title "${page}"); fi
  case ${MENU_STATE} in
    running) printf '\n %s%s%s · VM %s · running\n' "${C_B}" "${title}" \
      "${C_0}" "${VM_NAME}" ;;
    stopped) printf '\n %s%s%s · VM %s · stopped\n' "${C_B}" "${title}" \
      "${C_0}" "${VM_NAME}" ;;
    *) printf '\n %s%s%s · no VM yet\n' "${C_B}" "${title}" "${C_0}" ;;
  esac
  menu::draw_entries "${page}" "${wide}"
  [[ "${MENU_STATE}" != missing ]] \
    || printf '\n No VM yet: press m, then s to set one up\n'
  [[ "${MENU_STATE}" != stopped ]] \
    || printf '\n VM stopped: press v, then u to start it\n'
  printf '\n   q quit   ? help'
  if [[ "${page}" != main ]]; then
    if menu::has_key "${page}" h; then
      printf '   Backspace back'
    else
      printf '   h or Backspace back'
    fi
  fi
  printf '\n'
}

# Prints the title of a category page: its label on the main page without the
# trailing " …".
# Globals:
#   M_ARGS, M_LABEL, M_MODE, M_PAGE (read)
# Arguments:
#   $1: the category (the page's key on the main page)
# Outputs:
#   Its result to stdout.
menu::page_title() {
  local i=0
  while [[ "${i}" -lt "${#M_PAGE[@]}" ]]; do
    if [[ "${M_PAGE[${i}]}" = main ]] && [[ "${M_MODE[${i}]}" = page ]] \
      && [[ "${M_ARGS[${i}]}" = "$1" ]]; then
      printf '%s' "${M_LABEL[${i}]% …}"
      return 0
    fi
    i=$((i + 1))
  done
  printf 'omarig'
}

# Prints the entries of one page that are visible in the VM's state: section
# headings, and per entry its key, label and (on a wide terminal) its command.
# Globals:
#   C_0, C_D, M_ARGS, M_KEY, M_LABEL, M_MODE, M_PAGE (read)
# Arguments:
#   $1: the page
#   $2: 1 on a terminal of 100 columns or more, else 0
# Outputs:
#   Its result to stdout.
menu::draw_entries() {
  local page=$1 wide=$2 i=0 cmd chain=' && omarig '
  while [[ "${i}" -lt "${#M_PAGE[@]}" ]]; do
    if [[ "${M_PAGE[${i}]}" = "${page}" ]] && menu::visible "${i}"; then
      if [[ "${M_MODE[${i}]}" = section ]]; then
        printf '\n %s\n' "${M_LABEL[${i}]}"
        [[ "${M_LABEL[${i}]}" != "Other VMs" ]] || menu::draw_vms
      else
        cmd=""
        if [[ "${wide}" = 1 ]] && [[ "${M_MODE[${i}]}" != page ]] \
          && [[ "${M_MODE[${i}]}" != vms ]]; then
          cmd="omarig ${M_ARGS[${i}]// && /"${chain}"}"
        fi
        printf '   %s  %-38s %s%s%s\n' "${M_KEY[${i}]}" "${M_LABEL[${i}]}" \
          "${C_D}" "${cmd}" "${C_0}"
      fi
    fi
    i=$((i + 1))
  done
}

# Succeeds if a page has an entry with this key.
# Globals:
#   M_KEY, M_PAGE (read)
# Arguments:
#   $1: the page
#   $2: the key
# Returns:
#   0 if a page has an entry with this key, 1 otherwise.
menu::has_key() {
  local i=0
  while [[ "${i}" -lt "${#M_PAGE[@]}" ]]; do
    [[ "${M_PAGE[${i}]}" = "$1" ]] && [[ "${M_KEY[${i}]}" = "$2" ]] && return 0
    i=$((i + 1))
  done
  return 1
}

# Succeeds if entry <index> is shown: the other VMs only if there are any; with
# no VM only those and the "omarig itself" page.
# Globals:
#   MENU_STATE, M_KEY, M_LABEL, M_MODE, OV_NAME (read)
# Arguments:
#   $1: index
# Returns:
#   0 if entry <index> is shown, 1 otherwise.
menu::visible() {
  case "${M_MODE[$1]}:${M_LABEL[$1]}" in
    vms:* | "section:Other VMs")
      [[ "${#OV_NAME[@]}" -gt 0 ]]
      return
      ;;
  esac
  [[ "${MENU_STATE}" = missing ]] || return 0
  case "${M_MODE[$1]}:${M_KEY[$1]}:${M_LABEL[$1]}" in
    page:m:* | section::More)
      return 0
      ;;
  esac
  return 1
}

# Reads one key press into KEY: a character, KEY_BACK for Backspace or a lone
# Esc, "" for anything to ignore (Enter, arrow keys). Fails at the end of input.
# Globals:
#   KEY_BACK (read)
#   KEY (changed)
# Returns:
#   0 on success, 1 otherwise.
menu::key() {
  local c rest wait=1
  KEY=""
  # bash 3.2 (macOS) accepts only whole seconds for -t; a lone Esc then takes a
  # second.
  [[ "${BASH_VERSINFO[0]}" -lt 4 ]] || wait=0.05
  IFS= read -rsn1 c || return 1
  # shellcheck disable=SC2034 # KEY is read in menu.sh and menu-actions.sh
  case ${c} in
    $'\x7f' | $'\b') KEY=${KEY_BACK} ;;
    $'\e')
      if IFS= read -rsn1 -t "${wait}" c; then
        # An escape sequence (arrow keys, …): read to its end and ignore it.
        while IFS= read -rsn1 -t "${wait}" rest; do
          case ${rest} in [A-Za-z~]) break ;; esac
        done
      else KEY=${KEY_BACK}; fi
      ;;
    *) KEY=${c} ;;
  esac
  return 0
}

# Shows every entry of every page with its command, from the table, and waits
# for a key.
# Globals:
#   C_0, C_B, C_D, M_ARGS, M_KEY, M_LABEL, M_MODE, M_PAGE (read)
# Outputs:
#   Its result to stdout.
menu::help_page() {
  local i=0 page="" cmd chain=' && omarig '
  [[ -t 1 ]] && printf '\033[H\033[2J'
  printf \
    '\n %sAll keys%s (on the main page, then on the page named in "More")\n' \
    "${C_B}" "${C_0}"
  while [[ "${i}" -lt "${#M_PAGE[@]}" ]]; do
    if [[ "${M_MODE[${i}]}" != section ]] \
      && [[ "${M_MODE[${i}]}" != page ]]; then
      if [[ "${M_PAGE[${i}]}" != "${page}" ]]; then
        page=${M_PAGE[${i}]}
        printf '\n %s\n' "$(menu::page_title "${page}")"
      fi
      cmd="omarig ${M_ARGS[${i}]// && /"${chain}"}"
      [[ "${M_MODE[${i}]}" != vms ]] || cmd="omarig --vm <vm> menu"
      printf '   %s  %-38s %s%s%s\n' "${M_KEY[${i}]}" "${M_LABEL[${i}]}" \
        "${C_D}" "${cmd}" "${C_0}"
    fi
    i=$((i + 1))
  done
  printf '\n Backspace or Esc goes back, q quits. Press any key '
  menu::key || true
}
