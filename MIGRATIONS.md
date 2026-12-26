# Migrations

What to change in your files when you update omarig: your `config.env`, your team rigs repo's
`rigs.yaml` and the rest of that repo. Each section belongs to the omarig version that brings
the change. omarig keeps working without it until the version the section names, and
`omarig doctor` tells you while something is left to do.

Sections for versions you skipped all apply; start at the one after your version
(`omarig version` shows the installed one, `git -C <your omarig clone> describe --tags` the
checkout's). Each section has the same four parts: `config.env`, `rigs.yaml`, your team repo,
and what you do by hand. A table's first column is the text to look for in that file. Steps
marked "Optional:" are yours to choose.

## 0.4 (from 0.3)

Rename three keys in your team repo's `rigs.yaml`; the old names keep working until omarig 1.0.

### config.env

Optional: keep your seats compacting at 40 %. The new default is 70 %, and the first `omarig setup`
after the update changes `SEAT_COMPACT_PERCENT=40` in your file to `70` once and says so. Any other
value stays, and a missing line now means 70. If you want 40 back, do it after that setup. Ask
Claude Code on your computer (omarig skill): "Keep my seats compacting at 40 %". Or by hand:
`omarig config set SEAT_COMPACT_PERCENT 40`, then `omarig setup`.

The new settings `DIFF_PORT_FORWARD` and `DIFF_HOST_PORT` need no step: without their lines the
diff add-on is off.

### rigs.yaml

Three keys of `rigs.yaml` have new names. They mean the same as before, are valid at the same
places and are checked the same way:

| Look for | Change to | Where |
|---|---|---|
| `shared_dirs` | `vm_shared_dirs` | top level |
| `project_dirs` | `repo_dirs` | top level and under a rig |
| `seat_shared_dirs` | `seat_access` | under a rig |

The old names keep working until omarig 1.0. Until you rename them, `omarig rigs pull`,
`omarig rigs up`, `omarig setup` and `omarig doctor` print which ones your file still uses. A
file with both names at one place (`shared_dirs:` and `vm_shared_dirs:` at the top, say) stops
`omarig rigs up` until you delete one of them.

Before and after (the values stay as they are):

```yaml
# before                              # after
shared_dirs: [...]                    vm_shared_dirs: [...]
project_dirs: [specs, reviews]        repo_dirs: [specs, reviews]
rigs:
  - name: my-team
    project_dirs: [specs]             repo_dirs: [specs]
    seat_shared_dirs: {...}           seat_access: {...}
```

Ask Claude Code on your computer (omarig skill): "Rename the old folder keys in my team rigs
repo for omarig 0.4". It shows you the changes, makes them when you agree and leaves the commit
to you.

Or by hand, on your computer:

1. Update omarig first: `omarig self-update`, or `omarig setup` if you pulled the omarig repo
   yourself. An older VM helper reads only the old names and ignores the new ones, so a renamed
   `seat_access:` would not restrict its seats until the helper is new.
2. Rename whole keys only. The name `shared_dirs` is part of `seat_shared_dirs`, so a plain
   search-and-replace of `shared_dirs` turns `seat_shared_dirs` into `seat_vm_shared_dirs`,
   which omarig doesn't know. Rename `seat_shared_dirs:` first, then `shared_dirs:` and
   `project_dirs:` where each starts a line (after its indent), for example in a search that
   matches `^\s*shared_dirs:`. Comments that name the old keys can change the same way.
3. Commit, then `omarig rigs pull` (or `omarig rigs push <path>` for a local clone) and
   `omarig rigs up`.
4. Run `omarig doctor`: the warning about old key names is gone.

New and optional, no step: `rig_shared_dirs` under a rig (folders for that rig's seats only,
with the same entries as `vm_shared_dirs`), a rig's own `team_home`, `repo_dirs` and `repos`,
`rig_agents_md_additional` (a rig's own rules file added to `team-home/AGENTS.md`),
`seat_herdr_status` (which seats report to herdr-app) and `docs: true` on a `vm_shared_dirs`
entry (a folder the diff add-on shows under **Documents**).

### Your team repo

Ask Claude Code on your computer (omarig skill): "What do I have to change after updating
omarig?". It lists these optional steps and makes the ones you agree to. Or by
hand:

Optional: the template's projects have a third folder, `spikes/` (`repo_dirs: [specs, spikes,
reviews]`), where the implementer writes its spike results. Your repo keeps its folders until
you add `spikes` to its `repo_dirs` yourself. If you add it, copy the template's lines that go
with it too: the `spikes` entries under `seat_access`, and the spike sentences in
`agents/implementer/guidance/role.md` (where a spike is written), `agents/lead/guidance/role.md`
and `agents/reviewer/guidance/role.md` (where they read one). Without them no role knows the
folder.

Optional: the template's `team-home/AGENTS.md` has new rules. A new team gets them; copy them into
your own `team-home/AGENTS.md` if you want them:

- rule 6, `Use pnpm instead of npm; allow install scripts only per project in pnpm-workspace.yaml.`
- the end of rule 3: write results for the person you work for to read (Markdown, a clear title,
  what and why first), in the folders the startup note marks.

### By hand

Nothing to do.

## 0.3 (from 0.2)

Nothing to do unless your own scripts call `omarig shell` with several words.

### config.env

Nothing to do. Only new installs get `UI_PORT_FORWARD=off` as the default; a missing line still
means on, so your install keeps its web UI. Optional: to switch it off, `omarig addon disable
web-ui`, then `omarig setup`.

### rigs.yaml

Nothing to do.

### Your team repo

Nothing to do. (The template's `hooks/post-pull.sh` has a new comment only; a copy in your repo
keeps working.)

### By hand

Ask Claude Code on your computer (omarig skill): "What do I have to change after updating
omarig?" and tell it where you keep your scripts. It names what to change and
edits a file only when you ask. Or by hand:

With several words, `omarig shell` now passes each word on unchanged, so `omarig shell ls
'~/work'` lists a folder named `~/work` (no `~` expansion). Write one quoted command line
instead. A single argument is unchanged. Look in your shell aliases, your scripts and the team
repo's hooks for `omarig shell`:

| Look for | Change to |
|---|---|
| `omarig shell ls '~/work'` (several words) | `omarig shell 'ls ~/work'` (one quoted command line) |

## 0.2 (from 0.1)

Nothing to do.

### config.env

Nothing to do (no setting changed between the two versions).

### rigs.yaml

Nothing to do.

### Your team repo

Optional: `rigs/<team>/layout.yaml` sets the tabs and panes of `omarig open <rig> --panes`.
Ask Claude Code on your computer (omarig skill): "What do I have to change after updating
omarig?", or copy it by hand from the template's
`rigs/example-team/layout.yaml`. Without it, `--panes` uses the default.

### By hand

Nothing to do.
