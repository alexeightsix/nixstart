-- Runs inside the drawer's embedded Neovim (started with --clean). Neovim
-- draws nothing: it tells the drawer what to draw, and the drawer never
-- waits on it, so a half-typed command ("d, f) cannot hang the UI.
-- The drawer talks to Neovim over its stdin and stdout (--embed).
local chan
for _, c in ipairs(vim.api.nvim_list_chans()) do
  if c.stream == 'stdio' then
    chan = c.id
  end
end
local bufs = {}

vim.o.clipboard = 'unnamedplus' -- y and p use the system clipboard (xclip)
vim.o.undolevels = 1000
-- Esc leaves insert mode at once: nothing here starts with Esc, so no waiting to see.
vim.o.ttimeoutlen = 0

-- The byte offset of (row, col) in the buffer's text, lines joined by "\n".
local function offset(lines, row, col)
  local at = 0
  for i = 1, row - 1 do
    at = at + #lines[i] + 1
  end
  return at + math.min(col, #(lines[row] or ''))
end

local function push()
  local name = vim.b.drawer
  if not name then
    return
  end
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local text = table.concat(lines, '\n')
  local cursor = vim.api.nvim_win_get_cursor(0)
  local mode = vim.api.nvim_get_mode().mode
  local at = offset(lines, cursor[1], cursor[2])
  local selection = vim.NIL
  if mode == 'v' or mode == 'V' or mode == '\22' then
    local v = vim.fn.getpos('v')
    local from, to = { v[2], v[3] - 1 }, { cursor[1], cursor[2] }
    if from[1] > to[1] or (from[1] == to[1] and from[2] > to[2]) then
      from, to = to, from
    end
    local a, b
    if mode == 'V' then
      a, b = offset(lines, from[1], 0), offset(lines, to[1], math.huge)
    else
      -- shortcut: blockwise selections are drawn as charwise ones; draw
      -- the block if anyone uses <C-v> here.
      a, b = offset(lines, from[1], from[2]), offset(lines, to[1], to[2])
      if b < #text then
        b = b + 1 + vim.str_utf_end(text, b + 1)
      end
    end
    selection = { a, b }
  end
  vim.rpcnotify(chan, 'state', name, text, at, mode, selection)
end

vim.api.nvim_create_autocmd(
  { 'TextChanged', 'TextChangedI', 'TextChangedP', 'CursorMoved', 'CursorMovedI', 'ModeChanged' },
  { callback = push }
)

local function submit()
  local name = vim.b.drawer
  local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
  vim.api.nvim_buf_set_lines(0, 0, -1, false, {})
  if vim.api.nvim_get_mode().mode ~= 'i' then
    vim.cmd('startinsert')
  end
  vim.rpcnotify(chan, 'submit', name, text)
end

Drawer = {}

-- Shows the buffer called `name`, made on first use. `text` replaces its
-- lines when given. A single-line buffer is a title: Enter saves it and
-- Escape in normal mode gives up; any other buffer sends on Ctrl+Enter.
function Drawer.open(name, text, insert, single_line)
  local buf = bufs[name]
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then
    buf = vim.api.nvim_create_buf(true, true)
    vim.b[buf].drawer = name
    bufs[name] = buf
    local map = function(modes, lhs, rhs)
      vim.keymap.set(modes, lhs, rhs, { buffer = buf })
    end
    if single_line then
      map({ 'n', 'i' }, '<CR>', submit)
      map('n', '<Esc>', function()
        vim.rpcnotify(chan, 'cancel', name)
      end)
    else
      map({ 'n', 'i' }, '<C-CR>', submit)
    end
    -- Ctrl+V pastes in insert mode, as in other text fields; <C-q> is
    -- vim's own literal insert, if needed.
    map('i', '<C-v>', '<C-r><C-o>+')
  end
  if text ~= vim.NIL and text ~= nil then
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(text, '\n'))
  end
  vim.api.nvim_set_current_buf(buf)
  if text ~= vim.NIL and text ~= nil then
    local last = vim.api.nvim_buf_line_count(buf)
    vim.api.nvim_win_set_cursor(0, { last, 0 })
    vim.cmd('startinsert!')
  elseif insert then
    -- Where insert mode last stopped in this buffer, as `gi` does.
    local mark = vim.api.nvim_buf_get_mark(buf, '^')
    local row = math.max(mark[1], 1)
    local line = vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ''
    if mark[2] >= #line then
      vim.api.nvim_win_set_cursor(0, { row, 0 })
      vim.cmd('startinsert!')
    else
      vim.api.nvim_win_set_cursor(0, { row, mark[2] })
      vim.cmd('startinsert')
    end
  else
    vim.cmd('stopinsert')
  end
  push()
end

-- Replaces the current buffer's text, with the caret at byte `at`, typing.
function Drawer.replace(text, at)
  local lines = vim.split(text, '\n')
  vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  local row, col = 1, at
  while row < #lines and col > #lines[row] do
    col = col - #lines[row] - 1
    row = row + 1
  end
  vim.api.nvim_win_set_cursor(0, { row, col })
  vim.cmd(col >= #lines[row] and 'startinsert!' or 'startinsert')
  push()
end

-- Replaces the text of the buffer called `name`, shown or not.
function Drawer.set(name, text)
  local buf = bufs[name]
  if buf and vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(text, '\n'))
  end
end

-- Sends the current buffer, as Ctrl+Enter does.
Drawer.submit = submit

-- Vim's own commands, as the drawer means them: writing sends, quitting
-- hides the drawer. An abbreviation only stands in for the whole command
-- line, so `:w file` and `:%s/q/x/` are left alone.
vim.api.nvim_create_user_command('DrawerSend', submit, {})
vim.api.nvim_create_user_command('DrawerHide', function()
  vim.rpcnotify(chan, 'hide')
end, {})
local function alias(from, to)
  vim.cmd(('cnoreabbrev <expr> %s getcmdtype() ==# ":" && getcmdline() ==# "%s" ? "%s" : "%s"'):format(from, from, to, from))
end
for _, cmd in ipairs({ 'w', 'wq', 'x', 'wa', 'wqa', 'xa' }) do
  alias(cmd, 'DrawerSend')
end
for _, cmd in ipairs({ 'q', 'qa', 'quit', 'qall' }) do
  alias(cmd, 'DrawerHide')
end

function Drawer.drop(name)
  local buf = bufs[name]
  bufs[name] = nil
  if buf and vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_delete(buf, { force = true })
  end
end
