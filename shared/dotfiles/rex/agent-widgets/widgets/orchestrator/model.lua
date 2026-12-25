-- Project orchestrator: pure view state, with no Rex calls.
--
-- The widget keeps a snapshot of the project in its state (refreshed every
-- two seconds by orchestrator.lua from scripts/lib/agents_rt.lua):
--
--   state.snap = {
--     repo, repo_id, prefix, approved, approval_changed, problems = { msg },
--     roles = { { role, title, max, running, autostart, cli, prompt, prompt_rel, reportsTo,
--                 instances = { { n, name, state, running, session_id, cwd } } } },
--     sessions = { record... },                       incl. archived
--     reports = { { time, role, session, kind, text, refs } },   newest last, capped
--   }
--
-- and the view: cursor, filter, view ("roles" | "prompts" | "sessions" | "reports"),
-- message, and confirm (a pending stop).

local M = {}

M.VIEWS = { "roles", "reports", "sessions", "prompts" }
M.REPORTS_KEPT = 200

function M.init(state)
  state.snap = state.snap or { roles = {}, sessions = {}, reports = {}, problems = {} }
  state.cursor = state.cursor or 1
  state.view = state.view or "roles"
  state.scroll = state.scroll or 0
  return state
end

-- Roles that match the filter (case-insensitive substring of role, title or
-- any instance name). Returns a list of indexes into snap.roles.
function M.visible(state)
  local out = {}
  local f = state.filter and state.filter:lower() or nil
  for i, r in ipairs(state.snap.roles or {}) do
    local hit = not f or f == ""
    if not hit then
      local hay = (r.role .. " " .. (r.title or "")):lower()
      for _, inst in ipairs(r.instances or {}) do hay = hay .. " " .. inst.name:lower() end
      hit = hay:find(f, 1, true) ~= nil
    end
    if hit then out[#out + 1] = i end
  end
  return out
end

function M.clamp(state)
  local n = #M.visible(state)
  if n == 0 then state.cursor = 1 return end
  if state.cursor < 1 then state.cursor = 1 end
  if state.cursor > n then state.cursor = n end
end

function M.move(state, d)
  state.cursor = (state.cursor or 1) + d
  M.clamp(state)
end

-- The selected role row, or nil.
function M.selected(state)
  M.clamp(state)
  local vis = M.visible(state)
  local i = vis[state.cursor]
  return i and state.snap.roles[i] or nil
end

-- The instance a key acts on: the first running one (for stop, focus,
-- restart) or the first not running (for start).
function M.target(row, want_running)
  if not row then return nil end
  for _, inst in ipairs(row.instances or {}) do
    if inst.running == want_running then return inst end
  end
  return nil
end

function M.cycle_view(state)
  for i, v in ipairs(M.VIEWS) do
    if v == state.view then
      state.view = M.VIEWS[i % #M.VIEWS + 1]
      state.scroll = 0
      return state.view
    end
  end
  state.view = "roles"
  return state.view
end

-- One summary state for a role: the busiest of its instances.
local RANK = { busy = 6, starting = 5, waiting = 4, idle = 3, running = 3, open = 3, exited = 2, stopped = 1, none = 0 }

function M.role_state(row)
  local best, rank = "none", -1
  for _, inst in ipairs(row.instances or {}) do
    local r = RANK[inst.state] or 3
    if r > rank then best, rank = inst.state, r end
  end
  return best
end

function M.counts(state)
  local running, roles = 0, 0
  for _, r in ipairs(state.snap.roles or {}) do
    roles = roles + 1
    running = running + (r.running or 0)
  end
  return running, roles
end

function M.last_reports(state)
  local last = {}
  for _, r in ipairs(state.snap.reports or {}) do last[r.role] = r end
  return last
end

-- "2026-12-23T14:05:09Z" -> "14:05" today, "12-22 14:05" another day.
function M.short_time(iso, today)
  if type(iso) ~= "string" then return "" end
  local d, hm = iso:match("^(%d%d%d%d%-%d%d%-%d%d)T(%d%d:%d%d)")
  if not d then return iso:sub(1, 16) end
  if today and d == today then return hm end
  return d:sub(6) .. " " .. hm
end

-- Keep only the newest reports.
function M.cap_reports(list)
  if #list <= M.REPORTS_KEPT then return list end
  local out = {}
  for i = #list - M.REPORTS_KEPT + 1, #list do out[#out + 1] = list[i] end
  return out
end

-- Reports that arrived since the last snapshot (by count; the file only grows).
function M.new_reports(old_total, list, total)
  if not old_total or total <= old_total then return {} end
  local n = math.min(total - old_total, #list)
  local out = {}
  for i = #list - n + 1, #list do out[#out + 1] = list[i] end
  return out
end

return M
