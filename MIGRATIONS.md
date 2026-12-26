# Migrations

What to change in your team rigs repo when you update omarig. Each section belongs to the
omarig version that brings the change. omarig keeps working without it until the version the
section names, and `omarig doctor` tells you while something is left to do.

## 0.4: new names for the folder keys of `rigs.yaml`

Three keys of `rigs.yaml` have new names. They mean the same as before, are valid at the same
places and are checked the same way:

| Old name | New name | Where |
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
repo for omarig 0.4". It makes the renames, shows you the diff and leaves the commit to you.

Or by hand, on your computer:

1. Update omarig first: `omarig self-update`, or `omarig setup` if you pulled the omarig repo
   yourself. An older VM helper reads only the old names and ignores the new ones, so a renamed
   `seat_access:` would not restrict its seats until the helper is new.
2. Rename whole keys only. `shared_dirs` is part of `seat_shared_dirs`, so a plain
   search-and-replace of `shared_dirs` turns `seat_shared_dirs` into `seat_vm_shared_dirs`,
   which omarig doesn't know. Rename `seat_shared_dirs:` first, then `shared_dirs:` and
   `project_dirs:` where each starts a line (after its indent), for example in a search that
   matches `^\s*shared_dirs:`. Comments that name the old keys can change the same way.
3. Commit, then `omarig rigs pull` (or `omarig rigs push <path>` for a local clone) and
   `omarig rigs up`.
4. `omarig doctor`: the warning about old key names is gone.
