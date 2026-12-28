-- Projects for the orbs' tabs. Loaded by watch.lua (and read by block.lua); no calls to Rex in here, so
-- rex/projects_test.lua can run it with plain luajit.
--
-- The model, in one paragraph. The session "Orbs" is where orbs are created: a new tab becomes an orb
-- there. Each project is a session of its own (its name is the session's label, and so the sidebar's
-- group). An orb belongs to a project only when that was said: by a claim (the picker in the orb, or
-- the block method create/assign with a project), or by dragging its tab. An orb that nobody said
-- anything about, and that was made after this was switched on, goes to the default project after
-- GRACE seconds. Orbs that existed when it was switched on (the baseline) are never put anywhere on
-- a guess: they stay in "Orbs" until someone assigns them.
--
-- The registry (rex-projects.json) is keyed by the orb's ID, as the titles are, so a rename keeps it.
local M = {}

M.DEFAULT = "Default"
M.GRACE = tonumber(os.getenv("ORBS_PROJECTS_GRACE") or "") or 120 -- seconds that a new orb may wait for its project to be chosen (the variable is for tests)
M.MAX_PROJECTS = 50
M.VERSION = 1

-- Names that are sessions of the orbs plugin already (watch.lua), so a project can't be called that.
local reserved = { orbs = true, ["deletes in 30 days"] = true, ["deletes in 7 days"] = true, ["deletes in 1 day"] = true }

-- A project name: what is left after trimming, or nil. Letters and digits first, then those and
-- space . _ - ; at most 32 characters. It becomes a session label and a file-less key, never a path.
function M.valid(name)
  if type(name) ~= "string" then return nil end
  name = name:gsub("^%s+", ""):gsub("%s+$", "")
  if #name < 1 or #name > 32 then return nil end
  if not name:match("^[%w][%w ._-]*$") then return nil end
  if reserved[name:lower()] then return nil end
  return name
end

-- A project by its name without regard to case: "alpha" is "Alpha" if that exists.
function M.find(reg, name)
  local clean = M.valid(name)
  if not clean then return nil end
  for existing in pairs(reg.projects) do
    if existing:lower() == clean:lower() then return existing end
  end
  return nil
end

function M.new(now)
  return {
    version = M.VERSION,
    default = M.DEFAULT,
    activated = now,
    projects = { [M.DEFAULT] = {} },
    orbs = {}, -- orb ID -> { project, source, placed, pending }
    baseline = {}, -- orb ID -> true: existed when this was switched on, never put anywhere on a guess
    seen = {}, -- orb ID -> when it was first seen (not for the baseline)
  }
end

-- Fills in what an older or hand-edited file may lack. Never invents a membership.
function M.normalize(reg, now)
  if type(reg) ~= "table" then return M.new(now) end
  reg.version = M.VERSION
  reg.default = M.find({ projects = reg.projects or {} }, reg.default) or M.DEFAULT
  reg.projects = type(reg.projects) == "table" and reg.projects or {}
  reg.projects[reg.default] = reg.projects[reg.default] or {}
  reg.orbs = type(reg.orbs) == "table" and reg.orbs or {}
  reg.baseline = type(reg.baseline) == "table" and reg.baseline or {}
  reg.seen = type(reg.seen) == "table" and reg.seen or {}
  reg.activated = reg.activated or now
  return reg
end

-- The orbs that exist the first time: they have no project, and keep having none until assigned.
function M.set_baseline(reg, ids)
  for _, id in ipairs(ids) do reg.baseline[id] = true end
end

function M.count(reg)
  local n = 0
  for _ in pairs(reg.projects) do n = n + 1 end
  return n
end

-- Adds a project. Answers its name, or nil and why.
function M.add_project(reg, name)
  local clean = M.valid(name)
  if not clean then return nil, "not a name a project can have" end
  local have = M.find(reg, clean)
  if have then return have end
  if M.count(reg) >= M.MAX_PROJECTS then return nil, "too many projects" end
  reg.projects[clean] = {}
  return clean
end

-- Says that an orb belongs to a project: the tab moves there at the next look. `source` is who said
-- it: claim, api, default or manual.
function M.assign(reg, id, project, source)
  local name = M.find(reg, project)
  if not name then return nil, "no such project" end
  local e = reg.orbs[id] or {}
  e.project, e.source, e.pending = name, source, true
  reg.orbs[id] = e
  return name
end

-- Takes the project away (the tab goes back to "Orbs") and keeps it from being defaulted.
function M.unassign(reg, id)
  local e = reg.orbs[id] or {}
  e.project, e.source, e.pending = nil, "manual", (e.placed ~= nil) or nil
  reg.orbs[id] = e
end

-- What the watcher does about an orb's tab. `loc` is where the tab is: nil in "Orbs", or the name of
-- the project whose session it is in. Changes the registry, and answers nil, or { transfer = PROJECT }.
function M.reconcile(reg, id, loc, now)
  local e = reg.orbs[id]
  if not e then
    if loc then
      -- In a project's session without a record: someone put it there.
      reg.orbs[id] = { project = loc, source = "manual", placed = loc }
      return nil
    end
    if reg.baseline[id] then return nil end
    reg.seen[id] = reg.seen[id] or now
    if now - reg.seen[id] >= M.GRACE then
      reg.orbs[id] = { project = reg.default, source = "default", pending = true }
      return { transfer = reg.default }
    end
    return nil
  end
  if e.pending then
    if e.project == loc then
      e.pending, e.placed = nil, loc
      return nil
    end
    if e.project == nil then
      -- Taken away while it sat in a project: back to "Orbs".
      return { transfer = false }
    end
    return { transfer = e.project }
  end
  if loc ~= e.placed then
    -- The tab was moved by hand, which is a choice.
    e.project, e.placed, e.source = loc, loc, "manual"
  end
  return nil
end

-- Called when the move worked, so a failed one is tried again at the next look.
function M.moved(reg, id, project)
  local e = reg.orbs[id]
  if e then e.pending, e.placed = nil, project or nil end
end

-- A claim is a small file that says which project an orb is in. Its name is the orb's, its text:
-- {"project": NAME, "create": true}. `create` has to be said to make a project that is not there.
-- Answers the orb's name and what to assign, or nil and why. Nothing else in the file is read.
function M.parse_claim(text, decode, file_name)
  local ok, claim = pcall(decode, text)
  if not ok or type(claim) ~= "table" then return nil, "not JSON" end
  local orb = (file_name or ""):match("^(orb%-[%w-]+)%.json$")
  if not orb then return nil, "the file's name is not an orb's" end
  if type(claim.project) ~= "string" then return nil, "no project" end
  return orb, { project = claim.project, create = claim.create == true }
end

-- Applies a claim for an orb that exists (id is nil if not). Answers the project, or nil and why.
function M.claim(reg, id, want, source)
  if not id then return nil, "no such orb" end
  local name = M.find(reg, want.project)
  if not name then
    if not want.create then return nil, "no such project, and the claim does not create one" end
    local err
    name, err = M.add_project(reg, want.project)
    if not name then return nil, err end
  end
  return M.assign(reg, id, name, source or "claim")
end

-- What orbs may read (the picker does): the names of the projects, which is the default, and
-- the project of each assigned orb by the orb's name. Not the IDs, not when, not who said it.
function M.public(reg, name_of)
  local names = {}
  for project in pairs(reg.projects) do names[#names + 1] = project end
  table.sort(names, function(a, b)
    if a == reg.default then return true end
    if b == reg.default then return false end
    return a:lower() < b:lower()
  end)
  local assigned = {}
  for id, e in pairs(reg.orbs) do
    if e.project and name_of[id] then assigned[name_of[id]] = e.project end
  end
  return { default = reg.default, projects = names, assigned = assigned }
end

return M
