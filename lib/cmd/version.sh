# shellcheck shell=bash
# omarig version.

# Prints version's entry in omarig --help (help::usage puts it under its
# group's heading).
# Outputs:
#   Its result to stdout.
version::help() {
  local text
  IFS= read -r -d '' text <<'EOF' || true
  version            Show the installed omarig version: the release tag (v0.3.0), the
                     tag plus commits after it (v0.3.0-4-g1a2b3c4), or the commit
                     when no release tag is reachable
EOF
  printf '%s' "${text}"
}

# Prints the version of this checkout from its nearest release tag (vX.Y.Z;
# other tags don't count). Takes no arguments; reads only this checkout,
# nothing from the VM.
# Globals:
#   REPO_ROOT (read)
# Outputs:
#   The version to stdout; the error it stops with to stderr.
version::main() {
  local described
  git -C "${REPO_ROOT}" rev-parse --git-dir >/dev/null 2>&1 \
    || die "${REPO_ROOT} is not a git checkout, so its version is unknown"
  if described=$(git -C "${REPO_ROOT}" describe --tags \
    --match 'v[0-9]*.[0-9]*.[0-9]*' --exclude 'v*[!0-9.]*' 2>/dev/null); then
    printf 'omarig %s\n' "${described}"
  else
    printf 'omarig (no release tag; commit %s)\n' \
      "$(git -C "${REPO_ROOT}" rev-parse --short HEAD)"
  fi
}
