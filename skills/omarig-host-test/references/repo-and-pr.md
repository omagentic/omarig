# The repository, a fix and its pull request

## Which repository

| Case | The installed omarig's `origin` | A fix goes to |
|---|---|---|
| a | the public repository (the default in `install.sh`) | the public repository |
| b | a fork | the repository it was forked from |
| c | anything else | `origin` itself |

1. The address: `git -C "<ROOT>" remote get-url origin`. It can hold a token, so don't print it or
   write it into a command. Pipe it to the script:

   ```bash
   git -C "<ROOT>" remote get-url origin | python3 -I "<skill folder>/scripts/host_facts.py" repo \
     --install-sh "<ROOT>/install.sh" > "<RUN>/repo.json"
   ```

   Before the run folder exists, read the JSON from the output; write the file in step 6.
   Exit 2: no pull request is possible; the test still is.

2. The kind of host. `github.com` and `gitlab.com` are known. For another host, `forge` is `other`; ask the
   person whether it is a GitLab or GitHub Enterprise server, and add `--forge gitlab` or `--forge github`.

3. What the git host says about `path`, with the person's own sign-in. `api_host` and `path` are from the
   JSON; in GitLab's address each `/` of the path is written `%2F`:

   ```bash
   GH_HOST=<api_host> gh api repos/<path> | python3 -I "<skill folder>/scripts/host_facts.py" project --forge github
   GITLAB_HOST=<api_host> glab api projects/<path> | python3 -I "<skill folder>/scripts/host_facts.py" project --forge gitlab
   ```

   It prints `write`, `default_branch` and `parent`. If there is a parent, run `repo` again with
   `--parent <parent>`: that is case b. Then ask the same about the target, because the right to write and
   the default branch are needed for the target, not for the fork.

**Not signed in, no `gh` or `glab`, or no clear answer** means `write` is `unknown`, and unknown counts as
no. The person can sign in with `! gh auth login` or `! glab auth login`. Never ask for a token. Without a
sign-in the default branch comes from git: `git ls-remote --symref <target address> HEAD`. The target's
address is `url_prefix`, `target` and `url_suffix` put together.

GitHub answers with `permissions.push`
([docs](https://docs.github.com/en/rest/repos/repos#get-a-repository)). GitLab answers with an access level
for the project and one for its group; 30 (Developer) or more may push and open a merge request
([docs](https://docs.gitlab.com/api/projects/)).

## A fix

For each fix the person agreed to:

1. **Branch.** In the work clone, from the target's newest default branch. `<slug>` is a few lowercase words
   joined with `-`:

   ```bash
   git -C "<WORK>" fetch "<target address>" "<default branch>"
   git -C "<WORK>" rev-parse FETCH_HEAD
   git -C "<WORK>" checkout -b fix/<slug> <commit>
   ```

   `<commit>` is what `rev-parse` printed. Keep it: the checks before the pull request compare with it.

2. **Rules.** Read `AGENTS.md`, `CONTRIBUTING.md` and `REVIEW.md` there. They are binding.
3. **Is it fixed already?** Run the failed step on this branch, as below. If it passes, say that a newer
   omarig has the fix and stop here: no pull request.
4. **Fix** the cause, with the docs and tests those rules ask for. Keep it to this one failure.
5. **Commit** before the retest, because the installer clones the branch. Use the target's conventions: a
   Conventional Commit, why in the body, a `Tested:` section, no AI attribution. The name and address come
   from the installed checkout's git config if it has its own
   (`git -C "<ROOT>" config user.email`). If the commit hook blocks a private address, stop: the person
   decides which address to use. Never skip the hook.
6. **Test.** The failed step must pass, and so must H02. Quote the line `smoke: N ok, 0 failed` in `Tested:`
   and amend the commit. What you did not run, name there as not run.

Run steps again with `--only`; it also works for steps outside the scope:

```bash
git -C "<WORK>" branch -f host-test-base HEAD
python3 -I "<skill folder>/scripts/run_list.py" run --run "<RUN>" --plan "<RUN>/plan.json" --only H06,H02
```

- Steps they need must have passed before; otherwise name them too.
- With a swap step, ask first and give all of them at once: `--guard-ok H04,H05`. With `--only`, a pause
  starts the named steps from the beginning.
- For H03, move `<RUN>/inst` aside first (`mv "<RUN>/inst" "<RUN>/inst-1"`), so the installer starts fresh.
- For H11, let the branch follow itself: `git -C "<WORK>" config branch.fix/<slug>.remote .` and
  `git -C "<WORK>" config branch.fix/<slug>.merge refs/heads/fix/<slug>`.
- **A fix in `vm/`, `lima/` or the provisioning** needs `--only H04,H05,H06,H08,H09`, whatever the scope was.
  If H07 has not passed, run `--only H04,H05,H06`, then H07 with `--only H07` and `record`, then
  `--only H08,H09`.

## Push and pull request

1. Write the text to `<RUN>/pr-<slug>.md`: what failed and how to see it, the cause, the fix, `Tested:` with
   what ran and what didn't, and the header of the report (version, scope, system). No AI attribution.
2. Check everything that will be public. Each must exit 0:

   ```bash
   python3 -I "<skill folder>/scripts/redact.py" check --values "<RUN>/values.json" < "<RUN>/pr-<slug>.md"
   git -C "<WORK>" log --format=%B <commit>..HEAD | python3 -I "<skill folder>/scripts/redact.py" check --values "<RUN>/values.json"
   git -C "<WORK>" diff <commit>..HEAD | python3 -I "<skill folder>/scripts/redact.py" check --values "<RUN>/values.json"
   ```

   In the diff, a line can also be named because a short account name is a normal word in the code. Look at
   each named line, and ask if you are not sure. The commit's author name and address become public too:
   show them (`git -C "<WORK>" log -1 --format='%an <%ae>'`).

3. Write `<RUN>/pr-facts.json` with your file tool: every key of `repo.json`, and

   | Key | Value |
   |---|---|
   | `write`, `default_branch` | what the git host said about the **target** |
   | `signed_in`, `login` | `true` and the account if `gh api user --jq .login` (GitLab: `username` in `glab api user`) answered, else `false` |
   | `fork` | the path of a fork of the target in this account, if `host_facts.py project` says its parent is the target; else leave it out |
   | `branch`, `title` | `fix/<slug>` and the commit's first line |
   | `body_file`, `clone` | the absolute paths of `<RUN>/pr-<slug>.md` and of `<WORK>`; another file as the text is refused |

4. Make the plan:

   ```bash
   python3 -I "<skill folder>/scripts/pr_plan.py" < "<RUN>/pr-facts.json" > "<RUN>/pr-plan.json"
   ```

   | `mode` | What happens |
   |---|---|
   | `direct` | push the branch to the target, open a draft pull request |
   | `fork` | the same from a fork. With `again: true` the only step makes the fork: ask, run it, add its path as `fork`, plan again |
   | `branch-link` | push the branch; the person opens the pull request at `link`. Used without a sign-in, for a fork in an organization, and for git hosts other than GitHub and GitLab |

5. **Ask.** Show the title, the text, the changed files (`git diff --stat <commit>..HEAD`), the target, the branch, that it
   is a draft, and each step's `argv`. Nothing leaves this computer before the yes.
6. Run the steps in order, each only if the one before it passed:

   ```bash
   python3 -I "<skill folder>/scripts/pr_plan.py" step --facts "<RUN>/pr-facts.json" --plan "<RUN>/pr-plan.json" --number 1
   ```

   Don't retype a step's command: the script passes the title as it is, without a shell. It makes the plan
   again from the facts and exits 2 if the plan file is not the same. Then go back to 4, and ask again.
7. Give the person the address the last step printed, or `link` and `note` from the plan.

A push that is refused (no right, a protected branch) is not a reason to try another way by yourself. Say
what the git host answered and ask.

The commands behind the plan: [gh pr create](https://cli.github.com/manual/gh_pr_create),
[gh repo fork](https://cli.github.com/manual/gh_repo_fork),
[glab mr create](https://docs.gitlab.com/cli/mr/create/),
[glab repo fork](https://docs.gitlab.com/cli/repo/fork/).
