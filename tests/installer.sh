#!/usr/bin/env bash
# Installer test without touching the host: runs host/install.sh against a
# sandbox HOME and a PATH with stubbed package managers, sudo, Lima, QEMU and
# herdr-app. Covers every supported package manager and the failure paths the
# installer must catch before acting (missing tools, outdated pacman database,
# unreachable mirror, no sudo, no package manager). Nothing is installed: the
# stubs only record what would run.
#
#   tests/installer.sh            all cases
#   tests/installer.sh -v         also print each case's output
#
# Linux only (the PATH sandbox links /usr/bin). The host/install.sh cases need a
# usable /dev/kvm, because the installer checks it for real.
# shellcheck disable=SC2016 # for the whole file: stub bodies expand when the stub runs
set -uo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
VERBOSE=0
[ "${1:-}" = -v ] && VERBOSE=1
PASS=0 FAIL=0

[ "$(uname -s)" = Linux ] || { echo "installer test: Linux only, skipped"; exit 0; }

WORK=$(mktemp -d)
# Git reads only the sandbox's config, never the host's (~/.config/git, ~/.gitconfig, /etc/gitconfig).
export XDG_CONFIG_HOME="$WORK/xdg" GIT_CONFIG_GLOBAL="$WORK/gitconfig" GIT_CONFIG_NOSYSTEM=1
SERVER_PID=""
# Stops the test's HTTP server and removes the sandbox.
cleanup() {
  if [ -n "$SERVER_PID" ]; then kill "$SERVER_PID" 2>/dev/null; fi
  rm -rf "$WORK"
}
trap cleanup EXIT

# A local HTTP server that answers 404 for everything: stands in for a mirror
# that no longer has the package versions of an outdated database.
mkdir -p "$WORK/www"
python3 -I -u -m http.server --bind 127.0.0.1 --directory "$WORK/www" 0 >"$WORK/www.log" 2>&1 &
SERVER_PID=$!
PORT=""
for _ in 1 2 3 4 5 6 7 8 9 10; do
  PORT=$(sed -n 's/.*port \([0-9][0-9]*\).*/\1/p' "$WORK/www.log" | head -n1)
  [ -n "$PORT" ] && break
  sleep 0.3
done
[ -n "$PORT" ] || { echo "installer test: could not start the local HTTP server"; exit 1; }

# The pinned shfmt checksum for this machine's architecture (the sum-ok option reports it).
SHFMT_PIN=$(bash -c '. "$1/lib/common.sh"; case $(uname -m) in aarch64|arm64) a=arm64 ;; *) a=amd64 ;; esac
  shfmt_sha256 "linux_$a"' _ "$REPO_ROOT")
# The pinned gitleaks checksum for this machine's architecture (the gl-sum-ok option reports it).
GITLEAKS_PIN=$(bash -c '. "$1/lib/common.sh"; case $(uname -m) in aarch64|arm64) a=arm64 ;; *) a=x64 ;; esac
  gitleaks_sha256 "linux_$a"' _ "$REPO_ROOT")
# A tarball with one file named gitleaks: what the curl-gl option serves as the download.
mkdir -p "$WORK/gl" && printf '#!/bin/sh\necho 8.30.1\n' >"$WORK/gl/gitleaks" && chmod +x "$WORK/gl/gitleaks"
tar -C "$WORK/gl" -czf "$WORK/gitleaks.tar.gz" gitleaks
# run_case <name> <tools to hide, comma-separated> <stubbed package managers> [options]
# options: root (id -u reports 0), stale (pacman -Sp names a URL that 404s),
#          offline (pacman -Sp names an unreachable URL), dev (runs --dev, shellcheck present),
#          shfmt / shfmt-old (shfmt 3.14.1 / 3.8.0 present), curl-fail (curl fails like with
#          no network), curl-junk (curl saves a wrong file), ro-bin (~/.local/bin not writable),
#          sum-ok (sha256sum reports the pinned shfmt checksum), bin-folder (~/.local/bin/shfmt is
#          a folder), curl-int (SIGTERM stops the run during the download), dev-sc (runs
#          --dev without a shellcheck, so its download runs). --dev cases have gitleaks 8.30.1
#          present, a sandbox git directory instead of the checkout's, and nothing to download
#          unless an option says so: gl-old (gitleaks 8.20.0 present), gl-missing (no gitleaks),
#          gl-bin-folder (~/.local/bin/gitleaks is a folder), gl-sum-ok (sha256sum reports the
#          pinned gitleaks checksum), curl-gl (curl serves a
#          gitleaks tarball), hooks-set (core.hooksPath is .githooks), hooks-other (core.hooksPath
#          is another folder), no-git (no git checkout), claude (~/.claude exists). Each case has
#          its own TMPDIR, so a temp folder left behind shows.
run_case() {
  local name=$1 hide=",$2," pms=",$3," opts=" ${4:-} " d f b
  d="$WORK/$name"
  mkdir -p "$d/bin" "$d/home"
  for f in /usr/bin/*; do
    b=${f##*/}
    case $hide in *",$b,"*) continue ;; esac
    case $b in sudo|apt-get|dnf|zypper|pacman|limactl|herdr-app|python|qemu-*) continue ;; esac
    ln -s "$f" "$d/bin/$b"
  done
  # rm first: never write through a link to a real binary
  stub() { rm -f "$d/bin/$1"; printf '#!/bin/sh\n%s\n' "$2" >"$d/bin/$1"; chmod +x "$d/bin/$1"; }
  # "Installs" the tools a package provides into the sandbox, so later checks see them.
  stub fake-install "for p in \"\$@\"; do case \$p in
      openssh*) ln -sf /usr/bin/ssh '$d/bin/ssh' ;;
      python*) ln -sf /usr/bin/python3 '$d/bin/python3' ;;
      gawk) ln -sf /usr/bin/gawk '$d/bin/awk' ;;
    esac; done"
  stub limactl 'echo "limactl version 2.3.0"'
  stub herdr-app 'echo "herdr-app 0.0-test"'
  stub "qemu-system-$(uname -m)" 'echo "QEMU emulator version 11"'
  stub qemu-img 'echo "qemu-img version 11"'
  case $hide in *,sudo,*) ;; *) stub sudo "echo \"sudo \$*\" >> '$d/calls'; '$d/bin/fake-install' \"\$@\"" ;; esac
  local url=""
  case $opts in
    *" stale "*) url="http://127.0.0.1:$PORT/pkg-1.0-1-x86_64.pkg.tar.zst" ;;
    *" offline "*) url="http://127.0.0.1:9/pkg-1.0-1-x86_64.pkg.tar.zst" ;;
  esac
  local m
  for m in apt-get dnf zypper pacman; do
    case $pms in *",$m,"*) ;; *) continue ;; esac
    if [ "$m" = pacman ]; then
      stub pacman "if [ \"\$1\" = -Sp ]; then ${url:+echo $url;} exit 0; fi; echo \"direct pacman \$*\" >> '$d/calls'"
    else
      stub "$m" "echo \"direct $m \$*\" >> '$d/calls'; '$d/bin/fake-install' \"\$@\""
    fi
  done
  case $opts in *" root "*) stub id '[ "$1" = -u ] && echo 0 || exec /usr/bin/id "$@"' ;; esac
  local args=""
  case $opts in
    *" dev "*) args=--dev; stub shellcheck 'echo "version: 0.11.0"' ;;
    *" dev-sc "*) args=--dev; stub shfmt 'echo v3.14.1' ;;
  esac
  case $opts in *" shfmt "*) stub shfmt 'echo v3.14.1' ;; *" shfmt-old "*) stub shfmt 'echo v3.8.0' ;; esac
  # --dev: gitleaks present unless an option says otherwise (no real download in any case).
  case $opts in
    *" dev "*|*" dev-sc "*)
      stub gitleaks 'echo 8.30.1'
      case $opts in *" gl-old "*) stub gitleaks 'echo 8.20.0' ;; *" gl-missing "*) rm -f "$d/bin/gitleaks" ;; esac ;;
  esac
  # --dev: a git directory of its own, so the installer never writes to the checkout's config.
  local gd=""
  case $opts in
    *" dev "*|*" dev-sc "*)
      gd="$d/gitdir"
      git init -q --bare "$gd" && git --git-dir="$gd" config core.bare false
      case $opts in
        *" hooks-set "*) git --git-dir="$gd" config core.hooksPath .githooks ;;
        *" hooks-other "*) git --git-dir="$gd" config core.hooksPath /elsewhere/hooks ;;
        *" no-git "*) gd="$d/none" ;;
      esac ;;
  esac
  case $opts in
    *" curl-fail "*) stub curl "echo \"curl \$*\" >> '$d/calls'; exit 22" ;;
    *" curl-junk "*) stub curl "echo \"curl \$*\" >> '$d/calls'
      while [ \$# -gt 0 ]; do [ \"\$1\" = -o ] && { echo junk > \"\$2\"; exit 0; }; shift; done" ;;
  esac
  case $opts in *" curl-gl "*) stub curl "echo \"curl \$*\" >> '$d/calls'
      while [ \$# -gt 0 ]; do [ \"\$1\" = -o ] && { cp '$WORK/gitleaks.tar.gz' \"\$2\"; exit 0; }; shift; done" ;; esac
  case $opts in *" gl-sum-ok "*) stub sha256sum "echo '$GITLEAKS_PIN  '\"\$1\"" ;; esac
  case $opts in *" ro-bin "*) mkdir -p "$d/home/.local/bin" && chmod 555 "$d/home/.local/bin" ;; esac
  case $opts in *" sum-ok "*) stub sha256sum "echo '$SHFMT_PIN  '\"\$1\"" ;; esac
  case $opts in *" curl-int "*) stub curl "echo \"curl \$*\" >> '$d/calls'; kill -TERM \$PPID; sleep 2; exit 143" ;; esac
  case $opts in *" bin-folder "*) mkdir -p "$d/home/.local/bin/shfmt/old" ;; esac
  case $opts in *" gl-bin-folder "*) mkdir -p "$d/home/.local/bin/gitleaks/old" ;; esac
  case $opts in *" claude "*) mkdir -p "$d/home/.claude" ;; esac
  mkdir -p "$d/tmp"
  # shellcheck disable=SC2086 # $args is empty or one option
  if [ -n "$gd" ]; then
    GIT_DIR="$gd" GIT_WORK_TREE="$REPO_ROOT" HOME="$d/home" PATH="$d/bin" TMPDIR="$d/tmp" OMARIG_YES=1 /usr/bin/bash "$REPO_ROOT/host/install.sh" $args >"$d/out" 2>&1
  else
    HOME="$d/home" PATH="$d/bin" TMPDIR="$d/tmp" OMARIG_YES=1 /usr/bin/bash "$REPO_ROOT/host/install.sh" $args >"$d/out" 2>&1
  fi
  echo "exit=$?" >>"$d/out"
  touch "$d/calls"
  CASE_DIR=$d
  [ "$VERBOSE" = 1 ] && { echo "--- $name"; cat "$d/out" "$d/calls"; }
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
# expect <description> <file: out|calls> <grep -E pattern>
expect() {
  if grep -qE -- "$3" "$CASE_DIR/$2"; then PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"
  else FAIL=$((FAIL + 1)); printf '  FAIL  %s (no match for /%s/ in %s)\n' "$1" "$3" "$2"; fi
}
# expect_not <description> <file> <pattern>
expect_not() {
  if grep -qE -- "$3" "$CASE_DIR/$2"; then FAIL=$((FAIL + 1)); printf '  FAIL  %s (unexpected /%s/ in %s)\n' "$1" "$3" "$2"
  else PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"; fi
}

echo "install.sh: the next steps (OMARIG-61)"
# A throwaway upstream with a stand-in host/install.sh: install.sh clones it and prints its next steps.
UP="$WORK/upstream"
mkdir -p "$UP/bin" "$UP/host"
cp "$REPO_ROOT/install.sh" "$REPO_ROOT/config.example.env" "$UP/"
printf '#!/bin/sh\n' >"$UP/bin/omarig"
printf '#!/bin/sh\necho stand-in host/install.sh\n' >"$UP/host/install.sh"
chmod +x "$UP/bin/omarig" "$UP/host/install.sh"
git -C "$UP" init -q -b main && git -C "$UP" add -A \
  && git -C "$UP" -c user.name=test -c user.email=test@example.invalid commit -qm upstream
# inst <case> [dir]: install.sh in a sandbox HOME, with that directory under it (.claude, .claude/skills/omarig).
inst() {
  CASE_DIR="$WORK/inst-$1"
  mkdir -p "$CASE_DIR/home"
  [ -z "${2:-}" ] || mkdir -p "$CASE_DIR/home/$2"
  HOME="$CASE_DIR/home" OMARIG_DIR="$CASE_DIR/omarig" OMARIG_REPO="$UP" OMARIG_YES=1 \
    bash "$REPO_ROOT/install.sh" </dev/null >"$CASE_DIR/out" 2>&1
  echo "exit=$?" >>"$CASE_DIR/out"
  [ "$VERBOSE" = 1 ] && cat "$CASE_DIR/out"
  return 0
}
inst skill .claude/skills/omarig
expect "next steps: installed" out '^exit=0$'
expect "next steps: 1 is omarig setup, no repo needed" out '^  1\. omarig setup     creates the VM; the example team runs without a repo$'
expect "next steps: 2 is the sentence for Claude Code" out '^  2\. For your own team, ask Claude Code on this computer:$'
expect "next steps: the sentence to copy" out '^     "Create my first omarig team rigs repo"$'
expect_not "next steps: no config.env editing, identity, SSH key or machine account" out 'Edit .*config\.env|git identity|SSH key|machine account'
inst noskill .claude
expect "without the skill: install it first" out '2\. For your own team, install the omarig skill first; answer yes when this asks:$'
expect "without the skill: the command on its own line, ready to paste" out '^       rm -f ~/\.config/omarig/skill-declined && omarig setup$'
expect "without the skill: then the sentence" out '^     then ask Claude Code: "Create my first omarig team rigs repo"\.$'
expect "without the skill: the template" out "^     Or start from the template $WORK/inst-noskill/omarig/templates/team-rigs\$"
inst noclaude
expect "without Claude Code: only the template" out "^  2\. For your own team, start from the template $WORK/inst-noclaude/omarig/templates/team-rigs\$"
expect_not "without Claude Code: no skill command" out 'skill-declined'

echo "install.sh: an update brings release tags (OMARIG-69)"
# A tag set upstream on a commit the clone already has: a fetch with a refspec doesn't follow tags,
# so the update fetches them explicitly; omarig version reads them.
git -C "$UP" -c user.name=test -c user.email=test@example.invalid tag -a v0.1.0 -m "omarig v0.1.0" HEAD
inst skill .claude/skills/omarig
expect "update: installed again" out '^exit=0$'
expect "update: took the update path" out 'Updating omarig in'
git -C "$CASE_DIR/omarig" tag -l >"$CASE_DIR/tags"
expect "update: the backfilled tag arrived" tags '^v0\.1\.0$'
git -C "$UP" -c user.name=test -c user.email=test@example.invalid commit -q --allow-empty -m later
git -C "$UP" -c user.name=test -c user.email=test@example.invalid tag -f -a v0.1.0 -m moved HEAD >/dev/null
inst skill .claude/skills/omarig
expect "a tag moved upstream: the update still finishes" out '^exit=0$'
check_tag=$(git -C "$CASE_DIR/omarig" rev-parse 'v0.1.0^{commit}')
[ "$check_tag" = "$(git -C "$UP" rev-parse HEAD)" ] && echo moved >"$CASE_DIR/moved"
expect "a tag moved upstream: origin's tag wins" moved '^moved$'

# OMARIG-95: the suite's git calls see only the sandbox's config.
sb=$(git_sandbox)
if [ "$sb" = sandboxed ]; then PASS=$((PASS + 1)); printf '  ok    %s\n' "git is sandboxed"
else FAIL=$((FAIL + 1)); printf '  FAIL  git is sandboxed (%s)\n' "$sb"; fi

# host/install.sh checks /dev/kvm for real; without it only the cases above run.
if ! { [ -r /dev/kvm ] && [ -w /dev/kvm ]; }; then
  echo "installer: $PASS ok, $FAIL failed (host/install.sh cases skipped: /dev/kvm not usable)"
  [ "$FAIL" = 0 ]; exit
fi

echo "Package managers"
run_case arch ssh,python3 pacman
expect "pacman: ssh via openssh" calls '^sudo pacman -S --needed --noconfirm openssh$'
expect "pacman: python3 via python" calls '^sudo pacman -S --needed --noconfirm python$'
run_case debian ssh,python3 apt-get
expect "apt: refreshes the index first" calls '^sudo apt-get update -q$'
expect "apt: ssh via openssh-client" calls '^sudo apt-get install -y openssh-client$'
expect "apt: python3" calls '^sudo apt-get install -y python3$'
run_case fedora ssh,python3,pacman dnf
expect "dnf: ssh via openssh-clients" calls '^sudo dnf install -y openssh-clients$'
expect "dnf: python3" calls '^sudo dnf install -y python3$'
run_case suse ssh,python3,pacman zypper
expect "zypper: ssh via openssh-clients" calls '^sudo zypper --non-interactive install openssh-clients$'
expect "zypper: python3" calls '^sudo zypper --non-interactive install python3$'

echo "Nothing missing"
run_case complete - pacman
expect "finishes" out '^exit=0$'
expect_not "installs nothing" calls '.'
expect "python3 found" out '==> Python 3'

echo "The host-test skill is not installed (OMARIG-131, A47)"
run_case skills - pacman claude
HOME="$CASE_DIR/home" PATH="$CASE_DIR/bin" TMPDIR="$CASE_DIR/tmp" /usr/bin/bash "$REPO_ROOT/host/install.sh" --yes >"$CASE_DIR/out2" 2>&1
echo "exit=$?" >>"$CASE_DIR/out2"
expect "the first run installs the omarig skill" out 'Claude Code skill omarig installed'
expect "a second run with --yes finishes" out2 '^exit=0$'
ls -A "$CASE_DIR/home/.claude/skills" >"$CASE_DIR/skills"
expect "the omarig skill is there" skills '^omarig$'
expect_not "no other skill is there, omarig-host-test neither" skills '^omarig.|^[^o]'

echo "omarig through the link"
# The link the installer made, run from another folder: bin/omarig finds its modules (lib/cmd).
link="$CASE_DIR/home/.local/bin/omarig"
root=$(cd "$(dirname "$(readlink "$link")")/.." && pwd -P)
{ [ -d "$root/lib/cmd" ] && echo "lib/cmd present"
  (cd "$REPO_ROOT" && ls lib/cmd/*.sh) | while read -r m; do [ -f "$root/$m" ] || echo "missing $m"; done; } >"$CASE_DIR/modules"
(cd "$WORK" && HOME="$CASE_DIR/home" PATH="$CASE_DIR/bin" "$link" --help >"$CASE_DIR/help" 2>&1; echo "exit=$?" >>"$CASE_DIR/help")
expect "the link points to a checkout with lib/cmd" modules '^lib/cmd present$'
expect_not "every module the checkout has is there" modules 'missing'
expect "omarig --help through the link exits 0" help '^exit=0$'
expect "omarig --help through the link prints the usage" help '^omarig – OpenRig isolated in a Lima VM'

echo "Failure paths"
run_case stale ssh pacman stale
expect "outdated pacman database: clear instruction" out 'package database .* is older than the mirror'
expect "outdated pacman database: names the fix" out "omarchy-update|sudo pacman -Syu"
expect_not "outdated pacman database: pacman is not run" calls 'pacman -S '
expect "outdated pacman database: stops" out '^exit=1$'
run_case offline ssh pacman offline
expect "unreachable mirror: clear instruction" out 'mirror is not reachable'
expect_not "unreachable mirror: pacman is not run" calls 'pacman -S '
run_case nopm ssh,pacman -
expect "no package manager: lists packages per distribution" out 'Debian/Ubuntu: openssh-client \| Arch: openssh'
expect "no package manager: stops" out '^exit=1$'
run_case root ssh,sudo apt-get root
expect "root without sudo: runs the package manager directly" calls '^direct apt-get install -y openssh-client$'
run_case nosudo ssh,sudo apt-get
expect "user without sudo: prints the root command" out 'sudo missing. Run as root: apt-get install -y openssh-client'
expect "user without sudo: stops" out '^exit=1$'
run_case nopython python3 pacman stale
expect "python3 missing, install impossible: warns, doesn't stop" out "python3 still missing"
expect "python3 missing, install impossible: finishes" out '^exit=0$'

echo "Developer tools (--dev): shfmt"
run_case dev-present - pacman "dev shfmt"
expect "shfmt present: reported" out '==> shfmt v3\.14\.1 present'
expect_not "shfmt present: nothing downloaded" calls '^curl '
expect "shfmt present: finishes" out '^exit=0$'
run_case dev-old - pacman "dev shfmt-old"
expect "another shfmt version: kept, with a warning" out 'tests/smoke.sh expects shfmt 3\.14\.1'
expect_not "another shfmt version: nothing downloaded" calls '^curl '
run_case dev-offline - pacman "dev curl-fail"
expect "shfmt download fails: one line that names the fix" out 'Download of shfmt_v3\.14\.1_linux_[a-z0-9]* failed \(network\?\)\. Run host/install\.sh --dev again later'
expect "shfmt download fails: smoke will report it" out 'shfmt not installed: tests/smoke\.sh will report it'
expect "shfmt download fails: the rest finishes" out '^exit=0$'
expect "shfmt download fails: from the pinned release" calls "^curl -fsSL --proto =https --proto-redir =https https://github\\.com/mvdan/sh/releases/download/v3\\.14\\.1/shfmt_v3\\.14\\.1_linux_"
run_case dev-badsum - pacman "dev curl-junk"
expect "shfmt with a wrong checksum: stops and says so" out 'checksum of shfmt_v3\.14\.1_linux_[a-z0-9]* does not match the pin in lib/common\.sh; nothing installed'
expect "shfmt with a wrong checksum: stops" out '^exit=1$'
[ ! -e "$CASE_DIR/home/.local/bin/shfmt" ] && echo none >"$CASE_DIR/installed" || echo present >"$CASE_DIR/installed"
expect "shfmt with a wrong checksum: nothing installed" installed '^none$'
run_case dev-robin - pacman "dev ro-bin"
expect ".local/bin not writable: caught before the download, names the fix" out "Can't write to ~/\.local/bin\. Fix its permissions \(chmod u\+w ~/\.local/bin\)"
expect_not ".local/bin not writable: nothing downloaded" calls '^curl '
chmod 755 "$CASE_DIR/home/.local/bin"
run_case dev-install - pacman "dev curl-junk sum-ok"
expect "shfmt with a matching checksum: installed" out '==> shfmt 3\.14\.1 installed \(~/\.local/bin/shfmt\)'
stat -c %a "$CASE_DIR/home/.local/bin/shfmt" >"$CASE_DIR/mode" 2>&1
expect "shfmt with a matching checksum: in ~/.local/bin, executable" mode '^755$'
ls -A "$CASE_DIR/tmp" >"$CASE_DIR/left"
expect_not "shfmt installed: no temp folder left" left '.'
expect "shfmt installed: the rest finishes" out '^exit=0$'
run_case dev-nosum sha256sum,shasum pacman "dev curl-junk"
expect "no checksum tool: the run stops" out '^exit=[1-9]'
ls -A "$CASE_DIR/tmp" >"$CASE_DIR/left"
expect_not "no checksum tool: no temp folder left" left '.'
[ ! -e "$CASE_DIR/home/.local/bin/shfmt" ] && echo none >"$CASE_DIR/installed" || echo present >"$CASE_DIR/installed"
expect "no checksum tool: nothing installed" installed '^none$'
run_case dev-int - pacman "dev curl-int"
expect "interrupted during the download: the run stops" out '^exit=[1-9]'
ls -A "$CASE_DIR/tmp" >"$CASE_DIR/left"
expect_not "interrupted during the download: the temp folder is removed (EXIT trap)" left '.'
run_case dev-sc-int shellcheck pacman "dev-sc curl-int"
expect "shellcheck interrupted during the download: the run stops" out '^exit=[1-9]'
expect "shellcheck interrupted: it was the shellcheck download" calls '^curl .*koalaman/shellcheck/releases/download/'
ls -A "$CASE_DIR/tmp" >"$CASE_DIR/left"
expect_not "shellcheck interrupted: the temp folder is removed (EXIT trap)" left '.'
run_case dev-folder - pacman "dev bin-folder"
expect "a folder named shfmt in .local/bin: caught before the download, names the fix" out 'shfmt is a folder\. Move it away, then run host/install\.sh --dev again'
expect_not "a folder named shfmt in .local/bin: nothing downloaded" calls '^curl '

echo "Developer tools (--dev): gitleaks"
run_case gl-present - pacman "dev shfmt"
expect "gitleaks present: reported" out '==> gitleaks 8\.30\.1 present'
expect_not "gitleaks present: nothing downloaded" calls '^curl '
expect "gitleaks present: finishes" out '^exit=0$'
run_case gl-old - pacman "dev shfmt gl-old"
expect "another gitleaks version: kept, with a warning" out 'the commit check expects gitleaks 8\.30\.1'
expect_not "another gitleaks version: nothing downloaded" calls '^curl '
run_case gl-offline - pacman "dev shfmt gl-missing curl-fail"
expect "gitleaks download fails: one line that names the fix" out 'Download of gitleaks_8\.30\.1_linux_[a-z0-9]*\.tar\.gz failed \(network\?\)\. Run host/install\.sh --dev again later'
expect "gitleaks download fails: says that commits stay blocked" out 'gitleaks not installed: commits stay blocked until it is \(host/install\.sh --dev\)'
expect "gitleaks download fails: the rest finishes" out '^exit=0$'
expect "gitleaks download fails: from the pinned release" calls "^curl -fsSL --proto =https --proto-redir =https https://github\\.com/gitleaks/gitleaks/releases/download/v8\\.30\\.1/gitleaks_8\\.30\\.1_linux_"
run_case gl-badsum - pacman "dev shfmt gl-missing curl-junk"
expect "gitleaks with a wrong checksum: stops and says so" out 'checksum of gitleaks_8\.30\.1_linux_[a-z0-9]*\.tar\.gz does not match the pin in lib/common\.sh; nothing installed'
expect "gitleaks with a wrong checksum: stops" out '^exit=1$'
[ ! -e "$CASE_DIR/home/.local/bin/gitleaks" ] && echo none >"$CASE_DIR/installed" || echo present >"$CASE_DIR/installed"
expect "gitleaks with a wrong checksum: nothing installed" installed '^none$'
run_case gl-robin - pacman "dev shfmt gl-missing ro-bin"
expect "gitleaks, .local/bin not writable: caught before the download, names the fix" out "Can't write to ~/\.local/bin\. Fix its permissions \(chmod u\+w ~/\.local/bin\)"
expect_not "gitleaks, .local/bin not writable: nothing downloaded" calls '^curl '
chmod 755 "$CASE_DIR/home/.local/bin"
run_case gl-install - pacman "dev shfmt gl-missing curl-gl gl-sum-ok"
expect "gitleaks with a matching checksum: installed" out '==> gitleaks 8\.30\.1 installed \(~/\.local/bin/gitleaks\)'
stat -c %a "$CASE_DIR/home/.local/bin/gitleaks" >"$CASE_DIR/mode" 2>&1
expect "gitleaks with a matching checksum: in ~/.local/bin, executable" mode '^755$'
ls -A "$CASE_DIR/tmp" >"$CASE_DIR/left"
expect_not "gitleaks installed: no temp folder left" left '.'
expect "gitleaks installed: the rest finishes" out '^exit=0$'
run_case gl-folder - pacman "dev shfmt gl-missing gl-bin-folder"
expect "a folder named gitleaks in .local/bin: caught before the download, names the fix" out 'gitleaks is a folder\. Move it away, then run host/install\.sh --dev again'
expect_not "a folder named gitleaks in .local/bin: nothing downloaded" calls '^curl '

echo "Developer tools (--dev): git hooks"
run_case hooks-on - pacman "dev shfmt"
expect "hooks: turned on in this checkout" out '==> git hooks on: \.githooks checks each commit'
git --git-dir="$CASE_DIR/gitdir" config core.hooksPath >"$CASE_DIR/hp" 2>&1
expect "hooks: core.hooksPath is .githooks" hp '^\.githooks$'
expect "hooks: the rest finishes" out '^exit=0$'
run_case hooks-again - pacman "dev shfmt hooks-set"
expect "hooks already on: said so, nothing changed" out '==> git hooks already on \(\.githooks\)'
run_case hooks-other - pacman "dev shfmt hooks-other"
expect "another hooks path: left alone, one line that names the fix" out "core\.hooksPath is '/elsewhere/hooks', so the commit check in \.githooks is off\. To use it here: git config --local core\.hooksPath \.githooks"
git --git-dir="$CASE_DIR/gitdir" config core.hooksPath >"$CASE_DIR/hp" 2>&1
expect "another hooks path: not changed" hp '^/elsewhere/hooks$'
expect "another hooks path: the rest finishes" out '^exit=0$'
run_case hooks-nogit - pacman "dev shfmt no-git"
expect_not "no git checkout: no hooks message" out 'git hooks'
expect "no git checkout: the rest finishes" out '^exit=0$'

echo
echo "installer: $PASS ok, $FAIL failed"
[ "$FAIL" = 0 ]
