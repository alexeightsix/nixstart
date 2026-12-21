---
name: drawer-changes
description: How to fill a drawer chat's Changes filter, the list the user reviews of every change you made to their code, and how to make those changes small and easy to review. Use whenever you change files in a drawer chat, above all with a shell command (sed, a formatter, a generator, git checkout or apply, mv, rm) rather than Edit or Write, and when the user sends you a quoted diff line to comment on or ask about.
---

# The Changes filter

The user reviews your work in the drawer's **Changes** filter (the green
`󰷈 Changes` chip at the top of the chat, or `drawer ctl filter --chat N
--kinds '["changes"]'`). It lists every change to a file in the chat, each
diff shown whole, oldest first, so they can scroll through them all, `j`/`k`
from one to the next. A click on a diff line quotes it in their prompt
(`> /path/file` then ``> `+the line` ``); they type a comment or question
under it and send it to you.

## What fills it

- **Edit and Write fill it themselves.** Every Edit or Write you make shows
  as a change, with its diff. Nothing more to do for them.
- **Anything else does not.** A change made with Bash (`sed -i`, `mv`,
  `rm`, `cargo fmt`, `prettier --write`, a code generator, `git apply`,
  `git checkout -- file`, a script) leaves no diff in the chat. Add each
  file it touched yourself, with the `change` action:

```sh
# Before the command, keep the file as it was.
cp /abs/path/file.rs /tmp/file.rs.before
sed -i 's/foo/bar/g' /abs/path/file.rs
# After it: the old text, against the file as it is now, and why.
drawer ctl change --chat N --path /abs/path/file.rs --before /tmp/file.rs.before \
  --text "Renamed foo to bar: the API calls it bar."
```

- `path`: the file that changed, absolute.
- `before`: a file holding its old text. Leave it out for a new file.
- `after`: a file holding its new text; `path` itself by default. Give
  `/dev/null` for a deleted file (with `before` holding what it was).
- `text`: why, in one line. It shows under the diff. Always give it.

In a git checkout the old text is also in git: `git show HEAD:rel/path >
/tmp/x.before`, for a file not yet changed since the last commit. For many
files changed by one command (a formatter), loop over `git diff --name-only`
and add each one, with the same `text`.

`N` is your own chat's id (your system prompt says which). It answers
`{"ok":true}`, or an error: `… has no change` when the texts are equal
(nothing to add), or a path it could not read.

## Make every change easy to review

The user reads each change on its own, in a narrow panel. Write changes
for that reader:

- **Small.** One concern per change: a fix, a rename, a new function. Not a
  fix plus a refactor plus a reformat. Several small Edits beat one big one.
- **Minimal.** Touch only the lines the task needs. No drive-by renames,
  reformatting, reordering imports, or moving code that did not need to
  move: they bury the real change in noise.
- **Formatting apart.** If a formatter must run, run it as its own step and
  add it as its own change ("cargo fmt, no other change"), so it is skipped
  in review.
- **Whole files only when new.** Prefer Edit over rewriting a file with
  Write: a rewrite shows every line it touched, a targeted Edit only the
  change.
- **Say why.** The diff shows what; the `text` (or your message next to
  the change) says why, in a line.
- **Big task, many steps.** Break it into steps the user can follow in
  order, each a small change, rather than one sweeping diff at the end.

## When the user quotes a diff line

A message starting with `> /path/file` and quoted lines (`` `-old` ``,
`` `+new` ``) is about those lines of that change. Read the file around
them before you answer. Answer the question, or make the change asked for,
as a new small change; do not redo the whole edit.
