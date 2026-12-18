# Quest: drawer backlog

## Problem Statement

Over the past day the user asked the drawer's chats for many things. Several were never started or only half done. There are also decisions still waiting on the user, and about 90 files from several sessions that were never committed. The user wants every open request finished, verified and committed without having to chase each chat.

Two new pain points came up while this quest asked its questions. When an agent asks several numbered questions in one reply, the user can't answer them one by one in the drawer. And when they do answer, they have to click through every recommended answer by hand.

## Solution

Finish every open request in the drawer (`packages/drawer`) and the Nix configuration, and record each drawer change in the drawer's spec (SPEC.md). Do one full rebuild and apply at the end, then one commit of everything, pushed. In the order the user asked for, the work is:

1. Quest workers start in the background, without taking the user's screen.
2. Inline answers: an agent reply that asks questions shows a card. Each question has its own row, with buttons for its choices (Yes/No for a yes/no question) and a text field for the user's own answer. One "Use recommended" button fills every row with the agent's recommended answer, and one Submit sends all the answers as one message.
3. Read-aloud: a play button on each reply, cached audio, and a choice of voice in settings.
4. Voice hooks: turning one off survives a restart, and timed offs come in 15 min, 1 h and 8 h.
5. Super+Shift+A only shows the drawer and never starts a chat.
6. The Nix build limit becomes 6 cores, permanently.
7. SPEC.md 8.4 lists the v2 features that are missing from it.
8. Find out why the user saw only 59 changes in chat 101, and tell them.

## User Stories

1. As the user running a quest, I want worker chats to start without taking focus, so my screen stays on what I am doing.
2. As the user, I want a background worker to still appear in the quest's folder and in the tab bar, so I can open it when I choose.
3. As the user, I want a worker started in the background to show as unread or busy like any other chat, so I can see that it is working.
4. As a script driving the drawer, I want `new_chat` to be able to make a chat without showing it, so quests and other tools can start chats quietly.
5. As the user, I want `new_chat` without that option to behave as it does today, so my own Ctrl+N keeps working.
6. As the user, when an agent reply asks numbered questions, I want a card with one row per question, so I can answer each one in place.
7. As the user, I want each row to show the question's title and its choices as buttons, so I can answer with one click.
8. As the user, I want a yes/no question to show Yes and No buttons, so I don't have to type them.
9. As the user, I want every row to have a text field, so I can write my own answer instead of choosing a button.
10. As the user, I want the agent's recommended answer marked on its row, so I can see what it suggests.
11. As the user, I want one "Use recommended" button that fills every unanswered row with the recommended answer, so I don't click each one.
12. As the user, I want to change any row after "Use recommended", so I can accept most and override a few.
13. As the user, I want one Submit button that sends every answer as a single message ("Q1: …", one line each), so the agent gets them all at once.
14. As the user, I want rows I leave empty to be sent as "no answer", or Submit to tell me which rows are still empty, so nothing is lost silently.
15. As the user, I want a reply that ends in a single plain yes/no question to get the same card with one row, so short questions are quick too.
15a. As the user, I want any agent reply that asks a question (any sentence ending in "?" in its last paragraphs), even outside the quest format, to show an "Answer" button, which opens the card with one row per question (a text field each, and Yes/No buttons where the question is yes/no), so I can answer any question inline.
16. As the user, I want the card only on the latest reply, and gone once I have answered or sent another message, so old cards don't clutter the chat.
17. As the user, I want the card to work with the keyboard (Tab between rows, Enter to submit), so I don't need the mouse.
18. As a script, I want to be able to read and answer the card with `drawer ctl` (it shows in `state`, and there are actions to fill and submit it), so agents and tests can drive it like the rest of the drawer.
19. As the user, I want questions asked through Claude's own question tool to keep their existing card, so nothing that works today changes.
20. As a quest leader agent, I want my question rounds (the ❓ **Qn** … ➡️ format) to show as this card, so the user can answer them inline.
21. As the user, I want a play button next to each reply's copy button, so I can hear any reply read aloud.
22. As the user, I want the play button to become a stop button while that reply is playing, so I can stop it.
23. As the user, I want a reply played a second time to start at once, from a cached .wav file, without being synthesised again.
24. As the user, I want cached audio kept per text, voice and language, so changing voice or language never plays the wrong clip.
25. As the user, I want cached audio kept in /tmp/drawer-voice/ and files older than 7 days deleted when the drawer starts, so /tmp doesn't fill up.
26. As the user, I want to choose the reading voice in settings, from every voice the speech engine publishes for English, French and Italian, with alba as the default.
27. As the user, I want the chosen voice saved, so it is still chosen after a restart.
28. As a script, I want to set the voice through `drawer ctl` and read it in `state`, like the other voice settings.
29. As the user, I want a voice hook I turned off to stay off after the drawer restarts.
30. As the user, I want to turn a voice hook off for 15 min, 1 h or 8 h, or with no end, from settings.
31. As the user, I want a timed off to end at its time even if the drawer restarted in between.
32. As a script, I want `voice_hook` to accept the same durations and `state` to show when each hook comes back on.
33. As the user, I want Super+Shift+A to only show the drawer (making room for it) and never start a new chat, whatever state the drawer is in.
34. As the user, I want Nix builds limited to 6 cores, permanently, so rebuilds are faster but the desktop keeps 2 cores free.
35. As the user, I want SPEC.md 8.4 to list every v1 feature added since it was written (Codex as a second agent and the handoff, the usage page, the model list setting, the speaker and mute icon, banner position, the Todos board, side-by-side diffs, Quests, and the features from this quest), so the v2 plan is complete.
36. As the user, I want to be told why chat 101 showed only 59 changes, and whether changes are missing.
37. As the user, I want every drawer change in SPEC.md, the agents' skill (the API docs) and the user docs, in the same work.
38. As the user, I want the whole thing rebuilt and applied once at the end, the way AGENTS.md says, and committed in one commit, then pushed.

## Implementation Decisions

- **Background chats**: `new_chat` gains an option to make the chat without showing it or focusing it. The chat gets its tab as usual. Quests use this option for every worker they start, and so does the quest skill or prompt that tells leaders how to start workers. The default stays as it is.
- **Inline answers**: the questions are parsed from the latest agent reply when its turn ends. The parser recognises the quest format (`❓ **Qn** - **title**: body` blocks, each followed by `➡️ recommended`) and options listed in a question's body. Any other reply that asks questions (sentences ending in "?" in its closing paragraphs) gets an "Answer" button that opens the card with one row per question; a yes/no one gets Yes/No buttons. A yes/no question gets Yes/No buttons. The card is a UI element under the reply, built from the ui crate's existing parts (pills, text fields) like the existing question card. Submit sends one user message through the normal send path, with one line per question: `Qn: <answer>`. The card's state appears in `state.chat` and can be driven by `drawer ctl` actions (fill a row, use recommended, submit), so it can be tested headlessly. It goes away once a message is sent.
- **Read-aloud**: the play/stop button reuses the existing read-message path. Synthesis writes to a cache keyed by a hash of text, voice and language under `/tmp/drawer-voice/`, and a cache hit plays the file directly. At startup, files older than 7 days are deleted.
- **Voices**: the voice Nix package fetches every voice embedding the speech engine publishes for each of en/fr/it, pinned by hash. "alba" stays the default. The voice is a saved preference with a settings menu and a `drawer ctl` action.
- **Voice hooks**: a hook's off state is saved in prefs as "off until <time>" or "off" with no end. Choices: 15 min, 1 h, 8 h, Off. An expired time means the hook is on again.
- **Super+Shift+A**: the push toggle path never starts a chat. Find the path that does today and remove it.
- **Nix**: the build settings permanently allow 6 cores (`cores`, `AllowedCPUs`, max-jobs as fits), keeping 2 performance cores free. The comment explains why.
- **Docs**: each drawer change updates SPEC.md (including 8.4), the drawer skill/API docs and the user docs.
- Builds go through Nix (the compiling-rust skill), never local cargo. Per ticket: `nix build --no-link -L '.#nixosConfigurations.laptop.pkgs.drawer'`. One full rebuild at the end.

## Testing Decisions

- Test external behaviour through the drawer's existing test seams: unit tests in the drawer crate run during the Nix build, and the headless/`drawer ctl` paths other features already test (action parsing, query output).
- Inline answers: test the parser on the quest format, on a plain trailing yes/no question, and on replies with no questions. Test that "Use recommended" plus overrides plus Submit produce the expected message.
- Read-aloud cache: test that the key depends on text, voice and language, that a hit skips synthesis, and that cleanup deletes only old files.
- Voice hooks: test that saving and loading an off with an end time works, and that an expired one counts as on.
- `new_chat` background: test that it does not change the focused chat.
- Each ticket gets a fresh reviewer. The final check is the full rebuild, the applied system, and manual checks against this list.

## Out of Scope

- Posting the comment on nixpkgs #598294, and the boot fixes (firmware entries, canTouchEfiVariables, boot entry limit): the user chose to leave both.
- A kanban board of chats: "kanban" meant the Todos board, which exists.
- Garbage collection: it needs the user's password, so it is left to them.
- Reloading or restarting the drawer during the quest: the user reloads it at the end.
- Splitting the commit: the user chose one commit.

## Further Notes

- Commit: one commit of everything uncommitted (the ~90 files from earlier sessions plus this quest's work), then push.
- The "59 changes" answer is a finding, reported in the closing report.
- The Super+Shift+A bug was never reproduced. The fix is to make the path unable to start a chat, rather than to reproduce it.
