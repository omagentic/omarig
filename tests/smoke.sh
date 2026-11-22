#!/usr/bin/env bash
# Smoke test for omarig.
#
#   tests/smoke.sh               static checks (+ VM checks if the VM is running)
#   tests/smoke.sh --restart     additionally: omarig down && omarig up, then check again
#   tests/smoke.sh --herdr       additionally: omarig open and the web UI → bridge → herdr tab path
#
# The VM checks expect: omarig setup, login, rigs pull && rigs up done.
# Checks switched off for the whole file:
#   SC2016 ($ in single quotes): the bash -c snippets get their arguments as "$1".
#   SC2030/SC2031 (variable changed in a subshell): render_variant changes REPO_ROOT there on purpose.
# shellcheck disable=SC2016,SC2030,SC2031
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
# shellcheck source=../lib/common.sh
. "$REPO_ROOT/lib/common.sh"
OMARIG="$REPO_ROOT/bin/omarig"

RESTART=0 HERDR=0
for a in "$@"; do
  case $a in
    --restart) RESTART=1 ;;
    --herdr) HERDR=1 ;;
    *) die "unknown option: $a" ;;
  esac
done

PASS=0 FAIL=0
# Counts and prints a passed check.
t_ok() { printf '  ok    %s\n' "$*"; PASS=$((PASS + 1)); }
# Counts and prints a failed check.
t_bad() { printf '  FAIL  %s\n' "$*"; FAIL=$((FAIL + 1)); }
# Runs a command and counts it as passed or failed.
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then t_ok "$d"; else t_bad "$d"; fi; }

# ── 1. ShellCheck ────────────────────────────────────────────────────────────
echo "ShellCheck"
scripts=$(cd "$REPO_ROOT" && grep -rlE '^#!/usr/bin/env (bash|sh)' install.sh bin host lib vm tests templates || true)
if command -v shellcheck >/dev/null 2>&1; then
  for f in $scripts; do
    check "shellcheck $f" shellcheck -x -P "$REPO_ROOT/$(dirname "$f")" "$REPO_ROOT/$f"
  done
else
  t_bad "shellcheck missing (host/install.sh --dev)"
fi
# shellcheck disable=SC2086 # one argument per script path (no spaces in them)
check "script conventions: comments, reading order (details: tests/lint-scripts.py)" \
  bash -c 'cd "$1" && shift && python3 -I tests/lint-scripts.py "$@"' _ "$REPO_ROOT" $scripts

# ── 2. Render the template ───────────────────────────────────────────────────
echo "Lima template"
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT
# Renders the Lima template from the example config with the web UI on or off.
render_variant() {
  # render_variant <ui on|off>
  (
    cp "$REPO_ROOT/config.example.env" "$tmpdir/config.env"
    cp "$REPO_ROOT/versions.env" "$tmpdir/"
    REPO_ROOT_REAL=$REPO_ROOT
    mkdir -p "$tmpdir/lima"
    cp "$REPO_ROOT_REAL/lima/omarig.yaml.tmpl" "$tmpdir/lima/"
    REPO_ROOT=$tmpdir
    load_config
    UI_PORT_FORWARD=$1
    render_lima_yaml
    cat "$RENDERED_YAML"
  )
}
y=$(render_variant on)
check "default: mounts: []" grep -qx 'mounts: \[\]' <<<"$y"
check "default: forwardAgent false" grep -q 'forwardAgent: false' <<<"$y"
check "default: containerd off" bash -c '[ "$(grep -A2 "^containerd:" <<<"$1" | grep -c ": false")" = 2 ]' _ "$y"
check "default: only port $UI_PORT forwarded" grep -q "\"guestPort\": $UI_PORT" <<<"$y"
check "default: host port is not 7433" bash -c '! grep -q "\"hostPort\": 7433" <<<"$1"' _ "$y"
check "default: no placeholders left" bash -c '! grep -v "^[[:space:]]*#" <<<"$1" | grep -q @@' _ "$y"
y=$(render_variant off)
check "UI off: no forwarding" bash -c '! grep -q guestPort\" <<<"$1"' _ "$y"
check "template: mounts fixed to [] (no placeholder)" grep -qx 'mounts: \[\]' "$REPO_ROOT/lima/omarig.yaml.tmpl"
check "code: no mountPoint/location definitions" bash -c '! grep -rn -e mountPoint -e "\"location\"" "$1/bin" "$1/lib" "$1/host"' _ "$REPO_ROOT"
if command -v python3 >/dev/null 2>&1 && python3 -c 'import yaml' 2>/dev/null; then
  check "rendered YAML is valid" python3 -c 'import sys,yaml; yaml.safe_load(sys.stdin)' <<<"$y"
fi

# ── Installer (stubbed, no host changes) ─────────────────────────────────────
echo "Installer"
check "host/install.sh on apt/pacman/dnf/zypper and its failure paths (details: tests/installer.sh)" \
  "$REPO_ROOT/tests/installer.sh"
echo "VM helper (stubbed, no VM)"
check "rigs.yaml validation, tools, example team (details: tests/vm-helper.sh)" "$REPO_ROOT/tests/vm-helper.sh"
echo "CLI (stubbed, no VM)"
check "pass-through, setup checks, herdr-app tabs, keyboard menu, status --short (details: tests/cli.sh)" "$REPO_ROOT/tests/cli.sh"
echo "Omarchy integration (stubbed, sandbox HOME)"
check "hotkey and bar icon: added once, backup, taken key, Hyprland errors (details: tests/desktop.sh)" "$REPO_ROOT/tests/desktop.sh"

# ── 3. Team template ─────────────────────────────────────────────────────────
echo "Team rigs template"
if command -v rig >/dev/null 2>&1; then
  check "rig spec validate example-team" rig spec validate "$REPO_ROOT/templates/team-rigs/rigs/example-team/rig.yaml"
else
  echo "  (rig not on the host – validation runs in the VM during rigs up)"
fi

# ── 4. VM ────────────────────────────────────────────────────────────────────
vm_checks() {
  echo "VM: omarig doctor"
  if "$OMARIG" doctor; then t_ok "omarig doctor"; else t_bad "omarig doctor"; fi
  echo "VM: interfaces"
  check "ssh $SSH_ALIAS rig ps --json (no login shell)" ssh "$SSH_ALIAS" rig ps --json
  local ps
  ps=$(ssh "$SSH_ALIAS" rig ps --json)
  check "kernel running" python3 -c 'import json,sys; r={x["name"]:x for x in json.loads(sys.argv[1])}; assert r["kernel"]["status"]=="running"' "$ps"
  check "example-team running" python3 -c 'import json,sys; r={x["name"]:x for x in json.loads(sys.argv[1])}; assert r["example-team"]["status"]=="running"' "$ps"
  check "dashboard session operator-human@kernel present" ssh "$SSH_ALIAS" rig ps --nodes --rig kernel --json --fields canonicalSessionName \| grep -q operator-human@kernel
  check "seat orch-lead@example-team readable (rig capture)" ssh "$SSH_ALIAS" rig capture orch-lead@example-team --lines 5
}

if [ ! -f "$REPO_ROOT/config.env" ]; then
  echo "config.env missing – VM checks skipped."
else
  load_config
  if ! command -v limactl >/dev/null 2>&1 || [ "$(vm_status)" != Running ]; then
    echo "VM $VM_NAME is not running – VM checks skipped."
  else
    vm_checks
    if [ "$HERDR" = 1 ]; then
      echo "herdr-app"
      if "$OMARIG" open orch-lead@example-team --read-only >/dev/null; then t_ok "omarig open orch-lead@example-team (herdr tab)"
      else t_bad "omarig open orch-lead@example-team"; fi
      # Web UI "Open in cmux" → cmux stand-in → omarig bridge → herdr-app tab
      log="${XDG_STATE_HOME:-$HOME/.local/state}/omarig/bridge-$VM_NAME.log"
      rig_id=$(ssh "$SSH_ALIAS" rig ps --json | python3 -c 'import json,sys; print([r["rigId"] for r in json.load(sys.stdin) if r["name"]=="example-team"][0])')
      before=$(grep -c "open dev-review@example-team" "$log" 2>/dev/null || true)
      check "bridge running" "$OMARIG" bridge status
      check "web UI open-cmux (dev.review)" curl -fsS -X POST "http://127.0.0.1:$UI_HOST_PORT/api/rigs/$rig_id/nodes/dev.review/open-cmux" -H 'Content-Type: application/json' -d '{}'
      sleep 5
      check "bridge opened dev-review@example-team" bash -c '[ "$(grep -c "open dev-review@example-team" "$1")" -gt "$2" ]' _ "$log" "${before:-0}"
      # Web UI "Open in herdr" → Herdr server in the VM → watcher → bridge
      before=$(grep -c "open orch-lead@example-team" "$log" 2>/dev/null || true)
      check "web UI terminal open, provider herdr" curl -fsS -X POST "http://127.0.0.1:$UI_HOST_PORT/api/terminal/open" -H 'Content-Type: application/json' -d '{"provider":"herdr","view":"rig:example-team"}'
      sleep 10
      check "bridge opened orch-lead@example-team (herdr)" bash -c '[ "$(grep -c "open orch-lead@example-team" "$1")" -gt "$2" ]' _ "$log" "${before:-0}"
      check "VM Herdr workspace closed again" bash -c '! ssh "$1" herdr workspace list | grep -q workspace_id' _ "$SSH_ALIAS"
    fi
    if [ "$RESTART" = 1 ]; then
      echo "Restart: omarig down && omarig up"
      if "$OMARIG" down && "$OMARIG" up; then t_ok "down/up"; else t_bad "down/up"; fi
      sleep 20
      vm_checks
    fi
  fi
fi

echo
echo "smoke: $PASS ok, $FAIL failed"
[ "$FAIL" -eq 0 ]
