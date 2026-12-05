# shellcheck shell=bash
# shellcheck disable=SC2154 # rig, ro, seats: set in open::main; new_pane in open::herdr_open
# omarig open <rig> --panes with the team's layout.yaml (A36): omarig-vm layout
# answers with fixed lines, checked here again, then the tabs are built with
# the grid's helpers (open-grid.sh). Seats the file doesn't place stay in
# seats for the grid.

# Builds the tabs of the rig's layout.yaml, if it has one, and leaves the seats
# it doesn't place in seats. A36: only lines of a fixed form are used; anything
# else from the VM is counted and never printed.
# Globals:
#   LAYOUT_*, SECRET_BYTES_MAX, SECRET_LIST_MAX, VM_HELPER_STALE, VM_LINES,
#   VM_LINES_CUT, VM_LINES_STATUS (read)
#   rig (read; open::main's local)
#   seats (changed; open::main's local)
# Outputs:
#   Progress lines to stdout; warnings and the error it stops with to stderr.
open::layout_tabs() {
  local rc=0 file="" bad="" plan="" placed=" " skips="" dropped=0
  # shellcheck disable=SC2086 # one argument per seat; seat names are validated
  vm_helper layout "${rig}" ${seats} || rc=$?
  # A helper from before this query answers with its usage (exit 64).
  if [[ "${rc}" = 2 ]] || [[ "${VM_LINES_STATUS}" = 64 ]]; then
    die "${VM_HELPER_STALE}"
  fi
  [[ "${rc}" = 0 ]] \
    || die "the VM did not answer with the rig's layout (omarig doctor)"
  open::layout_read
  [[ "${dropped}" = 0 ]] \
    || warn "skipped ${dropped} layout line(s) from the VM that are not valid"
  [[ "${VM_LINES_CUT}" = 0 ]] \
    || warn "the VM's answer was longer than ${SECRET_LIST_MAX} lines or" \
      "${SECRET_BYTES_MAX} bytes; the rest isn't used"
  [[ -z "${bad}" ]] || die "${file:-layout.yaml} in the team repo is not a" \
    "valid layout ($(open::layout_reason "${bad}")). Fix it, run omarig rigs" \
    "push <clone> (or commit and omarig rigs pull), then omarig open" \
    "${rig} --panes again."
  local s
  for s in ${skips}; do info "skipped ${s}: not in the rig"; done
  open::layout_build
  local left=""
  for s in ${seats}; do
    case ${placed} in *" ${s} "*) ;; *) left="${left} ${s}" ;; esac
  done
  seats=${left# }
}

# Reads VM_LINES into the plan of tabs and splits, checking each line: names
# by pattern, seats of this rig from seats, each seat placed once, the counts
# within the limits. A split must name a seat already in its tab.
# Globals:
#   LAYOUT_*, VM_LINES, rig, seats (read)
#   bad, dropped, file, placed, plan, skips (changed; open::layout_tabs's)
open::layout_read() {
  local kind a b c more tabs=0 names=" " in_tab=0 here=" "
  while IFS=$'\t' read -r kind a b c more; do
    case "${kind}:${more}" in
      file:)
        if [[ -z "${file}${plan}" ]] && [[ -z "${b}" ]] \
          && [[ "${a}" =~ ${LAYOUT_FILE_RE} ]]; then
          file=${a}
          continue
        fi
        ;;
      bad:)
        case "${a}:${b}" in
          format: | name: | shape: | seat: | size: | duplicate: | unreadable:)
            bad=${a}
            continue
            ;;
        esac
        ;;
      tab:)
        if [[ -z "${c}" ]] && [[ "${a}" =~ ${LAYOUT_TAB_RE} ]] \
          && ((tabs < LAYOUT_TABS_MAX)) && open::layout_free "${b}"; then
          case ${names} in *" ${a} "*) ;; *)
            names="${names}${a} "
            tabs=$((tabs + 1))
            in_tab=1
            here=" ${b} "
            placed="${placed}${b} "
            plan="${plan}tab ${a} ${b}"$'\n'
            continue
            ;;
          esac
        fi
        in_tab=0
        ;;
      split:)
        if ((in_tab)) && ((in_tab < LAYOUT_TAB_SEATS_MAX)) \
          && [[ "${b}" = right || "${b}" = down ]] \
          && open::layout_free "${c}"; then
          case ${here} in *" ${a} "*)
            in_tab=$((in_tab + 1))
            here="${here}${c} "
            placed="${placed}${c} "
            plan="${plan}split ${a} ${b} ${c}"$'\n'
            continue
            ;;
          esac
        fi
        ;;
      skip:)
        if [[ -z "${b}" ]] && valid_seat "${a}" \
          && [[ "${a#*@}" = "${rig}" ]]; then
          skips="${skips} ${a}"
          continue
        fi
        ;;
      :) [[ -z "${a}${b}${c}" ]] && continue ;;
    esac
    dropped=$((dropped + 1))
  done <<<"${VM_LINES}"
}

# Prints why the VM found the layout file unusable, for one of its bad words.
# Arguments:
#   $1: format, name, shape, seat, size, duplicate or unreadable
# Outputs:
#   Its result to stdout.
open::layout_reason() {
  case $1 in
    format) echo "it needs version: 1 and tabs, each with name and panes" ;;
    name) echo "a tab name is not 1 to 16 letters, digits, '.', '_' or '-'" ;;
    shape) echo "a split needs right or down and exactly two parts" ;;
    seat) echo "a seat is not written as <pod>-<member>" ;;
    size) echo "over 8 tabs, 8 seats in a tab, 4 splits deep or 16 KiB" ;;
    duplicate) echo "a tab name or a seat is there twice" ;;
    *) echo "it is a link or not a plain file in the repo" ;;
  esac
}

# Builds the planned tabs, reusing a live one; every split halves the pane
# that holds its seat. Seat to pane: two parallel arrays (bash 3.2).
# Globals:
#   plan, rig, ro (read)
#   new_pane (changed; open::herdr_open's local, set by open-herdr.sh and
#   open-grid.sh)
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
open::layout_build() {
  local kind a b c key="" skip=0 i pane
  local -a at=() ids=()
  while read -r kind a b c; do
    case ${kind} in
      tab)
        key="layout/${a}@${rig}${ro:+:ro}"
        at=("${b}")
        ids=()
        skip=0
        open::reuse_or_replace "${key}" && skip=1 && continue
        open::new_terminal "${key}" "${a}$(name_suffix "${ro}")" "${b}" grid
        ids[0]=${new_pane}
        info "opened ${b}${ro:+ (read-only)} in tab ${a}"
        ;;
      split)
        ((skip == 0)) || continue
        pane=""
        for ((i = 0; i < ${#at[@]}; i++)); do
          [[ "${at[i]}" != "${a}" ]] || pane=${ids[i]}
        done
        open::grid_split "${key}" "${pane}" "${b}" "${c}"
        at+=("${c}")
        ids+=("${new_pane}")
        ;;
    esac
  done <<<"${plan}"
}

# Succeeds if the seat is one of open's seats and not placed yet.
# Globals:
#   placed, seats (read)
# Arguments:
#   $1: the seat
# Returns:
#   0 if the seat is free, 1 otherwise.
open::layout_free() {
  valid_seat "$1" || return 1
  case " ${seats} " in *" $1 "*) ;; *) return 1 ;; esac
  case ${placed} in *" $1 "*) return 1 ;; esac
}
