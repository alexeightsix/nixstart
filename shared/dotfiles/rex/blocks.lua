-- "Custom Blocks…" in the command palette, prefix + w: the blocks that plugins add to the
-- machine of the pane. Enter opens one beside the pane, or goes to it if this tab has it.
-- The first sentence: the rest tells agents when to use it.
local function first(text)
  if not text or text == "" then return end
  text = text:match("^(.-)%.%s") or text:gsub("%.$", "")
  return #text > 140 and text:sub(1, 137):gsub("%s+%S*$", "") .. "…" or text
end

rex.action{
  name = "custom_blocks",
  title = "Custom Blocks…",
  description = "See the blocks that plugins add here, and open one",
  keywords = "widgets plugins registered types",
  run = function(ctx)
    local on = ctx.server and rex.server(ctx.server) or rex
    local function call(method, args)
      local r, err = on.call(method, args)
      if not r then error(err, 0) end
      return r
    end

    local here
    local open = {} -- how many of each the session has, or the one in this tab
    local blocks = call("session.list_blocks", { session_id = ctx.session_id }).blocks or {}
    for _, b in ipairs(blocks) do
      if b.block_id == ctx.block_id then here = b.window_id end
    end
    for _, b in ipairs(blocks) do
      local o = open[b.flavor] or { count = 0 }
      o.count = o.count + 1
      if b.window_id and b.window_id == here then o.block = o.block or b.block_id end
      open[b.flavor] = o
    end

    local items, by = {}, {}
    for _, c in ipairs(call("block_creator.list", {}).creators or {}) do
      local broken = c.availability
      if c.plugin then
        for _, f in ipairs(c.flavors or { { flavor = c.name, title = c.title } }) do
          local o = open[f.flavor]
          local detail = broken and broken.state or o and (o.block and "in this tab" or o.count .. " open")
          by[f.flavor] = { flavor = f, broken = broken, block = o and o.block }
          items[#items + 1] = { id = f.flavor, title = f.title or f.flavor, subtitle = first(f.description or c.description) or f.flavor, detail = detail }
        end
      end
    end
    if #items == 0 then error("No plugin adds a block here.", 0) end
    table.sort(items, function(a, b) return a.title:lower() < b.title:lower() end)

    local id = rex.ui.pick{ title = "Custom Blocks", items = items }
    if not id then return end
    local it = by[id]
    if it.broken then error(id .. ": " .. (it.broken.message or it.broken.reason), 0) end
    if it.block then
      call("session.focus_block", { session_id = ctx.session_id, block_id = it.block })
      return
    end
    local options
    local schema = it.flavor.options_schema -- may be true or false: any options, or none
    for _, name in ipairs(type(schema) == "table" and schema.required or {}) do
      local value = rex.ui.input{ title = (it.flavor.title or id) .. ": " .. name }
      if not value then return end
      options = options or {}
      options[name] = value
    end
    call("session.new_split", {
      session_id = ctx.session_id,
      anchor_id = ctx.block_id,
      direction = "horizontal",
      side = "after",
      focus = true,
      layout = { block = { flavor = id, label = it.flavor.title, options = options } },
    })
  end,
}
rex.bind("ctrl+b>w", "custom_blocks")
