# shellcheck shell=bash
# omarig put (OMARIG-102, A44): one file from this computer into a team's inbox
# in the VM, <team_home>/inbox/<team>, which every seat of the team may read.
# The file goes as data on the SSH connection's stdin behind a header of plain
# tokens (the name as hex), never as part of a command line; the VM stores it
# without overwriting, and its answer is checked here before anything of it is
# printed.

# Asks for the file and the team (the menu's entry runs put without
# arguments), showing the VM's teams when it runs. The path stays one value.
# Globals:
#   PICK_NAME, RIGS_TEAMS (read; load_rigs sets them)
#   PUT_FILE, PUT_TEAM (changed)
# Outputs:
#   The questions and the teams to stdout.
put::ask() {
  local i
  read -er -p "File to send: " PUT_FILE || die "no file given"
  if [[ "$(vm_status)" = Running ]] && load_rigs 2>/dev/null \
    && [[ "${RIGS_TEAMS}" -gt 0 ]]; then
    printf 'Teams in VM %s:\n' "${VM_NAME}"
    for ((i = 0; i < RIGS_TEAMS; i++)); do
      printf '  %s\n' "${PICK_NAME[${i}]}"
    done
  fi
  read -er -p "Team: " PUT_TEAM || die "no team given"
}

# Checks the file before anything is sent (DoD 4): a regular readable file
# within PUT_MAX_BYTES whose name passes lib/py/put_name.py.
# Globals:
#   PUT_MAX_BYTES, REPO_ROOT (read)
#   PUT_HEX, PUT_NAME, PUT_SIZE (changed)
# Arguments:
#   $1: the file
# Outputs:
#   The error it stops with to stderr.
put::check_file() {
  local file=$1 base
  [[ -e "${file}" ]] || die "no such file: ${file}"
  [[ ! -d "${file}" ]] || die "put sends one file; make an archive first" \
    "(tar -czf <name>.tar.gz <folder>)"
  [[ -f "${file}" ]] || die "put sends a regular file; ${file} is not one"
  [[ -r "${file}" ]] || die "can't read ${file}"
  PUT_SIZE=$(wc -c <"${file}" | tr -d ' ')
  [[ "${PUT_SIZE}" -le "${PUT_MAX_BYTES}" ]] \
    || die "${file} has ${PUT_SIZE} bytes; put sends at most 100 MiB" \
      "(${PUT_MAX_BYTES} bytes)"
  base=${file%/}
  PUT_NAME=${base##*/}
  PUT_HEX=$(python3 -I "${REPO_ROOT}/lib/py/put_name.py" name "${PUT_NAME}") \
    || die "can't send ${file}: ${PUT_HEX}; rename it first"
}

# Sends the header and the file to omarig-vm put and checks the answer;
# every exit of the VM becomes a fixed message.
# The answer and stderr are read with a bound (A44); stderr is shown only when
# no fixed line explains the exit.
# Globals:
#   PUT_ANSWER_MAX, PUT_HEX, PUT_SIZE, VM_HELPER_API, VM_HELPER_STALE,
#   VM_NAME (read)
# Arguments:
#   $1: the team
#   $2: the file
# Outputs:
#   The result to stdout; the error it stops with to stderr.
put::send() {
  local team=$1 file=$2 sum q ans err rc=0
  sum=$(sha256_of "${file}")
  q=$(vm_command omarig-vm --api "${VM_HELPER_API}" put)
  err=$(mktemp)
  ans=$({
    printf 'put\t%s\t%s\t%s\t%s\n' "${team}" "${PUT_HEX}" "${PUT_SIZE}" \
      "${sum}"
    cat -- "${file}"
  } | vm_ssh_capped "${PUT_ANSWER_MAX}" "${err}" "${q}") || rc=$?
  if [[ "$(printf '%s' "${ans}" | wc -c)" -gt "${PUT_ANSWER_MAX}" ]]; then
    rm -f "${err}"
    die "the VM's answer was not what put expects; the file may be stored," \
      "check with $(omarig_cmd) shell"
  fi
  case ${rc} in
    0 | 2 | 3 | 4 | 5 | 6 | 7 | 64 | 78 | 255) ;;
    *) strip_ctl <"${err}" >&2 ;;
  esac
  rm -f "${err}"
  case ${rc} in
    0) put::check_answer "${team}" "${ans}" "${sum}" ;;
    3) put::no_team "${team}" "put $(printf '%q' "${file}") ${team}" ;;
    4) die "team ${team} has no team_home in rigs.yaml, so it has no inbox" \
      "(docs/team-layout.md)" ;;
    5) die "VM ${VM_NAME} has no team rigs repo, so no team has an inbox yet." \
      "put needs a team with a team_home in rigs.yaml (docs/team-layout.md;" \
      "the example team has none): $(omarig_cmd) rigs pull" ;;
    6) die "the file did not arrive whole (or changed while it was sent);" \
      "nothing was stored. Run put again" ;;
    7) die "99 files of that name are in the inbox already; rename the file" ;;
    2 | 64 | 78) die "${VM_HELPER_STALE}" ;;
    255) die "the VM did not answer: $(omarig_cmd) status" ;;
    *) die "the VM could not store the file (exit ${rc}, see above)" ;;
  esac
}

# Checks the VM's answer (untrusted, A44): one line put TAB <dir> TAB <hex>
# TAB <sha256>, the dir a plain path ending in /inbox/<team>, the name the one
# sent or its -2 … -99 variant, the hash the host's own. Only then it prints,
# through strip_ctl.
# Globals:
#   PUT_DIR_RE, PUT_HEX, PUT_NAME, PUT_SIZE, REPO_ROOT, VM_NAME (read)
# Arguments:
#   $1: the team
#   $2: the answer
#   $3: the file's sha256
# Outputs:
#   The result to stdout; the error it stops with to stderr.
put::check_answer() {
  local team=$1 ans=$2 sum=$3 tag dir hex hash stored=""
  IFS=$'\t' read -r tag dir hex hash <<<"${ans}"
  if [[ "${ans}" = *$'\n'* || "${tag}" != put || ! "${dir}" =~ ${PUT_DIR_RE} ||
    "${dir}" != */inbox/"${team}" || "/${dir}/" = */../* ||
    "/${dir}/" = */./* || "${hash}" != "${sum}" ]] \
    || ! stored=$(python3 -I "${REPO_ROOT}/lib/py/put_name.py" hex \
      "${hex}" "${PUT_HEX}"); then
    die "the VM's answer was not what put expects; the file may be stored," \
      "check with $(omarig_cmd) shell"
  fi
  {
    info "Stored in VM ${VM_NAME}: ${dir}/${stored} (${PUT_SIZE} bytes," \
      "sha256 ${sum:0:12}…)"
    [[ "${stored}" = "${PUT_NAME}" ]] \
      || info "Stored as ${stored} because ${PUT_NAME} exists"
    info "The seats of ${team} can read it (they get the inbox with" \
      "$(omarig_cmd) rigs up)"
  } | strip_ctl
}

# Stops for a team the VM's rigs.yaml lacks (exit 3): no_team_text's lines,
# then the rule an inbox needs and how to give this VM the team.
# Arguments:
#   $1: the team
#   $2: the words after the omarig command (put <file quoted> <team>)
# Outputs:
#   The error it stops with to stderr.
put::no_team() {
  die "$(no_team_text "$1" "$2")"$'\n'"put needs a team with a team_home" \
    "in rigs.yaml (docs/team-layout.md; the example team has none). To send" \
    "to $1 in this VM, add it with a team_home to your team rigs repo's" \
    "rigs.yaml, then: $(omarig_cmd) rigs pull"
}

# Prints put's entry in omarig --help (help::usage puts it under its group's
# heading).
# Outputs:
#   Its result to stdout.
put::help() {
  local text
  IFS= read -r -d '' text <<'EOF2' || true
  put <file> <team>  Send a file to a team: stored in the VM under
                     <team_home>/inbox/<team>, readable for its seats, never
                     overwritten (a second one becomes name-2.ext); at most
                     100 MiB. Without arguments it asks. The file is read
                     twice: if it changes meanwhile, nothing is stored
EOF2
  printf '%s' "${text}"
}

# omarig put <file> <team>: checks everything it can before the first SSH
# call and sends the file to this VM (the default one, or --vm's; no other VM
# is asked, A44).
# Globals:
#   PUT_FILE, PUT_TEAM (changed)
#   PUT_TEAM_RE, VM_NAME (read)
# Arguments:
#   $1: the file (optional with a terminal: put asks)
#   $2: the team
# Outputs:
#   The result to stdout; the error it stops with to stderr.
put::main() {
  if [[ $# -eq 0 && -t 0 ]]; then
    put::ask
  elif [[ $# -eq 2 ]]; then
    PUT_FILE=$1 PUT_TEAM=$2
  else
    die "Usage: omarig put <file> <team>"
  fi
  [[ "${PUT_TEAM}" =~ ${PUT_TEAM_RE} ]] \
    || die "a team is a rig's name (A-Z, a-z, 0-9, . _ -, at most 64)"
  [[ "${PUT_FILE}" != -* ]] || PUT_FILE=./${PUT_FILE}
  put::check_file "${PUT_FILE}"
  [[ "$(vm_status)" = Running ]] \
    || die "VM ${VM_NAME} is not running: $(omarig_cmd) up"
  put::send "${PUT_TEAM}" "${PUT_FILE}"
}
