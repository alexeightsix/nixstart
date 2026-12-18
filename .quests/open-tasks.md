Finish every open request from the past day's drawer chats, in ~/nixstart (the drawer is packages/drawer; read AGENTS.md, packages/drawer/SPEC.md and the compiling-rust skill first; read the chats named with `drawer ctl messages --chat N`). A review found these not done:

1. Yes/No answer buttons on questions that are yes/no (chat 109, message 220: never started).
2. Read-aloud (chat 101, messages 582-585): a play icon next to each chat to read it aloud; reuse cached .wav files in /tmp instead of synthesising again, with cleanup; choose the voice in settings (today fixed to "alba" in packages/drawer/voice/default.nix).
3. Answer the user's question "why only 59 changes" (chat 101, message 586): find out and tell them.
4. Voice hooks: turning one off is lost when the drawer restarts (only in memory, `voice.off`), and "Off 1 h" is the only timed choice (chat 109, messages 92-93).
5. Super+Shift+A opens a new chat instead of only showing the drawer (chat 109, message 0): never reproduced; get the steps from the user.
6. "Kanban" (chat 72, message 9): the agent read it as the Todos page's board; confirm with the user whether they meant a board for the chats themselves, and build that if so.
7. The v2 plan, SPEC.md 8.4, is missing: Codex as a second agent and the handoff, the usage page, the model list setting, the speaker and mute icon, banner position, the Todos board, side-by-side diffs, and Quests.
8. Nix build limits (chat 106): raised only at runtime (`systemctl set-property`); system/nix/settings.nix still caps builds at 4 cores (`cores`, `AllowedCPUs`), which came from the user's own "never take 100% CPU" request. Ask whether to make it permanent.
9. Chat 101's waiting items: the drafted comment for nixpkgs issue #598294 (post it or not), and the boot fixes (delete 2 bad firmware boot entries, `canTouchEfiVariables=false`, keep 10 boot entries). Ask before either.
10. Quests: worker chats made with `new_chat` open in a tab of their own and take the screen from the user; decide with the user whether workers should start without taking focus.
11. Nothing is committed since c79f93c (about 90 files from several sessions). Ask the user how to commit (one commit of everything, or split), then commit and push, as AGENTS.md and the user's standing rule want.
12. Every change: rebuild and apply as AGENTS.md says (`agent-apply`, never nixos-rebuild), update SPEC.md with each drawer change, and add a launcher entry for any new program. Garbage collection needs the user's password: leave it to them.

Speed: the user wants this done the fastest way possible with no loss of quality or performance.
- Ask in ONE round, the whole frontier at once, each with these recommended answers so the user can accept all with "yes": commit split by area (Hex, Zoom bar, Tailscale, each drawer feature, Quests), then push; make the Nix build cap 6 cores permanent; quest workers start in the background without taking focus; "kanban" was the Todos board (nothing more to build); post nothing to nixpkgs and leave the boot fixes, unless the user says otherwise; ask for the Super+Shift+A steps. Keep the spec short: the tasks above are already defined.
- Run workers in parallel on tickets that touch different files; the Nix daemon runs two builds at a time, so at most two workers build at once.
- Per ticket, use the fast loop (`nix build --no-link -L '.#nixosConfigurations.laptop.pkgs.drawer'`, under a minute, runs the tests), not a full apply. Do ONE full rebuild at the end (nix flake update, agent-apply, pi update --extensions): a flake update can cost a 7-minute deps rebuild, so never per ticket.
- The fix to item 10 (workers in the background) goes first: every later worker benefits.
- Never reload the drawer (`drawer ctl reload`) or restart it: that ends this quest's own turns. The user reloads it when the quest is done; say so in the closing report.
