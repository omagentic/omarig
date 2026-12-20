# shellcheck shell=bash
# omarig open: its arguments, the seats of a rig (A10), the front end, and the
# state file helpers that the herdr-app and cmux parts share.

# Reads open's arguments into its locals target, ro and panes. Without a target
# it lists the teams with their numbers and exits 0; a target of digits only is
# a team's number (open::list_rigs) and becomes that team's name.
# Globals:
#   PICK_NAME, RIGS_TEAMS (read)
#   panes, ro, target (changed; open::main's locals)
# Arguments:
#   $@: <nr>, <rig> or <seat@rig>, and --read-only or --panes
# Outputs:
#   The table and the team a number stands for to stdout, the error it stops
#   with to stderr.
open::parse_args() {
  local a n=0
  for a in "$@"; do
    case ${a} in
      --read-only) ro=1 ;;
      --panes) panes=1 ;;
      -*) die "unknown option: ${a}" ;;
      *) target=${a} ;;
    esac
  done
  if [[ -z "${target}" ]]; then
    open::load_teams
    open::list_rigs
    exit 0
  fi
  case ${target} in
    *[!0-9]*) ;;
    *)
      open::load_teams
      # A21, 10#: 08 is 8, not octal; more than 4 digits is no team's number.
      [[ "${#target}" -gt 4 ]] || n=$((10#${target}))
      if [[ "${n}" -lt 1 ]] || [[ "${n}" -gt "${RIGS_TEAMS}" ]]; then
        open::list_rigs
        die "no team number ${target}"
      fi
      target=${PICK_NAME[n - 1]}
      info "team ${n}: ${target}"
      ;;
  esac
  case ${target} in
    *[!A-Za-z0-9@._-]*)
      die "invalid rig or seat name: ${target}"
      ;;
  esac
}

# Sets open::main's locals rig and seats from the target: one seat, or every
# seat of a rig as the VM lists them (A10: only valid <member>@<rig> names of
# this rig are kept, the rest is counted and never printed).
# Globals:
#   SECRET_BYTES_MAX, SECRET_LIST_MAX, VM_HELPER_STALE, VM_LINES, VM_LINES_CUT
#   (read)
#   rig, seats (changed; open::main's locals)
# Arguments:
#   $1: <rig> or <seat@rig>
# Outputs:
#   Warnings and the error it stops with to stderr.
open::resolve_seats() {
  local target=$1 line skipped=0 rc=0
  case ${target} in
    *@*)
      valid_seat "${target}" || die "invalid rig or seat name: ${target}"
      rig=${target#*@}
      seats=${target}
      ;;
    *)
      rig=${target}
      # A10: the VM chooses these names. omarig-vm seat-names lists the seats;
      # the host keeps only <member>@<rig> names of this rig, counts the rest
      # and never prints them.
      vm_helper seat-names "${rig}" || rc=$?
      [[ "${rc}" != 2 ]] || die "${VM_HELPER_STALE}"
      seats=""
      while IFS= read -r line; do
        [[ -n "${line}" ]] || continue
        if valid_seat "${line}" && [[ "${line#*@}" = "${rig}" ]]; then
          case " ${seats} " in *" ${line} "*) continue ;; esac
          seats="${seats} ${line}"
        else skipped=$((skipped + 1)); fi
      done <<<"${VM_LINES}"
      seats=${seats# }
      [[ "${skipped}" = 0 ]] \
        || warn "skipped ${skipped} seat name(s) from the VM that are not valid"
      [[ "${VM_LINES_CUT}" = 0 ]] \
        || warn "the VM's answer was longer than ${SECRET_LIST_MAX} lines or" \
          "${SECRET_BYTES_MAX} bytes; the rest isn't shown"
      [[ -n "${seats}" ]] \
        || die "no valid seats found for rig '${rig}' (omarig status)"
      ;;
  esac
}

# Prints where open shows the seats: cmux (OPEN_IN=cmux and cmux installed),
# list (the attach commands, when the OPEN_IN app is missing) or herdr.
# Globals:
#   OPEN_IN (read)
# Outputs:
#   Its result to stdout.
open::front_end() {
  if [[ "${OPEN_IN}" = cmux ]] && command -v cmux >/dev/null 2>&1; then
    echo cmux
  elif [[ "${OPEN_IN}" = cmux ]] || ! command -v herdr-app >/dev/null 2>&1; then
    echo list
  else
    echo herdr
  fi
}

# Prints an attach command per seat, for a terminal of the user's choice.
# Arguments:
#   $1: 1 for read-only, else empty
#   $@: the seats (after shift)
# Outputs:
#   Progress lines and text to stdout.
open::print_attach() {
  local ro=$1 seat
  shift
  info "$(open_in_cmd) not found. Open each seat in a terminal of your" \
    "choice:"
  for seat in "$@"; do
    printf '  omarig attach %s%s\n' "${seat}" "${ro:+ --read-only}"
  done
}

# open::kv_state <file> get <key> | set <key> <value>: a small JSON object on
# the host (lib/py/kv_state.py)
# Globals:
#   REPO_ROOT (read)
# Arguments:
#   $@: all arguments
open::kv_state() {
  python3 -I "${REPO_ROOT}/lib/py/kv_state.py" "$@"
}

# Prints its argument as a JSON string literal.
# Arguments:
#   $1: the text
# Outputs:
#   Its result to stdout.
open::json_str() {
  # JSON string literal for herdr-app arguments.
  local v=${1//\\/\\\\}
  v=${v//\"/\\\"}
  printf '"%s"' "${v}"
}

# Prints open's entries in omarig --help (help::usage puts them under their
# group's heading).
# Outputs:
#   Its result to stdout.
open::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  open               List your teams with their numbers, the kernel last
  open <nr> [--read-only] [--panes]
                     Open the team with that number, the same as its name
  open <rig> [--read-only] [--panes]
                     Open all seats of a rig in the herdr space "<rig>@omarig",
                     one tab per seat, named after the seat (longer than 16
                     characters: architectur…ewer; a non-default VM_NAME is
                     appended in brackets).
                     Reuses the space and live tabs on every call. --panes: the
                     tabs of rigs/<rig>/layout.yaml in the team repo, where
                     every split halves a pane (a seat the rig lacks is
                     skipped); the other seats in a grid, OPEN_PANES_COLUMNS
                     side by side and at most OPEN_PANES_PER_TAB per tab (tabs
                     all, all-2, ...). Without herdr-app, prints the attach
                     commands instead.
  open <seat@rig> [--read-only]
                     Open (or show) one seat in its rig's space
EOF
  printf '%s' "${text}"
}

# Opens a rig's seats (or one seat) on the host: herdr-app tabs, cmux, or attach
# commands.
# Globals:
#   PYTHON3_HINT (read)
# Arguments:
#   $@: <nr>, <rig> or <seat@rig>, and --read-only or --panes; none lists the
#   teams
# Outputs:
#   The error it stops with to stderr.
open::main() {
  require_running
  local target="" ro="" panes=0 rig seats
  open::parse_args "$@"
  open::resolve_seats "${target}"
  case $(open::front_end) in
    cmux)
      have_python3 || die "${PYTHON3_HINT}"
      # shellcheck disable=SC2086 # one argument per seat; seat names are validated, without spaces
      open::cmux_open "${rig}" "${ro}" ${seats}
      ;;
    list)
      # shellcheck disable=SC2086 # one argument per seat; seat names are validated, without spaces
      open::print_attach "${ro}" ${seats}
      ;;
    *)
      have_python3 || die "${PYTHON3_HINT}"
      # shellcheck disable=SC2086 # one argument per seat; seat names are validated, without spaces
      open::herdr_open "${rig}" "${ro}" "${panes}" ${seats}
      ;;
  esac
  return 0
}
