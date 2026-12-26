#!/usr/bin/env bash
# Commit hook test: runs .githooks/pre-commit and .gitleaks.toml in throwaway repos with a
# sandbox HOME and no global git config. Covers the identity check (noreply passes; a private
# author or committer is blocked, once when they are the same; the override; no identity), a
# missing gitleaks, and the real gitleaks on staged changes (a secret and a foreign e-mail
# address are blocked; placeholders, noreply and SSH URLs pass; # gitleaks:allow; --no-verify).
# Nothing outside the sandbox changes.
#
#   tests/hooks.sh        all cases
#   tests/hooks.sh -v     also print each run's output
#
# Needs gitleaks (host/install.sh --dev). Examples that look like a secret or a private address
# are put together at run time, so this file passes the scan it tests.
# shellcheck disable=SC2016 # for the whole file: some messages hold literal $ and quotes
set -uo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
VERBOSE=0
[ "${1:-}" = -v ] && VERBOSE=1
PASS=0 FAIL=0
EXTRA=""

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/home"
# Git reads only the sandbox's config, never the host's (~/.config/git, ~/.gitconfig, /etc/gitconfig).
export XDG_CONFIG_HOME="$WORK/xdg" GIT_CONFIG_GLOBAL="$WORK/gitconfig" GIT_CONFIG_NOSYSTEM=1

# gitleaks is a hard requirement, like shellcheck for the smoke test.
GL=$(command -v gitleaks || true)
if [ -z "$GL" ]; then
  echo "hooks test: gitleaks missing (host/install.sh --dev)"
  exit 1
fi
# A mise shim needs mise's configuration in $HOME, which the sandbox below doesn't have: the shim
# would report "not a valid shim" and every hook run would look like a finding. Use the real binary.
case $GL in
  */mise/shims/*)
    if command -v mise >/dev/null 2>&1; then GL=$(mise which gitleaks 2>/dev/null || echo "$GL"); fi
    ;;
esac
# A PATH with git and the system tools but no gitleaks, for the case that it is missing.
mkdir -p "$WORK/nogl"
for f in /usr/bin/*; do
  case ${f##*/} in gitleaks) ;; *) ln -s "$f" "$WORK/nogl/${f##*/}" ;; esac
done

# Runs a command in the sandbox: no global or system config, no identity from the environment,
# the PATH of $HOOK_PATH, and the extra variable in $EXTRA if there is one (NAME=value).
# shellcheck disable=SC2086 # $EXTRA is empty or one NAME=value
sbox() {
  env -u GIT_AUTHOR_NAME -u GIT_AUTHOR_EMAIL -u GIT_COMMITTER_NAME -u GIT_COMMITTER_EMAIL \
    HOME="$WORK/home" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null \
    PATH="${HOOK_PATH:-$PATH}" $EXTRA "$@"
}
# Runs git in the sandbox.
sgit() { sbox git "$@"; }

# new_repo <name> <email>: a repo with the hook turned on, the repo's gitleaks config and one
# staged file without findings; leaves its path in $R.
new_repo() {
  R="$WORK/$1"
  mkdir -p "$R"
  sgit -C "$R" init -q .
  sgit -C "$R" config user.name Tester
  sgit -C "$R" config user.email "$2"
  sgit -C "$R" config core.hooksPath "$REPO_ROOT/.githooks"
  cp "$REPO_ROOT/.gitleaks.toml" "$R/"
  echo "nothing to see" >"$R/a.txt"
  sgit -C "$R" add .gitleaks.toml a.txt
}

# try <name> <command…>: runs a command, keeps its output and status for the checks.
try() {
  local name=$1
  shift
  "$@" >"$WORK/$name.out" 2>&1
  echo "exit=$?" >>"$WORK/$name.out"
  OUT="$WORK/$name.out"
  [ "$VERBOSE" = 1 ] && { echo "--- $name"; cat "$OUT"; }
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
# expect <description> <grep -E pattern>: the last run's output matches.
expect() {
  if grep -qE -- "$2" "$OUT"; then PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"
  else FAIL=$((FAIL + 1)); printf '  FAIL  %s (no match for /%s/)\n' "$1" "$2"; fi
}
# expect_not <description> <grep -E pattern>: the last run's output doesn't match.
expect_not() {
  if grep -qE -- "$2" "$OUT"; then FAIL=$((FAIL + 1)); printf '  FAIL  %s (unexpected /%s/)\n' "$1" "$2"
  else PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"; fi
}
# expect_commits <description> <number>: the repo $R has that many commits.
expect_commits() {
  local n
  n=$(sgit -C "$R" rev-list --all --count 2>/dev/null || echo 0)
  if [ "$n" = "$2" ]; then PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"
  else FAIL=$((FAIL + 1)); printf '  FAIL  %s (%s commits, expected %s)\n' "$1" "$n" "$2"; fi
}

echo "Identity"
HOOK_PATH="$(dirname "$GL"):$PATH"
new_repo clean 1+tester@users.noreply.github.com
try clean sgit -C "$R" commit -q -m "clean commit"
expect "noreply address, nothing found: the commit is made" '^exit=0$'
expect_commits "noreply address: one commit" 1
new_repo web noreply@github.com
try web sgit -C "$R" commit -q -m "commit"
expect "noreply@github.com is accepted" '^exit=0$'

new_repo private me@private.example.com
try private sgit -C "$R" commit -q -m "private"
expect "private author: blocked" '^exit=1$'
expect "private author: says which address and why" 'commit blocked: the author e-mail me@private\.example\.com is not a GitHub noreply$'
expect "private author: names the fix" "git config --local user\\.email '<id>\\+<user>@users\\.noreply\\.github\\.com'"
expect "private author: names the override" 'OMARIG_ALLOW_ANY_EMAIL=1'
expect_commits "private author: no commit" 0
n=$(grep -c 'commit blocked: the' "$OUT")
[ "$n" = 1 ] && echo "one message when author and committer are the same" >"$WORK/one" || echo "$n messages" >"$WORK/one"
OUT="$WORK/one"
expect "private author and committer the same: one message, not two" '^one message'

new_repo committer 1+tester@users.noreply.github.com
EXTRA=GIT_COMMITTER_EMAIL=me@private.example.com try committer sgit -C "$R" commit -q -m "committer"
expect "private committer: blocked" '^exit=1$'
expect "private committer: says it is the committer" 'commit blocked: the committer e-mail me@private\.example\.com'
expect_not "private committer: the author is not blamed" 'the author e-mail'

new_repo override me@private.example.com
EXTRA=OMARIG_ALLOW_ANY_EMAIL=1 try override sgit -C "$R" commit -q -m "override"
expect "OMARIG_ALLOW_ANY_EMAIL=1: the commit is made" '^exit=0$'

new_repo noid 1+tester@users.noreply.github.com
sgit -C "$R" config --unset user.email
sgit -C "$R" config user.useConfigOnly true
try noid sbox sh -c 'cd "$1" && exec "$2"' _ "$R" "$REPO_ROOT/.githooks/pre-commit"
expect "no identity: blocked, says so" 'commit blocked: no author identity'
expect "no identity: names the fix" "git config --local user\\.email"

echo "gitleaks"
new_repo nogl 1+tester@users.noreply.github.com
HOOK_PATH="$WORK/nogl" try nogl sgit -C "$R" commit -q -m "no gitleaks"
expect "gitleaks missing: blocked, names the fix" 'commit blocked: gitleaks is not installed\. Run host/install\.sh --dev'
expect "gitleaks missing: says how to skip" '--no-verify'
expect_commits "gitleaks missing: no commit" 0

HOOK_PATH="$(dirname "$GL"):$PATH"
new_repo secret 1+tester@users.noreply.github.com
printf 'key=AKIA%s\n' 'IOSFODNN7EXAMPLF' >"$R/keys.txt"
sgit -C "$R" add keys.txt
try secret sgit -C "$R" commit -q -m "secret"
expect "a secret in the staged changes: blocked" '^exit=1$'
expect "a secret: says what and where" 'File: +keys\.txt'
expect "a secret: the value is redacted" 'REDACTED'
expect_not "a secret: the value is not printed" 'IOSFODNN7'
expect "a secret: names the way on" "commit blocked: gitleaks found something in the staged changes"
expect_commits "a secret: no commit" 0

new_repo foreign 1+tester@users.noreply.github.com
printf 'write to someone@%s\n' 'gmail.com' >"$R/notes.txt"
sgit -C "$R" add notes.txt
try foreign sgit -C "$R" commit -q -m "foreign"
expect "a foreign e-mail address in a file: blocked" '^exit=1$'
expect "a foreign e-mail address: the rule is named" 'RuleID: +e-mail-address'
expect_not "a foreign e-mail address: not printed" 'someone@gmail'

new_repo placeholders 1+tester@users.noreply.github.com
{
  printf 'a: x@%s\n' 'example.com'
  printf 'b: hi@sub.%s\n' 'example.org'
  printf 'c: 12345+x@users.%s\n' 'noreply.github.com'
  printf 'd: noreply@%s\n' 'github.com'
  printf 'e: git@%s:org/repo.git\n' 'github.com'
} >"$R/ok.txt"
sgit -C "$R" add ok.txt
try placeholders sgit -C "$R" commit -q -m "placeholders"
expect "placeholder, noreply and SSH-URL addresses pass" '^exit=0$'

new_repo allow 1+tester@users.noreply.github.com
printf 'write to someone@%s # gitleaks:allow\n' 'gmail.com' >"$R/notes.txt"
sgit -C "$R" add notes.txt
try allow sgit -C "$R" commit -q -m "allowed"
expect "# gitleaks:allow on the line: the commit is made" '^exit=0$'

new_repo skip 1+tester@users.noreply.github.com
printf 'key=AKIA%s\n' 'IOSFODNN7EXAMPLF' >"$R/keys.txt"
sgit -C "$R" add keys.txt
try skip sgit -C "$R" commit -q --no-verify -m "skipped"
expect "git commit --no-verify skips the hook" '^exit=0$'

# OMARIG-95: every git call of this suite saw only the sandbox's config.
sb=$(git_sandbox)
if [ "$sb" = sandboxed ]; then PASS=$((PASS + 1)); printf '  ok    %s\n' "git is sandboxed"
else FAIL=$((FAIL + 1)); printf '  FAIL  git is sandboxed (%s)\n' "$sb"; fi

echo
echo "hooks: $PASS ok, $FAIL failed"
[ "$FAIL" = 0 ]
