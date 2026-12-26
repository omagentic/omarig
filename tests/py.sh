#!/usr/bin/env bash
# The host's Python programs in lib/py (OMARIG-22) without a VM: each with normal, empty and
# broken input, hostile values, and against the snippet it replaced (copied in below as the
# oracle). Also: each compiles under python3 -I, imports only the standard library, and names
# its attack-pattern row or says why it has none. Last, tests/osv-diff2html.py (the weekly OSV
# check) against a local stub.
#
#   tests/py.sh        all cases
#   tests/py.sh -v     also print each program's output
# shellcheck disable=SC2016 # for the whole file: the hostile values ($(id), backticks) are literal
set -uo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
PY="$REPO_ROOT/lib/py"
VERBOSE=0
[ "${1:-}" = -v ] && VERBOSE=1
PASS=0 FAIL=0
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin"
OUT="$WORK/out"

# r <program> <args…>: run one lib/py program (stdin passed on); stdout in $OUT, the exit
# status in $WORK/rc, stderr in $WORK/err.
r() {
  local p=$1; shift
  PATH="$WORK/bin:/usr/bin:/bin" python3 -I "$PY/$p" "$@" >"$OUT" 2>"$WORK/err"
  echo $? >"$WORK/rc"
  [ "$VERBOSE" = 1 ] && { echo "--- $p $*"; cat "$OUT" "$WORK/err"; }
  return 0
}
# o <program text> <args…>: run an old snippet the same way, into $WORK/old (stdin passed on).
o() {
  local p=$1; shift
  PATH="$WORK/bin:/usr/bin:/bin" python3 -c "$p" "$@" >"$WORK/old" 2>/dev/null
  echo $? >"$WORK/oldrc"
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
# Passes if the program printed nothing on stdout.
expect_empty() {
  if [ ! -s "$OUT" ]; then PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"
  else FAIL=$((FAIL + 1)); printf '  FAIL  %s (printed: %s)\n' "$1" "$(head -c 200 "$OUT")"; fi
}
# Passes if the program's stdout and exit status equal the old snippet's.
same() {
  if cmp -s "$OUT" "$WORK/old" && cmp -s "$WORK/rc" "$WORK/oldrc"; then PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"
  else FAIL=$((FAIL + 1)); printf '  FAIL  %s (exit %s, old %s)\n' "$1" "$(cat "$WORK/rc")" "$(cat "$WORK/oldrc")"; diff "$WORK/old" "$OUT" | head -5; fi
}

echo "every file"
# sys.stdlib_module_names came with Python 3.10; macOS's own python3 is 3.9, so there the
# imports case is skipped and says so.
STDLIB_LIST=$(python3 -I -c 'import sys; print(int(hasattr(sys, "stdlib_module_names")))')
for f in "$PY"/*.py; do
  n=$(basename "$f")
  cp "$f" "$WORK/$n"
  expect "$n compiles (python3 -I -m py_compile)" '^0$' <(cd "$WORK" && python3 -I -m py_compile "$n"; echo $?)
  [ "$STDLIB_LIST" = 1 ] || echo "  skip  $n imports only the standard library (needs Python 3.10)"
  [ "$STDLIB_LIST" != 1 ] || expect "$n imports only the standard library" '^ok$' <(python3 -I - "$f" <<'PYCHECK'
import ast, sys
tree = ast.parse(open(sys.argv[1]).read())
mods = {a.name.split(".")[0] for n in ast.walk(tree) if isinstance(n, ast.Import) for a in n.names}
mods |= {n.module.split(".")[0] for n in ast.walk(tree) if isinstance(n, ast.ImportFrom) and n.module}
print("ok" if mods <= set(sys.stdlib_module_names) else "not stdlib: %s" % sorted(mods - set(sys.stdlib_module_names)))
PYCHECK
)
  expect "$n: its docstring names its attack-pattern row, or why it has none" 'A[0-9]+|No attack-pattern row' <(python3 -I -c 'import ast, sys; print(ast.get_docstring(ast.parse(open(sys.argv[1]).read())) or "")' "$f")
done
expect "ten programs: one per moved snippet, other_vms.py (OMARIG-35), vm_defaults.py and vm_list.py (OMARIG-40), config_edit.py (OMARIG-44), put_name.py (OMARIG-102), forward_state.py (OMARIG-92)" '^10$' <(find "$PY" -name '*.py' | wc -l)

echo "kv_state.py (omarig open's state files)"
ORACLE_KV='
import json, os, sys
path, op, key = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    data = json.load(open(path))
except (OSError, ValueError):
    data = {}
if op == "get":
    print(data.get(key, ""))
else:
    data[key] = sys.argv[4]
    os.makedirs(os.path.dirname(path), exist_ok=True)
    json.dump(data, open(path, "w"))
'
f="$WORK/kv/state.json" g="$WORK/kv-old/state.json"
r kv_state.py "$f" get space:example-team; o "$ORACLE_KV" "$g" get space:example-team
same "no file: an empty line, as before"
for v in s1 '$(id)' '`id`' "$(printf 'a\nb')" "$(printf 'esc\033[2J')" ''; do
  r kv_state.py "$f" set "tab:x" "$v"; o "$ORACLE_KV" "$g" set "tab:x" "$v"
  r kv_state.py "$f" get "tab:x"; o "$ORACLE_KV" "$g" get "tab:x"
  same "set, then get $(printf '%q' "$v"): the same as before"
done
expect "the file the old snippet wrote and this one are the same" '^same$' <(cmp -s "$f" "$g" && echo same)
printf '{"tab:x":' >"$f"; cp "$f" "$g"
r kv_state.py "$f" get tab:x; o "$ORACLE_KV" "$g" get tab:x
same "broken JSON in the file: empty, as before"
r kv_state.py "$f" set tab:y t2
expect "broken JSON in the file: set starts over" '^\{"tab:y": "t2"\}$' "$f"
printf '[1, 2]' >"$f"
r kv_state.py "$f" get tab:x
expect "a list in the file: empty (the old snippet stopped with a traceback)" '^0$' "$WORK/rc"
r kv_state.py "$f" get
expect "wrong arguments: exit 2" '^2$' "$WORK/rc"
expect_empty "wrong arguments: nothing on stdout"
r kv_state.py "$f" del tab:x
expect "an unknown operation: exit 2" '^2$' "$WORK/rc"
mkdir -p "$WORK/ro" && chmod 500 "$WORK/ro"
r kv_state.py "$WORK/ro/sub/state.json" set k v
expect "a folder it can't write: exit 3" '^3$' "$WORK/rc"
expect "a folder it can't write: one line, no traceback" '^kv_state\.py: can.t write ' "$WORK/err"
expect_not "a folder it can't write: no traceback" 'Traceback' "$WORK/err"
chmod 700 "$WORK/ro"

echo "herdr_state.py (omarig open in herdr-app)"
# hc get <terminal>: x-live runs omarig-vm attach, x-shell is back at a host shell, x-old attached
# the way omarig did before omarig-vm attach, x-dead ended; x-junk answers no JSON.
cat >"$WORK/bin/hc" <<'HC'
#!/bin/sh
case $2 in
  x-live*) echo '{"state":"live","foreground":{"argv":["sh","-c","ssh … omarig-vm attach a@r"]}}' ;;
  x-shell*) echo '{"state":"live","foreground":{"argv":["/usr/bin/zsh","-i"]}}' ;;
  x-old*) echo '{"state":"live","foreground":{"argv":["sh","-c","ssh … rig terminal attach a@r"]}}' ;;
  x-dead*) echo '{"state":"dead"}' ;;
  *) echo 'not json' ;;
esac
HC
chmod +x "$WORK/bin/hc"
ORACLE_HERDR='
import json, subprocess, sys
sid, ls_json = sys.argv[1], sys.argv[2]
def attached(term):
    try:
        t = json.loads(subprocess.run(["hc", "get", term], capture_output=True, text=True).stdout)
    except (OSError, ValueError):
        return False
    fg = " ".join((t.get("foreground") or {}).get("argv") or [])
    return t.get("state") == "live" and "omarig-vm attach" in fg
for sp in json.loads(ls_json).get("spaces", []):
    if sp.get("id") != sid:
        continue
    print("space", sp["id"], sp.get("name") or "")
    for tab in sp.get("tabs", []):
        terms = [t.get("terminal") for t in tab.get("terminals", [])]
        print("tab", tab["id"], int(bool(terms) and all(attached(t) for t in terms)))
    break
'
ls1='{"spaces":[{"id":"s0","name":"other","tabs":[]},{"id":"s1","name":"example-team@omarig","tabs":[{"id":"t1","terminals":[{"terminal":"x-live1"}]},{"id":"t2","terminals":[{"terminal":"x-shell"}]},{"id":"t3","terminals":[{"terminal":"x-old"}]},{"id":"t4","terminals":[{"terminal":"x-dead"}]},{"id":"t5","terminals":[]},{"id":"t6","terminals":[{"terminal":"x-live2"},{"terminal":"x-junk"}]},{"id":"t7","terminals":[{"terminal":"x-live3"},{"terminal":"x-live4"}]}]}]}'
printf '%s' "$ls1" | r herdr_state.py s1; o "$ORACLE_HERDR" s1 "$ls1"
same "a space with live, ended, old, empty and mixed tabs: the same lines as before"
expect "only the tabs that still run omarig-vm attach are live" '^tab t1 1$'
expect "a tab back at a host shell is not live" '^tab t2 0$'
printf '%s' "$ls1" | r herdr_state.py s9; o "$ORACLE_HERDR" s9 "$ls1"
same "another space's id: nothing, as before"
printf '{"spaces":[]}' | r herdr_state.py s1; o "$ORACLE_HERDR" s1 '{"spaces":[]}'
same "no spaces: nothing, as before"
ls2='{"spaces":[{"id":"s1","name":"$(id) `id` \u001b[2J","tabs":[{"id":"t;id","terminals":[{"terminal":"x-live"}]}]}]}'
printf '%s' "$ls2" | r herdr_state.py s1; o "$ORACLE_HERDR" s1 "$ls2"
same "names and ids with shell syntax and ESC: printed as before, never run"
printf '{"spaces":[{"id":' | r herdr_state.py s1
expect "broken JSON: exit 3" '^3$' "$WORK/rc"
expect_empty "broken JSON: nothing on stdout"
expect_not "broken JSON: no traceback" 'Traceback' "$WORK/err"
printf '{"spaces":[{"id":"s1"},' | r herdr_state.py s1
expect "cut JSON: exit 3" '^3$' "$WORK/rc"
printf '{"spaces":[{"name":"no id"},{"id":"s1","tabs":[{"terminals":[]}]}]}' | r herdr_state.py s1
expect "a tab without an id: exit 3, nothing half printed" '^3$' "$WORK/rc"
expect_empty "a tab without an id: nothing on stdout"
r herdr_state.py </dev/null
expect "wrong arguments: exit 2" '^2$' "$WORK/rc"
r herdr_state.py --pane </dev/null
expect "--pane without a terminal: exit 2 (no wait on stdin)" '^2$' "$WORK/rc"
# --pane: the pane that ls lists for a terminal, in any space; nothing when none lists one
lsp='{"spaces":[{"id":"s1","tabs":[{"id":"t1","terminals":[{"terminal":"x-a","pane":"p-a","status":"idle"}]}]},{"id":"s2","tabs":[{"id":"t2","terminals":[{"terminal":"x-b","pane":"p-b"},{"terminal":"x-c"}]}]}]}'
printf '%s' "$lsp" | r herdr_state.py --pane x-b
expect "--pane: the pane of a terminal in another space" '^p-b$'
expect "--pane: exit 0" '^0$' "$WORK/rc"
printf '%s' "$lsp" | r herdr_state.py --pane x-a
expect "--pane: the first space's terminal" '^p-a$'
printf '%s' "$lsp" | r herdr_state.py --pane x-c
expect_empty "--pane: a terminal with no pane in ls prints nothing"
expect "--pane: and exits 0" '^0$' "$WORK/rc"
printf '%s' "$lsp" | r herdr_state.py --pane x-none
expect_empty "--pane: an unknown terminal prints nothing"
printf '%s' '{"spaces":[{"id":"s1","tabs":[{"id":"t1","terminals":[{"terminal":"x-d","pane":{"x":1}}]}]}]}' | r herdr_state.py --pane x-d
expect_empty "--pane: a pane that is not a string prints nothing"
expect "--pane: and exits 0" '^0$' "$WORK/rc"
printf '%s' '{"spaces":[{"id":"s1","tabs":[{"id":"t1","terminals":[{"terminal":"x-e","pane":"p\"1\nq"}]}]}]}' | r herdr_state.py --pane x-e
expect_empty "--pane: a pane with a quote and a newline prints nothing"
expect "--pane: and exits 0 (2)" '^0$' "$WORK/rc"
printf '%s' '{"spaces":[{"id":"s1","tabs":[{"id":"t1","terminals":[{"terminal":"x-f","pane":"p_1-2"}]}]}]}' | r herdr_state.py --pane x-f
expect "--pane: a plain id with _ and - is printed" '^p_1-2$'
printf '%s' '{"spaces":[{"id":' | r herdr_state.py --pane x-a
expect "--pane: broken JSON: exit 3" '^3$' "$WORK/rc"
expect_empty "--pane: broken JSON: nothing on stdout"
expect_not "--pane: broken JSON: no traceback" 'Traceback' "$WORK/err"

echo "cmux_ref.py (omarig open in cmux)"
ORACLE_CMUX='
import json, re, sys
kind, raw = sys.argv[1], sys.argv[2]
keys = {"workspace": ["workspace_ref", "workspace_id", "ref", "id"],
        "surface": ["created_surface_ref", "created_surface_id", "surface_ref", "surface_id", "ref", "id"]}[kind]
try:
    data = json.loads(raw)
except ValueError:
    data = raw
if isinstance(data, dict):
    rows = data.get("surfaces") or data.get("panels") or data.get("pane_surfaces")
    if isinstance(rows, list) and rows:
        data = rows[0]
    for k in keys:
        if isinstance(data.get(k), str) and data[k].strip():
            print(data[k].strip()); break
else:
    m = re.search(kind + r":\S+", str(data))
    print(m.group(0) if m else "")
'
n=0
while IFS= read -r line; do
  kind=${line%% *} reply=${line#* }
  n=$((n + 1))
  r cmux_ref.py "$kind" "$reply"; o "$ORACLE_CMUX" "$kind" "$reply"
  same "reply $n ($kind): the same handle as before"
done <<'REPLIES'
workspace {"workspace_ref":"workspace:3"}
workspace {"workspace_id":"  w7  ","ref":"r"}
workspace {"ok":true}
workspace OK workspace:12 created
workspace no handle here
workspace [1,2]
surface {"created_surface_ref":"surface:9"}
surface {"surfaces":[{"surface_ref":"surface:1"},{"surface_ref":"surface:2"}]}
surface {"panels":[{"id":"p1"}]}
surface {"pane_surfaces":[]}
surface OK surface:4 $(id)
surface {"surface_id":"surface:5;id"}
surface
REPLIES
r cmux_ref.py surface '{"surfaces":["not an object"]}'
expect "a list of strings: no handle, exit 0 (the old snippet stopped with a traceback)" '^0$' "$WORK/rc"
expect_empty "a list of strings: nothing on stdout"
r cmux_ref.py pane '{}'
expect "an unknown kind: exit 2" '^2$' "$WORK/rc"
expect_empty "an unknown kind: nothing on stdout"

echo "seat_known.py (omarig bridge, A8 and A9)"
ORACLE_SEAT='import json,sys
sys.exit(0 if sys.argv[1] in {e.get("canonicalSessionName") for e in json.load(sys.stdin).get("entries", [])} else 1)'
nodes='{"entries":[{"canonicalSessionName":"dev-lead@example-team"},{"canonicalSessionName":"$(id)@example-team"},{"x":1}]}'
for seat in dev-lead@example-team reviewer@example-team '$(id)@example-team' "$(printf 'dev-lead@example-team\n')" ''; do
  printf '%s' "$nodes" | r seat_known.py "$seat"; printf '%s' "$nodes" | o "$ORACLE_SEAT" "$seat"
  same "seat $(printf '%q' "$seat"): known or unknown as before"
done
expect "a listed seat is known (exit 0)" '^0$' <(printf '%s' "$nodes" | PATH=/usr/bin:/bin python3 -I "$PY/seat_known.py" dev-lead@example-team; echo $?)
printf '{"entries":[]}' | r seat_known.py dev-lead@example-team
expect "no seats: unknown (exit 1)" '^1$' "$WORK/rc"
expect_empty "no seats: nothing on stdout"
printf '{"entries":[' | r seat_known.py dev-lead@example-team
expect "broken JSON: exit 3, never 0" '^3$' "$WORK/rc"
expect_not "broken JSON: no traceback" 'Traceback' "$WORK/err"
printf '[1,2]' | r seat_known.py dev-lead@example-team
expect "a list instead of the object: exit 3" '^3$' "$WORK/rc"
printf '{"entries":[{"canonicalSessionName":["a"]}]}' | r seat_known.py dev-lead@example-team
expect "a name that isn't a string: exit 3, never 0" '^3$' "$WORK/rc"
python3 -I -c 'import json; print(json.dumps({"entries": [{"canonicalSessionName": "s%d@r" % i} for i in range(1200)]}))' >"$WORK/many.json"
r seat_known.py s1199@r <"$WORK/many.json"
expect "1200 seats: the last one is found" '^0$' "$WORK/rc"
r seat_known.py
expect "wrong arguments: exit 2" '^2$' "$WORK/rc"

echo "other_vms.py (omarig menu, A29)"
C="$WORK/cfg"
mkdir -p "$C/vms" "$WORK/co-b/bin"
echo "$WORK/co-b" >"$C/vms/work"
echo "/srv/co-c" >"$C/vms/omarig-c"
echo "/srv/me" >"$C/vms/omarig"
echo "/srv/orphan" >"$C/vms/orphan"
printf 'omarig Running\nwork Running\nomarig-c Stopped\nforeign Running\n' | r other_vms.py "$C" omarig
expect "normal: a running VM with its checkout" "^work	running	$WORK/co-b\$"
expect "normal: a stopped one" '^omarig-c	stopped	/srv/co-c$'
expect "normal: exactly those two lines" '^2$' <(wc -l <"$OUT")
expect_not "normal: this VM, a foreign VM and an orphan aren't listed" '^(omarig|foreign|orphan)	'
expect "normal: exit 0" '^0$' "$WORK/rc"
printf 'work Running\nomarig Stopped\n' | r other_vms.py "$C" work
expect "from the second VM: the default VM is listed" '^omarig	stopped	/srv/me$'
expect_not "from the second VM: not itself" '^work	'
printf 'work Running\nwork Stopped\n' | r other_vms.py "$C" omarig
expect "a name twice in limactl's list: the first line wins" '^work	running	'
r other_vms.py "$C" omarig </dev/null
expect_empty "empty limactl output: nothing listed"
expect "empty limactl output: exit 0" '^0$' "$WORK/rc"
printf 'work Running\n' | r other_vms.py "$WORK/none" omarig
expect_empty "no config directory: nothing listed"
expect "no config directory: exit 0" '^0$' "$WORK/rc"
printf 'garbage\n\n  \nwork\nwork Running extra\n\377\376 Running\n' | r other_vms.py "$C" omarig
expect_empty "broken limactl lines: nothing listed"
expect "broken limactl lines: exit 0" '^0$' "$WORK/rc"
expect_not "broken input: no traceback" 'Traceback' "$WORK/err"
r other_vms.py "$C"
expect "wrong arguments: exit 2" '^2$' "$WORK/rc"
expect_empty "wrong arguments: nothing on stdout"
# Hostile names and paths: each one skipped (a name) or left out (a path), never printed.
H="$WORK/hostile"
mkdir -p "$H/vms"
esc=$(printf '\033]0;title\007')
names=("$esc" "$(printf 'nl\nx')" 'x;id' '$(id)' '`id`' '-dash' '.dot' 'a b')
lima=""
for n in "${names[@]}"; do : >"$H/vms/$n"; lima="$lima$n Running"$'\n'; done
for v in p q r s t u; do lima="${lima}omarig-$v Running"$'\n'; done
printf '/ok/a dir\n' >"$H/vms/omarig-p"
printf '/ok\033[2J\n' >"$H/vms/omarig-q"
printf '/ok/$(id)\n' >"$H/vms/omarig-r"
printf '/%s\n' "$(printf 'x%.0s' $(seq 5000))" >"$H/vms/omarig-s"
echo /ok/linked >"$WORK/plain-entry"
ln -s "$WORK/plain-entry" "$H/vms/omarig-t"     # a symlink to a plain entry: still not read
mkfifo "$H/vms/omarig-u"                        # a FIFO: never blocks, its path isn't read
long=$(printf 'a%.0s' $(seq 5000))
printf '%s%s Running\n' "$lima" "$long" | r other_vms.py "$H" omarig
expect_not "hostile: no control character printed" "$(printf '[\001-\010\013-\037\177]')"
expect_not "hostile: no shell syntax printed" '[;$`() ]'
expect_not "hostile: no name starting with - or ." '^[-.]'
expect_not "hostile: no 5000-byte name" 'aaaaaaaaaaaaaaaaaaaa'
expect "hostile: names that are plain are still listed, without their bad path" '^6$' <(grep -cE '^omarig-[p-u]	running	$' "$OUT")
expect "hostile: nothing else" '^6$' <(wc -l <"$OUT")
expect_not "hostile: a symlinked entry's path isn't read" '/ok/linked'
# The name limit (A29): 64 bytes are listed, 65 are skipped.
L="$WORK/long"
mkdir -p "$L/vms"
n64=$(printf 'a%.0s' $(seq 64)); n65=$(printf 'b%.0s' $(seq 65))
: >"$L/vms/$n64"; : >"$L/vms/$n65"
printf '%s Running\n%s Running\n' "$n64" "$n65" | r other_vms.py "$L" omarig
expect "a 64-byte name is listed" "^$n64	running	\$"
expect_not "a 65-byte name is skipped" "$n65"

echo "put_name.py (omarig put, A44)"
# pn <args…>: put_name.py; stdout in $OUT, exit status in $WORK/rc
pn() { python3 -I "$PY/put_name.py" "$@" >"$OUT" 2>"$WORK/err"; echo $? >"$WORK/rc"; }
pn name 'my notes.md'
expect "a plain name: its hex" '^6d79206e6f7465732e6d64$'
expect "a plain name: exit 0" '^0$' "$WORK/rc"
pn name "$(printf 'Gr\303\274\303\237e.md')"
expect "an umlaut: its UTF-8 bytes as hex" '^4772c3bcc39f652e6d64$'
for n in "$(printf 'a\033[31mb')" "$(printf 'a\302\205b')" .hidden . .. "$(printf 'x%.0s' $(seq 1 256))" "$(printf 'a\377b')"; do
  pn name "$n"
  expect "the name $(printf '%q' "${n:0:16}"): refused" '^1$' "$WORK/rc"
  expect "the name $(printf '%q' "${n:0:16}"): the rule, nothing of the name" '^(the file name (contains a control character|starts with a dot|is not valid UTF-8)|a file name has 1 to 255 bytes)$'
done
pn hex 6e6f7465732e6d64 6e6f7465732e6d64
expect "hex from the VM: the name" '^notes\.md$'
pn hex 6e6f7465732d39392e6d64 6e6f7465732e6d64
expect "hex from the VM: notes-99.md for notes.md" '^notes-99\.md$'
# Valid names, but not ones the VM may store notes.md as: other.md, notes-100.md, notes-1.md,
# notes.md-2, a reversed name (U+202E).
for h in 6f746865722e6d64 6e6f7465732d3130302e6d64 6e6f7465732d312e6d64 6e6f7465732e6d642d32 e280ae646d2e7365746f6e73; do
  pn hex "$h" 6e6f7465732e6d64
  expect "hex '$h' from the VM for notes.md: refused" '^1$' "$WORK/rc"
  expect_empty "hex '$h' from the VM for notes.md: nothing printed"
done
for h in 1b5b33316d 2e78 6E6F 6e6 '' 2f 6e00; do
  pn hex "$h" "$h"
  expect "hex '$h' from the VM: refused" '^1$' "$WORK/rc"
  expect_empty "hex '$h' from the VM: nothing printed"
done
pn
expect "no arguments: exit 2" '^2$' "$WORK/rc"
pn hex 6e6f7465732e6d64
expect "hex without the name sent: exit 2" '^2$' "$WORK/rc"
# The VM's helper needs PyYAML, which a host may lack; tests/vm-helper.sh runs the same check then.
if python3 -I -c 'import yaml' 2>/dev/null; then
  expect "the VM's rules and the host's agree on one list" '^ok$' <(python3 -I "$REPO_ROOT/tests/put-names.py" "$REPO_ROOT/vm/omarig-vm" "$PY/put_name.py")
else echo "  skip  the VM's rules against the host's (no PyYAML)"; fi

echo "vm_defaults.py (omarig vm add, A32)"
D="$WORK/vmcfg"
mkdir -p "$D/vm-config" "$D/vms" "$WORK/co-old/bin"
: >"$WORK/co-old/bin/omarig"
echo /srv/me >"$D/vms/omarig"; echo /srv/me >"$D/vms/work"
printf 'VM_NAME=work\nUI_HOST_PORT="17434"\n' >"$D/vm-config/work.env"
LIMA_D='omarig Running 8589934592 [{"guestPort":7433,"hostPort":17433}]\nwork Running 4294967296 [{"hostPort":17434}]\nlisten 17435\n'
# vd <name> <host MiB> <options…>: vm_defaults.py with this host (8 CPUs) and checkout /srv/me;
# stdin $LIMA_IN, by default $LIMA_D: omarig (8 GiB) and work (4 GiB) run, 17435 is listened on.
vd() {
  local name=$1 mib=$2; shift 2
  printf '%b' "${LIMA_IN-$LIMA_D}" | r vm_defaults.py "cfg=$D" "name=$name" default-vm=omarig default-port=17433 \
    checkout=/srv/me "host-mib=$mib" host-cpus=8 port-first=17433 port-tries=100 spare-mib=2048 \
    floor-mib=4096 cap-mib=8192 cap-cpus=4 "$@"
}
vd lab 32768
expect "normal: the first free port" '^port 17436$'
expect "normal: the default size" '^memory 8GiB$'
expect "normal: the default CPUs" '^cpus 4$'
expect "normal: no URL" '^url -$'
expect "normal: ref main" '^ref main$'
expect "normal: a new VM" '^exists 0$'
expect "normal: exactly six lines" '^6$' <(wc -l <"$OUT")
# Memory at the boundaries: 32 GiB host, 2 kept, 12 used: 18 GiB fit.
vd lab 32768 memory=18GiB
expect "memory: exactly the maximum fits" '^memory 18GiB$'
vd lab 32768 memory=18433MiB
expect "memory: one MiB over is refused, naming the largest" '^error: VM_MEMORY=18433MiB does not fit: the largest size that fits is 18GiB'
expect "memory: refused with exit 1" '^1$' "$WORK/rc"
vd lab 18432
expect "memory: exactly the floor free gives the floor" '^memory 4GiB$'
vd lab 18431
expect "memory: below the floor is refused" '^error: not enough free RAM for another VM'
vd lab 21000
expect "memory: the default is rounded down to whole GiB" '^memory 6GiB$'
vd lab 0
expect "memory: an unknown host size gives the default" '^memory 8GiB$'
vd lab 32768 memory=6144M
expect "memory: M is read and written as GiB" '^memory 6GiB$'
vd lab 32768 memory=1500MiB
expect "memory: not whole GiB stays MiB" '^memory 1500MiB$'
LIMA_IN='omarig Stopped 8589934592 null\nwork Running 4294967296 null\nforeign-x Running 99999999999 null\n' vd lab 16384
expect "memory: only running VMs in the registry count" '^memory 8GiB$'
# Ports
vd lab 32768 ui-port=17437
expect "port: a free given port" '^port 17437$'
for p in 1023 65536 00443 1e4 -1 '17437 ' "$(printf '17437\nx')"; do
  vd lab 32768 "ui-port=$p"
  expect "port '$p': refused" '^error: --ui-port: a port from 1024 to 65535'
done
vd lab 32768 ui-port=1024
expect "port: 1024 is the lowest" '^port 1024$'
vd lab 32768 ui-port=65535
expect "port: 65535 is the highest" '^port 65535$'
vd lab 32768 ui-port=17433
expect "port: the default VM's forward is taken" '^error: UI_HOST_PORT 17433 is used by VM omarig; use --ui-port 17436$'
vd lab 32768 port-tries=0 2>/dev/null
expect "a fact twice: wrong arguments" '^2$' "$WORK/rc"
LIMA_IN='' vd lab 32768
expect "no Lima VMs: the settings files still count (17433 default, 17434 work)" '^port 17435$'
# CPUs and URLs
vd lab 32768 cpus=8
expect "cpus: the host's count" '^cpus 8$'
vd lab 32768 cpus=9
expect "cpus: one more is refused" '^error: VM_CPUS=9, but this host has 8 CPUs; use --cpus 8 or less$'
for c in 0 -1 1000 2.5 ''; do vd lab 32768 "cpus=$c"; expect "cpus '$c': refused" '^error: --cpus'; done
for u in git@example.com:team/rigs.git https://example.com/team/rigs.git ssh://git@example.com:2222/team/rigs.git; do
  vd lab 32768 "rigs-repo=$u"
  expect "url $u: taken" "^url $u\$"
done
long=$(printf 'a%.0s' $(seq 5000))
for u in 'x;id' '$(id)' '`id`' "$(printf 'git@example.com:a\nb')" "git@example.com:$long" '-oProxyCommand=x' 'example' 'file' 'a b@c:d'; do
  vd lab 32768 "rigs-repo=$u"
  expect "url hostile: refused" '^error: --rigs-repo: '
  expect_not "url hostile: not echoed" ';id|\$\(id\)|`|aaaaaaaaaa|ProxyCommand|a b'
done
# Names: foreign Lima VM, another checkout, a checkout that is gone.
LIMA_IN="${LIMA_D}lab Running 0 null\n" vd lab 32768
expect "name: a foreign Lima VM is refused" '^error: a Lima VM named lab exists'
echo "$WORK/co-old" >"$D/vms/old"
vd old 32768
expect "name: another existing checkout's VM is refused" "^error: VM old belongs to the omarig checkout $WORK/co-old: "
printf '/x;id\n' >"$D/vms/old"
vd old 32768
expect "name: a checkout path that isn't plain isn't shown" '^error: VM old belongs to another omarig checkout \(path not shown\)'
echo /srv/gone >"$D/vms/old"
vd old 32768
expect "name: a checkout that is gone gives the name up" '^exists 0$'
rm -f "$D/vms/old"
# An existing settings file: values read by pattern, never run.
printf 'VM_NAME=lab\nUI_HOST_PORT=17440\nUI_HOST_PORT="17441" # later wins\nVM_MEMORY=6GiB\nUI_HOST_PORT=$(id)\nRIGS_REPO_URL='"'"'git@example.com:a/b.git'"'"'\n' >"$D/vm-config/lab.env"
vd lab 32768
expect "file: exists" '^exists 1$'
expect "file: the last plain UI_HOST_PORT line wins, quotes and a comment allowed" '^port 17441$'
expect "file: its memory" '^memory 6GiB$'
expect "file: an absent VM_CPUS is the default" '^cpus 4$'
expect "file: single quotes" '^url git@example\.com:a/b\.git$'
vd lab 32768 ui-port=17441 memory=6144MiB cpus=4
expect "file: the same values given" '^exists 1$'
vd lab 32768 ui-port=17442
expect "file: another value is refused, naming the file" "^error: VM lab exists with UI_HOST_PORT=17441; edit $D/vm-config/lab\\.env, or run omarig vm remove lab first\$"
vd lab 32768 ui-port=x
expect "file: a given value is still checked first" '^error: --ui-port'
printf 'UI_HOST_PORT=$(id)\n' >"$D/vm-config/lab.env"
vd lab 32768
expect "file: a line UI_HOST_PORT=\$(id) is ignored, the default stands" '^port 17433$'
rm -f "$D/vm-config/lab.env"
# Broken input
printf 'garbage\n\377\376 Running x y\nwork Running notanumber {\nlisten 99999\nlisten abc\n' | r vm_defaults.py "cfg=$D" name=lab \
  default-vm=omarig default-port=17433 checkout=/srv/me host-mib=32768 host-cpus=8 port-first=17433 \
  port-tries=100 spare-mib=2048 floor-mib=4096 cap-mib=8192 cap-cpus=4
expect "broken stdin: still an answer" '^exists 0$'
expect_not "broken stdin: no traceback" 'Traceback' "$WORK/err"
# Non-ASCII digits: str.isdigit() takes them, int() doesn't.
LIMA_IN='a Running ² []\nb Running ١٢ null\n' vd lab 32768
expect "a memory field of non-ASCII digits: ignored, still an answer" '^exists 0$'
expect_not "a memory field of non-ASCII digits: no traceback" 'Traceback' "$WORK/err"
vd lab ²
expect "a fact of non-ASCII digits: wrong arguments (exit 2)" '^2$' "$WORK/rc"
expect_not "a fact of non-ASCII digits: no traceback" 'Traceback' "$WORK/err"
r vm_defaults.py "cfg=$D" name=lab </dev/null
expect "missing facts: exit 2" '^2$' "$WORK/rc"
r vm_defaults.py "cfg=$D" 'name=a b' default-vm=omarig default-port=17433 checkout=/srv/me host-mib=1 host-cpus=1 \
  port-first=1 port-tries=1 spare-mib=1 floor-mib=1 cap-mib=1 cap-cpus=1 </dev/null
expect "a name that isn't plain: exit 2" '^2$' "$WORK/rc"

echo "vm_list.py (omarig vm list, A32, A29)"
E="$WORK/vmlist"
mkdir -p "$E/vm-config" "$E/vms" "$WORK/co-l/bin"
: >"$WORK/co-l/bin/omarig"
printf 'UI_HOST_PORT=17434\n' >"$E/vm-config/work.env"
printf 'UI_HOST_PORT="17436"\n' >"$E/vm-config/lab.env"
printf 'UI_HOST_PORT=$(id)\n' >"$E/vm-config/odd.env"
: >"$E/vm-config/x;id.env"
echo "$WORK/co-l" >"$E/vms/old"; echo /srv/gone >"$E/vms/orphan"; echo /srv/me >"$E/vms/omarig"
printf '/x y\n' >"$E/vms/spaced"
printf 'omarig Running 1 [{"hostPort":17433}]\nwork Stopped 1 [{"ignore":true},{"hostPort":17434}]\nold Running 1 [{"hostPort":17470}]\nforeign Running 1 null\nspaced Running 1 [{"hostPort":99999}]\n\033[2J Running 1 null\n' | r vm_list.py "$E" omarig 17433 /srv/me
expect "list: header" '^NAME +STATE +PORT +SETTINGS$'
expect "list: the default VM" '^omarig +running +17433 +config\.env$'
expect "list: a stopped file VM, its forward's port" '^work +stopped +17434 +~/\.config/omarig/vm-config/work\.env$'
expect "list: a missing file VM, its file's port" '^lab +missing +17436 +~/\.config/omarig/vm-config/lab\.env$'
expect "list: a file port that isn't plain is -" '^odd +missing +- '
expect "list: another checkout" "^old +running +17470 +checkout $WORK/co-l\$"
expect "list: a path that isn't plain" '^spaced +running +- +checkout \(path not shown\)$'
expect_not "list: no foreign VM, no orphan" '^(foreign|orphan) '
expect_not "list: nothing hostile" "$(printf '\033')|x;id|x y|\\\$\\(id\\)"
expect "list: exactly seven lines" '^7$' <(wc -l <"$OUT")
r vm_list.py "$WORK/none" omarig 17433 /srv/me </dev/null
expect "list: nothing at all, the default VM missing" '^omarig +missing +17433 +config\.env$'
expect "list: nothing at all: exit 0" '^0$' "$WORK/rc"
printf '\377\376\nwork\nwork Running 1 {broken\n' | r vm_list.py "$E" omarig 17433 /srv/me
expect "list: broken stdin, still the rows" '^work +running +- '
expect_not "list: broken stdin: no traceback" 'Traceback' "$WORK/err"
r vm_list.py "$E" omarig
expect "list: wrong arguments: exit 2" '^2$' "$WORK/rc"

echo "config_edit.py (omarig config, A34)"
C="$WORK/cfg"; mkdir -p "$C"
printf 'VM_NAME=work\n# VM_CPUS=2\nVM_CPUS=4 # four\nUI_HOST_PORT=17434' >"$C/work.env"
r config_edit.py names
expect "names: the first is VM_NAME, the last OPEN_PANES_PER_TAB" '^VM_NAME$'
expect "names: twenty names (OMARIG-67: DIFF_PORT_FORWARD, DIFF_HOST_PORT)" '^20$' <(wc -l <"$OUT")
expect "names: the diff view's two settings" '^DIFF_PORT_FORWARD$'
expect "names: and its host port" '^DIFF_HOST_PORT$'
r config_edit.py addons
expect "addons: web-ui, its setting and description (OMARIG-66)" '^web-ui UI_PORT_FORWARD OpenRig web UI \(one port, 127\.0\.0\.1, to the host\)$'
expect "addons: diff, its setting and description (OMARIG-67)" '^diff DIFF_PORT_FORWARD diff view of a seat.s changes \(one port, 127\.0\.0\.1, to the host\)$'
expect "addons: two add-ons" '^2$' <(wc -l <"$OUT")
known=$(python3 -I "$PY/config_edit.py" names)
addon_bad=""
while read -r _ s _; do printf '%s\n' "$known" | grep -qx "$s" || addon_bad="$addon_bad $s"; done <"$OUT"
expect "addons: each add-on's setting is a known setting" '^$' <(printf '%s\n' "${addon_bad# }")
r config_edit.py addons extra
expect "addons with an argument: exit 2" '^2$' "$WORK/rc"
r config_edit.py check VM_CPUS 6
expect "check: a value: the next-step word" '^restart$'
r config_edit.py check VM_DISK 80GiB
expect "check: VM_DISK is for a new VM" '^new$'
r config_edit.py check OPEN_PANES_COLUMNS 3
expect "check: the host's setting" '^host$'
expect "check: exit 0" '^0$' "$WORK/rc"
for pair in "VM_CPUS|0" "VM_CPUS|1000" "VM_CPUS|x;id" 'VM_CPUS|$(id)' "VM_MEMORY|8" "VM_MEMORY|8TiB" "UI_HOST_PORT|80" "UI_HOST_PORT|65536" "UI_PORT_FORWARD|yes" "OPEN_IN|vim" "SEAT_COMPACT_PERCENT|101" "SEAT_COMPACT_PERCENT|01" "OMARIG_MENU_KEY|SUPER;id" "RIGS_REPO_URL|-x" "RIGS_REPO_URL|host:path" "RIGS_REPO_REF|a b" "RIGS_LOCAL_PATH|rel" "GIT_USER_NAME|a\"b" 'GIT_USER_NAME|a$b' "GIT_USER_NAME|" "GIT_USER_EMAIL|a@b@c.d" "GIT_USER_EMAIL|nodot@host" "GIT_USER_EMAIL|a b@c.d" "VM_EXTRA_PACKAGES|Git" "PRIVATE_NET_ALLOW|10.0.0.1;id" "OPEN_PANES_PER_TAB|0" "VM_NAME|other" "OPENRIG_VERSION|1.0" "NOPE|1" "vm_cpus|4"; do
  r config_edit.py check "${pair%%|*}" "${pair#*|}"
  expect "check refuses ${pair%%|*} with one line, never the value" '^error: '
  expect_not "check: the refused value is not echoed" 'x;id|\$\(id\)|a"b|a\$b|a@b@c\.d|10\.0\.0\.1;id|SUPER;id|1\.0'
  expect "check exit 1" '^1$' "$WORK/rc"
done
expect_not "check: no traceback for a bad value" 'Traceback'
r config_edit.py check GIT_USER_NAME "Conan O'Brien"
expect "check: an apostrophe in the name: refused (vm.env is sourced as root)" "^error: GIT_USER_NAME must be 1 to 100 characters, without quotes"
r config_edit.py check GIT_USER_NAME "x'; touch pwned; echo '"
expect "check: the injection string in GIT_USER_NAME is refused" '^error: GIT_USER_NAME must be'
printf 'GIT_USER_NAME="Team"\n' >"$C/apos.env"
r config_edit.py write "$C/apos.env" GIT_USER_NAME "O'Brien"
expect "write: an apostrophe in GIT_USER_NAME is refused" '^error: GIT_USER_NAME must be'
expect "write: the refused name leaves the file as it was" '^GIT_USER_NAME="Team"$' "$C/apos.env"
r config_edit.py check GIT_USER_EMAIL me@example.com
expect "check: an email of one @ and a dot is fine" '^setup$'
r config_edit.py check RIGS_REPO_URL git@example.com:team/rigs.git
expect "check: a git URL is fine" '^rigs$'
r config_edit.py check VM_EXTRA_PACKAGES "git jq"
expect "check: apt names, single spaces" '^setup$'
r config_edit.py check VM_CPUS
expect "check: wrong arguments: exit 2" '^2$' "$WORK/rc"

cp "$C/work.env" "$C/keep"
r config_edit.py write "$C/work.env" VM_CPUS 6
expect "write: the last plain line changes, quoted, the comment after it goes" '^changed restart$'
expect "write: the other lines stay byte for byte" '^VM_NAME=work$' "$C/work.env"
expect "write: a comment line stays" '^# VM_CPUS=2$' "$C/work.env"
expect "write: the changed line" '^VM_CPUS="6"$' "$C/work.env"
expect "write: no final newline stays off" '^UI_HOST_PORT=17434$' "$C/work.env"
r config_edit.py write "$C/work.env" VM_CPUS 6
expect "write: the same value is unchanged" '^unchanged restart$'
r config_edit.py write "$C/work.env" VM_DISK 80GiB
expect "write: a missing line is appended, the file had no final newline" '^added new$'
expect "write: appended on its own line" '^VM_DISK="80GiB"$' "$C/work.env"
printf 'VM_CPUS=3   \n' >"$C/trail.env"
r config_edit.py write "$C/trail.env" VM_CPUS 6
expect "write: trailing blanks on a plain line are plain" '^changed restart$'
printf 'VM_CPUS=1\nVM_CPUS=2\n' >"$C/two.env"
r config_edit.py write "$C/two.env" VM_CPUS 9
expect "write: two active lines: the last changes" '^VM_CPUS=1$' "$C/two.env"
expect "write: the last one is the new value" '^VM_CPUS="9"$' "$C/two.env"
printf '  VM_CPUS=3\n' >"$C/ind.env"
r config_edit.py write "$C/ind.env" VM_CPUS 5
expect "write: an indented line refuses with its line number" '^error: line 1 of the settings file is not a plain VM_CPUS=value line'
printf 'GIT_USER_NAME="a VM_CPUS=3"\n' >"$C/quoted.env"
r config_edit.py write "$C/quoted.env" VM_CPUS 5
expect "write: NAME= inside another value's quotes is not another form: added" '^added restart$'
printf 'export VM_CPUS=3\n' >"$C/exp.env"
r config_edit.py write "$C/exp.env" VM_CPUS 5
expect "write: export refuses with its line number" 'line 1 of the settings file is not a plain VM_CPUS=value line'
expect "write: the export file is unchanged" '^export VM_CPUS=3$' "$C/exp.env"
printf 'VM_CPUS=$(id)\n' >"$C/sub.env"
r config_edit.py write "$C/sub.env" VM_CPUS 5
expect "write: a substitution in the value refuses" 'not a plain VM_CPUS=value line'
printf 'VM_CPUS=3\n' >"$C/real.env"; ln -s "$C/real.env" "$C/link.env"
r config_edit.py write "$C/link.env" VM_CPUS 7
expect "write: a symlink stays a link" '^link$' <(if [ -L "$C/link.env" ]; then echo link; fi)
expect "write: the target is rewritten" '^VM_CPUS="7"$' "$C/real.env"
head -c 70000 /dev/zero | tr '\0' a >"$C/big.env"
r config_edit.py write "$C/big.env" VM_CPUS 5
expect "write: a file over 64 KiB is refused, not read" 'larger than 64 KiB'
r config_edit.py write "$C" VM_CPUS 5
expect "write: a directory instead of a file: refused, no traceback" '^error: cannot read '
expect_not "write: no traceback" 'Traceback' "$WORK/err"
r config_edit.py write "$C/none.env" VM_CPUS 5
expect "write: a missing file: refused" '^error: cannot read '
r config_edit.py write "$C/work.env" VM_CPUS '5
X'
expect "write: a newline in the value is refused" '^error: VM_CPUS must be'
expect_not "write: the file has no injected line" '^X$' "$C/work.env"
r config_edit.py write "$C/work.env" OPENRIG_VERSION 1
expect "write: a pin is unknown" '^error: unknown setting'
mkdir -p "$C/ro"; printf 'VM_CPUS=3\n' >"$C/ro/s.env"; chmod 500 "$C/ro"
if [ "$(id -u)" != 0 ]; then
  r config_edit.py write "$C/ro/s.env" VM_CPUS 5
  expect "write: an unwritable folder: cannot write" '^error: cannot write '
fi
chmod 700 "$C/ro"

echo "omarig-host-test: the skill's programs (OMARIG-131, A47)"
HT="$REPO_ROOT/skills/omarig-host-test"
# h <program> <args…>: run one of the skill's programs like r does.
h() { local PY="$HT/scripts"; r "$@"; }
for f in "$HT"/scripts/*.py; do
  n=$(basename "$f")
  cp "$f" "$WORK/$n"
  expect "$n compiles (python3 -I -m py_compile)" '^0$' <(cd "$WORK" && python3 -I -m py_compile "$n"; echo $?)
  [ "$STDLIB_LIST" != 1 ] || expect "$n imports only the standard library" '^ok$' <(python3 -I - "$f" <<'PYCHECK'
import ast, sys
tree = ast.parse(open(sys.argv[1]).read())
mods = {a.name.split(".")[0] for n in ast.walk(tree) if isinstance(n, ast.Import) for a in n.names}
mods |= {n.module.split(".")[0] for n in ast.walk(tree) if isinstance(n, ast.ImportFrom) and n.module}
print("ok" if mods <= set(sys.stdlib_module_names) else "not stdlib")
PYCHECK
)
  expect "$n: its docstring names A47" 'A47' <(python3 -I -c 'import ast, sys; print(ast.get_docstring(ast.parse(open(sys.argv[1]).read())) or "")' "$f")
done

echo "host_facts.py (platform, repository, rights)"
# plat <name> <expected> <uname> <proc version> <wsl>: the platform word for injected values.
plat() { h host_facts.py platform --uname "$3" --proc-version "$4" --wsl "$5"; expect "platform: $1" "^$2\$"; }
plat "Linux" linux Linux "Linux version 6.1" ""
plat "macOS" macos Darwin "" ""
plat "WSL by /proc/version" wsl Linux "Linux version 5.15-Microsoft-standard" ""
plat "WSL by its variable" wsl Linux "" Ubuntu
plat "Git Bash" windows MINGW64_NT-10.0 "" ""
plat "Cygwin" windows CYGWIN_NT-10.0 "" ""
plat "no uname" windows "" "" ""
plat "another system" unknown FreeBSD "" ""
# repo <origin> [args…]: the facts for an origin, against the real install.sh.
repo() { local o=$1; shift; h host_facts.py repo --install-sh "$REPO_ROOT/install.sh" "$@" <<<"$o"; }
PUBLIC=$(sed -n 's/.*OMARIG_REPO:-\(.*\)\.git}$/\1/p' "$REPO_ROOT/install.sh")
repo "$PUBLIC.git"
expect "case a: install.sh's public URL" '"case": "a", "forge": "github"'
repo "git@github.com:${PUBLIC#https://github.com/}"
expect "case a: the same repository over SSH, without .git" '"case": "a".*"url_prefix": "git@github.com:", "url_suffix": ""'
repo https://github.com/me/fork.git --parent my-org/omarig
expect "case b: a fork, its parent is the target" '"case": "b".*"path": "me/fork", "target": "my-org/omarig"'
repo ssh://git@git.example.com:2222/group/sub/omarig.git --forge gitlab
expect "case c: self-managed GitLab over SSH, target is origin" '"case": "c", "forge": "gitlab", "host": "git.example.com".*"target": "group/sub/omarig"'
expect "case c: the push address keeps the port, the web address has none" '"url_prefix": "ssh://git@git.example.com:2222/".*"web": "https://git.example.com"'
repo https://git.example.com:8443/o/r/
expect "case c: an unknown host is other; https keeps its port" '"forge": "other".*"web": "https://git.example.com:8443"'
repo git@work-alias:o/r.git
expect "an SSH host alias is other" '"forge": "other", "host": "work-alias"'
repo ssh://git@ssh.github.com:443/o/r.git
expect "GitHub over SSH's HTTPS port is GitHub" '"forge": "github", "host": "github.com"'
repo "https://me:s3cretvalue@git.example.com/o/r.git"
expect "a password in the origin: works" '"url": "https://git.example.com/o/r.git"'
expect_not "a password in the origin is never printed" 's3cretvalue'
for o in /srv/omarig file:///srv/omarig 'https://github.com/o/$(id)' 'git@-oProxyCommand=x:o/r' https://github.com/o/../r https://github.com/o/r/x "https://exa mple.com/o/r" ""; do
  repo "$o"
  expect "origin refused: ${o:-(empty)}" '^2$' "$WORK/rc"
  expect_empty "origin refused, nothing printed: ${o:-(empty)}"
done
# proj <name> <forge> <expected> <answer>: what a project's answer says.
proj() { h host_facts.py project --forge "$2" <<<"$4"; expect "project: $1" "$3"; }
proj "GitHub, push right" github '"write": "yes", "default_branch": "main", "parent": "a/b"' '{"permissions":{"push":true},"default_branch":"main","parent":{"full_name":"a/b"}}'
proj "GitHub, no push right" github '"write": "no"' '{"permissions":{"push":false}}'
proj "GitHub, no permissions" github '"write": "unknown", "default_branch": null, "parent": null' '{"message":"Not Found"}'
proj "GitHub, push is not a boolean" github '"write": "unknown"' '{"permissions":{"push":"true"}}'
proj "GitLab, Developer through the group" gitlab '"write": "yes"' '{"permissions":{"project_access":null,"group_access":{"access_level":30}}}'
proj "GitLab, Reporter" gitlab '"write": "no"' '{"permissions":{"project_access":{"access_level":20},"group_access":null}}'
proj "GitLab, both null" gitlab '"write": "unknown"' '{"permissions":{"project_access":null,"group_access":null}}'
proj "GitLab, a fork" gitlab '"parent": "g/s/p"' '{"forked_from_project":{"path_with_namespace":"g/s/p"}}'
proj "not JSON" gitlab '"write": "unknown"' '<html>'
proj "a hostile parent is dropped" github '"parent": null' '{"parent":{"full_name":"a/$(id)"}}'

echo "scope.py (which steps run)"
S="$WORK/scope"; mkdir -p "$S"
# words <expected> <words…>: what parse makes of them.
words() { local want=$1; shift; h scope.py parse "$@"; expect "parse: '$*' is $want" "^$want\$"; }
words all all; words all Everything; words previous previous; words previous since-previous
words last:3 last 3; words last:3 last-3; words last:99 "last 99"
for w in "" "last 0" "last 100" "last x" "last -1" last "test it" "all of it" --all; do words ask "$w"; done
printf 'v0.1.0\nv0.3.0\nv0.2.0\nnightly\nv0.4.0-rc1\n' >"$S/tags"
printf 'v0.1.0\nv0.10.0\nv0.9.0\n' >"$S/tags10"
printf 'v0.3.0\n' >"$S/on"; : >"$S/off"; : >"$S/none"
# base <scope> <tags file> <head tags file>: the base of a scope.
base() { h scope.py base --scope "$1" --tags "$S/$2" --head-tags "$S/$3"; }
base previous tags on; expect "at v0.3.0: previous starts at v0.2.0" '^v0\.2\.0$'
base last:2 tags on; expect "at v0.3.0: last 2 starts at v0.1.0" '^v0\.1\.0$'
base last:3 tags on; expect "at v0.3.0: last 3 starts at the first commit" '^root$'
base previous tags off; expect "past v0.3.0: previous starts at v0.3.0" '^v0\.3\.0$'
base last:2 tags off; expect "past v0.3.0: last 2 starts at v0.2.0" '^v0\.2\.0$'
base previous tags10 off; expect "tags count by number: v0.10.0 is newer than v0.9.0" '^v0\.10\.0$'
base previous none off; expect "no release tag: exit 4" '^4$' "$WORK/rc"
expect "no release tag: says what is left" 'choose all or stop' "$WORK/err"
base ask tags on; expect "ask is no scope: exit 2" '^2$' "$WORK/rc"
# A CHANGELOG whose sections have a bullet each, and case files that choose no step.
printf '# Changelog\n\n## Unreleased\n\n- new\n\n## 0.3.0 – 2026-01-03\n\n- three\n\n## 0.1.0\n\n- one\n' >"$S/CHANGELOG.md"
mkdir -p "$S/no-cases"
for v in Unreleased 0.3.0 0.1.0; do printf 'bullet\thost\treason\tcases\n' >"$S/no-cases/$v.tsv"; done
# plan <scope> <changed file…>: the plan at v0.3.0; ids in $S/ids, one per line. LOG and CASES name
# another CHANGELOG and other case files.
plan() {
  local scope=$1; shift
  printf '%s\n' "$@" >"$S/changed"
  h scope.py plan --scope "$scope" --tags "$S/tags" --head-tags "$S/on" --describe v0.3.0 --changed "$S/changed" \
    --changelog "${LOG:-$S/CHANGELOG.md}" --cases "${CASES:-$S/no-cases}"
  cp "$OUT" "$S/plan.json"
  python3 -I -c 'import json, sys; print("\n".join(s["id"] for s in json.load(sys.stdin)["steps"]))' <"$OUT" >"$S/ids" 2>/dev/null
}
# picked <name> <ids…>: passes if the plan chose exactly these steps.
picked() { local n=$1; shift; expect "$n" '^same$' <({ printf '%s\n' "$@" | cmp -s - "$S/ids" && echo same; } || tr '\n' ' ' <"$S/ids"); }
CORE_H10=$(cut -f1 "$HT/references/test-list.tsv" | grep '^H10-')
plan previous README.md docs/dev/testing.md
picked "docs only: the steps that always run" H01 H02 H12
expect "docs only: no VM" '"needs_vm": false'
plan previous lib/cmd/restart.sh
picked "restart.sh: its step and the prerequisites" H01 H02 H03 H04 H06 H07 H08 H10-open H10-restart H10-downup H12
expect "restart.sh: H04 is named as a prerequisite" '"reason": "prerequisite of H0[678]"'
expect "restart.sh: the installer is a basic" '"reason": "basic"'
expect "restart.sh: a VM" '"needs_vm": true'
plan previous lib/cmd/open-grid.sh
picked "open-grid.sh is a part of open" H01 H02 H03 H04 H06 H07 H08 H10-open H10-downup H12
plan previous lib/common.sh
# shellcheck disable=SC2086 # one id per word
picked "lib/common.sh: the core set" H01 H02 H03 H04 H05 H06 H07 H08 $CORE_H10 H12
expect "lib/common.sh is mapped" '"unmapped": \[\]'
cp "$S/ids" "$S/core"
plan previous some/new/file
expect "an unmapped file: the core set" '^same$' <(cmp -s "$S/core" "$S/ids" && echo same)
expect "an unmapped file is named" '"some/new/file"'
plan previous lib/cmd/brand-new.sh
expect "a module no step covers: the core set" '^same$' <(cmp -s "$S/core" "$S/ids" && echo same)
plan previous lib/cmd/uninstall.sh
picked "a module that is not covered: no core set" H01 H02 H12
expect "a module that is not covered is named" '"omarig uninstall"'
plan last:3 README.md
expect "more versions than there are: a note" 'only 3 versions exist'
plan all
expect "all: every step" '^same$' <(tail -n +2 "$HT/references/test-list.tsv" | cut -f1 | cmp -s - "$S/ids" && echo same)
h scope.py plan --scope all --tags "$S/none" --head-tags "$S/none" --describe x --changed "$S/none" --changelog "$S/CHANGELOG.md"
expect "all works without a release tag" '^0$' "$WORK/rc"
h scope.py changelog "$S/CHANGELOG.md" --base v0.1.0 --tags "$S/tags"
expect "changelog: the sections of the range" '^- three$'
expect "changelog: Unreleased is in it" '^- new$'
expect_not "changelog: the base's section is not" '^- one$'
expect "changelog: a missing section is a note" '^Note: the CHANGELOG has no section for 0\.2\.0\.$'

echo "scope.py (the cases of the CHANGELOG, OMARIG-133)"
cat >"$S/log.md" <<'LOG'
# Changelog

- a bullet before the first section

## Unreleased

### Added

- **The `diff` view shows
  the changes.** And more
  - a nested bullet
- **Seats compact later by default.** Text

## 0.3.0 – 2026-01-03

- `omarig shell` passes each word on

## 0.1.0

- OpenRig agent teams in a VM
LOG
# cases <dir>: writes good case files for log.md into a new folder.
cases() {
  rm -rf "${S:?}/$1"; mkdir -p "$S/$1"
  printf 'bullet\thost\treason\tcases\nThe diff view shows the changes.\tyes\tthe port\tC-diff-page\nSeats compact later by\tno\ta setting\t-\n' >"$S/$1/Unreleased.tsv"
  printf 'bullet\thost\treason\tcases\nomarig shell passes each\tyes\tquoting\tC-shell-words\n' >"$S/$1/0.3.0.tsv"
  printf 'bullet\thost\treason\tcases\nOpenRig agent teams in\tyes\tno case: later\t-\n' >"$S/$1/0.1.0.tsv"
}
{ head -1 "$HT/references/test-list.tsv"; grep -E '^(H|C-diff-page|C-shell-words)' "$HT/references/test-list.tsv"; } >"$S/list.tsv"
# good <name>: check-cases accepts the folder c.
good() { h scope.py check-cases "$S/log.md" "$S/c" "$S/list.tsv"; expect "check-cases: $1" '^0$' "$WORK/rc"; }
# bad <name> <expected problem>: check-cases refuses the folder c and names the problem.
bad() {
  h scope.py check-cases "$S/log.md" "$S/c" "$S/list.tsv"
  expect "check-cases: $1: exit 2" '^2$' "$WORK/rc"
  expect "check-cases: $1: named" "$2"
}
# edit <file> <sed script>: good files with one change.
edit() { cases c; sed "$2" "$S/c/$1.tsv" >"$S/edited"; mv "$S/edited" "$S/c/$1.tsv"; }
cases c; good "bullets over several lines, bold and backticks"
cases c; rm "$S/c/0.3.0.tsv"; bad "a section without a file" '^the CHANGELOG section 0\.3\.0 has no file 0\.3\.0\.tsv$'
cases c; cp "$S/c/0.3.0.tsv" "$S/c/0.2.0.tsv"; bad "a file without a section" '^0\.2\.0\.tsv has no section'
edit Unreleased '/^Seats/d'; bad "a bullet without a row" '^Unreleased: no rows for the bullet: Seats compact later by default\. Text$'
edit Unreleased 's/^Seats compact later by/Seats compact much later/'; bad "a reworded bullet" '^Unreleased: no bullets start with: Seats compact much later$'
edit Unreleased '/^Seats/{p;s/by/by default/;}'; bad "two rows for one bullet" '^Unreleased: 2 rows for the bullet: Seats'
edit Unreleased 's/^Seats compact later by/Seats/'; bad "opening words too short" 'fewer than 20 characters: Seats$'
edit Unreleased 's/\tno\t/\tmaybe\t/'; bad "another word than yes or no" 'host is yes or no'
edit Unreleased 's/a setting/ /'; bad "an empty reason" 'no reason: Seats'
edit Unreleased 's/C-diff-page/C-diff-page,H99/'; bad "an unknown step" 'H99 is not in the test list'
edit Unreleased 's/C-diff-page/$(id)/'; bad "a step id with other characters" 'is not in the test list'
edit Unreleased 's/a setting\t-/a setting\tH02/'; bad "not host-relevant, but with steps" 'host is no, but it has cases'
edit 0.1.0 's/no case: later/later/'; bad "host-relevant, no steps, no reason for it" 'must start with no case: OpenRig'
edit 0.3.0 's/C-shell-words/H02/'; good "a case no bullet names is the feature list's business"
edit 0.3.0 '1s/cases/steps/'; bad "other columns" 'needs the columns bullet, host, reason, cases'
h scope.py check-cases "$S/no-such-file" "$S/c" "$S/list.tsv"
expect "check-cases: no CHANGELOG: exit 2" '^2$' "$WORK/rc"
cases c; LOG="$S/log.md" CASES="$S/c"
plan previous README.md
picked "previous: the cases of its sections, their needs and the basics" H01 H02 H03 H04 H06 H07 H08 H10-open C-shell-words C-diff-forward C-diff-page H10-downup H12
expect "previous: a case says which bullet chose it" '"reason": "CHANGELOG 0\.3\.0: omarig shell passes each"'
expect "previous: the features of the sections in range" '"section": "0\.3\.0"'
expect_not "previous: not those of older sections" '"section": "0\.1\.0"'
sed 's/no case: later/the stack\tH05/; s/H05\t-/H05/' "$S/c/0.1.0.tsv" >"$S/edited"; mv "$S/edited" "$S/c/0.1.0.tsv"
plan last:2 README.md
expect_not "last 2: the base's own section is not in range" '^H05$' "$S/ids"
plan last:3 README.md
expect "last 3: the first section's cases too" '^H05$' "$S/ids"
plan all
expect "all: the features of every section" '"section": "0\.1\.0"'
rm "$S/c/0.3.0.tsv"
plan previous README.md
expect "a section without a case file: the core steps" '^H10-status$' "$S/ids"
expect "a section without a case file: a note" 'no case file for the CHANGELOG section 0\.3\.0'
cases c; sed 's/C-diff-page/H99/' "$S/c/Unreleased.tsv" >"$S/edited"; mv "$S/edited" "$S/c/Unreleased.tsv"
plan previous README.md
expect "plan: a case that is not in the list: exit 2" '^2$' "$WORK/rc"
unset LOG CASES
plan previous README.md
expect "the plan and the verdict have the same basics" '^1$' <(grep -hoE '^BASICS = \([^)]*\)' "$HT/scripts/scope.py" "$HT/scripts/run_list.py" | sort -u | wc -l | tr -d ' ')
expect "no case: no basics and no VM" '"needs_vm": false'
expect_not "previous: not the feature list" 'feature_rows'
plan all
expect "all: the feature list" '"feature": "self-update"'

echo "scope.py (the feature list, OMARIG-133)"
F="$S/features"; mkdir -p "$F/cmd"
touch "$F/cmd/open.sh" "$F/cmd/open-grid.sh" "$F/cmd/ui.sh" "$F/cmd/help.sh"
printf 'Usage: omarig <command>\n\nTeams\n  open               List\n  open <nr> [--panes]\n                     more text\n  ui                 The web UI\n  bar-icon\n' >"$F/help"
printf '## Goals\n\n### 1. A heading of another part\n\n## Principles\n\n### 1. No file sharing, without exceptions\n\n### 2. Small attack surface\n\n## More\n\n### 3. Not a principle at all, really\n' >"$F/security.md"
{ head -1 "$HT/references/test-list.tsv"; grep -E '^(H|C-ui|I-no-mounts)' "$HT/references/test-list.tsv"; } >"$F/list.tsv"
# features [sed script]: the good list with one change; check-features reads it.
features() {
  printf 'feature\tkind\thost\treason\tsteps\tbasic\ninstall\tinstall\tyes\tthe shell\tH03\tyes\nopen\tcommand\tyes\therdr-app\tH04,H06,H08,H10-open,H10-downup\tyes\nui\tcommand\tyes\tthe browser\tC-ui\tno\nbar-icon\tcommand\tyes\tno case: Omarchy only\t-\tno\nhelp\tcommand\tyes\tbash\tH10-help\tno\nNo file sharing, without\tisolation\tyes\tthe mounts\tI-no-mounts\tno\nSmall attack surface\tisolation\tno\ta policy\t-\tno\n' | sed "${1:-}" >"$F/features.tsv"
  h scope.py check-features "$F/features.tsv" --help-text "${HELP:-$F/help}" --modules "$F/cmd" --security "${SECURITY:-$F/security.md}" --list "$F/list.tsv"
}
# lacks <name> <sed script> <expected problem>: check-features refuses the changed list and names why.
lacks() {
  features "$2"
  expect "check-features: $1: exit 2" '^2$' "$WORK/rc"
  expect "check-features: $1: named" "$3"
}
features; expect "check-features: complete, open-grid belongs to open" '^0$' "$WORK/rc"
lacks "a command without a row" '/^bar-icon/d' '^the command bar-icon has no row$'
lacks "a module without a row" '/^help/d' '^the module help\.sh has no row$'
lacks "a principle without a row" '/^Small/d' '^no rows for the principle: Small attack surface$'
lacks "two rows for a command" '/^ui/p' 'more than one row: ui$'
lacks "two rows for a principle" '/^Small/p' '^2 rows for the principle: Small'
lacks "an unknown step" 's/H10-open/H10-open,H99/' 'H99 is not in the test list: open$'
lacks "another kind" 's/^ui\tcommand/ui\tthing/' 'kind is install, command or isolation: ui$'
lacks "another word than yes or no" 's/\tno\ta/\tmaybe\ta/' 'host is yes or no: Small'
lacks "an empty reason" 's/the browser/ /' 'no reason: ui$'
lacks "not host-relevant, but with steps" 's/a policy\t-/a policy\tH02/' 'host is no, but it has cases: Small'
lacks "no steps, no reason for it" 's/no case: Omarchy/Omarchy/' 'must start with no case: bar-icon$'
lacks "a C- step no feature names" 's/C-ui/H02/' '^no feature names the step C-ui$'
lacks "an I- step no feature names" 's/I-no-mounts/H06/' '^no feature names the step I-no-mounts$'
lacks "a row for a command that is gone" 's/^ui\t\(.*\)/&\nold\t\1/' 'no command and no module is called: old$'
lacks "opening words too short" 's/^No file sharing, without/No file/' 'fewer than 20 characters: No file$'
lacks "no row for the installer" '/^install/d' 'the installer needs one row, called install$'
lacks "another word than yes or no for basic" 's/-\tno$/-\tmaybe/' 'basic is yes or no: bar-icon$'
lacks "a basic feature without a basic step" '/^ui/s/no$/yes/' "basic, but no step of the verdict's basics: ui\$"
lacks "a basic step only another feature names" '/^open/s/yes$/no/' '^no basic feature names the step H10-downup$'
features '1s/steps/cases/'; expect "check-features: other columns: exit 2" '^2$' "$WORK/rc"
expect "check-features: other columns: named" 'needs the columns feature, kind, host, reason, steps, basic' "$WORK/err"
sed 's/No file sharing, without exceptions/Nothing is ever shared/' "$F/security.md" >"$F/reworded.md"
SECURITY="$F/reworded.md" lacks "a reworded principle" '' '^no rows for the principle: Nothing is ever shared$'
expect "check-features: a reworded principle: its old row" 'no principle starts with: No file sharing, without$'
HELP="$S/none" features; expect "check-features: a help text without commands: exit 2" '^2$' "$WORK/rc"
expect "check-features: a help text without commands: named" 'no command found' "$WORK/err"

echo "C-forge-status (no account and no git host in its log, OMARIG-133)"
mkdir -p "$S/forge/bin"
printf '#!/usr/bin/env bash\n[ "$*" = "--vm test-vm forge-login --status" ] && cat "$RUN/answer"\n' >"$S/forge/bin/omarig"
chmod +x "$S/forge/bin/omarig"
# forge <answer of forge-login --status>: runs the list's command as the runner does; output and errors in $OUT.
forge() {
  printf '%b' "$1" >"$S/forge/answer"
  WORK="$S/forge" RUN="$S/forge" VM=test-vm bash -o pipefail -c "$(grep '^C-forge-status' "$HT/references/test-list.tsv" | cut -f9)" >"$OUT" 2>&1
  echo $? >"$WORK/rc"
}
forge 'gh github.com: someone\nglab git.example: someone\n'
expect "C-forge-status: signed in: passes" '^0$' "$WORK/rc"
expect "C-forge-status: only the tools are left" '^same$' <(printf 'gh\nglab\n' | cmp -s - "$OUT" && echo same)
forge ''; expect "C-forge-status: nobody is signed in: passes" '^0$' "$WORK/rc"
forge 'glab git.example: someone\ngit.example someone\n'
expect "C-forge-status: another line: fails" '^1$' "$WORK/rc"
expect_not "C-forge-status: another line is not printed" 'someone|git\.example'

echo "host_facts.py (the distro)"
# dist <name> <expected> <args…>: the distro line of tools.
dist() { local n=$1 want=$2; shift 2; h host_facts.py tools "$@"; expect "distro: $n" "^distro: $want\$"; }
printf 'NAME="Arch Linux"\nID=arch\nBUILD_ID=rolling\n' >"$S/arch"
printf 'PRETTY_NAME="Debian"\nVERSION_ID="12"\nID=debian\n' >"$S/debian"
printf "ID='x|<b>\$(id)'\nVERSION_ID=1\n" >"$S/hostile"
dist "no version" arch --uname Linux --os-release "$S/arch"
dist "with a version" 'debian 12' --uname Linux --os-release "$S/debian"
dist "only plain characters" 'xbid 1' --uname Linux --os-release "$S/hostile"
dist "no os-release" unknown --uname Linux --os-release "$S/no-such-file"
dist "macOS" '15\.2' --uname Darwin --product-version 15.2

echo "run_list.py (the runner)"
# A list with one step per case; the real one is in references/test-list.tsv.
R="$WORK/run"; mkdir -p "$R"
{
  printf 'id\tlabel\tplatforms\tmode\tneeds\tmodules\tprerequisite\tlimit\tcommand\texpected\n'
  printf 'T1\tgood\tlinux,macos\tauto\t-\t-\t-\t30\techo "$VM"; cat\texit 0\n'
  printf 'T2\tbad\tlinux,macos\tauto\tT1\t-\t-\t30\tseq 1 200; printf "%%0300d\\n" 7; false\texit 0\n'
  printf 'T3\tneeds bad\tlinux,macos\tauto\tT2\t-\t-\t30\ttrue\texit 0\n'
  printf 'T4\tslow\tlinux,macos\tauto\t-\t-\t-\t1\tsleep 30\texit 0\n'
  printf 'T5\tno tool\tlinux,macos\tauto\t-\t-\tno-such-tool\t30\ttrue\texit 0\n'
  printf 'T6\tpipe\tlinux,macos\tauto\t-\t-\t-\t30\tfalse | cat\texit 0\n'
  printf 'T7\tnot chosen\tlinux,macos\tauto\t-\t-\t-\t30\ttrue\texit 0\n'
  printf 'T8\tother system\tplan9\tauto\t-\t-\t-\t30\ttrue\texit 0\n'
  printf 'T9\tperson\tlinux,macos\tuser\tT1\t-\t-\t0\t"$WORK/bin/omarig" --vm "$VM" login\texit 0\n'
  printf 'TX\tafter person\tlinux,macos\tauto\tT9\t-\t-\t30\ttrue\texit 0\n'
} >"$R/list.tsv"
echo '{"scope": "previous", "base": "v0.1.0", "steps": [{"id":"T1"},{"id":"T2"},{"id":"T3"},{"id":"T4"},{"id":"T5"},{"id":"T6"},{"id":"T8"},{"id":"T9"},{"id":"TX"}], "not_covered": ["omarig ui"]}' >"$R/plan.json"
h run_list.py run --run "$R" --plan "$R/plan.json" --list "$R/list.tsv"
expect "no option names another list: exit 2" '^2$' "$WORK/rc"
export OMARIG_HOST_TEST_LIST="$R/list.tsv"
h run_list.py run --run "$R"
expect "no plan: exit 2" '^2$' "$WORK/rc"
echo '{"scope": "all", "steps": []}' >"$R/empty.json"
h run_list.py run --run "$R" --plan "$R/empty.json"
expect "a plan without steps: exit 2" '^2$' "$WORK/rc"
expect "nothing ran without a plan" '^none$' <([ -e "$R/results.json" ] || echo none)
h run_list.py run --run "$R" --plan "$R/plan.json"
expect "a good step is ok, its input is empty" '^T1 ok'
expect "a failed step doesn't stop the run" '^T2 fail'
expect "what needs it is skipped" '^T3 skip \(needs T2\)$'
expect "a step over its limit is ended" '^T4 fail .*\(over its limit of 1s\)$'
expect "a missing tool: skipped, named" '^T5 skip \(no-such-tool is missing\)$'
expect "a failure inside a pipe counts" '^T6 fail'
expect "a step outside the plan is out" '^T7 out'
expect "a step for another system is out" '^T8 out \(not for this host\)$'
expect "a user step pauses the run: exit 3" '^3$' "$WORK/rc"
expect "a user step prints the whole command" "^! $R/work/omarig/bin/omarig --vm omarig-host-test login; echo \"exit=\\\$\\?\"\$"
h run_list.py record --run "$R" --id T2 --status 0
expect "record is only for user steps" '^2$' "$WORK/rc"
h run_list.py record --run "$R" --id T9 --status 0
h run_list.py run --run "$R" --plan "$R/plan.json"
expect "the run goes on after the person's step" '^TX ok'
expect_not "a finished step doesn't run again" '^T1 '
expect "all done with a failure: exit 1" '^1$' "$WORK/rc"
h run_list.py run --run "$R" --plan "$R/plan.json" --only T7
expect "--only runs a step again, also outside the plan" '^T7 ok'
expect "--only: exit 0 when it passes" '^0$' "$WORK/rc"
echo '{"home": ["/home/annasmith"], "email": [], "host": ["annas-box"], "user": ["annasmith"]}' >"$R/values.json"
printf 'at /home/annasmith/x on annas-box\n' >>"$R/logs/T6.log"
h run_list.py report --run "$R" --plan "$R/plan.json" --values "$R/values.json"
expect "report: the scope and its base" '^- scope: previous, since v0\.1\.0$'
expect "report: long output is cut in the middle" '^… 121 lines left out …$'
expect "report: long lines are cut" '^0{200}…$'
expect "report: an excerpt is redacted" '^at ~/x on <host>$'
expect_not "report: nothing of the computer is left" 'annasmith|annas-box'
expect "report: the steps out of scope" '^Out of scope: T7\. A report for a narrower scope does not show that the rest works\.$'
expect "report: what the scope's changes leave open" 'omarig ui\.$'
expect "report: the last line" '^Original restored: yes$' <(tail -1 "$OUT")
h run_list.py report --run "$R" --plan "$R/plan.json" --values "$R/no-such-file"
expect "report without the values: exit 2" '^2$' "$WORK/rc"
expect_empty "report without the values: nothing printed"

echo "run_list.py (questions and the verdict, OMARIG-133)"
Q="$WORK/questions"; mkdir -p "$Q"
{
  printf 'id\tlabel\tplatforms\tmode\tneeds\tmodules\tprerequisite\tlimit\tcommand\texpected\n'
  printf 'L1\ta look\tlinux,macos\tlook\t-\t-\t-\t30\tprintf "\\033[1mopen this\\033[0m\\n"\tIs it there\n'
  printf 'L2\ta broken look\tlinux,macos\tlook\t-\t-\t-\t30\tfalse\tIs it there\n'
  printf 'U1\tperson\tlinux,macos\tuser\t-\t-\t-\t0\ttrue\texit 0\n'
  printf 'A1\tafter person\tlinux,macos\tauto\tU1\t-\t-\t30\ttrue\texit 0\n'
  printf 'B1\tbrowser\tlinux,macos\tauto\t-\t-\tbrowser\t30\ttrue\texit 0\n'
  printf 'B2\teditor\tlinux,macos\tauto\t-\t-\teditor\t30\ttrue\texit 0\n'
} >"$Q/list.tsv"
export OMARIG_HOST_TEST_LIST="$Q/list.tsv"
echo '{"scope": "all", "steps": [{"id":"L1"},{"id":"L2"},{"id":"U1"},{"id":"A1"},{"id":"B1"},{"id":"B2"}]}' >"$Q/plan.json"
# q <args…>: one call of the runner; run with the plan when it is run.
q() { local w=$1; shift; if [ "$w" = run ]; then h run_list.py run --run "$Q" --plan "$Q/plan.json" "$@"; else h run_list.py "$w" --run "$Q" "$@"; fi; }
q record --id L1 --answer yes
expect "no answer before the question: exit 2" '^2$' "$WORK/rc"
q run
expect "a look step pauses: exit 3" '^3$' "$WORK/rc"
expect "a look step prints its output without escapes" '^open this$'
expect "a look step prints its question" '^Ask: Is it there\?$'
q run
expect "without an answer it asks again" '^Ask: Is it there\?$'
expect_not "without an answer the command doesn't run again" '^L1 a look'
q record --id L1 --answer maybe
expect "another word than yes, no, cannot: exit 2" '^2$' "$WORK/rc"
q record --id L1 --answer yes --status 0
expect "an answer and a status: exit 2" '^2$' "$WORK/rc"
q record --id U1 --answer yes
expect "an answer to a step that asks nothing: exit 2" '^2$' "$WORK/rc"
q record --id L1 --status skip
expect "a look step can't be declined with a status: exit 2" '^2$' "$WORK/rc"
q record --id L1 --answer cannot; expect "cannot: skip" '^L1 skip \(the person could not check\)$'
q run --only L1; q record --id L1 --answer no; expect "no: fail" '^L1 fail \(the person said no\)$'
q run --only L1; q record --id L1 --answer yes; expect "yes: ok" '^L1 ok \(the person said yes\)$'
q run
expect "a look step whose command fails asks nothing" '^L2 fail'
expect "then the person's step" '^paused: U1 '
q record --id U1 --status skip; expect "a declined step: skip" '^U1 skip \(the person declined\)$'
q run
expect "what needs a declined step is skipped" '^A1 skip \(needs U1\)$'
if ! PATH="$WORK/bin:/usr/bin:/bin" command -v xdg-open open >/dev/null; then
  expect "no browser: skipped" '^B1 skip \(a browser is missing\)$'
fi
if ! PATH="$WORK/bin:/usr/bin:/bin" command -v code zed >/dev/null; then
  expect "no editor: skipped" '^B2 skip \(an editor is missing'
fi

{
  printf 'id\tlabel\tplatforms\tmode\tneeds\tmodules\tprerequisite\tlimit\tcommand\texpected\n'
  for i in H01 H03 H04 H06 H07 H08 H10-open H10-downup C-a C-b; do printf '%s\tx\tlinux,macos\tauto\t-\t-\t-\t30\ttrue\texit 0\n' "$i"; done
} >"$Q/list.tsv"
printf 'os: Linux arch (like x)\ndistro: arch\narch: x86_64\n' >"$Q/logs/H01.log"
# judge <results> [scope] [ids]: the report for results such as "C-a=fail H08=skip"; the rest is ok.
# An id without a status has no result.
judge() {
  python3 -I - "$Q" "$1" "${2:-all}" "${3:-H01 H03 H04 H06 H07 H08 H10-open H10-downup C-a C-b}" <<'PYJUDGE'
import json, sys
folder, given, scope, chosen = sys.argv[1], dict(w.partition("=")[::2] for w in sys.argv[2].split()), sys.argv[3], sys.argv[4].split()
results = {i: {"status": given.get(i, "ok"), "exit": 0, "seconds": 1, "reason": "why " + i} for i in chosen if given.get(i, "ok")}
bullets = [{"bullet": "omarig put <file> a|b", "host": "yes", "reason": "tar", "cases": ["C-a", "C-b"]},
           {"bullet": "Nothing tests this", "host": "yes", "reason": "no case: at /home/annasmith/x", "cases": []},
           {"bullet": "A document", "host": "no", "reason": "a text", "cases": []}]
plan = {"scope": scope, "base": None if scope == "all" else "v0.3.0", "steps": [{"id": i} for i in chosen],
        "features": [{"section": "Unreleased", "bullets": bullets}]}
json.dump(results, open(folder + "/results.json", "w"))
json.dump(plan, open(folder + "/plan.json", "w"))
PYJUDGE
  h run_list.py report --run "$Q" --plan "$Q/plan.json" --values "$R/values.json"
}
judge ""
expect "verdict: all ok: works" '^Verdict: omarig works on Linux arch x86_64\.$' <(sed -n 3p "$OUT")
expect "report: a feature with its cases, escaped for the table" '^\| omarig put &lt;file> a\\\|b … \| C-a, C-b \| ok \|$'
expect "report: a feature without a case" '^\| Nothing tests this … \| - \| no case yet \|$'
expect "report: No case yet, redacted" '^- Nothing tests this …: at ~/x$'
expect_not "report: a bullet that is not host-relevant is left out" 'A document'
expect_not "report: nothing under Could not check" '^## Could not check'
for i in H03 H04 H06 H08 H10-open H10-downup; do
  judge "$i=fail"; expect "verdict: $i failed: does not work" '^Verdict: omarig does not work on Linux arch x86_64\.$'
done
expect "report: the failed steps under the verdict" '^Failed: H10-downup\.$'
for s in fail skip asked ""; do
  judge "C-a=$s"; expect "verdict: a case is ${s:-not run}: with limits" '^Verdict: omarig works with limits on Linux arch x86_64\.$'
done
judge "H10-open=skip"; expect "verdict: no herdr-app: with limits" '^Verdict: omarig works with limits on '
judge "C-a="
expect "report: a case that did not run" '^- C-a: not run$'
judge "C-a=skip"; expect "report: a skipped case and its reason" '^- C-a: why C-a$'
expect "report: its feature could not be checked" 'C-a, C-b \| could not check \|$'
judge "C-a=fail"; expect "report: a feature with a failed case" 'C-a, C-b \| fail \|$'
judge "C-a=out"; expect "verdict: a case not for this host changes nothing" '^Verdict: omarig works on '
expect "report: its feature stands on the other case" 'C-a, C-b \| ok \|$'
judge "C-a=out C-b=out"; expect "report: a feature that is not for this host" 'C-a, C-b \| not for this host \|$'
judge "H07=skip H08=skip H10-open=skip H10-downup=skip C-a=skip C-b=skip"; expect "verdict: the sign-in was declined: with limits" '^Verdict: omarig works with limits on '
judge "H04=skip H06=skip H08=skip"; expect "verdict: no test VM: none" '^Verdict: none for this computer: the test VM was not created\. Run `all`'
judge "H06="; expect "verdict: no doctor: none" '^Verdict: none for this computer: omarig doctor did not run\.'
judge "" previous "H01 C-a"; expect "verdict: a scope without a VM: none" '^Verdict: none for this computer: no step of this scope needs a VM\.'
judge "" previous; expect "verdict: a narrow scope names itself" '^Verdict: the changes since v0\.3\.0 work on Linux arch x86_64\. omarig as a whole is judged by an `all` run\.$'
judge "C-b=skip" previous; expect "verdict: a narrow scope with limits" '^Verdict: the changes since v0\.3\.0 work with limits on '
judge "H06=fail" previous; expect "verdict: a narrow scope, doctor failed" '^Verdict: the changes since v0\.3\.0 do not work on '
rm "$Q/logs/H01.log"
expect_not "report: no feature list in the plan, no word of it" 'Judged on the feature list'
# listed <results>: as judge for everything, with a feature list in the plan.
listed() {
  judge "$1"
  python3 -I - "$Q/plan.json" <<'PYLISTED'
import json, sys
plan = json.load(open(sys.argv[1]))
plan["feature_rows"] = [
    {"feature": "put", "kind": "command", "host": "yes", "reason": "tar", "steps": ["C-a"], "basic": "no"},
    {"feature": "rigs", "kind": "command", "host": "yes", "reason": "ssh", "steps": ["C-b", "H08"], "basic": "yes"},
    {"feature": "git-token", "kind": "command", "host": "yes", "reason": "no case: an account", "steps": [], "basic": "no"},
    {"feature": "Agents run without root", "kind": "isolation", "host": "yes", "reason": "the image", "steps": ["H06"], "basic": "no"},
    {"feature": "No secrets in the repo", "kind": "isolation", "host": "no", "reason": "the repo", "steps": [], "basic": "no"}]
json.dump(plan, open(sys.argv[1], "w"))
PYLISTED
  h run_list.py report --run "$Q" --plan "$Q/plan.json" --values "$R/values.json"
}
listed ""
expect "feature list: no case yet changes no verdict" '^Verdict: omarig works on '
expect "feature list: what the verdict stands on" '^Judged on the feature list: 3 features checked, 0 could not be checked, 1 have no case yet\.$'
expect "feature list: a command by its name" '^\| `omarig rigs` \| C-b, H08 \| ok \|$'
expect "feature list: the basics first" '^\| `omarig rigs`' <(grep -A2 '^| Feature | Steps' "$OUT" | tail -1)
expect "feature list: an isolation promise" '^\| Agents run without root \| H06 \| ok \|$'
expect "feature list: a feature without a case" '^- `omarig git-token`: an account$'
expect "feature list: the rest is counted" '^1 more features are the same on every computer'
expect_not "feature list: not the changelog's bullets" 'Nothing tests this'
listed "C-a=fail C-b=skip"
expect "feature list: a failure counts as checked, a skip does not" '^Judged on the feature list: 2 features checked, 1 could not be checked, 1 have no case yet\.$'
listed "H04=skip H06=skip H08=skip"
expect_not "feature list: no verdict, no word of it" 'Judged on the feature list'
judge ""; expect "verdict: without H01's facts" '^Verdict: omarig works on this computer\.$'
unset OMARIG_HOST_TEST_LIST

echo "redact.py (nothing of the computer in a report)"
V="$WORK/values.json"
echo '{"home": ["/home/annasmith"], "email": ["anna@corp.example.com"], "host": ["annas-box.lan", "annas-box"], "user": ["annasmith", "bob", "Anna Smith"]}' >"$V"
# red <name> <text> <redacted text>: exact output, and redacting it again changes nothing.
red() {
  printf '%s' "$2" >"$WORK/red-in"
  h redact.py redact --values "$V" <"$WORK/red-in"
  printf '%s' "$3" >"$WORK/red-want"
  expect "redact: $1" '^same$' <({ cmp -s "$OUT" "$WORK/red-want" && echo same; } || cat "$OUT")
  cp "$OUT" "$WORK/red-out"
  h redact.py check --values "$V" <"$WORK/red-out"
  expect "redact twice is the same: $1" '^0$' "$WORK/rc"
}
# shellcheck disable=SC2088 # the expected text holds a plain ~, not a path to expand
red "the home folder" "/home/annasmith/.ssh and /home/annasmith" "~/.ssh and ~"
red "another home folder" "/home/carol/x /Users/dave/y" "/home/<user>/x /Users/<user>/y"
red "a home folder that starts the same" "/home/annasmith2/x" "/home/<user>/x"
red "user and host, any case" "AnnaSmith@annas-box:~\$ ANNAS-BOX.LAN" "<user>@<host>:~\$ <host>"
red "the git name" "by Anna Smith today" "by <user> today"
red "a short name only as a word" "bob, bobbin" "<user>, bobbin"
red "GitHub tokens" "ghp_abc123 gho_a1 ghs_b2 github_pat_11AA_bb" "<token> <token> <token> <token>"
red "GitLab and Claude tokens" "glpat-aB_c-1 sk-ant-oat01-x_y" "<token> <token>"
red "the OAuth variable" "CLAUDE_CODE_OAUTH_TOKEN=abc def" "CLAUDE_CODE_OAUTH_TOKEN=<token>"
red "a secret by its name" "GH_TOKEN=abcdef12 password=hunter2 X_API_KEY_2='a b' --token=q" "GH_TOKEN=<token> password=<token> X_API_KEY_2=<token> --token=<token>"
red "a secret in JSON" '{"password": "hunter2", "n": 1}' '{"password": <token>, "n": 1}'
red "cloud and chat keys" "id AKIAIOSFODNN7EXAMPLE, xoxb-1234-abcd" "id <token>, <token>"
# shellcheck disable=SC2016 # the text holds the shell's own $, nothing to expand
red "names without a value and shell references stay" 'secret list; token: none; TOKEN= GH_TOKEN=$TOKEN TOKEN="$(cat)" password=${x}' 'secret list; token: none; TOKEN= GH_TOKEN=$TOKEN TOKEN="$(cat)" password=${x}'
red "an authorization header" "Authorization: Basic Zm9v" "Authorization: <token>"
red "a bearer token" "sent Bearer eyJh.x.y ok" "sent Bearer <token> ok"
red "a password in a URL" "https://me:pw@git.example.com/o/r" "https://<token>@git.example.com/o/r"
red "a private key" "$(printf -- '-----BEGIN OPENSSH %s KEY-----\nabc\n-----END OPENSSH %s KEY-----\nend' PRIVATE PRIVATE)" "$(printf '<token>\nend')"
red "a private key that was cut off" "$(printf -- '-----BEGIN %s KEY-----\nabc\ndef' PRIVATE)" "<token>"
red "e-mail addresses" "anna@corp.example.com x.y+z@example.org" "<email> <email>"
red "git@ in an SSH address stays" "git@github.com:o/r" "git@github.com:o/r"
red "addresses" "10.1.2.3 fe80::1%eth0 2003:db:1::5 [10.1.2.3]:22" "<ip> <ip> <ip> [<ip>]:22"
red "documentation addresses stay" "192.0.2.7 198.51.100.9 203.0.113.1 2001:db8::1" "192.0.2.7 198.51.100.9 203.0.113.1 2001:db8::1"
red "Lima's and loopback addresses stay" "192.168.5.2 fec0::2 127.0.0.1:17433 ::1 0.0.0.0" "192.168.5.2 fec0::2 127.0.0.1:17433 ::1 0.0.0.0"
red "a MAC address" "ether 52:54:00:ab:cd:ef up" "ether <mac> up"
red "times, versions and functions stay" "12:30:45 v0.3.0 doctor::main bash 5.2.21" "12:30:45 v0.3.0 doctor::main bash 5.2.21"
red "an account named like a placeholder" "<user> <host>" "<user> <host>"
echo '{"home": ["/home/user"], "email": [], "host": ["host"], "user": ["user"]}' >"$WORK/v2.json"
h redact.py redact --values "$WORK/v2.json" <<<"user at host in /home/user <user>"
expect "values that are a placeholder's own word" '^<user> at <host> in ~ <user>$'
h redact.py check --values "$V" <<<"$(printf 'fine\nby annasmith')"
expect "check: a known value is left: exit 1" '^1$' "$WORK/rc"
expect "check: names the line" 'not clean, line 2$' "$WORK/err"
expect_not "check: doesn't print the value" 'annasmith' "$WORK/err"
echo '{}' >"$WORK/v3.json"
h redact.py redact --values "$WORK/v3.json" <<<"annasmith"
expect "a values file without values: exit 2" '^2$' "$WORK/rc"
expect_empty "a values file without values: nothing printed"
h redact.py collect --value user=forge-login
expect "collect: this account and the given value" "\"$(id -un)\".*\"forge-login\"|\"forge-login\".*\"$(id -un)\""
cp "$OUT" "$WORK/v4.json"
h redact.py redact --values "$WORK/v4.json" <<<"forge-login"
expect "collect's output is what redact reads" '^<user>$'

echo "pr_plan.py (push and pull request as argument lists)"
# pr <python that changes the facts f>: the plan for GitHub facts with that change.
pr() {
  python3 -I -c 'import json, sys
f = dict(case="a", forge="github", target="my-org/omarig", path="my-org/omarig",
         url_prefix="git@github.com:", url_suffix=".git", web="https://github.com", write="yes",
         default_branch="main", branch="fix/tab-name", title="fix(open): a title",
         body_file="/run/pr-tab-name.md", clone="/run/work/omarig", signed_in=True, login="me")
exec(sys.argv[1])
print(json.dumps(f))' "$1" >"$WORK/facts.json"
  h pr_plan.py <"$WORK/facts.json"
  # One line per step: its arguments, each in [].
  python3 -I -c 'import json, sys
for s in json.load(sys.stdin)["steps"]: print("".join("[%s]" % a for a in s["argv"]))' <"$OUT" >"$WORK/argv" 2>/dev/null
}
# steps <name> <line…>: passes if the plan's steps are exactly these.
steps() { local n=$1; shift; expect "$n" '^same$' <({ printf '%s\n' "$@" | cmp -s - "$WORK/argv" && echo same; } || cat "$WORK/argv"); }
REF='[refs/heads/fix/tab-name:refs/heads/fix/tab-name]'
pr ''
steps "GitHub, write right: push and draft" "[git][push][git@github.com:my-org/omarig.git]$REF" \
  "[env][GH_HOST=github.com][gh][pr][create][--repo=my-org/omarig][--base=main][--head=fix/tab-name][--title=fix(open): a title][--body-file=/run/pr-tab-name.md][--draft]"
for w in no unknown; do
  pr "f['write'] = '$w'"
  steps "GitHub, write $w, no fork: fork first" "[env][GH_HOST=github.com][gh][repo][fork][my-org/omarig][--clone=false][--remote=false]"
  expect "GitHub, write $w, no fork: plan again" '"again": true'
done
pr "del f['write']"
expect "GitHub, no answer about writing: a fork" '"mode": "fork"'
pr "f['write'] = 'no'; f['fork'] = 'me/omarig'"
expect "GitHub, own fork: pushed there" '^\[git\]\[push\]\[git@github\.com:me/omarig\.git\]' "$WORK/argv"
expect "GitHub, own fork: the pull request comes from it" '\[--repo=my-org/omarig\].*\[--head=me:fix/tab-name\]' "$WORK/argv"
pr "f['write'] = 'no'; f['case'] = 'b'; f['path'] = 'me/omarig'"
expect "case b: the origin is the fork" '\[--head=me:fix/tab-name\]' "$WORK/argv"
pr "f['write'] = 'no'; f['fork'] = 'other-org/omarig'"
expect "GitHub, an organization's fork: branch and link" '"mode": "branch-link"'
pr "f['signed_in'] = False"
expect "not signed in: branch and link" '"mode": "branch-link"'
expect "not signed in: names the command" 'gh auth login'
GL="f.update(forge='gitlab', target='g/s/omarig', path='g/s/omarig', url_prefix='ssh://git@git.example.com:2222/', web='https://git.example.com')"
pr "$GL"
steps "self-managed GitLab: push and draft" "[git][push][ssh://git@git.example.com:2222/g/s/omarig.git]$REF" \
  "[env][GITLAB_HOST=git.example.com][glab][mr][create][--repo=https://git.example.com/g/s/omarig][--source-branch=fix/tab-name][--target-branch=main][--title=fix(open): a title][--description-file=/run/pr-tab-name.md][--draft][--yes]"
pr "$GL; f['write'] = 'no'; f['fork'] = 'me/omarig'"
expect "GitLab, a fork: --head is its address" '\[--head=https://git\.example\.com/me/omarig\]$' "$WORK/argv"
pr "f.update(forge='other', url_prefix='git@git.example.com:', web='https://git.example.com', write='unknown', signed_in=False)"
steps "another git host: only the push" "[git][push][git@git.example.com:my-org/omarig.git]$REF"
expect "another git host: its address, no guessed link" '"link": "https://git\.example\.com/my-org/omarig"'
pr "f['title'] = '\$(id) \`id\`; x --repo=evil'"
expect "a hostile title stays one argument" '\[--title=\$\(id\) `id`; x --repo=evil\]' "$WORK/argv"
for bad in "f['branch'] = '-x'" "f['branch'] = 'a;id'" "f['branch'] = 'a..b'" "f['branch'] = 'a' * 101" "f['branch'] = 'a.lock'" \
  "f['branch'] = 'main'" "f['title'] = 'a\\nb'" "f['title'] = ''" "f['target'] = '-o/x'" "f['target'] = 'a b'" "f['url_prefix'] = 'ext::sh -c id '" \
  "f['url_prefix'] = '--upload-pack=x:'" "f['body_file'] = 'x'" "f['body_file'] = '/run/values.json'" "f['body_file'] = '/other/pr-x.md'" "f['body_file'] = '/run/work/../pr-x.md'" "f['body_file'] = '/run/pr-x.md/id'" "f['web'] = 'javascript:x'" "f['forge'] = 'x'" "f['login'] = '\$(id)'"; do
  pr "$bad"
  expect "facts refused: $bad" '^2$' "$WORK/rc"
  expect_empty "facts refused, no plan: $bad"
done
h pr_plan.py <<<"not json"
expect "facts that are not JSON: exit 2" '^2$' "$WORK/rc"
# step runs what the plan says, here with a git and a gh that print their arguments; gh fails.
mkdir -p "$WORK/stub" "$WORK/pr/work/omarig"
echo text >"$WORK/pr/pr-x.md"
PLACES="f['clone'] = '$WORK/pr/work/omarig'; f['body_file'] = '$WORK/pr/pr-x.md'"
printf '#!/bin/sh\nprintf "git"; printf "[%%s]" "$@"; echo\n' >"$WORK/stub/git"
printf '#!/bin/sh\nprintf "gh on $GH_HOST"; printf "[%%s]" "$@"; echo; exit 7\n' >"$WORK/stub/gh"
chmod +x "$WORK/stub/git" "$WORK/stub/gh"
# pstep <number>: that step of $WORK/plan.json, with the facts of the last pr.
pstep() {
  PATH="$WORK/stub:/usr/bin:/bin" python3 -I "$HT/scripts/pr_plan.py" step --facts "$WORK/facts.json" --plan "$WORK/plan.json" --number "$1" >"$OUT" 2>"$WORK/err"
  echo $? >"$WORK/rc"
}
pr "$PLACES; f['title'] = '\$(id) \`id\`; x'"
cp "$OUT" "$WORK/good.json"; cp "$WORK/good.json" "$WORK/plan.json"
pstep 1
expect "step 1 pushes the branch" '^git\[push\]\[git@github\.com:my-org/omarig\.git\]\[refs/heads/fix/tab-name:refs/heads/fix/tab-name\]$'
pstep 2
expect "a step's hostile title stays one argument" '^gh on github\.com\[pr\]\[create\].*\[--title=\$\(id\) `id`; x\]'
expect "a step returns its command's exit status" '^7$' "$WORK/rc"
for n in 0 -1 3; do
  pstep "$n"
  expect "step $n is refused: exit 2" '^2$' "$WORK/rc"
  expect_empty "step $n is refused: nothing ran"
done
# A plan file that is not what the facts give, whatever its commands are.
for bad in '["env", "sh", "-c", "echo ran"]' '["env", "GH_HOST=github.com", "sh", "-c", "echo ran"]' '["git", "push", "git@github.com:other/x.git", "HEAD"]' '["echo", "ran"]' '"x"'; do
  python3 -I -c 'import json, sys
p = json.load(open(sys.argv[1])); p["steps"][0]["argv"] = json.loads(sys.argv[2]); print(json.dumps(p))' "$WORK/good.json" "$bad" >"$WORK/plan.json"
  pstep 1
  expect "step: a changed plan is refused: $bad" '^2$' "$WORK/rc"
  expect_empty "step: a changed plan runs nothing: $bad"
done
cp "$WORK/good.json" "$WORK/plan.json"
pr "$PLACES; f['title'] = 'another title'"
pstep 1
expect "step: facts changed after the plan was shown are refused" '^2$' "$WORK/rc"
echo '[]' >"$WORK/plan.json"
pstep 1
expect "step: a file that is no plan is refused" '^2$' "$WORK/rc"
# The text is a link to another file, then it is gone; the plan itself is still the same.
pr "$PLACES"
cp "$OUT" "$WORK/plan.json"
mv "$WORK/pr/pr-x.md" "$WORK/pr/other"
ln -s other "$WORK/pr/pr-x.md"
pstep 2
expect "step: a text that is a link is refused" '^2$' "$WORK/rc"
expect_empty "step: a text that is a link: nothing ran"
rm "$WORK/pr/pr-x.md"
pstep 2
expect "step: a text that is not there is refused" '^2$' "$WORK/rc"

echo "tests/osv-diff2html.py (the weekly OSV check, A38) against a local OSV"
# The stub answers per package name from $STUB_DIR/<name> (a missing file: no vulns) and keeps
# each query in $STUB_DIR/queries.
cat >"$WORK/osv-stub.py" <<'STUB'
import http.server, json, os, sys
d = sys.argv[1]
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        q = self.rfile.read(int(self.headers["Content-Length"]))
        with open(os.path.join(d, "queries"), "ab") as fh:
            fh.write(q + b"\n")
        name = json.loads(q)["package"]["name"]
        f = os.path.join(d, name)
        body = open(f, "rb").read() if os.path.exists(f) else b"{}"
        self.send_response(200); self.end_headers(); self.wfile.write(body)
    def log_message(self, *a):
        pass
s = http.server.HTTPServer(("127.0.0.1", 0), H)
open(os.path.join(d, "port"), "w").write(str(s.server_address[1]))
s.serve_forever()
STUB
STUB_DIR="$WORK/osv"; mkdir -p "$STUB_DIR"
python3 -I "$WORK/osv-stub.py" "$STUB_DIR" & STUB_PID=$!
trap 'kill "$STUB_PID" 2>/dev/null; rm -rf "$WORK"' EXIT
for _ in $(seq 50); do [ -s "$STUB_DIR/port" ] && break; sleep 0.1; done
OSV_URL="http://127.0.0.1:$(cat "$STUB_DIR/port")/v1/query"
OSV_PIN=$(sed -n 's/^DIFF2HTML_VERSION=//p' "$REPO_ROOT/versions.env")
# osv <script> : run the OSV check (the repo's or a copy) against the stub.
osv() {
  OSV_URL=$OSV_URL python3 -I "$1" >"$OUT" 2>"$WORK/err"; echo $? >"$WORK/rc"
  [ "$VERBOSE" = 1 ] && cat "$OUT" "$WORK/err"
  return 0
}
osv "$REPO_ROOT/tests/osv-diff2html.py"
expect "none known: exit 0" '^0$' "$WORK/rc"
expect "none known: says so for the pinned version" "^diff2html $OSV_PIN: no known vulnerabilities \(OSV\)$"
expect "the query: diff2html, npm, the version from versions.env" "^\{\"package\": \{\"name\": \"diff2html\", \"ecosystem\": \"npm\"\}, \"version\": \"$OSV_PIN\"\}$" "$STUB_DIR/queries"
printf '%s' '{"vulns": [{"id": "GHSA-0000-test", "summary": "$(id) in the summary"}, "junk"]}' >"$STUB_DIR/diff2html"
osv "$REPO_ROOT/tests/osv-diff2html.py"
expect "a known vulnerability: exit 1" '^1$' "$WORK/rc"
expect "a known vulnerability: one line with its id and summary, as text" "^diff2html $OSV_PIN: GHSA-0000-test \\\$\(id\) in the summary$"
expect "a broken advisory entry: still a line" "^diff2html $OSV_PIN: \? $"
# A newline in an advisory would start a line of its own in the CI log, where ::error:: is a
# workflow command; an escape sequence would colour it.
printf '%s' '{"vulns": [{"id": "GHSA-0000\n::warning::x", "summary": "ok\n::error::injected line\r\n\u001b[31mred"}]}' >"$STUB_DIR/diff2html"
osv "$REPO_ROOT/tests/osv-diff2html.py"
expect "a newline in an advisory: still exit 1" '^1$' "$WORK/rc"
expect "a newline in an advisory: one line, the text kept" "^diff2html $OSV_PIN: GHSA-0000 ::warning::x ok ::error::injected line \\[31mred$"
expect "a newline in an advisory: one line in all" '^1$' <(wc -l <"$OUT" | tr -d ' ')
expect_not "a newline in an advisory: no line starts a workflow command" '^::'
expect_not "a newline in an advisory: no escape character" $'\x1b'
printf '[]' >"$STUB_DIR/diff2html"
osv "$REPO_ROOT/tests/osv-diff2html.py"
expect "an answer of another shape: exit 2" '^2$' "$WORK/rc"
expect "an answer of another shape: says so" 'OSV gave an answer of another shape'
printf 'not json' >"$STUB_DIR/diff2html"
osv "$REPO_ROOT/tests/osv-diff2html.py"
expect "not JSON: exit 2" '^2$' "$WORK/rc"
rm "$STUB_DIR/diff2html"
# A copy with its own versions.env: no pin, then a second package in the list.
mkdir -p "$WORK/osvrepo/tests"
cp "$REPO_ROOT/tests/osv-diff2html.py" "$WORK/osvrepo/tests/"
printf 'OTHER=1\n' >"$WORK/osvrepo/versions.env"
osv "$WORK/osvrepo/tests/osv-diff2html.py"
expect "no DIFF2HTML_VERSION in versions.env: exit 2" '^2$' "$WORK/rc"
expect "no DIFF2HTML_VERSION in versions.env: says which" '^versions\.env has no DIFF2HTML_VERSION=X\.Y\.Z$'
printf 'DIFF2HTML_VERSION=1.2.3\nOTHER_PKG_VERSION=4.5.6\n' >"$WORK/osvrepo/versions.env"
sed -i.bak 's/^    ("diff2html", "npm", "DIFF2HTML_VERSION"),.*$/&\n    ("other-pkg", "PyPI", "OTHER_PKG_VERSION"),/' "$WORK/osvrepo/tests/osv-diff2html.py"
# The first package has the hit: the exit code is the worst of all, not the last one's.
printf '%s' '{"vulns": [{"id": "GHSA-0000-first", "summary": "x"}]}' >"$STUB_DIR/diff2html"
: >"$STUB_DIR/queries"
osv "$WORK/osvrepo/tests/osv-diff2html.py"
expect "a second package in the list: asked with its own ecosystem and version" '"name": "other-pkg", "ecosystem": "PyPI"\}, "version": "4\.5\.6"' "$STUB_DIR/queries"
expect "a second package in the list: the first still asked" '"name": "diff2html", "ecosystem": "npm"\}, "version": "1\.2\.3"' "$STUB_DIR/queries"
expect "the first of two with a vulnerability: exit 1" '^1$' "$WORK/rc"
expect "the first of two with a vulnerability: the other's line stays clean" '^other-pkg 4\.5\.6: no known vulnerabilities \(OSV\)$'
rm "$STUB_DIR/diff2html"
kill "$STUB_PID" 2>/dev/null; wait "$STUB_PID" 2>/dev/null
osv "$REPO_ROOT/tests/osv-diff2html.py"
expect "no answer at all: exit 2" '^2$' "$WORK/rc"
expect "no answer at all: says the query failed" "^diff2html $OSV_PIN: OSV query failed: "
expect_not "no answer at all: no traceback" 'Traceback' "$WORK/err"

echo "forward_state.py (OMARIG-92, A5: an add-on's Lima forward against its setting)"
# The catch-alls as port_forwards_json writes them (off), and as Lima fills them in (the host IP
# and host port range are added, guestIPMustBeZero false is dropped): the real rules, not copies.
PF_OFF=$(REPO_ROOT="$REPO_ROOT" UI_PORT_FORWARD=off UI_PORT=7433 UI_HOST_PORT=17433 \
  DIFF_PORT_FORWARD=off DIFF_PORT=7434 DIFF_HOST_PORT=17434 \
  bash -c '. "$REPO_ROOT/lib/common.sh"; . "$REPO_ROOT/lib/constants.sh"; port_forwards_json' | tr -d ' ')
FS_END=${PF_OFF#\[}
FS_END=${FS_END%\]}
FS_END_FILLED=$(printf '%s' "$FS_END" | sed 's/"ignore":true/"hostIP":"127.0.0.1","hostPortRange":[1,65535],"ignore":true/g')
OWN='{"guestIP":"127.0.0.1","guestPort":7433,"hostIP":"127.0.0.1","hostPort":17433,"proto":"tcp"}'
FILLED='{"guestIPMustBeZero":false,"guestIP":"127.0.0.1","guestPort":7433,"guestPortRange":[7433,7433],"hostIP":"127.0.0.1","hostPort":17433,"hostPortRange":[17433,17433],"proto":"tcp"}'
WIDE='{"guestIP":"127.0.0.1","guestPort":7433,"guestPortRange":[1,65535],"hostIP":"127.0.0.1","hostPort":17433,"proto":"tcp"}'
printf 'Running [%s,%s]\n' "$OWN" "$FS_END" | r forward_state.py 7433 17433 off
expect "forward_state: omarig's own forward, off: leaving" '^leaving$'
printf 'Running [%s,%s]\n' "$FILLED" "$FS_END" | r forward_state.py 7433 17433 off
expect "forward_state: the same with Lima's filled-in fields, off: leaving" '^leaving$'
printf 'Running [%s,%s]\n' "$WIDE" "$FS_END" | r forward_state.py 7433 17433 off
expect "forward_state: a guest range of 1-65535, off: settled" '^settled$'
printf 'Running [%s]\n' "$FS_END" | r forward_state.py 7433 17433 on
expect "forward_state: nothing forwarded, on: arriving" '^arriving$'
printf 'Stopped [%s,%s]\n' "$OWN" "$FS_END" | r forward_state.py 7433 17433 off
expect "forward_state: VM stopped: settled" '^settled$'
printf '' | r forward_state.py 7433 17433 off
expect "forward_state: empty input: settled" '^settled$'
printf 'Running [{' | r forward_state.py 7433 17433 off
expect "forward_state: broken JSON: settled" '^settled$'
r forward_state.py 7433 x off </dev/null
expect "forward_state: a port that is not a number: exit 2" '^2$' "$WORK/rc"
# S1b, OMARIG-92: omarig's catch-alls are accepted in the form Lima fills them in, and nothing else.
printf 'Running [%s,%s]\n' "$OWN" "$FS_END_FILLED" | r forward_state.py 7433 17433 off
expect "forward_state: the catch-alls filled in by Lima, own forward off: leaving" '^leaving$'
printf 'Running [%s,%s]\n' "$FILLED" "$FS_END_FILLED" | r forward_state.py 7433 17433 off
expect "forward_state: both filled in by Lima, off: leaving" '^leaving$'
printf 'Running [%s]\n' "$FS_END_FILLED" | r forward_state.py 7433 17433 on
expect "forward_state: the catch-alls filled in by Lima, on: arriving" '^arriving$'
printf 'Running [%s,%s]\n' "$OWN" '{"ignore":true},{"ignore":true}' | r forward_state.py 7433 17433 off
expect "forward_state: bare {\"ignore\": true} rules are not omarig's catch-alls: settled" '^settled$'
printf 'Running [%s]\n' '{"ignore":true},{"ignore":true}' | r forward_state.py 7433 17433 on
expect "forward_state: bare {\"ignore\": true} rules on: settled" '^settled$'
WRONG_FIRST='{"guestIP":"10.0.0.1","guestPortRange":[1,65535],"proto":"any","ignore":true}'
printf 'Running [%s,%s]\n' "$OWN" "${WRONG_FIRST}${FS_END#*\}}" | r forward_state.py 7433 17433 off
expect "forward_state: a catch-all from another IP: settled" '^settled$'
printf 'Running [%s,%s]\n' "$OWN" "${FS_END%%,*},${FS_END%%,*}" | r forward_state.py 7433 17433 off
expect "forward_state: the same catch-all twice: settled" '^settled$'
# N2, OMARIG-92: the bash helper that forward_state.py replaced (1af90e0's addon_forward_state),
# run on the same answer from limactl. The real rules must get the same answer from both; the
# two cases where the program is meant to differ are named: the old helper took a guest range
# and bare ignore rules for omarig's own.
cat >"$WORK/old-forward.sh" <<'OLD'
addon_forward_state() {
  local out ports rule state=settled
  [[ -n "${1:-}" && -n "${2:-}" ]] || {
    printf '%s\n' "${state}"
    return 0
  }
  out=$(PATH="${HOME}/.local/bin:${PATH}" limactl list \
    --format '{{.Status}} {{json .Config.PortForwards}}' "${VM_NAME}" \
    2>/dev/null </dev/null) || out=""
  if [[ "${out%% *}" = Running ]] \
    && [[ "$(printf '%s' "${out}" | grep -o '"ignore":true' | wc -l \
      | tr -d ' ')" = 2 ]]; then
    ports=$(printf '%s' "${out#* }" | grep -o '"guestPort":[0-9]*' || true)
    if [[ "${ports}" = "\"guestPort\":$1" ]]; then
      # The one rule with a guest port, in any key order, without spaces.
      rule=$(printf '%s' "${out#* }" | tr -d ' ' \
        | grep -o '{[^{}]*"guestPort"[^{}]*}' || true)
      if [[ "$3" = off ]] \
        && [[ "${rule}" = *'"guestIP":"127.0.0.1"'* ]] \
        && [[ "${rule}" = *'"hostIP":"127.0.0.1"'* ]] \
        && [[ "${rule}" = *'"proto":"tcp"'* ]] \
        && printf '%s' "${rule}" | grep -Eq "\"hostPort\":$2[,}]" \
        && printf '%s' "${rule}" | grep -Eq "\"guestPort\":$1[,}]"; then
        state=leaving
      fi
    elif [[ -z "${ports}" ]]; then
      if [[ "$3" = on ]]; then state=arriving; fi
    fi
  fi
  printf '%s\n' "${state}"
}
OLD
# ofs <guest> <host> <on|off> <limactl answer>: the old helper's answer into $WORK/old, its status
# into $WORK/oldrc.
ofs() {
  mkdir -p "$WORK/oracle-bin"
  printf '%s' "$4" >"$WORK/lima-answer"
  printf '#!/bin/sh\ncat "%s"\n' "$WORK/lima-answer" >"$WORK/oracle-bin/limactl"
  chmod +x "$WORK/oracle-bin/limactl"
  PATH="$WORK/oracle-bin:/usr/bin:/bin" VM_NAME=omarig HOME="$WORK" \
    bash -c '. "$0"; addon_forward_state "$1" "$2" "$3"' "$WORK/old-forward.sh" "$1" "$2" "$3" \
    >"$WORK/old" 2>/dev/null
  echo $? >"$WORK/oldrc"
}
OR_OWN='{"guestIP":"127.0.0.1","guestPort":7433,"hostIP":"127.0.0.1","hostPort":17433,"proto":"tcp"}'
OR_WIDE='{"guestIP":"127.0.0.1","guestPort":7433,"guestPortRange":[1,65535],"hostIP":"127.0.0.1","hostPort":17433,"proto":"tcp"}'
printf 'Running [%s,%s]\n' "$OR_OWN" "$FS_END" | r forward_state.py 7433 17433 off
ofs 7433 17433 off "Running [$OR_OWN,$FS_END]"
same "oracle: omarig's forward and the real catch-alls, off: the same answer as the old helper"
printf 'Running [%s]\n' "$FS_END" | r forward_state.py 7433 17433 on
ofs 7433 17433 on "Running [$FS_END]"
same "oracle: the real catch-alls and nothing forwarded, on: the same answer (arriving)"
printf 'Running [%s,%s]\n' "$OR_OWN" "$FS_END" | r forward_state.py 7433 17433 on
ofs 7433 17433 on "Running [$OR_OWN,$FS_END]"
same "oracle: omarig's forward and the real catch-alls, on: the same answer (settled)"
printf 'Running [%s,%s]\n' "$OR_WIDE" "$FS_END" | r forward_state.py 7433 17433 off
expect "oracle, differs on purpose: a guest range 1-65535 was leaving for the old helper, settled now (S1)" '^settled$'
ofs 7433 17433 off "Running [$OR_WIDE,$FS_END]"
expect "oracle, differs on purpose: the old helper said leaving" '^leaving$' "$WORK/old"
printf 'Running [%s,{"ignore":true},{"ignore":true}]\n' "$OR_OWN" | r forward_state.py 7433 17433 off
expect "oracle, differs on purpose: bare ignore rules next to omarig's forward, settled now (S1b)" '^settled$'
# R1, OMARIG-92: with the diff view (port 7434 -> 17434) beside the web UI, its own rule is not the
# web UI's: the web UI's state is judged without it, and the diff view's without the web UI's.
DIFF_OWN='{"guestIP":"127.0.0.1","guestPort":7434,"hostIP":"127.0.0.1","hostPort":17434,"proto":"tcp"}'
DIFF_FILLED='{"guestIPMustBeZero":false,"guestIP":"127.0.0.1","guestPort":7434,"guestPortRange":[7434,7434],"hostIP":"127.0.0.1","hostPort":17434,"hostPortRange":[17434,17434],"proto":"tcp"}'
DIFF_WIDE='{"guestIP":"127.0.0.1","guestPort":7434,"guestPortRange":[1,65535],"hostIP":"127.0.0.1","hostPort":17434,"proto":"tcp"}'
printf 'Running [%s,%s]\n' "$DIFF_OWN" "$FS_END" | r forward_state.py 7433 17433 on 7434 17434
expect "forward_state, diff view forwarded, web UI on and not forwarded: arriving" '^arriving$'
printf 'Running [%s,%s]\n' "$DIFF_FILLED" "$FS_END" | r forward_state.py 7433 17433 on 7434 17434
expect "forward_state, diff view forwarded in Lima's filled-in form, web UI on: arriving" '^arriving$'
printf 'Running [%s,%s,%s]\n' "$OWN" "$DIFF_OWN" "$FS_END" | r forward_state.py 7433 17433 off 7434 17434
expect "forward_state, web UI and diff view both forwarded, web UI off: leaving" '^leaving$'
printf 'Running [%s,%s,%s]\n' "$DIFF_OWN" "$OWN" "$FS_END" | r forward_state.py 7434 17434 off 7433 17433
expect "forward_state, the same from the diff view's side, diff off: leaving" '^leaving$'
printf 'Running [%s,%s]\n' "$DIFF_OWN" "$FS_END" | r forward_state.py 7433 17433 off 7434 17434
expect "forward_state, only the diff view forwarded, web UI off: settled (no rule of its own)" '^settled$'
printf 'Running [%s,%s,%s]\n' "$OWN" "$DIFF_WIDE" "$FS_END" | r forward_state.py 7433 17433 off 7434 17434
expect "forward_state, a wider rule on the diff view's port is not its own, web UI off: settled" '^settled$'
printf 'Running [%s,%s]\n' "$DIFF_WIDE" "$FS_END" | r forward_state.py 7433 17433 on 7434 17434
expect "forward_state, a wider rule on the diff view's port, web UI on: settled" '^settled$'
printf 'Running [%s,%s]\n' "$DIFF_OWN" "$FS_END" | r forward_state.py 7433 17433 on
expect "forward_state, no other add-on given: the diff view's rule counts, settled as before" '^settled$'
printf 'Running [%s]\n' "$FS_END" | r forward_state.py 7433 17433 on 7434
expect "forward_state, an odd number of other ports: exit 2" '^2$' "$WORK/rc"
printf 'Running [%s]\n' "$FS_END" | r forward_state.py 7433 17433 on 7434 x
expect "forward_state, a port of another add-on that is not a number: exit 2" '^2$' "$WORK/rc"

echo
echo "py: $PASS ok, $FAIL failed"
[ "$FAIL" = 0 ]
