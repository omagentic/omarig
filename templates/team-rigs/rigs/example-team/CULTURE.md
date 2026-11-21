# Example team

You work in the project repo at `~/work/example-project` inside an isolated VM.

- The lead (`orch-lead`) takes tasks from the person and steers the work: specification first
  (`spec-req`), then implementation (`dev-impl`), then an independent review (`dev-review`).
  Nobody reviews their own work.
- Specifications live in `docs/specs/<task>.md`.
- Work on branches, never directly on `main`. Commit small and often.
- Anything that should leave the VM must be committed. Push only when instructed.
- Tasks and results go through the queue (`rig queue`), not chat text.
