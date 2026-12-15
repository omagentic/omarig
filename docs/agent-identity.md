# Agent identity: a machine account for your agents

Agent teams need to do real git work: clone, pull, push branches, open pull or merge requests,
comment on issues. They need an identity on GitHub or GitLab for that.

**That identity must never be your personal account.** omarig gives agents their own account (a
*machine account*), with its own, smaller permissions. This guide explains why, then sets it up
step by step for GitHub and GitLab.

---

## Best practices

1. **Never use your personal account for agents.** Don't put your SSH key or a personal token into
   the VM.
   - Your account can usually do far more than the agents need: other repos, admin settings, org
     membership, deleting things.
   - Every action would look like *you* did it.
   - You can't approve your own pull request, so human review of agent work loses its meaning.
2. **Create a separate machine account** for automation.
   - GitHub's Terms of Service explicitly allow one free machine account in addition to your
     personal account. A human registers it and is responsible for it.
   - On GitLab, prefer GitLab's own machine identities (service accounts, project or group access
     tokens). See [GitLab](#gitlab) for availability.
3. **One machine account per team, or per VM.**
   - Permissions then match exactly what that team works on.
   - Revoking access affects one team only.
4. **Least privilege.**
   - Grant the account access only to the repos the team works on.
   - Use the *Write* role (GitHub) or *Developer* role (GitLab). Never *Admin*, *Maintainer*,
     *Owner* or org owner.
5. **Short-lived, narrow tokens.**
   - Fine-grained tokens limited to selected repos and the permissions below.
   - Always set an expiry date. 90 days is a good default.
   - Renew the token before it expires: `omarig git-setup github|gitlab …` again or
     `omarig forge-login`.
6. **Protect the default branch.** This is the real boundary, not the token:
   - the machine account may push branches and open pull/merge requests
   - it may not push to `main`, merge, force-push, delete branches or change settings
   - at least one approval by a human is required, ideally enforced via CODEOWNERS
7. **Secure the account itself.**
   - Use its own email address (e.g. a `+agents` alias of a team mailbox).
   - Enable two-factor authentication and keep the recovery codes in your team's password manager.
   - Only the VM's SSH key and the token live in the VM. The account's password and 2FA never do.
8. **Decide whose name is on the agents' commits.** The commit author is `GIT_USER_NAME` and
   `GIT_USER_EMAIL` in `config.env`, independent of the account that pushes. `omarig git-setup`
   offers your name and GitHub's noreply address: the commits count for your profile, your real
   address stays private, and the pull requests still come from the machine account. To make
   every agent commit stand out instead, set both to the machine account.
9. **Revoke on suspicion.** If a VM may be compromised:
   - remove its SSH key from the machine account and revoke the token
   - rebuild the VM (`omarig self-destroy && omarig setup`)
   - your personal account is not affected

---

## What goes where

| Credential | Lives in | What the agents can do with it | Set up with |
|---|---|---|---|
| Machine account token (fine-grained) | VM only (gh/glab config, mode 0600) | In the repos selected in the token, within its permissions and until it expires: clone, fetch and push over HTTPS, also for `git@` URLs (GitHub and GitLab, after `git-setup github\|gitlab` or `forge-login github\|gitlab`), open and comment on pull/merge requests, read and write issues. Merging into the default branch only where no branch rule stops it. Nothing in other repos, no settings, no workflows | `omarig git-setup github\|gitlab`, `omarig forge-login github\|gitlab` |
| The VM's SSH key (`~/.ssh/id_ed25519` in the VM) | VM only | Only git: clone, fetch and push, in **every** repo of the account you add it to, with no expiry. No pull requests, no API. On GitHub not needed: git uses the token above. On GitLab, git uses this key only if you choose it in `git-setup gitlab` (for a dedicated machine account; [GitLab](#gitlab)). For other git servers that offer nothing but SSH, add it as a deploy key for one repo, not to an account | the machine account's SSH keys, or a repo's deploy keys |
| Machine account password, 2FA | your password manager | nothing: they never enter the VM | – |
| Your personal account | your laptop only | nothing: you review and merge the agents' pull requests with it | – |
| Your own account's token (only if you choose it in `git-setup`) | VM only | everything you can do in the selected repos, including merging, and branch rules don't stop it, because your bypass is theirs too | `omarig git-setup github`, after a warning |

**Which access git uses depends on the host and the URL** in `RIGS_REPO_URL` and `rigs.yaml`. On
GitHub and GitLab, `git-setup github|gitlab` and `forge-login github|gitlab` set git up with the
token, and both forms, `git@<host>:<owner>/<repo>.git` and `https://<host>/<owner>/<repo>.git`,
go over HTTPS with it: no SSH key and no `git-token` needed. On other hosts, an HTTPS URL needs
`omarig git-token <host>`, and an SSH URL (`git@<host>:…`, `ssh://`) the VM's SSH key (print it
with `omarig shell cat .ssh/id_ed25519.pub`). For each host, git in the VM uses the access you set
up last, for `rigs pull`, `rigs up` and every other git command; `omarig doctor` shows which one.
When `rigs pull` or `rigs up` can't clone, its first line says what to run.

---

## GitHub

### The quick way: `omarig git-setup github`

```bash
omarig git-setup github <org>/<repo> [<org>/<repo> …]
```

It needs `gh` on your computer, signed in as you (`gh auth login`; to invite the machine account
into the organization also `gh auth refresh -h github.com -s admin:org`), and repos that belong
to an organization (a free one is enough; see step 2 for why). Admin rights are needed only for
inviting, giving write access and protecting the branch; without them, `git-setup` does the rest
and says what an admin has to do. GitHub offers branch rules for private repos only on paid
plans; without them the machine account could merge, and `git-setup` says so. It checks all of
that before it changes anything, then:

1. asks for the machine account's login; if you don't have one yet, it tells you how to create
   it. If you enter your own account, it explains what the agents could then do and asks again
2. asks for the name and email on the agents' commits: Enter takes your name and GitHub's
   noreply address, or you type the agents' own (`config.env` and the VM)
3. invites the machine account to the organization as a member and gives it write access to the
   repos (membership is needed: a fine-grained token can only be made for an organization its
   account belongs to), and warns if the organization's base permission lets members see every
   repo
4. shows a prefilled token form for the machine account, where you only pick the repos, and asks
   you to paste the token (input hidden). By default an organization owner approves each such
   token; `git-setup` shows the link
5. signs `gh` and git in the VM in with it (git over HTTPS, also for `git@github.com:` URLs)
6. checks from the VM that the agents can read and push, and offers a ruleset on the default
   branch (step 5 below) in which only you may bypass; with your own account it offers none,
   because your bypass would be the agents' too

You need both accounts in your browser: add the machine account under your profile picture →
*Add account*, then one click switches between them. At each step `git-setup` says which account
to switch to and what to do, opens the page when you press Enter, and waits until the invitation
is accepted. Each step asks before it changes something and is skipped when it's already done, so
you can run it again to renew the token or add a repo. The steps below explain what it does, and how to do it
by hand.

### 1. Create the machine account

1. Sign out of GitHub, or use a private browser window.
2. Sign up with a dedicated email address. Choose a name that shows what it is, e.g.
   `<org>-agents` or `<team>-bot`.
3. Enable two-factor authentication (*Settings → Password and authentication*). Store the recovery
   codes in your team's password manager.
4. Only if the agents' commits should carry the machine account's name instead of yours: note
   its noreply email (*Settings → Emails*, "Keep my email address private"), of the form
   `<id>+<login>@users.noreply.github.com`, and put it into `config.env` as `GIT_USER_EMAIL`, the
   account name as `GIT_USER_NAME`.

### 2. Give it access to the right repos

- **In an organization:** invite the machine account as a member, create a team (e.g. `agents`),
  and give the team the *Write* role on the selected repos only. Membership is required: GitHub
  offers an organization as a fine-grained token's resource owner only to its members, and a
  collaborator of a single repo can't push with such a token. Set the organization's base
  permission to *No permission* if members shouldn't see every repo.
- **In a personal repo:** a fine-grained token only reaches repos of its resource owner, so the
  machine account's token can't reach repos of your personal account. Move them into an
  organization, or use a classic token (broader: it reaches every repo the account can see;
  [repos of several owners](#repos-of-several-owners)).

The organization must allow fine-grained personal access tokens for its repos (*Organization
settings → Personal access tokens*). If token approval is required, an org owner has to approve the
token from step 3.

### 3. Create a fine-grained token

While logged in as the machine account: *Settings → Developer settings → Personal access tokens →
Fine-grained tokens → Generate new token*.

| Field | Value |
|---|---|
| Resource owner | the organization that owns the repos |
| Expiration | 90 days (or less) |
| Repository access | *Only select repositories*: the team's project repos |
| Contents | Read and write |
| Pull requests | Read and write |
| Issues | Read and write (optional, if agents work with issues) |
| Metadata | Read-only (set automatically) |
| Everything else | No access. In particular no *Administration*, *Workflows* or *Secrets* |

Leaving out *Workflows* means agents can't change CI pipelines (`.github/workflows/`). That's
intentional: CI often has access to deployment secrets.

### 4. Sign in the VM

```bash
omarig forge-login github                 # github.com
omarig forge-login github github.example.com   # GitHub Enterprise Server
```

Paste the token when prompted. The input is hidden, and the token travels over SSH stdin into the
VM. omarig then shows which account `gh` is signed in as. That must be the machine account.
Like `git-setup github`, it also sets git in the VM up over HTTPS with the token, for
`git@github.com:` and `ssh://git@github.com/` URLs too, so the VM needs no SSH key.

### 5. Protect the default branch

In each repo (or org-wide via *rulesets*), for `main`:
- require a pull request before merging, with at least one approval
- require approval of the most recent push: otherwise the agents could push to someone else's
  pull request and approve it themselves. If you push to a pull request yourself, you can't
  approve it then; merge it with your bypass
- require review from code owners (with a `CODEOWNERS` file naming humans)
- block force pushes and deletion
- don't add the machine account to any bypass list

### Repos of several owners

A fine-grained token covers the repos of one resource owner: one user or one organization, and
omarig keeps one token per host. If the team's GitHub repos (those you give `git-setup github`,
`RIGS_REPO_URL` and the repos in `rigs.yaml`) belong to more than one owner, the agents reach only
the token owner's repos; for the others git and `gh` fail with a 403 or "not found".
`git-setup github` and `omarig doctor` tell you when that's the case. Either:

- move the repos into one organization (a free one is enough), or
- use a classic token and sign the VM in with it: `omarig forge-login github`. It is broader: it
  reaches every repo the machine account can see.

---

## GitLab

GitLab has built-in machine identities. Which one is available depends on your instance and plan:

| Option | What it is | Availability |
|---|---|---|
| **Group or project access token** | GitLab creates a bot user for the token automatically | GitLab Self-Managed: all tiers. GitLab.com: Premium/Ultimate |
| **Service account** | a dedicated non-human account managed by a group owner | GitLab.com: created by top-level group owners. Check your plan |
| **Separate user account** | a regular account used only for automation | check your instance's terms of use first. On self-managed instances, your admins decide |

Check the [GitLab token overview](https://docs.gitlab.com/security/tokens/) for the current state of
your instance.

### The quick way: `omarig git-setup gitlab`

```bash
omarig git-setup gitlab                                        # gitlab.com, no check
omarig git-setup gitlab <group>/<project> [<group>/<project>…]  # checks these projects
omarig git-setup gitlab --host gitlab.example.com <group>/<sub>/<project>   # self-managed
```

It needs nothing on your computer. It reminds you to invite a dedicated machine account (step 1
below), asks `Use a token for git (recommended)? [Y/n]` (`n`: the VM's SSH key, step 2), names
the token page and the list of rights, signs the VM in with the token as `forge-login` does
(steps 3 and 4), and sets git up for that choice. With projects named, it reads each one once
from the VM (`git ls-remote`) and names its branch rules (step 5); without, it names step 5 in
general. omarig checks no membership or role: the first push shows it. Run it again to renew
the token: it asks before replacing a sign-in. The steps below explain what it does, and how to
do it by hand.

Which URLs git in the VM uses depends on the choice in step 2:

| Choice | `git@<host>:…` and HTTPS URLs |
|---|---|
| Token (default) | both go over HTTPS with the token; `git-setup gitlab` sets this up, no key and no `git-token` |
| SSH key (`n`) | `git@<host>:…` goes over SSH with the VM's key on the agents' account; use `git@` URLs then |

With a token you create yourself, `omarig forge-login gitlab [host]` signs `glab` in and sets git
up over HTTPS with the token, the same as the token choice.

### Setup

1. **Create the identity** using the best option from the table. A dedicated machine account must
   be invited, role *Developer*, to every project the agents work on; inviting it once to the
   group is easier. With your own account there is nothing to invite.
2. **SSH key (optional):** only for a dedicated machine account, never your own. Add the VM's
   public key to the account (*Edit profile → Access → SSH keys → Add new key*), then answer `n`
   to the token question of `git-setup gitlab`. Bot users of access tokens can't hold SSH keys: they use the token
   (step 3) and need no key.
3. **Token:** create it at `https://<host>/-/user_settings/personal_access_tokens` (*Edit profile →
   Access → Personal access tokens*), with an expiry date. Pick one of two types; `forge-login`
   accepts both.
   - **Classic** (*Generate token → Legacy token*): scopes `api` and `write_repository`. For
     access tokens: role *Developer*. Group and project access tokens always use this type.
   - **Fine-grained** (*Generate token → Fine-grained token*): choose the team's projects there,
     then these permissions. *User* is on the *User* tab, the other three on *Group and
     project*. `git-setup gitlab` and `forge-login gitlab` print the same list:

     | Resource | Permission | Why |
     |---|---|---|
     | User | Read, on the *User* tab | `GET /user`, the check after sign-in |
     | Project | Read | `glab` looks the project up first |
     | Merge Request | Create, Read, Update | open, read, comment and edit merge requests |
     | Code | Download, Push | Git over HTTPS, the default (`git-setup gitlab` or `forge-login gitlab`) |

   - Fine-grained tokens are personal access tokens and need GitLab 19.2 or later. Older
     self-managed instances use the classic scopes.
   - Leave out *Merge Request: Approve* and *Merge*: merging stays with a human (step 5).
   - With GitLab Duo (Ultimate), *Add permissions with Duo* on the same page opens the
     [Permissions Assistant](https://docs.gitlab.com/auth/tokens/permissions_assistant/): paste the
     list, and it selects the permissions. Check them before you generate the token.
   - *Code* is needed for Git over HTTPS (the default of `git-setup gitlab`, and `forge-login gitlab`); with the SSH key of step 2 it is not.
   - GitLab's docs: [classic tokens](https://docs.gitlab.com/user/profile/personal_access_tokens/),
     [fine-grained tokens](https://docs.gitlab.com/auth/tokens/fine_grained_access_tokens/),
     [fine-grained REST](https://docs.gitlab.com/auth/tokens/fine_grained_access_tokens_rest/),
     [fine-grained other](https://docs.gitlab.com/auth/tokens/fine_grained_access_tokens_other/),
     [scopes](https://docs.gitlab.com/security/tokens/access_token_scopes/).
4. **Sign in the VM:**
   ```bash
   omarig forge-login gitlab                       # gitlab.com
   omarig forge-login gitlab gitlab.example.com    # self-managed
   ```
5. **Protect the default branch** (*Settings → Repository → Branch rules*):
   - allowed to merge: *Maintainers*
   - allowed to push: *No one*
   - code owner approval required
   - in merge request approval settings, prevent approval by the author

### Your own account instead of the agents'

With your own account or a project or group access token, step 1 of `git-setup gitlab` falls away: there is nothing to invite. With your own account, the agents get what you get:

- they reach every repo you can reach;
- branch rules don't stop you: the default branch rule lets Maintainers merge;
- you can't approve your own merge requests, so an approval by you means nothing;
- the audit log shows your account.

A project or group access token needs no second account: create it under *Settings → Access tokens*
of the project or group, with role *Developer*, and use it as the token of step 3. Its bot user can't
hold an SSH key, so it uses the token path.

---

## Claude account

Claude Code in the VM signs in once (`omarig login`), and every seat uses that sign-in. Every agent
can read it, so it should not be your personal Claude account if you can avoid it:

- Use an account meant for the agents. If the VM is compromised, you revoke that one sign-in, and
  the agents' usage doesn't eat into your own limits.
- `omarig login` and `omarig login --token` both sign in through the browser. The account you
  sign in with there is the one the agents use, so pick the agents' account in that step.
- After a suspected compromise, revoke the token in the Claude account and sign in again.

---

## Check and maintain

| Task | Command |
|---|---|
| Which account the VM uses | `omarig doctor` (section *Machine account*) or `omarig shell omarig-vm forge-status` |
| Which access git uses | `omarig doctor` shows it for each host. On GitHub or GitLab without the token of `git-setup` or `forge-login` (e.g. `git-token`, or the VM's SSH key), it warns and names the command to switch; it also says when the GitHub repos belong to [several owners](#repos-of-several-owners) |
| Renew the token | `omarig git-setup github\|gitlab …` and say yes to replacing the token; otherwise create a new token and run `omarig forge-login …`; then revoke the old token |
| Try it out | `omarig shell gh pr list --repo <org>/<repo>` or `glab mr list --repo <group>/<project>` |
| Revoke access | remove the SSH key and revoke the token at the machine account; for a full reset rebuild the VM |
