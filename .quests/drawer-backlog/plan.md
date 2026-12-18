# Plan: drawer backlog

Spec: `.quests/drawer-backlog/spec.md` (binding). All work is in `/home/alex/nixstart`. Read AGENTS.md, packages/drawer/SPEC.md and the compiling-rust skill first. Fast loop per ticket: `nix build --no-link -L '.#nixosConfigurations.laptop.pkgs.drawer'` (runs the tests). Never apply, reload or restart the drawer, never commit: the leader does the single rebuild and commit at the end. Other workers edit the same tree at the same time. Make small targeted Edits, re-read a file before editing it, and if a build fails in code you didn't touch, wait a minute and retry.

Every drawer ticket updates SPEC.md (its own section, plus a line in 8.4 "v1 features in the v2 model"), the drawer skill/API docs (packages/drawer/skill) and the user docs (packages/drawer/docs/index.html, README) for what it changes.

## T1 Background chats for quest workers
**What to build**: `new_chat` gets an option (e.g. `background: true`) that makes the chat and its tab without showing or focusing it. The quest leader's instructions (quest.md) use it for workers. The default behaviour is unchanged.
**Blocked by**: none
- [ ] `drawer ctl new_chat --folder X --background true` answers `chat` and leaves `state.active` and the tab on screen unchanged
- [ ] Without it, behaviour as before
- [ ] quest.md's worker snippet uses it
- [ ] A test covers it; drawer builds; SPEC/skill/docs updated

## T2 Inline answer card
**What to build**: spec stories 6-20 and 15a. Parse the latest agent reply's questions. The quest format (❓ **Qn** - **title**: body, ➡️ recommended) gives rows with choice buttons and the recommended answer marked. Any other closing question(s) ending in "?" give an "Answer" button that opens the card, one row per question, Yes/No buttons for yes/no questions. Every row has a free-text field. "Use recommended" fills the empty rows. Submit sends one message `Qn: answer` per line through the normal send path. The card shows on the latest reply only and goes away after any send. Keyboard: Tab between rows, Enter submits. `state.chat` shows the card, and `drawer ctl` actions fill a row, use recommended, submit.
**Blocked by**: T1 (both touch action.rs; run after it)
- [ ] Parser unit tests: quest format, plain trailing yes/no ("Do you approve this spec?"), several plain questions, no questions
- [ ] Test: use recommended + an override + submit gives the expected message
- [ ] Claude's own question card unchanged
- [ ] Builds; SPEC/skill/docs updated

## T3 Read-aloud play button, wav cache, voice choice
**What to build**: spec stories 21-28. A ▶ button next to each reply's copy button (■ while that reply plays, a click stops it), using the existing read-message path. Synthesis is cached in /tmp/drawer-voice/<hash of text+voice+language>.wav, a hit plays without synthesising, and files older than 7 days are deleted at startup. packages/drawer/voice/default.nix fetches every voice embedding upstream publishes for en/fr/it (pinned hashes), alba is the default. The voice is a saved pref, with a settings menu and a `drawer ctl` action, shown in `state`.
**Blocked by**: T4 (both touch voice and prefs code; run after it)
- [ ] Tests: cache key depends on text/voice/language; hit skips synthesis; cleanup removes only old files
- [ ] Voice pref saved and restored; action + state
- [ ] Builds (incl. the voice package); SPEC/skill/docs updated

## T4 Voice hooks: persistent off, timed choices
**What to build**: spec stories 29-32. A hook's off state is saved in prefs as off-until-<time> or off with no end. Settings offer 15 min, 1 h, 8 h, Off (replacing "Off 1 h"). An expired time means on. `voice_hook` accepts those durations, and `state` shows when each comes back.
**Blocked by**: none
- [ ] Tests: save/load round trip; expired counts as on
- [ ] Builds; SPEC/skill/docs updated

## T5 Super+Shift+A only shows the drawer
**What to build**: story 33. i3 binds `$mod+Shift+a` to `control-panel --make-way; drawer --push`. Find every path by which that can start a chat (startup with no chats, `--push` handling, toggle behaviour, new_chat_or_show) and make it only show (with push), never start a chat. If the drawer has no chat at all, an empty drawer showing the history/new-chat state is fine, but it must not create one.
**Blocked by**: none (if it needs drawer code, keep the edit small)
- [ ] Explanation of the path found, and the fix
- [ ] A test where possible; builds; SPEC updated

## T6 Nix build cap 6 cores
**What to build**: story 34. In system/nix/settings.nix, make builds use 6 cores permanently (`cores`, `AllowedCPUs`, max-jobs as fits), leaving 2 performance cores free. Update the comments.
**Blocked by**: none
- [ ] `nix eval` of the laptop config shows the new values

## T7 SPEC.md 8.4 completeness
**What to build**: story 35. Add the missing features to 8.4: Codex as a second agent and the handoff, the usage page, the model list setting, the speaker and mute icon, banner position, the Todos board, side-by-side diffs, Quests, plus T1-T5.
**Blocked by**: T1-T5
- [ ] Every listed feature has an entry in 8.4

## T8 Why only 59 changes (finding)
**What to build**: story 36. Read-only: find why chat 101's Changes filter showed 59 changes, and whether changes are missing (Bash edits not recorded? a cap? compaction?). Report the cause and whether a fix is needed.
**Blocked by**: none
- [ ] A written answer with evidence
