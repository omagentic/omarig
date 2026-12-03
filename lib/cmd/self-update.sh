# shellcheck shell=bash
# omarig self-update.

# Prints self-update's entry in omarig --help (help::usage puts it under its
# group's heading).
# Outputs:
#   Its result to stdout.
self_update::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  self-update [--yes]
                     Update omarig (git pull --ff-only in its repo), then run setup
                     for this VM: host tools, VM provisioning and the Claude Code
                     skill. Names the checkout's other VMs, to set up one by one.
EOF
  printf '%s' "${text}"
}

# Pulls the latest omarig once and runs setup with the new code for the selected
# VM; that setup then names the checkout's other VMs (OMARIG_SELF_UPDATE, an
# internal flag, not a setting).
# Globals:
#   REPO_ROOT, SELECTED_VM (read)
# Arguments:
#   $@: all arguments
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
self_update::main() {
  git -C "${REPO_ROOT}" rev-parse --git-dir >/dev/null 2>&1 \
    || die \
      "${REPO_ROOT} is not a git checkout; update it the way you installed" \
      "it, then run omarig setup"
  local before after
  before=$(git -C "${REPO_ROOT}" rev-parse HEAD)
  info "Updating omarig in ${REPO_ROOT} (git pull --ff-only)"
  git -C "${REPO_ROOT}" pull --ff-only \
    || die \
      "git pull failed (local commits or changes in ${REPO_ROOT}?). Resolve" \
      "it, then run omarig self-update again"
  after=$(git -C "${REPO_ROOT}" rev-parse HEAD)
  if [[ "${before}" = "${after}" ]]; then
    info "omarig is up to date ($(git -C "${REPO_ROOT}" describe --always))"
  else
    info "omarig updated:" "$(git -C "${REPO_ROOT}" log --oneline \
      "${before}..${after}" | wc -l | tr -d ' ') new commit(s)"
  fi
  # The new code runs setup (this process still has the old script loaded).
  OMARIG_SELF_UPDATE=1 exec "${REPO_ROOT}/bin/omarig" \
    ${SELECTED_VM:+--vm "${SELECTED_VM}"} setup "$@"
}
