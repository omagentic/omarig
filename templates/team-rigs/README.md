# Team rigs

This repository holds our team's OpenRig rigs for [omarig](https://github.com/omagentic/omarig).

| Path | What |
|---|---|
| `rigs.yaml` | manifest: the team home (`team_home`) and its project folders (`project_dirs`), project repos (cloned to `<team_home>/projects/<name>/repo` in the VM), tools for the agents (installed with mise) and rigs in start order |
| `team-home/AGENTS.md` | the team rules for every seat and project; omarig hands them to every seat at its start (Claude Code and Codex) |
| `rigs/<name>/rig.yaml` | rig spec (RigSpec 0.2, `rig export` format) and its `CULTURE.md`; each member's `model: opus` is an alias that follows Claude Code's newest Opus, a full ID pins it (omarig's README, [Models](https://github.com/omagentic/omarig#models)) |
| `rigs/<name>/layout.yaml` | optional: the tabs and panes of `omarig open <name> --panes` |
| `agents/<role>/` | agent specs, referenced as `agent_ref: "local:…"` (they may also live next to a rig, e.g. `rigs/<name>/agents/`) |
| `context/` | optional context packs |
| `hooks/post-pull.sh` | optional, runs in the VM on every `omarig rigs pull` / `rigs push` (see below) |

`hooks/post-pull.sh` runs in the VM on every `omarig rigs pull` and `rigs push`, also when nothing
changed, but not on `rigs up` or other commands. It runs as user `agent` (no root) in the repo root,
with `OMARIG_RIGS_ROOT` set to that path. An exit code other than 0 stops the command, `rigs.yaml` is
not checked, and the repo stays at the new state. It runs on every pull and push, so keep it
idempotent (`mkdir -p`, not `mkdir`); a file it adds or changes in the repo blocks the next pull or push.

Use it with omarig: set `RIGS_REPO_URL` in omarig's `config.env`, then `omarig rigs pull && omarig
rigs up`. To try local changes first: `omarig rigs push <this clone> && omarig rigs up`.
The agents' own git account needs read access to this repo.

To let the seats read or write a directory without an approval prompt each time, list it under
`shared_dirs` in `rigs.yaml` (the template has a commented example). `omarig rigs up` creates a missing
directory itself, owner only; an existing one is left as it is. omarig also tells each seat about its
directories, so no role file needs a line for them.

`rigs/<name>/layout.yaml` sets the tabs of `omarig open <name> --panes`: each tab names its seats as
`<pod>-<member>` in a tree of `{right: [a, b]}` and `{down: [a, b]}`, and every split halves a pane
(50/50, nested 50/25/25, 2 x 2; three equal columns aren't possible). A seat the rig lacks is skipped,
and seats the file leaves out open in the grid tab `all`. `rigs/example-team/layout.yaml` is an example.

## Team home

Files you send with `omarig put <file> <rig>` appear for that rig's seats under
`inbox/<rig>/` in the team home, to read (a seat with its own `seat_shared_dirs` list needs it listed).

With `team_home: ~/work` (set in this template) each project gets a folder in the VM, with its
checkout (`repo/`, for reading) and the folders for its results that `project_dirs` names (here
`specs/`, `spikes/` and `reviews/`; name the ones your team's work needs, and change the
`seat_shared_dirs` paths and the requirements, implementer and reviewer roles to match), and each
seat starts in a
folder of its own (`seats/<rig>/<pod>-<member>/`, where a developer keeps its clone). Each member's
`cwd: "@seat"` in `rig.yaml` stands for that folder and follows `team_home` (OpenRig needs a `cwd`
for every member), and
`seat_shared_dirs` in `rigs.yaml` sets who reads and writes what, with paths relative to
`team_home` (`projects/<name>/specs`), so `team_home` is the one place to change. The rules
in `team-home/AGENTS.md` tell the seats what goes where and that each task names its project;
omarig gives them to every seat at its start, whatever its runtime. Edit them there. omarig's
`docs/team-layout.md` explains the layout. The `project_dirs` folders are where the seats put
what you read, and the diff add-on shows them to you (omarig's README, "Documents: how specs and
spike results reach you").

For your own project, change `repos:` in `rigs.yaml` and the `projects/example-project/` paths
under `seat_shared_dirs`. Nothing else names the project: the culture, the roles and the rules
speak of `projects/<project>/`, and the lead names the project in each task.

## Team structure

The example team (`rigs/example-team`) shows the pattern: one pod per area, a lead you talk to,
and work that passes from specification to implementation to an independent review. Seats are
named `<pod>-<member>@<rig>`.

```
            orch: lead  ◀── you
         delegates │
   ┌───────────────┼──────────────────┐
   ▼               ▼                  ▼
 spec: req      dev: impl  ◀──observes──  dev: review
```

| Pod | Member | In the example | Does |
|---|---|---|---|
| `orch` | `lead` | yes | talks to you, hands work to the other pods, reports back; writes no code |
| `spec` | `req` | yes | clarifies a task and writes its specification (`projects/<project>/specs/<task>.md`) |
| `spec` | `arch` | – | design: affected modules, interfaces, risks |
| `spec` | `accept` | – | acceptance criteria and test cases for the specification |
| `dev` | `impl` | yes | implements the specification on a branch |
| `dev` | `review` | yes | reviews the branch against the specification, independently of `impl` (`can_observe`, not under it) |
| `dev` | `qa` | – | writes and runs tests against the acceptance criteria |

To add a role: an agent under `agents/<role>/`, a member in the pod, and an edge from
`orch.lead` (`delegates_to`). Each seat is a Claude Code process with its own memory and share of
the account's usage, so add roles when the team needs them. Several implementers working at the
same time need their own worktrees instead of one shared checkout: see `worktree-builds.md` in
OpenRig's reference docs (`daemon/docs/reference/` in the `@openrig/cli` package).
