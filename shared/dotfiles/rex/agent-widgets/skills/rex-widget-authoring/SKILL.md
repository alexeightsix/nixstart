---
name: rex-widget-authoring
description: Create or change a Rex widget, a custom block type written in Lua with rex.block_type and rex.tui, in nixstart's shared/dotfiles/rex/agent-widgets. Use when asked to build a new widget or block for Rex (a timer, progress board, form, viewer), to add methods, keys, or events to one, or to fix one. Covers the undocumented Lua block API, the repo layout, and the required tests, docs, and screenshots.
---

# Authoring a Rex widget

A widget is a Rex **block type written in Lua**. It draws a terminal UI in a
pane, answers keys, and exposes **methods** that agents call with
`rex block call`. Rex Server 1.1.0-preview.2 added the API, and it isn't
documented by Superlogical yet. [reference.md](reference.md) holds everything
known about it, verified against a running server. Read it before you write
code.

Every widget in this repo ships with **tests, docs for people, docs for
agents, and screenshots**. A widget isn't done until all four exist and
`scripts/test.sh` passes.

## Layout

```
init.lua                       dev config: require("plugins")
plugins.lua                    declares every widget with rex.plugin   <- add yours
widgets/NAME/
  NAME.lua                     the block type (rex.block_type)
  model.lua                    pure state logic, no rex calls
  tests/model_test.lua         unit tests for model.lua
  tests/block_test.lua         drives a real block: methods, keys, screen, events
  screenshots.lua              scenes for scripts/screenshots.sh
  screenshots/*.svg, *.png     generated; commit them
  README.md                    for people: what it is, keys, screenshots
  AGENTS.md                    for agents: create, methods, args, events, habits
skills/rex-widgets/SKILL.md    the usage skill: add a row and a short section
tests/lib/t.lua                test helpers (t.test, t.eq, t.contains, t.raises)
scripts/lib/term_svg.lua       capture HTML to SVG renderer
scripts/lib/find_program.lua   finds programs by absolute path: use it for every exec
scripts/test.sh, screenshots.sh, install.sh
```

`widgets/checklist/` is the reference widget. Copy its structure.

## Steps

1. **Name it and version it.** Use plugin `com.agentwidgets.NAME` and flavor
   `com.agentwidgets.NAME.NAME`. Add
   `{ name = ..., module = "widgets.NAME.NAME", version = "1.0.0" }` to the
   `widgets` table in `plugins.lua`. `version` is the widget's semver, which
   widgets.json `requires` ranges are checked against: Rex exposes no plugin
   version, so the opener reads this table. Bump the major version when you
   break options, methods or events, the minor version for additions, and the
   patch version for fixes. A widget without a version only satisfies a
   requires of `"*"`.
2. **Write `model.lua` first.** Plain functions over a state table, with no `rex`.
   Methods and keys stay thin wrappers, and the logic gets unit tests.
3. **Write `NAME.lua`.** Load the model relative to the file, so the widget also
   works when it is installed under another prefix:
   ```lua
   local here = (debug.getinfo(1, "S").source:match("^@?(.-)/[^/]+%.lua$") or "widgets/NAME"):gsub("/", ".")
   local M = require(here .. ".model")
   ```
   Then call `rex.block_type{ name, title, description, options, create, draw, keys, methods, events }`.
   **The `description` must say what the widget is and when to use it**, in one to
   three sentences: "A checklist … Use it for a project or task checklist: …".
   Every Claude Code session in Rex is briefed from these descriptions
   (`scripts/widgets-brief.sh`), so it is how agents decide to reach for a widget.
4. **Design the agent API.** Agents use methods, so make them:
   - **Small verbs** with `{ description, args, run }`. Without `args`, callers'
     arguments never arrive.
   - **Clear about failure**: `error("no item matches \"x\"", 0)`.
   - **Informative results**, such as the new item with its `id`. Give agents a
     `get` that returns the whole state.
   - **Named apart from the terminal methods** Rex adds: not `clear`, `input`,
     `write`, `format`, `resize`, `size`, `title`, or `reset`.
   - **Announced with events** after a change, such as `changed`, plus
     milestones (`completed`). `emit` from methods and keys, never from `draw`.
5. **Write the tests.** `tests/model_test.lua` covers every model function and
   its error paths. `tests/block_test.lua` checks that the creator is listed,
   that options work, that each method works and changes the screen, that keys
   work (including `self:input` prompts, through `b:input{ parts = ... }`),
   that events fire, and that the empty state renders.
6. **Write the screenshot scenes.** `screenshots.lua` covers 3 to 5 realistic
   states: typical use, the agent-driven case, the finished or empty state, and
   any prompt. Then run `scripts/screenshots.sh NAME`, look at every PNG, and
   fix anything clipped or ugly.
7. **Write the docs.** `README.md` shows the screenshots and covers how to open
   one, a key table, and how it works with agents. `AGENTS.md` gives a
   copy-paste creation command with `-b "$REX_BLOCK" --focus=false`, the options
   table, the methods table, how to name things, the events, and good habits.
   Add the widget to `skills/rex-widgets/SKILL.md`, and to the root README's
   widget table.
8. **Verify.** `REX=/path/to/rex-1.1 scripts/test.sh` must pass, and so must
   `AGENTWIDGETS_BARE_PATH=1 scripts/test.sh NAME` (the Rex service's bare PATH). Run
   `rex config check init.lua` too.

## Gotchas that cost time

- **Never exec a bare program name from a plugin.** The Rex systemd service
  gives plugins a PATH of coreutils, findutils, grep, sed and systemd only: no
  `sh`, `curl`, `git`, `docker`, `claude`, `setsid`. `rex.exec{ "curl", ... }`
  fails in real use while every test passes. Use the shared finder:
  `local F = require(here:gsub("widgets%.NAME$", "") .. "scripts.lib.find_program")`,
  then `F.exec(argv, opts)` / `F.start(argv, opts)` instead of `rex.exec` /
  `rex.exec.start`, `F.login_command(argv)` for a terminal's `command` (it
  runs through the user's login shell, so their PATH order wins), and
  `opts.env = F.child_env()` for a shell script so its own commands are found.
  Say a missing program (`F.message(name)`) in the pane and in `get`. Run
  `AGENTWIDGETS_BARE_PATH=1 scripts/test.sh NAME` too, which gives the test
  server that bare PATH. See "A plugin's PATH" in reference.md.
- **Coordinates are 1-based.** `frame:print(0, 0, s)` silently draws nothing.
- **`cut_*` return two frames, in visual order**:
  `local body, footer = frame:cut_bottom(1)`.
- **`create` runs again on every restore.** Only initialize when `self.state`
  is empty, or a reload wipes the user's data.
- **Styles are called, not passed**: write `frame:print(1, 1, style("x"))`, not
  `frame:print(1, 1, "x", style)`.
- **`frame:list` rows with more than one cell need `columns`**, such as
  `{ 3, "auto" }`.
- **A block with no viewer never draws.** In tests, call
  `b:resize{ columns, rows }` before you read the screen, and poll `format`,
  because redraws are asynchronous.
- **Debugging:** the server log has the plugin's warnings, such as unknown
  fields and bad types, and its Lua errors. Look for `plugin=com.agentwidgets.NAME`.
  `rex server status` shows the plugin's last error, and a failing `draw` shows
  its traceback on the block's screen.
- **Attach before `session.view`** from a plugin: call `session.attach`, which
  returns the view. Bind keys and define actions in `init.lua`, not in the
  plugin, and listen with `rex.on` in the plugin, not in `init.lua`.
- **Long-running commands** (`docker logs -f`, tails, watchers) die when the
  callback that started them returns, and waiting is refused inside `pcall`.
  Run them from one plugin-wide `rex.after` loop that polls `h:running()`;
  see "Running commands" in reference.md and `widgets/composelogs`.
- **`draw` gets 250 ms.** Three slow draws in a row stop the block.
- **`rex.tui` exists only inside plugins**, not in `rex do` scripts. Keep view
  code in `NAME.lua`.
- **Calls that wait fail inside `pcall`.** `rex.exec`, `rex.call`,
  `rex.session.new_window` and `self:input` raise "cannot wait here: inside
  pcall". Don't wrap them in `pcall` for error handling. Return `nil, err`
  instead, or `pcall` only the part that does plain Lua and file I/O.
- **Plugins can use files and timers.** `io.open` and `os.time` work.
  `io.popen` doesn't (use `rex.exec{ argv }`, which returns
  `{ ok, code, stdout, stderr }` and takes no `cwd`). `self:every(s, fn)` in
  `create` polls something, such as a file, and a change to `self.state` in
  the callback redraws the block.

## Widgets that show a file: widgets.json

If your widget shows a file (as the planner shows `PROJECT.md`), let
`widgets.json` open it. Add the flavor to `scripts/lib/widgets_json.lua`:
`FILE_OPTION` names the option that gets the absolute `file`, `FILE_REQUIRED`
skips entries without one, `FILE_DEFAULT` sets a default file, and
`DIR_OPTION` passes the `widgets.json` folder. Give the block a `get` method
that returns `path`, so `scripts/widgets-open.sh` doesn't open the same file
twice. Add a case to `tests/widgets_json_test.lua`. The format is documented
in `widgets/planner/README.md`.

All of a widget's settings come from the entry's `options`: widgets.json has
no extra top-level keys per widget. A widget can be a child of a layout entry
(`{session, children, requires}`), where panes are found by `label`, so it
needs nothing extra for that.

## Dev loop

```sh
export REX=/path/to/rex-1.1.0-preview.2     # until stable Rex has block types
scripts/test.sh NAME                        # throwaway server; runs widgets/NAME/tests/*
scripts/screenshots.sh NAME                 # regenerate PNGs, then look at them
```

To watch it live, run a dev server on a private socket with
`"$REX" server run --listen unix://$XDG_RUNTIME_DIR/aw.sock --config "$PWD/init.lua"`.
Then create blocks with `"$REX" -S unix://$XDG_RUNTIME_DIR/aw.sock block new ...`,
edit the code, and run `config reload`. The plugin restarts and keeps its
blocks.
