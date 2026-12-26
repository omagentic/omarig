# Gotchas

Pitfalls that were hit and verified while building omarig. Check here before debugging from scratch.

## Lima and networking

- **`192.168.5.2` in the VM is the host's `127.0.0.1`** (`host.lima.internal`, user-mode network).
  Inbound SSH and port forwards also arrive from `192.168.5.2`, and Lima DNATs the DNS address
  `192.168.5.3:53` to `192.168.5.2`. The firewall therefore needs, in this order:
  `ct state established,related accept`, `oifname "lo" accept`,
  `ct original ip daddr 192.168.5.3 accept`, port 53 (UDP and TCP) of `192.168.5.2` (vz only, below),
  the reject for new connections to `192.168.5.2`,
  the ICMPv6 neighbour discovery accept, the exception sets, then the private-range rejects.
  Without the first rule SSH replies are dropped and `setup` hangs; without `lo`, traffic to the
  VM's own `192.168.5.x` address hits the `192.168.0.0/16` reject; without the DNS rule, DNS
  breaks; the host loopback reject sits above the exceptions so `192.168.0.0/16` as an exception
  can't open it; without neighbour discovery (`fe80::` destinations) IPv6 fails at random.
  `tests/smoke.sh` checks this order.
- **On vz (macOS), DNS goes straight to `192.168.5.2`; on QEMU it doesn't.** Lima picks the VM's
  resolver by VM type (v2.3.0, our pin, `pkg/cidata/cidata.go`): on vz without a usernet network
  it is the gateway `192.168.5.2`, otherwise `192.168.5.3`, and `boot.Linux/09-host-dns-setup.sh`
  adds the DNAT `192.168.5.3:53` → `192.168.5.2` only for QEMU's host resolver. So on vz there is
  no DNAT, `resolvectl dns` in the VM names `192.168.5.2`, the `192.168.5.3` rule never matches,
  and without a port 53 accept every name lookup hits the host loopback reject. On vz, port 53 of
  `192.168.5.2` is answered by the network stack itself (gvisor-tap-vsock v0.9.0,
  `pkg/virtualnetwork/services.go`, DNS on the gateway; read in the source, not run). On QEMU,
  `192.168.5.2:53` is the host's own `127.0.0.1:53` (dnsmasq, unbound, …), so the accept would
  open a host service there. `vm/omarig-firewall.nft` therefore marks the rule `# @@VZ@@`, and
  `provision-system.sh` keeps those lines for `VM_TYPE=vz` (from `vm_type`, written to `vm.env`
  by `setup`) and drops them for QEMU, whose file stays exactly as it was before the rule.
  `tests/vm-helper.sh` renders both; `tests/smoke.sh` checks the order for both and that port 53
  is the only accept for `192.168.5.2` on vz and there is none on QEMU.
- **The host's loopback has an IPv6 address too: `fec0::2`.** QEMU's user-mode network gives the
  VM IPv6 in `fec0::/64` (an RA, default route via `fe80::2`), and slirp sends `fec0::2` to the
  host's `::1`, like `192.168.5.2` to `127.0.0.1`. An IPv4-only rule leaves it open; on a real host
  `[fec0::2]:22` reached the host's SSH server. `fec0::/10` isn't in `fc00::/7` or `fe80::/10`, so
  it needs its own reject. DNS still goes over IPv4 only (`resolvectl dns`).
- **Check a rendered firewall file with `nft -c -f` before installing it.** The unit loads
  `/etc/omarig/firewall.nft` at boot; if nft refuses the file, the VM boots with no firewall at
  all. `provision-system.sh` keeps the old file and the loaded table when the check fails.
- **A comment inside an nft block runs to the end of the line,** closing braces included. The
  exception placeholders (`# @@ALLOW4@@`) therefore sit on their own line in each set.
- **Locked out by a firewall rule?** `limactl stop <vm>`, add a temporary Lima `provision` script
  (`mode: system`) that runs `nft delete table inet omarig` with
  `limactl edit <vm> --set '.provision += [{"mode":"system","script":"#!/bin/sh\n# omarig recovery\nnft delete table inet omarig || true"}]'`,
  start the VM, fix the rule, then remove the script again with
  `--set 'del(.provision[] | select(.script | test("omarig recovery")))'`.
- **`limactl edit --set` only works while the VM is stopped.**
- **Port forwarding is first-match.** The UI forward must come before the two `ignore` rules.
- **Host port clash:** an OpenRig daemon on the host already listens on `127.0.0.1:7433`, so the
  host side uses `UI_HOST_PORT=17433`. `doctor` checks who owns the host port.
- **Lima's bundled templates mount the home directory** (`template:_default/mounts`); the
  template therefore has no `base:`.

## OpenRig

- **The web UI is off by default** (`ui.enabled=false`, 404 otherwise); changing it needs a daemon
  restart. omarig sets it from `UI_PORT_FORWARD`.
- **`rig daemon status` exits 0 even when the daemon is stopped.** Use `rig ps --json` as the
  liveness check (`VM_DAEMON_CHECK`).
- **The kernel shows `auth_blocked` until Claude Code is signed in**; the daemon unit is only
  enabled by provisioning and started by `omarig login`.
- **OpenRig is installed with pnpm** (`provision-user.sh`; pnpm 12.29.0, OpenRig 0.7.13):
  - `pnpm add -g --allow-build=@openrig/cli` lets only OpenRig's own `postinstall` run ("1
    dependency was built"); nothing else needs an approval.
  - `pnpm add -g`, `pnpm root -g` and `pnpm bin -g` fail with `ERR_PNPM_GLOBAL_BIN_DIR_NOT_IN_PATH`
    while pnpm's bin directory isn't on the PATH (measured; pnpm's docs don't say so). omarig sets
    `global-bin-dir` to `~/.local/bin` (`pnpm config set --global`, written to
    `~/.config/pnpm/config.yaml`), which is on every PATH.
  - `pnpm root -g` prints pnpm's global store (`…/pnpm/global/v11`), **not** a `node_modules`
    directory; the package sits below a hash that changes with every install. Ask
    `pnpm ls -g --depth=0 --json` instead: it prints a **list**,
    `[{"dependencies": {"@openrig/cli": {"version": …, "path": <package dir>}}}]`, with
    `"dependencies": {}` when nothing is installed.
  - Every install prints "1 peer dependency has issues: `@hono/node-server`" (`@hono/node-ws`
    1.3.2 wants `^2.1.6`). The npm copy had the same pair and npm just didn't say so; it is
    harmless, and adding packages to silence it would change OpenRig.
  - `pnpm remove -g` doesn't see a package npm installed (`ERR_PNPM_GLOBAL_PKG_NOT_FOUND`); the
    migration removes the old npm copy with `npm uninstall -g`, which leaves the empty
    `lib/node_modules/@openrig` folder in mise's Node behind.
  - `pmOnFail` (default `download`) makes pnpm download and run the version a project names in
    `packageManager`. Measured with pnpm 12.29.0: the global config (`pm-on-fail ignore`, written
    as `pmOnFail: ignore`) loses to a project's `pnpm-workspace.yaml` (which needs a `packages:`
    list, or pnpm stops with "packages field missing"); `pnpm_config_pm_on_fail` in the
    environment wins over both. A project's `.npmrc` can't set it back.
  - pnpm's release archive holds the `pnpm` binary and `dist/` at its root; a symlink to the
    binary works (`--version` follows it).
- **`CLAUDE_CODE_OAUTH_TOKEN` reaches seats only if it is on
  `recovery.provider_auth_env_allowlist`.** Never put tokens into a rig spec's `env:` (it ends up
  in the DB, snapshots and exports).
- **OpenRig detects cmux only at daemon start** (`cmuxAdapter.connect()`);
  `GET /api/adapters/cmux/status` re-probes without a restart.
- **The per-seat UI button is cmux-only**, and the "Open in terminal" button is only rendered on
  the rig page at ≥ 1024 px width for a local host selection.
- **Repeated `rig terminal open --provider herdr` selects an existing workspace** with the same
  plan instead of creating one; the watcher closes workspaces for that reason.
- **OpenRig writes an untracked `CLAUDE.md` into seat working directories.** In a project repo
  `rigs up` keeps it out of commits through `.git/info/exclude` (`/CLAUDE.md`, and `/<dir>/CLAUDE.md`
  for a seat that starts inside the repo); a repo that tracks its own `CLAUDE.md` gets OpenRig's block
  in that file, which an exclude can't stop. A linked worktree shares `info/exclude` with its main
  repo (git's rule, `git rev-parse --git-path info/exclude`), so the main repo gets the line too.
- **Which instruction files Claude Code loads** (2.1.332, own tests under the home directory, and
  <https://code.claude.com/docs/en/memory.md>): every `CLAUDE.md` above the working directory at start;
  one in a directory below it only once Claude reads a file there; never one in a sibling directory,
  even after reading a file in it. An `@AGENTS.md` import from outside the working directory is an
  "external import" that needs an approval, so an unattended seat doesn't expand it. An `AGENTS.md`
  isn't read once a `CLAUDE.md` exists in or above the working directory. So the team rules reach a
  seat as an OpenRig startup file, not as an import (docs/team-layout.md).
- **Test instruction files under the home directory, not `/tmp`:** in a tree under `/tmp` Claude Code
  loaded no `CLAUDE.md` at all; the same tree under `$HOME` worked (no explanation found).
- **Codex reads `AGENTS.md` only from the git root down to its working directory**, and only the working
  directory's when it finds no git root (<https://learn.chatgpt.com/docs/agent-configuration/agents-md>,
  from the docs, not run). A seat folder isn't a repo, so a Codex seat there reads no file in the team
  home; it gets the rules as an OpenRig startup file, like the culture.
- **A narrow attached tmux client makes new seats narrow, and OpenRig then doesn't see them become
  ready.** New tmux sessions in the VM took the width of the narrowest attached client: `28x48` with
  a 28-column client, `80x24` with none. Claude Code's interface wraps at that width, and OpenRig
  ends every seat with `Readiness timeout after 30s — harness did not become interactive`.
  `omarig open <rig> --panes` builds such clients: each split halves the pane split last, so four
  seats in a 256-column tab were 125, 60, 28 and 28 columns wide. `omarig rigs up --example` took
  10 to 12 s without a narrow client, 121 s and exit 1 with a 28-column one, and 12 s again after
  that tab was closed. CPU (66 to 96 % idle), RAM (no swap) and the number of running seats were not
  the cause. Whether the wrapping is what breaks the readiness check wasn't traced, the width was
  the only difference between the passing and the failing run. Close the narrow tab, or open the
  rig without `--panes`. A tmux option in the VM (`window-size manual`) was tried once and the
  result was inconclusive.
  Since OMARIG-37, `--panes` builds a grid instead: `OPEN_PANES_COLUMNS` panes side by side (2 by
  default, so no pane is narrower than half the tab) and at most `OPEN_PANES_PER_TAB` per tab (more
  seats go into `all-2`, ...). An `all` tab built before that keeps its old layout until it is closed.
- **`rig up` gives up after 120 s, while the rig may still be starting.** The OpenRig CLI's
  `LONG_RUNNING_UP_TIMEOUT_MS` is a fixed 120_000 (`dist/commands/up.js` and `start.js`, 0.7.13;
  no flag or environment variable found). Seats start one after the other, so four seats that each
  wait out the 30 s readiness window pass it. The CLI says the operation "may STILL BE IN PROGRESS";
  in the failing runs the rig was gone again after a few seconds, and omarig then says `not fully
  started`. Why the rig disappears wasn't traced.
- **A folder Claude Code hasn't seen asks "Is this a project you created or one you trust?", and an
  unattended seat stops there.** Seen with `rig seat set-cwd` to a new folder followed by
  `rig handover <seat> --source rebuild`: `Handover failed at step "start_agent": … Claude is
  waiting for workspace trust approval`, the old occupant already ended, the pane left with a shell,
  the seat's registration unchanged. A second handover into the folder it came from worked, with
  the address and a pending queue item kept. On a fresh VM, `rigs up --example` met the same
  question at one seat of four.

## Herdr

- **Herdr < 0.9 can't attach to a 0.9 server** (`herdr --remote` needs endpoint generation 1) and
  offers to replace the remote server. Don't use a host Herdr against the VM's server.
- **`herdr --remote` skips mise shims** when looking for the remote binary.
- The Herdr server must be running before OpenRig's `herdr` provider is "alive"; OpenRig never
  starts it.
- **herdr-app runs a tab's argv as `zsh -ic '"$@"; exec "$0" -i'`.** When the command ends (detach,
  VM stopped), a host shell stays in the tab and the terminal is still "live". Whatever modes the
  seat left on stay on too: with mouse reporting on, every click shows up as text in that shell.
  `open::attach_argv` resets the modes after ssh, and `open::herdr_state` counts a tab as live only while its
  foreground process (`hc get <t>` → `foreground.argv`) still contains `omarig-vm attach`. `agent`
  in `hc ls --json` names the wrapper shell, not what runs in it.
- **A seat's Claude Code never reports its status to herdr-app by itself.** Claude Code sends OSC
  7501 (`state=working|idle|blocked`) only when the terminal answered its `OSC 7501 ; ?` probe at
  start. A seat starts in tmux, long before anyone attaches, and tmux doesn't answer, so herdr-app
  never hears a status and never shows its notices. `omarig-vm attach` adds the status from the
  OpenRig daemon instead. Don't switch on tmux's `allow-passthrough` for it: every seat could then
  send any sequence to the host terminal (A25 in `docs/security.md`).
- **herdr-app's sound follows the status; it has no mute per terminal.** `Model::alert` turns a
  changed 7501 state into "needs you" or "finished", and `fn alert` plays the sound for it when
  `settings.sounds.enabled` is on, for every terminal alike (herdr-app 0.1.21: `src/model.rs`,
  `src/window.rs`; the `app` value only picks the name and icon). So a seat can only be quiet with
  its status off (`seat_herdr_status`). herdr-app 0.1.21's source has no handling of BEL (0x07);
  whether a bell sounds there is unverified, and `attach` drops it for an off seat anyway. Herdr's
  own `[ui.sound]` settings are for its TUI in the VM; herdr-app doesn't read them.
- **herdr-app drops empty strings from `argv`.** Pass optional arguments only when set.

## SSH and shell

- **`mux_client_request_session: session request failed: Session open refused by peer` and
  `ControlSocket … already exists, disabling multiplexing`** mean the shared connection is out of
  sessions: every command and seat tab is one session on it, and sshd allows `MaxSessions` per
  connection (10 by default). ssh then opens a connection of its own, so the command still works.
  omarig sets 100 (`/etc/ssh/sshd_config.d/10-omarig.conf`); check it in the VM with
  `sudo sshd -T | grep -i maxsessions`. A connection that was open before keeps its old limit
  until it ends (doctor compares its age with the drop-in's), and `ssh -O exit` on it closes every
  open seat tab: end it with `omarig down && omarig up` instead. `sshd -T` reads the files, not
  what a running connection got, and ignores `Match` blocks.
- **Test an sshd config with `sshd -t` before reloading.** A config sshd refuses locks omarig and
  `limactl shell` out of the VM; a reload keeps the connections that are open. If the reload
  itself fails, setup takes the drop-in back, so the next run sees a change and tries again. Recovery as for a
  firewall lockout (see "Locked out by a firewall rule?" above), with a provision script that runs
  `rm -f /etc/ssh/sshd_config.d/10-omarig.conf`.

- **`ssh` swallows stdin.** Commands in loops or before `read` need `</dev/null` (this once made
  `omarig self-destroy` silently skip its prompt).
- **Non-login SSH commands read `~/.bashrc` only up to Ubuntu's interactive check**; the PATH
  block therefore sits at the very top of the agent's `.bashrc`.
- **Restart the bridge after editing `bin/` or `lib/`.** Bash reads `bin/omarig` incrementally,
  so editing it under a running `omarig bridge run` executes garbage; the modules in `lib/` are
  read whole when it starts, so the running bridge keeps their old code. Restart it after edits:
  `omarig bridge stop && omarig bridge start`.
- **`pkill -f <pattern>` can kill the shell that runs it** when the pattern is in its own command
  line.
- **shellcheck file-level directives must come before the first command**; quote `herdr-app "do"`
  (`do` is a keyword).
- **Any comment that starts with `# shellcheck ` is parsed as a directive**, even prose like
  `# shellcheck (for tests)` or `# shellcheck_sha256 …`. It fails with SC1073 and hides every
  other finding in that file (and SC1094 in the files that source it). Start such comments
  differently (`# ShellCheck …`).
- **macOS `lsof` ends with status 1 when nothing listens on the port.** Under
  `set -euo pipefail`, `owner=$(lsof … | awk …)` then ends the script without a message, in the
  common case of a free port (`setup`'s check of `UI_HOST_PORT`, `doctor`). End such a pipeline
  in `|| true`, as `host_port_owner` does; `tests/cli.sh` covers it with stubbed `uname` and
  `lsof`. Linux's `ss` ends with 0 either way.
- **BSD sed (macOS) has no one-line append.** `3a text` is a GNU extension; BSD sed stops with
  `command a expects \ followed by text`. Use `a\`, a newline, then the text, and escape a
  leading blank (`\ `), which BSD sed would strip otherwise (POSIX `sed`; `tests/smoke.sh`'s lint
  fixtures).
- **pacman on an outdated system fails with 404s** (Omarchy's single mirror skips after a few
  errors). Detect it before installing: `pacman -Sp --needed <pkgs>` prints the URLs, a HEAD
  request shows 404 (`pacman_check` in `host/install.sh`).
- **Avoid `A && B || C`** (shellcheck SC2015); use if/else.
- **Apostrophes inside `${VAR:?message}`** break the parse in some contexts; keep messages plain.
- **Claude's allow rules for a path outside the working directory need `//`.** `Read(//home/…/**)` works;
  `Read(/home/…/**)` is project-relative and refused (verified, Claude Code 2.1.332). `vm_shared_dirs` uses `//`.
- **`blockReadsOutsideWorkingDirectories`** in Claude Code's settings refuses reads outside the working
  directory even with an allow rule. Rules can't fix that; the setting is not omarig's to change.
- **`rig seat set-permissions --rules` replaces the seat's recorded rules**, so omarig sends the seat's own
  rules with the shared ones. Rules edited by hand on the seat are lost when the list changes.
- **`rig seat set-permissions` needs `--operator <address>` outside a managed seat** (OpenRig 0.7.13):
  without a seat session the daemon refuses with "Sender identity is required" (`daemon/dist/routes/seat.js`,
  `setPermissionsHandler`). omarig passes `--operator omarig`.
- **A rig's `rig seat set-permissions` applies at the next launch or resume**, never to the running process.
