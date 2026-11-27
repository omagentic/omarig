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

echo "Secrets"
SEC="$WORK/home/.config/omarig/secrets"
V1='v4lue-0123456789!#$%&()*+,./:;<=>?@[\]^_`{|}~'
# mode <path>: the permission bits in octal (portable, unlike stat's flags)
mode() { python3 -c 'import os, sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777)[2:])' "$1"; }
printf '%s\n' "$V1" | h secret-set API_TOKEN
expect "set: says it's stored" '^stored API_TOKEN$'
expect "set: directory 0700" '^700$' <(mode "$SEC")
expect "set: file 0600" '^600$' <(mode "$SEC/API_TOKEN")
h secret-get API_TOKEN
printf '%s' "$V1" >"$WORK/want"; printf 'exit=0\n' >>"$WORK/want"
if cmp -s "$WORK/want" "$OUT"; then PASS=$((PASS + 1)); echo "  ok    get: exactly the stored value, no newline"
else FAIL=$((FAIL + 1)); echo "  FAIL  get: exactly the stored value, no newline"; fi
chmod 755 "$SEC"
printf 'second-value-0123\n' | h secret-set API_TOKEN
expect "set again: says it replaced the value" '^replaced API_TOKEN$'
expect "set again: the directory is 0700 again" '^700$' <(mode "$SEC")
h secret-get API_TOKEN
expect "set again: get returns the new value" '^second-value-0123exit=0$'
expect_not "set again: no temp file left" '\.new' <(ls -a "$SEC")
printf 'no-newline-value' | h secret-set OTHER_KEY
expect "a value without a trailing newline is taken" '^stored OTHER_KEY$'
h secret-list
expect "list: names, sorted" '^API_TOKEN$' <(head -n 1 "$OUT")
expect "list: second name" '^OTHER_KEY$' <(sed -n 2p "$OUT")
expect_not "list: never a value" 'second-value|no-newline'
touch "$SEC/not-a-name" "$SEC/.API_TOKEN.new"
h secret-list
expect_not "list: files that aren't names are left out" 'not-a-name|\.new'
rm -f "$SEC/not-a-name" "$SEC/.API_TOKEN.new"
for bad in 'short' 'has a space in it' "$(printf 'tab\there-0123')" 'umlaut-ä-0123456' "$(printf 'two\nlines-01234')"; do
  printf '%s\n' "$bad" | h secret-set BAD_VALUE
  expect "value refused, rule named: $(printf '%s' "$bad" | head -n1)" 'the value must be one line of 8 to 8192 printable ASCII'
done
expect_not "a refused value never appears in the message" 'lines-01234'
[ ! -e "$SEC/BAD_VALUE" ] && expect_not "a refused value isn't stored" . /dev/null
head -c 8193 /dev/zero | tr '\0' a | h secret-set LONG_VALUE
expect "value over 8192 characters refused" 'the value (is too long|must be)'
head -c 8192 /dev/zero | tr '\0' a | h secret-set LONG_VALUE
expect "value of exactly 8192 characters taken" '^stored LONG_VALUE$'
: | h secret-set EMPTY_VALUE
expect "empty value refused" 'the value must be'
for bad in 'lower' '1STARTS_WITH_DIGIT' '../ESCAPE' 'A;id' "A$(printf '%064d' 0)"; do
  printf 'value-0123456789\n' | h secret-set "$bad"
  expect "name refused: $bad" "a secret's name is A-Z, 0-9 and _"
done
expect_not "a refused name creates no file" '1STARTS|ESCAPE|lower' <(ls -a "$SEC")
h secret-remove OTHER_KEY
expect "remove: says so" '^removed OTHER_KEY$'
[ ! -e "$SEC/OTHER_KEY" ] && expect_not "remove: the file is gone" . /dev/null
h secret-remove OTHER_KEY
expect "remove a missing name: says missing and fails" '^missing OTHER_KEY$'
expect "remove a missing name: exit 1" '^exit=1$'
h secret-get OTHER_KEY
expect "get a missing name: names the fix" 'omarig secret set OTHER_KEY'

echo "secrets: in rigs.yaml"
team $'secrets:\n  - API_TOKEN\n  - JIRA_API_TOKEN'
h rigs-up
expect "rigs up: a missing secret names the fix" '^Note: secret JIRA_API_TOKEN is not set\. On the host: omarig secret set JIRA_API_TOKEN$'
expect_not "rigs up: a set secret isn't reported" 'secret API_TOKEN is not set'
expect "rigs up: carries on without the secret" 'rig up .*--name team-a --yes' "$CALLS"
h secret-check
expect "check: directory mode" '^dir 700$'
expect "check: file mode" '^file API_TOKEN 600$'
expect "check: declared but missing" '^missing JIRA_API_TOKEN$'
chmod 644 "$SEC/API_TOKEN"
h secret-check
expect "check: a wrong file mode is reported as it is" '^file API_TOKEN 644$'
chmod 000 "$SEC/API_TOKEN"
h secret-check
expect "check: mode 000 keeps three digits" '^file API_TOKEN 000$'
chmod 600 "$SEC/API_TOKEN"
team $'secrets:\n  - jira-token'
h rigs-up
expect "rigs.yaml: invalid secret name rejected" 'rigs.yaml: secrets: `jira-token` must be A-Z, 0-9 and _'
expect_not "rigs.yaml: invalid secret name: nothing runs" 'rig up' "$CALLS"
team $'secrets:\n  - API_TOKEN\n  - API_TOKEN'
h rigs-up
expect "rigs.yaml: duplicate secret name rejected" 'duplicate secret name: API_TOKEN'
team $'secrets: API_TOKEN'
h rigs-up
expect "rigs.yaml: secrets must be a list" '`secrets:` must be a list'
h secret-check
expect "check with an invalid rigs.yaml: fails" '^exit=1$'
rm -rf "$WORK/home/rigs"

echo "attach: the seat's status for herdr-app"
# A fake daemon answers the routes `rig ps` reads; the seat's activity comes from a file the
# fake attach changes right after it wrote half a sequence or half a UTF-8 character.
ATT="$WORK/attach"
mkdir -p "$ATT/bin"
cat >"$ATT/daemon.py" <<'EOF'
import http.server, json, sys
class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/api/ps":
            body = [{"name": "my-team", "rigId": "R1"}]
        elif self.path == "/api/rigs/R1/nodes":
            with open(sys.argv[1]) as f:
                state = f.read().strip()
            body = [{"canonicalSessionName": "dev@my-team", "runtime": "claude-code", "agentActivity": {"state": state}},
                    {"canonicalSessionName": "other@my-team", "runtime": "x;y", "agentActivity": {"state": "running"}}]
        else:
            self.send_response(404); self.end_headers(); return
        self.send_response(200); self.end_headers(); self.wfile.write(json.dumps(body).encode())
    def log_message(self, *args):
        pass
server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
with open(sys.argv[2], "w") as f:
    f.write(str(server.server_port))
server.serve_forever()
EOF
echo running >"$ATT/state"
python3 "$ATT/daemon.py" "$ATT/state" "$ATT/port" &
DAEMON_PID=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$ATT/port" ] && break; sleep 0.2; done
cat >"$ATT/bin/rig" <<EOF
#!/bin/sh
case "\$1 \$2" in
  "status --json") echo '{"daemon":{"port":'"\$(cat '$ATT/port')"'}}' ;;
  "terminal attach")
    printf 'hello '; sleep 0.8
    printf '\033[3'; echo idle >'$ATT/state'; sleep 0.8; printf '1mX'; sleep 0.8
    printf '\303'; echo needs_input >'$ATT/state'; sleep 0.8; printf '\251'
    echo unknown >'$ATT/state'; sleep 0.8
    echo " args: \$*"; exit 3 ;;
esac
EOF
chmod +x "$ATT/bin/rig"
# at <args…>: the helper's attach in a terminal (pty.spawn); its bytes as a Python literal in $OUT
at() {
  HOME="$WORK/home" PATH="$ATT/bin:/usr/bin:/bin" OMARIG_ATTACH_POLL=0.2 python3 -c \
    'import pty, sys; sys.exit(pty.spawn(sys.argv[1:]) >> 8)' \
    python3 -I "$WORK/opt/omarig-vm" attach "$@" </dev/null >"$ATT/raw" 2>&1
  echo "exit=$?" >>"$ATT/raw"
  python3 -c 'import sys; print(repr(open(sys.argv[1], "rb").read()))' "$ATT/raw" >"$OUT"
  [ "$VERBOSE" = 1 ] && { echo "--- omarig-vm attach $*"; cat "$OUT"; }
  return 0
}
at dev@my-team --read-only
expect "attach: rig terminal attach with the seat and --read-only" 'args: terminal attach dev@my-team --read-only'
expect "attach: working while the seat runs" 'hello \\x1b\]7501;state=working:app=claude-code\\x1b'
expect "attach: idle only after the cut sequence is complete" '\\x1b\[31mX\\x1b\]7501;state=idle:app=claude-code'
expect "attach: waiting only after the cut character is complete" '\\xc3\\xa9\\x1b\]7501;state=blocked:app=claude-code'
expect_not "attach: an unknown activity sends nothing" 'state=unknown'
expect "attach: the status is cleared at the end" '\\x1b\]7501;state=clear\\x1b.*exit=3'
expect_not "attach: no traceback" 'Traceback'
kill "$DAEMON_PID" 2>/dev/null
h attach 'dev@my-team;id'
expect "attach: invalid seat name refused" 'usage: omarig-vm attach <seat@rig>'
h attach dev@my-team --force
expect "attach: unknown option refused" 'usage: omarig-vm attach <seat@rig>'

echo "Template"
# The commented tools: examples in templates/team-rigs/rigs.yaml must pass validation.
rm -rf "$WORK/home/rigs" && cp -R "$REPO_ROOT/templates/team-rigs" "$WORK/home/rigs"
sed -i.bak -e 's/^# tools:$/tools:/' -e 's/^#   - \([^ ]*\).*/  - \1/' "$WORK/home/rigs/rigs.yaml"
h rigs-up
expect "template's tool examples are valid" '^mise use -g --yes java@.* go@.* rust@.* dotnet@.* ruby@' "$CALLS"
rm -rf "$WORK/home/rigs" && cp -R "$REPO_ROOT/templates/team-rigs" "$WORK/home/rigs"
sed -i.bak -e 's/^# secrets:$/secrets:/' -e 's/^#  - \([A-Z][A-Z0-9_]*\).*/  - \1/' "$WORK/home/rigs/rigs.yaml"
h rigs-up
expect "template's secrets example is valid" '^Note: secret [A-Z_]+ is not set'


echo
echo "vm-helper: $PASS ok, $FAIL failed"
[ "$FAIL" = 0 ]
