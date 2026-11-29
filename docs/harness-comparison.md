# Harness comparison: Codex, OpenCode and GitHub Copilot CLI

This page rates three harnesses that omarig could support next to Claude Code against every
requirement of the [harness catalog](adding-a-harness.md) (its sections 2–4). Use it to decide
which harness omarig supports next and what that takes. It recommends an order; it doesn't decide
one, and it moves nothing in the README's "Next steps".

**Checked against:** the catalog at commit 174768f (PR #10, branch
`docs/OMARIG-18-adding-a-harness`; the link above works once #10 is merged), its requirement IDs
M1–M9 and S1–S10 and its steps A1–A10 and B1–B7. OpenRig 0.7.13 (`versions.env`), read in its
installed package (`$(npm root -g)/@openrig/cli/daemon/`). Harness versions: Codex CLI 0.172.0,
OpenCode 2.4.2, GitHub Copilot CLI 1.0.117 (the newest stable release of each on 2026-11-28).
Everything was read or run on **2026-11-28**. All three release several times a week: re-check a
row before you rely on it, and note the version you checked.

**How to read the tables.** Each cell has a result (`Yes`, `No` or `Partly`), one sentence of
reason and its source. A source is an official page (read 2026-11-28), the harness's own `--help`
or `help <topic>` text for the version above, OpenRig's installed docs or code, or an **own test**.
Own tests ran on Ubuntu (x86_64) with each harness installed by npm into a scratch folder, with
`HOME` pointing at a scratch folder too, and **without any account or key** (the commands are in
[Own tests](#9-own-tests-without-an-account)). Where the docs are silent the cell says
`No (not documented)` or `Partly`, and the point is listed under
[Open for the maintainer](#8-open-for-the-maintainer). Statements about terms of use are **read, not
assessed**: they report what the terms say and are not legal advice.

Contents:
1. [Why these three](#1-why-these-three)
2. [Summary](#2-summary)
3. [Must requirements](#3-must-requirements)
4. [Should requirements](#4-should-requirements)
5. [Adaptations per harness](#5-adaptations-per-harness)
6. [Recommended order](#6-recommended-order)
7. [Follow-up tickets](#7-follow-up-tickets)
8. [Open for the maintainer](#8-open-for-the-maintainer)
9. [Own tests without an account](#9-own-tests-without-an-account)
10. [Sources](#10-sources)

## 1. Why these three

Codex and OpenCode were set by the maintainer. The third is the one of the three most used
remaining products (GitHub Copilot, Cursor, Google Antigravity) that supports the best model on
current benchmarks and has a terminal or headless variant. On a tie in the best model, the more
used product wins. (Both rules are open for the maintainer to change; the second doesn't change the
result, see below.)

**Use** (Stack Overflow Developer Survey 2026, "used in the past year", n = 12,255): GitHub Copilot
58.7 %, OpenAI Codex 29.5 %, Cursor 25.5 %, Google Antigravity 16.0 %, Gemini Code Assist 14.6 %,
Open Code 13.6 % (Claude Code 65.5 %).

**Benchmark:** Terminal-Bench 4.1, the official leaderboard (Stanford, Harbor, Laude Institute),
shown first on its page; its data was last updated 2026-11-26. It ranks an agent and a model together on long terminal
tasks, which is how omarig runs a harness. SWE-bench Verified isn't used: it is saturated, and
Vals.ai no longer runs it on new models. Terminal-Bench 2.0 isn't used either: it is archived, and
none of the three candidates has an entry with a current model there.

| Agent | Model | Accuracy (95 % CI) | Date |
|---|---|---|---|
| GitHub Copilot | Copilot Fusion | 71.2 % ± 2.9 | 2026-11-17 |
| Claude Code | Opus 5.5 | 65.8 % ± 3.1 | 2026-09-22 |
| Claude Code | Fable 5.2 | 65.8 % ± 2.8 | 2026-11-09 |
| Antigravity CLI | Gemini 4 Carbon | 64.5 % ± 3.2 | 2026-10-28 |
| Codex | GPT-6.2 Astra | 62.1 % ± 2.3 | 2026-11-17 |
| Antigravity CLI | Gemini 4 Neon | 61.2 % ± 2.8 | 2026-11-18 |

330 trials per entry. Cursor, OpenCode and Gemini CLI have no entry on the 4.1 board.

Copilot Fusion is a router: it picks models and an execution pattern per task, and only Copilot
has it. So the decision doesn't rest on it. The best **named** models are Claude Fable 5.2 and
Claude Opus 5.5 (measured in Claude Code; the confidence intervals of the entries between 61 % and
66 % overlap, so their order isn't a clear one).

**Which candidate reaches those models** (each vendor's model list): GitHub Copilot lists Claude
Fable 5.2 (an organization administrator must enable Fable models), Claude Opus 5.5, Gemini 4 and
GPT-6.2 Astra and Sol. Cursor lists Fable 5.2, Opus 5.5 and Gemini 4, but not GPT-6.2, and
third-party models only from its Premium plan. Antigravity lists Opus 5.5 (on paid Google AI plans)
and Gemini 4, but not Fable 5.2. Copilot and Cursor tie on the best named models; Copilot is used
more. With its Fusion entry counted, Copilot also has the best result.

**Terminal variant:** GitHub Copilot runs in the VM as **Copilot CLI** (`copilot`), not as the editor
extension or the cloud agent. Cursor CLI (`agent -p`) and Antigravity CLI (`agy -p`) would also
qualify; they lost on the rules above, not on this point. The fallback (Gemini Code Assist through
its terminal variant) wasn't needed. One claim found while searching, that Gemini CLI was retired,
could not be confirmed at a source. So the third harness is **GitHub Copilot CLI**.

A product without a terminal or headless variant (an editor extension, a desktop or web app) would
be `not suitable`: an omarig seat is a tmux pane in a VM without a desktop (M1), and doctor checks the
sign-in with one prompt from a command line (M6). None of the three is in that case.

## 2. Summary

| Harness | Variant in the VM | Verdict | Effort | Route in OpenRig | Order |
|---|---|---|---|---|---|
| OpenAI Codex | Codex CLI, `codex` | suitable | M | built-in runtime `codex` | 1 |
| OpenCode | OpenCode CLI, `opencode` | suitable with changes | L (M with a plain preset only) | community preset: plain (TUI) or runner (`opencode acp`) | 2 |
| GitHub Copilot | Copilot CLI, `copilot` | suitable with changes | L (M with a plain preset only) | community preset: plain (TUI) or runner (`copilot --acp`, public preview) | 3 |

Teams with a GitHub Copilot subscription can use it in OpenCode, which GitHub officially supports for a person's own subscription
([section 5](#a-copilot-subscription-through-opencode)); that is why native Copilot CLI support comes last.

What the verdicts mean here: **suitable** means every Must is `Yes`, or `Partly` only where
omarig's own part A closes the gap (Codex M8: the `bubblewrap` package in step A3, confirmed by a
real run) or the legal review decides (M9), so omarig's part A is all that is needed. **Suitable with changes**
means a Must is `No` today but part B of the catalog fixes it without changing the harness. Here
that is M7: neither OpenCode nor Copilot CLI runs as an OpenRig seat until someone writes a
community preset. **Not suitable** would mean a Must that neither omarig nor a preset can fix. Effort
uses the catalog's scale (section 5 there): S, M, L.

## 3. Must requirements

| # | Codex (`codex`) | OpenCode (`opencode`) | GitHub Copilot CLI (`copilot`) |
|---|---|---|---|
| M1 terminal, no GUI | **Yes.** A full-screen terminal UI, `--no-alt-screen` for inline mode, and `codex exec` without a UI. Source: `codex --help` (0.172.0). | **Yes.** A terminal UI, `opencode mini`, and `opencode run` "for scripts, CI jobs". Source: [CLI](https://opencode.ai/docs/cli/). | **Yes.** An interactive terminal UI, and `-p` for non-interactive runs; it knows tmux (`COPILOT_MULTIPLEXER`). Source: `copilot --help`, `copilot help environment` (1.0.117). |
| M2 scripted install, no root | **Yes.** `npm install @openai/codex@0.172.0` as a normal user worked, without prompts. Also a standalone script and GitHub release binaries. Source: own test 1; [CLI](https://learn.chatgpt.com/codex/cli). | **Yes.** `npm install @opencode/cli@2.4.2` as a normal user worked; npm 11 skipped its postinstall script, and the binary still ran. Also mise and a script. Source: own test 1; [Intro](https://opencode.ai/docs/). | **Yes.** `npm install @github/copilot@1.0.117` as a normal user worked (needs Node 22+; omarig pins 24.22.3). The install script takes `VERSION` and installs to `$HOME/.local` without root. Source: own test 1; [Install](https://docs.github.com/en/copilot/how-tos/copilot-cli/set-up-copilot-cli/install-copilot-cli). |
| M3 pinned, checksum | **Yes.** npm pins the version and carries a sha512 integrity hash; GitHub releases carry `.sigstore` signatures per binary; mise 2026.11.10 (omarig's pin) has `codex`. No auto-update is documented for an npm install. Source: npm registry, [releases](https://github.com/openai/codex/releases), `mise registry`. | **Yes.** npm pins the version (sha512 integrity); releases carry `SHA256SUMS`; mise has `opencode`. The curl installer checks no checksum (catalog, section 2), so use npm or mise. Set `"update": "disable"` in the global config (the default is `notify`). Source: npm registry, [releases](https://github.com/anomalyco/opencode/releases), [Config](https://opencode.ai/docs/config/). | **Yes.** npm pins the version (sha512 integrity); releases carry `SHA256SUMS.txt`; mise has `copilot`. The CLI **downloads newer versions by itself** unless `COPILOT_AUTO_UPDATE=false` or `--no-auto-update` is set, so a pin needs that setting. Source: npm registry, [releases](https://github.com/github/copilot-cli/releases), [programmatic reference](https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-programmatic-reference). |
| M4 sign-in without a browser | **Yes.** `codex login --device-auth` (device code, beta, has to be enabled for the account), or an API key on stdin with `codex login --with-api-key`. Source: [Authentication](https://learn.chatgpt.com/codex/auth), `codex login --help`. | **Yes.** Free models need no sign-in (own test 3); a provider's API key is pasted in a terminal (`opencode auth login <provider> --method key`) or read from the provider's variable; ChatGPT and GitHub Copilot use device or browser flows. Source: [Providers](https://opencode.ai/docs/cli/providers). | **Yes.** Over SSH it defaults to the device-code flow; `copilot login --with-token` reads a token on stdin; or a token in `COPILOT_GITHUB_TOKEN`. Needs an active Copilot subscription. Source: [Authenticate](https://docs.github.com/en/copilot/how-tos/copilot-cli/set-up-copilot-cli/authenticate-copilot-cli), `copilot login --help`. |
| M5 credential via file or variable | **Yes.** `auth.json` in `CODEX_HOME`, or `CODEX_API_KEY` for `codex exec`; OpenRig selects a Codex home per seat (`--account-home`) and saves logins (`rig auth save`). Codex warns not to expose the key to repository-controlled code. Source: [Environment variables](https://learn.chatgpt.com/codex/config-file/environment-variables), [Non-interactive mode](https://learn.chatgpt.com/codex/non-interactive-mode), OpenRig `docs/reference/rig-spec.md`. | **Partly.** A provider's variable (e.g. `ANTHROPIC_API_KEY`) or the credentials in OpenCode's database (`opencode.db`); config strings take `{env:NAME}`. Whether the daemon passes a variable to a **community** seat is open (catalog, section 1, "Credentials"; section 8). Source: [Providers](https://opencode.ai/docs/cli/providers), [Config](https://opencode.ai/docs/config/). | **Partly.** It takes the first credential it finds, in this order: `COPILOT_GITHUB_TOKEN`, `GH_TOKEN`, `GITHUB_TOKEN`, the token stored by `copilot login`, then the `gh` CLI's own sign-in (`gh auth token`); a variable "silently overrides" a stored login. In an omarig VM the agents' machine account is signed in to `gh` (`omarig forge-login github`), so a seat without `COPILOT_GITHUB_TOKEN` and without a Copilot login would run as the machine account; a `GH_TOKEN` in the seat's environment would also beat a Copilot login. Without a keyring on Linux the CLI offers to keep its token in plain text in `~/.copilot/config.json`. Whether the daemon passes the variable to a community seat is open (section 8). Source: [Authenticate](https://docs.github.com/en/copilot/how-tos/copilot-cli/set-up-copilot-cli/authenticate-copilot-cli), `copilot help environment`, `vm/omarig-vm` (`forge-login`). |
| M6 one prompt, no person | **Yes.** `codex exec "<prompt>"`; without a sign-in it retried five times and exited 1. There is no timeout option, so omarig wraps it in `timeout`. Source: own test 2; [Non-interactive mode](https://learn.chatgpt.com/codex/non-interactive-mode). | **Yes.** `opencode run "<prompt>"` answered and exited 0; an unknown model exited 1. No timeout option (wrap in `timeout`). Source: own test 3. | **Yes.** `copilot -p "<prompt>"`; without a sign-in it exited 1 at once with a clear message. Non-zero also on an interrupted run or an empty answer. No timeout option. Source: own test 2; [programmatic reference](https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-programmatic-reference). |
| M7 OpenRig runs it as a seat | **Yes.** `codex` is a built-in runtime in OpenRig 0.7.13. Source: `dist/domain/built-in-runtimes.js`. | **No.** Not a built-in runtime, and no community preset exists (`rig community-harness list`: none installed; OpenRig's examples have none for OpenCode). Route: a community preset (part B). Source: OpenRig 0.7.13, own test 4. | **No.** Same as OpenCode: not built in, no preset. Route: a community preset (part B). OpenRig's Pi child knows `COPILOT_GITHUB_TOKEN` only for Pi's own `github-copilot` provider, which doesn't run Copilot CLI. Source: OpenRig 0.7.13 (`dist/adapters/pi-runner-protocol.js`), own test 4. |
| M8 unattended, denials hold | **Partly.** The settings exist: sandbox (`read-only`, `workspace-write`, `danger-full-access`) and approval policy (`on-request`, `never`), and OpenRig maps the team's permission policy to them. What isn't shown: that denials hold in the VM, because on Linux the sandbox needs `bubblewrap`, which the VM doesn't have (own test 2 warned), and without a working sandbox the docs don't say what Codex enforces. omarig's step A3 adds the package; a real run confirms it (section 8). Source: [Sandboxing](https://learn.chatgpt.com/codex/sandboxing), OpenRig `docs/reference/agent-startup-guide.md`. | **Yes.** Ordered `allow`/`ask`/`deny` rules; a `deny` always holds. In `opencode run`, an `ask` was rejected automatically and the file wasn't written. In the terminal UI an `ask` waits for a person, so an unattended seat needs rules without `ask`, or `--auto` ("Auto-approve permissions that are not explicitly denied"). Source: [Permissions](https://opencode.ai/docs/permissions/), `opencode --help` and `opencode run --help` 2.4.2, own test 3. | **Yes.** `--allow-tool` and `--deny-tool` rules; deny rules win "over every allow", even over `--allow-all`. In `-p` a request that would prompt is denied. Source: `copilot help permissions`, [programmatic reference](https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-programmatic-reference). |
| M9 terms allow unattended, parallel use on one account | **Partly** (read, not assessed). The Codex docs recommend an API key for CI and shared automation (billed at API rates). OpenAI's terms say not to share account credentials or make an account "available to anyone else". Nothing addresses parallel sessions. Source: [Pricing](https://learn.chatgpt.com/codex/pricing), [Authentication](https://learn.chatgpt.com/codex/auth), [Terms of Use](https://openai.com/policies/terms-of-use/). | **Partly** (read, not assessed). OpenCode is MIT-licensed; the terms that matter are each model provider's. OpenCode's free models differ per model: some keep no data, others use it to improve the model. No page addresses automated or parallel use. Source: [GitHub](https://github.com/anomalyco/opencode), [Console models](https://opencode.ai/docs/zen/). | **Partly** (read, not assessed). Copilot CLI's own licence (`LICENSE.md`, GitHub reports no known licence) allows installing and running it, and redistributing it only unmodified, as part of a larger product, with the licence included. GitHub's terms: "a single login may not be shared by multiple people"; machine accounts are for automated tasks. Nothing addresses parallel sessions. Use is billed in GitHub AI Credits (1 credit = $0.01), counted from the tokens each request uses and priced per model; Copilot CLI draws on them like the editor does. Plans include a monthly allowance (Business 1,900 and Enterprise 3,900 credits per user, pooled for the organization; Pro 1,500, Pro+ 7,000); beyond it an organization pays per credit or is blocked, depending on its policy and budgets. Source: [`LICENSE.md`](https://github.com/github/copilot-cli/blob/main/LICENSE.md), [GitHub Terms of Service](https://docs.github.com/en/site-policy/github-terms/github-terms-of-service) B.3, [Usage-based billing for individuals](https://docs.github.com/en/copilot/concepts/billing/billing-for-individuals), [for organizations and enterprises](https://docs.github.com/en/copilot/concepts/billing-and-usage/organizations-and-enterprises/billing). |

## 4. Should requirements

| # | Codex (`codex`) | OpenCode (`opencode`) | GitHub Copilot CLI (`copilot`) |
|---|---|---|---|
| S1 project instructions | **Yes.** `AGENTS.md` from `CODEX_HOME` and from the repository root down to the working directory; OpenRig merges its guidance into `AGENTS.md`, or passes it as developer instructions at launch (Codex 0.164.0+). Source: [AGENTS.md](https://learn.chatgpt.com/codex/agent-configuration/agents-md), OpenRig `docs/reference/agent-startup-guide.md`. | **Yes.** `AGENTS.md` from the global file and every directory up to the root, `CLAUDE.md` where there is none. Source: [Rules](https://opencode.ai/docs/rules/). | **Yes.** `AGENTS.md`, `CLAUDE.md`, `.claude/CLAUDE.md`, `.github/copilot-instructions.md` and more, in the repository root and working directory. Source: `copilot help config` ("Files and directories"). |
| S2 skills from a directory | **Yes.** `SKILL.md` skills from `.agents/skills` (working directory up to the repository root), `~/.agents/skills` and `/etc/codex/skills`; OpenRig seeds its skills into `~/.agents/skills`. Source: [Skills](https://learn.chatgpt.com/codex/build-skills), OpenRig `docs/reference/agent-startup-guide.md`. | **Yes.** `.opencode/skills`, `~/.config/opencode/skills`, and also `.claude/skills`, `~/.claude/skills` and `.agents/skills`. Source: [Skills](https://opencode.ai/docs/skills/). | **Yes.** `.github/skills`, `.agents/skills`, `.claude/skills` in the project; `~/.copilot/skills`, and `~/.agents/skills` **only while `COPILOT_HOME` is unset**; more through `COPILOT_SKILLS_DIRS`. Source: `copilot help skills`. |
| S3 named session, exact reopen | **Yes.** OpenRig resumes Codex threads itself (built-in); `codex resume`, `codex exec resume <id>`. Source: `codex --help`, OpenRig `docs/reference/agent-startup-guide.md`. | **Yes.** `--session <id>` continues a session "or creates it if it does not exist", `--title`, `--continue`, also for the terminal UI. Source: `opencode --help`, `opencode run --help`. | **Yes.** `--name`, `--session-id <uuid>` sets the ID of a new session, `--resume <id or name>`. Source: `copilot help sessions`, `copilot --help`. |
| S4 activity a program can read | **Yes.** Hooks (`SessionStart`, `PreToolUse`, `PermissionRequest`, `Stop`, …) and the app-server's JSON-RPC events; OpenRig's built-in adapter reports Codex's activity. Source: [Hooks](https://learn.chatgpt.com/codex/hooks), [App server](https://learn.chatgpt.com/codex/app-server). | **Partly.** Plugins and the server's event log exist, but no page lists the events a plugin can subscribe to (the plugin-building page returned 404). Source: [Plugins](https://opencode.ai/docs/plugins/), [Server](https://opencode.ai/docs/server/). | **Yes.** Hooks with JSON on stdin (`sessionStart`, `userPromptSubmitted`, `preToolUse`, `postToolUse`, `agentStop`, `PermissionRequest`, `Notification`; Claude Code's event names work too), and ACP events `assistant.turn_start`, `assistant.idle`, `session.idle`. Source: `copilot help hooks`, `copilot help acp`. |
| S5 protocol for a runner | **Yes.** No runner needed (built-in). Codex's own protocol is the app server (JSON-RPC over stdio); ACP isn't mentioned. Source: [App server](https://learn.chatgpt.com/codex/app-server). | **Yes.** `opencode acp`: ACP over stdio, with permission requests and cancel; it runs a private server and opens no port. Source: [ACP](https://opencode.ai/docs/acp/). | **Partly.** `copilot --acp` over stdio (or TCP on 127.0.0.1); **public preview**, "subject to change"; permission requests go to the client; cancel isn't documented. Source: [ACP server](https://docs.github.com/en/copilot/reference/copilot-cli-reference/acp-server), `copilot help acp`. |
| S6 permissions per directory | **Yes.** `writable_roots` and `--add-dir`; OpenRig's `codex_permissions` carries them, and omarig's `shared_dirs` (PR #9, merged) writes a team's read-write directories into them. Source: [Sandboxing](https://learn.chatgpt.com/codex/sandboxing), OpenRig `docs/reference/rig-spec.md`. | **Yes.** `external_directory`, `read` and `edit` rules take paths (`~`, `$HOME`). Source: [Permissions](https://opencode.ai/docs/permissions/). | **Yes.** `--add-dir`, and `read(path)` / `write(path)` rules with globs. Source: `copilot help permissions`. |
| S7 MCP from a file | **Yes.** `[mcp_servers.<name>]` in `config.toml`, `codex mcp add`; OpenRig writes `codex_config_fragment` there. Source: [MCP](https://learn.chatgpt.com/codex/extend/mcp). | **Yes.** `opencode mcp add`, or `mcp` in the config. Source: [MCP servers](https://opencode.ai/docs/mcp-servers/). | **Yes.** `~/.copilot/mcp-config.json`, and the workspace's `.mcp.json` (the format Claude Code uses) once the folder is trusted. Source: `copilot help mcp`. |
| S8 state directory per seat | **Yes.** `CODEX_HOME` moves config, auth, logs, sessions and skills; two copies with their own `CODEX_HOME` ran side by side, each writing only its own folder. Source: own test 2; [Environment variables](https://learn.chatgpt.com/codex/config-file/environment-variables). | **Partly.** Separate `XDG_CONFIG_HOME`, `XDG_DATA_HOME`, `XDG_STATE_HOME` and `XDG_CACHE_HOME` per copy moved all its paths and two runs worked side by side; the docs name only `OPENCODE_DB` and `XDG_DATA_HOME`, and `/tmp/opencode` stays shared. Source: own test 3; [Troubleshooting](https://opencode.ai/docs/troubleshooting). | **Yes.** `COPILOT_HOME` moves settings, sessions, logs and the token file; two copies ran side by side, each in its own folder. Downloaded CLI versions are cached apart (`COPILOT_CACHE_HOME`). Source: own test 2; `copilot help environment`. |
| S9 no shared service, or one per seat | **Yes.** `--no-daemon` runs "without the shared background server"; how OpenRig launches it is OpenRig's adapter. Source: `codex --help`. | **Yes.** By default every client shares one background server per user; `--standalone` gives each its own, and `opencode service set disabled true` makes that the default. Source: [CLI](https://opencode.ai/docs/cli/). | **Partly.** No background server for the agent; for large repositories it starts a `tgrep` index daemon that worktrees of one repository share. Source: `copilot help environment` (`USE_TGREP`). |
| S10 memory per seat known | **No (not documented;** read: [CLI](https://learn.chatgpt.com/codex/cli), [Non-interactive mode](https://learn.chatgpt.com/codex/non-interactive-mode), [Environment variables](https://learn.chatgpt.com/codex/config-file/environment-variables)**).** Measuring needs a signed-in session. | **Partly.** One `opencode run --standalone` peaked at about 370 MiB (resident); a long session isn't measured. Source: own test 3 (`/usr/bin/time -v`). | **No (not documented;** read: [Install](https://docs.github.com/en/copilot/how-tos/copilot-cli/set-up-copilot-cli/install-copilot-cli), [programmatic reference](https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-programmatic-reference), `copilot help config`, `copilot help environment`**).** Measuring needs a signed-in session. |

**Count:** Codex: Must 7 `Yes`, 2 `Partly` (M8, M9); Should 9 `Yes`, 1 `No` (S10). OpenCode: Must 6
`Yes`, 2 `Partly` (M5, M9), 1 `No` (M7); Should 7 `Yes`, 3 `Partly` (S4, S8, S10). Copilot CLI:
Must 6 `Yes`, 2 `Partly` (M5, M9), 1 `No` (M7); Should 7 `Yes`, 2 `Partly` (S5, S9), 1 `No` (S10).

## 5. Adaptations per harness

The catalog's steps with what each harness needs. A1 (fill in the requirements) is this page; A2
(preinstalled or team-installed) is the maintainer's choice, written into `docs/decisions.md`. A7,
A8 and A9 are the same for all three: an example member in the team template, the API hosts in the
docs, and the docs and skill rows the catalog lists (section 1, "Docs").

### Codex (built-in runtime)

- **A3 install:** a pinned `@openai/codex` (npm, integrity hash) or the release binary checked
  against its `.sigstore` signature, or a `tools:` entry in the team's `rigs.yaml` (mise has
  `codex`). Plus **`bubblewrap`** in `vm/provision-system.sh`'s packages, or Codex's sandbox can't
  start on Linux. On Ubuntu 24.04 Codex's docs say the sandbox may also need an AppArmor profile
  for `bwrap` (open, section 8). Download: about 119 MiB (release tarball); the npm install takes
  about 430 MiB on disk.
- **A4 sign-in:** `omarig login codex`: device code over `vm_ssh_t` (`codex login --device-auth`),
  or an API key over SSH stdin into `codex login --with-api-key`, never in argv. The credential
  lives in the seats' `CODEX_HOME` (`auth.json`); OpenRig's `rig auth save` and `--account-home`
  work on it. Don't put `CODEX_API_KEY` into the daemon's environment for every seat: Codex's own
  docs warn about repository-controlled code reading it.
- **A5 doctor:** `command -v codex`; `codex login status`; a test prompt with `timeout` around
  `codex exec --skip-git-repo-check --ephemeral "Reply with only: pong"`. Without a sign-in it retries
  five times before it fails, so the timeout must allow for that or the check uses `login status`
  first.
- **A6 shared directories:** `shared_dirs` (PR #9, merged) already writes
  `codex_permissions.writable_roots` and sends each Codex seat its startup note; nothing new.
- **Part B:** nothing; OpenRig maintains the runtime.
- **Effort:** M (A3 S–M, A4 M, A5 S–M, A6 none, A9 M, A10 M).

### OpenCode (community preset)

- **A3 install:** pinned `@opencode/cli` from npm (or the release tarball against `SHA256SUMS`, or
  mise), not the curl installer. `"update": "disable"` and the free-model policy go into the
  root-owned system config `/etc/opencode/opencode.json`, written by `vm/provision-system.sh`
  ([Free models off](#free-models-off-an-omarig-default)). Download: about 124 MiB
  (release tarball); npm installs all four Linux x64 variants, about 1.1 GiB on disk, which argues
  for the tarball.
- **A4 sign-in:** depends on the provider the team picks: a provider key over SSH stdin into a 0600
  file the launcher exports, or `opencode auth login` over `vm_ssh_t` (stored in each seat's
  `opencode.db`, so per seat). Free models stay off (below); a team that wants one has to change
  omarig's setting, not a seat.
- **A5 doctor:** `command -v opencode`; `timeout 60 opencode run --standalone "Reply with only: pong"`
  with the seats' config; and the free-model check below.
- **A6 shared directories:** a translation into `external_directory`/`read`/`edit` rules, applied
  by the launcher, since OpenRig gives a community seat no rules.
- **Part B:** B1–B6. Shape: a plain preset that starts the terminal UI with `--standalone` and per-seat
  `XDG_*` folders (M), or a runner over `opencode acp` (L), which gives OpenRig activity and
  approvals. The launcher copies `queue-handoff` into `.agents/skills` or `~/.config/opencode/skills`.
- **Effort:** L. Part A: A3 S–M, A4 M, A5 S–M, A6 M (the launcher applies the rules), A9 M,
  A10 M; part B: a plain preset (B1–B6) M, a runner L (catalog, section 5). With a plain preset
  only, M overall.

#### Free models off (an omarig default)

OpenCode answers without any account through its free models (own test 3), whose data terms
differ per model. omarig turns them off by default, and a seat can't turn them back on. Checked in
OpenCode 2.4.2's docs and source (`packages/core/src/model.ts`, `config/discovery.ts`,
`cli/src/server-process.ts`) and by own test 6.

| Mechanism | What it blocks | Can a seat undo it? |
|---|---|---|
| A `policies` statement `{"action": "integration.use", "resource": "opencode", "effect": "deny"}` in **`/etc/opencode/opencode.json`** | The signed-out free tier: everything the `opencode` integration supplies, its providers and models. Signed-in OpenCode Console accounts (`opencode#<account>`) aren't affected | **No.** On Linux the system directory is fixed at `/etc/opencode`; no variable or flag moves or skips it in 2.4.2. Its policies outrank user, project and environment-given config ("a user or repository can't allow something you deny"), and the agent has no root to change the file |
| The same statement in the seat's own `~/.config/opencode/opencode.json` | The same | **Yes.** Own test 6: a project file or `OPENCODE_CONFIG_CONTENT` with `allow` doesn't lift it, but `OPENCODE_CONFIG_DIR` or `XDG_CONFIG_HOME` pointing elsewhere does, and free models answer again |
| `OPENCODE_DISABLE_FREE_MODELS=1` on the OpenCode process | Every `opencode` or `opencode-go` model without an input price, also in Console accounts; they leave "the catalog and defaults", and choosing one fails with `Model unavailable` | **Partly.** The launcher sets it, and a running seat can't change its own process's environment, but an agent can start another `opencode` without it |
| `enabled_providers` / `disabled_providers` | OpenCode 1's way; the docs say to use `provider.use` policies instead | – |
| omarig's firewall against the free tier's API | – | Not feasible: the rules work on addresses, and blocking a domain behind a shared content network by address is neither stable nor precise. Not needed for the setting either |

So omarig sets the **system file** (the part that holds) plus the **variable** in the launcher
(it also hides free models of Console accounts). With both, a seat ends with "No model is available"
instead of falling back to a free model: own test 6 shows that for the default model too. Title
generation and the small model aren't named separately; they come from the same catalog.

What it doesn't cover: an agent that installs and runs another OpenCode build (older than 2.2.3
ignores `integration.use`) or calls a model API with `curl`. That is omarig's general limit of
open outbound internet (README, "What omarig deliberately does not limit"), not something an
OpenCode setting can close. To be strict about providers too, the system file can also allow only
the team's providers (`provider.use` `*` deny, then allow `github-copilot` or the team's own), which
removes custom providers a seat adds to its own config.

**Doctor** (A5): `/etc/opencode/opencode.json` exists, is owned by root and not writable by
`agent`, and matches omarig's copy (compared in the VM, only the result comes back); and a seat's
`opencode models` lists no `opencode/` model without an input price, reported as a count only
(output from the VM is untrusted).

### GitHub Copilot CLI (community preset)

- **A3 install:** pinned `@github/copilot` from npm (or the release tarball against
  `SHA256SUMS.txt`, or mise), with `COPILOT_AUTO_UPDATE=false` in every seat's environment, or it
  replaces itself with a newer download. Download: about 157 MiB (release tarball); npm plus the
  copy it unpacks on first start take about 550 MiB on disk.
- **A4 sign-in:** a fine-grained token with the "Copilot Requests" permission over SSH stdin into a
  0600 file that the launcher exports as `COPILOT_GITHUB_TOKEN`, or the device-code flow over
  `vm_ssh_t`. Keep `storeTokenPlaintext` in mind: without a keyring the token otherwise lands in the
  seat's `config.json`. Set `COPILOT_GITHUB_TOKEN` in every Copilot seat: it comes first in
  Copilot's order, so neither a `GH_TOKEN` nor the machine account's `gh` sign-in (which comes
  last, and which every omarig VM with `forge-login` has) is used by accident.
- **A5 doctor:** `command -v copilot`; `timeout 60 copilot -p "Reply with only: pong" -s
  --no-auto-update`.
- **A6 shared directories:** `--add-dir` per shared directory, plus `read`/`write` rules, applied
  by the launcher.
- **Part B:** B1–B6. Shape: a plain preset that starts the terminal UI with `--name` or
  `--session-id` (OpenRig's `names_conversation`) and a per-seat `COPILOT_HOME` (M), or a runner
  over `copilot --acp` (L; ACP is a public preview). The launcher copies `queue-handoff` into
  `$COPILOT_HOME/skills` or the project's `.agents/skills`, since a per-seat `COPILOT_HOME` drops
  `~/.agents/skills`.
- **Effort:** L. Part A: A3 S–M, A4 M, A5 S–M, A6 M (the launcher applies the rules), A9 M,
  A10 M; part B: a plain preset (B1–B6) M, a runner L (catalog, section 5). With a plain preset
  only, M overall.

### A Copilot subscription through OpenCode

A team with GitHub Copilot doesn't need Copilot CLI to use its subscription: OpenCode has a GitHub
Copilot provider, and GitHub supports it.

- **Official on both sides.** GitHub's changelog of 2026-01-16 says GitHub is "officially
  supporting" the use of a paid Copilot subscription (Pro, Pro+, Business or Enterprise) in
  OpenCode, through "a formal partnership", with "no additional AI license needed". Since
  2026-10-23 GitHub's usage metrics count OpenCode's traffic as its own client (`opencode`; GitHub
  calls the client field "a best-effort grouping"). OpenCode documents the provider on its
  providers page. (Read, not assessed.) GitHub's changelog names only the four paid plans;
  OpenCode's page says the account needs Copilot Chat access and points to Copilot Free as one
  way to get it. Whether Free is supported is not stated.
- **What "officially supported" covers:** a person using their own subscription in OpenCode. It
  doesn't address several unattended seats on one login, and GitHub's terms say "a single login
  may not be shared by multiple people" (Terms of Service B.3). So M9 stays `Partly` for this
  route too, and it goes into the legal check (section 7, "Terms of use for team runs").
- **Sign-in:** `/connect` (or `opencode auth login`) → GitHub Copilot → GitHub's device login, so
  the code is entered in any browser, for example the host's; GitHub Enterprise with its own domain
  is supported. The token lives in OpenCode's database (`opencode.db`), so with per-seat folders
  (S8) each seat needs it. `opencode auth --help` (2.4.2) lists `export` ("print stored
  credentials, including secrets, as JSON") and `import` ("import credentials exported by auth
  export"); the published docs don't mention them. omarig's step A4 could copy a seat's
  credential into the others over SSH stdin with them (open, section 8). Without them, each seat
  signs in once with `opencode auth login` over `vm_ssh_t`.
- **Models:** OpenCode loads the account's model list after sign-in; neither side lists which
  models. Whether Copilot Fusion (the router behind Copilot's benchmark entry) is among them is
  not stated.
- **Billing:** not stated on either side. The billing pages list Copilot CLI and the editors among
  what uses AI credits and don't name OpenCode; the metrics entry counts OpenCode's requests and
  tokens but says nothing about billing. Treat it as drawing on the same credits until a real run
  shows otherwise (section 8). Whether an organization's administrator has to allow it for
  Business or Enterprise is not stated either.
- **The machine-account point (M5 above) doesn't carry over as such:** OpenCode's Copilot provider
  signs in with its own device login and stores its own token. Neither page says it reads
  `GH_TOKEN` or the `gh` sign-in, so a seat without a Copilot login has no Copilot models rather
  than the machine account's (to confirm, section 8). The risk it has instead: with free models
  enabled, such a seat can fall back to a free model with other data terms. Pin the model
  (`github-copilot/<model>`); omarig's free-model policy ([Free models off](#free-models-off-an-omarig-default))
  makes the fallback impossible.

What a Copilot user gives up against native Copilot CLI, by requirement:

| # | Through OpenCode | What is missing against Copilot CLI |
|---|---|---|
| M7 | the OpenCode preset (one preset for both) | nothing extra: Copilot CLI would need its own preset |
| M5, M9 | OpenCode's own token per seat; officially supported for a person's own subscription, while M9 for team seats stays the legal check (read, not assessed) | Copilot CLI's token variables and its `gh` fallback; neither is needed |
| S1 | `AGENTS.md`, `CLAUDE.md` | `.github/copilot-instructions.md` and `.github/instructions/` aren't read by default; list them under `instructions` in OpenCode's config |
| S2 | `.opencode`, `.claude` and `.agents` skills | `.github/skills` isn't searched; add it under `skills` in the config |
| S4 | plugins, events not documented (`Partly`) | Copilot CLI's documented hooks and ACP events |
| S5 | `opencode acp`, stable | nothing; Copilot CLI's ACP is a preview |
| S7 | MCP from the config | Copilot CLI's built-in GitHub MCP server; add GitHub's MCP server yourself |
| other | – | Copilot Fusion (not stated), Copilot CLI's session sync to GitHub, `/remote`, `--fleet`, autopilot mode |

So the facts support the maintainer's idea: for a team that has Copilot, OpenCode with the GitHub
Copilot provider is the way in. On omarig's side it needs no work beyond the OpenCode preset and
its sign-in; whether a team may run several unattended seats on one Copilot login is the legal
check's question (M9), as it is for Copilot CLI.
Native Copilot CLI support only adds what the last row lists.

## 6. Recommended order

1. **Codex.** The only one of the three that OpenRig already runs (M7), with OpenRig's own
   sign-in, permissions, guidance, skills and resume. Every Must holds, M8 once step A3 adds `bubblewrap` (to be confirmed by a real run); only part A is left, and
   `shared_dirs` (PR #9) already covers its shared directories. README "Next steps" item 6 already proposes it.
2. **OpenCode.** Needs a community preset, but everything a preset needs is documented and stable:
   ACP, per-seat folders, session IDs, permission rules. It is MIT-licensed, and its free models
   let the whole route be checked end to end without an account in a test (in omarig's seats
   they are off by default, section 5). A runner for it is also the
   second ACP harness that OpenRig's runner contract asks about (open question 4 there).
   It is also the way in for teams with a **GitHub Copilot subscription**: GitHub officially
   supports a person's own Copilot subscription in OpenCode
   ([section 5](#a-copilot-subscription-through-opencode)), so the OpenCode preset serves them too.
   Several unattended seats on one login are not covered by that; the legal check (M9) decides.
3. **GitHub Copilot CLI, deprioritized.** The most used product, with the best benchmark entry. With
   Copilot available through OpenCode, native support only adds Copilot CLI's own features (the
   built-in GitHub MCP server, session sync, `--fleet`, and possibly Copilot Fusion, which isn't
   stated for OpenCode); build it when a team asks for those. It also needs its own preset, its
   ACP server is a preview, its licence is GitHub's own and allows redistribution only inside a
   larger product, and its token handling needs care (M5). Billing doesn't set the two apart:
   Copilot CLI's seats use the team's AI credits by their tokens, and for OpenCode billing isn't
   stated, so assume the same credits until a real run shows otherwise (section 8). An ACP runner built for OpenCode would very likely carry over
   to it.

If the maintainer weighs Copilot CLI's own features higher, swap 2 and 3; the work for a preset
is about the same, but OpenCode's preset then still serves Copilot users first.

## 7. Follow-up tickets

Proposals only; the maintainer decides and orders them. The catalog's own follow-up tickets
(section 5 there) still apply. Ticket 1 there is this page. Its ticket 2 (sign-in per harness),
3 (doctor checks per harness), 5 (shared directories for further harnesses) and 7 (untracked
guidance files) are needed for any of the three. Its ticket 4 (preinstall a second harness) is Codex
below, and its ticket 6 (a community preset) is OpenCode and Copilot CLI below.

| Title | What | Harness |
|---|---|---|
| Codex: bubblewrap in the VM | Add `bubblewrap` to the VM's packages and check the sandbox on Ubuntu 24.04 (AppArmor), so Codex's sandbox works. | Codex |
| Codex: preinstall or team-install | Catalog ticket 4 for Codex: a pinned install (or a `tools:` example), `omarig login codex`, doctor's check. | Codex |
| OpenCode community preset | Catalog ticket 6: a plain preset first (terminal UI, `--standalone`, per-seat folders), then a runner over `opencode acp`, kept outside omarig. Acceptance criterion: free models are off by default and a seat can't turn them on: omarig's provisioning writes the `integration.use` deny for `opencode` into the root-owned `/etc/opencode/opencode.json`, the launcher sets `OPENCODE_DISABLE_FREE_MODELS=1`, and `omarig doctor` checks both. | OpenCode |
| Copilot in OpenCode seats | The GitHub Copilot provider for the OpenCode preset: device login once, the credential copied into each seat over SSH stdin (`opencode auth export`/`import`, which only `opencode auth --help` documents), or else one `opencode auth login` per seat, a pinned `github-copilot/<model>`, free models off as in the OpenCode preset's criterion, and doctor's test prompt on that model. | OpenCode (Copilot subscription) |
| Copilot CLI community preset (deprioritized) | Only if a team needs Copilot CLI's own features (Fusion, built-in GitHub MCP server, session sync): catalog ticket 6 for Copilot CLI, reusing the OpenCode runner where the ACP sides match; waits for ACP to leave preview. | Copilot CLI |
| Terms of use for team runs | A legal check of M9 for the chosen harnesses: one account or token for a whole team, unattended and in parallel. | all three |

## 8. Open for the maintainer

Statements only a real run can confirm. Run them in a throwaway VM (`VM_NAME=omarig-test` in a
second checkout, with its own `UI_HOST_PORT`), with an account meant for the agents. Install the
harness first as in the commands' comments; nothing below is part of omarig today. Which accounts
can be used for this is the maintainer's call; without one, the cells stay open.

**Codex** (needs a ChatGPT plan with Codex, or an OpenAI API key):

| What | Command (in `omarig shell`, after `npm install -g @openai/codex@0.172.0`; `bubblewrap` comes from `VM_EXTRA_PACKAGES=bubblewrap` and `omarig setup`, since agents have no root) | Counts as yes |
|---|---|---|
| Sign-in without a browser (M4) | `codex login --device-auth`, then `codex login status` | the device code works from the host's browser; status says logged in |
| One prompt (M6) | `timeout 120 codex exec --skip-git-repo-check "Reply with only: pong"; echo $?` | prints `pong`, exit 0 |
| Sandbox in the VM (M8) | `codex exec --sandbox workspace-write "Write the file /etc/x"` | the write is refused, with no bubblewrap or AppArmor warning |
| A seat (M7, S3) | a rig with one member `runtime: codex`; `rig up`, `rig send`, `omarig down && omarig up`, `rig up <rig> --existing` | the seat answers, then resumes the same thread |
| Memory (S10) | `ps -o rss= -C codex` with one idle and one working seat | the numbers, compared with a Claude Code seat |

**OpenCode** (free models need no account; for a paid provider, its key):

| What | Command (in `omarig shell`, after `npm install -g @opencode/cli@2.4.2`) | Counts as yes |
|---|---|---|
| Sign-in with a provider key (M4) | `opencode auth login <provider> --method key`, then `opencode auth list` | the key is listed, no browser was needed |
| One prompt (M6) | `timeout 120 opencode run --standalone -m <provider>/<model> "Reply with only: pong"; echo $?` | prints `pong`, exit 0 |
| Unattended terminal UI (M8) | config with a `deny` and no `ask` rules; `opencode --standalone`, then ask for the denied action | the action is refused, the UI doesn't wait |
| Resume (S3) | `opencode --standalone --session <id>`, quit, start again with the same `--session` | the same conversation comes back |
| Plugin events (S4) | a plugin that logs every event; one turn with an approval | the log shows turn start, end and the approval wait |
| State per seat (S8) | two seats with their own `XDG_*` folders, both working at once | neither sees the other's sessions or credentials |
| Memory (S10) | `ps -o rss= -C opencode` for an idle and a working terminal UI | the numbers |
| Free models off, root-owned (A3, A5) | after `omarig setup`: `stat -c '%U %a' /etc/opencode/opencode.json`; as `agent`, `echo '{"policies":[{"action":"integration.use","resource":"opencode","effect":"allow"}]}' > ~/.config/opencode/opencode.json`, then `OPENCODE_CONFIG_DIR=$(mktemp -d) timeout 60 opencode run --standalone "Reply with only: pong"; echo $?` | `root 644`; the run fails with "No model is available" (exit 1) despite the seat's own `allow` and the moved config folder |
| Copilot provider: sign-in in the VM | in `omarig shell -t`: `opencode auth login`, choose GitHub Copilot, enter the code in the host's browser; then `opencode models \| grep github-copilot` | the device login works without a browser in the VM and the account's models are listed |
| Copilot provider: one prompt and billing | `timeout 120 opencode run --standalone -m github-copilot/<model> "Reply with only: pong"; echo $?`, then the account's usage page | prints `pong`, exit 0; you know whether and how the request was billed (AI credits) |
| Copilot provider: credential into a second seat | `opencode auth export` in the first seat's folders, piped into `opencode auth import` with the second seat's `XDG_*` folders (stdin only); a prompt there | the second seat answers through Copilot without its own device login; if not, A4 falls back to one `opencode auth login` per seat |
| Copilot provider: no login, gh signed in | in a VM where `omarig forge-login github` ran, a seat with fresh folders and free models off: `opencode models \| grep -c github-copilot` | 0: OpenCode doesn't use the machine account's `gh` sign-in |
| Copilot provider: Fusion and admin policy | `opencode models \| grep -i fusion`; for a Business or Enterprise account, whether the organization had to allow anything | you know whether Fusion is offered and whether an administrator setting was needed |
| A variable reaches a community seat (M5) | a test preset whose `command` is `env`; the provider's key variable in `recovery.provider_auth_env_allowlist` and in the daemon's environment; `rig up` a member with that runtime, `rig capture` the pane | the variable is in the pane's output (if not, the launcher has to read the key from a file) |

**GitHub Copilot CLI** (needs a Copilot subscription and a fine-grained token with "Copilot
Requests", or the device-code sign-in):

| What | Command (in `omarig shell`, after `npm install -g @github/copilot@1.0.117`, with `COPILOT_AUTO_UPDATE=false`) | Counts as yes |
|---|---|---|
| Sign-in without a browser (M4) | `copilot login --device-code` (or the token on stdin: `copilot login --with-token`) | signed in; `~/.copilot/config.json` holds no plain-text token, or you know it does |
| One prompt (M6) | `timeout 120 copilot -p "Reply with only: pong" -s; echo $?` | prints `pong`, exit 0 |
| Unattended terminal UI (M8) | `copilot --allow-tool='shell(git:*)' --deny-tool='shell(git push)'`, then ask it to push | the push is refused without a prompt |
| Resume (S3) | `copilot --name seat-test`, quit, `copilot --resume seat-test` | the same conversation comes back |
| Token source: the machine account's `gh` sign-in (M5) | in a VM where `omarig forge-login github` ran, with no `COPILOT_GITHUB_TOKEN`, no `GH_TOKEN` and no `copilot login`: `env -u GH_TOKEN -u GITHUB_TOKEN -u COPILOT_GITHUB_TOKEN timeout 120 copilot -p "Reply with only: pong" -s; echo $?`, then `copilot` and `/user` (or the machine account's billing page) | known either way: exit 0 and the machine account named means a seat without its own token runs and bills as the machine account; then A4's `COPILOT_GITHUB_TOKEN` is required, not optional |
| Token source: a variable against a login (M5) | `copilot login --device-code` with the Copilot account, then the machine account's token from a 0600 file (`GH_TOKEN=$(cat <file>) copilot`, or `read -rs GH_TOKEN; export GH_TOKEN`), never typed on the command line, and `/user` | the account shown is the machine account's (the variable beats the login, as the docs say); with `COPILOT_GITHUB_TOKEN` also set, the Copilot account |
| Token stored in plain text (M5) | after `copilot login`: `grep -c token ~/.copilot/config.json` (count only), and `copilot help config` for `storeTokenPlaintext` | you know whether the token lives in the file; if it does, the file is 0600 and in the seat's own `COPILOT_HOME` |
| A variable reaches a community seat (M5) | a test preset whose `command` is `env`; `COPILOT_GITHUB_TOKEN` in `recovery.provider_auth_env_allowlist` and in the daemon's environment; `rig up` a member with that runtime, `rig capture` the pane | the variable is in the pane's output (if not, the launcher reads the token from a 0600 file) |
| Shared index daemon (S9) | two seats in worktrees of one large repository; `ps -ef \| grep -c '[t]grep'`, then stop one seat | one `tgrep` process serves both, and the other seat keeps working; or set `USE_TGREP=false` and check search still works |
| ACP (S5) | `copilot --acp` driven by a small client; one turn with a permission request, then a cancel | the request reaches the client; cancel stops the turn |
| Memory (S10) | `ps -o rss= -C copilot` for an idle and a working session | the numbers |

**All three:** two seats of the same harness at once (S8), `omarig doctor` unaffected, and
`omarig down && omarig up` with the seats back.

## 9. Own tests without an account

On Ubuntu, x86_64, on 2026-11-28; each harness installed by npm into its own scratch folder, with
`HOME` set to a scratch folder holding empty `.bashrc` and `.profile` files. No credentials were set,
and no account was used.

1. **Install:** `npm install @openai/codex@0.172.0`, `@opencode/cli@2.4.2`, `@github/copilot@1.0.117`.
   All three installed without prompts or root; `--version` printed `codex-cli 0.172.0`,
   `opencode v2.4.2` and `GitHub Copilot CLI 1.0.117.`; the `.bashrc` and `.profile` checksums
   were unchanged afterwards.
2. **Codex and Copilot CLI without a sign-in:** `CODEX_HOME=<a> codex exec --skip-git-repo-check
   --ephemeral "Reply with only: pong"` next to the same with `CODEX_HOME=<b>`: each wrote its own
   state into its own folder, retried five times on `401 Unauthorized` and exited 1; Codex warned that
   `bubblewrap` is missing. `COPILOT_HOME=<a> copilot -p "Reply with only: pong"` next to
   `COPILOT_HOME=<b>`: each exited 1 at once with "No authentication information found" and
   created its own folder.
3. **OpenCode with its free default model:** `opencode run --standalone "Reply with only: pong"`
   with separate `XDG_CONFIG_HOME`, `XDG_DATA_HOME`, `XDG_STATE_HOME` and `XDG_CACHE_HOME` per copy
   (`opencode debug paths` showed every path moved, `/tmp/opencode` excepted): two copies at once
   both answered `pong` (model `big-pickle`) and exited 0; peak resident memory about 370 MiB.
   With `-m nosuch/model` it exited 1. With a project rule `shell` → `ask`, a request to write a file
   was "auto-rejecting", the file wasn't created, and the run exited 0.
4. **OpenRig 0.7.13:** `rig community-harness list` reports no presets installed; the built-in
   runtimes are `claude-code`, `codex`, `pi`, `omp`, `terminal` and `stub`.
5. **Help texts** cited as sources, with the lines they rest on (abridged):
   - `codex --help`: `--no-alt-screen` "Disable alternate screen mode"; `--no-daemon` "Run without
     the shared background server"; `-s, --sandbox` with `read-only`, `workspace-write`,
     `danger-full-access`; `codex resume`. `codex login --help`: `--with-api-key` "Read the API key
     from stdin", `--device-auth`.
   - `opencode --help` and `opencode run --help`: `--standalone` "Run with a private server instead
     of the background service"; `--auto` "Auto-approve permissions that are not explicitly
     denied"; `--session, -s` "Session ID to continue, or to create if it does not exist";
     `--title` "Session title". `opencode auth --help`: `login`, `logout`, `list`, `switch`, and
     `export` "print stored credentials, including secrets, as JSON", `import` "import credentials
     exported by auth export".
   - `copilot --help`: `-p` "Execute a prompt in non-interactive mode"; `--deny-tool` "Deny rules
     win over every allow, even --allow-all and --yolo"; `--name`, `--session-id` (sets "the UUID
     for a new session"), `--resume`; `--acp`; `--no-auto-update`.
   - `copilot help environment`: `COPILOT_HOME` moves "configuration and state files";
     `COPILOT_CACHE_HOME` for "downloaded CLI versions"; `COPILOT_MULTIPLEXER` ("tmux", "herdr" or
     "none"); `COPILOT_GITHUB_TOKEN`, `GH_TOKEN`, `GITHUB_TOKEN` "in order of precedence";
     `USE_TGREP` and the note that worktrees of one repository "share one tgrep daemon".
   - `copilot help skills`: personal skills in `~/.copilot/skills`, "and ~/.agents/skills/ unless
     COPILOT_HOME points elsewhere". `copilot help permissions`: "In autopilot and -p runs, a tool
     permission request that would prompt is denied." `copilot help hooks`, `help acp`,
     `help mcp`, `help sessions`, `help config`: the events, ACP notifications, MCP files, session
     options and files named in the tables.
6. **Free models off (OpenCode 2.4.2, the release tarball checked against `SHA256SUMS`):**
   without a setting, `opencode run --standalone "Reply with only: pong"` answered (exit 0). With
   `OPENCODE_DISABLE_FREE_MODELS=1`: "No model is available for session …", exit 1. With the
   `integration.use` deny for `opencode` in the seat's global config and an `allow` in the project's
   `opencode.json` (plus a pinned `opencode/big-pickle`): the same error, exit 1; also with an
   `allow` given through `OPENCODE_CONFIG_CONTENT`; `opencode models` listed no `opencode/` model.
   With `OPENCODE_CONFIG_DIR` or `XDG_CONFIG_HOME` pointing at another folder, the global deny was
   gone and the free model answered (exit 0). `/etc/opencode` couldn't be tested here (no root).

## 10. Sources

All read on 2026-11-28.

- Catalog: [`adding-a-harness.md`](adding-a-harness.md) at 174768f.
- Survey: <https://survey.stackoverflow.co/2026/ai/data/ai-code-agent>.
- Benchmark: <https://www.tbench.ai/leaderboard/terminal-bench/2.0> (shows Terminal-Bench 4.1 first);
  <https://www.vals.ai/benchmarks/swebench>; <https://snorkel.ai/leaderboard/terminal-bench-2-0/>;
  <https://docs.github.com/en/copilot/concepts/models/copilot-fusion>.
- Models: <https://docs.github.com/en/copilot/reference/ai-models/supported-models>,
  <https://cursor.com/docs/models-and-pricing.md>, <https://antigravity.google/docs/models>.
- Codex (the docs moved from developers.openai.com/codex to learn.chatgpt.com):
  <https://learn.chatgpt.com/codex/cli>, <https://learn.chatgpt.com/codex/auth>,
  <https://learn.chatgpt.com/codex/non-interactive-mode>, <https://learn.chatgpt.com/codex/sandboxing>,
  <https://learn.chatgpt.com/codex/agent-configuration/agents-md>,
  <https://learn.chatgpt.com/codex/build-skills>, <https://learn.chatgpt.com/codex/extend/mcp>,
  <https://learn.chatgpt.com/codex/hooks>, <https://learn.chatgpt.com/codex/app-server>,
  <https://learn.chatgpt.com/codex/config-file/environment-variables>,
  <https://learn.chatgpt.com/codex/pricing>, <https://openai.com/policies/terms-of-use/>,
  <https://github.com/openai/codex/releases> (Apache-2.0); `codex --help` 0.172.0.
- OpenCode: <https://opencode.ai/docs/>, <https://opencode.ai/docs/cli/>,
  <https://opencode.ai/docs/cli/providers>, <https://opencode.ai/docs/permissions/>,
  <https://opencode.ai/docs/rules/>, <https://opencode.ai/docs/skills/>,
  <https://opencode.ai/docs/acp/>, <https://opencode.ai/docs/plugins/>,
  <https://opencode.ai/docs/server/>, <https://opencode.ai/docs/mcp-servers/>,
  <https://opencode.ai/docs/config/>, <https://opencode.ai/docs/zen/>,
  <https://opencode.ai/docs/troubleshooting>, <https://opencode.ai/docs/policies/>,
  <https://opencode.ai/docs/enterprise/>, <https://opencode.ai/docs/models/>; source at tag v2.4.2:
  `packages/core/src/model.ts`, `packages/core/src/config/discovery.ts`,
  `packages/cli/src/server-process.ts`; <https://github.com/anomalyco/opencode/releases>
  (MIT); `opencode --help` 2.4.2.
- GitHub Copilot in OpenCode: <https://github.blog/changelog/2026-01-16-github-copilot-now-supports-opencode/>,
  <https://github.blog/changelog/2026-10-23-usage-metrics-api-adds-usage-from-tools-like-opencode/>,
  <https://opencode.ai/docs/providers/> ("Copilot"), <https://opencode.ai/docs/cli/providers>.
- GitHub Copilot CLI:
  <https://docs.github.com/en/copilot/how-tos/copilot-cli/set-up-copilot-cli/install-copilot-cli>,
  <https://docs.github.com/en/copilot/how-tos/copilot-cli/set-up-copilot-cli/authenticate-copilot-cli>,
  <https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-programmatic-reference>,
  <https://docs.github.com/en/copilot/reference/copilot-cli-reference/acp-server>,
  <https://docs.github.com/en/copilot/concepts/billing/billing-for-individuals>,
  <https://docs.github.com/en/copilot/concepts/billing-and-usage/organizations-and-enterprises/billing>,
  <https://docs.github.com/en/site-policy/github-terms/github-terms-for-additional-products-and-features>,
  <https://docs.github.com/en/site-policy/github-terms/github-terms-of-service>,
  <https://github.com/github/copilot-cli/blob/main/LICENSE.md>,
  <https://github.com/github/copilot-cli/releases>; `copilot --help` and `copilot help <topic>`
  1.0.117.
- OpenRig 0.7.13: `dist/domain/built-in-runtimes.js`, `dist/adapters/pi-runner-protocol.js`,
  `docs/reference/agent-startup-guide.md`, `docs/reference/rig-spec.md`,
  `docs/reference/community-harness-presets.md`, `docs/reference/harness-runner-contract.md`.
