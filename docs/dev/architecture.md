# Architecture of the host CLI

How `bin/omarig` is put together: where a command's code lives, what it calls, which language
does what, and how to add a command. For contributors and coding agents; `docs/dev/internals.md`
explains what happens at run time (provisioning, the bridge, OpenRig).

## The pieces

```
bin/omarig            finds its checkout, sources the three below, dispatches in main (one case)
lib/common.sh         shared helpers, unprefixed: config (load_config, config::*), VM and SSH
                      (vm_ssh, vm_lines, vm_helper, vm_command), output (info, warn, die,
                      strip_ctl), checks (valid_seat, have_python3); the version pins
lib/constants.sh      every constant of the host CLI, readonly: limits, patterns, timeouts,
                      VM_HELPER_API
lib/cmd/<command>.sh  one module per command, <ns>::main last; a big one has parts
                      (<command>-<part>.sh)
lib/py/*.py           the host's Python: stdlib only, run as python3 -I
vm/omarig-vm          the VM-side helper (Python, root-owned in the VM); the host reaches it
                      over SSH
```

Two Claude Code skills come with the CLI, and no command calls them:

| Folder | What | Installed by |
|---|---|---|
| `skills/omarig/` | helps users with settings and commands | `host/install.sh`, after asking |
| `skills/omarig-host-test/` | tests the installed omarig on a real computer; its scripts are its own and use nothing from `lib/` | the user, who copies it |

`bin/omarig` sources `lib/common.sh`, `lib/constants.sh` and every `lib/cmd/*.sh`; a module only
defines functions. `omarig --help` is assembled by `help::usage` (`lib/cmd/help.sh`): the header
and the group headings there, each command's entry from its module's `<ns>::help`.

## Commands

| Command | Module (`lib/cmd/`) | What it uses besides `lib/common.sh` |
|---|---|---|
| `setup` | `setup.sh` | `host/install.sh`, `host/desktop.sh`, `bridge::start`, `write_setting` (the web-ui and diff questions of a new install); copies `vm/` into the VM and runs `vm/provision-*.sh` |
| `hotkey`, `bar-icon`, `desktop` | `desktop.sh` | `host/desktop.sh` |
| `menu` | `menu.sh`, `menu-view.sh`, `menu-pick.sh`, `menu-actions.sh`, `menu-vms.sh` | `omarig-vm rig-list`, `seat-names` (pickers only); one `limactl list` (no ssh) and `lib/py/other_vms.py` for the first page; runs the other commands through `bin/omarig --vm <vm>`, another VM's menu through `bin/omarig --vm <name>` (an old second checkout's through its own `bin/omarig`) |
| `up` | `up.sh` | `bridge::start` |
| `down` | `down.sh` | |
| `status` | `status.sh` | `omarig-vm rig-count` (`--short`), `rig status` and `rig ps` in the VM |
| `shell` | `shell.sh` | |
| `editor` | `editor.sh` | |
| `rig` | `rig.sh` | `rig` in the VM |
| `attach`, `dashboard` | `attach.sh` | `rig terminal attach` in the VM |
| `resume` | `resume.sh` | `omarig-vm resume-seat` |
| `restart` | `restart.sh`, `restart-load.sh`, `restart-wait.sh`, `restart-seats.sh`, `restart-report.sh` | `load_rigs` (`omarig-vm rig-list`), `omarig-vm restart-status`, `restart-seat` |
| `update-claude` | `update-claude.sh`, `restart*.sh` | `claude --version` and `vm/update-claude.sh` in the VM, `omarig-vm model-check` (`--check`), then as `restart` |
| `logs` | `logs.sh` | |
| `ui` | `ui.sh` | `addon_forward_state`: one `limactl list` and `lib/py/forward_state.py` (A5) |
| `diff` | `diff.sh` | nothing: it prints the link to the diff view (`omarig-vm diff-serve` in the VM, `vm/omarig-diffview.service`); no `ssh` or `limactl` |
| `put` | `put.sh` | `omarig-vm put` with the file on stdin, `lib/py/put_name.py`, `die_no_team` (`lib/common.sh`) |
| `login` | `login.sh` | `omarig-vm login-token`, `bridge::start` |
| `git-setup` | `git-setup.sh`, `git-setup-account.sh`, `git-setup-access.sh`, `git-setup-gitlab.sh` | `gh` on the host (GitHub), `forge-login.sh` (GitLab), `omarig-vm forge-login`, `forge-status` |
| `forge-login` | `forge-login.sh` | `omarig-vm forge-login`, `forge-status` |
| `git-token` | `git-token.sh` | |
| `secret` | `secret.sh` | `omarig-vm secret-set`, `secret-list`, `secret-remove` |
| `rigs` | `rigs.sh` | `omarig-vm rigs-pull`, `rigs-up`, `legacy-keys` (`rigs::legacy_keys`, the hint on old folder keys, which `setup` and `doctor` print too) |
| `open` | `open.sh`, `open-list.sh`, `open-herdr.sh`, `open-grid.sh`, `open-cmux.sh` | `omarig-vm rig-list` (the numbered list, through `load_rigs` in `lib/common.sh`, which `menu` uses too), `omarig-vm seat-names`, `omarig-vm attach` (in each tab); `lib/py/kv_state.py`, `herdr_state.py`, `cmux_ref.py` |
| `bridge` | `bridge.sh` | `lib/py/seat_known.py`, `omarig open` |
| `doctor` | `doctor.sh`, `doctor-isolation.sh`, `doctor-net.sh`, `doctor-ssh.sh`, `doctor-openrig.sh`, `doctor-signin.sh`, `doctor-seats.sh` | `omarig-vm rig-status`, `secret-check`, `compact-check` (with its `pane` lines), `firewall-allow`, `auth-check`, `forge-status`; `limactl list` (the port rules) and `lib/py/forward_state.py` through `addon_forward_state` (A5) |
| `ssh-config` | (`bin/omarig` prints it; its help entry is in `help.sh`) | |
| `self-update` | `self-update.sh` | `git` on the host, then `setup` for the chosen VM, which names the checkout's other VMs |
| `version` | `version.sh` | `git describe --tags` in the checkout, release tags (vX.Y.Z) only, nothing else |
| `self-destroy` | `self-destroy.sh` | |
| `uninstall` | `uninstall.sh`, `uninstall-plan.sh`, `uninstall-plan-host.sh` | `vm_status`, `self_destroy::unsaved` (the unsaved-work check), `bridge::stop`, `limactl delete --force`, `host/desktop.sh hotkey\|bar-icon remove`; dispatched in `bin/omarig` before `load_config`, so a broken settings file does not stop it |
| `config` | `config.sh` | `lib/py/config_edit.py` (`config set` checks and rewrites the line, A34); `write_setting` and `config::check_value` in `lib/common.sh`; no `ssh` or `limactl`, and it runs before `load_config` |
| `addon` | `addon.sh` | `lib/py/config_edit.py` (`addons`, the add-on table); `config::get` and `config::set` (A34, A5); `addon_forward_state`: one `limactl list` and `lib/py/forward_state.py` for the state (A5); no `ssh`, and it runs before `load_config` |
| `vm` | `vm.sh`, `vm-add.sh`, `vm-list.sh`, `vm-remove.sh` | `lib/py/vm_defaults.py` (`vm add`), `lib/py/vm_list.py` (`vm list`), one `limactl list`; `vm add` runs `bin/omarig --vm <name> setup` as a child, `vm remove` runs `self_destroy::run` |

`tests/smoke.sh` checks that every command in `omarig --help` has a row here.

## Names

- A module's functions carry its command's namespace, `-` as `_`: `doctor::main`,
  `git_setup::token`. The entry is `<ns>::main`, the last function of the module; the others
  follow in the order `main` calls them, level by level. A part without `<ns>::main` reads from
  its first function. A function name is defined once across `lib/`.
- `lib/common.sh`'s helpers keep plain names (`info`, `vm_ssh`; `docs/decisions.md`, "Shell
  style"); the steps of `load_config` are `config::read`, `config::defaults`, `config::validate`.
- Constants go into `lib/constants.sh`, `readonly` and UPPER_CASE. The version pins stay in
  `lib/common.sh`, because `host/install.sh` and `host/desktop.sh` read them without the rest.
- No function is over about 40 code lines, except the ones whose comment says why
  (`bin/omarig`'s `main`, `install.sh`'s `main`, `menu::table`).

## Bash or Python

New code keeps its flow and its calls in Bash and puts its logic (parsing, validation, data
structures) in Python, stdlib only. Where that Python runs depends on whose data it reads:

- **The VM's data** (OpenRig's JSON, files in the VM): in the VM, as a subcommand of
  `vm/omarig-vm`. The data is there, the helper is root-owned and reviewed, and the host needs no
  Python for it. The subcommand prints only lines of a fixed shape; the host checks every line
  again (`docs/security.md`, "Anything the host reads from the VM is untrusted").
- **The host's data** (state files, herdr-app's or cmux's answers): a file in `lib/py`, run as
  `python3 -I "${REPO_ROOT}/lib/py/<name>.py"`. It reads arguments or stdin, exits with its own
  status on bad input and prints no traceback; its docstring names its attack-pattern row.

No Python goes into a shell string any more (`python3 -c` with a program, or a program sent to the
VM). The only `python3 -c` left are the presence checks (`have_python3`, `host/install.sh`): they
test that a working Python exists.

Existing code moves only when tests secure the same behavior **and** Python gives that part a real
advantage; otherwise it is only split. The candidates are follow-up tickets.

### The API number

The host's code and the helper in the VM can be from different omarig versions: after a `git pull`
without `omarig setup`, a setup that stopped before it provisioned the VM, or a VM set up from
another checkout. The host's queries therefore pass
`--api VM_HELPER_API` (`lib/constants.sh`) first; `vm/omarig-vm` compares it with its `HOST_API`
and exits 78 when they differ. A helper from before the queries answers `--api` with its usage and
exit 2. `vm_helper` (`lib/common.sh`) maps both to one message, "The VM helper is out of date …
Run: omarig setup"; `status --short` prints `"rigs":null` instead. omarig reports this and never
runs `setup` itself.

Raise both numbers in the commit that changes the output format of one of these queries
(`rig-count`, `rig-list`, `seat-names`, `rig-status`, `legacy-keys`); a new query doesn't raise them: an older helper refuses it as a usage error, and the host treats that as no answer. `tests/vm-helper.sh` keeps them equal and
pins each format. The other subcommands (`rigs-up`, `secret-check`, …) take no number. A command that needs
a newer subcommand asks for it first: `require_git_access` (`lib/common.sh`) runs
`omarig-vm git-access --check` before `git-setup`, `git-token` or `forge-login` asks for a token, and an
old helper's exit 2 becomes "Run omarig setup first".

## Adding a command

1. A module `lib/cmd/<command>.sh`: `# shellcheck shell=bash`, a line on what it is for,
   `<ns>::main` last, and `<ns>::help` with the command's entry for `omarig --help`.
2. A line in `bin/omarig`'s `case`, and the entry under its group in `help::usage`.
3. The README cheatsheet, `skills/omarig/` (`references/commands.md`, the apply table in
   `SKILL.md`) and a row in the table above. In `skills/omarig-host-test/references/`, a step in
   `test-list.tsv` that names the module, or a line in `scope-map.tsv` that says it is not covered
   (`tests/smoke.sh` fails without one of them), and a row in `features.tsv` (it fails without it).
4. Cases in `tests/cli.sh`: what reaches the VM, every failure path it catches before acting.
5. If it reads anything from the VM: a row in `docs/security.md` → "Attack patterns", and the
   checks on the host.
6. If it needs logic on the VM's data: a subcommand of `vm/omarig-vm` with a fixed output shape,
   cases in `tests/vm-helper.sh`, and, if the host calls it with `--api`, a raise of
   `VM_HELPER_API` and `HOST_API` when a format changes.
7. If it needs logic on host data: a file in `lib/py` and its cases in `tests/py.sh`.
8. A section in `docs/decisions.md` if it brings in a technology.
