# The test list

The steps are in [test-list.tsv](test-list.tsv), always the same and in this order. `run_list.py` runs
them; don't type them yourself. A failed step doesn't stop the run: only the steps that need it are
skipped.

| Id | Step | Mode |
|---|---|---|
| H01 | platform and tool facts | auto |
| H02 | `tests/smoke.sh` in the work clone: the static and stubbed tests | auto |
| H03 | the one-line installer, twice, into the run folder | swap |
| H04 | `vm add omarig-host-test`, the web UI add-on, `setup` | swap |
| H05 | `setup` again: nothing changes | swap |
| H06 | `doctor` | auto |
| H07 | the sign-in to Claude Code in the test VM | user |
| H08 | the example team starts | auto |
| H09 | `tests/smoke.sh --vm omarig-host-test --herdr --restart` | auto |
| H10-… | the main commands on the test VM, one step each | auto |
| H11 | `self-update` | swap |
| H12 | the protected files are as they were | auto |

H04 turns the web UI on because H09 opens it: one port, on this computer's `127.0.0.1` only.

## The columns

| Column | Meaning |
|---|---|
| `platforms` | where the step can run |
| `mode` | `auto`: runs by itself. `swap`: changes the protected files, so it runs inside `swap.sh guard` after a yes. `user`: the person types it |
| `needs` | steps that must have passed |
| `modules` | the files of `lib/cmd` the step covers |
| `prerequisite` | tools that must be there; `ssh-include` is omarig's line in `~/.ssh/config` |
| `limit` | seconds until the step is ended and counts as failed |
| `command`, `expected` | what runs and when it passes. `$WORK`, `$INST`, `$RUN`, `$VM` and `$SKILL` are set by `run_list.py` |

## The results

| Result | Meaning |
|---|---|
| `ok` | passed |
| `fail` | the command failed or ran over its limit |
| `skip` | could not run: a step it needs didn't pass, or something is missing on this computer. The reason is in the report |
| `out` | not in the chosen scope |
| `not run` | the run ended before it |

## The scopes

| Scope | What runs |
|---|---|
| `all` | the whole list |
| `previous` | what changed in the installed version since the one before it; the same as `last 1` |
| `last x` | what changed over the last x versions |

Versions are the release tags `vX.Y.Z`. Commits after the newest tag count as a version of their own.
Git's list of changed files decides, and [scope-map.tsv](scope-map.tsv) says which steps a file needs;
the CHANGELOG is only shown. Three rules keep a narrow scope honest:

- H01, H02 and H12 always run, and the steps a chosen step needs are added.
- A changed file that no rule names selects the core steps: H05, H06 and every H10 step.
- The third column of the map names what no step covers; the report repeats it.

## Not covered

The Omarchy hotkey and bar icon (only against stubs, in H02), `omarig uninstall`, `self-destroy` of the
default VM, Windows, and the commands named in the third column of the map.
