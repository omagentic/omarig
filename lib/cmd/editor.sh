# shellcheck shell=bash
# omarig editor.

# Prints editor's entry in omarig --help (help::usage puts it under its
# group's heading).
# Outputs:
#   Its result to stdout.
editor::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  editor [vscode|zed] [dir]
                     Open a VM directory in VS Code or Zed over SSH (default ~/work;
                     a relative dir is taken below ~/work)
EOF
  printf '%s' "${text}"
}

# Opens a VM directory in VS Code or Zed over SSH.
# Globals:
#   AGENT_USER, SSH_ALIAS (read)
# Arguments:
#   $1: the app (optional, default vscode)
#   $2: the folder (optional, default /home/${AGENT_USER}/work)
# Outputs:
#   Progress lines to stdout; the error it stops with to stderr.
editor::main() {
  local app=${1:-vscode} dir=${2:-/home/${AGENT_USER}/work}
  case ${dir} in /*) ;; *) dir="/home/${AGENT_USER}/work/${dir}" ;; esac
  ssh -G "${SSH_ALIAS}" 2>/dev/null | grep -qi "^hostname 127.0.0.1" \
    || die "the editor resolves ${SSH_ALIAS} through ~/.ssh/config: add the" \
      "include (SETUP.md), e.g. by running omarig setup"
  require_running
  case ${app} in
    vscode | code)
      command -v code >/dev/null 2>&1 \
        || die "VS Code's 'code' command is missing (VS Code: Shell Command:" \
          "Install 'code' command in PATH)"
      info "VS Code needs the Remote - SSH extension" \
        "(ms-vscode-remote.remote-ssh)"
      code --remote "ssh-remote+${SSH_ALIAS}" "${dir}"
      ;;
    zed)
      command -v zed >/dev/null 2>&1 \
        || die "Zed's 'zed' command is missing (Zed: cli: install)"
      zed "ssh://${SSH_ALIAS}${dir}"
      ;;
    *) die "Usage: omarig editor [vscode|zed] [dir]" ;;
  esac
}
