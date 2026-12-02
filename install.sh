#!/usr/bin/env bash
# omarig installer.
#
#   curl -fsSL https://raw.githubusercontent.com/omagentic/omarig/main/install.sh | bash
#
# Clones omarig (or updates an existing clone), creates config.env from the
# example, and runs host/install.sh: host dependencies, the `omarig` command in
# ~/.local/bin and, after asking, the Claude Code skill. It does not create the
# VM; that is `omarig setup`, after you have looked at config.env.
#
# Environment:
#   OMARIG_DIR   where to clone omarig (default: ~/.local/share/omarig)
#   OMARIG_REF   branch or tag to check out (default: main)
#   OMARIG_REPO  git URL (default: https://github.com/omagentic/omarig.git)
#   OMARIG_YES=1 answer all prompts with yes
set -euo pipefail

# Everything runs from main(), called on the last line: a download cut off
# halfway can't execute a partial script. main stays one function over 40
# lines on purpose (OMARIG-21): its helpers are nested in it for the same
# reason, so nothing runs before the whole script has arrived.
# Globals:
#   OMARIG_DIR, OMARIG_REF, OMARIG_REPO, OMARIG_YES (read)
# Arguments:
#   None (the script's arguments are not used)
# Outputs:
#   Progress lines and text to stdout; the error it stops with to stderr.
main() {
  local dir=${OMARIG_DIR:-${HOME}/.local/share/omarig}
  local ref=${OMARIG_REF:-main}
  local repo=${OMARIG_REPO:-https://github.com/omagentic/omarig.git}

  # Prints a progress line.
  say() { printf '==> %s\n' "$*"; }
  # Prints an error and exits.
  fail() {
    printf 'omarig install: %s\n' "$*" >&2
    exit 1
  }

  for c in git curl bash; do
    command -v "${c}" >/dev/null 2>&1 \
      || fail \
        "${c} is missing. Install it first (macOS: xcode-select --install)."
  done
  case $(uname -s) in
    Linux | Darwin)
      ;;
    *)
      fail "unsupported operating system: $(uname -s)"
      ;;
  esac

  if [[ -d "${dir}/.git" ]]; then
    [[ -f "${dir}/bin/omarig" ]] \
      || fail "${dir} is a git repository but not omarig. Set OMARIG_DIR to" \
        "another path."
    say "Updating omarig in ${dir}"
    git -C "${dir}" fetch --quiet origin "${ref}"
    git -C "${dir}" checkout --quiet "${ref}"
    git -C "${dir}" merge --quiet --ff-only FETCH_HEAD \
      || fail \
        "local changes or commits in ${dir} block the update. Resolve them," \
        "then run the installer again."
  elif [[ -e "${dir}" ]] && [[ -n "$(ls -A "${dir}" 2>/dev/null)" ]]; then
    fail "${dir} exists and is not an omarig clone. Set OMARIG_DIR to" \
      "another path."
  else
    say "Cloning omarig (${ref}) into ${dir}"
    mkdir -p "$(dirname "${dir}")"
    git clone --quiet --branch "${ref}" "${repo}" "${dir}"
  fi

  if [[ ! -f "${dir}/config.env" ]]; then
    cp "${dir}/config.example.env" "${dir}/config.env"
    say "Created ${dir}/config.env from the example"
  fi

  # Prompts in host/install.sh read from the terminal: stdin is this script
  # here.
  local args=()
  [[ "${OMARIG_YES:-0}" = 1 ]] && args+=(--yes)
  if [[ -r /dev/tty ]] && { : </dev/tty; } 2>/dev/null; then
    "${dir}/host/install.sh" "${args[@]+"${args[@]}"}" </dev/tty
  else
    if [[ "${OMARIG_YES:-0}" != 1 ]]; then
      # long-line: printf's format string is one argument
      printf '\nNote: no terminal available, so questions are answered with "no" and the steps\n'
      # long-line: printf's format string is one argument
      printf 'they guard are skipped (see the warnings). Run omarig setup in a terminal later,\n'
      printf 'or set OMARIG_YES=1 to answer yes.\n\n'
    fi
    "${dir}/host/install.sh" "${args[@]+"${args[@]}"}"
  fi

  cat <<EOF

omarig is installed in ${dir}.

Next steps:
  1. Edit ${dir}/config.env
     (at least RIGS_REPO_URL and the git identity of the agents' machine account)
  2. omarig setup     creates and provisions the VM; prints the VM's SSH key
  3. Follow the steps it prints (machine account, omarig login, rigs pull/up)

Update later with: omarig self-update
Docs: https://github.com/omagentic/omarig
EOF
  case ":${PATH}:" in
    *":${HOME}/.local/bin:"*) ;;
    # long-line: printf's format string is one argument
    *) printf '\nNote: ~/.local/bin is not in your PATH. Add it, or run %s/bin/omarig directly.\n' "${dir}" ;;
  esac
}

main "$@"
