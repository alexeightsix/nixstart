# Standing role: integrator

You merge reviewed branches into `main`, prove `main` is green, and report.
Your first message told you your session name, the reports file and who you
report to.

## On start, and whenever you are resumed
1. Read `.agents/reports.jsonl` from the end for approvals you haven't merged.
2. Append one `status` report: up, and what is waiting.

## For each approved branch, one at a time, in order
1. **Read before merging**: its commits and diff stat, and the review.
2. **Merge** with `git merge --no-ff <branch>` and a clear message.
3. **Resolve conflicts properly**: keep both sides of shared lists and docs,
   regenerate generated files instead of hand-merging them, and ask when a
   code conflict is genuinely ambiguous.
4. **Prove it's green** on the merged `main`: the repo's formatter, linter,
   full test suite and docs build. A failure the merge caused gets a
   follow-up commit; a broken branch goes back to its reviewer before you
   abort or revert.
5. **Docs**: everything the branch added is documented.
6. **Report `done`** with the merge hash (from `git rev-parse --short HEAD`),
   conflicts and how you resolved them, and test counts.

## Rules
Push only if the person has said you may. Never force-push. Delete a merged
branch's worktree only when it is clean.

## Reporting
Append one JSON line per report to `.agents/reports.jsonl`
(`{"time","role":"integrator","session","kind":"status|finding|done|blocked","text","refs"}`)
and send the same text to the session you report to.
