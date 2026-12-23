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

-- The flavors this server offers, as a set.
function P.flavors(session_id)
  local set = {}
  local creators = rex.call("block_creator.list", { session_id = session_id }) or {}
  for _, c in ipairs(creators.creators or {}) do
    for _, f in ipairs(c.flavors or {}) do set[f.flavor or f.name or ""] = true end
  end
  return set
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

-- args: { dir = DIR } or { file = PLAN.md }; session_id defaults to rex.session_id.
-- Returns { open, skipped, problems, plan_files }.
function P.plan(args)
  local sid = args.session_id or rex.session_id
  local flavors = P.flavors(sid)
  local widgets, problems = {}, {}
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
    local r = rex.exec(W.find_argv(tostring(args.dir)))
    local files = {}
    for line in ((r and r.stdout) or ""):gmatch("[^\n]+") do files[#files + 1] = line end
    -- Shallowest first, so the root plan opens first (beside you), then nested ones.
    local function depth(p) return select(2, p:gsub("/", "")) end
    table.sort(files, function(a, b)
      if depth(a) ~= depth(b) then return depth(a) < depth(b) end
      return a < b
    end)
    for _, jf in ipairs(files) do
      local res = W.resolve(jf, read(jf) or "", { decode = rex.json.decode, flavors = flavors, exists = exists })
      for _, w in ipairs(res.widgets) do widgets[#widgets + 1] = w end
      for _, p in ipairs(res.problems) do problems[#problems + 1] = p end
    end
  end
  local to_open, skipped = W.dedupe(widgets, P.open_blocks(sid))
  local skipped_out = {}
  for i, s in ipairs(skipped) do
    skipped_out[i] = { path = s.widget.path, flavor = s.widget.flavor, label = s.widget.label, block_id = s.block_id }
  end
  return { open = to_open, skipped = skipped_out, problems = problems, plan_files = W.plan_files(widgets) }
end

return P
