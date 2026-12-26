# shellcheck shell=bash
# The help text (omarig --help): the header and the group headings. Each
# command's entry comes from its module (<ns>::help); a group can hold commands
# of several modules.

# Prints the help text: the header, then each group's heading and the entries of
# its commands, in the order they always had.
# Globals:
#   REPO_ROOT (read)
# Outputs:
#   Its result to stdout.
help::usage() {
  printf '%s\n\n%s\n%s\n%s\n' \
    "omarig – OpenRig isolated in a Lima VM (${REPO_ROOT})" \
    "Usage: omarig [--vm <name>] <command> [options]" \
    "Without --vm, a command is for this checkout's default VM (VM_NAME in" \
    "config.env); --vm <name> chooses another one (README \"A second VM\")."
  help::group "Setup" setup::help config::help addon::help
  help::group "Keyboard menu" desktop::help menu::help
  help::group "VM" up::help down::help status::help shell::help \
    editor::help vm::help
  help::group "OpenRig (inside the VM)" rig::help attach::help resume::help \
    restart::help update_claude::help logs::help ui::help
  help::group "Signing in to Claude Code (inside the VM)" login::help
  help::group "The agents' own git account (see docs/agent-identity.md)" \
    git_setup::help forge_login::help git_token::help
  # long-line: one quoted heading
  help::group "Secrets for the agents (tokens for Jira, a registry, a monitoring service, …)" \
    secret::help
  help::group "Team rigs" rigs::help put::help
  help::group "Seats in herdr-app" open::help bridge::help diff::help
  help::group "Checks" doctor::help help::ssh_config
  help::group "omarig itself" version::help self_update::help \
    self_destroy::help uninstall::help
  printf '\n%s\n' "See README.md (cheatsheet) and SETUP.md."
}

# Prints a blank line, a group's heading and its commands' entries.
# Arguments:
#   $1: the heading
#   $@: the functions that print the entries (after shift)
# Outputs:
#   Its result to stdout.
help::group() {
  local f
  printf '\n%s\n' "$1"
  shift
  for f in "$@"; do "${f}"; done
}

# Prints ssh-config's entry in omarig --help: the command has no module of its
# own (bin/omarig prints the path).
# Outputs:
#   Its result to stdout.
help::ssh_config() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  ssh-config         Print the path of the SSH config for lima-<vm>
EOF
  printf '%s' "${text}"
}
