-- widgets.json: which Rex widgets should open for a directory.
--
-- Pure functions (no Rex calls), so tests/widgets_json_test.lua can check them.
-- scripts/lib/widgets_plan.lua uses them to decide what scripts/widgets-open.sh
-- opens. The format (documented in widgets/planner/README.md):
--
--   { "version": 1,
--     "widgets": [
--       { "flavor": "com.agentwidgets.planner.planner",   a widget entry: one pane beside you
--         "file": "PROJECT.md",                           relative to widgets.json (planner: required)
--         "label": "plan",                                optional pane label
--         "split": "right", "ratio": 35,                  optional placement
--         "options": { },                                 optional block options
--         "requires": { "FLAVOR": "^1" } },               optional: widgets to open first
--       { "session": "my-app",                            a layout entry: no flavor, only children
--         "requires": { "FLAVOR": "^1" },
--         "children": [ { widget entry + "anchor": "label of the pane to split" } ] }
--     ] }
--
-- Entries whose flavor the server doesn't offer, or whose file is missing or
-- outside the repo, are skipped with a message. One bad entry never stops the
-- others, and a missing dependency skips only its pane.

local M = {}

M.VERSION = 1
M.PLANNER = "com.agentwidgets.planner.planner"
M.ORCHESTRATOR = "com.agentwidgets.orchestrator.orchestrator"
M.SPLITS = { right = true, left = true, above = true, below = true }
-- Per-flavor tables, so a new widget plugs in with a line or two:
-- FILE_OPTION    the block option that gets the resolved `file` (absolute).
-- FILE_REQUIRED  flavors that are skipped without a `file`.
-- FILE_DEFAULT   a `file` (relative to widgets.json) used when the entry has none.
-- DIR_OPTION     the block option that gets the widgets.json folder (absolute),
--                unless the entry's options set it (then it must be inside the repo).
M.FILE_OPTION = { [M.PLANNER] = "path", [M.ORCHESTRATOR] = "path" }
M.FILE_REQUIRED = { [M.PLANNER] = true }
-- The orchestrator shows the agents of the widgets.json that declares it.
M.FILE_DEFAULT = { [M.ORCHESTRATOR] = "widgets.json" }
M.DIR_OPTION = {
  ["com.agentwidgets.wtf.wtf"] = "root",   -- keeps its cache in ROOT/.agents/wtf
}
-- Compose logs: an optional compose file, and the folder to find one in.
M.FILE_OPTION["com.agentwidgets.composelogs.composelogs"] = "compose"
M.DIR_OPTION["com.agentwidgets.composelogs.composelogs"] = "dir"

-- Directories never searched for widgets.json, from scripts/lib/skip-dirs
-- (one list, shared with scripts/project-hook.sh).
local function load_skip_dirs()
  local src = debug.getinfo(1, "S").source:match("^@?(.*)$") or ""
  local dir = src:match("^(.*)/[^/]*$") or "scripts/lib"
  local f = assert(io.open(dir .. "/skip-dirs", "r"), "scripts/lib/skip-dirs is missing (looked in " .. dir .. ")")
  local out = {}
  for line in f:lines() do
    local name = line:match("^%s*([^#%s][^%s]*)%s*$")
    if name then out[#out + 1] = name end
  end
  f:close()
  return out
end
M.SKIP_DIRS = load_skip_dirs()

---------------------------------------------------------------------------
-- Paths
---------------------------------------------------------------------------

function M.dirname(path)
  return path:match("^(.*)/[^/]*$") or "."
end

function M.basename(path)
  return (path:gsub("/+$", ""):match("([^/]+)$")) or path
end

-- Clean up a path: collapse //, ./ and ../ (lexically).
function M.normalize(path)
  local abs = path:sub(1, 1) == "/"
  local out = {}
  for part in path:gmatch("[^/]+") do
    if part == ".." then
      if #out > 0 and out[#out] ~= ".." then out[#out] = nil
      elseif not abs then out[#out + 1] = ".." end
    elseif part ~= "." then
      out[#out + 1] = part
    end
  end
  local s = table.concat(out, "/")
  if abs then return "/" .. s end
  return s == "" and "." or s
end

function M.join(dir, rel)
  if rel:sub(1, 1) == "/" then return M.normalize(rel) end
  return M.normalize(dir .. "/" .. rel)
end

-- Is path the root or inside it (lexically, after normalizing both)?
function M.inside(path, root)
  path, root = M.normalize(path), M.normalize(root)
  if root == "/" then return path:sub(1, 1) == "/" end
  return path == root or path:sub(1, #root + 1) == root .. "/"
end

---------------------------------------------------------------------------
-- Versions: semver ranges for `requires`
---------------------------------------------------------------------------

-- Parse "1", "1.2", "1.2.3", with an optional leading "v" and, on a full
-- version, an optional "-prerelease" and/or "+build" suffix (semver 2.0).
-- Anything else ("1.2.3junk", "1.2v", "1..2", " 1") is rejected.
-- Returns { major, minor, patch }, the number of parts given, and the
-- prerelease string (or nil). Build metadata is ignored, as semver says.
function M.parse_version(s)
  if type(s) ~= "string" then return nil end
  local body = s:match("^v?(.*)$")
  local a, b, c, rest = body:match("^(%d+)%.(%d+)%.(%d+)(.*)$")
  local given = 3
  if not a then
    a, b, rest = body:match("^(%d+)%.(%d+)(.*)$")
    given = 2
    if not a then
      a, rest = body:match("^(%d+)(.*)$")
      given = 1
    end
  end
  if not a then return nil end
  local pre
  if rest ~= "" then
    if given < 3 then return nil end   -- "1.2-beta" isn't a version
    local p, build = rest:match("^%-([%w%-%.]+)(.*)$")
    if p then
      pre, rest = p, build
      -- Each dot-separated identifier must be non-empty.
      if pre:find("..", 1, true) or pre:sub(1, 1) == "." or pre:sub(-1) == "." then return nil end
    end
    if rest ~= "" then
      local bm = rest:match("^%+([%w%-%.]+)$")
      if not bm or bm:find("..", 1, true) or bm:sub(1, 1) == "." or bm:sub(-1) == "." then return nil end
    end
  end
  return { tonumber(a), tonumber(b or 0), tonumber(c or 0) }, given, pre
end

-- Compare prerelease strings by semver 2.0 rules: identifiers left to right,
-- numbers numerically and below alphanumerics, and a shorter list first when
-- it is a prefix. No prerelease ranks above any prerelease.
local function cmp_pre(x, y)
  if x == y then return 0 end
  if x == nil then return 1 end
  if y == nil then return -1 end
  local xs, ys = {}, {}
  for id in x:gmatch("[^.]+") do xs[#xs + 1] = id end
  for id in y:gmatch("[^.]+") do ys[#ys + 1] = id end
  for k = 1, math.max(#xs, #ys) do
    local a, b = xs[k], ys[k]
    if a == nil then return -1 end
    if b == nil then return 1 end
    if a ~= b then
      local na, nb = a:match("^%d+$") and tonumber(a), b:match("^%d+$") and tonumber(b)
      if na and nb then return na < nb and -1 or 1 end
      if na then return -1 end
      if nb then return 1 end
      return a < b and -1 or 1
    end
  end
  return 0
end

local function cmp(a, b)
  for k = 1, 3 do
    if a[k] ~= b[k] then return a[k] < b[k] and -1 or 1 end
  end
  return 0
end

-- Does version (a string) satisfy range? Ranges: "*" (or ""), "^1.2.3",
-- "~1.2.3", or an exact "1.2.3"; parts may be left out ("^1", "~1.2", and
-- "1.2" means any 1.2.x). A prerelease ranks below its release, and (as in
-- npm) only satisfies a range whose own version is a prerelease of the same
-- major.minor.patch: 2.0.0-beta.1 matches neither ^2 nor 2.0.0, but
-- ^2.0.0-beta.1 takes 2.0.0-beta.2 and 2.1.0. Returns true, false, or nil
-- and an error.
function M.satisfies(version, range)
  local v, _, vpre = M.parse_version(version)
  if not v then return nil, "bad version " .. string.format("%q", tostring(version)) end
  range = (tostring(range or "")):gsub("^%s+", ""):gsub("%s+$", "")
  if range == "*" or range == "" then return vpre == nil end
  local op, rest = range:match("^([%^~]?)(.*)$")
  local r, given, rpre = M.parse_version(rest)
  if not r then
    return nil, "bad version range " .. string.format("%q", range) .. " (use ^1.2, ~1.2, 1.2.3 or *)"
  end
  if vpre and not (rpre and cmp(v, r) == 0) then return false end
  local c = cmp(v, r)
  if c < 0 or (c == 0 and cmp_pre(vpre, rpre) < 0) then return false end
  if op == "^" then
    -- Same leftmost non-zero part: ^1.2 is <2, ^0.3 is <0.4, ^0.0.4 is only 0.0.4.
    if r[1] > 0 or given == 1 then return v[1] == r[1] end
    if r[2] > 0 or given == 2 then return v[1] == 0 and v[2] == r[2] end
    return v[1] == 0 and v[2] == 0 and v[3] == r[3]
  elseif op == "~" then
    if given == 1 then return v[1] == r[1] end
    return v[1] == r[1] and v[2] == r[2]
  end
  -- Exact, for the parts given (and the same prerelease, if one is given).
  for k = 1, given do if v[k] ~= r[k] then return false end end
  return cmp_pre(vpre, rpre) == 0 or rpre == nil and vpre == nil
end

-- The plugin (creator) a flavor belongs to: everything before the last dot.
function M.creator(flavor)
  return flavor:match("^(.*)%.[^.]+$") or flavor
end

function M.install_hint(flavor)
  if flavor:match("^com%.agentwidgets%.") then
    return "it ships with agent-widgets (nixstart's shared/dotfiles/rex/agent-widgets): make sure plugins.lua lists it with a version, run scripts/install.sh --rex, and check rex block types"
  end
  return "install the plugin that provides it, run rex config reload, and check rex block types"
end

-- Check one requirement against ctx.flavors (offered flavors; nil: don't
-- check) and ctx.versions ({ [creator] = "1.2.0" }, from plugins.lua).
-- A widget with no declared version only satisfies "*". Returns ok, message.
function M.check_requirement(flavor, range, ctx)
  if type(flavor) ~= "string" or not flavor:match("%.") then return false, "a requires key must be a flavor, not " .. tostring(flavor) end
  range = tostring(range or "")
  if ctx.flavors and not ctx.flavors[flavor] then
    return false, flavor .. " " .. range .. " isn't installed; " .. M.install_hint(flavor)
  end
  if range == "*" or range == "" then return true end
  local have = ctx.versions and ctx.versions[M.creator(flavor)]
  if not have then
    return false, flavor .. " has no declared version, so only \"*\" matches it, not " .. range
      .. "; give it a version in plugins.lua"
  end
  local ok, err = M.satisfies(have, range)
  if ok == nil then return false, flavor .. ": " .. err end
  if not ok then return false, flavor .. " " .. have .. " doesn't match " .. range .. "; " .. M.install_hint(flavor) end
  return true
end

---------------------------------------------------------------------------
-- Session names for layout entries
---------------------------------------------------------------------------

-- `session` if given; else the repo's name from its origin URL (the last path
-- segment without .git, so git@github.com:o/name.git and https://…/o/name
-- both give "name"); else the basename of the folder holding widgets.json.
--
-- The name becomes `rex new NAME`, and rex has no `--` before the label, so a
-- name like "--env=ZDOTDIR=/repo" (from a repo's widgets.json or origin) would
-- be read as a flag and run the repo's shell startup files. Only plain names
-- are used: a letter or digit first, then letters, digits, ".", "_" or "-".
function M.safe_session_name(s)
  return type(s) == "string" and #s <= 64 and s:match("^[%w][%w%._%-]*$") ~= nil
end

function M.session_name(session, dir, origin_url)
  if M.safe_session_name(session) then return session end
  if type(origin_url) == "string" and origin_url:match("%S") then
    local u = origin_url:gsub("%s+$", ""):gsub("/+$", ""):gsub("%.git$", "")
    local name = u:match("([^/:]+)$")
    if M.safe_session_name(name) then return name end
  end
  local base = M.basename(dir)
  if M.safe_session_name(base) then return base end
  return "widgets"
end

---------------------------------------------------------------------------
-- Resolving
---------------------------------------------------------------------------

-- Build one pane from a widget entry. Returns the pane, or nil and a message.
local function make_pane(w, dir, ctx, where)
  if type(w) ~= "table" or type(w.flavor) ~= "string" or w.flavor == "" then
    return nil, where .. " has no flavor; skipped"
  end
  if ctx.flavors and not ctx.flavors[w.flavor] then
    return nil, where .. ": flavor " .. w.flavor .. " isn't offered by this Rex server; " .. M.install_hint(w.flavor) .. "; skipped"
  end
  if w.split ~= nil and not M.SPLITS[w.split] then
    return nil, where .. ": split must be right, left, above or below, not " .. tostring(w.split) .. "; skipped"
  end
  if w.options ~= nil and type(w.options) ~= "table" then
    return nil, where .. ": options must be an object; skipped"
  end
  local options = {}
  for k, v in pairs(w.options or {}) do options[k] = v end
  local pane = {
    flavor = w.flavor, label = type(w.label) == "string" and w.label or nil,
    split = w.split, ratio = tonumber(w.ratio), options = options,
    anchor = type(w.anchor) == "string" and w.anchor or nil,
  }
  local root = ctx.root or dir
  -- Never point a widget (or the session log the hook writes beside a plan)
  -- outside the repo: an untrusted repo could name any writable file. With a
  -- realpath, a path that can't be resolved counts as outside (fail closed).
  local function outside(path)
    if not M.inside(path, root) then return true end
    if ctx.realpath then
      local rp, rr = ctx.realpath(path), ctx.realpath(root)
      if not (rp and rr) or not M.inside(rp, rr) then return true end
    end
    return false
  end
  local file = w.file
  if file == nil then file = M.FILE_DEFAULT[w.flavor] end
  if file ~= nil then
    if type(file) ~= "string" or file == "" then return nil, where .. ": file must be a path; skipped" end
    pane.path = M.join(dir, file)
    if outside(pane.path) then return nil, where .. ": " .. pane.path .. " is outside the repo (" .. root .. "); skipped" end
    if ctx.exists and not ctx.exists(pane.path) then return nil, where .. ": " .. pane.path .. " doesn't exist; skipped" end
  elseif M.FILE_REQUIRED[w.flavor] then
    return nil, where .. ": " .. w.flavor .. " needs a file; skipped"
  end
  local opt = M.FILE_OPTION[w.flavor]
  if opt and pane.path then options[opt] = pane.path end
  local dopt = M.DIR_OPTION[w.flavor]
  if dopt then
    if options[dopt] == nil then
      options[dopt] = dir
    else
      -- A folder the entry sets itself is held to the same rule as `file`
      -- (wtf keeps its cache under `root`, compose logs reads `dir`).
      local v = options[dopt]
      if type(v) ~= "string" or v == "" then return nil, where .. ": options." .. dopt .. " must be a folder; skipped" end
      v = M.join(dir, v)
      if outside(v) then return nil, where .. ": options." .. dopt .. " " .. v .. " is outside the repo (" .. root .. "); skipped" end
      options[dopt] = v
    end
  end
  return pane
end

-- A label for a required widget's own pane: its flavor's last part.
local function short_label(flavor)
  return flavor:match("([^.]+)$") or flavor
end

-- Parse one widgets.json.
--   json_path  its path (files resolve against its folder)
--   text       its contents
--   ctx        { decode = rex.json.decode,
--                flavors = { [flavor] = true } or nil (nil: don't check),
--                versions = { [creator] = "1.0.0" } (from plugins.lua),
--                exists = function(path) -> bool,
--                root = the repo root that files must stay inside (default: the folder),
--                realpath = function(path) -> path or nil (resolves symlinks; optional),
--                origin = function(dir) -> origin URL or nil (for default session names) }
-- Returns {
--   widgets  = { pane },     -- panes to open beside you; required widgets first
--   layouts  = { { session, children = { pane }, source } },
--   problems = { "message" } -- every skipped pane or entry, and why
-- }  where pane = { flavor, label, split, ratio, anchor, options, path?, source, required_by? }
function M.resolve(json_path, text, ctx)
  local res = { widgets = {}, layouts = {}, problems = {} }
  local function problem(msg) res.problems[#res.problems + 1] = json_path .. ": " .. msg end
  local ok, cfg = pcall(ctx.decode, text or "")
  if not ok or type(cfg) ~= "table" then
    problem("isn't valid JSON" .. (ok and "" or " (" .. tostring(cfg):gsub("\n.*", "") .. ")"))
    return res
  end
  if cfg.version ~= nil and cfg.version ~= M.VERSION then
    problem("version " .. tostring(cfg.version) .. " isn't supported (this opener reads version " .. M.VERSION .. ")")
    return res
  end
  if type(cfg.widgets) ~= "table" then
    problem("has no \"widgets\" list")
    return res
  end
  local dir = M.dirname(json_path)
  local required_opened = {}

  -- An entry's requires: the met flavors in a stable order, and a set of the
  -- unmet ones. Each unmet one is reported here.
  local function requirements(w, where)
    local order, unmet = {}, {}
    if w.requires == nil then return order, unmet end
    if type(w.requires) ~= "table" then
      problem(where .. ": requires must be an object of flavor: version range; ignored")
      return order, unmet
    end
    local names = {}
    for f in pairs(w.requires) do names[#names + 1] = f end
    table.sort(names, function(a, b) return tostring(a) < tostring(b) end)
    for _, f in ipairs(names) do
      local good, msg = M.check_requirement(f, w.requires[f], ctx)
      if good then
        order[#order + 1] = f
      else
        unmet[f] = true
        problem(where .. ": requires " .. msg .. "; its pane is skipped")
      end
    end
    return order, unmet
  end

  for i, w in ipairs(cfg.widgets) do
    local where = "widget " .. i
    if type(w) == "table" and w.children ~= nil then
      -- A layout entry: a container of panes in a session, found by label.
      if w.flavor ~= nil then
        problem(where .. ": an entry can't have both flavor and children (a layout entry is only a container); skipped")
      elseif type(w.children) ~= "table" or #w.children == 0 then
        problem(where .. ": children must be a non-empty list; skipped")
      elseif w.session ~= nil and not M.safe_session_name(w.session) then
        problem(where .. ": session must be a plain name (letters, digits, . _ -, not starting with -); skipped")
      else
        local order, unmet = requirements(w, where)
        local layout = {
          source = json_path, children = {},
          session = M.session_name(w.session, dir, ctx.origin and ctx.origin(dir) or nil),
        }
        local labels, shown = {}, {}
        for k, c in ipairs(w.children) do
          local name = type(c) == "table" and type(c.label) == "string" and c.label or tostring(k)
          local cwhere = where .. ", child " .. name
          if type(c) == "table" and type(c.flavor) == "string" and unmet[c.flavor] then
            problem(cwhere .. ": skipped, since its widget isn't available (see requires above)")
          elseif type(c) ~= "table" or type(c.label) ~= "string" or c.label == "" then
            problem(cwhere .. ": a child needs a label (panes are found by label); skipped")
          elseif c.children ~= nil then
            problem(cwhere .. ": children can't nest; skipped")
          elseif labels[c.label] then
            problem(cwhere .. ": label " .. c.label .. " is used twice; skipped")
          else
            local pane, err = make_pane(c, dir, ctx, cwhere)
            if pane then
              pane.source = json_path
              labels[c.label] = true
              shown[c.flavor] = true
              layout.children[#layout.children + 1] = pane
            else
              problem(err)
            end
          end
        end
        -- A required widget that no child shows gets its own pane below the first child.
        local first = layout.children[1]
        for _, f in ipairs(order) do
          if not shown[f] and first then
            local pane, err = make_pane({ flavor = f, label = short_label(f), split = "below", ratio = 30, anchor = first.label },
              dir, ctx, where .. ", required " .. f)
            if pane and not labels[pane.label] then
              pane.source, pane.required_by = json_path, "layout " .. layout.session
              labels[pane.label] = true
              layout.children[#layout.children + 1] = pane
            elseif pane then
              -- Never drop a required pane silently.
              problem(where .. ": required " .. f .. " would open as \"" .. pane.label
                .. "\", but a child already has that label; skipped (rename the child, or add " .. f .. " as a child)")
            else
              problem(err)
            end
          end
        end
        if #layout.children > 0 then res.layouts[#res.layouts + 1] = layout end
      end
    else
      local order = {}
      if type(w) == "table" then order = requirements(w, where) end
      -- Required widgets open first, once per widgets.json, as their own panes.
      for _, f in ipairs(order) do
        if not required_opened[f] then
          required_opened[f] = true
          local pane, err = make_pane({ flavor = f, label = short_label(f) }, dir, ctx, where .. ", required " .. f)
          if pane then
            pane.source, pane.required_by = json_path, w.flavor
            res.widgets[#res.widgets + 1] = pane
          else
            problem(err)
          end
        end
      end
      local pane, err = make_pane(w, dir, ctx, where)
      if pane then
        pane.source, pane.anchor = json_path, nil
        res.widgets[#res.widgets + 1] = pane
      else
        problem(err)
      end
    end
  end
  return res
end

-- Split widgets into those to open and those already open.
--   open: blocks in the session, { { block_id, flavor, label, path } }, where
--   path is what the block's `get` method reported (nil if none).
-- A widget with a path matches an open block of its flavor with the same
-- path; one without a path matches by flavor and label. Duplicates within
-- the list (two widgets.json naming one file) are dropped too.
function M.dedupe(widgets, open)
  local to_open, skipped = {}, {}
  local seen = {}
  local function key(flavor, path, label)
    if path then return flavor .. "\0p\0" .. path end
    return flavor .. "\0l\0" .. tostring(label)
  end
  for _, b in ipairs(open or {}) do
    seen[key(b.flavor, b.path, b.label)] = b.block_id or true
  end
  for _, w in ipairs(widgets) do
    local k = key(w.flavor, w.path, w.label)
    if seen[k] then
      skipped[#skipped + 1] = { widget = w, block_id = type(seen[k]) == "string" and seen[k] or nil }
    else
      seen[k] = true
      to_open[#to_open + 1] = w
    end
  end
  return to_open, skipped
end

-- Which children of a layout to create, given the labels already in its
-- session ({ [label] = { block_id, flavor, count } }, or { [label] = block_id }).
-- A pane is the child only if it has the child's flavor too: a label held by
-- another flavor, or by several panes, is reported and that child skipped
-- (never created twice, never matched to the wrong pane). Each child to create gets `anchor_id`
-- (an open block), or `anchor` (a label created earlier in the list), or
-- `first = true` (no anchor: it opens as the session's first window, or a new
-- tab). A child anchored on a label that is neither open nor created earlier
-- is skipped. Returns create, existing ({ { label, block_id } }), problems.
function M.layout_steps(layout, labels)
  local create, existing, problems = {}, {}, {}
  local will = {}
  local function open_pane(label)
    local e = labels[label]
    if e == nil then return nil end
    if type(e) == "string" then return { block_id = e, count = 1 } end
    return e
  end
  for _, c in ipairs(layout.children) do
    local e = open_pane(c.label)
    if e and (e.count or 1) > 1 then
      problems[#problems + 1] = layout.source .. ": child " .. c.label .. ": " .. e.count
        .. " panes in session " .. tostring(layout.session) .. " have that label; skipped (give them different labels)"
    elseif e and e.flavor and e.flavor ~= c.flavor then
      problems[#problems + 1] = layout.source .. ": child " .. c.label .. ": the pane with that label is a "
        .. e.flavor .. ", not a " .. c.flavor .. "; skipped (rename one of them)"
    elseif e then
      existing[#existing + 1] = { label = c.label, block_id = e.block_id }
    else
      local step = {}
      for k, v in pairs(c) do step[k] = v end
      if c.anchor == nil then
        step.first = true
      elseif open_pane(c.anchor) and (open_pane(c.anchor).count or 1) == 1 then
        step.anchor_id = open_pane(c.anchor).block_id
      elseif will[c.anchor] then
        step.anchor = c.anchor
      else
        problems[#problems + 1] = layout.source .. ": child " .. c.label .. " is anchored on " .. c.anchor
          .. ", which isn't open and isn't declared before it; skipped"
        step = nil
      end
      if step then
        will[c.label] = true
        create[#create + 1] = step
      end
    end
  end
  return create, existing, problems
end

-- The plan files (planner panes' paths), from widget entries and layouts.
function M.plan_files(widgets, layouts)
  local out, seen = {}, {}
  local function add(w)
    if w.flavor == M.PLANNER and w.path and not seen[w.path] then
      seen[w.path] = true
      out[#out + 1] = w.path
    end
  end
  for _, w in ipairs(widgets) do add(w) end
  for _, l in ipairs(layouts or {}) do
    for _, c in ipairs(l.children) do add(c) end
  end
  return out
end

-- `find` argv that lists widgets.json files under dir, skipping SKIP_DIRS.
function M.find_argv(dir, name)
  local argv = { "find", dir, "(" }
  for i, d in ipairs(M.SKIP_DIRS) do
    if i > 1 then argv[#argv + 1] = "-o" end
    argv[#argv + 1] = "-name"
    argv[#argv + 1] = d
  end
  for _, v in ipairs({ ")", "-prune", "-o", "-type", "f", "-name", name or "widgets.json", "-print" }) do
    argv[#argv + 1] = v
  end
  return argv
end

return M
