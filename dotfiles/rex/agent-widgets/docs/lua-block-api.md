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
| `close` | function | Accepted, but untried here. |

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
| `self:after(s, fn)`, `self:every(s, fn)` | Timers. `every` runs fn every s seconds while the block exists, and changing `self.state` in fn redraws (checked by the WTF widget; `after` by the planner). Re-register them in `create`, which runs again on restore. |
| `self:close()` | Closes the block. Seen in the binary, untried here. |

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

## Running commands: `rex.exec`

Checked with Rex 1.1.0-preview.2 on December 23, 2026, by the WTF widget.

- `rex.exec{ "cmd", "arg", ... }` takes an argv table, waits for the command,
  and returns `{ code, stdout, stderr }`. There is no shell unless you run
  `sh -c`.
- **It can't be called inside `pcall`** (or a metamethod or iterator): it
  fails with `rex.exec: cannot wait here: inside pcall, ...`. Call it bare.
- **`io.popen` doesn't exist** in plugins: `io.popen is not available in Rex:
  use rex.exec{...}`. `io.open` for files works.
- **The command's whole process group is killed when it returns**, so
  `sh -c 'long-job &'` dies at once. To start something that outlives the
  call, use `setsid -f` (or `systemd-run --user`), and wait until the child
  has started before returning: with a bare `setsid -f`, `rex.exec` sometimes
  kills the child before `setsid()` runs. `widgets/wtf/wtf.lua` (`start_job`)
  waits for the child to write a ready file. Options such as
  `rex.exec(argv, { detach = true })` aren't supported: nothing runs.
- **Callbacks yield while `rex.exec` runs.** Other callbacks, including `draw`,
  can run in the meantime, even in the middle of `create`. Set up everything
  `draw` needs in `self.cache` before the first `rex.exec`.
- The plugin's environment has the user's `PATH`.

## Keys, more

- `"/"` works as a key name. `"slash"` is unknown and ignored with a warning.
