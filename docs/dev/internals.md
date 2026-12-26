# Internals

How omarig works under the hood. For contributors and coding agents; users read `README.md`.
Where a command's code lives and what it calls: `docs/dev/architecture.md`.

## `omarig setup`, step by step

1. `host/install.sh`: host dependencies (idempotent, prompts before sudo or `~/.ssh/config`).
2. `load_config` (`lib/common.sh`): reads the VM's settings file (`config.env` for the default
   VM; for `omarig --vm <vm>`, `~/.config/omarig/vm-config/<vm>.env` instead), applies defaults,
   validates values. Every
   new setting needs a default, a validation line and an entry in `config.example.env` and the
   README configuration table.
3. `render_lima_yaml`: `lima/omarig.yaml.tmpl` → `.state/<vm>.yaml` (`@@NAME@@` placeholders;
   comment lines are ignored by the leftover-placeholder check).
4. `write_ssh_conf`: `~/.config/omarig/ssh/<vm>.conf` with alias `lima-<vm>`, `User agent`,
   `ForwardAgent no`, `ForwardX11 no`, ControlMaster, then Lima's own ssh.config.
5. Create the VM, or `setup::apply_vm_config` for an existing one: compares
   `.state/<vm>.applied` (`cpus|memory|[]|portforwards`) and uses `limactl edit --set` (only works
   while the VM is stopped, so it asks before restarting). `mounts` is always reset to `[]`.
6. `setup::provision`:
   - `vm/` plus a generated `vm.env` (`setup::write_vm_env`), staged in `.state/provision-<vm>.tmp`
     (one folder per VM, removed afterwards), go as a tar stream over `limactl shell` (admin
     user) into `/opt/omarig/vm`, root-owned, world-readable.
   - `sudo bash provision-system.sh` (admin user): packages, `agent` user, firewall, linger.
   - `ssh lima-<vm> bash provision-user.sh` (as `agent`): tools, OpenRig config, units, UI labels.
7. `bridge::start` (host).

`host/install.sh` also installs or refreshes the Claude Code skill (`skills/omarig` → copy in
`~/.claude/skills/omarig` with `.omarig-skill`: version and a hash of the installed files). It
replaces the copy silently only if it still matches that hash. `omarig self-update` =
(after switching a release-tag checkout to `main`) `git pull --ff-only` + `exec` of the
new `bin/omarig setup`.

`vm_ssh` runs as `agent` (normal path); `vm_admin` runs as Lima's default user with sudo and is
only for provisioning and checks that need root.

## Users and paths in the VM

| Path | Owner | What |
|---|---|---|
| `/opt/omarig/vm/` | root | provisioning scripts, helpers, `vm.env` (replaced on every setup) |
| `/etc/omarig/firewall.nft` | root | nftables table `inet omarig` |
| `/home/agent/.openrig` | agent | OpenRig state (DB, transcripts, queue) |
| `/home/agent/work/<repo>` | agent | project clones from `rigs.yaml` |
| `/home/agent/rigs` | agent | team rigs checkout (`rigs pull`) |
| `~/.local/state/omarig/rigs-dev.git` | agent | bare repo that `rigs push` pushes into (branch `dev`) |
| `~/.config/omarig/claude.env` | agent, 0600 | `CLAUDE_CODE_OAUTH_TOKEN` from `login --token` |
| `~/.config/omarig/forges` | agent | `<forge> <host>` lines from `forge-login` |
| `~/.config/omarig/secrets/<NAME>` | agent, 0600 (directory 0700) | one value per file from `secret set`, without a newline; read with `omarig-vm secret-get` |
| `~/.local/state/omarig/open-requests` | agent | `<seat> rw\|ro` lines for the bridge (capped at 64 KiB) |
| `~/.local/state/omarig/cmux-surfaces.json` | agent | the cmux stand-in's fake workspace/surface handles |

systemd user units of `agent`: `openrig-daemon` (enabled, started by `omarig login`),
`herdr-server`, `omarig-herdr-watch`. System unit: `omarig-firewall`.

## Paths on the host

| Path | What |
|---|---|
| `.state/<vm>.yaml`, `.state/<vm>.applied` | rendered template and last applied VM config (git-ignored) |
| `.state/<vm>.seat-compact-70` | empty; `setup` has looked at this VM's `SEAT_COMPACT_PERCENT` once (`setup::migrate_compact`), so a 40 set later stays (git-ignored) |
| `~/.config/omarig/ssh/<vm>.conf` | SSH config for `lima-<vm>` |
| `~/.local/state/omarig/bridge-<vm>.{pid,log}` | `omarig bridge` |
| `~/.local/state/omarig/cmux-<vm>.json` | workspace/surface handles with `OPEN_IN=cmux` |
| `~/.local/state/omarig/herdr-<vm>.json` | herdr-app space and tab ids of `omarig open` |
| `~/.config/omarig/vms/<vm>` | the checkout a VM belongs to (`claim_vm_name`); another checkout with the same VM stops in `setup` while it exists; the menu lists the other VMs from it (`lib/py/other_vms.py`); `self-update` names this checkout's other VMs from it; `self-destroy` removes it (`self_destroy::forget`) |
| `~/.config/omarig/vm-config/<vm>.env` | the settings of a VM other than the checkout's default one, chosen with `omarig --vm <vm>` (`config::choose`); read instead of `config.env`; written by `omarig vm add` (six settings, `vm_defaults.py`), deleted by `omarig vm remove` together with `~/.config/omarig/ssh/<vm>.conf` |

Environment variables omarig reads besides `config.env`: `XDG_STATE_HOME` (base of
`~/.local/state/omarig`), `LIMA_HOME` (Lima's instance directory, default `~/.lima`), `OMARIG_YES`
(answer prompts with yes), `OMARIG_CMUX_DEBUG` (VM side, see below). The one-line installer also
reads `OMARIG_DIR`, `OMARIG_REF` and `OMARIG_REPO`.

### Where data grows

Nothing here is pruned by omarig today:

| Where | Grows with |
|---|---|
| VM disk image (in `LIMA_HOME`) | everything in the VM, up to `VM_DISK`; sparse, so it takes host space only as it fills |
| `~/.openrig/` in the VM | OpenRig's database, transcripts, daemon log |
| systemd journal in the VM | the user units' logs (systemd's default limit) |
| `~/.local/state/omarig/rigs/<rig>` in the VM | one copy of the team rigs repo per rig started (`stage()`) |
| `~/.cache`, mise, pnpm and npm caches in the VM | tool installs and builds |
| `bridge-<vm>.log` on the host | every request the bridge handles or ignores |

Space in the VM: `omarig shell df -h /`.

## Web UI → host tabs

OpenRig's web UI opens terminals on the daemon's machine (the VM). OpenRig's herdr-app provider
requires herdr-app on that machine and is not used. What each UI element calls, and which VM-side
adapter receives it:

| UI element | API call | Provider in the VM | Recorded by |
|---|---|---|---|
| per-seat button ("Open in cmux", relabelled "Open in herdr" with `OPEN_IN=herdr`) | `POST /api/rigs/:rigId/nodes/:logicalId/open-cmux` | cmux only (hard-wired in OpenRig) | cmux stand-in |
| rig page → "Open in terminal" → "Open in herdr" | `POST /api/terminal/open {provider:"herdr", view}` | Herdr socket `~/.config/herdr/herdr.sock` | Herdr watcher |
| rig page → "Open in terminal" → "Open N in cmux" | `POST /api/terminal/open {provider:"cmux", view}` | cmux CLI | cmux stand-in |
| "Show terminal" (seat) | in-browser terminal | – | not involved |

Both providers are "alive" for OpenRig (`rig terminal status`), so the dialog offers both; OpenRig
prefers herdr. Whichever is chosen, the seat opens on the host in the app named by `OPEN_IN`.

```
web UI ─▶ daemon ─▶ cmux CLI ─────▶ vm/omarig-cmux ─────────┐
                └─▶ Herdr socket ─▶ herdr server ─▶ omarig-herdr-watch ─┤
                                                             ▼
                                   ~/.local/state/omarig/open-requests
                                                             │  ssh lima-<vm> tail -F (host-initiated)
                                                             ▼
                                   omarig bridge (host) ─▶ omarig open <seat> [--read-only]
```

- **cmux stand-in** (`~/.local/bin/cmux` → `/opt/omarig/vm/omarig-cmux`): implements only what
  OpenRig 0.7's `daemon/dist/adapters/cmux-transport.js` calls: `--help` (command list),
  `capabilities`, `current-workspace`, `list-workspaces`, `list-panels`, `new-surface`, `send`,
  `focus-panel`, `rpc workspace.create|workspace.close|workspace.list|surface.split|
  workspace.equalize_splits|pane.surfaces`. Reply shapes follow `adapters/cmux.js`
  (`created_surface_ref`, `workspace_ref`, …). The seat comes from the text OpenRig `send`s: a
  `tmux attach -t <seat>` or a tile command containing `'openrig-tile' '<seat>'`. A `focus-panel`
  within 3 s of a `send` is not a new request. The daemon detects cmux at start; provisioning calls
  `GET /api/adapters/cmux/status` to make it look again. To log every call to
  `~/.local/state/omarig/cmux-calls.log`, create `~/.local/state/omarig/cmux-calls.log.on` in the VM
  (`omarig shell touch ~/.local/state/omarig/cmux-calls.log.on`; remove it to stop). Outside the
  daemon, e.g. in tests, `OMARIG_CMUX_DEBUG=1` does the same.
- **Herdr watcher**: polls `herdr workspace list` / `pane list` every second, reads each pane's
  command with `herdr pane process-info --pane <id>` (same tile command), writes the requests and
  closes the workspace after 5 s. Closing is required: Herdr would otherwise only select the
  existing workspace on the next click. Workspaces without a recognisable seat (10 s) are left
  alone. Panes with only a plain shell (OpenRig pads its grid with them) are ignored. A read-only tile (`-r`/`--read-only` in the command) becomes an `ro` request. Runs as
  `omarig-herdr-watch.service`, which requires `herdr-server.service` (Herdr pinned via
  `HERDR_VERSION`).
- **Request file**: both adapters append `<seat> rw|ro` lines and truncate the file once it
  exceeds 64 KiB (nobody empties it while the bridge is off; `tail -F` follows the truncation).
- **Bridge** (`bridge::run` and `bridge::handle` in `lib/cmd/bridge.sh`): accepts only
  `^[A-Za-z0-9][A-Za-z0-9._-]*@[A-Za-z0-9][A-Za-z0-9._-]* (rw|ro)$` (≤ 200 chars), seats present in
  `rig ps --nodes --rig <rig>`, identical requests within 3 s once, at most 30 per minute. It
  re-connects every 5 s when SSH drops. `bridge::stop` kills the whole process tree (`bridge::kill_tree`).
  `bridge::start` (from `setup`, `up`, `login`) does nothing unless the app for `OPEN_IN` is
  installed (`herdr-app` or `cmux`). It runs in the background as `omarig bridge run`, an internal
  subcommand that `--help` doesn't list. After changing anything in `bin/` or `lib/`, restart the bridge.
- **`omarig open`**: herdr-app path reads state with `herdr-app ls` + `hc ls --json` (python3),
  one space per rig, one tab per seat, found by the ids in `~/.local/state/omarig/herdr-<vm>.json`
  (`open::kv_state`; keys `space:<rig>`, `tab:<seat>[:ro]`, `tab:all@<rig>[:ro]`), never by name. Labels:
  `space_name` (`<rig>@omarig`), `short_name` (the seat, 16 characters: the first 11 and the last 4)
  and `name_suffix` (`ro`, a non-default `VM_NAME`) in `lib/common.sh`. Each tab runs
  `omarig-vm attach <seat>` over SSH (below).
- **Seat status for herdr-app** (`omarig-vm attach`): runs `rig terminal attach` in its own pty and
  copies both ways (raw mode, window size on SIGWINCH). A thread reads the seat's
  `agentActivity.state` from the daemon every second (`rig status --json` for the port, then
  `GET /api/ps` for the rig id and `GET /api/rigs/<rigId>/nodes`) and maps `running`, `needs_input`,
  `idle` to OSC 7501 `working`, `blocked`, `idle`, with `app=<runtime>`. `EscapeTracker` holds a
  new sequence back while the output stands inside an escape sequence or a UTF-8 character. At
  the end it sends `state=clear`. Without a terminal on both ends it just runs the attach.
  A seat in `~/.local/state/omarig/herdr-seats/<rig>.json` (the seats `rigs.yaml`'s `seat_herdr_status`
  turns off; `rigs up` writes it from `manifest_herdr_status`, `herdr_seats_off` reads it and fails
  open) gets no thread and no sequence at all; `EscapeTracker.strip_bell` drops its BELs at ground.
  Tabs whose attach ended (dead, or back at herdr-app's host shell, see gotchas) are closed and recreated. `--panes` tabs are grids: `open::grid_tabs` (`lib/cmd/open-grid.sh`) cuts the seats into tabs of `OPEN_PANES_PER_TAB`, and each tab is built rows first, with `pane.split`: the first split targets the pane id that `herdr-app ls` lists for the terminal that `space.new`/`tab.new` return, later ones the pane id that `pane.split` returns (every split 50:50; herdr-app's `defaults/AGENTS.md`). `OPEN_IN=cmux` path: `open::cmux_open`, same cmux commands as above but on the host.

## Web UI labels (`omarig-vm ui-labels`)

With `OPEN_IN=herdr`, provisioning rewrites strings in OpenRig's built bundle
`<package dir>/ui/dist/assets/index-*.js`, the package directory from `pnpm ls -g --depth=0 --json`
(`openrig_package_dir()`): the texts in `UI_TEXTS` (button labels,
tooltips, error texts, and cmux's tool name `label:"CMUX"`, which is also the icon's tooltip) and
the cmux icon (regex `UI_ICON_RE` on the tool-icon component) → an `<img>` with the Herdr logo as
a data URI. The logo comes from the pinned Herdr release, checksum-verified in
`provision-user.sh`. The daemon serves the file as is; browsers may need a hard reload.
The patched file starts with `/*omarig-ui-labels*/`; the original is kept as
`index-*.js.omarig-orig` and is always the source. A bundle without the marker (OpenRig update) is
taken as the new original. Missing strings print a note and are skipped; `omarig doctor` notes when
the marker is missing.

## The host's queries to the VM (`omarig-vm --api N …`)

`status --short`, the menu's pickers, `open <rig>` and doctor's Rigs section ask the VM's helper
instead of sending Python snippets along: `rig-count`, `rig-list`, `seat-names <rig>` and
`rig-status` (`vm/omarig-vm`). Each runs `rig` itself and prints only lines of a fixed shape
(`seat-names`: one name per line, left to the host's check so `open` can count what it skips); the
host checks every line again (A10, A11, A21, A22). The host calls them through `vm_helper`
(`lib/common.sh`), which passes `--api VM_HELPER_API` (`lib/constants.sh`) first. The helper
compares it with its own `HOST_API`: another number exits 78, and a helper from before the queries
answers `--api` with its usage and exit 2. `vm_lines` keeps ssh's exit status in
`VM_LINES_STATUS`, so `vm_helper` tells both apart from a failed query (1, 3), no helper (127) and
an unreachable VM (255). Both mean that `omarig setup` hasn't run since the last update; omarig
says so (`VM_HELPER_STALE`) and doesn't run it itself. `status --short` prints `"rigs":null`
instead, and nothing else. Raise both numbers in the commit that changes one of the output
formats; `tests/vm-helper.sh` keeps them equal and pins each format.

## OpenRig internals omarig relies on

Re-check these after every OpenRig upgrade (`docs/dev/testing.md`):

| What | Where in `@openrig/cli` | Used by |
|---|---|---|
| cmux CLI commands and reply keys | `daemon/dist/adapters/cmux-transport.js`, `adapters/cmux.js`, `domain/node-cmux-service.js`, `domain/cmux-layout-service.js` | `omarig-cmux`, `open::cmux_open` |
| Tile command contains `'openrig-tile' '<seat>'` | `daemon/dist/domain/terminal/earlier-tile-attach.js` | stand-in, watcher |
| Herdr socket `~/.config/herdr/herdr.sock`, qualified Herdr version | `daemon/dist/domain/terminal/herdr-transport.js`, `daemon/docs/reference/terminal-sessions.md` | `HERDR_VERSION`, `herdr-server.service` |
| UI strings `"Open in cmux"`, `label:"CMUX"` etc. | `ui/dist/assets/index-*.js` | `ui-labels` |
| `ensureServerDefaults` sets tmux `set-clipboard on` at the first fresh seat after a daemon start, with no setting to turn it off (if one comes, `vm/omarig-tmux.conf` can go) | `daemon/dist/domain/tmux-option-defaults.js` | `vm/omarig-tmux.conf`, `doctor::isolation_clipboard` (A43) |
| `ui.enabled`, `recovery.provider_auth_env_allowlist`, `policies.claude_compaction.enabled` and `.threshold_percent` (integer 1–100) config keys; the compaction keys are read on every context sample | `rig config get`; `dist/config-store.js`, `daemon/dist/domain/user-settings/settings-store.js` (`resolveClaudeCompactionPolicy`) | `provision-user.sh` |
| `rig ps --json` (a list: `name`, `status`, `runningCount`, `nodeCount`); `rig ps --nodes --rig <rig> --json --fields canonicalSessionName` (`entries[].canonicalSessionName`) | `dist/commands/ps.js` | `omarig-vm rig-count`, `rig-list`, `rig-status`, `seat-names` |
| `rig ps --nodes -A --json --fields logicalId,canonicalSessionName,runtime,contextUsage` (`-A`: outside a seat, e.g. over SSH, `rig ps --nodes` without `-A` or `--rig` is refused; `entries[]`, `contextUsage.availability`, `.usedPercentage`, `.fresh`); `rig seat status <seat> --json` (`terminalPolicy.rules.{peer,openrig}.compaction`: `allow`, `deny`, `named helpers only`) | `dist/commands/ps.js`, `daemon/dist/domain/terminal-policy.js` | `omarig-vm compact-check` |
| `rig ps --nodes -A --json --fields logicalId,canonicalSessionName,runtime,lifecycleState,resumeCommand` (`resumeCommand` only as a non-empty string: OpenRig has a saved conversation) and `--fields canonicalSessionName,lifecycleState,identityVerdict` (`identityVerdict.verdict`: `verified` once bound; `lifecycleState` must be `running` or `attention_required` before anything is stopped: a seat whose Claude was quit gets `attention_required` within one 5 s identity sweep, from a `mismatch` verdict, see `computeVerdict` in `daemon/dist/domain/seat-identity-reconciler.js` and `deriveNodeLifecycleState` in `daemon/dist/domain/node-inventory.js`; the `pane` lines of `compact-check` use the same two states); `rig launch <rig> <logical id> --plan --json` (`snapshotSelection.snapshotId`, `.kind`, `.mode`; changes nothing), `rig seat stop <seat> --reason <text> --json` (ends the seat's tmux session; on a refusal `message` says why), `rig launch <rig> <logical id> [--snapshot-id <id>] --json` (`ok`, `launched[].logicalId`, `.status`: `resumed` when the conversation continues, `fresh` for a new one; up to 120 s; without `--snapshot-id` for an automatically selected `auto-periodic` snapshot, whose resume source OpenRig carries only then); the seats' tmux sessions on tmux's default server (the daemon runs outside tmux), one pane each (no server and no socket once the last session ended: `error connecting to <socket> (No such file or directory)`, tmux 3.4, measured), `pane_current_command` a shell after Claude quit (`bash`, `zsh`, `sh`, `fish`, `nu`, `dash`, `ksh`, `tcsh`, `csh`, maybe with a leading `-`) and Claude Code's version (e.g. `2.1.334`) or `claude` while it runs (measured) | `dist/commands/launch.js`, `daemon/dist/routes/sessions.js` (the single-node launch), `daemon/dist/domain/restore-orchestrator.js` (`launchNodeTargets`, `planNodeSubset`, `resumePeriodicCarry`), `rig seat stop --help`, `daemon/dist/domain/shell-classifier.js` (`SHELL_FOREGROUND_BASENAMES`, `isShellForeground`), `daemon/dist/adapters/tmux-server.js` (`tmuxServerArgs`, `tmuxAttachCommand`) | `omarig-vm resume-seat`, the `pane` lines of `compact-check` |
| `rig ps --nodes -A --json --fields logicalId,canonicalSessionName,runtime,lifecycleState,agentActivity,inProgressWorkCount,needsAttention,model,resumeCommand` (`agentActivity.state`: `idle` at the prompt, `running`, `unknown`, maybe `needs_input` as for `/api/rigs/:rigId/nodes`; any other value counts as busy; `inProgressWorkCount`: the seat's queue rows in progress; `needsAttention`: a pending input request; `model`: what OpenRig passes to `claude --model`, missing when none is set), then the A33 steps per seat with `--reason "omarig restart"`. The Claude Code version comes from `/proc/<pid>/exe` of the Claude process below the seat's pane (`tmux list-panes -a -F '#{session_name} #{pane_pid} #{pane_current_command}'`): the native installer keeps each version at `~/.local/share/claude/versions/<version>`, and the link pointed there in every Claude pane measured, also where `pane_current_command` was `claude` or `node` | `dist/commands/ps.js`, `daemon/docs/reference/agent-state-taxonomy.md`, `daemon/dist/domain/node-inventory.js`; the exe path measured with Claude Code 2.1 | `omarig-vm restart-status`, `restart-seat` (`omarig restart`) |
| A member's `model` reaches `claude --model` unchanged, as a free string (an alias like `opus` too), at every start and resume: `member.model ?? profile.preferences.model ?? spec.defaults.model` | `daemon/dist/domain/profile-resolver.js`, `daemon/dist/adapters/claude-code-adapter.js` (`modelArg`), `daemon/docs/reference/rig-spec.md` (`model`) | the template's `model: opus`, README "Models" |
| `GET /api/ps` (`name`, `rigId`), `GET /api/rigs/:rigId/nodes` (`canonicalSessionName`, `runtime`, `agentActivity.state`: `running`, `needs_input`, `idle`, `unknown`), the port in `rig status --json` | `dist/commands/ps.js` (`ALLOWED_AGENT_ACTIVITY_STATES`), `daemon/docs/reference/daemon-http-clients.md`, `agent-state-taxonomy.md` | `omarig-vm attach` |
