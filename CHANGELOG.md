# Changelog

What each omarig release brought for users, newest first. `omarig version` shows which one you
have; `omarig self-update` brings the newest. Changes that no release has yet are under
`## Unreleased`.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). A version lists only
the groups it uses, in this order: `### Added` (new user-facing behaviour), `### Changed` (a changed
behaviour or default, breaking ones included), `### Fixed` and `### Security` (a fix for an attack
pattern in `docs/security.md`). Every pull request that changes something users see adds a short
bullet under the matching group of `## Unreleased`, and adds the group if it is not there yet.
Chores, tests and refactorings add none. Each bullet opens with one bold sentence that says what
the change does for users, then the details; a pull request puts its bullet next to the bullets of
the same feature. At a release, the section is renamed to the version and its date, the bullets of
`### Added` are sorted by how much they bring users, the biggest first, and the tag carries its
text; `skills/omarig-host-test/references/changelog-cases/Unreleased.tsv` is renamed with it.

## Unreleased

## 0.4.0 – 2026-12-27

### Added

- **The new diff add-on shows the file changes the agents made in a browser window.** `omarig diff
  <seat@rig>` opens a page with a seat's changes, against main or uncommitted only, for its repos
  and their git worktrees, with the team's shared repos in their own group (`omarig addon enable
  diff`, then `omarig setup`).
- **A changed Markdown file in the diff view can be read as formatted text.** The **Read** switch
  shows a changed `.md` file with its headings, lists, tables, code, quotes and links.
- **The diff view lists the documents your seats write for you.** Put `docs: true` on a
  `vm_shared_dirs` entry in `rigs.yaml`, and every seat's page in the diff view lists that folder
  under **Documents**, Markdown in the reading view and other text as text. Each seat's startup
  note names the folder and tells the seat to put its specs, spike results, reviews and reports
  there. The `repo_dirs` folders of a team home are shown without it; to hide one, list its path
  under `vm_shared_dirs` without `docs: true`.
- **Choose which seats report to herdr-app.** Set `seat_herdr_status` under a rig in `rigs.yaml`:
  `default: off` and `orch.lead: on` let only the lead tell you when it works, waits or is done. A
  seat that is off shows a plain terminal in the tabs `omarig open` makes: no status, no notice,
  no sound. Without the key every seat reports, as before.
- **`omarig open` lists your teams with numbers.** They are sorted by name, with the commands to
  open one; `omarig open 2` opens the team with number 2. `omarig menu` lists the teams in the
  same order.
- **`omarig update-claude` updates Claude Code in the VM and restarts your seats on the new
  version.** It restarts the Claude seats of every team and the kernel once they are quiet, in the
  same conversations, and restarts nothing if every seat already runs the installed version.
  `omarig update-claude --check <model>` tests whether a model works with your Claude account,
  without changing anything; it sends one short request through your account.
- **`omarig restart <team>` restarts a team's Claude seats in the same conversations.** `omarig
  restart --all` restarts those of every team and the kernel. Both wait until the team is quiet
  (`--now` doesn't wait), then show each seat's Claude Code version and model. This helps when all
  seats need a restart, for example after a Claude Code update or after a seat's model was changed
  with `rig seat set-model` in the VM.
- **`omarig put <file> <team>` sends a file from your computer to a team.** It lands in the VM in
  `<team_home>/inbox/<team>/`, where the team's seats can read it, and never overwrites an earlier
  one.
- **A rig in `rigs.yaml` can have its own team home, repos and rules.** A rig in your team's
  `rigs.yaml` can have its own `team_home`, `repo_dirs` and `repos`; a key it leaves out falls
  back to the top level. With `rig_agents_md_additional` it adds rules of its own after the shared
  team rules. `omarig rigs up` stops before it makes anything when two rigs clone to one folder
  with a different `url` or `ref`, when a team home is, or lies inside, another team home's
  `projects/` or `seats/`, when a team home is, or lies inside, the `~/work` clone of a rig
  without one (or such a clone lies in a home's `projects/` or `seats/`), or when a rig's rules
  file is missing, lies outside the team repo or in a dot folder, or the rig has no team home.
- **A rig can share folders with its own seats only.** `rig_shared_dirs` under a rig in
  `rigs.yaml` takes the same entries as `vm_shared_dirs` (`path`, `access`, `docs`).
- **`MIGRATIONS.md` tells you what to change in your files when you update.** For every version it
  lists what to change in `config.env`, `rigs.yaml` and your team repo; ask Claude Code on your
  computer (omarig skill) and it shows the changes before it makes them.
- **The opt-in `omarig-host-test` skill tests omarig on your computer from Claude Code.** You copy
  it into `~/.claude/skills/` yourself and choose what it tests: everything, only what changed
  since the previous version, or the last versions you name. Its report leaves out what is
  personal to your computer, and if you agree, it tests a fix and opens a draft pull request.
- **The host-test skill's report opens with a verdict on whether omarig works on your computer.**
  It lists the features of this changelog it checked, with the result of each, and what it
  could not check. With everything chosen it follows a list of omarig's features and their
  steps. If you pick the previous or the last versions, it checks only what changed in
  them. Some checks ask you what you see, for example in your browser or after a paste.

### Changed

- **`omarig setup` updates Claude Code in the VM to the latest version.** Seats already running
  switch after a restart; setup prints the commands for each team.
- **Seats compact later by default: at 70 % of their context window instead of 40 %.** A seat
  loses less detail and spends fewer turns on compaction. `omarig setup` moves a
  `SEAT_COMPACT_PERCENT=40` in your settings file to 70 once and says so; any other value, `0`
  included, stays, and a missing line now means 70. To keep 40, ask Claude Code "keep my seats
  compacting at 40 %" (omarig skill) after that setup, or run `omarig config set
  SEAT_COMPACT_PERCENT 40`, then `omarig setup`.
- **The folder keys of `rigs.yaml` have clearer names.** `vm_shared_dirs` (was `shared_dirs`),
  `repo_dirs` (was `project_dirs`) and `seat_access` (was `seat_shared_dirs`). The old names keep
  working until omarig 1.0; `omarig rigs pull`, `rigs up`, `setup` and `doctor` tell you which
  ones your team rigs repo still uses and how to rename them: ask Claude Code on your computer
  (omarig skill), or by hand (`MIGRATIONS.md`, section 0.4).
- **New team repos get a folder for spike and research documents.** The team template's projects
  get a third result folder, `spikes/`, written by the implementer seat (`repo_dirs: [specs,
  spikes, reviews]`). An existing team repo keeps its folders until you add `spikes` yourself.
- **OpenRig is installed with pnpm, so none of its dependencies' install scripts run.** pnpm
  (pinned) replaces npm in the VM; only OpenRig's own check runs. `omarig setup` moves an existing
  VM over and restarts the OpenRig daemon once; running seats keep working. `omarig setup`
  downloads pnpm, about 28 MB, from pnpm's GitHub release and checks it against a pinned checksum.
  pnpm stays at that version even where a project names another one (`packageManager`); seats get
  this after `omarig down && omarig up`.
- **The example team's Claude seats use the newest Opus without a change in your team repo.** The
  example team sets `model: opus`, so after a Claude Code update and a restart they run the newest
  Opus. A full ID pins a seat. Existing teams are not changed; the README's "Models" section says
  how to move their seats.
- **`omarig doctor` reports a missing Claude Code sign-in as a warning with the command to run.**
  It no longer counts as a failure; a sign-in that does not work still does.

### Fixed

- **`omarig setup` and `omarig up` wait until your seats are back before they finish.** A `down`
  right after a setup that restarted the VM no longer loses a seat's conversation, and
  `omarig doctor` warns when a running team has a seat down and names the command to see which.
- **`omarig bridge status` and `omarig bridge stop` work for a VM with any name.** The bridge was
  only recognised for a VM named `omarig`, so every setup started another one and a click on Open
  in herdr opened each seat several times; `omarig bridge stop` now also ends such leftover
  bridges of that VM.
- **`omarig restart` tells you what to do right after a team started.** OpenRig saves its first
  snapshot a few minutes after a start; until then the message says to wait or to save one with
  `omarig rig snapshot <team>`.
- **`omarig --vm <name> doctor` suggests commands that reach the VM it checked.** Every command it
  suggests carries `--vm <name>` (`login`, `setup`, `secret set …`, `git-setup …`), so a copied
  command reaches the right VM.
- **`omarig --vm <name> setup` uses the settings file of the VM you chose.** It no longer creates
  a `config.env` for the default VM in a checkout that has none.
- **`omarig addon list` and `omarig ui` say when a web-UI switch waits for `omarig setup`.** After
  you turn the web UI on or off, they say that its port is not forwarded yet, or still forwarded,
  until `omarig setup` restarts the VM, and name the command; `omarig doctor` warns about those
  two states instead of failing.
- **`omarig put` explains why the example team has no inbox.** A team needs a `team_home` in
  `rigs.yaml` to receive files; the message says so and names the command, also when your
  `rigs.yaml` has no such team: add the team with a `team_home`, then `omarig rigs pull`.
- **The diff view shows only the status letter in colour and names each project.** New files are
  readable again, and with a team home every project shows its own name instead of `repo`.

### Security

- **What programs in a seat print can no longer change your computer's clipboard.** An agent can't
  slip a command into your next paste. Copying text yourself still works (tmux's copy mode, Claude
  Code's `/copy`). `omarig doctor` warns if this protection is off (see `docs/security.md`, A43).
- **`omarig editor` warns before it opens an editor an agent could use against your computer.**
  The VS Code and Zed entries of `omarig menu` warn too: the editor logs in as the agents' user,
  so an agent in the VM can make it run commands on your computer (see `docs/security.md`, A41).
  The editor still opens.
- **`omarig setup` no longer passes control characters from the VM to your terminal.** This covers
  the VM's provisioning output. Its error output now goes to standard output, like `doctor` and
  `status`.

## 0.3.0 – 2026-12-16

### Added

- `omarig version` shows the installed version; every release is tagged (`v0.3.0`), and the
  earlier ones are tagged too (`v0.1.0`, `v0.2.0`).
- `omarig uninstall` removes what omarig put on your computer, after a list and a typed word.
- The installer and `omarig setup` end with the next step for your own team: the sentence to
  give Claude Code (`Create my first omarig team rigs repo`).
- `omarig rigs up` names rigs running in the VM that your `rigs.yaml` doesn't list.

### Changed

- The web UI is an opt-in add-on: a new install no longer forwards its port to your computer
  until you turn it on (`omarig addon enable web-ui`). An existing install keeps it.
  `omarig addon list` shows the add-ons and what each one forwards.
- `omarig git-setup gitlab` gives the agents' git the token over HTTPS by default (answer `n`
  to keep the VM's SSH key), asks one yes/no question, names one list of token rights, and
  works without naming a project.
- The Claude Code skill reads only the parts of the docs a question needs, so its answers
  come from the right section, not from the whole README.

### Fixed

- `omarig rigs up` with running rigs no longer warns `shared_dirs not applied` on every run, and a
  changed `shared_dirs` list now reaches running rigs (at their next launch).
- `omarig setup` no longer prints the VM's SSH key. It is still there on request
  (`omarig shell cat .ssh/id_ed25519.pub`) and where git over SSH needs it.
- `omarig rigs pull` no longer fails with a 403 after `omarig git-token`: for each host, git in
  the VM uses the access you set up last. GitHub and GitLab have one path, the token
  (`omarig git-setup github|gitlab`, or `forge-login` with your own token, which now sets git up
  too), and `omarig doctor` shows which path each host uses.
- `omarig shell` with several words passes each word on unchanged, so `omarig shell bash -lc
  'echo eins; echo zwei'` runs both echoes. A change if you wrote several words so that the VM's
  shell would split them: `omarig shell ls '~/work'` now lists a folder named `~/work` (no `~`
  expansion); write one quoted command line instead, `omarig shell 'ls ~/work'`. A single
  argument is unchanged. `omarig shell --admin 'ls ~/work'` also runs one command line now,
  since Lima passes each word on quoted. Piped input reaches the VM without a terminal.
- macOS: names resolve in the VM (DNS on vz); `omarig setup` gives an existing VM the firewall
  rule it needs. `omarig setup` and `omarig doctor` no longer stop without a message when the
  web UI's port is free.
- Troubleshooting explains a daemon that runs but is reported as not running ("Daemon not
  running" after OpenRig's start missed its deadline), and how to clear the start lock safely.
- `omarig self-update` on a release-tag checkout (detached HEAD) switches to `main` and updates
  from there; before, its `git pull` stopped. With local changes it stops before it changes
  anything and names the fix.

### Security

- `omarig rigs up` stops when your team repo's rules (`team-home/AGENTS.md`) lead out of the
  repo through a symbolic link, or a rig's spec is reached through one, so no file from
  elsewhere in the VM, such as a secret, ends up in your seats' rules, and nothing is written
  outside omarig's staging folder.
- `omarig self-destroy`, `omarig vm remove` and `omarig uninstall` show the list of repos with
  unsaved work without control characters from the VM, and warn when the VM's list can't be
  read in full, with the command to check by hand.

## 0.2.0 – 2026-12-05

### Added

- `omarig open <rig> --panes` builds its tabs from the team's `layout.yaml`: which seats share
  a tab, and how it is split.

## 0.1.0 – 2026-12-03

### Added

- OpenRig agent teams in an isolated Lima VM, run from the host with one `omarig` command:
  `setup`, `login`, `rigs pull`/`rigs up`, `doctor`.
- Seats as tabs in herdr-app (`omarig open`), also from the web UI's buttons; a keyboard menu
  with a hotkey and a bar icon on Omarchy.
- The agents' own git account: `omarig git-setup github|gitlab` (guided) or `forge-login` (own
  token).
- Secrets for the agents (`omarig secret`), private networks blocked in the VM with exceptions,
  shared directories and a folder per seat under a team home.
- Several VMs (`--vm`, `omarig vm add|list|remove`), `omarig config` for settings, `omarig resume`
  for a seat whose Claude was quit, and seats compacted at a set context size.
