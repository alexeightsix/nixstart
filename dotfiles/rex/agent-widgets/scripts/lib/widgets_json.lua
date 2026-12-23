-- widgets.json: which Rex widgets should open for a directory.
--
-- Pure functions (no Rex calls), so tests/widgets_json_test.lua can check them.
-- scripts/widgets-plan.lua uses them to decide what scripts/widgets-open.sh
-- opens. The format:
--
--   { "version": 1,
--     "widgets": [
--       { "flavor": "com.agentwidgets.planner.planner",   required
--         "file": "PROJECT.md",                           relative to widgets.json (planner: required)
--         "label": "plan",                                optional pane label
--         "split": "right", "ratio": 35,                  optional placement
--         "options": { } }                                optional extra block options
--     ] }
--
-- For the planner, `file` becomes the block's `path` option. Entries whose
-- flavor the server doesn't offer, or whose file is missing, are skipped with
-- a message; one bad entry never stops the others.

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
--                unless the entry's options already set it.
M.FILE_OPTION = { [M.PLANNER] = "path", [M.ORCHESTRATOR] = "path" }
M.FILE_REQUIRED = { [M.PLANNER] = true }
-- The orchestrator shows the agents of the widgets.json that declares it.
M.FILE_DEFAULT = { [M.ORCHESTRATOR] = "widgets.json" }
M.DIR_OPTION = {}
-- Compose logs: an optional compose file, and the folder to find one in.
M.FILE_OPTION["com.agentwidgets.composelogs.composelogs"] = "compose"
M.DIR_OPTION["com.agentwidgets.composelogs.composelogs"] = "dir"
-- Directories never searched for widgets.json.
M.SKIP_DIRS = { ".git", "node_modules", ".direnv", ".venv", "venv", "target", "dist", "build", "result", ".cache", "vendor", "__pycache__" }

function M.dirname(path)
  return path:match("^(.*)/[^/]*$") or "."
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

-- Parse one widgets.json.
--   json_path  its path (files resolve against its folder)
--   text       its contents
--   ctx        { decode = rex.json.decode,
--                flavors = { [flavor] = true } or nil (nil: don't check),
--                exists = function(path) -> bool }
-- Returns { widgets = { { flavor, label, split, ratio, options, path?, source } },
--           problems = { "message", ... } }
function M.resolve(json_path, text, ctx)
  local res = { widgets = {}, problems = {} }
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
  for i, w in ipairs(cfg.widgets) do
    local where = "widget " .. i
    if type(w) ~= "table" or type(w.flavor) ~= "string" or w.flavor == "" then
      problem(where .. " has no flavor; skipped")
    elseif ctx.flavors and not ctx.flavors[w.flavor] then
      problem(where .. ": flavor " .. w.flavor .. " isn't offered by this Rex server (see rex block types); skipped")
    elseif w.split ~= nil and not M.SPLITS[w.split] then
      problem(where .. ": split must be right, left, above or below, not " .. tostring(w.split) .. "; skipped")
    elseif w.options ~= nil and type(w.options) ~= "table" then
      problem(where .. ": options must be an object; skipped")
    else
      local options = {}
      for k, v in pairs(w.options or {}) do options[k] = v end
      local entry = {
        flavor = w.flavor, label = type(w.label) == "string" and w.label or nil,
        split = w.split, ratio = tonumber(w.ratio), options = options, source = json_path,
      }
      local opt = M.FILE_OPTION[w.flavor]
      local skip = false
      local file = w.file
      if file == nil then file = M.FILE_DEFAULT[w.flavor] end
      if file ~= nil then
        if type(file) ~= "string" or file == "" then
          problem(where .. ": file must be a path; skipped")
          skip = true
        else
          entry.path = M.join(dir, file)
          if ctx.exists and not ctx.exists(entry.path) then
            problem(where .. ": " .. entry.path .. " doesn't exist; skipped")
            skip = true
          end
        end
      elseif M.FILE_REQUIRED[w.flavor] then
        problem(where .. ": " .. w.flavor .. " needs a file; skipped")
        skip = true
      end
      if not skip then
        if opt and entry.path then options[opt] = entry.path end
        local dopt = M.DIR_OPTION[w.flavor]
        if dopt and options[dopt] == nil then options[dopt] = dir end
        res.widgets[#res.widgets + 1] = entry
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

-- The plan files (planner widgets' paths) among resolved widgets.
function M.plan_files(widgets)
  local out = {}
  for _, w in ipairs(widgets) do
    if w.flavor == M.PLANNER and w.path then out[#out + 1] = w.path end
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
