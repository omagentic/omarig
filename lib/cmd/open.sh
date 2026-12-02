# shellcheck shell=bash
# omarig open: its arguments, the seats of a rig (A10), the front end, and the
# state file helpers that the herdr-app and cmux parts share.

# Reads open's arguments into its locals target, ro and panes; without a target
# it lists the rigs and stops with the usage.
# Globals:
#   panes, ro, target (changed; open::main's locals)
# Arguments:
#   $@: <rig> or <seat@rig>, and --read-only or --panes
# Outputs:
#   The error it stops with to stderr.
open::parse_args() {
  local a
  for a in "$@"; do
    case ${a} in
      --read-only) ro=1 ;;
      --panes) panes=1 ;;
      -*) die "unknown option: ${a}" ;;
      *) target=${a} ;;
    esac
  done
  [[ -n "${target}" ]] || {
    vm_ssh 'rig ps'
    die "Usage: omarig open <rig>|<seat@rig> [--read-only] [--panes]"
  }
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
#   SECRET_BYTES_MAX, SECRET_LIST_MAX, VM_LINES, VM_LINES_CUT (read)
#   rig, seats (changed; open::main's locals)
# Arguments:
#   $1: <rig> or <seat@rig>
# Outputs:
#   Warnings and the error it stops with to stderr.
open::resolve_seats() {
  local target=$1 line skipped=0
  case ${target} in
    *@*)
      valid_seat "${target}" || die "invalid rig or seat name: ${target}"
      rig=${target#*@}
      seats=${target}
      ;;
    *)
      rig=${target}
      # A10: the VM chooses these names. One command in the VM lists the seats;
      # the host keeps only <member>@<rig> names of this rig, counts the rest
      # and never prints them.
      # long-line: one quoted python3 program
      vm_lines "rig ps --nodes --rig '${rig}' --json --fields canonicalSessionName | python3 -c 'import json,sys
for e in json.load(sys.stdin).get(\"entries\", []): print(e[\"canonicalSessionName\"])'" || true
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
# the host
# Arguments:
#   $@: all arguments
open::kv_state() {
  python3 -c '
import json, os, sys
path, op, key = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    data = json.load(open(path))
except (OSError, ValueError):
    data = {}
if op == "get":
    print(data.get(key, ""))
else:
    data[key] = sys.argv[4]
    os.makedirs(os.path.dirname(path), exist_ok=True)
    json.dump(data, open(path, "w"))
' "$@"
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
  open <rig> [--read-only] [--panes]
                     Open all seats of a rig in the herdr space "<rig>@omarig",
                     one tab per seat, named after the seat (longer than 16
                     characters: architectur…ewer; a non-default VM_NAME is
                     appended in brackets).
                     Reuses the space and live tabs on every call. --panes: all
                     seats side by side in one tab. Without herdr-app, prints the
                     attach commands instead.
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
#   $@: <rig> or <seat@rig>, and --read-only or --panes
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
