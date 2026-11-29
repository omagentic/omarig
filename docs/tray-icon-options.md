# Tray and menu-bar options (OMARIG-25)

**Result: no system tray on any other OS.** The effort (L for SNI and macOS) is too high for the benefit, and Waybar's
audience is too small. The question below is whether the menu itself can do the job without a tray.

## Decision table

| Option | Coverage | Effort | As simple as today? | Dependencies | Recommendation |
|---|---|---|---|---|---|
| 1. SNI tray entry with a Python helper | KDE, GNOME, XFCE, Cinnamon, Waybar tray (Linux) | L | no: helper process, autostart, GNOME extension | python3-gi; GNOME extension (user) | no (decision) |
| 2. Waybar custom module | Waybar on Hyprland, Sway | S | no: two edits in the user's Waybar config | Waybar | no (audience too small) |
| 3. Native macOS menu-bar item | macOS | L | no: a compiled, signed app | Xcode command line tools or a signed release | no |
| 4. SwiftBar plugin | macOS | M | no: third-party app and a plugin folder | SwiftBar app (pin the digest) | document only |
| 5. xbar plugin | macOS | - | discarded: last release 2021 (beta), last push 2024 | xbar app | no |
| 6. Shortcut for `omarig menu`, user sets it | GNOME (KDE, macOS not verified) | S | no: the user sets it in desktop settings; no one command removes it | desktop settings; a terminal | **yes, to discuss** |
| 7. omarig sets the shortcut itself | GNOME, KDE | M | no: a host change (desktop settings), needs asking | as 6, plus removal command | later, with consent |
| 8. Shortcut on macOS | macOS | not verified | not verified | not verified | not now |
| 9. Seats waiting in the menu header | every OS with `omarig menu` | S | yes: no dependency, no download, nothing installed | none new | **yes, first step** |
| 10. `--popup` window outside Omarchy | other terminals | M per terminal | no: only Omarchy has `omarchy-launch-tui` | a per-terminal command | no: the terminal the user opened is the window |

## Answer

Linux and macOS both already have `omarig menu`, a text menu that runs in any terminal. The entry point is the same
everywhere; only the shortcut that starts it differs. The first step, if the maintainer wants one, is the menu itself:
its header already shows the VM state and the rig count, so adding "seats waiting" is a small change with no new
dependency (row 9). What a tray would give and the menu does not: the menu shows "seats waiting" only while it is open;
a tray entry shows it without opening anything, which is why trays were looked at first. The shortcut (row 6) is what a user sets once; omarig should document it
before it sets it itself (row 7 costs a host change). The entry shows first: the number of seats that need an answer.

## Follow-ups (for ordering)

1. Menu header: the seats-waiting count (S, display 1 in appendix B).
2. Document the GNOME and KDE shortcut for `omarig menu` (S; the GNOME commands are in section E).

## Displays

Seven candidates, each in one sentence. The first is the one to build first.

1. **Seats waiting for an answer** (`needsAttention`, the daemon's own attention count): tells a person that a seat needs them.
2. **Seats observed waiting for input** (`arbitratedNeedsInput` true): the precise version of 1.
3. **Seats working** (`agentActivity.state` running): shows that the team is busy.
4. **VM state** (running, stopped, missing): already shown by the Omarchy bar and the menu header.
5. **Rig count**: already shown by the Omarchy bar and the menu header.
6. **VM disk or memory pressure** (0 to 100): warns before the VM fills up.
7. **omarig update available** (from git on the host): tells that `omarig self-update` has something new.

Details, data sources, host checks and attack rows: Appendix B.

---

## Appendix

Sections A to F keep the facts, the tests and the sources. Each claim has its source, read 2026-11-29 unless the
source says otherwise. "Not verified" marks what was not checked.

### A. The ways, facts per option

**A1 SNI (options 1, 7 and the tray behind them).** Protocol: an item registers with `StatusNotifierWatcher` on the
session bus and exposes `Category`, `Id`, `Status`, `Title` and `Activate` (freedesktop.org, StatusNotifierItem and
StatusNotifierWatcher). Tooltips take "a subset of the HTML markup language" (same page, Markup).
- KDE: the Plasma pages describe a system tray, and name neither SNI nor the watcher (kde.org/plasma-desktop, userbase
  Plasma). Which component serves the watcher: not verified.
- GNOME: the extension "AppIndicator and KStatusNotifierItem Support" (`ubuntu/gnome-shell-extension-appindicator`, GPL-2.0,
  pushed 2026-10-05, v66 of 2026-09-22, zip 99,113 bytes with a published sha256). extensions.gnome.org lists shell
  versions 3.6 to 51.
- XFCE: `xfce4-statusnotifier-plugin` (GitLab, GPL-2.0). Newest tag 0.2.3 (2021-01-27), newest commit 2021-11-30 (a
  translation), `last_activity_at` 2022-08-24, no release objects.
- Cinnamon: `xapp-sn-watcher` in `linuxmint/xapp` (LGPL-3.0, pushed 2026-11-27). Its README was not read.
- Autostart: `$XDG_CONFIG_DIRS/autostart` (freedesktop autostart spec); launchd agents in the user's Library/LaunchAgents
  (Apple, archived); systemd user units (systemd.unit(5)). Not tested.

**A2 Waybar (option 2).** Custom module: `return-type: "json"`, `interval`, `signal`, `on-click`, `escape` ("Option to
enable escaping of script output", default false) (Waybar wiki, Module: Custom). Config `include` takes "Paths to additional
configuration files"; the including file's values win on duplicates (wiki, Configuration), so a user's `modules-right`
still decides the list. Waybar is MIT (pushed 2026-11-25); 0.16.0 of 2026-11-05 with no binary asset; six releases since
2024-09-13 (releases API). Distribution packaging: not found.

**A3 macOS native item (option 3).** `NSStatusItem`: "An individual element displayed in the system menu bar" (Apple,
documentation data endpoint). A Swift app needs the command line tools and signing; neither was verified (no macOS).
A script host (`osascript -l JavaScript`) was not verified.

**A4 SwiftBar (option 4).** MIT, pushed 2026-11-08; v2.1.1 of 2026-08-11, asset `SwiftBar.v2.1.1.b597.zip`, 2,991,349 bytes,
sha256 `fcdec490782d6587046304044951c63de49ac422fc63892a6fab2dd7bc70c0cd` (GitHub API). README: the file name carries
the interval (`name.1m.sh`); lines before the first `---` form the header; the Actions table lists `bash` ("Absolute
file path: Executable script to run in Shell"), `params` (`param0=`…), `terminal` ("`False` … run in the background,
instead of launching the Terminal"), `refresh`, `href`. The Plugin Folder is set at first launch. Not verified: what
the Terminal does on a Mac; whether a plugin fetched with curl runs (Gatekeeper).

**A5 xbar (option 5).** MIT, pushed 2024-09-10. Newest release `v2.1.7-beta`, 2021-10-29, zip 7,692,978 bytes, no digest
(releases API). Discarded.

**A6 Shortcuts (options 6 to 8).** GNOME: the `org.gnome.settings-daemon.plugins.media-keys` schema has a
`custom-keybindings` list; each entry follows `org.gnome.settings-daemon.plugins.media-keys.custom-keybinding` with the
keys `name`, `binding` and `command` (gnome-settings-daemon schema source, read 2026-11-29). The `command` must open a
terminal for `omarig menu`; which terminal command works on each distribution: not verified. KDE: not found. The two
KDE pages read (kde.org/plasma-desktop and userbase.kde.org/Plasma, read 2026-11-29) describe the system tray and the
desktop, and neither describes a custom shortcut command; the steps and the file KDE writes were not verified. macOS:
not verified (no Mac).

**A7 Menu header and popup (options 9 and 10).** The menu's header shows `VM <name> · running · <n> rigs running`, or
`no rigs running`, `1 rig running`, `rigs unknown`, or the stopped and missing states (`omarig menu`, code of the menu
header). `--popup` (see `omarig menu --help`) makes the commands that need a terminal (attach, shell, login and similar),
when they are chosen in the menu, open in a new terminal window, on Omarchy only. Elsewhere they run in the menu's own
terminal. The menu itself is not moved into a window by `--popup`.
Row 9 needs one more VM query (the count of waiting seats, display 1 in appendix B), so its attack row is A22.

### B. Displays, detail

| # | Source in the VM | Status field (proposal) | Host check | Attack row |
|---|---|---|---|---|
| 1 | `rig ps --nodes --json --fields needsAttention,arbitratedNeedsInput` (checked: exactly those two keys per entry, no evidence text) | `"waiting": <n>` | whole number, at most four digits; a missing field means no count | A22 |
| 2 | same call, `arbitratedNeedsInput` true | `"input": <n>` | as 1 | A22 |
| 3 | `rig ps --nodes --json`, `agentActivity.state` running | `"working": <n>` | as 1 | A22 |
| 4 | `limactl list` on the host | exists: `"state"` | three words | A22 |
| 5 | `rig ps --json` in the VM | exists: `"rigs"` | at most four digits | A22 |
| 6 | `df` and `free` in the VM | `"disk": <0-100>` | whole number, 0 to 100 | A22 |
| 7 | `git` on the host | none from the VM | none | none |

OpenRig's taxonomy defines `needsAttention` as "the same predicate as the rig's `attentionCount`"; it is broader than
input (lifecycle, held, startup and error signals raise it too). `arbitratedNeedsInput` is `true` for observed input,
`false` for an observed clear, `null` for no evidence. `truncated: true` means the count is a lower bound. Counts can
change between two polls (OpenRig telemetry reference, "Sampling unknowns on cached seat inventory").

Names (rigs, seats) are out of scope by default: they reach a desktop's markup, and A21 would be needed with escaping.

### C. Security rows (proposed, not in `docs/security.md` until a ticket takes them)

| Attack pattern | Measure and why | Where | How checked | Status |
|---|---|---|---|---|
| A28: a tray or bar helper renders VM values in a desktop's markup | only A22 values and fixed labels reach the markup; `escape: true` in the Waybar snippet; no VM text rendered | the helper, the plugin scripts | the hostile-input run of section D | proposed |
| A29: an autostart helper runs at login | created only after a yes; a removal command removes exactly what omarig wrote; no port; the host user | the autostart file or unit | a sandbox install and remove test | proposed |
| A30: a plugin host runs a script omarig installed (SwiftBar) | installed only on request, digest checked; the `bash=` target is omarig with `param0=menu` or `status --short`; no network call | the plugin installer and script | digest check; shellcheck and `bash -n` | proposed |

### D. Own tests

Run on Ubuntu 24.04 (x86_64): bash 5.2.21, PyGObject 3.48.2, GLib 2.80.0, `gdbus`, `busctl`, `dbus-run-session`, `jq`,
shellcheck 0.11.0. Results: the SNI stub on a private bus registers the item, reads its properties and receives
`Activate`; the Waybar script prints one JSON object for the valid stub (`omarig 2 rigs`) and for every hostile line
(a list, a string, null, a number, a boolean count, a list state, out-of-range counts, empty and broken input);
the SwiftBar script prints the header, `---` and the menu line; shellcheck and `bash -n` pass. The scripts were
extracted from this document and rerun. Not run: bash 3.2, macOS, any desktop, Waybar and SwiftBar sessions.
The SNI proof exports no icon, tooltip or menu properties; those are not exercised.

<details>
<summary>proof.py and run.sh (scratch folder)</summary>

```python
"""Throwaway SNI proof: a stub StatusNotifierWatcher and one StatusNotifierItem on the session bus."""
import gi, os, sys
gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib

out = sys.argv[1]
WATCHER_XML = """<node><interface name="org.kde.StatusNotifierWatcher">
  <method name="RegisterStatusNotifierItem"><arg name="service" type="s" direction="in"/></method>
  <property name="RegisteredStatusNotifierItems" type="as" access="read"/>
  <property name="IsStatusNotifierHostRegistered" type="b" access="read"/>
  <property name="ProtocolVersion" type="i" access="read"/>
</interface></node>"""
ITEM_XML = """<node><interface name="org.kde.StatusNotifierItem">
  <method name="Activate"><arg name="x" type="i" direction="in"/><arg name="y" type="i" direction="in"/></method>
  <property name="Category" type="s" access="read"/>
  <property name="Id" type="s" access="read"/>
  <property name="Status" type="s" access="read"/>
  <property name="Title" type="s" access="read"/>
</interface></node>"""
ITEM_NAME = "org.kde.StatusNotifierItem-4242-1"
registered = []
conn = Gio.bus_get_sync(Gio.BusType.SESSION, None)

def watcher_call(conn, sender, path, iface, method, params, inv, data=None):
    if method == "RegisterStatusNotifierItem":
        registered.append(params.unpack()[0])
        inv.return_value(None)
    else:
        inv.return_dbus_error("org.freedesktop.DBus.Error.UnknownMethod", method)

def watcher_prop(conn, sender, path, iface, name, data=None):
    return {"RegisteredStatusNotifierItems": GLib.Variant("as", registered),
            "IsStatusNotifierHostRegistered": GLib.Variant("b", True),
            "ProtocolVersion": GLib.Variant("i", 0)}[name]

def item_call(conn, sender, path, iface, method, params, inv, data=None):
    if method == "Activate":
        with open(os.path.join(out, "activated"), "w") as fh:  # stand-in for `omarig menu`
            fh.write("Activate %s\n" % (params.unpack(),))
        inv.return_value(None)
    else:
        inv.return_dbus_error("org.freedesktop.DBus.Error.UnknownMethod", method)

def item_prop(conn, sender, path, iface, name, data=None):
    return {"Category": GLib.Variant("s", "ApplicationStatus"), "Id": GLib.Variant("s", "omarig"),
            "Status": GLib.Variant("s", "Active"), "Title": GLib.Variant("s", "omarig")}[name]

wi = Gio.DBusNodeInfo.new_for_xml(WATCHER_XML).interfaces[0]
ii = Gio.DBusNodeInfo.new_for_xml(ITEM_XML).interfaces[0]
conn.register_object("/StatusNotifierWatcher", wi, watcher_call, watcher_prop, None)
conn.register_object("/StatusNotifierItem", ii, item_call, item_prop, None)
Gio.bus_own_name_on_connection(conn, "org.kde.StatusNotifierWatcher", Gio.BusNameOwnerFlags.NONE, None, None)
Gio.bus_own_name_on_connection(conn, ITEM_NAME, Gio.BusNameOwnerFlags.NONE, None, None)
print("ready", flush=True)
loop = GLib.MainLoop()
GLib.timeout_add_seconds(10, loop.quit)
loop.run()
```

```sh
#!/bin/sh
# run.sh: runs proof.py on a private session bus and prints each step's answer.
set -eu
D=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$D/out"
dbus-run-session -- sh -c '
  D="$1"
  python3 "$D/proof.py" "$D/out" > "$D/out/service.log" 2>&1 &
  svc=$!
  sleep 3
  gdbus introspect --session --dest org.kde.StatusNotifierWatcher --object-path /StatusNotifierWatcher
  gdbus call --session --dest org.kde.StatusNotifierWatcher --object-path /StatusNotifierWatcher --method org.kde.StatusNotifierWatcher.RegisterStatusNotifierItem org.kde.StatusNotifierItem-4242-1
  gdbus call --session --dest org.kde.StatusNotifierWatcher --object-path /StatusNotifierWatcher --method org.freedesktop.DBus.Properties.Get org.kde.StatusNotifierWatcher RegisteredStatusNotifierItems
  gdbus call --session --dest org.kde.StatusNotifierItem-4242-1 --object-path /StatusNotifierItem --method org.freedesktop.DBus.Properties.Get org.kde.StatusNotifierItem Id
  gdbus call --session --dest org.kde.StatusNotifierItem-4242-1 --object-path /StatusNotifierItem --method org.freedesktop.DBus.Properties.Get org.kde.StatusNotifierItem Category
  gdbus call --session --dest org.kde.StatusNotifierItem-4242-1 --object-path /StatusNotifierItem --method org.kde.StatusNotifierItem.Activate 0 0
  wait $svc || true
' sh "$D"
cat "$D/out/activated"
```

</details>
<details>
<summary>status-stub.sh, waybar-module.sh, swiftbar-plugin.1m.sh</summary>

```sh
#!/bin/sh
# status-stub.sh: stands in for `omarig status --short` (one JSON line).
echo '{"vm":"omarig","state":"running","rigs":2}'
```

```bash
#!/bin/bash
# waybar-module.sh: Waybar custom module (return-type json). Prints one JSON object.
set -euo pipefail
line=$("${STATUS_CMD:-./status-stub.sh}" 2>/dev/null) || line=''
python3 - "$line" <<'PY'
import json, sys
try:
    d = json.loads(sys.argv[1])
except Exception:
    d = None
if not isinstance(d, dict):
    d = {}
state = d.get("state") if d.get("state") in ("running", "stopped", "missing") else "missing"
rigs = d.get("rigs") if state == "running" else None   # the count is shown only for a running VM, as the widget does
rigs = rigs if type(rigs) is int and 0 <= rigs < 10000 else None
text = "omarig " + (state if rigs is None else f"{rigs} rigs")
tip = f"omarig VM {state}" + ("" if rigs is None else f", {rigs} rigs")
print(json.dumps({"text": text, "tooltip": tip, "class": state}))
PY
```

```bash
#!/bin/bash
# swiftbar-plugin.1m.sh: SwiftBar plugin (the name carries the refresh interval). Header, ---, menu lines.
set -euo pipefail
line=$("${STATUS_CMD:-./status-stub.sh}" 2>/dev/null) || line=''
state=$(printf '%s' "$line" | sed -n 's/.*"state":"\([a-z]*\)".*/\1/p')
case $state in running|stopped|missing) ;; *) state=missing ;; esac
echo "omarig: $state"
echo "---"
echo "Open omarig menu | bash=<absolute path to omarig> param0=menu terminal=true"
```

</details>
<details>
<summary>hostile-inputs.sh</summary>

```sh
#!/bin/sh
# hostile-inputs.sh: runs waybar-module.sh with each hostile status line. STATUS_CMD is a path, so each
# line goes into a stub file first (an inline command would be read as one program name).
set -eu
dir=$(mktemp -d)
for line in '[1]' '"x"' 'null' '42' '{"state":"running","rigs":true}' '{"state":["running"],"rigs":1}' \
            '{"state":"running","rigs":-1}' '{"state":"running","rigs":10000}' '{"state":"running","rigs":"9<"}' '' 'not json'; do
  printf '%s\n' "$line" > "$dir/line.json"
  printf '#!/bin/sh\ncat "%s"\n' "$dir/line.json" > "$dir/stub.sh"
  chmod +x "$dir/stub.sh"
  out=$(STATUS_CMD="$dir/stub.sh" ./waybar-module.sh) || out='FAILED'
  printf '%-40s -> %s\n' "$line" "$out"
done
```

</details>

### E. Open for the maintainer (real desktops and macOS)

- GNOME: `gdbus introspect --session --dest org.kde.StatusNotifierWatcher --object-path /StatusNotifierWatcher` after the
  extension is installed (exists on Ubuntu 24.04). Yes: the watcher answers.
- GNOME shortcut, with the media-keys schema (`org.gnome.settings-daemon.plugins.media-keys`; the schema is not installed
  on this Ubuntu 24.04 host, so these are not run here). Replace `YOUR-TERMINAL` with the command your terminal starts with
  a command (the one its launcher uses; not verified per terminal):
  ```sh
  gsettings get org.gnome.settings-daemon.plugins.media-keys custom-keybindings
  gsettings set org.gnome.settings-daemon.plugins.media-keys custom-keybindings "['/org/gnome/settings-daemon/plugins/media-keys/omarig/']"
  gsettings set org.gnome.settings-daemon.plugins.media-keys.custom-keybinding:/org/gnome/settings-daemon/plugins/media-keys/omarig/ name 'omarig menu'
  gsettings set org.gnome.settings-daemon.plugins.media-keys.custom-keybinding:/org/gnome/settings-daemon/plugins/media-keys/omarig/ command 'YOUR-TERMINAL omarig menu'
  gsettings set org.gnome.settings-daemon.plugins.media-keys.custom-keybinding:/org/gnome/settings-daemon/plugins/media-keys/omarig/ binding '<Super><Alt>o'
  ```
  The first `get` shows the list in use: if it already has entries, add the new path to that list instead of replacing it.
  Removal: `gsettings reset` on the three keys, and remove the path from the list. Yes: pressing the key opens `omarig menu`
  in a terminal window; no other key changes.
- KDE: the shortcut for a custom command through the Plasma shortcut settings. Steps and commands not verified; not run.
- macOS: a shortcut for `omarig menu` (method not verified; no Mac). Not run.
- Waybar and SwiftBar: sections A2 and A4, in a real session. Not run.
- Only if a tray is ever reconsidered: Gatekeeper for a curl-fetched plugin; autostart on each desktop; bash 3.2.

### F. Sources

- freedesktop.org, StatusNotifierItem and StatusNotifierWatcher: https://www.freedesktop.org/wiki/Specifications/StatusNotifierItem/StatusNotifierItem/ and .../StatusNotifierWatcher/
- freedesktop.org, autostart spec: https://specifications.freedesktop.org/autostart-spec/latest/
- freedesktop.org, systemd.unit(5): https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html
- Apple, Creating Launchd Jobs (archived): https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/CreatingLaunchdJobs.html
- launchd.plist(5) mirror: https://keith.github.io/xcode-man-pages/launchd.plist.5.html
- Apple, NSStatusItem: https://developer.apple.com/documentation/appkit/nsstatusitem
- KDE, Plasma pages (read; neither describes custom shortcut commands): https://kde.org/plasma-desktop/ and https://userbase.kde.org/Plasma
- GNOME AppIndicator extension: https://github.com/ubuntu/gnome-shell-extension-appindicator ; https://extensions.gnome.org/extension/615/appindicator-support/
- gnome-settings-daemon, media-keys schema: https://gitlab.gnome.org/GNOME/gnome-settings-daemon (data/org.gnome.settings-daemon.plugins.media-keys.gschema.xml.in)
- XFCE plugin: https://gitlab.xfce.org/panel-plugins/xfce4-statusnotifier-plugin
- XApp: https://github.com/linuxmint/xapp
- Waybar wiki: https://github.com/Alexays/Waybar/wiki/Module:-Custom , .../Configuration , .../Module:-Tray ; repository https://github.com/Alexays/Waybar
- SwiftBar: https://github.com/swiftbar/SwiftBar (README; release v2.1.1)
- xbar: https://github.com/matryer/xbar
- OpenRig 0.7.13 reference, `agent-state-taxonomy.md` and `telemetry.md` (installed with the OpenRig CLI)
- omarig: the menu and its `--popup` option (`omarig menu --help`), `host/desktop.sh` (the hotkey, Omarchy only), `docs/security.md` (A22)
