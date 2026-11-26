#!/usr/bin/env bash
# Desktop extras test (hotkey and bar icon, Omarchy): runs host/desktop.sh in a sandbox HOME against stubs for
# omarchy and hyprctl. Covers the hotkey (added once, backup, a taken key, Hyprland
# errors restore the file, a second VM) and the bar icon (installed, up to date, changed
# by hand, enabled once). Nothing outside the sandbox changes.
#
#   tests/desktop.sh        all cases
#   tests/desktop.sh -v     also print each run's output
# shellcheck disable=SC2016 # for the whole file: stub bodies expand when the stub runs
set -uo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
VERBOSE=0
[ "${1:-}" = -v ] && VERBOSE=1
PASS=0 FAIL=0
# The cases expect no terminal: run from one, the hotkey and bar icon questions would wait for an
# answer. Input a case needs comes through a pipe.
[ -t 0 ] && exec </dev/null

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
REAL_OMARCHY=""
command -v omarchy >/dev/null 2>&1 && REAL_OMARCHY=$(command -v omarchy)

# A copy of the repo with a path made of safe characters, like a real checkout.
mkdir -p "$WORK/checkout" "$WORK/bin"
(cd "$REPO_ROOT" && tar --exclude=.git --exclude=.state --exclude=config.env -cf - .) | tar -C "$WORK/checkout" -xf -

# The test's system commands: /usr/bin without omarchy and hyprctl, so the real ones can't run.
mkdir -p "$WORK/sys"
for f in /usr/bin/*; do
  case ${f##*/} in omarchy|hyprctl) ;; *) ln -s "$f" "$WORK/sys/${f##*/}" ;; esac
done

# Writes a fake command into the test PATH.
stub() { rm -f "$WORK/bin/$1"; printf '#!/usr/bin/env bash\n%s\n' "$2" >"$WORK/bin/$1"; chmod +x "$WORK/bin/$1"; }

# omarchy: keybindings come from $KEYS; plugin commands are recorded in $CALLS.
stub omarchy 'echo "omarchy $*" >>"$CALLS"
case "$1 $2" in
  "menu keybindings") printf "%s\n" "SUPER + O                           → Pop window out (float & pin)" "${KEYS:-}" ;;
  "plugin validate") [ -f "$3/manifest.json" ] ;;
  "plugin enable") touch "$HOME/.enabled-$3" ;;
  "plugin list") for f in "$HOME"/.enabled-*; do [ -e "$f" ] && printf "[{\"id\":\"%s\",\"enabled\":true}]\n" "${f##*/.enabled-}"; done; true ;;
esac'
# omarchy-restart-shell: only recorded.
stub omarchy-restart-shell 'echo "restart-shell" >>"$CALLS"'
# hyprctl: configerrors prints $HYPR_ERRORS.
stub hyprctl 'echo "hyprctl $*" >>"$CALLS"; [ "$1" != configerrors ] || printf "%s" "${HYPR_ERRORS:-}"; exit 0'

HOME_DIR="$WORK/home"
CALLS="$WORK/calls"
OUT="$WORK/out"
BINDINGS="$HOME_DIR/.config/hypr/bindings.lua"

# fresh: an Omarchy-like home with an untouched bindings file and no plugin
fresh() {
  rm -rf "$HOME_DIR"
  mkdir -p "$HOME_DIR/.config/hypr"
  printf -- '-- my bindings\n' >"$BINDINGS"
  : >"$CALLS"
}
# run <args…>: host/desktop.sh in the sandbox; output in $OUT
run() {
  HOME="$HOME_DIR" CALLS="$CALLS" PATH="$WORK/bin:$WORK/sys" \
    bash "$WORK/checkout/host/desktop.sh" "$@" >"$OUT" 2>&1
  echo "exit=$?" >>"$OUT"
  [ "$VERBOSE" = 1 ] && { echo "--- desktop.sh $*"; cat "$OUT"; }
  return 0
}
# offer [--yes]: what `omarig setup` runs, both steps; output of both in $OUT
offer() {
  local first="$WORK/out.first"
  run hotkey offer "$@"
  cp "$OUT" "$first"
  run bar-icon offer "$@"
  cat "$first" >>"$OUT"
}
# check <what> <test command…>: passes if the command succeeds
check() {
  local what=$1
  shift
  if "$@"; then PASS=$((PASS + 1)); printf '  ok    %s\n' "$what"
  else FAIL=$((FAIL + 1)); printf '  FAIL  %s\n' "$what"; fi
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

echo "no Omarchy"
fresh
rm -f "$WORK/bin/omarchy"
offer --yes
expect "nothing asked, exit 0" 'exit=0$'
expect_not "bindings untouched" 'omarig' "$BINDINGS"
stub omarchy 'echo "omarchy $*" >>"$CALLS"
case "$1 $2" in
  "menu keybindings") printf "%s\n" "SUPER + O                           → Pop window out (float & pin)" "${KEYS:-}" ;;
  "plugin validate") [ -f "$3/manifest.json" ] ;;
  "plugin enable") touch "$HOME/.enabled-$3" ;;
  "plugin list") for f in "$HOME"/.enabled-*; do [ -e "$f" ] && printf "[{\"id\":\"%s\",\"enabled\":true}]\n" "${f##*/.enabled-}"; done; true ;;
esac'

echo "hotkey"
fresh
offer --yes
expect "block added" 'o\.bind\("SUPER \+ ALT \+ O", "omarig menu \(omarig\)", "omarchy-launch-or-focus-tui --app-id=TUI\.float '"$WORK"'/checkout/bin/omarig menu --popup"\)' "$BINDINGS"
expect "marked start" '^-- >>> omarig menu \(omarig\)' "$BINDINGS"
expect "Hyprland reloaded and checked" 'hyprctl configerrors' "$CALLS"
expect "a backup of the file exists" 'backup of the file'
expect "backup holds the old file" 'my bindings' "$(find "$HOME_DIR/.config/hypr" -name 'bindings.lua.omarig-backup-*' | head -n1)"
before=$(sha256sum "$BINDINGS")
offer --yes
expect "second run: in place" 'hotkey for omarig.s menu is in place'
check "second run: file unchanged" [ "$(sha256sum "$BINDINGS")" = "$before" ]
fresh
KEYS="SUPER ALT + O                       → Something else" offer --yes
expect "taken key: says so and names the other binding" 'already bound in Omarchy \(Something else\)'
expect_not "taken key: adds nothing" 'omarig' "$BINDINGS"
fresh
HYPR_ERRORS="bindings.lua:3: syntax error" offer --yes
expect "Hyprland errors: file restored" 'back as it was'
expect_not "Hyprland errors: no block left" 'omarig' "$BINDINGS"
fresh
offer
expect_not "no terminal and no --yes: asks nothing, adds nothing" 'omarig menu' "$BINDINGS"
expect "no terminal: exit 0" 'exit=0$'
fresh
OMARIG_MENU_KEY='SUPER; evil' offer --yes
expect "invalid key is refused" 'only letters, digits, spaces and \+'
expect_not "invalid key: nothing added" 'evil' "$BINDINGS"
fresh
VM_NAME=omarig-b offer --yes
expect "second VM without its own key: no binding" 'set OMARIG_MENU_KEY in config.env'
expect_not "second VM without its own key: file untouched" 'omarig menu' "$BINDINGS"
fresh
VM_NAME=omarig-b OMARIG_MENU_KEY="SUPER + ALT + B" offer --yes
expect "second VM with its own key: own command" 'o\.bind\("SUPER \+ ALT \+ B", "omarig menu \(omarig-b\)", ".*/checkout/bin/omarig menu --popup"\)' "$BINDINGS"

echo "bar icon"
fresh
offer --yes
P="$HOME_DIR/.config/omarchy/plugins/omarig.bar"
expect "plugin installed" 'omarig bar icon installed'
expect "manifest has the plugin id" '"id": "omarig\.bar"' "$P/manifest.json"
expect "widget calls this checkout's omarig" "\"$WORK/checkout/bin/omarig\"" "$P/BarWidget.qml"
expect_not "no placeholders left" '@@[A-Z_]+@@' "$P/BarWidget.qml"
expect "shell restarted to load the plugin" 'restart-shell' "$CALLS"
expect "validated before install" 'plugin validate' "$CALLS"
expect "enabled in the bar's right section" 'plugin enable omarig\.bar --section right' "$CALLS"
: >"$CALLS"
offer --yes
expect "second run: up to date" 'bar icon is up to date'
expect_not "second run: not enabled again" 'plugin enable' "$CALLS"
echo "-- local edit" >>"$P/BarWidget.qml"
offer
expect "changed by hand: kept without asking a terminal" 'kept as it is'
expect "changed by hand: kept" 'local edit' "$P/BarWidget.qml"
offer --yes
expect "changed by hand, --yes: replaced" 'bar icon replaced'
expect_not "replaced copy has no local edit" 'local edit' "$P/BarWidget.qml"
# An update of omarig's own source changes an untouched copy silently.
echo "// newer" >>"$WORK/checkout/host/omarchy/omarig-bar/BarWidget.qml"
offer
expect "untouched copy: updated silently" 'bar icon updated'
fresh
mkdir -p "$HOME_DIR/.config/omarchy/plugins/omarig.bar"
offer --yes
expect "a folder that isn't omarig's is left alone" 'is not omarig.s; left unchanged'
fresh
VM_NAME=omarig-b offer --yes
expect "second VM: own plugin id" '"id": "omarig\.bar-omarig-b"' "$HOME_DIR/.config/omarchy/plugins/omarig.bar-omarig-b/manifest.json"
echo "remove and add on request"
fresh
offer --yes
run hotkey remove
expect "remove hotkey: says so" 'Hotkey for omarig.s menu removed'
expect_not "remove hotkey: the block is gone" 'omarig' "$BINDINGS"
expect "remove hotkey: the rest of the file is kept" 'my bindings' "$BINDINGS"
check "remove hotkey: remembered, so setup doesn't offer it again" [ -f "$HOME_DIR/.config/omarig/menu-key-declined" ]
run hotkey offer --yes
expect_not "offer after remove: nothing added" 'omarig menu' "$BINDINGS"
run hotkey remove
expect "remove again: nothing to remove" 'nothing to remove'
run hotkey add
expect "add on request: block back, no question" 'o\.bind\("SUPER \+ ALT \+ O"' "$BINDINGS"
HYPR_ERRORS="bindings.lua:3: syntax error" run hotkey remove
expect "remove with Hyprland errors: file restored" 'back as it was'
expect "remove with Hyprland errors: block still there" 'o\.bind' "$BINDINGS"
P="$HOME_DIR/.config/omarchy/plugins/omarig.bar"
: >"$CALLS"
run bar-icon remove
expect "remove bar icon: says so" 'omarig bar icon removed'
check "remove bar icon: folder gone" [ ! -e "$P" ]
expect "remove bar icon: disabled in the shell" 'plugin disable omarig\.bar' "$CALLS"
run bar-icon offer --yes
check "offer after remove: not installed again" [ ! -e "$P" ]
run bar-icon add
expect "add on request: installed without a question" 'omarig bar icon installed'
echo "-- local edit" >>"$P/BarWidget.qml"
run bar-icon remove
expect "remove an edited copy without a terminal: kept" 'kept as it is'
run bar-icon remove --yes
expect "remove an edited copy with --yes: removed" 'omarig bar icon removed'
mkdir -p "$P"
run bar-icon remove
expect "remove a folder that isn't omarig's: left alone" 'is not omarig.s; left unchanged'
check "foreign folder still there" [ -d "$P" ]

echo "desktop without support"
rm -f "$WORK/bin/omarchy"
run hotkey add
expect "add on an unsupported desktop: says so" 'no supported desktop found'
expect "add on an unsupported desktop: fails" 'exit=1'
run bar-icon remove
expect "remove on an unsupported desktop: says so" 'no supported desktop found'
run hotkey offer
expect "offer on an unsupported desktop: silent success" 'exit=0'
expect_not "offer on an unsupported desktop: says nothing" 'hotkey|bar'
run hotkey frobnicate
expect "unknown action: usage" 'usage: host/desktop.sh hotkey'

if [ -n "$REAL_OMARCHY" ]; then
  rm -rf "$WORK/plug"; mkdir "$WORK/plug"
  sed -e 's|@@PLUGIN_ID@@|omarig.bar|g;s|@@OMARIG@@|/opt/omarig/bin/omarig|;s|@@VM_NAME@@|omarig|' "$REPO_ROOT/host/omarchy/omarig-bar/manifest.json" >"$WORK/plug/manifest.json"
  sed -e 's|@@PLUGIN_ID@@|omarig.bar|g;s|@@OMARIG@@|/opt/omarig/bin/omarig|;s|@@VM_NAME@@|omarig|' "$REPO_ROOT/host/omarchy/omarig-bar/BarWidget.qml" >"$WORK/plug/BarWidget.qml"
  if "$REAL_OMARCHY" plugin validate "$WORK/plug" >/dev/null 2>&1; then PASS=$((PASS + 1)); echo "  ok    real omarchy plugin validate accepts the plugin"
  else FAIL=$((FAIL + 1)); echo "  FAIL  real omarchy plugin validate rejects the plugin"; fi
else echo "  skip  real omarchy plugin validate (omarchy not installed)"; fi

echo
echo "desktop: $PASS ok, $FAIL failed"
[ "$FAIL" = 0 ]
