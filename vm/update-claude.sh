#!/usr/bin/env bash
# Updates Claude Code in the VM with `claude update` and prints what changed.
# Runs as the agent user, from provision-user.sh on every setup and from
# omarig update-claude (OMARIG-115). A failed or slow update is a warning,
# not an error: the installed version keeps working. Expects nothing but the
# environment: OMARIG_CMD (the omarig command the hints name, default omarig),
# OMARIG_NO_HINT (set: print the result line only), UPDATE_CLAUDE_SECONDS (the
# time limit, default 120), UPDATE_CLAUDE_STRICT (1: exit 3 after a failed
# update), UPDATE_CLAUDE_RETRY (the omarig command the warning says to run
# again, default setup).
set -euo pipefail

# Prints the installed Claude Code version, or nothing when it can't be read.
# Globals:
#   None
# Arguments:
#   None
# Outputs:
#   The version (for example 2.1.355) to stdout, when it has that form.
# Returns:
#   0 always.
claude_version() {
  local v
  v=$(claude --version 2>/dev/null | cut -d' ' -f1) || true
  if [[ "${v}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    printf '%s\n' "${v}"
  fi
  return 0
}

# Runs `claude update` under the time limit, with its output in a file. A
# claude that ignores TERM is killed 5 s later.
# Globals:
#   UPDATE_CLAUDE_SECONDS (read)
# Arguments:
#   $1: the file for claude's output.
# Outputs:
#   None (the output goes to the file).
# Returns:
#   The exit status of claude update; 124 (137 when it had to be killed) when
#   the time limit ended it.
run_update() {
  local log=$1
  timeout -k 5 "${UPDATE_CLAUDE_SECONDS:-120}" claude update </dev/null \
    >"${log}" 2>&1
}

# Prints the warning for a failed update, with its reason and the fix.
# Globals:
#   OMARIG_CMD, UPDATE_CLAUDE_RETRY, UPDATE_CLAUDE_SECONDS (read)
# Arguments:
#   $1: the exit status of claude update; $2: the file of its output; $3: the
#   version that stays installed.
# Outputs:
#   Two lines to stdout. The reason is claude's last line with control
#   characters removed, or the time limit. The filter runs in the VM, so it
#   is cosmetic: the host has to filter what the VM prints (OMARIG-117).
# Returns:
#   0 always.
report_failure() {
  local rc=$1 log=$2 stays=$3 reason
  if [[ "${rc}" -eq 124 || "${rc}" -eq 137 ]]; then
    reason="timed out after ${UPDATE_CLAUDE_SECONDS:-120} s"
  else
    reason=$(tail -n 1 "${log}" | tr -cd '[:print:]' | cut -c1-200)
    reason=${reason:-no output}
  fi
  printf '==> Warning: could not update Claude Code (it stays at %s): %s\n' \
    "${stays}" "${reason}"
  printf 'Run %s %s again when the network is back.\n' "${OMARIG_CMD}" \
    "${UPDATE_CLAUDE_RETRY:-setup}"
  return 0
}

# Prints the restart hint after a new version: which seats still run the old one
# and the command that restarts them (omarig restart, OMARIG-114).
# Globals:
#   OMARIG_CMD, OMARIG_NO_HINT (read)
# Arguments:
#   $1: the version the running seats still use.
# Outputs:
#   Two lines to stdout, unless OMARIG_NO_HINT is set.
# Returns:
#   0 always.
print_hint() {
  if [[ -n "${OMARIG_NO_HINT:-}" ]]; then
    return 0
  fi
  printf '    Running seats keep using %s until they restart.' "$1"
  printf ' This restarts them in their conversations once each team is quiet:\n'
  printf '      %s restart --all\n' "${OMARIG_CMD}"
  return 0
}

# Updates Claude Code if it is installed, and prints the result.
# Globals:
#   OMARIG_CMD (set to omarig when unset), UPDATE_CLAUDE_STRICT (read)
# Arguments:
#   none (any argument is a wrong call: usage, status 2)
# Outputs:
#   The result line (or the warning) to stdout.
# Returns:
#   0 after an update, a failure or a missing claude; 2 on a wrong call; 3
#   after a failure with UPDATE_CLAUDE_STRICT=1.
main() {
  if [[ $# -gt 0 ]]; then
    echo "usage: update-claude.sh (takes no arguments)" >&2
    return 2
  fi
  if ! command -v claude >/dev/null 2>&1; then
    return 0
  fi
  OMARIG_CMD=${OMARIG_CMD:-omarig}
  local old new rc=0 log
  old=$(claude_version)
  log=$(mktemp)
  # shellcheck disable=SC2064 # the path is fixed now: locals are gone at exit
  trap "rm -f -- '${log}'" EXIT
  run_update "${log}" || rc=$?
  new=$(claude_version)
  if [[ "${rc}" -ne 0 ]]; then
    report_failure "${rc}" "${log}" "${new:-${old:-unknown}}"
    [[ "${UPDATE_CLAUDE_STRICT:-}" != 1 ]] || return 3
  elif [[ -z "${old}" || -z "${new}" ]]; then
    echo "==> Claude Code (version unknown)"
  elif [[ "${old}" == "${new}" ]]; then
    echo "==> Claude Code ${new} (unchanged)"
  else
    echo "==> Claude Code ${old} → ${new}"
    print_hint "${old}"
  fi
  return 0
}

main "$@"
