# Team rigs

This repository holds our team's OpenRig rigs for [omarig](https://github.com/omagentic/omarig).

| Path | What |
|---|---|
| `rigs.yaml` | manifest: project repos (cloned to `~/work/<name>` in the VM), tools for the agents (installed with mise) and rigs in start order |
| `rigs/<name>/rig.yaml` | rig spec (RigSpec 0.2, `rig export` format) and its `CULTURE.md` |
| `agents/<role>/` | agent specs, referenced as `agent_ref: "local:…"` (they may also live next to a rig, e.g. `rigs/<name>/agents/`) |
| `context/` | optional context packs |
| `hooks/post-pull.sh` | optional, runs in the VM after every `omarig rigs pull` / `rigs push` |

Use it with omarig: set `RIGS_REPO_URL` in omarig's `config.env`, then `omarig rigs pull && omarig
rigs up`. To try local changes first: `omarig rigs push <this clone> && omarig rigs up`.
The agents' own git account needs read access to this repo.

To let the seats read or write a directory without an approval prompt each time, list it under
`shared_dirs` in `rigs.yaml` (the template has a commented example). `omarig rigs up` creates a missing
directory itself, owner only; an existing one is left as it is. omarig also tells each seat about its
directories, so no role file needs a line for them.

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
| `spec` | `req` | yes | clarifies a task and writes its specification (`docs/specs/<task>.md`) |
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
