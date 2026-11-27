# Gotchas

Pitfalls that were hit and verified while building omarig. Check here before debugging from scratch.

## Lima and networking

- **`192.168.5.2` in the VM is the host's `127.0.0.1`** (`host.lima.internal`, user-mode network).
  Inbound SSH and port forwards also arrive from `192.168.5.2`, and Lima DNATs the DNS address
  `192.168.5.3:53` to `192.168.5.2`. The firewall therefore needs, in this order:
  `ct state established,related accept`, `ct original ip daddr 192.168.5.3 accept`, then the
  reject for new connections to `192.168.5.2`. Without the first rule SSH replies are dropped and
  `setup` hangs; without the second, DNS breaks.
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
- **npm 11 still runs every dependency's install scripts.** `--allow-scripts=@openrig/cli` (in
  `provision-user.sh`) only marks OpenRig's postinstall as reviewed; other packages' scripts run
  with a notice unless `--strict-allow-scripts` is set (npm 11.19, `npm help config`). Planned:
  installing OpenRig with pnpm, which blocks dependency scripts unless they are allowed.
- **`CLAUDE_CODE_OAUTH_TOKEN` reaches seats only if it is on
  `recovery.provider_auth_env_allowlist`.** Never put tokens into a rig spec's `env:` (it ends up
  in the DB, snapshots and exports).
- **OpenRig detects cmux only at daemon start** (`cmuxAdapter.connect()`);
  `GET /api/adapters/cmux/status` re-probes without a restart.
- **The per-seat UI button is cmux-only**, and the "Open in terminal" button is only rendered on
  the rig page at ≥ 1024 px width for a local host selection.
- **Repeated `rig terminal open --provider herdr` selects an existing workspace** with the same
  plan instead of creating one; the watcher closes workspaces for that reason.
- **OpenRig writes an untracked `CLAUDE.md` into seat working directories.**

## Herdr

- **Herdr < 0.9 can't attach to a 0.9 server** (`herdr --remote` needs endpoint generation 1) and
  offers to replace the remote server. Don't use a host Herdr against the VM's server.
- **`herdr --remote` skips mise shims** when looking for the remote binary.
- The Herdr server must be running before OpenRig's `herdr` provider is "alive"; OpenRig never
  starts it.
- **herdr-app runs a tab's argv as `zsh -ic '"$@"; exec "$0" -i'`.** When the command ends (detach,
  VM stopped), a host shell stays in the tab and the terminal is still "live". Whatever modes the
  seat left on stay on too: with mouse reporting on, every click shows up as text in that shell.
  `attach_argv` resets the modes after ssh, and `herdr_state` counts a tab as live only while its
  foreground process (`hc get <t>` → `foreground.argv`) still contains `omarig-vm attach`. `agent`
  in `hc ls --json` names the wrapper shell, not what runs in it.
- **A seat's Claude Code never reports its status to herdr-app by itself.** Claude Code sends OSC
  7501 (`state=working|idle|blocked`) only when the terminal answered its `OSC 7501 ; ?` probe at
  start. A seat starts in tmux, long before anyone attaches, and tmux doesn't answer, so herdr-app
  never hears a status and never shows its notices. `omarig-vm attach` adds the status from the
  OpenRig daemon instead. Don't switch on tmux's `allow-passthrough` for it: every seat could then
  send any sequence to the host terminal (A25 in `docs/security.md`).
- **herdr-app drops empty strings from `argv`.** Pass optional arguments only when set.

## SSH and shell

- **`ssh` swallows stdin.** Commands in loops or before `read` need `</dev/null` (this once made
  `omarig self-destroy` silently skip its prompt).
- **Non-login SSH commands read `~/.bashrc` only up to Ubuntu's interactive check**; the PATH
  block therefore sits at the very top of the agent's `.bashrc`.
- **Don't edit `bin/omarig` while `omarig bridge run` is running.** Bash reads scripts
  incrementally, so the running bridge executes garbage. Restart it after edits:
  `omarig bridge stop && omarig bridge start`.
- **`pkill -f <pattern>` can kill the shell that runs it** when the pattern is in its own command
  line.
- **shellcheck file-level directives must come before the first command**; quote `herdr-app "do"`
  (`do` is a keyword).
- **Any comment that starts with `# shellcheck ` is parsed as a directive**, even prose like
  `# shellcheck (for tests)` or `# shellcheck_sha256 …`. It fails with SC1073 and hides every
  other finding in that file (and SC1094 in the files that source it). Start such comments
  differently (`# ShellCheck …`).
- **pacman on an outdated system fails with 404s** (Omarchy's single mirror skips after a few
  errors). Detect it before installing: `pacman -Sp --needed <pkgs>` prints the URLs, a HEAD
  request shows 404 (`pacman_check` in `host/install.sh`).
- **Avoid `A && B || C`** (shellcheck SC2015); use if/else.
- **Apostrophes inside `${VAR:?message}`** break the parse in some contexts; keep messages plain.
