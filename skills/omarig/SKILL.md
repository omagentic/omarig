---
name: omarig
description: Use when the user mentions omarig, wants to configure, start, stop, check or troubleshoot their omarig VM, asks which omarig settings or commands exist, wants seats or rigs opened in herdr-app or cmux from omarig, wants a language or tool installed in the VM for the agents (e.g. "install Go in my omarig VM"), says the agents can't reach a server in their home or company network (an internal git server, a mirror), wants to create their first team ("Create my first omarig team rigs repo"), or wants to move an existing OpenRig setup (rigs on the host, ~/.openrig) or a rig that runs in the VM outside rigs.yaml into an omarig team rigs repository, or has just updated omarig and asks what to change in `config.env`, `rigs.yaml` or the team rigs repo (for example "Rename the old folder keys in my team rigs repo for omarig 0.4").
---

# omarig

omarig sets up agentic teams, isolated and ready to run: OpenRig inside a Lima VM, operated from the
host with the `omarig` command. It is built for software development first and works for other
kinds of work too, though its defaults are tuned for code. You act for the user: answer, change
configuration, run commands, migrate rigs. Reply in the user's language.

## Locate omarig first

```bash
OMARIG_BIN=$(command -v omarig)                       # missing → not installed (see README quick start)
OMARIG_ROOT=$(cd "$(dirname "$(readlink -f "$OMARIG_BIN")")/.." && pwd)
test -f "$OMARIG_ROOT/lib/common.sh"                  # else: ask the user where their omarig clone is
ls ~/.config/omarig/vms/ 2>/dev/null                  # every VM and (as file content) its checkout
```

**Several VMs:** one checkout runs them all. The default VM (`VM_NAME` in `config.env`) is
`omarig <command>`; any other VM `<vm>` is `omarig --vm <vm> <command>` (`--vm` only right after
`omarig`), with its settings in `~/.config/omarig/vm-config/<vm>.env` instead of `config.env`.
`omarig vm list` shows every VM of the host (state, port, where its settings are; read-only).
A new VM is `omarig vm add <vm> [--rigs-repo <url>]`: it writes that file with a free port and
a size that fits, runs `setup` (interactive, the user runs it) and names the next steps;
`omarig vm remove <vm>` deletes a VM and cleans it up completely (settings file and SSH config
too). A VM whose entry in `~/.config/omarig/vms` names another checkout is that checkout's: run
`<checkout>/bin/omarig`. When a request concerns "the VM" and more than one is listed, ask which
one before reading or changing anything. The user sees
all of them in `omarig menu` (section "Other VMs", key `V` opens another VM's menu).

Sources of truth, read them instead of answering from memory. Never read `README.md` or
`docs/security.md` as a whole: read only the section or the line the question needs, with the
command in the table. Read the smaller source first.

| Question | Read |
|---|---|
| Which settings exist, defaults, meaning | `$OMARIG_ROOT/config.example.env` (commented); then only the "Configuration" section: `sed -n '/^## Configuration/,/^## /p' "$OMARIG_ROOT/README.md"` |
| The user's current settings | `$OMARIG_ROOT/config.env` (git-ignored, may not exist yet) |
| Which commands and options exist | `omarig --help`; then only the "Commands (cheatsheet)" section: `sed -n '/^## Commands (cheatsheet)/,/^## /p' "$OMARIG_ROOT/README.md"` |
| Which omarig version is installed, what each version brought | `omarig version`; then only the matching section of `$OMARIG_ROOT/CHANGELOG.md`: `sed -n '/^## <version>/,/^## /p' "$OMARIG_ROOT/CHANGELOG.md"`, or `sed -n '/^## Unreleased/,/^## /p'` for what no release has yet |
| Security model, why something isn't allowed | only the matching section of `$OMARIG_ROOT/docs/security.md`: `sed -n '/^## Principles/,/^## /p' "$OMARIG_ROOT/docs/security.md"`, or `sed -n '/^## Known limits/,/^## /p' "$OMARIG_ROOT/docs/security.md"`, or `sed -n '/^## Threat model/,/^## /p' "$OMARIG_ROOT/docs/security.md"`; one attack pattern by its ID, e.g. `grep '^. A26 ' "$OMARIG_ROOT/docs/security.md"` (one row) |
| Something doesn't work (DNS on macOS, SSH hangs, sign-in, no access to the team repo, daemon reported as not running, a seat down or in a new conversation after setup, up or a VM restart) | only the "Troubleshooting" section: `sed -n '/^## Troubleshooting/,/^## /p' "$OMARIG_ROOT/README.md"` |
| Team rigs repo format | `$OMARIG_ROOT/templates/team-rigs/README.md` first, then only the "Team rigs repo" section: `sed -n '/^## Team rigs repo/,/^## /p' "$OMARIG_ROOT/README.md"`; the template is `$OMARIG_ROOT/templates/team-rigs/` |
| Team layout: `team_home`, `repo_dirs`, `repos`, `rig_agents_md_additional`, top-level or per rig | `$OMARIG_ROOT/docs/team-layout.md` |
| What to change after an update | `$OMARIG_ROOT/MIGRATIONS.md`, only the sections up to the installed version (`sed -n '/^## <version>/,/^## /p' "$OMARIG_ROOT/MIGRATIONS.md"`), then [references/update-omarig.md](references/update-omarig.md) |
| Tabs and panes for `omarig open <rig> --panes` (herdr layout) | `$OMARIG_ROOT/templates/team-rigs/README.md` and `$OMARIG_ROOT/templates/team-rigs/rigs/example-team/layout.yaml` |

## Running commands: show, then run

Every time you use an omarig command, put the exact command in your reply as a code block, so the
user learns it. Then act according to its class in [references/commands.md](references/commands.md):

- **Read-only** (`status`, `doctor`, `open` without an argument, `bridge status`, `ssh-config`, `secret list`, `shell <read-only command>`): run it.
- **Changes state** (`up`, `down`, `setup`, `rigs pull|push|up`, `open`, `resume`, `restart`, `bridge start|stop`, `ui`, `secret remove`):
  run it when the user asked for that outcome; otherwise show it and ask.
- **Interactive** (`menu`, `login`, `login --token`, `git-setup`, `forge-login`, `git-token`, `secret set`, `self-destroy`, `uninstall`): never run it
  yourself, they read secrets or confirmations from a terminal. Tell the user to type it with the
  `!` prefix, e.g. `! omarig login`, so it runs in their terminal session.

Report what the command printed; when it fails, run `omarig doctor` and read its output before
guessing.

## Changing configuration

1. If `config.env` is missing: `cp config.example.env config.env` in `$OMARIG_ROOT`.
2. Change only the variables asked for, with `omarig config set <NAME> <value>` (it checks the
   value and changes that one line; `omarig config list` shows the current values). The allowed
   values are the checks in `lib/py/config_edit.py`, or `config.example.env`.
3. Never write secrets into `config.env` (tokens go in through `omarig login --token`,
   `git-setup`, `forge-login`, `git-token` (hosts other than GitHub and GitLab), and any other
   token with `secret set <NAME>`).
4. Apply it, and show the command:

| Changed | Apply with |
|---|---|
| `VM_CPUS`, `VM_MEMORY`, `UI_PORT_FORWARD`, `UI_HOST_PORT`, `DIFF_PORT_FORWARD`, `DIFF_HOST_PORT` | `omarig setup` (asks before restarting the VM: interactive, the user runs it). `UI_PORT_FORWARD` is the web-ui add-on, `DIFF_PORT_FORWARD` the diff add-on: `omarig addon enable\|disable web-ui\|diff` changes them (off for a new install; turn an add-on on only when the user asks for it), then the same `omarig setup` |
| versions, `VM_EXTRA_PACKAGES`, `GIT_USER_*`, `OPEN_IN` | `omarig setup` |
| Claude Code in the VM (not a setting): a new release | `omarig update-claude`: updates it and restarts the Claude seats that need it, once they are quiet. Show it and ask first: it restarts running seats. `omarig setup` updates it too, on every run; running seats then switch after `omarig restart --all`, which setup prints. Whether a model works with the account: `omarig update-claude --check <model>` (changes nothing, sends one short request) |
| `OPEN_PANES_COLUMNS`, `OPEN_PANES_PER_TAB` | nothing to run: the next `omarig open <rig> --panes` uses it; an open `all` tab keeps its layout until it is closed |
| `PRIVATE_NET_ALLOW` (IP addresses or CIDR networks, no host names) | `omarig setup` (no VM restart: re-provisions and reloads the firewall); `omarig doctor` lists the loaded exceptions |
| `SEAT_COMPACT_PERCENT` (`0` or 1 to 100, default 70) | `omarig setup` (it moves an old `40` to 70 once per VM; a 40 set after that stays; no restart; applies to Claude seats on their next context sample, Codex seats compact by themselves; `0` leaves OpenRig's values as they are and doesn't switch an earlier setting off) |
| `RIGS_REPO_URL`, `RIGS_REPO_REF` | `omarig setup`, then `omarig rigs pull` |
| All Claude seats need a restart, e.g. after a Claude Code update (`omarig shell claude update`) or a model change (`rig seat set-model`) | `omarig restart --all` (or `omarig restart <team>`): restarts the Claude seats in the same conversations once the team is quiet and prints each seat's version and model. Show it and ask first: it restarts running seats. `--now` only when the user accepts losing a turn in progress |
| `OMARIG_MENU_KEY` | `omarig setup` (on Omarchy it asks before adding the hotkey; interactive, the user runs it); to take the hotkey or bar icon out: `omarig hotkey remove`, `omarig bar-icon remove`. Only the default VM (`VM_NAME` in `config.env`) has a hotkey and a bar icon; another VM's setting is not used |
| `RIGS_LOCAL_PATH` | nothing; used by the next `omarig rigs push` |
| `team_home:`, `repo_dirs:` or `repos:` in the team's `rigs.yaml`, at the top or under a rig, or a rig's `rig_agents_md_additional:` | `omarig rigs push` (or commit and `omarig rigs pull`), then `omarig rigs up`; running rigs keep their directories (see "A team home") |
| `seat_herdr_status:` under a rig in the team's `rigs.yaml` | `omarig rigs push` (or commit and `omarig rigs pull`), then `omarig rigs up`; it counts for the tabs `omarig open` makes from their next opening (an open tab keeps what it had), no VM restart (see "Which seats report to herdr-app") |
| `docs:` on a `vm_shared_dirs` or `rig_shared_dirs` entry in the team's `rigs.yaml` (`true` marks a folder the user reads) | `omarig rigs push` (or commit and `omarig rigs pull`), then `omarig rigs up`; the diff add-on's page shows it after a reload, and running seats read the new note at their next fresh start. A `docs` change alone changes no permission |
| Give one rig's seats a folder no other rig gets: `rig_shared_dirs:` under that rig in the team's `rigs.yaml` (the same entries as `vm_shared_dirs`; a path without `~/` or `/` follows the rig's `team_home`) | `omarig rigs push` (or commit and `omarig rigs pull`), then `omarig rigs up`; running seats get it at their next launch. A folder in both `vm_shared_dirs` and a rig's list is refused |
| Rename the old folder keys of the team's `rigs.yaml` (omarig 0.4; `omarig rigs pull`, `rigs up`, `setup` or `doctor` names the ones still used) | follow [references/update-omarig.md](references/update-omarig.md) with section 0.4 of `$OMARIG_ROOT/MIGRATIONS.md`: show the changes, make them when the user agrees, leave the commit to them; then `omarig rigs push` (or commit and `omarig rigs pull`), `omarig rigs up` and `omarig doctor` |
| `secrets:` in the team's `rigs.yaml` (names only) | the user stores each value: `! omarig secret set <NAME>`; `omarig rigs up` and `doctor` name the missing ones |
| a file the agents should have (a spec, a log, an archive): "give the agents a file" | nothing to apply: `omarig put <file> <team>` stores it in `<team_home>/inbox/<team>/`, which the team's seats read (granted by `omarig rigs up`; a rig that is already running gets it at its next launch) |
| `VM_DISK`, `VM_NAME` | only for a new VM; explain and don't apply silently. A second VM: `omarig vm add <vm>` (the user runs it; it calls `setup`), or by hand a settings file `~/.config/omarig/vm-config/<vm>.env` (a full copy of `config.example.env` with its own `VM_NAME` and `UI_HOST_PORT`), then `omarig --vm <vm> setup` (README, "A second VM") |

Settings that would weaken isolation (mounts, more port forwards, agent forwarding) don't exist on
purpose; no extra port forwards, except an explicit opt-in add-on (off until the user turns it on;
one TCP port each, bound to the host's `127.0.0.1`; each one listed in `omarig addon list` and with
its own row in `docs/security.md`). Explain why from `docs/security.md` instead of working around
it.

## Reaching a private address from the VM

The VM's firewall refuses connections to private and link-local addresses (`10.0.0.0/8`,
`172.16.0.0/12`, `192.168.0.0/16`, `169.254.0.0/16`, `100.64.0.0/10`, `fc00::/7`, `fe80::/10`, `fec0::/10`).
When agents can't reach something in the user's home or company network (an internal git server,
a package mirror, an API; typically "connection refused" or a timeout), it needs an exception:

1. Get the IP address: ask the user, or resolve the name on the host (`getent hosts <name>` on
   Linux, `dscacheutil -q host -a name <name>` on macOS).
   Host names don't work in the setting; nftables doesn't resolve them.
2. Add it to `PRIVATE_NET_ALLOW` in `config.env`, keeping the existing entries: IPv4 or IPv6
   addresses or CIDR networks, separated by spaces, e.g. `PRIVATE_NET_ALLOW="192.0.2.10 198.51.100.0/24"`.
   A network needs its first address (`198.51.100.0/24`, not `198.51.100.7/24`).
3. Prefer the single address over a whole network: every exception is open to every agent. Say so
   to the user before you add a network.
4. Apply with `omarig setup`, then run `omarig doctor`: it lists the loaded exceptions.

An invalid entry stops every omarig command with a message that says what is wrong; fix the
entry. The host's own localhost (`192.168.5.2`, over IPv6 `fec0::2`) stays blocked even if an exception covers it, on
purpose.

## Installing tools for the agents

Languages and CLIs the agents need go into the team rigs repo (`rigs.yaml`, `tools:`), installed
by `omarig rigs up` with mise; system packages that need root go into `VM_EXTRA_PACKAGES`. Follow
[references/tools.md](references/tools.md): pick the VM, find its team rigs repo, choose a fixed
version, edit, apply.

## A team home: a folder per project and per seat

When the user wants results per project, seats that don't share a start folder, or no OpenRig files in
their project repos, set `team_home: ~/work` in the team's `rigs.yaml` (the template does). Then `omarig rigs
push` and `omarig rigs up`: omarig clones each repo to `~/work/projects/<name>/repo`, makes the folders
`repo_dirs` names beside it and `~/work/seats/<rig>/<pod>-<member>` per seat (where the seat starts; `cwd: "@seat"`
in the spec names it and follows `team_home`), shares them per
seat (`seat_access` restricts; with `team_home` write its paths relative to it, `path: projects/<name>/specs`,
so they follow `team_home`), and hands the team rules from `team-home/AGENTS.md` to every Claude and Codex
seat at its start (a startup file in the staged spec). `repo_dirs` lists the result folders by plain
name; without it a project has only `repo`. Teams start from the template, which sets `[specs, spikes, reviews]`
(the implementer writes `spikes`);
for a team that doesn't write software, ask which folders its work needs and set those, and change the
`seat_access` paths and the folder each role writes to (the requirements, implementer and reviewer roles) to match;
the rules and the culture name no folder. A seat without an entry under `seat_access` gets the whole
list: every project of its rig, its `repo` to read and its `repo_dirs` folders to read and write. To make a `repo_dirs`
folder read-only for everyone, list it under `vm_shared_dirs` with `access: read`; that entry wins. The `repo_dirs`
folders count as `docs: true`: the seats' notes mark them as read by the user, and the diff add-on shows them as
Documents; an entry of the user's without `docs` switches one off (README, "Documents: how specs and spike results
reach you"). For the user's
own project, change `repos:` and the `seat_access` paths; the culture, roles and rules name no
project, and each task names its project. A running rig keeps its directories; `rigs up` prints how to move a seat (`rig seat set-cwd`,
then `rig handover … --source rebuild`): show it to the user, don't run it. When a second team joins a VM where
one already runs, set `team_home`, `repo_dirs`, `repos` (and `rig_agents_md_additional`, a file added to
`team-home/AGENTS.md`, never instead of it) under the new rig instead: per key the rig's own
value replaces the top-level one, so the other team keeps its layout and neither gets the other's folders.
Details: `$OMARIG_ROOT/docs/team-layout.md`.

## Giving agents a directory

When the user says the seats keep asking for approval to read or write a directory (for example
`~/work/specs`), add it to `vm_shared_dirs` in the team rigs repo's `rigs.yaml`: `path` (under the home
directory, written `~/…`), `access: read` (the default) or `read-write`, and `docs: true` if the user reads
documents there (only on that entry, never in `seat_access`). Then `omarig rigs push` and
`omarig rigs up`. `rigs up` creates a missing directory itself (owner only) and leaves an existing one as
it is; a path it can't create stops the run with the reason. For one rig's seats only, put the entry under that rig as
`rig_shared_dirs` instead (never in both lists). A seat can be restricted under its rig (`seat_access`). Running seats need a restart (`omarig rig
down <rig>`, then `omarig rigs up`; conversations are kept). Refused paths: `~`, `/`, dot directories, the team
repo. Don't edit the seats' settings by hand.

## Which seats report to herdr-app

When the user wants fewer notices from herdr-app (for example only from the lead), set
`seat_herdr_status` under the rig in the team's `rigs.yaml`: `default: off` and `orch.lead: on` for "only
the lead", or one seat `off` alone for "all but one" (keys `default` and `<pod>.<member>`; values `on` or
`off`). Without it every seat reports. Status, notices and sound go together: herdr-app has no sound
switch per seat, so a `sound` entry is refused; to mute every sound, point the user to herdr-app's Settings
> Alerts (don't edit herdr-app's settings). An off seat never notices the user, even when it is stuck: say
so. It counts for `omarig open` tabs after `omarig rigs push` (or `rigs pull`) and `omarig rigs up`, from the
next opening of the tab. Details: README, "Which seats report to herdr-app".

omarig also tells each Claude Code and Codex seat with directories about them: a startup note, sent to the seat when
it starts, so no role file needs editing. A new rig gets it at its first start. For an existing rig, `rigs up` rewrites
the note of each seat that has one; the seat gets the new text only at its next fresh start, which starts a blank
conversation (`rig seat launch <seat> --fresh --stop --reason <why>`; name it to the user once, the user decides).
A seat launched before this feature has no note and gets one only when its rig is created again:
`omarig rig down <rig> --delete`, then `omarig rigs up` (new conversations, the old rig can't be restored). `rigs up`
names such seats.

## Creating the first team rigs repo

When the user has no team rigs repo yet ("Create my first omarig team rigs repo"): start from the template
`$OMARIG_ROOT/templates/team-rigs/` and its `README.md`. Follow
[references/migrate-openrig.md](references/migrate-openrig.md) section 2 and section 5 (commit, try it with
`rigs push`, create the repo on the git host, `omarig config set RIGS_REPO_URL <url>`), then
`omarig rigs pull && omarig rigs up`. Two differences from a migration:

- Copy the whole template under a local path the user names, the example team included
  (`rigs/example-team/` as `rigs/<team>/`, and `agents/`): its roles, culture and team rules work as they are.
- Ask only for the team's name and its project repos, then change in `rigs.yaml` the rig's `name` and
  `spec`, `repos:`, and the `seat_access` paths (`projects/<repo>/…`); in `rigs/<team>/rig.yaml` the
  `name`. No questionnaire. Commit with `git commit -m "First omarig team rigs repo"`.
- Keep the template's `model: opus` on each member: an alias that follows Claude Code's newest Opus
  after an update and a restart. Write Claude Code's full model name only to pin a seat.
  A changed `model:` doesn't reach a team that runs; move its seats with
  `omarig rig seat set-model <seat@rig> --model opus --reason "…"`, then `omarig restart <team>`
  (README, "Models": `sed -n '/^### Models/,/^## /p' "$OMARIG_ROOT/README.md"`).

## Moving an existing OpenRig setup into omarig

The user's rigs move into **their own** team rigs repo (not into omarig, no fork); omarig reads it
via `RIGS_REPO_URL` (git remote) or `RIGS_LOCAL_PATH` + `omarig rigs push`. Follow
[references/migrate-openrig.md](references/migrate-openrig.md) step by step; it lists the spec
fields that must be rewritten for the VM. It also applies when a rig runs in the VM that
`rigs.yaml` doesn't list (`omarig doctor` or `omarig rigs up` names it): its section 7.

## Common mistakes

- Running `omarig setup` or `self-destroy` through your own shell when it needs a prompt answered: the
  prompt can't be answered there. Hand interactive commands to the user with `!`.
- Editing `config.example.env` instead of `config.env`.
- Sending a GitHub or GitLab user to `git-token`. Their agents' git access is
  `! omarig git-setup github <owner>/<repo>` or
  `! omarig git-setup gitlab [--host <host>] [<group>/<project> …]` (with a token they created
  themselves: `! omarig forge-login github|gitlab`); `git-token <host>` is for other hosts only.
  For each host, git uses the access set up last; `omarig doctor` shows which.
- Changing a version in `versions.env` for one user: that file is omarig's. To try another version,
  set the same variable in `config.env` (and remove it later, or `setup` keeps warning).
- Copying `~/.openrig` (database, transcripts, accounts, secrets) into the VM or a repo. Only specs,
  agents, culture and context files move.
- Applying a migration from `MIGRATIONS.md` without showing it first, or committing or pushing the
  change for the user: show the diff, change the file after a yes, and leave the commit to them.
- Modifying anything under `~/.openrig` on the host, or starting/stopping the host's OpenRig daemon
  without asking.
