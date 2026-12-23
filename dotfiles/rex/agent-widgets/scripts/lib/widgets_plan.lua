-- Plan which widgets to open, against a live Rex server. Used by
-- scripts/widgets-plan.lua (for scripts/widgets-open.sh) and by
-- tests/widgets_json_test.lua. Needs rex (a `rex do` script).
local W = require("scripts.lib.widgets_json")

local P = {}

local function read(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

local function exists(path)
  local f = io.open(path, "r")
  if f then f:close() return true end
  return false
end

-- First line of a command's stdout, or nil.
local function run(argv)
  local r = rex.exec(argv)
  if not r or r.code ~= 0 then return nil end
  local line = (r.stdout or ""):match("^([^\n]*)")
  if line == nil or line == "" then return nil end
  return line
end

-- The flavors this server offers, as a set.
function P.flavors(session_id)
  local set = {}
  local creators = rex.call("block_creator.list", { session_id = session_id }) or {}
  for _, c in ipairs(creators.creators or {}) do
    for _, f in ipairs(c.flavors or {}) do set[f.flavor or f.name or ""] = true end
  end
  return set
end

-- Widget versions, { [creator] = "1.0.0" }, from the widgets table in
-- plugins.lua (the same repo the server loads). Rex exposes no plugin version.
function P.versions(root)
  local out = {}
  local chunk = loadfile(root .. "/plugins.lua")
  if not chunk then return out end
  -- No `rex` in its environment, so plugins.lua only returns its table.
  setfenv(chunk, {})
  local ok, list = pcall(chunk, "plugins")
  if ok and type(list) == "table" then
    for _, w in ipairs(list) do
      if type(w) == "table" and type(w.name) == "string" and type(w.version) == "string" then out[w.name] = w.version end
    end
  end
  return out
end

-- Blocks open in the session, with the path planner blocks report.
function P.open_blocks(session_id)
  local open = {}
  local listed = rex.call("session.list_blocks", { session_id = session_id }) or {}
  for _, b in ipairs(listed.blocks or {}) do
    local entry = { block_id = b.block_id, flavor = b.flavor, label = b.label }
    if W.FILE_OPTION[b.flavor] then
      local blk = rex.block(b.block_id)
      local got = blk and blk:call("get", {})
      entry.path = type(got) == "table" and got.path or nil
    end
    open[#open + 1] = entry
  end
  return open
end

-- The session with this label, or nil.
function P.find_session(name)
  local listed = rex.call("session.list", {}) or {}
  for _, s in ipairs(listed.sessions or {}) do
    if s.label == name then return s.session_id end
  end
end

-- Labels of the blocks in a session, { [label] = block_id }, keeping the
-- first block with each label. A `rex do` script can't list another
-- session's blocks (session.list_blocks returns nothing; Rex 1.1.0-preview.2),
-- so with rex_bin (the rex CLI, as widgets-open.sh runs it) it asks the CLI.
--
-- Returns { [label] = { block_id, flavor, count } } (count: how many blocks
-- share the label), or nil and an error when the panes can't be listed. A
-- failed listing must never look like "no panes", or every child would be
-- created again.
function P.labels(session_id, rex_bin)
  local out = {}
  local listed
  if rex_bin and rex_bin ~= "" then
    local r = rex.exec{ rex_bin, "block", "ls", "-s", session_id, "--json" }
    if not r or r.code ~= 0 then
      return nil, "couldn't list the panes of session " .. session_id .. ": "
        .. ((r and (r.stderr ~= "" and r.stderr or r.stdout)) or "rex failed"):gsub("%s+$", "")
    end
    local ok, decoded = pcall(rex.json.decode, r.stdout)
    if not ok or type(decoded) ~= "table" then
      return nil, "couldn't read the panes of session " .. session_id .. " (rex block ls printed no JSON)"
    end
    listed = decoded
  else
    listed = rex.call("session.list_blocks", { session_id = session_id })
    if type(listed) ~= "table" then return nil, "couldn't list the panes of session " .. session_id end
  end
  if listed.blocks ~= nil and type(listed.blocks) ~= "table" then
    return nil, "couldn't read the panes of session " .. session_id
  end
  for _, b in ipairs(listed.blocks or {}) do
    if type(b) == "table" and b.label and b.label ~= "" then
      local e = out[b.label]
      if e then e.count = e.count + 1
      else out[b.label] = { block_id = b.block_id, flavor = b.flavor, count = 1 } end
    end
  end
  return out
end

-- args: { dir = DIR } or { file = PLAN.md }; root = this repo (for plugins.lua);
-- rex = the rex CLI (for layouts in other sessions); session_id defaults to
-- rex.session_id.
-- Returns { open, skipped, layouts, problems, plan_files }, where each layout is
-- { session, session_id (nil: create it), create = { step }, existing = { { label, block_id } } }.
function P.plan(args)
  local sid = args.session_id or rex.session_id
  local flavors = P.flavors(sid)
  local widgets, layouts, problems = {}, {}, {}
  if args.file and args.file ~= "" then
    local path = W.normalize(tostring(args.file))
    if not exists(path) then
      problems[#problems + 1] = path .. " doesn't exist"
    elseif not flavors[W.PLANNER] then
      problems[#problems + 1] = W.PLANNER .. " isn't offered by this Rex server (see rex block types)"
    else
      widgets[1] = { flavor = W.PLANNER, label = "plan", options = { path = path }, path = path, source = "file=" }
    end
  else
    local dir = tostring(args.dir)
    local r = rex.exec(W.find_argv(dir))
    local files = {}
    for line in ((r and r.stdout) or ""):gmatch("[^\n]+") do files[#files + 1] = line end
    -- Shallowest first, so the root plan opens first (beside you), then nested ones.
    local function depth(p) return select(2, p:gsub("/", "")) end
    table.sort(files, function(a, b)
      if depth(a) ~= depth(b) then return depth(a) < depth(b) end
      return a < b
    end)
    local versions = P.versions(args.root or ".")
    for _, jf in ipairs(files) do
      local jdir = W.dirname(jf)
      -- Files must stay inside the widgets.json's repo (or the folder searched).
      local root = run{ "git", "-C", jdir, "rev-parse", "--show-toplevel" } or dir
      local res = W.resolve(jf, read(jf) or "", {
        decode = rex.json.decode, flavors = flavors, versions = versions, exists = exists, root = root,
        -- GNU realpath -m resolves paths that don't exist yet; BSD realpath
        -- (macOS) has no -m, so fall back to plain realpath. Nil = outside.
        realpath = function(p) return run{ "realpath", "-m", "--", p } or run{ "realpath", "--", p } end,
        origin = function(d) return run{ "git", "-C", d, "remote", "get-url", "origin" } end,
      })
      for _, w in ipairs(res.widgets) do widgets[#widgets + 1] = w end
      for _, l in ipairs(res.layouts) do layouts[#layouts + 1] = l end
      for _, p in ipairs(res.problems) do problems[#problems + 1] = p end
    end
  end

  local to_open, skipped = W.dedupe(widgets, P.open_blocks(sid))
  local skipped_out = {}
  for i, s in ipairs(skipped) do
    skipped_out[i] = { path = s.widget.path, flavor = s.widget.flavor, label = s.widget.label, block_id = s.block_id }
  end

  -- Layouts: the panes each session is missing, by label.
  local layouts_out = {}
  for _, l in ipairs(layouts) do
    local lsid = P.find_session(l.session)
    local labels, lerr = {}, nil
    if lsid then labels, lerr = P.labels(lsid, args.rex) end
    if not labels then
      problems[#problems + 1] = l.source .. ": layout " .. l.session .. " skipped: " .. tostring(lerr)
    else
      local create, existing, lprob = W.layout_steps(l, labels)
      for _, p in ipairs(lprob) do problems[#problems + 1] = p end
      layouts_out[#layouts_out + 1] = { session = l.session, session_id = lsid, create = create, existing = existing, source = l.source }
    end
  end

  return {
    open = to_open, skipped = skipped_out, layouts = layouts_out, problems = problems,
    plan_files = W.plan_files(widgets, layouts),
  }
end

return P
