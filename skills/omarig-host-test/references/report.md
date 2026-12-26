# The report

The report is `<RUN>/report.md`. It stays on this computer; nobody gets it unless the person sends it.
The raw logs in `<RUN>/logs` are not redacted: never quote from them directly.

## 1. Collect what belongs to this computer

```bash
python3 -I "<skill folder>/scripts/redact.py" collect --repo "<ROOT>" > "<RUN>/values.json"
```

It finds the account, the home folder, the host name, git's name and e-mail address, and the `gh` and
`glab` accounts. Add what it can't know with `--value user=<name>` or `--value host=<name>`: in case b
the owner of the fork, in case c the git host if it is not github.com or gitlab.com. `values.json` holds
personal data: it stays in the run folder, and you don't print it.

## 2. Print the report

Write `<RUN>/facts.json` with your file tool, all values as text:

```json
{"omarig": "v0.3.0-4-g1a2b3c4", "commit": "1a2b3c4", "case": "a (the public repository)", "skill": "same as the checkout"}
```

- `omarig`: from `git describe`; add "uncommitted changes were not tested" if there were some.
- `case`: the letter and its meaning, not the address of a private repository.
- `skill`: "same as the checkout" or "differs from the checkout".

```bash
python3 -I "<skill folder>/scripts/run_list.py" report --run "<RUN>" --plan "<RUN>/plan.json" \
  --values "<RUN>/values.json" --facts "<RUN>/facts.json" > "<RUN>/report.md"
```

It starts with the verdict on this computer ([test-list.md](test-list.md), "The verdict"). Don't change
that line or soften it: it comes from a fixed rule. For the scope
`all` the next line counts the features of the [feature list](test-list.md#the-feature-list) it stands on. Then it
holds the features it checked (for `all` those of the list, the basics first, otherwise the CHANGELOG's bullets), what could not
be checked, the features without a case, the facts, the table of all steps, one section per failure, what is not covered, the steps out
of scope, and the last line `Original restored: yes` or `no`. Print it before you retest a fix: a retest
replaces the result of its step.

## 3. Judge each failure

Each failure has two lines to fill in, `Note: TODO` and `Fix offered: TODO`:

- **omarig:** a command did not do what its help or the docs say, a check is wrong, or a predictable
  problem of the computer came out as raw error text. Name the file you think is the cause. Fix
  offered: yes.
- **this computer:** no network, a missing tool, a full disk, a missing right. Name what to do. Fix
  offered: no.
- **not clear:** say so and say what would decide it. Don't guess a cause as if you had seen it.

Read the code before you call something omarig's fault. A skipped step is not a failure; the table says
why it was skipped.

## 4. Check and show it

```bash
python3 -I "<skill folder>/scripts/redact.py" check --values "<RUN>/values.json" < "<RUN>/report.md"
```

Exit 1 names the lines where something is left. Run the text through `redact.py redact` into a new file,
use that one, and check again. Then read the report yourself: the script knows this computer's values and
common patterns, not a project's or a customer's name.

Show the report to the person: the verdict first, then the failures and the last line.
