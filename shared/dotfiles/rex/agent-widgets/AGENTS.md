# Working in agent-widgets

This folder (nixstart's `shared/dotfiles/rex/agent-widgets`) holds Rex widgets: block types written in Lua, using Rex
1.1.0-preview.2's undocumented `rex.block_type` and `rex.tui` API.

- **Building or changing a widget:** follow
  `skills/rex-widget-authoring/SKILL.md`. Read `docs/lua-block-api.md` before
  you write Lua. It records what the API really does, including its traps:
  coordinates are 1-based, `cut_*` returns two frames, and `create` runs again
  on every restore.
- **Every widget needs** `tests/` (model and block tests), `README.md` for
  people, `AGENTS.md` for agents, and committed `screenshots/`. A change to
  behavior updates all of them.
- **Run the tests** with `scripts/test.sh` (set `REX` to a 1.1+ rex). They
  start a throwaway server, so they never touch the user's sessions. Run them
  with `AGENTWIDGETS_BARE_PATH=1` too: the server then gets the bare PATH of
  the Rex systemd service, as plugins do in real use.
- **Never exec a bare program name from a plugin**: use
  `scripts/lib/find_program.lua` (see "A plugin's PATH" in
  `docs/lua-block-api.md`).
- **Look at the screenshots** after `scripts/screenshots.sh`, by opening the
  PNGs. Don't assume they are right.
- **When you find something new about the Lua block API**, add it to
  `docs/lua-block-api.md` and mark what you checked and what you didn't.
- **Don't restart the user's Rex server**, and don't change
  `~/.config/rex/init.lua` beyond what `scripts/install.sh` does.
