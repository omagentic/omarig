#!/usr/bin/env bash
# Test of the VM-side helper vm/omarig-vm without a VM: runs it with a sandbox HOME
# and stubs for rig and mise that only record their calls. Covers rigs.yaml
# validation (tools, repos), the example team, local repos and tool installation.
#
#   tests/vm-helper.sh        all cases
#   tests/vm-helper.sh -v     also print each run's output
# shellcheck disable=SC2016 # for the whole file: stub bodies expand when the stub runs
set -uo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
VERBOSE=0
[ "${1:-}" = -v ] && VERBOSE=1
PASS=0 FAIL=0

python3 -c 'import yaml' 2>/dev/null || { echo "vm-helper test: PyYAML missing, skipped"; exit 0; }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
# Same layout as in the VM: the helper with the example team next to it.
mkdir -p "$WORK/opt" "$WORK/bin" "$WORK/home"
cp "$REPO_ROOT/vm/omarig-vm" "$WORK/opt/"
cp -R "$REPO_ROOT/templates/team-rigs" "$WORK/opt/example"
CALLS="$WORK/calls"
# Writes a fake command into the test PATH.
stub() { printf '#!/bin/sh\n%s\n' "$2" >"$WORK/bin/$1"; chmod +x "$WORK/bin/$1"; }
stub rig "echo \"rig \$*\" >> '$CALLS'
[ \"\$1 \$2\" = 'ps --json' ] && echo '[{\"name\":\"kernel\",\"status\":\"running\"}]'
exit 0"
stub mise "echo \"mise \$*\" >> '$CALLS'"
OUT="$WORK/out"

# h <args…>: run the helper; output in $OUT, calls in $CALLS
h() {
  : >"$CALLS"
  HOME="$WORK/home" PATH="$WORK/bin:/usr/bin:/bin" python3 -I "$WORK/opt/omarig-vm" "$@" >"$OUT" 2>&1
  echo "exit=$?" >>"$OUT"
  [ "$VERBOSE" = 1 ] && { echo "--- omarig-vm $*"; cat "$OUT" "$CALLS"; }
  return 0
}
# Passes if the output (or the given file) matches the pattern.
expect() {
  if grep -qE -- "$2" "${3:-$OUT}"; then PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"
  else FAIL=$((FAIL + 1)); printf '  FAIL  %s (no match for /%s/)\n' "$1" "$2"; fi
}
# Passes if the output (or the given file) doesn't match the pattern.
expect_not() {
  if grep -qE -- "$2" "${3:-$OUT}"; then FAIL=$((FAIL + 1)); printf '  FAIL  %s (unexpected /%s/)\n' "$1" "$2"
  else PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"; fi
}
# team <rigs.yaml body>: a team rigs repo in ~/rigs with the example's spec and agents
team() {
  rm -rf "$WORK/home/rigs"
  cp -R "$REPO_ROOT/templates/team-rigs" "$WORK/home/rigs"
  printf 'version: 1\n%s\nrigs:\n  - name: team-a\n    spec: rigs/example-team/rig.yaml\n' "$1" >"$WORK/home/rigs/rigs.yaml"
}

echo "Example team"
h rigs-up --example
expect "starts the example team" 'rig up .*example-team/rig.yaml --name example-team --yes' "$CALLS"
expect "project repo without url: empty local repo" 'no url in rigs.yaml, creating an empty local repo'
if [ -d "$WORK/home/work/example-project/.git" ]; then PASS=$((PASS + 1)); echo "  ok    local repo exists"
else FAIL=$((FAIL + 1)); echo "  FAIL  local repo exists"; fi
expect_not "no tools: mise is not called" 'mise use' "$CALLS"
h rigs-up --bogus
expect "unknown option rejected" 'usage: omarig-vm rigs-up \[--example\]'

echo "tools in rigs.yaml"
team $'tools:\n  - go@1.23.4\n  - rust@1.83.0'
h rigs-up
expect "tools installed with mise, in one call" '^mise use -g --yes go@1.23.4 rust@1.83.0$' "$CALLS"
expect "shims refreshed" '^mise reshim$' "$CALLS"
expect "tools come before the rigs" '^mise reshim$' <(sed -n "1,/^rig up/p" "$CALLS")
team $'tools:\n  - github:some-org/some-cli@v2.1.0'
h rigs-up
expect "backend without checksums: note" 'Note: github:some-org/some-cli@v2.1.0 comes from a backend without'
team $'tools:\n  - go'
h rigs-up
expect "missing version: stops with an example" 'must be <tool>@<version> with a fixed version'
expect_not "missing version: installs nothing" 'mise use' "$CALLS"
team $'tools:\n  - go@latest'
h rigs-up
expect "latest: stops and says how to list versions" 'needs a fixed version instead of `latest` \(list them: mise ls-remote go\)'
team $'tools:\n  - "go@1.23; rm -rf ~"'
h rigs-up
expect "shell characters rejected" 'must be <tool>@<version>'
expect_not "shell characters: nothing runs" '.' "$CALLS"

echo "Robustness"
# rig ps without JSON (daemon starting, error text): a clear message, no traceback.
stub rig "echo \"rig \$*\" >> '$CALLS'; echo 'daemon not reachable'; exit 0"
team ''
h rigs-up
expect "rig ps without JSON: clear message" 'rig ps --json returned no JSON'
expect_not "rig ps without JSON: no traceback" 'Traceback'
stub rig "echo \"rig \$*\" >> '$CALLS'
[ \"\$1 \$2\" = 'ps --json' ] && echo '[{\"name\":\"kernel\",\"status\":\"running\"}]'
exit 0"
# The forges file is writable by agents: broken lines are skipped, not a crash of doctor.
stub gh "echo \"gh \$*\" >> '$CALLS'; echo machine-user"
mkdir -p "$WORK/home/.config/omarig"
printf 'github github.com\nbroken\ngithub a b c\ngitlab $(id)\n\n' >"$WORK/home/.config/omarig/forges"
h forge-status
expect "forge-status: valid line reported" '^gh github.com: machine-user$'
expect_not "forge-status: broken lines don't crash it" 'Traceback'
expect "forge-status: exits 0" '^exit=0$'

echo "Template"
# The commented tools: examples in templates/team-rigs/rigs.yaml must pass validation.
rm -rf "$WORK/home/rigs" && cp -R "$REPO_ROOT/templates/team-rigs" "$WORK/home/rigs"
sed -i.bak -e 's/^# tools:$/tools:/' -e 's/^#   - \([^ ]*\).*/  - \1/' "$WORK/home/rigs/rigs.yaml"
h rigs-up
expect "template's tool examples are valid" '^mise use -g --yes java@.* go@.* rust@.* dotnet@.* ruby@' "$CALLS"

echo
echo "vm-helper: $PASS ok, $FAIL failed"
[ "$FAIL" = 0 ]
