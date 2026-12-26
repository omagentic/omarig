# shellcheck shell=bash
# omarig update-claude: updates Claude Code in the VM with the script setup
# runs, then restarts the Claude seats of every team and the kernel with
# omarig restart's own steps, when a seat still runs an older version. --check
# asks Claude once whether a model works and changes nothing. The host checks
# the model name before it reaches the VM and says every result in its own
# sentences (A46).

# Stops with update-claude's usage line.
# Outputs:
#   The error it stops with to stderr.
update_claude::usage() {
  die "Usage: omarig update-claude [--now] |" \
    "omarig update-claude --check <model>"
}

# Asks the VM once whether a model works with the user's Claude account, and
# prints the answer. Nothing reaches the VM before the name passed
# RESTART_MODEL_RE (A46).
# Globals:
#   RESTART_MODEL_RE, VM_LINES, VM_LINES_STATUS (read)
# Arguments:
#   $1: the model, an alias or a full model ID
# Outputs:
#   One line to stdout, or the error it stops with to stderr.
# Returns:
#   0 only when the model works.
update_claude::check() {
  local word rest LC_ALL=C
  [[ "$1" =~ ${RESTART_MODEL_RE} ]] || update_claude::usage
  require_running
  vm_lines "$(vm_command omarig-vm model-check "$1")" </dev/null || true
  word=${VM_LINES%%$'\n'*}
  rest=${VM_LINES#*$'\n'}
  [[ "${rest}" != "${VM_LINES}" ]] || rest=''
  case ${VM_LINES_STATUS} in
    0 | 1) update_claude::say "$1" "${word}" "${rest%%$'\n'*}" ;;
    255) restart::fail 1 ;;
    2 | 127) restart::fail 2 ;;
    *) restart::fail 4 ;;
  esac
}

# Puts the Claude Code version installed in the VM into UPDATE_CLAUDE_VER, or
# nothing when the answer has another shape. Stops when the VM can't be
# reached or has no Claude Code.
# Globals:
#   RESTART_VERSION_RE, VM_LINES, VM_LINES_STATUS (read)
#   UPDATE_CLAUDE_VER (changed)
# Outputs:
#   The error it stops with to stderr.
update_claude::version() {
  local LC_ALL=C
  UPDATE_CLAUDE_VER=""
  vm_lines "$(vm_command claude --version)" </dev/null || true
  case ${VM_LINES_STATUS} in
    255) restart::fail 1 ;;
    127)
      die "Claude Code is not installed in the VM; run $(omarig_cmd) setup"
      ;;
    *) ;;
  esac
  UPDATE_CLAUDE_VER=${VM_LINES%%[[:space:]]*}
  [[ "${UPDATE_CLAUDE_VER}" =~ ${RESTART_VERSION_RE} ]] || UPDATE_CLAUDE_VER=""
}

# Runs setup's update script in the VM; its lines pass through the filter
# (A11). Stops, with nothing restarted, when the update failed.
# Globals:
#   VM_DIR (read)
# Outputs:
#   The script's lines to stdout; the error it stops with to stderr.
update_claude::update() {
  local rc=0 cmd script="${VM_DIR}/update-claude.sh"
  cmd=$(vm_command env "OMARIG_CMD=$(omarig_cmd)" OMARIG_NO_HINT=1 \
    UPDATE_CLAUDE_STRICT=1 UPDATE_CLAUDE_RETRY=update-claude \
    bash "${script}")
  # A script from before this command ignores UPDATE_CLAUDE_STRICT and would
  # hide a failed update.
  cmd="grep -qs UPDATE_CLAUDE_STRICT ${script} || exit 127; ${cmd}"
  filtered vm_ssh "${cmd}" </dev/null || rc=$?
  case ${rc} in
    0) ;;
    3) die "Claude Code was not updated. Nothing was restarted." ;;
    127)
      die "The VM's update script is missing or out of date; run" \
        "$(omarig_cmd) setup, which also updates Claude Code."
      ;;
    *) restart::fail 1 ;;
  esac
}

# Loads the Claude seats of every team and the kernel (restart's RS_* arrays).
# Globals:
#   PICK_NAME (read)
#   RESTART_ARG, RESTART_RIGS (changed)
# Outputs:
#   The error it stops with to stderr.
# Returns:
#   0 if a Claude seat runs, 1 if none does.
update_claude::load() {
  local rc=0
  restart::teams
  [[ "${#PICK_NAME[@]}" -gt 0 ]] || return 1
  RESTART_RIGS=("${PICK_NAME[@]}")
  # shellcheck disable=SC2034 # read by restart::wait_quiet (restart-wait.sh)
  RESTART_ARG="--all "
  restart::load || rc=$?
  [[ "${rc}" = 0 ]] || restart::fail "${rc}"
  restart::has_seats
}

# Tells whether the seats need a restart: this run changed the version, or a
# running Claude seat has another one than the installed (setup updated it
# before, or a busy team kept an earlier run from restarting). A seat whose
# version can't be read doesn't count.
# Globals:
#   RS_KIND, RS_SEAT, RS_STATE, RS_VER (read)
# Arguments:
#   $1: the version before the update, or empty
#   $2: the version installed now
# Returns:
#   0 if they do, 1 otherwise.
update_claude::decide() {
  local i
  [[ -z "$1" ]] || [[ "$1" = "$2" ]] || return 0
  for ((i = 0; i < ${#RS_SEAT[@]}; i++)); do
    [[ "${RS_KIND[i]}" = claude ]] && [[ "${RS_STATE[i]}" != stopped ]] \
      || continue
    [[ "${RS_VER[i]}" = - ]] || [[ "${RS_VER[i]}" = "$2" ]] || return 0
  done
  return 1
}

# Says which rigs' seats are restarted next.
# Globals:
#   RESTART_RIGS (read)
# Arguments:
#   $1: 1 for --now
# Outputs:
#   One line to stdout.
update_claude::announce() {
  local i n=${#RESTART_RIGS[@]} list=""
  for ((i = 0; i < n; i++)); do
    if [[ "${i}" = 0 ]]; then
      list=${RESTART_RIGS[i]}
    elif [[ "${i}" = $((n - 1)) ]]; then
      list="${list} and ${RESTART_RIGS[i]}"
    else list="${list}, ${RESTART_RIGS[i]}"; fi
  done
  if [[ "$1" = 1 ]]; then
    printf 'Next: restart the Claude seats of %s now.\n' "${list}"
  else
    printf 'Next: restart the Claude seats of %s once they are quiet %s\n' \
      "${list}" "(--now: at once)."
  fi
}

# Prints the host's own line for model-check's word. The VM's text appears only
# as the reason after failed, through strip_ctl and cut at 200 characters (A46,
# as A42).
# Arguments:
#   $1: the model
#   $2: the VM's word
#   $3: the second line of its answer
# Outputs:
#   One line to stdout, or the error it stops with to stderr.
# Returns:
#   0 only for works.
update_claude::say() {
  local o why
  o=$(omarig_cmd)
  case $2 in
    works) printf 'Model %s works with your Claude account.\n' "$1" ;;
    failed)
      why=$(printf '%s\n' "$3" | strip_ctl)
      why=${why:-no reason given}
      die "Model $1 did not work: ${why:0:200}"
      ;;
    timeout)
      die "Model $1: no answer in time; check the network (${o} doctor)"
      ;;
    no-claude) die "Claude Code is not installed in the VM; run ${o} setup" ;;
    *) restart::fail 4 ;;
  esac
}

# Prints update-claude's entry in omarig --help (help::usage puts it under its
# group's heading).
# Outputs:
#   Its result to stdout.
update_claude::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  update-claude [--now]
                     Update Claude Code in the VM, then restart the Claude
                     seats of every team and the kernel once they are quiet,
                     same conversations, if one runs an older version.
                     --now: don't wait for quiet teams
  update-claude --check <model>
                     Test whether a model works with your Claude account;
                     changes nothing, sends one short request through it
EOF
  printf '%s' "${text}"
}

# Updates Claude Code in the VM and restarts the seats that need it, or checks
# a model.
# Globals:
#   UPDATE_CLAUDE_VER (read)
# Arguments:
#   $@: [--now] or --check <model>
# Outputs:
#   Progress and the report to stdout; the error it stops with to stderr.
# Returns:
#   0 when nothing had to be restarted or every Claude seat was, or the model
#   works; otherwise 1.
update_claude::main() {
  local now=0 before
  if [[ "${1:-}" = --check ]]; then
    [[ $# -eq 2 ]] || update_claude::usage
    update_claude::check "$2"
    return
  fi
  if [[ $# -gt 0 ]]; then
    [[ $# -eq 1 ]] && [[ "$1" = --now ]] || update_claude::usage
    now=1
  fi
  require_running
  update_claude::version
  before=${UPDATE_CLAUDE_VER}
  update_claude::update
  update_claude::version
  [[ -n "${UPDATE_CLAUDE_VER}" ]] \
    || die "Claude Code's version could not be read; nothing was restarted" \
      "($(omarig_cmd) doctor)"
  if ! update_claude::load; then
    printf 'No Claude seat is running; nothing to restart.\n'
    return 0
  fi
  if ! update_claude::decide "${before}" "${UPDATE_CLAUDE_VER}"; then
    printf 'All Claude seats already run %s; nothing restarted.\n' \
      "${UPDATE_CLAUDE_VER}"
    return 0
  fi
  update_claude::announce "${now}"
  restart::run "${now}"
}
