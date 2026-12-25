# Rex Lua block API (field notes)

Rex Server 1.1.0-preview.2 (released 2026-12-21) added **block types written
in Lua**. The changelog says: "We now have an experimental API for writing full
custom block types purely in Lua. Blocks are declared with `rex.block_type` and
draw their terminal UI with `rex.tui`… This isn't documented yet."

Superlogical hasn't documented the API yet, so this page records what this repo
found by trying it against 1.1.0-preview.2. Every claim was checked with a
running server unless it is marked **unverified**. If a newer Rex disagrees,
trust Rex: its warnings in the server log are precise and name the field and
the fix.

## Declaring a plugin

Block types live in a **plugin module**, a Lua file that the server runs in its
own process. `init.lua` declares it:

```lua
rex.plugin{ name = "com.example.todo", module = "widgets.todo.todo" }
```

- `name` is required. It is lowercase labels separated by dots.
- `module` is a Lua module name, resolved like `require` from the folder that
  holds `init.lua`. Symlinked folders work.
- `rex.block_type` exists only inside the plugin module. In `init.lua` it is
  `nil`.
- Inside the module, `...` is **not** the module name. Use
  `debug.getinfo(1, "S").source` to find the file's path, which is relative to
  the config folder.
- `require` inside the module resolves from the config folder too.
- `rex config check` lists the plugins and the file each one runs.
- **Editing a plugin's files restarts the plugin** on the next
  `rex config reload`. Rex saves its blocks first and restores them after.
- `rex server status` shows each plugin's state and its last error.
- The plugin's `rex.log` output and Lua errors go to the **server log** with
  `plugin=<name>`. Errors inside callbacks also show on the block's screen as
  "draw failed" with a traceback.

## `rex.block_type{ ... }`

```lua
rex.block_type{
  name = "com.example.todo.todo",        -- creator.flavor: 2+ labels, then the flavor
  title = "Todo",
  description = "One line for rex block types",
  options = { title = "string?", items = "array?" },
  create = function(self) end,
  draw = function(self, frame) end,
  keys = { j = function(self) end },
  on = { },                              -- event handlers (unverified)
  methods = { get = { description = "...", args = {}, run = function(self, args) end } },
  events = { changed = { done = "integer" } },
  close = function(self) end,            -- (unverified)
}
```

| Field | Type | Notes |
| --- | --- | --- |
| `name` | string | Full flavor name, such as `com.example.todo.todo`. The creator is everything before the last dot. |
| `title`, `description` | string | Shown by `rex block types`. |
| `options` | table | Options for `rex block new FLAVOR '{json}'`, in shorthand types: `string`, `number`, `integer`, `boolean`, `object`, `array`, `any`, with `?` for optional. Unknown options are rejected (`additionalProperties: false`). |
| `create` | function(self) | Runs when a block is made **and again whenever the block is restored** (plugin restart, server restart). Guard it: `if self.state.items == nil then ... end`. |
| `draw` | function(self, frame) | Paints the screen. Rex calls it when it needs a frame: after a resize, a key, or a method call. It must not wait, run commands, emit, or prompt. |
| `keys` | table | Key name to function(self). See [Keys](#keys). |
| `methods` | table | Name to function(self, args), or to `{ description, args, run }`. See [Methods](#methods). |
| `events` | table | Event name to a payload schema in shorthand types. |
| `on` | table | Event name to function. Accepted, but untried here. |
| `close` | function | Called when the block closes, and before a plugin restart. |

Any other field is ignored, with a warning in the server log.

## `self`

| Member | Notes |
| --- | --- |
| `self.state` | A table **saved with the block** as JSON. It survives plugin and server restarts. Changing it from a key or method triggers a redraw. |
| `self.options` | The options the block was created with. |
| `self.id` | The block ID. |
| `self.cache` | A table that isn't saved. |
| `self:emit(name, payload)` | Sends a declared event. Not allowed in `draw`. |
| `self:input{ title = "..." }` | Shows a one-line prompt at the bottom of the block and **suspends** the callback until the user answers. Returns the text, or `nil` after <kbd>Esc</kbd>. Use it from keys, not from `draw`. A `value` field (to prefill it) is ignored with a warning in the log (checked Dec 23, 2026). |
| `self:after(s, fn)`, `self:every(s, fn)` | Timers: run `fn` once after `s` seconds, or every `s` seconds. **Checked** (the planner polls its file with `self:every(1, ...)` from `create`): changing `self.state` in `fn` redraws the block, and `self:emit` works there. Timers aren't saved, so start them in `create`, which runs again on every restore. A `self:after` callback that waits (`rex.sleep`, `rex.exec`) holds up the block's methods until it returns; see [Running commands](#running-commands-rexexec). |
| `self:close()` | Closes the block. Seen in the binary, untried here. |
| `self.session_id` | `nil` in 1.1.0-preview.2. A plugin can't tell which session its block is in, but see `rex.session.new_window` below. |

## What a plugin can call

Checked with Rex 1.1.0-preview.2 on December 23, 2026:

| Call | Works? | Notes |
| --- | --- | --- |
| `io.open`, `f:read`, `f:write`, `os.rename`, `os.remove` | yes | Plain files, with the server user's rights. |
| `os.time`, `os.date`, `os.getenv` | yes | `os.getenv("HOME")` and `SHELL` are the server's environment. |
| `io.popen` | **no** | "io.popen is not available in Rex: use rex.exec{...}". |
| `rex.exec{ "argv", ... }` | yes | Returns `{ ok, code, stdout, stderr }`. The table must be a plain list: `{ cwd = ... }` fails with "argv must be a list of strings, not a table with names". |
| `rex.session.new_window{ focus, layout = rex.layout.block{ flavor, options } }` | yes | Opens a tab **in the block's own session** (checked with two sessions). Returns `{ window_id, block_ids, revision }`. A shell tab running a command: flavor `com.superlogical.terminal.shell` with options `{ command = { argv... }, cwd = "/dir" }`. |
| `rex.call("session.new_window", {...})` | yes | The same, as a raw API call. |
| `rex.time.now()` | yes | Seconds as a float. |

**Calls that wait can't run inside `pcall`.** `rex.exec`, `rex.call`,
`rex.session.new_window` and `self:input` all fail with "cannot wait here:
inside pcall, a metamethod, an iterator, or a function a library function
calls" when anything up the stack is a `pcall`. So don't wrap a key handler
in `pcall` if it prompts or opens a window. Have those functions return
`nil, err`, and `pcall` only the plain-Lua part.

From `rex do` scripts, `rex.exec`, `rex.call("session.list_blocks", { session_id })`
(blocks with `block_id`, `flavor`, `label`, `window_id`; no options) and
`rex.call("block_creator.list", ...)` work too. `rex.args` parses
`key=value` arguments, and numbers arrive as numbers.

**`rex do` without `-s` runs in a new session of its own**, and `rex block new`
without `-s` picks a session itself, or fails with "block target default is
ambiguous: multiple sessions are available" when there are several. A script
that plans in one step and opens in another must pass the same `-s` to both.
Seen with 1.1.0-preview.2 on December 23, 2026.

**A `rex do` script can't list another session's blocks.** `rex.call("session.list_blocks", { session_id = OTHER })`
returns nothing (`nil`), while the same call for the script's own session
works. `session.list` lists every session. Ask the CLI instead:
`rex.exec{ "rex", "block", "ls", "-s", OTHER, "--json" }`. Also, `rex.args`
decodes a value that is a JSON object (`opts='{"a":1}'`) into a table.
Checked with 1.1.0-preview.2 on December 23, 2026.

Inside a long-running `rex do` script, `rex.call("session.list_blocks", ...)`
didn't show blocks that *another process* had just created in that session,
while `rex block ls -s` from the CLI did. A fresh `rex do` run sees them. Blocks
the script creates itself show up at once. `rex.block(id)` reaches only blocks
in the script's own session. Seen once, in tests/widgets_open_test.lua, with
1.1.0-preview.2 on December 23, 2026. Not checked further.

## Drawing: `frame`

`frame` is a `rex.tui.frame` userdata with `frame.width` and `frame.height`.
**Coordinates are 1-based.** `print(0, 0, ...)` draws nothing.

| Call | Does |
| --- | --- |
| `frame:print(x, y, ...)` | Draws the pieces from (x, y). Each piece is a string, a number, or a styled span. Returns the x after the text. |
| `frame:print_right(y, ...)` | Draws right-aligned on row y. |
| `frame:fill()` | Clears the frame. |
| `frame:row(i)` | A one-row frame for row i. |
| `frame:apply(style)` | Applies a style to the whole frame. |
| `a, b = frame:cut_top(n)` | Splits off the top n rows. **Returns two frames in visual order**: top (n rows), then the rest. |
| `a, b = frame:cut_bottom(n)` | Returns the rest, then the bottom n rows. |
| `a, b = frame:cut_left(n)` / `cut_right(n)` | The same, for columns. |
| `frame:list{ items, columns, selected, selected_style }` | A list. Each item is a string, a span, or a row table `{ cell, cell }`. Rows with more than one cell need `columns`: a width (number), `"auto"`, or a table with `min_width`, `max_width`, and `align`. `selected` is a 1-based index and is drawn reversed by default. Returns a `rex.tui.list`, with `:move`, `:scroll`, `:at`, `.selected`, `.top`, and `.height`. |
| `frame:hints{ { key = "q", label = "quit" }, ... }` | A key-hint bar: key in bold, label dim, separated by `·`. Hints that don't fit are dropped. |
| `frame:field(rex.tui.field{ text = "draft" })` | A text field. Untried here beyond creating one. |
| `frame:text_view(rex.tui.text_view{ text = s })` | Wrapped, scrollable text (`.wrap`, `:scroll`, `:key`). Untried here beyond creating one. |

Styles:

```lua
local bold_green = rex.tui.style{ fg = "green", bold = true }
frame:print(1, 1, bold_green("ok"), " plain")
```

Call a style on a string to get a span. Passing a style as a separate argument
is an error. Verified fields: `fg` (color names such as `green` and `cyan`, which
map to the terminal palette), `bold`, `dim`, `strikethrough`, and `reverse`.
`bg`, `italic`, and `underline` are likely but **unverified**. Unknown fields are
ignored, with a warning.

## Keys

`keys = { j = fn, down = fn, space = fn, enter = fn, ["shift+j"] = fn, ... }`

- Names are the ones `rex send-key` takes: letters, `space`, `enter`,
  `escape`, `up`, `down`, `left`, `right`, `tab`, `backspace`, and modifiers
  such as `shift+j` or `ctrl+c`.
- `shift+j` is how to bind <kbd>J</kbd>.
- If a key handler changes `self.state`, the block redraws.

## Methods

```lua
methods = {
  get = function(self) return { n = self.state.n } end,
  add = {
    description = "Add an item.",
    args = { text = "string", index = "integer?" },
    run = function(self, args) ... return result end,
  },
}
```

- **Callers' arguments arrive only through the table form with `args`.** A
  bare function gets an empty table.
- The return value is the call's JSON result. `error("message", 0)` fails the
  call with that message, and `rex block call` exits non-zero.
- Rex gives every block that has `draw` the terminal methods (`format`,
  `input`, `resize`, `size`, `write`, `clear`, `reset`, `title`, and others). A
  method with one of those names is rejected: **don't name a method `clear`**.
- Methods are listed with their schemas by `rex block types --json` and
  `rex block inspect BLOCK --json`.
- **A block keeps the method names it was created with.** After a reload,
  existing blocks run the new code for methods they already had (and `create`
  runs again, so state can be upgraded there), but methods added since are
  missing on them: `has no method "set_status"`. New blocks get the full set.
  Open a new block to use new methods. Checked with Rex 1.1.0-preview.2 on
  December 22, 2026, through `rex config reload`; not checked across a server
  restart.

## Events

`events = { changed = { done = "integer", total = "integer" } }` declares an
event, and `self:emit("changed", { done = 1, total = 2 })` sends it.
Subscribers see a `block_event` whose `creator_name` is your creator, whose
`name` is the event name, and whose `payload` is the table. In Lua:

```lua
local ev = rex.wait("com.example.todo.changed", { block_id = id }, 10)
```

Events are queued for a script, so call first and then wait.

## Running commands: `rex.exec`

Checked with Rex 1.1.0-preview.2 on December 23, 2026, while building
`widgets/composelogs`.

```lua
local r, err = rex.exec({ "docker", "ps" }, { cwd = "/tmp", env = { K = "v" } })
-- r = { code = 0, ok = true, stdout = "...", stderr = "..." }; err if it can't start
local h, err = rex.exec.start({ "docker", "logs", "-f", id }, {
  stdout = function(chunk) end,     -- or true / false
  stderr = function(chunk) end,
  timeout = 10 * 365 * 24 * 3600,   -- seconds; there is a default, and it ends long runs
})
h.pid; h:running(); h:kill(); h:wait()   -- wait() returns { code, ok, signal?, timed_out? }
```

- The argv is a list of strings. A table with names or a plain string is an
  error, and so are unknown options, with a warning naming the option.
  `cwd`, `env`, `stdout`, `stderr` and `timeout` work.
- `stdout` and `stderr` callbacks get **chunks, not lines**. Keep the partial
  last line for the next chunk.
- **A command ends when the callback that started it returns.** It gets
  SIGTERM, whether it was started from `create`, a method, a key or a timer.
  `detach = true` is refused in a block plugin ("a command ends with the
  block that started it").
- **Waiting (`rex.exec`, `h:wait()`, `rex.sleep`) can't happen inside
  `pcall`.** It fails with "cannot wait here", and timers made with
  `rex.after` inside a `pcall` never fire. Keep the waiting outside, and
  `pcall` only the code that doesn't wait.
- **A block's own `self:after` callback that waits holds up that block's
  methods**: `rex block call` times out until it returns. Keys and redraws
  still work.
- **Module-level `rex.after` callbacks run one at a time.** A second one,
  even one scheduled from inside the first, runs only after the first
  returns. Block methods keep working meanwhile.
- So a long-running command needs a callback that stays alive, without
  holding up anything. The pattern that works is **one plugin-wide loop**:
  one `rex.after(0, loop)` that runs while any block is open. It starts every
  process, polls `h:running()` instead of waiting, and calls
  `rex.sleep(0.25)` between rounds. `widgets/composelogs/composelogs.lua`
  does this.
- Changing only `self.cache` doesn't redraw the block. Set a flag in the
  output callback, and bump a `self.state` counter from a `self:every(0.15, …)`
  timer to redraw at most a few times a second.
- `self:emit` works from these callbacks and from `rex.after` callbacks.

## Limits and other findings

- **`draw` has a 250 ms budget.** A draw that runs longer fails ("it ran for
  more than 250ms"). After three in a row, Rex stops the block. The server log
  says "block stopped after repeated timeouts", and the block is unavailable
  until it is restored. Callbacks that keep the plugin busy (for example
  `table.remove(t, 1)` on a 2000-entry list for every line) can starve the
  draw too. Keep both cheap.
- **`fg` colours:** the eight names, `bright_*` names such as `bright_cyan`,
  numbers 0–255, `"#rrggbb"`, and `{ light = …, dark = … }`. `bg`, `italic` and
  `underline` are accepted.
- **Key names:** `page_up`, `page_down`, `end`, `/` and digits work.
  `pgup`, `pgdown` and `slash` are rejected with a warning.
- **`self:after(s, fn)` and `self:every(s, fn)` work**, including from
  `create`.
- **`close(self)` is called** when the block closes, and before a plugin
  restart. Kill your processes there.
- **Lua `{}` is sent as a JSON object**, so a method arg declared `array?`
  rejects `b:call("m", { list = {} })` from Lua. JSON callers can pass `[]`.

## Driving a block from outside (and in tests)

```sh
rex block new com.example.todo.todo '{"title":"x"}' -b "$REX_BLOCK" --split right --focus=false
rex block call -b BLOCK METHOD '{"json":"args"}'
rex send-key -b BLOCK j j space     # keys
rex send -b BLOCK 'text'            # typing, for example into self:input
rex capture -b BLOCK                # the screen as text (--format=html for styles)
```

From Lua (`rex do`), use `rex.block(id)`: `b:call("add", {...})`,
`b:input{ parts = { { key = "j" }, { text = "hi" }, { key = "enter" } } }`,
`b:format{}.content` for text and `b:format{ format = "html" }.content` for
styled HTML, and `b:resize{ columns = 60, rows = 12 }`.

**A block only draws when it has a size.** With no app viewing it, nothing has
asked for one, and `capture` is blank. Tests call `resize` first. The
screen updates a moment after a change, so poll `format` until it shows the
expected text.

## Starting a process that outlives its callback

Checked with Rex 1.1.0-preview.2 on December 23, 2026, by the WTF widget,
which starts a gatherer that runs for a minute or more and must not hold up
the block (see [Running commands](#running-commands-rexexec) for the rules this
builds on).

- **`rex.exec` ends the command's whole process group when it returns**, so
  `sh -c 'long-job &'` dies at once. `setsid -f` (util-linux) or
  `systemd-run --user` start it in a new session, which survives.
- **A bare `setsid -f` races:** it forks and returns before the child has
  called `setsid()`, and `rex.exec` sometimes kills the child first (about
  one start in five in the tests). Make the outer shell wait until the child
  has written a ready file, then return. `widgets/wtf/wtf.lua` (`start_job`)
  does this; the child then reports through files that a `self:every` timer
  reads.
- **Callbacks yield while `rex.exec` runs,** so other callbacks run in the
  meantime: `draw` can run in the middle of `create`, a second key press can
  start the same job again, and a timer can find a table changed under its
  `pairs` loop ("invalid key to 'next'"). Set up what `draw` needs in
  `self.cache` before the first `rex.exec`, reserve a job before spawning it,
  and loop over a copy of a table's keys when the body may call `rex.exec`.

## Keys, more

- `"/"` works as a key name. `"slash"` is unknown and ignored with a warning.

## Calling Rex from a plugin

Checked with Rex 1.1.0-preview.2 on December 23, 2026, while building the
bookmarks widget.

- **What a plugin has:** `rex.call`, `rex.block`, `rex.exec`, `rex.on`,
  `rex.json`, `rex.sleep`, `rex.log`, and the standard `io` and `os` (with
  `io.popen` and `os.getenv`). `rex.fs` is `nil`.
- **`rex.call` can't run inside `pcall`**, a metamethod, an iterator, or a
  callback that a library function calls (such as `table.sort`'s comparator).
  It fails with `rex.call: cannot call the API here: inside pcall, …`. The same
  goes for `block:call` and `rex.exec`. You don't need `pcall` anyway:
  `rex.call` and `block:call` **return `nil, message`** on failure rather than
  raising. An error raised in a method's `run` fails that call, with the
  message.
- **`session.view` needs the plugin's connection to be attached** to the
  session. Otherwise it fails with `stream is not attached to session …`
  (409). `session.attach` attaches and returns `{ view = … }`, the same view.
  `session.list` works without attaching.
- **Blocks a plugin creates belong to the plugin's connection,** which owns
  their size, so `resize` from anyone else (a test, a `rex` command) is
  deferred. Call `session.disown_block{ session_id, block_ids }` after
  creating them.
- **`rex.exec` and new terminals use the Rex service's environment.** Under
  systemd its `PATH` can be bare: see [A plugin's PATH](#a-plugins-path-is-the-rex-servers-and-it-can-be-bare).
  A terminal created with `shell = "none"` then fails with
  `executable "sh" not found in PATH`. Without `shell = "none"`, the
  terminal runs the command through `$SHELL -c` (not a login shell), so it
  gets a full PATH only if that shell sets one up (on NixOS, zsh reads
  `/etc/zshenv`, which does; bash `-c` reads nothing). For a program the
  user runs in a terminal (an agent, a dev server), use
  `command = F.login_command(argv)` (below): it runs
  `{ $SHELL, "-lc", "'argv1' 'argv2' …" }`, so the user's own PATH order
  picks the program (a `~/.local/bin/claude` over a stale
  `/usr/local/bin/claude`) and a `#!/usr/bin/env node` script finds `node`.
  Planner and orchestrator agent tabs, bookmarks' resume, the orchestrator's
  other tabs and Blockwire's serve tab all do this. `F.resolve(argv) or argv`
  (an absolute path, run with the service's PATH) is only for helpers such
  as `sh` itself.
- **`self:after(seconds, fn)` works** and changes to `self.state` in it redraw.
  `self:every` exists. Key handlers get only `self`: no client or session.

## Events, keys and actions outside block types

Checked with Rex 1.1.0-preview.2 on December 23, 2026.

- **`rex.on(name, function(ctx, ev))` works in a plugin**, for every session.
  `ctx` has `session_id`, `block_id` and `origin`. `ev` has `type`,
  `creator_name` and `name`, with the payload's fields merged in, such as
  `ev.text`.
- **`rex.on` in `init.lua` does nothing yet.** `rex config reload` warns:
  "1 rex.on handler here does nothing. Handlers in init.lua run from a later
  version of Rex".
- **`rex.bind` in a plugin is accepted but never fires** (`client.key`
  reports `handled: false`). Bind keys in `init.lua`.
- **`rex.action{ name, title, description, args, run = function(ctx, args) }`**
  in `init.lua` defines an action. `rex.action("name", fn)` is an error.
  `ctx` has `session_id`, `block_id` (the focused block), `client_id` and
  `origin`. `rex.bind("ctrl+shift+b", "name")` binds it, `rex do -s S -b B
  name key=value` runs it, and `client.action` runs it from the API.
- **`rex.ui.input{ title, placeholder, value, confirm }`** asks the user for a
  line of text from inside an action (not from a function bound directly to a
  key). It returns the text, or `nil` if the user cancels.

## Terminals: selection, scrollback and resume records

Checked with Rex 1.1.0-preview.2 on December 23, 2026.

- **Selection.** When a mouse selection ends, the terminal sends the block
  event `com.superlogical.terminal.selection_copied` with `text` and `bytes`.
  A large selection comes with an `id` for `blob_read` instead. There is no
  method that reads the current selection, and no event for a keyboard
  (copy mode) selection. A program that turns on mouse reporting, such as
  Claude Code, gets plain drags itself. Shift+drag still selects (in
  `block.event`, send `mods = "shift"`).
- **Mouse events** go through `block.event` with
  `{ type = "mouse", payload = { action = "press" | "motion" | "release", button = "left", x, y, mods, buttons = { left = true } } }`,
  with 0-based cells.
- **Scrollback.** `format{}` returns every row, top of the scrollback first.
  Its line index is the row a bookmark can scroll to. `modes{}` has
  `screen = "alternate"` while a full-screen program runs. Then there is no
  scrollback: Claude Code 2.1 runs this way.
- **The client's scroll position isn't visible to the server.** To scroll a
  client's view of a block, ask the client:
  `client.perform{ client_id, action = "client.scroll.top", block_id, session_id }`,
  then `client.scroll.lines` with `args = { count = N }`. The Rex app answers
  `{ performed_by = … }`. A client that stopped answering times out (set
  `timeout_ms`). `session.select` (`args = { session_id, window_id }`) shows a
  session in a client.
- **`program_resume_records{}`** lists the commands that programs in the
  terminal reported for resuming them (OSC 7577), such as
  `{ program = "claude", command = { "claude", "--resume", ID, … }, cwd, chosen = true, trusted = true }`.
  `rex config check` lists the built-in trust rules: claude, codex, copilot,
  crush, gemini, opencode, pi, vibe. `process{}` gives the foreground process
  with its `name`, `path`, `argv0` and `cwd`.

## More findings (blockwire workspace spike, December 23, 2026)

- **Mouse**: `on = { mouse = function(self, e) end }` receives `{ button =
  "left", kind = "press", mods = "", x = 5, y = 2 }`. The `x` and `y` are
  1-based cells of the block. `keys.mouse` and `on.click` are rejected with a
  warning. A test can send an SGR mouse sequence as text: `rex block call -b B
  input '{"parts":[{"text":"\u001b[<0;5;2M"}]}'`.
- **Processes**: `rex.exec(argv)` returns `{ ok, code, stdout, stderr }`, and
  `curl` works from a plugin. Call it from a `rex.after` coroutine.
- **One sleeping loop per plugin**: a second `rex.after` coroutine started
  while another one loops with `rex.sleep` never ran. Run one plugin-wide loop
  that serves every block, and keep shared state in module-level tables. All
  blocks of a plugin share one Lua state.
- **Integer division**: the runtime is Lua 5.1 (gopher-lua). There's no `//`,
  so use `math.floor(a / b)`.

## More findings (blockwire workspace M1, December 23, 2026)

- **Streams work beside a sleeping loop.** A `rex.exec.start` handle's
  `stdout` callback keeps firing while the plugin-wide `rex.after` loop that
  started it sits in `rex.sleep`. The blockwire widget follows an SSE stream
  (`curl -N`) this way, and an event reaches the screen in under a second.
- **Labelling a pane a plugin opens**: pass it in the layout,
  `rex.session.new_window{ layout = rex.layout.block{ flavor = F, options = O, label = "x" } }`.
  Setting `.label` on the value `rex.layout.block` returned is ignored.
- **`close(self)` runs when the pane's window closes.** Kill the block's
  processes there; the blockwire test checks that none are left.
- In a `gsub` replacement **function**, the returned string is used as is.
  Only a replacement **string** treats `%` specially.

## A plugin's PATH is the Rex server's, and it can be bare

Checked with Rex 1.1.0-preview.2 on December 23, 2026, by reading
`/proc/<plugin pid>/environ` of the live server and by running every test
with `AGENTWIDGETS_BARE_PATH=1`.

- **A Rex server run as a systemd user service gives its plugins a PATH of
  coreutils, findutils, grep, sed and systemd only**: on NixOS, five
  `/nix/store/*/bin` folders. There is no `sh`, `curl`, `git`, `docker`,
  `claude`, `jq`, `gh`, `setsid`, `uuidgen`, `less` or `rex` on it, so
  `rex.exec({ "curl", ... })` fails in real use while every test passes:
  a throwaway test server inherits your shell's PATH.
- `rex.exec` looks a bare name up on the **plugin's** PATH, even when
  `opts.env.PATH` is set (that PATH reaches only the child). A missing
  program comes back as `nil, "<name>: fork/exec …: no such file or
  directory"`, not as an error.
- `opts.env` is **merged** into the server's environment (HOME and the rest
  stay).
- `rex do` scripts run in the CLI's process, with **your shell's** PATH, so a
  test's own `rex.exec{ "sh", ... }` works even when the server's PATH is
  bare. Only plugins (and `init.lua`) get the server's.
- The service's environment also lacks NixOS's `__NIXOS_SET_ENVIRONMENT_DONE`,
  so a `zsh -c` that a terminal starts reads `/etc/zshenv` and gets a full
  PATH there. A test server started from your shell inherits that flag;
  `scripts/lib.sh` drops it in bare-PATH mode so terminals behave as in real
  use.

**So never exec a bare name from a plugin.** Use the shared finder,
`scripts/lib/find_program.lua`:

```lua
local root = here:gsub("widgets%.NAME$", "")           -- "" in tests, "agentwidgets." when installed
local F = require(root .. "scripts.lib.find_program")
F.find("curl")                -- "/run/current-system/sw/bin/curl", or nil
F.exec({ "curl", "-s", url }) -- rex.exec with argv[1] resolved; nil, F.message("curl") when missing
F.start(argv, opts)           -- the same for rex.exec.start
F.resolve(argv)               -- a copy with argv[1] absolute, or nil, message
F.login_command(argv)         -- a terminal command: { $SHELL, "-lc", "'argv1' 'argv2' …" }
F.shell_line(argv)            -- argv as one shell line, every word single-quoted
F.missing({ "claude", "jq" }) -- the names that can't be found
F.message("curl")             -- "curl isn't on the Rex server's PATH or in the usual places (…)"
F.child_env({ K = "v" })      -- opts.env for a shell script: PATH = the server's PATH, then the fallback dirs
F.child_env({ PATH = "/x" })  -- a given PATH goes in front: "/x:" .. the computed PATH
F.forget("curl")              -- drop a cached path
```

- It looks in the **absolute** entries of PATH (relative ones are skipped),
  then in `F.fallback_dirs(HOME, USER)`, in order:
  `/run/current-system/sw/bin`, `/etc/profiles/per-user/$USER/bin`,
  `~/.nix-profile/bin`, `~/.local/state/nix/profile/bin`,
  `/nix/var/nix/profiles/default/bin`, `/opt/homebrew/bin`, `/usr/local/bin`,
  `/usr/bin`, `/bin`, then `~/.local/bin` (where Claude Code's installer puts
  `claude`).
- A file counts only if the server user may read it and it is a regular file
  the user may execute: `test -f F -a -x F`, run through `rex.exec` with
  `test` by absolute path. A `test` candidate counts only when running it
  works, so a folder or a non-executable file named `test` early on PATH is
  passed over. A readable file without the x bit, or a folder, is skipped,
  and so is an executable the user can't read (mode `0711`). When no working
  `test` is found (or outside a plugin, without `rex.exec`), `F.executable`
  falls back to readability alone.
- Hits are cached, misses aren't (installing a program later needs no plugin
  restart). When a cached path fails to start, its entry is dropped and the
  program is looked up again; it runs a second time only when that finds a
  different path (it moved, as after a profile switch).
- **Terminals run programs through the user's login shell**:
  `options = { command = F.login_command(argv), cwd = … }`. With an absolute
  `$SHELL` that is `{ $SHELL, "-lc", line }`, where `line` is
  `F.shell_line(argv)`: every word single-quoted, so spaces, quotes and `;`
  stay inside their word. The user's own PATH order then wins, which the
  finder can't know. When `$SHELL` is unset or not absolute, it is the
  finder's absolute `sh` with `PATH=F.child_path()` set in the line.
- `F.find`, `F.exec` and `F.start` call `rex.exec`, so not inside `pcall`.
- A shell script a plugin runs (WTF's `wtf-gather`, bookmarks' transcript
  search) gets `opts = { env = F.child_env() }`: its own commands then find
  the same programs, in the same order. `F.child_env` appends the fallback
  dirs after the server's PATH rather than prepending them, so the server's
  PATH still wins, exactly as `F.find` decides. A `PATH` in its argument is
  put in front of that, not in place of it.
- An agent CLI (the orchestrator's `clis`) is checked the way its tab runs
  it: `$SHELL -lc 'command -v NAME'`. One the server's PATH lacks is fine when
  the login shell finds it; only one the login shell can't find is a problem.
- Say when a program is missing: in the pane and in `get` (as `problems`, or
  the widget's error field), with `F.message(name)`, rather than failing
  quietly.
- `AGENTWIDGETS_BARE_PATH=1 scripts/test.sh` runs every test against a server
  with that bare PATH; `tests/find_program_test.lua` tests the finder.
