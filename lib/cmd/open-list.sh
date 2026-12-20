# shellcheck shell=bash
# omarig open without a rig: the teams with their numbers (load_rigs, A21),
# which open::parse_args also turns a number into a name with.

# Loads the teams for open's table and numbers (load_rigs, A21) and stops when
# the VM can't list them: a failed query is not "no teams".
# Globals:
#   RIGS_SKIPPED, SECRET_BYTES_MAX, SECRET_LIST_MAX, VM_HELPER_STALE,
#   VM_LINES_CUT (read)
# Outputs:
#   Warnings and the error it stops with to stderr.
open::load_teams() {
  local rc=0
  load_rigs || rc=$?
  [[ "${rc}" != 2 ]] || die "${VM_HELPER_STALE}"
  [[ "${rc}" = 0 ]] \
    || die "could not list the teams from the VM; run: $(omarig_cmd) doctor"
  [[ "${RIGS_SKIPPED}" = 0 ]] \
    || warn "skipped ${RIGS_SKIPPED} rig name(s) from the VM that are not valid"
  [[ "${VM_LINES_CUT}" = 0 ]] \
    || warn "the VM's answer was longer than ${SECRET_LIST_MAX} lines or" \
      "${SECRET_BYTES_MAX} bytes; the rest isn't shown"
}

# Prints the teams as a table: number, name and running agents, the kernel last
# without a number, then the commands to open one and to see its agents. A name
# longer than OPEN_LIST_NAME_MAX is cut in the table only.
# Globals:
#   OPEN_LIST_NAME_MAX, PICK_INFO, PICK_NAME, RIGS_TEAMS (read)
# Outputs:
#   The table and the hints to stdout.
open::list_rigs() {
  local cmd i nr name w=4 count=${#PICK_NAME[@]}
  cmd=$(omarig_cmd)
  if [[ "${count}" = 0 ]]; then
    printf 'No teams yet. Start them with: %s rigs up\n' "${cmd}"
    return 0
  fi
  for ((i = 0; i < count; i++)); do
    [[ "${#PICK_NAME[i]}" -le "${w}" ]] || w=${#PICK_NAME[i]}
  done
  [[ "${w}" -le "${OPEN_LIST_NAME_MAX}" ]] || w=${OPEN_LIST_NAME_MAX}
  printf ' %3s  %-*s  %s\n' 'Nr.' "${w}" Team Agents
  for ((i = 0; i < count; i++)); do
    nr=""
    [[ "${i}" -ge "${RIGS_TEAMS}" ]] || nr=$((i + 1))
    name=$(printf '%-*s' "${w}" "${PICK_NAME[i]}")
    # The cut name ends in one multi-byte character, so it is not padded.
    [[ "${#PICK_NAME[i]}" -le "${w}" ]] || name="${name:0:w-1}…"
    if [[ -n "${PICK_INFO[i]}" ]]; then
      printf ' %3s  %s  %s\n' "${nr}" "${name}" "${PICK_INFO[i]}"
    else printf ' %3s  %s\n' "${nr}" "${name%"${name##*[! ]}"}"; fi
  done
  printf '\n'
  [[ "${RIGS_TEAMS}" = 0 ]] || printf 'Open a team: %s open 1\n' "${cmd}"
  printf "See a team's agents: %s rig ps --nodes --rig %s\n" "${cmd}" \
    "${PICK_NAME[0]}"
}
