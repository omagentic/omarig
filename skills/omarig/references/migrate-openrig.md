# Moving an existing OpenRig setup into omarig

Goal: the user's rigs live in **their own team rigs repo** (format: `templates/team-rigs/` in the
omarig repo), and omarig loads it into the VM. omarig itself is not forked or changed.

Ground rules:
- `~/.openrig` on the host is **read-only** for you. Never start, stop or change the host's OpenRig
  daemon or rigs without asking.
- Only specs move: `rig.yaml`, culture files, agent specs (`agent.yaml` + guidance/skills), context
  files. Never copy the database, transcripts, queue, `accounts/`, `secrets/` or tokens.
- The kernel rig is not migrated; OpenRig creates it in the VM.

## 1. Inventory (read-only)

| Where rigs can be | How to read them |
|---|---|
| `~/.openrig/specs/<rig>/` | spec directory with `rig.yaml`, `CULTURE.md`, `agents/` |
| a project or config repo | `grep -rl --include='*.yaml' 'version: "0.2"' <dir>`, files with `pods:` |
| only in OpenRig's database (no spec directory anywhere) | `rig export <rig> -o <tmp>/rig.yaml`. Needs the host daemon; `rig ps` tells whether it runs. If not, ask before starting it, or leave that rig out |

List rigs with `rig ps` if the daemon runs, else from `~/.openrig/topology/rigs/` (names only).

**Where the seats really ran.** The spec's `cwd` can differ from reality (`rig up --cwd`, `rig seat
set-cwd`). Read the actual directories, read-only, before deciding anything:

```bash
rig ps --nodes --rig <rig> --json                      # daemon running
sqlite3 "file:$HOME/.openrig/openrig.sqlite?mode=ro" \
  "select n.logical_id, n.cwd from nodes n join rigs r on r.id = n.rig_id where r.name = '<rig>'"
```

For each project repo found that way, check what the VM would not see:
`git -C <path> status --short` (uncommitted), `git -C <path> branch -vv` (branches without
upstream or ahead of it). Report them; the user decides whether to commit and push first.

Also note (read-only): `rig config get topology.root` (works without the daemon) for the rig's
`LEARNED.md`, team working files under `~/.openrig/workspace/`, and open queue items. None of this
is part of the spec.

Show the user what you found and ask which rigs to move and where the new repo should live (a
local path; a remote comes later). If the host rig still runs, say that it should be stopped once
the VM team takes over, so two teams don't work on the same branch.

## 2. Create the repo

Without the host daemon, `rig ps` and `rig export` fail with "Daemon not running"; the sqlite query
in step 1 still works.

Copy the skeleton from `$OMARIG_ROOT/templates/team-rigs/` (`rigs.yaml`, `README.md`, `hooks/`, `context/`),
without `rigs/example-team` and the example agents. Put each rig's whole spec directory at
`rigs/<rig>/` so its relative refs (`agent_ref: "local:agents/…"`, `culture_file`) stay valid.
Agents shared by several rigs may move to top-level `agents/` (then fix their `agent_ref`).

## 3. Rewrite for the VM

The VM user is `agent`, home `/home/agent`. Go through every rule; report each change to the user.

| Found | Rewrite to |
|---|---|
| actual `cwd` (from step 1) = host path inside a git repo | add the repo to `rigs.yaml` → `repos:` (`name`, `url` from `git -C <path> remote get-url origin`, `ref` = a branch that exists on the remote, usually the default branch; a local-only branch makes the clone fail; work that exists only locally can continue in the VM only after the user pushes it, then that branch can be the `ref`), then `cwd: "~/work/<name>[/<subdir>]"` |
| actual `cwd` = host path that is not a git repo | ask: omarig only clones git repos. Suggest creating one |
| relative `cwd` in the spec (e.g. `"."`) | always replace it with the actual directory from step 1, mapped as above. In the VM a relative cwd resolves against a staging copy of the rigs repo (`~/.local/state/omarig/rigs/<rig>/`), never against a project |
| actual `cwd` = the spec directory | ask: in the VM that is inside `~/rigs`, and files the agents write there block `omarig rigs pull`. Suggest a project repo as above |
| `env:` with host paths (e.g. `CLAUDE_CONFIG_DIR: /home/<user>/.openrig/accounts/…`) | remove, and say what it changes: a rig with its own Claude account then uses the VM's single sign-in (`omarig login`). Ask which account the VM should use |
| host paths in prose (CULTURE, guidance, startup files), e.g. `/home/<user>/.openrig/workspace/…` | the same path under `/home/agent` (OpenRig's home in the VM is `/home/agent/.openrig`; `~/` works only where OpenRig or a shell expands it). The files behind it don't move by themselves: offer to copy them over SSH, creating the target first: `omarig shell mkdir -p <dir>`, then `scp -F "$(omarig ssh-config)" <files> lima-<VM_NAME>:<dir>/` |
| `env:` with tokens or secrets | remove, never commit; tell the user how they reach the VM (`omarig login --token`, `forge-login`) |
| agent `imports: - ref: path:…/@openrig/cli/daemon/specs/<rest>` | `ref: path:/home/agent/.local/share/omarig/openrig-specs/<rest>` (stable link to OpenRig's bundled specs in the VM) |
| other `path:` refs to host files | copy the target into the repo and use `local:<relative path>` |
| `runtime:` other than `claude-code`/`terminal` | flag it: only Claude Code is installed in the VM |
| `permission_policy` | keep what the spec has. None set means OpenRig's default floor; changing it (e.g. `builtin:auto` per rig in `rigs.yaml`) is the user's decision, so ask |

Then check that no host path is left:

```bash
grep -rn -e /home/ -e /Users/ -e .openrig/ <repo> | grep -v /home/agent/
```

Every hit needs a rewrite or a question to the user.

## 4. `rigs.yaml`

List the rigs in start order (`name`, `spec: rigs/<rig>/rig.yaml`, optional `permission_policy`)
and the project repos. Format and comments: the template's `rigs.yaml`.

## 5. Commit and connect to omarig

Commit (needs a git identity on the host; the commit is the user's, no AI attribution trailers):

```bash
git -C <repo> init -b main && git -C <repo> add -A && git -C <repo> commit -m "Rigs migrated from OpenRig"
```

Try it in the VM without a remote first. In `$OMARIG_ROOT/config.env`:
`RIGS_LOCAL_PATH=<repo>`. Then (show each command, run when the user agrees):

```bash
omarig rigs push          # host clone → VM ~/rigs over SSH, validates rigs.yaml
omarig rigs up            # clones project repos, starts the rigs
omarig open <rig>         # seats as tabs on the host
```

Project repos are cloned with the agents' git access: their **machine account** needs access to
them (`docs/agent-identity.md`). A clone failure in `rigs up` usually means it hasn't. A team that
pushes branches and opens pull/merge requests needs write access (GitHub: Write; GitLab: Developer)
and `! omarig git-setup github|gitlab <org>/<repo>` (guided) or `! omarig forge-login github|gitlab` (own token), not only read access.

There is no reliable check on the host: `rig spec validate` can't resolve the VM paths. Validation
happens in the VM during `omarig rigs push` / `rigs up`; read their output.

`RIGS_LOCAL_PATH` and `RIGS_REPO_URL` don't mix silently: a later `omarig rigs pull` replaces a
pushed state with the remote one. Say so when both are set.

For the team: the user creates the repo on their git host, pushes it, gives the machine account
read access, sets `RIGS_REPO_URL` (and `RIGS_REPO_REF`) in `config.env`, runs `omarig setup` and
`omarig rigs pull`.

## 6. What does not move

Tell the user: conversations, transcripts, queue items and the seats' memory start fresh in the
VM. A rig's `LEARNED.md` (in `$(rig config get topology.root)/rigs/<rig>/`) is not part of the
spec; offer to copy it into the repo's `context/`.
