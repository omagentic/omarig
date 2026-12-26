# Team rules

These rules hold for every seat and every project of this team. omarig hands them to every seat at
its start, Claude Code and Codex alike, from `team-home/AGENTS.md` in the team rigs repo; change
them there.

The team home is the folder above `seats/`; you start in your own seat folder inside it,
`seats/<rig>/<seat>/`. Below the team home:

- `projects/<project>/repo/`: the project's checkout, for reading.
- `projects/<project>/<folder>/`: the project's result folders, beside its `repo/` (the team
  names them in `repo_dirs`).
- `seats/<rig>/<seat>/`: your own folder.

Your startup note from omarig lists the folders you may use, with your access to each.

1. Every task comes as a queue item (`rig queue`) that names its project and the task. If the team
   has only one project, a task without a project is for that one. If it's still unclear, ask
   whoever sent the task before you start.
2. Before you work in a project, read its own `AGENTS.md` and `CLAUDE.md` (in
   `projects/<project>/repo/` or in your own clone). They are not loaded for you.
3. Work results go only into the project's result folders (`projects/<project>/<folder>/`; your
   role says which one is yours), never into a seat folder. Write results for the person you work
   for to read: Markdown, a clear title, what and why first. Your startup note marks the folders
   that person reads.
4. A seat folder holds only your own things (your clone, scratch files) and can be thrown away at
   any time.
5. Never put OpenRig or team instructions into a project repo: no rules, roles or culture in its
   files or commits.
6. Use pnpm instead of npm; allow install scripts only per project in `pnpm-workspace.yaml`.
