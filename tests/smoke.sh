#!/usr/bin/env bash
# Smoke test for omarig.
#
#   tests/smoke.sh               static checks (+ VM checks if the VM is running)
#   tests/smoke.sh --restart     additionally: omarig down && omarig up, then check again
#   tests/smoke.sh --herdr       additionally: omarig open and the web UI → bridge → herdr tab path
#   tests/smoke.sh --vm <name> [--herdr] [--restart]
#                                the same against that VM only, from its own settings file (no
#                                config.env needed): every omarig call of the run gets --vm, so
#                                the default VM is not touched. Without it the default VM is used.
#   tests/smoke.sh --help        this text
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
# shellcheck source=../lib/constants.sh
. "$REPO_ROOT/lib/constants.sh"
OMARIG="$REPO_ROOT/bin/omarig"

RESTART=0 HERDR=0 SMOKE_VM="" vm_given=0
while [ $# -gt 0 ]; do
  case $1 in
    --restart) RESTART=1 ;;
    --herdr) HERDR=1 ;;
    --vm)
      [ "$vm_given" = 0 ] || die "tests/smoke.sh: --vm only once"
      # A31: the name is checked as bin/omarig checks it, before any config, ssh or limactl.
      valid_vm_name "${2:-}" \
        || die "tests/smoke.sh --vm <name>; a name uses A-Z, a-z, 0-9 and - (not first), at most ${VM_NAME_MAX} characters"
      SMOKE_VM=$2 vm_given=1
      shift
      ;;
    -h | --help)
      sed -n '4,/^#$/p' "$0" | sed '$d; s/^# \{0,1\}//'
      exit 0
      ;;
    *) die "unknown option: $1 (tests/smoke.sh --help)" ;;
  esac
  shift
done
# A chosen VM without a settings file stops now, with config::choose's message, not after the static checks.
if [ -n "$SMOKE_VM" ]; then (SELECTED_VM=$SMOKE_VM && config::choose) || exit 1; fi

PASS=0 FAIL=0
# Counts and prints a passed check.
t_ok() { printf '  ok    %s\n' "$*"; PASS=$((PASS + 1)); }
# Counts and prints a failed check.
t_bad() { printf '  FAIL  %s\n' "$*"; FAIL=$((FAIL + 1)); }
# Runs a command and counts it as passed or failed.
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then t_ok "$d"; else t_bad "$d"; fi; }

# ── 1. ShellCheck ────────────────────────────────────────────────────────────
echo "ShellCheck"
scripts=$(cd "$REPO_ROOT" && grep -rlE '^#!/usr/bin/env (bash|sh)' install.sh bin host lib vm tests templates .githooks skills || true)
# The command modules have no shebang (they are sourced by bin/omarig): add them by name.
modules=$(cd "$REPO_ROOT" && ls lib/cmd/*.sh)
scripts="$scripts $modules"
# The product scripts (OMARIG-23: shfmt and the Google style apply): every one of them except the
# tests and the team template's hook, so a new script is in it without an edit here.
# shellcheck disable=SC2086 # one line per script path (no spaces in them)
product=$(printf '%s\n' $scripts | grep -vE '^(tests|templates)/' | sort -u)
# Succeeds if every module file, found here on its own, is one of the paths in $1 (the list that
# the ShellCheck and conventions loops below read), and there is at least one.
covered() {
  local m n=0
  for m in $(cd "$REPO_ROOT" && find lib/cmd -name '*.sh' | sort); do
    case " $(printf '%s' "$1" | tr '\n' ' ') " in *" $m "*) n=$((n + 1)) ;; *) return 1 ;; esac
  done
  [ "$n" -gt 0 ]
}
# shellcheck disable=SC2086 # counts the words: one module path each
check "lib/cmd: all $(set -- $modules; echo $#) modules go to shellcheck and the conventions check" covered "$scripts"
if command -v shellcheck >/dev/null 2>&1; then
  for f in $scripts; do
    check "shellcheck $f" shellcheck -x -P "$REPO_ROOT/$(dirname "$f")" "$REPO_ROOT/$f"
  done
  # The optional checks of .shellcheckrc must catch their case in a product script, and
  # tests/.shellcheckrc must keep them out of the tests (throwaway copies of both files).
  scdir=$(mktemp -d)
  cp "$REPO_ROOT/.shellcheckrc" "$scdir/"
  mkdir "$scdir/tests" && cp "$REPO_ROOT/tests/.shellcheckrc" "$scdir/tests/"
  printf '#!/usr/bin/env bash\nx=1\necho "$x"\n' >"$scdir/braces.sh"
  cp "$scdir/braces.sh" "$scdir/tests/braces.sh"
  check "shellcheck catches a variable without braces (SC2250)" \
    bash -c 'shellcheck -f gcc "$1" | grep -q SC2250' _ "$scdir/braces.sh"
  check "shellcheck: a test script keeps the old rules (tests/.shellcheckrc)" shellcheck "$scdir/tests/braces.sh"
  printf '#!/usr/bin/env bash\nif [ -n "${1:-}" ]; then echo set; fi\n' >"$scdir/brackets.sh"
  cp "$scdir/brackets.sh" "$scdir/tests/brackets.sh"
  check "shellcheck catches [ ] instead of [[ ]] (SC2292)" \
    bash -c 'shellcheck -f gcc "$1" | grep -q SC2292' _ "$scdir/brackets.sh"
  check "shellcheck: a test script may keep [ ] (tests/.shellcheckrc)" shellcheck "$scdir/tests/brackets.sh"
  rm -rf "$scdir"
else
  t_bad "shellcheck missing (host/install.sh --dev)"
fi
# shfmt formats the product scripts; only the pinned version gives the same result everywhere.
# Its flags are in .editorconfig.
if command -v shfmt >/dev/null 2>&1; then
  check "shfmt is the pinned $SHFMT_VERSION_PIN (host/install.sh --dev)" [ "$(shfmt --version 2>/dev/null)" = "v$SHFMT_VERSION_PIN" ]
  check "lib/cmd: all modules are product scripts (shfmt, the Google style)" covered "$product"
  for f in $product; do
    # .editorconfig has no section for skills/: the same rules as options.
    case $f in
      skills/*) check "shfmt $f" shfmt -ln bash -i 2 -bn -ci -d "$REPO_ROOT/$f" ;;
      *) check "shfmt $f" shfmt -d "$REPO_ROOT/$f" ;;
    esac
  done
  # The check must catch a badly formatted script (the same .editorconfig, a throwaway copy).
  fmtdir=$(mktemp -d)
  cp "$REPO_ROOT/.editorconfig" "$fmtdir/"
  printf '#!/usr/bin/env bash\n# Runs.\nmain() { a;b; }\nmain "$@"\n' >"$fmtdir/install.sh"
  check "shfmt catches a badly formatted script" bash -c '! shfmt -d "$1" >/dev/null 2>&1' _ "$fmtdir/install.sh"
  shfmt -w "$fmtdir/install.sh"
  check "shfmt passes it once formatted" shfmt -d "$fmtdir/install.sh"
  rm -rf "$fmtdir"
else
  t_bad "shfmt missing (host/install.sh --dev)"
fi
# gitleaks checks every commit (.githooks/pre-commit, the CI workflow): the pinned version, and a
# scan of the history and the working tree with the repo's own rules (.gitleaks.toml).
echo "gitleaks"
if command -v gitleaks >/dev/null 2>&1; then
  check "gitleaks is the pinned $GITLEAKS_VERSION_PIN (host/install.sh --dev)" bash -c '[ "$(gitleaks version 2>/dev/null | sed s/^v//)" = "$1" ]' _ "$GITLEAKS_VERSION_PIN"
  check "gitleaks finds nothing in the history" bash -c 'cd "$1" && gitleaks git --no-banner --log-level warn' _ "$REPO_ROOT"
  check "gitleaks finds nothing in the working tree" bash -c 'cd "$1" && gitleaks dir . --no-banner --log-level warn' _ "$REPO_ROOT"
else
  t_bad "gitleaks missing (host/install.sh --dev)"
fi
# The tests and the template's hook keep the old conventions (main first); the product scripts
# follow the Google style below.
# shellcheck disable=SC2086 # one line per script path (no spaces in them)
others=$(printf '%s\n' $scripts | grep -E '^(tests|templates)/' | sort -u)
# shellcheck disable=SC2086 # one argument per script path (no spaces in them)
check "script conventions of the tests: comments, reading order (details: tests/lint-scripts.py)" \
  bash -c 'cd "$1" && shift && python3 -I tests/lint-scripts.py "$@"' _ "$REPO_ROOT" $others
# The Google Shell Style Guide's rules for the product scripts (OMARIG-23).
# shellcheck disable=SC2086 # one argument per script path (no spaces in them)
check "product scripts: the Google style (every rule; details: tests/lint-scripts.py --google)" \
  bash -c 'cd "$1" && shift && python3 -I tests/lint-scripts.py --google "$@"' \
  _ "$REPO_ROOT" $product
# lib/constants.sh (OMARIG-21) is one of the product scripts above, so shellcheck, shfmt and the
# Google style check it; it holds nothing but comments and readonly constants.
check "lib/constants.sh: linted as a product script" \
  bash -c 'printf "%s\n" "$1" | grep -qx lib/constants.sh' _ "$product"
check "lib/constants.sh: only comments and readonly constants" \
  bash -c '! grep -vE "^(#.*|readonly [A-Z][A-Z0-9_]*=.*)?$" "$1"' _ "$REPO_ROOT/lib/constants.sh"
# The conventions check must catch each kind of violation, in throwaway modules.
lintdir=$(mktemp -d)
printf '# shellcheck shell=bash\nt::main() { :; }\n' >"$lintdir/no-comment.sh"
printf '# shellcheck shell=bash\n# shellcheck disable=SC2086\n# Runs.\nt::main() { :; }\n' >"$lintdir/no-reason.sh"
printf '# shellcheck shell=bash\n# Runs.\nt::main() { t::b; t::a; }\n# A.\nt::a() { :; }\n# B.\nt::b() { :; }\n' >"$lintdir/order.sh"
printf '# shellcheck shell=bash\n# Same.\nt::same() { :; }\n' >"$lintdir/twice-a.sh"
cp "$lintdir/twice-a.sh" "$lintdir/twice-b.sh"
# Succeeds if the conventions check fails on the files and names the problem ($1).
lint_catches() {
  local want=$1 out; shift
  if out=$(python3 -I "$REPO_ROOT/tests/lint-scripts.py" "$@"); then return 1; fi
  printf '%s\n' "$out" | grep -q -- "$want"
}
check "conventions check catches a function without a comment" lint_catches 'has no comment above it' "$lintdir/no-comment.sh"
check "conventions check catches a shellcheck disable without a reason" lint_catches 'without a reason' "$lintdir/no-reason.sh"
check "conventions check catches functions out of call order" lint_catches 't::b() should come before t::a()' "$lintdir/order.sh"
check "conventions check catches a function defined in two modules" lint_catches 't::same() is also defined in' "$lintdir/twice-a.sh" "$lintdir/twice-b.sh"
# Succeeds if the Google mode fails on the files and names the problem ($1).
google_catches() { local want=$1; shift; lint_catches "$want" --google "$@"; }
# The Google mode (OMARIG-23, not yet run on the product scripts): a script that follows every rule,
# then one copy per rule that breaks it. The good one has what the rules must leave alone: a long
# line in a quoted heredoc and one with a URL, and `$1` inside single quotes (awk's, not bash's).
cat >"$lintdir/good.sh" <<'SH'
#!/usr/bin/env bash
# Greets.
readonly GREETING=hi

# Prints the greeting for a name.
# Arguments:
#   $1: the name
# Outputs:
#   The greeting, on stdout.
# Returns:
#   1 if the name is empty.
greet() {
  [ -n "$1" ] || return 1
  printf '%s %s\n' "${GREETING}" "$1"
}

# Prints the first word of each line of a long text.
words() {
  # See https://example.com/a/very/long/address/that/is/longer/than/eighty/characters/on/its/own/line
  awk '{print $1}' <<'TXT'
a line in a quoted heredoc that is longer than eighty characters, with $1 in it, and that is fine
TXT
}

# Runs the script.
# Arguments:
#   The script's arguments.
main() {
  greet "$@"
  words
}

main "$@"
SH
long=$(printf 'x%.0s' $(seq 1 88))
# google_variant <name> <sed script>: a copy of good.sh changed by the sed script.
google_variant() { sed "$2" "$lintdir/good.sh" >"$lintdir/$1.sh"; }
google_variant long "3a\\
# $long"
google_variant long-ok "3a\\
# long-line: a message that can't be split\\
# $long"
google_variant long-empty "3a\\
# long-line:\\
# $long"
# A reason covers the whole command after it: a continuation line and a string that spans lines.
google_variant long-command "3a\\
# long-line: one quoted string\\
echo x \\\\\\
\\  \"$long\" '\\
$long'"
# main-first: the same functions with main moved to the top (lines 25-32 of good.sh before line 5).
{ sed -n '1,4p;' "$lintdir/good.sh"; sed -n '25,32p' "$lintdir/good.sh"; sed -n '5,24p;33p' "$lintdir/good.sh"; } \
  >"$lintdir/main-first.sh"
google_variant main-call '$a\
echo done'
google_variant camel 's/greet/Greet/g'
google_variant colon 's/greet/greet:x/g'
google_variant mutable 's/^readonly GREETING/GREETING/'
google_variant no-arguments '6,7d'
google_variant no-returns '10,11d'
google_variant no-header '2d'
google_variant out-of-order '8,9d; 11a\
# Outputs:\
#   The greeting, on stdout.'
# Succeeds if the Google mode passes the file.
google_passes() { python3 -I "$REPO_ROOT/tests/lint-scripts.py" --google "$1" >/dev/null; }
check "--google: a script that follows every rule passes" google_passes "$lintdir/good.sh"
check "--google: the old mode still wants main first in the same file" lint_catches 'main() should come before greet()' "$lintdir/good.sh"
check "--google catches a line over 80 characters" google_catches '4: 90 characters (at most 80' "$lintdir/long.sh"
check "--google: a long line after # long-line: <reason> passes" google_passes "$lintdir/long-ok.sh"
check "--google catches # long-line: without a reason" google_catches '`# long-line:` without a reason' "$lintdir/long-empty.sh"
check "--google: a reason covers the command's continuation and multi-line string" google_passes "$lintdir/long-command.sh"
check "--google catches main not last" google_catches 'main() must be the last function' "$lintdir/main-first.sh"
check "--google catches a line after main \"\$@\"" google_catches 'the last line must be `main "\$@"`' "$lintdir/main-call.sh"
check "--google catches a CamelCase function name" google_catches 'function name Greet: use lower_case' "$lintdir/camel.sh"
check "--google catches a function name with a single colon" google_catches 'function name greet:x: use lower_case' "$lintdir/colon.sh"
check "--google catches a top-level variable that isn't readonly" google_catches 'GREETING is set at the top level' "$lintdir/mutable.sh"
check "--google catches a function that reads \$1 without Arguments:" google_catches 'greet() reads its arguments: its header needs `Arguments:`' "$lintdir/no-arguments.sh"
check "--google catches return 1 without Returns:" google_catches 'greet() returns a status: its header needs `Returns:`' "$lintdir/no-returns.sh"
check "--google catches a missing file header" google_catches 'no file header' "$lintdir/no-header.sh"
check "--google catches header sections out of order" google_catches "greet()'s header sections are out of order" "$lintdir/out-of-order.sh"
# Namespaces: a command module needs <ns>::name; lib/common.sh keeps plain names (the maintainer's
# exception, docs/decisions.md), and so does a script's own function.
mkdir -p "$lintdir/lib/cmd"
printf '# shellcheck shell=bash\n# A command.\n\n# Runs.\nt::main() { helper; }\n\n# Helps.\nhelper() { :; }\n' >"$lintdir/lib/cmd/plain.sh"
printf '#!/usr/bin/env bash\n# Shared helpers.\n\n# Prints a line.\n# Arguments:\n#   The text.\ninfo() { printf "%%s\\n" "$*"; }\n' >"$lintdir/lib/common.sh"
check "--google catches a module function without a namespace" google_catches 'helper() in a command module needs its namespace' "$lintdir/lib/cmd/plain.sh"
check "--google: lib/common.sh keeps plain names (the exception)" google_passes "$lintdir/lib/common.sh"
# A function whose body ends in `; }` (shfmt's layout of a one-line body) must not hide the next one.
printf '%s\n' '#!/usr/bin/env bash' '# Hashes.' '' '# Prints a hash.' '# Arguments:' '#   $1: the file' \
  'hash_of() { if true; then' '  sha256sum "$1"' 'else shasum "$1"; fi | cut -c1-64; }' '# Prints a path.' \
  'path_of() { echo "$1"; }' >"$lintdir/lib/brace-end.sh"
check "--google sees a function after one that ends in '; }'" google_catches 'path_of() reads its arguments' "$lintdir/lib/brace-end.sh"
# The early review's cases: the function keyword, a script without main, a read constant, return "$rc".
google_variant keyword 's/^greet() {$/function Greet {/; s/greet "\$@"/Greet "$@"/'
sed -n '1,23p' "$lintdir/good.sh" >"$lintdir/no-main.sh"
google_variant read-constant "3a\\
read -r -d '' SNIPPET <<'TXT' || true\\
x\\
TXT"
google_variant read-readonly "3a\\
read -r -d '' SNIPPET <<'TXT' || true\\
x\\
TXT\\
readonly SNIPPET"
google_variant return-rc '10,11d; s/^  \[ -n "\$1" \] || return 1$/  local rc=0\
  return "${rc}"/'
check "--google catches a bad name written with the function keyword" google_catches 'function name Greet: use lower_case' "$lintdir/keyword.sh"
check "--google catches a script with functions but no main" google_catches 'a script with functions needs a main()' "$lintdir/no-main.sh"
check "--google catches a top-level read constant without readonly" google_catches 'SNIPPET is read at the top level' "$lintdir/read-constant.sh"
check "--google: a read constant marked readonly passes" google_passes "$lintdir/read-readonly.sh"
check "--google catches return \"\${rc}\" without Returns:" google_catches 'greet() returns a status: its header needs `Returns:`' "$lintdir/return-rc.sh"
rm -rf "$lintdir"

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

# ── Firewall rules (text only: loading them needs root in the VM) ────────────
echo "Firewall rules"
# fw_rules <check> [vz|qemu]: one check on vm/omarig-firewall.nft (A3, A4) as rendered for that VM
# type (default qemu: the lines marked @@VZ@@ dropped; vz: kept without the marker, as
# provision-system.sh does; tests/vm-helper.sh runs the real rendering); exit status 0 if it holds.
fw_rules() {
  python3 -I - "$REPO_ROOT/vm/omarig-firewall.nft" "$1" "${2:-qemu}" <<'PY'
import re, sys
source = open(sys.argv[1]).read()
vz = sys.argv[3] == "vz"
marked = [l for l in source.split("\n") if re.match(r" *# @@VZ@@ ", l)]
text = "\n".join(re.sub(r"^( *)# @@VZ@@ ", r"\1", l) if vz else l
                 for l in source.split("\n") if vz or l not in marked)
lines = [l.strip() for l in text.split("\n") if l.strip() and not l.strip().startswith("#")]
chain = text[text.index("chain output {"):]
rules = [l.strip() for l in chain.split("\n")[1:] if l.strip() and not l.strip().startswith("#")]
A4 = 'counter reject comment "private networks (A4)"'
DNS = "ip daddr 192.168.5.2 meta l4proto { udp, tcp } th dport 53 accept"
v4 = "ip daddr { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16, 100.64.0.0/10 } " + A4
v6 = "ip6 daddr { fc00::/7, fe80::/10, fec0::/10 } " + A4
order = [
    "ct state established,related accept",
    'oifname "lo" accept',
    "ct original ip daddr 192.168.5.3 accept",
    DNS,
    'ip daddr 192.168.5.2 ct state new counter reject comment "host loopback (host.lima.internal)"',
    'ip6 daddr fec0::2 ct state new counter reject comment "host loopback (host.lima.internal)"',
    "icmpv6 type { nd-router-solicit, nd-router-advert, nd-neighbor-solicit, nd-neighbor-advert } accept",
    "ip daddr @allow4 accept",
    "ip6 daddr @allow6 accept",
    v4,
    v6,
]
if not vz:
    order.remove(DNS)
check = sys.argv[2]
if check == "ranges":
    ok = v4 in rules and v6 in rules
elif check == "order":
    ok = all(r in rules for r in order) and [rules.index(r) for r in order] == sorted(rules.index(r) for r in order)
elif check == "a3":
    ok = all(r in rules for r in order if "host loopback" in r)
elif check == "dns-only":
    ok = [r for r in rules if r.startswith("ip daddr 192.168.5.2") and r.endswith("accept")] == ([DNS] if vz else [])
elif check == "vz-lines":
    ok = [l.strip() for l in marked if not l.strip().startswith("# @@VZ@@ #")] == ["# @@VZ@@ " + DNS]
elif check == "no-ct-new":
    ok = not any("ct state new" in r for r in rules if "(A4)" in r)
elif check == "placeholders":
    ok = all(re.search(r"set %s \{\n\s*type %s\n\s*flags interval\n\s*# @@%s@@\n\s*\}" % (n, t, n.upper()), text)
             for n, t in (("allow4", "ipv4_addr"), ("allow6", "ipv6_addr")))
elif check == "table":
    ok = lines[:2] == ["table inet omarig", "delete table inet omarig"] \
        and rules[0].startswith("type filter hook output") and rules[1] == order[0]
else:
    ok = False
sys.exit(0 if ok else 1)
PY
}
check "A4: rejects the private, link-local and site-local ranges, IPv4 and IPv6" fw_rules ranges
check "rule order, QEMU: established, lo, DNS redirect, A3, ND, exceptions, A4 rejects" fw_rules order qemu
check "rule order, vz: the same, with port 53 of 192.168.5.2 between the DNS redirect and A3" fw_rules order vz
check "A3, QEMU: reject for the host loopback, IPv4 (192.168.5.2) and IPv6 (fec0::2)" fw_rules a3 qemu
check "A3, vz: reject for the host loopback, IPv4 (192.168.5.2) and IPv6 (fec0::2)" fw_rules a3 vz
check "A3, QEMU: no accept for 192.168.5.2 (the host's 127.0.0.1:53 stays closed)" fw_rules dns-only qemu
check "A3, vz: the only accept for 192.168.5.2 is DNS (port 53)" fw_rules dns-only vz
check "A3: the only vz-only rule is that DNS accept; the rest are comments" fw_rules vz-lines
check "A4: no ct state new on the private-range rejects" fw_rules no-ct-new
check "exception sets with their placeholder lines" fw_rules placeholders
check "one table, replaced atomically; output hook with established first" fw_rules table

# ── Installer (stubbed, no host changes) ─────────────────────────────────────
echo "Installer"
check "host/install.sh on apt/pacman/dnf/zypper and its failure paths (details: tests/installer.sh)" \
  "$REPO_ROOT/tests/installer.sh"
echo "Commit hook (sandbox repos)"
check "identity check, gitleaks on staged changes, override (details: tests/hooks.sh)" "$REPO_ROOT/tests/hooks.sh"
echo "VM helper (stubbed, no VM)"
check "rigs.yaml validation, tools, example team (details: tests/vm-helper.sh)" "$REPO_ROOT/tests/vm-helper.sh"
echo "CLI (stubbed, no VM)"
check "pass-through, setup checks, herdr-app tabs, keyboard menu, status --short (details: tests/cli.sh)" "$REPO_ROOT/tests/cli.sh"
check "the host's Python in lib/py, against the snippets it replaced (details: tests/py.sh)" "$REPO_ROOT/tests/py.sh"
echo "Omarchy integration (stubbed, sandbox HOME)"
check "hotkey and bar icon: added once, backup, taken key, Hyprland errors (details: tests/desktop.sh)" "$REPO_ROOT/tests/desktop.sh"

echo "SSH server in the VM (OMARIG-16)"
# sshd_checks <check>: static checks of vm/omarig-sshd.conf and its block in provision-system.sh.
sshd_checks() {
  python3 -I - "$REPO_ROOT" "$1" <<'PY'
import re, sys
root, check = sys.argv[1], sys.argv[2]
conf = [l.strip() for l in open(root + "/vm/omarig-sshd.conf") if l.strip() and not l.lstrip().startswith("#")]
prov = open(root + "/vm/provision-system.sh").read()
if check == "conf":
    m = re.fullmatch(r"MaxSessions ([1-9][0-9]*)", conf[0]) if len(conf) == 1 else None
    ok = bool(m) and 50 <= int(m.group(1)) <= 1000
elif check == "test-first":
    t, r = prov.find("ssh_err=$(sshd -t 2>&1)"), prov.find("systemctl try-reload-or-restart ssh.service")
    ok = 0 <= t < r
elif check == "place":
    b, u = prov.find("# SSH server:"), prov.find("# ── Agent user")
    ok = 0 <= prov.find("# Locale:") < b < u
elif check == "no-exit":
    ok = "-O exit" not in prov
else:
    ok = False
sys.exit(0 if ok else 1)
PY
}
check "drop-in: one line, MaxSessions between 50 and 1000" sshd_checks conf
check "provisioning: sshd -t before the reload" sshd_checks test-first
check "provisioning: SSH block between locale and agent user" sshd_checks place
check "provisioning: never ends the shared connection (ssh -O exit)" sshd_checks no-exit

echo "tmux clipboard in the VM (OMARIG-126, A43)"
# tmux_checks <check>: static checks of vm/omarig-tmux.conf and its block in provision-system.sh.
tmux_checks() {
  python3 -I - "$REPO_ROOT" "$1" <<'PY'
import re, sys
root, check = sys.argv[1], sys.argv[2]
lines = open(root + "/vm/omarig-tmux.conf").read().splitlines()
conf = [l for l in lines if l.strip() and not l.startswith("#")]
prov = open(root + "/vm/provision-system.sh").read()
b, f = prov.find("# tmux clipboard:"), prov.find("# Firewall:")
block = prov[b:f]
if check == "conf":
    ok = conf == ["set -s set-clipboard external",
                  "set-hook -g after-set-option 'if -F \"#{==:#{set-clipboard},on}\" \"set -s set-clipboard external\"'"]
    ok = ok and lines[0] == "# Managed by omarig: setup replaces this file (vm/omarig-tmux.conf)."
elif check == "place":
    ok = 0 <= prov.find("# Linger:") < b < f and prov.find("# ── Agent user") < b
elif check == "runuser":
    calls = re.findall(r"\btmux (show-options|show-hooks|source-file)\b", block)
    as_agent = re.findall(r'runuser -u "\$\{agent\}" -- env -u TMUX -u TMUX_TMPDIR \\\n\s*tmux (show-options|show-hooks|source-file)\b', block)
    ok = len(calls) == 3 and calls == as_agent
else:
    ok = False
sys.exit(0 if ok else 1)
PY
}
check "tmux file: the marker and exactly the two lines" tmux_checks conf
check "provisioning: tmux block after the agent user, before the firewall" tmux_checks place
check "provisioning: tmux runs only as the agent user (runuser), never as root" tmux_checks runuser

# ── 3. Team template ─────────────────────────────────────────────────────────
echo "Team rigs template"
if command -v rig >/dev/null 2>&1; then
  # A rig on this computer that does not run is not omarig's failure (OMARIG-134): skipped, with why.
  if rig_err=$(rig --version 2>&1 >/dev/null); then
    check "rig spec validate example-team" rig spec validate "$REPO_ROOT/templates/team-rigs/rigs/example-team/rig.yaml"
  else
    echo "  skip  rig spec validate example-team: rig does not run on this computer ($(printf '%s\n' "$rig_err" | head -n 1))"
  fi
else
  echo "  (rig not on the host – validation runs in the VM during rigs up)"
fi

echo "Architecture page (OMARIG-22)"
# Succeeds if every command in omarig --help has a row in the command table of the page ($1).
arch_covers() {
  local c missing=""
  for c in $("$OMARIG" --help | sed -n 's/^  \([a-z][a-z-]*\).*/\1/p' | sort -u); do
    grep -qE "^\| [^|]*\`$c\`" "$1" || missing="$missing $c"
  done
  [ -z "$missing" ] || { echo "no row:$missing"; return 1; }
}
check "docs/dev/architecture.md: every command in omarig --help has a row" arch_covers "$REPO_ROOT/docs/dev/architecture.md"
archdir=$(mktemp -d)
grep -v '^| `open` |' "$REPO_ROOT/docs/dev/architecture.md" >"$archdir/architecture.md"
# Succeeds if arch_covers fails on the page ($1).
arch_misses() { ! arch_covers "$1"; }
check "the check catches a command without a row" arch_misses "$archdir/architecture.md"
rm -rf "$archdir"

echo "Agent skill sources (OMARIG-57)"
# Succeeds if every row of the sources table in the skill ($1) names files that exist, and every
# section (`/^## Name/`) or attack pattern ID (`'^. A26 '`) it gives for README.md or docs/security.md
# exists in that file; an ID must match exactly one row.
skill_sources() {
  local row file h id t n missing=""
  while IFS= read -r row; do
    for t in $(printf '%s\n' "$row" | grep -oE 'templates/[A-Za-z0-9_./-]+'); do
      [ -e "$REPO_ROOT/$t" ] || missing="$missing [$t]"
    done
    case ${row//templates\/team-rigs\/README.md/} in
      *README.md*) file="$REPO_ROOT/README.md" ;;
      *security.md*) file="$REPO_ROOT/docs/security.md" ;;
      *) continue ;;
    esac
    n=0
    while IFS= read -r h; do
      n=$((n + 1))
      grep -qxF "## $h" "$file" || missing="$missing [$h]"
    done < <(printf '%s\n' "$row" | grep -oE '/\^## [^/]+/' | sed 's|^/\^## ||; s|/$||')
    while IFS= read -r id; do
      n=$((n + 1))
      [ "$(grep -c "^. $id " "$file")" -eq 1 ] || missing="$missing [$id]"
    done < <(printf '%s\n' "$row" | grep -oE "'\^\. A[0-9]+ '" | tr -d "'^. ")
    [ "$n" -gt 0 ] || missing="$missing [no section or ID for: ${row%%|*}]"
  done < <(grep '^| ' "$1")
  [ -z "$missing" ] || { echo "not found:$missing"; return 1; }
}
check "skill sources: every section and ID the table names exists; no whole README or security.md" skill_sources "$REPO_ROOT/skills/omarig/SKILL.md"
skilldir=$(mktemp -d)
sed "s|## Commands (cheatsheet)|## Cheatsheet|" "$REPO_ROOT/skills/omarig/SKILL.md" >"$skilldir/SKILL.md"
# Succeeds if skill_sources fails on the skill ($1).
skill_misses() { ! skill_sources "$1"; }
check "the check catches a section the README doesn't have (a renamed heading)" skill_misses "$skilldir/SKILL.md"
rm -rf "$skilldir"

echo "The host-test skill (OMARIG-131, A47)"
ht="$REPO_ROOT/skills/omarig-host-test"
check "swap.sh is a product script (shellcheck, shfmt, the Google style)" \
  bash -c 'printf "%s\n" "$1" | grep -qx skills/omarig-host-test/scripts/swap.sh' _ "$product"
check "SKILL.md: its name is its folder's" grep -qx "name: $(basename "$ht")" "$ht/SKILL.md"
check "SKILL.md: Claude Code never starts it by itself" grep -qx 'disable-model-invocation: true' "$ht/SKILL.md"
check "SKILL.md: gives no tool a permission in advance" bash -c '! grep -q "^allowed-tools" "$1"' _ "$ht/SKILL.md"
check "SKILL.md: under 500 lines" [ "$(wc -l <"$ht/SKILL.md")" -lt 500 ]
# Succeeds if every scripts/ and references/ file that the skill's text ($1, a folder) names exists.
ht_links() {
  local f missing=""
  while IFS= read -r f; do
    [ -e "$ht/$f" ] || missing="$missing $f"
  done < <(grep -rhoE '(scripts|references)/[a-z_-]+\.(py|sh|md|tsv)' "$1" --include='*.md' | sort -u)
  [ -z "$missing" ] || { echo "not there:$missing"; return 1; }
}
check "every file the skill's text names exists" ht_links "$ht"
# Succeeds if the list and the map ($1, a folder with both) fit together: every step of the map and of
# needs is in the list, every step but the ones that always run is reached by a rule or a module, and
# every module of lib/cmd has a step or a rule of its own. Every omarig call in a command names the
# test VM, so no step reaches the person's own VM (A47). Only the VM is checked, not whether the call is
# the work clone's or the run folder's. Prints what is wrong.
ht_tables() {
  python3 -I - "$ht/scripts/scope.py" "$1" "$REPO_ROOT/lib/cmd" <<'PYTABLES'
import importlib.util, os, re, sys
sys.dont_write_bytecode = True  # no __pycache__ in the skill's folder
spec = importlib.util.spec_from_file_location("scope", sys.argv[1])
scope = importlib.util.module_from_spec(spec)
spec.loader.exec_module(scope)
steps = scope.read_table(os.path.join(sys.argv[2], "test-list.tsv"))
rules = scope.read_table(os.path.join(sys.argv[2], "scope-map.tsv"))
modules = sorted(f[:-3] for f in os.listdir(sys.argv[3]) if f.endswith(".sh"))
known, bad, reached = [s["id"] for s in steps], [], set(scope.ALWAYS)
for n, s in enumerate(steps):
    bad += [f"{s['id']} needs {i}, which is not above it" for i in scope.ids(s["needs"]) if i not in known[:n]]
    bad += [f"{s['id']} covers {m}, which is no module" for m in scope.ids(s["modules"]) if m not in modules]
for r in rules:
    names = scope.ids(r["steps"])
    bad += [f"{r['glob']} names {i}" for i in names if i != "core" and i not in known]
    reached |= {i for i in names if i != "core"}
# A case is reached through a CHANGELOG bullet or the feature list; check-features below fails when no
# feature names it.
reached |= {i for i in known if i.startswith(("C-", "I-"))}
for m in modules:
    hits, gaps = scope.file_steps(f"lib/cmd/{m}.sh", rules, steps)
    reached |= set(hits)
    if not hits:
        bad.append(f"lib/cmd/{m}.sh has no step and is not listed as not covered")
# ssh-config has no module: bin/omarig answers it, so only the core set reaches it.
bad += [f"no rule selects {i}" for i in known if i not in reached and i != "H10-ssh-config"]
# The calls without --vm, by what follows bin/omarig: H03 only compares the link's target.
no_vm = {"H03": ('")" = ', '" && {'), "H04": ('" vm add "$VM"',), "H10-version": ('" version',),
         "H10-help": ('" --help',), "H10-vm-list": ('" vm list',)}
for s in steps:
    command = s["command"]
    good = ('" --vm "$VM" ',) + no_vm.get(s["id"], ())
    if "%q --vm %q " in command:  # printed for the person: the VM is printf's next argument
        good += ('" "$VM"',)
    if any(not command[c.end():].startswith(good) for c in re.finditer("bin/omarig", command)):
        bad.append(f"{s['id']} calls omarig without the test VM")
    if re.search(r"(^|[;&|({!]|\b(do|then|else))\s*omarig\s", command):
        bad.append(f"{s['id']} calls the installed omarig")
print("\n".join(bad))
sys.exit(bool(bad))
PYTABLES
}
check "test list and scope map fit together and cover every command module" ht_tables "$ht/references"
htdir=$(mktemp -d)
cp "$ht"/references/*.tsv "$htdir/"
grep -v '^lib/cmd/git-token' "$ht/references/scope-map.tsv" >"$htdir/scope-map.tsv"
# Succeeds if ht_tables fails on the folder ($1) and names $2.
ht_tables_fail() { ! ht_tables "$1" >"$htdir/out" && grep -qF -- "$2" "$htdir/out"; }
check "the check catches a command module nobody listed" ht_tables_fail "$htdir" "lib/cmd/git-token.sh has no step"
# One call without --vm, one that is only printed, and one of the installed omarig.
sed -e '/^C-update-claude/s/ --vm "$VM" update-claude --check/ update-claude --check/' \
  -e '/^C-menu/s/%q --vm %q menu/%q menu/' -e '/^C-dns/s/"$WORK\/bin\/omarig"/omarig/' \
  "$ht/references/test-list.tsv" >"$htdir/test-list.tsv"
check "the check catches a step that calls omarig without the test VM" \
  ht_tables_fail "$htdir" "C-update-claude calls omarig without the test VM"
check "the check catches a printed line without the test VM" \
  ht_tables_fail "$htdir" "C-menu calls omarig without the test VM"
check "the check catches a step that calls the installed omarig" \
  ht_tables_fail "$htdir" "C-dns calls the installed omarig"
# Checks the case files ($2, a folder) against the CHANGELOG ($1) and the real test list (OMARIG-133).
ht_cases() { python3 -I "$ht/scripts/scope.py" check-cases "$1" "$2" "$ht/references/test-list.tsv"; }
# Succeeds if ht_cases fails on the CHANGELOG ($1) and the case files ($2) and names $3.
ht_cases_fail() { ! ht_cases "$1" "$2" >"$htdir/out" && grep -qF -- "$3" "$htdir/out"; }
check "every CHANGELOG bullet has its row in changelog-cases" \
  ht_cases "$REPO_ROOT/CHANGELOG.md" "$ht/references/changelog-cases"
awk '{ print } /^## Unreleased/ { print "\n- **A new bullet nobody classified.** More." }' \
  "$REPO_ROOT/CHANGELOG.md" >"$htdir/new-bullet.md"
check "the check catches a CHANGELOG bullet without a row" \
  ht_cases_fail "$htdir/new-bullet.md" "$ht/references/changelog-cases" "A new bullet nobody classified."
awk '/^## 0\.3\.0/ { print "## 9.9.9 – 2026-01-01\n" } { print }' "$REPO_ROOT/CHANGELOG.md" >"$htdir/release.md"
check "the check catches a release without a case file" \
  ht_cases_fail "$htdir/release.md" "$ht/references/changelog-cases" "9.9.9 has no file"
# Checks the feature list against a help text ($1), the modules, docs/security.md and the test list.
ht_features() {
  python3 -I "$ht/scripts/scope.py" check-features "$ht/references/features.tsv" --help-text "$1" \
    --modules "$REPO_ROOT/lib/cmd" --security "$REPO_ROOT/docs/security.md" --list "$ht/references/test-list.tsv"
}
# Succeeds if ht_features fails on the help text ($1) and names $2.
ht_features_fail() { ! ht_features "$1" >"$htdir/out" && grep -qF -- "$2" "$htdir/out"; }
"$REPO_ROOT/bin/omarig" --help >"$htdir/help"
check "every command, module and isolation principle has its row in features.tsv, and every case its feature" \
  ht_features "$htdir/help"
{ cat "$htdir/help"; echo "  brand-new <x>      A command nobody listed"; } >"$htdir/new-help"
check "the check catches a new command without a feature row" \
  ht_features_fail "$htdir/new-help" "the command brand-new has no row"
rm -rf "$htdir"

# ── 4. VM ────────────────────────────────────────────────────────────────────
# Runs bin/omarig for the chosen VM (--vm), or for the default VM without the option (OMARIG-93).
omarig_run() {
  if [ -n "$SMOKE_VM" ]; then "$OMARIG" --vm "$SMOKE_VM" "$@"; else "$OMARIG" "$@"; fi
}
# Checks the running VM: doctor, then rig and the seats over SSH.
vm_checks() {
  echo "VM: omarig doctor"
  if omarig_run doctor; then t_ok "omarig doctor"; else t_bad "omarig doctor"; fi
  echo "VM: interfaces"
  check "ssh $SSH_ALIAS rig ps --json (no login shell)" ssh "$SSH_ALIAS" rig ps --json
  local ps
  ps=$(ssh "$SSH_ALIAS" rig ps --json)
  check "kernel running" python3 -c 'import json,sys; r={x["name"]:x for x in json.loads(sys.argv[1])}; assert r["kernel"]["status"]=="running"' "$ps"
  check "example-team running" python3 -c 'import json,sys; r={x["name"]:x for x in json.loads(sys.argv[1])}; assert r["example-team"]["status"]=="running"' "$ps"
  check "dashboard session operator-human@kernel present" ssh "$SSH_ALIAS" rig ps --nodes --rig kernel --json --fields canonicalSessionName \| grep -q operator-human@kernel
  check "seat orch-lead@example-team readable (rig capture)" ssh "$SSH_ALIAS" rig capture orch-lead@example-team --lines 5
}
# Checks omarig open and the web UI → bridge → herdr tab path (--herdr).
herdr_checks() {
  local log rig_id before
  echo "herdr-app"
  if omarig_run open orch-lead@example-team --read-only >/dev/null; then t_ok "omarig open orch-lead@example-team (herdr tab)"
  else t_bad "omarig open orch-lead@example-team"; fi
  # Web UI "Open in cmux" → cmux stand-in → omarig bridge → herdr-app tab
  log="${XDG_STATE_HOME:-$HOME/.local/state}/omarig/bridge-$VM_NAME.log"
  rig_id=$(ssh "$SSH_ALIAS" rig ps --json | python3 -c 'import json,sys; print([r["rigId"] for r in json.load(sys.stdin) if r["name"]=="example-team"][0])')
  before=$(grep -c "open dev-review@example-team" "$log" 2>/dev/null || true)
  check "bridge running" omarig_run bridge status
  check "web UI open-cmux (dev.review)" curl -fsS -X POST "http://127.0.0.1:$UI_HOST_PORT/api/rigs/$rig_id/nodes/dev.review/open-cmux" -H 'Content-Type: application/json' -d '{}'
  check "bridge opened dev-review@example-team" log_grows "$log" "open dev-review@example-team" "${before:-0}"
  # Web UI "Open in herdr" → Herdr server in the VM → watcher → bridge
  before=$(grep -c "open orch-lead@example-team" "$log" 2>/dev/null || true)
  check "web UI terminal open, provider herdr" curl -fsS -X POST "http://127.0.0.1:$UI_HOST_PORT/api/terminal/open" -H 'Content-Type: application/json' -d '{"provider":"herdr","view":"rig:example-team"}'
  check "bridge opened orch-lead@example-team (herdr)" log_grows "$log" "open orch-lead@example-team" "${before:-0}"
  check "VM Herdr workspace closed again" bash -c '! ssh "$1" herdr workspace list | grep -q workspace_id' _ "$SSH_ALIAS"
}
# log_grows <log> <text> <count>: succeeds once the log holds the text more than <count> times,
# polling for up to 30 s (OMARIG-134: a fixed wait was too short on a slow computer, and wasted
# time on a fast one).
log_grows() {
  local i
  for i in $(seq 1 30); do
    [ "$(grep -c -- "$2" "$1" 2>/dev/null)" -gt "$3" ] && return 0
    [ "$i" = 30 ] || sleep 1
  done
  return 1
}
# Restarts the VM and checks it again (--restart).
restart_checks() {
  echo "Restart: omarig down && omarig up"
  if omarig_run down && omarig_run up; then t_ok "down/up"; else t_bad "down/up"; fi
  sleep 20
  vm_checks
}
# Runs the VM checks the options ask for when the VM runs. A VM chosen with --vm that doesn't run
# fails with the command that starts it; the default VM is skipped, as before.
vm_run() {
  if [ -n "$SMOKE_VM" ] && ! command -v limactl >/dev/null 2>&1; then
    t_bad "limactl not found: install Lima with host/install.sh"
    return 0
  fi
  if ! command -v limactl >/dev/null 2>&1 || [ "$(vm_status)" != Running ]; then
    if [ -n "$SMOKE_VM" ]; then t_bad "VM $VM_NAME is not running: omarig --vm $VM_NAME up"
    else echo "VM $VM_NAME is not running – VM checks skipped."; fi
    return 0
  fi
  vm_checks
  if [ "$HERDR" = 1 ]; then herdr_checks; fi
  if [ "$RESTART" = 1 ]; then restart_checks; fi
}
# Runs the VM part: loads the chosen VM's settings (the default VM's without --vm), then its checks.
# Without --vm and without config.env it is skipped, as before.
vm_part() {
  if [ -z "$SMOKE_VM" ] && [ ! -f "$REPO_ROOT/config.env" ]; then
    echo "config.env missing – VM checks skipped."
    return 0
  fi
  # Empty: the default VM, as bin/omarig does without --vm. Set only here: render_variant's
  # load_config above must read its own config.env.
  SELECTED_VM=$SMOKE_VM
  load_config
  vm_run
}

echo "VM part, stubbed (OMARIG-93): --vm reaches every omarig call, the default VM stays as before"
vmt=$(mktemp -d)
cat >"$vmt/omarig" <<STUB
#!/bin/sh
printf '%s\n' "\$*" >>"$vmt/calls"
STUB
chmod +x "$vmt/omarig"
# vm_stubbed <vm, or empty for none>: the VM checks with --herdr and --restart against stubbed omarig,
# ssh, curl and sleep; prints the omarig calls they made.
vm_stubbed() {
  rm -f "$vmt/calls"
  (
    OMARIG="$vmt/omarig" SMOKE_VM=$1 VM_NAME=${1:-omarig} SSH_ALIAS=lima-stub UI_HOST_PORT=1 XDG_STATE_HOME="$vmt/state"
    # Answers rig ps like a VM with the example team; every other call succeeds silently.
    ssh() { if [ "$*" = "lima-stub rig ps --json" ]; then echo '[{"name":"example-team","rigId":"r1","status":"running"}]'; fi; }
    # Succeeds without a request.
    # shellcheck disable=SC2329 # called by name through check "$@" in herdr_checks
    curl() { :; }
    # Returns at once.
    sleep() { :; }
    export -f ssh curl
    vm_checks
    herdr_checks
    restart_checks
  ) >/dev/null 2>&1 || true
  cat "$vmt/calls" 2>/dev/null || true
}
check "--vm work: the six omarig calls, each with --vm work" diff <(vm_stubbed work) <(printf -- '--vm work %s\n' doctor \
  'open orch-lead@example-team --read-only' 'bridge status' down up doctor)
check "--vm work: no omarig call without --vm work" bash -c '[ "$(grep -vc "^--vm work " <<<"$1")" = 0 ]' _ "$(vm_stubbed work)"
check "no --vm: the same six calls without --vm, as before" diff <(vm_stubbed "") <(printf '%s\n' doctor \
  'open orch-lead@example-team --read-only' 'bridge status' down up doctor)
# A checkout without config.env and a sandbox home with only work's settings file.
mkdir -p "$vmt/repo" "$vmt/home/.config/omarig/vm-config"
cp "$REPO_ROOT/versions.env" "$vmt/repo/"
sed 's/^VM_NAME=.*/VM_NAME=work/' "$REPO_ROOT/config.example.env" >"$vmt/home/.config/omarig/vm-config/work.env"
# loads_vm <vm>: load_config for that VM in the copy without config.env; prints VM_NAME and SSH_ALIAS.
loads_vm() {
  (
    REPO_ROOT="$vmt/repo" HOME="$vmt/home" SELECTED_VM=$1
    load_config
    echo "$VM_NAME $SSH_ALIAS"
  ) 2>&1
}
check "--vm work without config.env: work's settings load (VM_NAME, SSH_ALIAS)" grep -qx 'work lima-work' <(loads_vm work)
check "--vm other without its settings file: the message names it" grep -q 'no settings file for VM other: create .*/vm-config/other\.env' <(loads_vm other)
if loads_vm other >/dev/null; then t_bad "--vm other without its settings file: stops"; else t_ok "--vm other without its settings file: stops"; fi
# parse_stops <args…>: tests/smoke.sh with these arguments exits 1 with one line, before the first check.
parse_stops() {
  local out rc=0
  out=$(HOME="$vmt/home" bash "$REPO_ROOT/tests/smoke.sh" "$@" 2>&1) || rc=$?
  [ "$rc" = 1 ] && [ "$(printf '%s\n' "$out" | wc -l)" -eq 1 ] && ! grep -q ShellCheck <<<"$out"
}
for args in "--vm" "--vm|bad name" "--vm|-x" "--vm|a|--vm|b" "--bogus" "--vm|nope"; do
  IFS='|' read -r -a av <<<"$args"
  check "tests/smoke.sh ${args//|/ }: stops before the first check, one line, exit 1" parse_stops "${av[@]}"
done
check "tests/smoke.sh --vm nope: names its settings file" bash -c 'HOME="$2" bash "$1" --vm nope 2>&1 | grep -q "no settings file for VM nope: create .*/vm-config/nope\.env"' \
  _ "$REPO_ROOT/tests/smoke.sh" "$vmt/home"
check "tests/smoke.sh --help: exit 0, names --vm <name>" bash -c 'bash "$1" --help | grep -q -- "--vm <name>"' _ "$REPO_ROOT/tests/smoke.sh"
# vm_stopped <vm, or empty> [whole]: vm_run with limactl answering Stopped and VM_NAME preset; with
# "whole", vm_part instead, in the checkout copy without config.env and the sandbox home that has only
# work's settings, so VM_NAME comes from load_config. Prints what it printed, then "omarig call: <args>"
# for each omarig call of that run.
vm_stopped() {
  rm -f "$vmt/calls"
  (
    OMARIG="$vmt/omarig" SMOKE_VM=$1
    # Reports the VM as stopped.
    limactl() { echo Stopped; }
    if [ "${2:-}" = whole ]; then
      REPO_ROOT="$vmt/repo" HOME="$vmt/home"
      unset VM_NAME SSH_ALIAS SELECTED_VM
      vm_part
    else
      VM_NAME=${1:-omarig}
      vm_run
    fi
  ) 2>&1
  if [ -e "$vmt/calls" ]; then sed 's/^/omarig call: /' "$vmt/calls"; fi
}
out=$(vm_stopped work)
check "--vm work, VM stopped: a failed check that names omarig --vm work up" grep -q '^  FAIL  VM work is not running: omarig --vm work up$' <<<"$out"
check "--vm work, VM stopped: no omarig call" bash -c '! grep -q "^omarig call: " <<<"$1"' _ "$out"
out=$(vm_stopped "")
check "no --vm, VM stopped: skipped as before, no failed check" bash -c 'grep -q "^VM omarig is not running – VM checks skipped\.$" <<<"$1" && ! grep -q FAIL <<<"$1"' _ "$out"
out=$(vm_stopped work whole)
check "--vm work, no config.env: the VM part loads work's settings and names omarig --vm work up" grep -q '^  FAIL  VM work is not running: omarig --vm work up$' <<<"$out"
check "--vm work, no config.env: that line only, no other output, no omarig call" bash -c '[ "$1" = "  FAIL  VM work is not running: omarig --vm work up" ]' _ "$out"
out=$(vm_stopped "" whole)
check "no --vm, no config.env: the VM part is skipped as before" bash -c '[ "$1" = "config.env missing – VM checks skipped." ]' _ "$out"
# shellcheck disable=SC2123 # an empty PATH on purpose, in this subshell only: no limactl
out=$( (PATH="$vmt/no-tools" SMOKE_VM=work VM_NAME=work && vm_run) 2>&1)
check "--vm work without limactl: a failed check that names host/install.sh" grep -qx '  FAIL  limactl not found: install Lima with host/install.sh' <<<"$out"
# shellcheck disable=SC2123 # an empty PATH on purpose, in this subshell only: no limactl
out=$( (PATH="$vmt/no-tools" SMOKE_VM="" VM_NAME=omarig && vm_run) 2>&1)
check "no --vm without limactl: skipped as before" grep -qx 'VM omarig is not running – VM checks skipped.' <<<"$out"
rm -rf "$vmt"

vm_part

echo
echo "smoke: $PASS ok, $FAIL failed"
[ "$FAIL" -eq 0 ]
