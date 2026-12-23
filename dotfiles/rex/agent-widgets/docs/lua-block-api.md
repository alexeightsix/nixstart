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
| `self:input{ title = "...", value = "..." }` | Shows a one-line prompt at the bottom of the block and **suspends** the callback until the user answers. Returns the text, or `nil` after <kbd>Esc</kbd>. Use it from keys, not from `draw`. |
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
