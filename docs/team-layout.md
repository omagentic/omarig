# Team layout: a team home with projects and seat folders

When a team works on more than one repo, results scatter: a specification in one repo, a review in
another, notes in a seat's working directory. And when every seat starts in the project repo,
OpenRig's guidance blocks for all of them end up in one file inside that repo. The team home fixes
both. Each project keeps its results next to its checkout, each seat gets a folder of its own, and
no team instructions land in a project repo, whatever harness a seat runs.

## The layout

Set `team_home: ~/work` in your team's `rigs.yaml` and run `omarig rigs up`. With the template's
`repo_dirs: [specs, spikes, reviews]`, omarig creates:

```
~/work/                         the team home
├── inbox/
│   └── <rig>/                  files you send with omarig put; the rig's seats may read them
├── projects/
│   └── <project>/              one per repo in rigs.yaml
│       ├── repo/               the checkout, for reading (cloned here instead of ~/work/<name>)
│       ├── specs/              specifications, ticket exports (from repo_dirs)
│       ├── spikes/             spike and research documents, the result first (from repo_dirs)
│       └── reviews/            reviews, security and legal notes (from repo_dirs)
└── seats/
    └── <rig>/                  one per rig in rigs.yaml
        └── <pod>-<member>/     one per seat: where it starts; a developer's own clone goes here
```

- Every folder is created by the agent user, owner only (`0700`). An existing folder or clone is
  left as it is, so a second run changes nothing. If a file or a symbolic link is in the way of a
  folder, `rigs up` stops before it creates any folder.
- Each seat starts in its own folder. Write `cwd: "@seat"` for the member in the rig spec, as the
  template does: omarig replaces it with the seat's folder in the staged copy, so the folder follows
  `team_home` when you change it, and you write the path only once. (`rig spec validate` wants a `cwd`
  for every member; a member without `cwd:` gets its folder too.) A member whose `cwd:` names another
  place keeps it, for a seat that must start in a repo; `rigs up` names such seats in one note per rig,
  so a path left over from another `team_home` doesn't go unnoticed. `@seat` without `team_home` stops
  `rigs up` with a message.
- Each member of the template has `model: opus`, an alias that follows Claude Code's newest Opus;
  a full ID pins a seat. How an update and a running team handle it: the README,
  [Models](../README.md#models).
- The rig is part of the folder, so two rigs with the same seat ids get a folder each. Inside one rig,
  two seats whose ids join to the same name (pod `a-b` with member `c`, and pod `a` with member
  `b-c`) are refused; rename one.
- `repo` is the only project folder omarig always makes. The others are yours to choose:
  `repo_dirs` in `rigs.yaml` lists them by name (`repo_dirs: [specs, spikes, reviews]`, or
  `[drafts, sources, notes]` for a team that writes a book), and each is made in every project.
  Without the line a project has only its `repo`. With other names than the template's, change two
  things to match: the paths in `seat_access` and the folder each role writes to (the
  template's requirements, implementer and reviewer roles); the team rules and the culture name no
  folder. A
  name is a plain folder name (letters, digits,
  `.`, `_`, `-`, not starting with a dot), not `repo`, and listed once; anything else stops
  `rigs up` before it makes a folder.
- Each project's `repo` (read) and its `repo_dirs` folders (read and write) become shared
  directories for every seat of the rigs whose layout has the project, the same way as `vm_shared_dirs` entries. Restrict them per seat with
  `seat_access`. Write such paths relative to the team home (`path: projects/<project>/specs`,
  without `~/` or `/`), as the template does: they follow `team_home` like the seat folders, so
  `team_home` is the only place that names it. An absolute path (`~/work/projects/…`) works too, but
  stays as written. A seat's path the team's list doesn't have is refused with a message that names
  the team home and its project folders.
- A seat without an entry under `seat_access` gets the whole list: every project's `repo` to
  read and its `repo_dirs` folders to read and write. To make a `repo_dirs` folder read-only
  for everyone, list it under `vm_shared_dirs` with `access: read`; your entry wins over the one omarig
  adds:

  ```yaml
  repo_dirs: [specs, spikes, reviews]
  vm_shared_dirs:
    - path: projects/example-project/specs
      access: read
  ```

Without `team_home`, nothing of this happens: repos clone to `~/work/<name>` and seats start where
their spec says, exactly as before. Delete the line to get that; an empty `team_home:` or an
unquoted `~` (which YAML reads as empty) is refused, and so is `repo_dirs` without `team_home`.

## Several teams in one VM

A rig in `rigs.yaml` can also set its own `team_home`, `repo_dirs` and `repos`. Per key, the
rig's own value replaces the top-level one for that rig; without it, the top-level one applies.
Nothing is merged. So a team that runs without a team home keeps its layout while a new one gets its
own:

```yaml
version: 1
repos:
  - name: old-project
rigs:
  - name: old-team            # no team_home: ~/work/old-project, as before
    spec: rigs/old-team/rig.yaml
  - name: new-team
    spec: rigs/new-team/rig.yaml
    team_home: ~/team-new     # ~/team-new/projects/new-project/…, ~/team-new/seats/new-team/…
    repo_dirs: [specs]
    repos:
      - name: new-project
```

- A rig's seats get the project folders of its own layout only, never another rig's. A path in
  its `seat_access` follows its own team home, and one into another rig's layout is refused.
- The same repo may be listed under several rigs: with different team homes each gets its own
  clone, with the same one (or none) they share one. A top-level repo that no rig uses isn't cloned.
- A rig can add rules of its own to the shared team rules with `rig_agents_md_additional` (see
  [The team rules](#the-team-rules)).
- Top-level `vm_shared_dirs` reach the seats of every rig; a relative path there follows the top-level
  `team_home`. To keep such a folder from a rig's seats, give them `seat_access`.
- A rig's own `rig_shared_dirs` takes the same entries and reaches only that rig's seats; a
  relative path there follows that rig's team home. A folder in both `vm_shared_dirs` and a rig's
  `rig_shared_dirs` stops `rigs up`, which names both entries. Two rigs may each list one folder:
  then the seats of both get it, as the file says.
- `rigs up` stops before it makes anything when two entries give the same clone folder with a
  different `url` or `ref`, or when a team home is, or lies inside, another team home's
  `projects/` or `seats/` (its seats would reach the other team's folders). The same holds for
  a rig without a team home, whose seats work in its `~/work/<repo>` clones: no team home may
  be, or lie inside, such a clone, and no such clone may lie in a team home's `projects/` or
  `seats/`. `~/work` and `~/work/team-b` side by side are fine.

## Who reads and writes what

What the template's `seat_access` gives each seat:

| Seat | `repo` | `specs` | `spikes` | `reviews` | own seat folder |
|---|---|---|---|---|---|
| `orch-lead` | read | read | read | read | read and write |
| `spec-req` | read | read and write | read | read | read and write |
| `dev-impl` | read | read | read and write | read | read and write, with its own clone inside |
| `dev-review` | read | read | read | read and write | read and write |

A rig's `rig_shared_dirs` folders are restricted by `seat_access` the same way. No seat gets the
whole team home or another seat's folder. A developer clones the project into its own seat folder
(`git clone ~/work/projects/<project>/repo`) and works only there. The one write a developer does to
the checkout is pushing its branch to it (`git push origin <branch>`), so the reviewer can fetch it
when the project has no remote; git does that, not Claude's `Edit` tool, so the read rule doesn't
stop it (the rules guide the tools, they are no barrier: see A26 in [security](security.md)). If
your lead should write specifications too, give `orch.lead` `access: read-write` on `specs`. Who
writes `spikes` is your team's choice in the same way: the template has the implementer write it,
because a spike is usually a developer's work.

## Documents

The `repo_dirs` folders are the documents you read: each seat's startup note marks them ("the
person you work for reads this folder") and says that specifications, spikes, plans, reviews and
reports go there, and the diff add-on shows them in a group **Documents** on every seat's page.
They count as `docs: true` by themselves; the `repo` does not (its changes are a diff). A
`vm_shared_dirs` or `rig_shared_dirs` entry of your own with `docs: true` adds a folder; one without `docs` for a
`repo_dirs` path switches that folder off. Both are shown in the README:
[Documents](../README.md#documents-how-specs-and-spike-results-reach-you).

## Which seats report to herdr-app

Next to `seat_access`, a rig can choose which of its seats tell you in herdr-app that they
work, wait for you or are done. If you only talk to the lead, let only the lead report:

```yaml
    seat_herdr_status:
      default: off          # every seat not named below; without this line: on
      orch.lead: on         # <pod>.<member>, as the spec names it
```

For all but one seat, name that seat alone (`dev.impl: off`). Status, notices and sound go
together: herdr-app plays its sound for every seat that shows a status or for none, so a seat can't
keep its status and lose only the sound (mute every sound in herdr-app's Settings > Alerts). A seat
that is off never notices you, not even when it is stuck. A change counts for the tabs
`omarig open` makes, from their next opening after `omarig rigs pull && omarig rigs up`. More in
the README, "Which seats report to herdr-app".

## The team rules

Your team repo's `team-home/AGENTS.md` holds the rules for every seat and project. omarig hands
them to every seat at its start, whatever its runtime, so nobody has to point a seat at them. The
template ships these:

1. Every task comes as a queue item that names its project and the task; with only one project,
   it's that one; if it's unclear, ask the sender.
2. Before you work in a project, read its own `AGENTS.md` and `CLAUDE.md`. They are not loaded for
   you (see below).
3. Work results go only into the project's result folders (the ones `repo_dirs` names; each
   role says which one is its own), never into a seat folder. Write them for the person you work
   for to read: Markdown, a clear title, what and why first; the startup note marks the folders
   that person reads.
4. A seat folder holds only the seat's own things and can be thrown away.
5. No OpenRig or team instructions inside a project repo.

Rule 1 is what makes a fresh team route its work without anyone writing project names into
roles: the lead's role says to name the project in each task, and the culture and roles speak of
`projects/<project>/`. For your own project you change `repos:` and the `seat_access` paths in
`rigs.yaml`, nothing else.

These are guidance, not enforcement. A seat can still write results into its own folder, and
nothing in omarig checks that.

A rig can have rules of its own: `rig_agents_md_additional: team-home/my-rig.md` under its entry
in `rigs.yaml` is added to `team-home/AGENTS.md` for that rig's seats. They get the shared rules
first, then the rig's own, so every rig keeps the team's rules; a rig can add to them but not drop
one.
The file must be in the team repo (relative like `spec`, not through a symlink out of it) and
outside its dot folders: no part of the path may start with `.` (`.git/config`, `.hidden/x.md`),
and no symlink may lead into a dot folder. The rig also needs a team home. Anything else stops
`rigs up` before it makes a folder.

## How each seat gets its instructions

At `rigs up`, omarig copies `team-home/AGENTS.md` (as `omarig-team-rules.md`) and a rig's own
`rig_agents_md_additional` file (as `omarig-rig-rules.md`) beside the working copy of the rig spec
and adds them to the spec as startup files of the rig, in that order. OpenRig then delivers them the
way it delivers the rig's `CULTURE.md`: at every seat's fresh start and at every restore, as guidance.

| | Claude Code (2.1.332) | Codex |
|---|---|---|
| The culture and the team rules (startup files) | a block in the `CLAUDE.md` of the seat folder, which Claude loads | the launch's developer instructions (Codex 0.164 or later), else a block in the `AGENTS.md` of the seat folder, which Codex loads |
| The seat's role | sent to the terminal at the start | sent to the terminal at the start |
| A file in the team home (`~/work/CLAUDE.md`, `AGENTS.md`) | loaded: it reads every `CLAUDE.md` above its working directory | not loaded: without a git root it reads only the working directory's `AGENTS.md` |
| A clone inside the seat folder | loaded once Claude reads a file in it | not loaded |
| A project's `repo/` (beside the seats) | never loaded, even after Claude read a file there | never loaded |
| Sources | own tests; [memory docs](https://code.claude.com/docs/en/memory.md); OpenRig 0.7.13: `buildResolvedStartupFiles` (rig culture, then rig startup files), the Claude adapter's `deliverStartup` | [AGENTS.md docs](https://learn.chatgpt.com/docs/agent-configuration/agents-md), from the docs, not run; OpenRig 0.7.13: the Codex adapter's `placeGuidance` |

That's why:
- omarig writes no rules file into the team home: Codex wouldn't read it, and Claude would get
  the rules twice;
- rule 2 is needed, since no harness loads a project's own files on its own;
- a rig launched before omarig delivered the rules gets them only when it is created again;
  `rigs up` names such a rig each time it runs, for each file it misses. For a rig that has them,
  `rigs up` updates the copies when the team text changes, and the seats read them at their next
  start or restore.
- a team repo with `team_home` but without `team-home/AGENTS.md` gives its seats no shared team
  rules (a rig with its own `rig_agents_md_additional` gets only that file); `rigs up` says so
  each time it runs.

## Moving an existing team

Adding `team_home` doesn't move a running rig. `omarig rigs up` creates the folders and files,
gives the seats the new shared directories (they apply at their next launch), and prints, once
per rig, how to move each seat:

1. `rig seat set-cwd <seat>@<rig> --cwd ~/work/seats/<rig>/<seat> --reason "team home"`: the seat's
   next launch uses the new folder; the running one keeps its directory.
2. `rig handover <seat>@<rig> --source rebuild --reason "team home"`: a new occupant in the new
   folder, with the seat's durable context (address, queue, history and skills stay). For a blank
   conversation instead: `rig seat launch <seat>@<rig> --fresh --stop`.

Don't `rig down` the rig between the two steps: that resumes the old conversation in the old
directory. What the handover carries is OpenRig's context, not the harness's native conversation.
An old clone in `~/work/<name>` stays where it is; omarig says once that it now uses
`projects/<name>/repo`, and keeps its `/CLAUDE.md` exclude line up while it is there.

A rig created before it had the team rules doesn't get them by a move: its startup files are the
ones it was created with. `rigs up` names it each time it runs; create it again (`omarig rig down <rig> --delete`,
then `omarig rigs up`, with new conversations) to give its seats the rules.

## What stays open

Run in a real VM (Omarchy, OpenRig 0.7.13, 2026-12-02): `omarig rigs up --example` with the
template; what a Claude seat loads (one file, the `CLAUDE.md` in its folder with the culture and the
team rules, and no project file); the rules reaching a new conversation after
`omarig rig down <rig> --delete` and `rigs up`; the rights on `specs` and `reviews` (only the lead's
refused write came from Claude's permissions, two seats declined a forbidden write on their own);
moving a seat with `set-cwd` and a handover back into the folder it knew, which kept its address and
a pending queue item.

Still open, only checked against stubs or the docs:
- moving a seat into a folder Claude hasn't seen: the handover stops at Claude's question whether to
  trust the folder ([gotchas](dev/gotchas.md#openrig)), so the two steps above can fail for an old
  rig; how to get past the question hasn't been tried;
- the note `rigs up` prints for a rig started before `team_home`;
- a Codex seat, which omarig doesn't install, and the team rules in its instructions.
