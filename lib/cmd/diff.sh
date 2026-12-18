# shellcheck shell=bash
# omarig diff (OMARIG-67): the link to a seat's diff view. The view's server
# runs in the VM while the add-on is on (omarig-diffview.service); this command
# starts nothing and makes no SSH call, it only prints the seat's address.

# Prints diff's entry in omarig --help (help::usage puts it under its
# group's heading).
# Outputs:
#   Its result to stdout.
diff::help() {
  local text
  IFS= read -r -d '' text <<'EOF2' || true
  diff <seat@rig>    Link to the seat's changes in the browser, against main or
                     uncommitted only (the diff add-on: omarig addon enable diff)
EOF2
  printf '%s' "${text}"
}

# Prints the clickable link (OSC 8) to a seat's diff view, and the address.
# The add-on is checked first, so the menu can call it without a seat.
# Globals:
#   DIFF_HOST_PORT, DIFF_PORT_FORWARD (read)
# Arguments:
#   $1: the seat
# Outputs:
#   The link to stdout; the error it stops with to stderr.
diff::main() {
  [[ "${DIFF_PORT_FORWARD}" = on ]] \
    || die "The diff view is off (an add-on). Turn it on:" \
      "$(omarig_cmd) addon enable diff"
  if [[ $# -ne 1 ]] || ! valid_seat "$1"; then
    die "Usage: omarig diff <seat@rig>  (seats: omarig rig ps" \
      "--nodes --rig <rig>)"
  fi
  local url="http://127.0.0.1:${DIFF_HOST_PORT}/s/$1/"
  printf '\033]8;;%s\033\\Open the diff view for %s\033]8;;\033\\\n' \
    "${url}" "$1"
  printf '%s\n' "${url}"
}
