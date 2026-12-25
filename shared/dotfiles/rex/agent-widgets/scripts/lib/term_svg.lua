-- Render a Rex terminal capture (format = "html") as an SVG "screenshot":
-- a terminal window with the block's screen in it. scripts/screenshots.sh
-- turns the SVG into a PNG with resvg.
--
--   local svg = require("scripts.lib.term_svg")
--   local html = rex.block(id):format{ format = "html" }.content
--   io.open("shot.svg", "w"):write(svg.render(html, { columns = 60, rows = 12, title = "Checklist" }))

local M = {}

M.theme = {
  bg = "#14161b", fg = "#d7dae0", chrome = "#1d2027", border = "#2b2f38",
  palette = {
    [0] = "#1d2026", "#e5636b", "#7ccf8a", "#e6c07b", "#6aa7f0", "#c58af0", "#5fc7d1", "#c8ccd4",
    "#5c6370", "#ff7b84", "#98e2a5", "#f2d49b", "#8cbcf7", "#d6a8f7", "#7fdbe3", "#eef0f3",
  },
}

local CELL_W, CELL_H, FONT_SIZE = 8.4, 20, 14
local PAD, BAR = 16, 30

local function utf8_char(cp)
  if cp < 0x80 then return string.char(cp) end
  if cp < 0x800 then return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40) end
  if cp < 0x10000 then
    return string.char(0xE0 + math.floor(cp / 0x1000), 0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
  end
  return string.char(0xF0 + math.floor(cp / 0x40000), 0x80 + math.floor(cp / 0x1000) % 0x40,
    0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
end

local function decode(s)
  s = s:gsub("&#x(%x+);", function(h) return utf8_char(tonumber(h, 16)) end)
  s = s:gsub("&#(%d+);", function(d) return utf8_char(tonumber(d)) end)
  return (s:gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&quot;", '"'):gsub("&#39;", "'"):gsub("&amp;", "&"))
end

local function xml(s)
  return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

local function ulen(s)
  local _, n = s:gsub("[^\128-\191]", "")
  return n
end

local function color(v)
  if not v then return nil end
  local n = v:match("var%(%-%-vt%-palette%-(%d+)%)")
  if n then return M.theme.palette[tonumber(n)] or M.theme.fg end
  if v:match("^#%x+$") or v:match("^rgb") then return v end
  return nil
end

-- Parse one line of the capture into runs: { text, col, style = {...} }.
local function parse_line(line)
  local runs, col, pos = {}, 0, 1
  while pos <= #line do
    local s, e, style, text = line:find('<div style="display: inline;([^"]*)">(.-)</div>', pos)
    local plain = line:sub(pos, (s or #line + 1) - 1):gsub("<[^>]*>", "")
    if #plain > 0 then
      plain = decode(plain)
      runs[#runs + 1] = { text = plain, col = col, style = {} }
      col = col + ulen(plain)
    end
    if not s then break end
    text = decode(text:gsub("<[^>]*>", ""))
    local st = {
      bold = style:find("font%-weight: bold") ~= nil,
      dim = style:find("opacity: 0%.5") ~= nil,
      strike = style:find("line%-through") ~= nil,
      underline = style:find("underline") ~= nil,
      italic = style:find("font%-style: italic") ~= nil,
      reverse = style:find("invert%(100%%%)") ~= nil,
      fg = color(style:match("[^-]color: ([^;]+);") or style:match("^color: ([^;]+);")),
      bg = color(style:match("background%-color: ([^;]+);")),
    }
    runs[#runs + 1] = { text = text, col = col, style = st }
    col = col + ulen(text)
    pos = e + 1
  end
  return runs
end

function M.render(html, opts)
  opts = opts or {}
  local cols, rows = opts.columns or 80, opts.rows or 24
  local t = M.theme
  local body = html:gsub('^%s*<div style="font%-family: monospace; white%-space: pre;">', ""):gsub("</div>%s*$", "")
  local lines = {}
  for line in (body .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end

  local W = math.floor(PAD * 2 + cols * CELL_W + 0.5)
  local H = BAR + PAD * 2 + rows * CELL_H
  local out = {}
  local function add(s) out[#out + 1] = s end

  add(string.format('<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d">', W, H, W, H))
  add(string.format('<rect x="0.5" y="0.5" width="%d" height="%d" rx="10" fill="%s" stroke="%s"/>', W - 1, H - 1, t.bg, t.border))
  add(string.format('<path d="M0.5 %d V10.5 A10 10 0 0 1 10.5 0.5 H%d A10 10 0 0 1 %d 10.5 V%d Z" fill="%s"/>',
    BAR, W - 10.5, W - 0.5, BAR, t.chrome))
  for i, c in ipairs({ "#ff5f57", "#febc2e", "#28c840" }) do
    add(string.format('<circle cx="%d" cy="%d" r="6" fill="%s"/>', 6 + i * 16, BAR / 2, c))
  end
  if opts.title then
    add(string.format('<text x="%d" y="%d" fill="%s" fill-opacity="0.6" font-family="JetBrains Mono, monospace" font-size="12" text-anchor="middle">%s</text>',
      W / 2, BAR / 2 + 4, t.fg, xml(opts.title)))
  end

  local x0, y0 = PAD, BAR + PAD
  for r = 1, math.min(rows, #lines) do
    local y = y0 + (r - 1) * CELL_H
    for _, run in ipairs(parse_line(lines[r])) do
      local st = run.style
      local fg, bg = st.fg or t.fg, st.bg
      if st.reverse then fg, bg = (st.bg or t.bg), (st.fg or t.fg) end
      local x = x0 + run.col * CELL_W
      local n = ulen(run.text)
      if bg then
        add(string.format('<rect x="%.1f" y="%d" width="%.1f" height="%d" fill="%s"/>', x, y, n * CELL_W, CELL_H, bg))
      end
      if run.text:find("[^ ]") then
        local attrs = { string.format('fill="%s"', fg) }
        if st.bold then attrs[#attrs + 1] = 'font-weight="bold"' end
        if st.italic then attrs[#attrs + 1] = 'font-style="italic"' end
        if st.dim then attrs[#attrs + 1] = 'fill-opacity="0.5"' end
        if st.strike then attrs[#attrs + 1] = 'text-decoration="line-through"'
        elseif st.underline then attrs[#attrs + 1] = 'text-decoration="underline"' end
        -- Place each character in its cell so box glyphs and wide fonts stay on the grid.
        local col = 0
        local chars = {}
        local block_start
        local function flush_blocks()
          -- Draw a run of full blocks as one rect so it has no seams.
          if block_start then
            add(string.format('<rect x="%.1f" y="%d" width="%.1f" height="%d" fill="%s"%s/>',
              x + block_start * CELL_W, y + 2, (col - block_start) * CELL_W, CELL_H - 4, fg,
              st.dim and ' fill-opacity="0.5"' or ""))
            block_start = nil
          end
        end
        for ch in run.text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
          if ch == "█" then
            block_start = block_start or col
          else
            flush_blocks()
            if ch ~= " " then
              chars[#chars + 1] = string.format('<tspan x="%.1f">%s</tspan>', x + col * CELL_W, xml(ch))
            end
          end
          col = col + 1
        end
        flush_blocks()
        add(string.format('<text y="%d" font-family="JetBrains Mono, monospace" font-size="%d" xml:space="preserve" %s>%s</text>',
          y + 15, FONT_SIZE, table.concat(attrs, " "), table.concat(chars)))
      end
    end
  end
  add("</svg>")
  return table.concat(out, "\n")
end

return M
