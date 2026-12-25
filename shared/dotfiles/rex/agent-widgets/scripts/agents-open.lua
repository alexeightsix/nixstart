-- Start the standing agents that widgets.json files declare, for scripts/agents-open.sh.
--
--   rex do -s SESSION scripts/agents-open.lua root=REPO dir=DIR [dry_run=1]
--   rex do -s SESSION scripts/agents-open.lua root=REPO json=PATH action=status|start|stop|sessions [role=R] [n=N] [fresh=1]
--
-- action=autostart (the default) opens every autostart role instance that
-- isn't running, for each widgets.json under dir. Prints one JSON line.
package.path = rex.args.root .. "/?.lua;" .. package.path
local A = require("scripts.lib.agents")
local RT = require("scripts.lib.agents_rt")

local args = rex.args
-- rex do turns "1" into a number.
local function flag(v) return v == 1 or v == "1" or v == true end
local env = {
  rex = rex, session_id = rex.session_id, home = os.getenv("HOME") or "",
  rex_bin = os.getenv("REX") or "rex",
}
local function arr(t) if #t == 0 then return rex.json.array and rex.json.array() or {} end return t end
local action = args.action or "autostart"
local out

-- An agent's own SessionStart must not start agents. The caller's shell
-- knows ($AGENTWIDGETS_AGENT is set in every agent's tab); this script's
-- environment needn't be the caller's (the plugin's is the Rex server's), so
-- agents-open.sh checks it in shell and also passes
-- it as inside_agent=NAME.
local inside = type(args.inside_agent) == "string" and args.inside_agent ~= "" and args.inside_agent or nil
if action == "autostart" and inside then
  print(rex.json.encode({ opened = arr({}), running = arr({}), problems = arr({}), skipped = "inside agent " .. inside }))
  return nil
end

if action == "autostart" then
  out = { opened = {}, running = {}, problems = {}, projects = {} }
  local configs = args.json and { args.json } or RT.find_configs(env, args.dir or ".")
  for _, jf in ipairs(configs) do
    local p = RT.project(jf, env)
    if #p.decl.agents > 0 or #p.problems > 0 then
      out.projects[#out.projects + 1] = jf
      local r = RT.autostart(p, env, { dry_run = flag(args.dry_run) })
      for _, x in ipairs(r.opened) do out.opened[#out.opened + 1] = x end
      for _, x in ipairs(r.running) do out.running[#out.running + 1] = x end
      for _, x in ipairs(r.problems) do out.problems[#out.problems + 1] = x end
    end
  end
  out = { opened = arr(out.opened), running = arr(out.running), problems = arr(out.problems), projects = arr(out.projects) }
else
  local p = RT.project(tostring(args.json), env)
  local res, err
  local n = tonumber(args.n)
  if action == "start" then
    res, err = RT.open(p, env, { role = args.role, n = n, fresh = flag(args.fresh), dry_run = flag(args.dry_run) })
  elseif action == "stop" then
    res, err = RT.stop(p, env, args.role, n)
  elseif action == "status" then
    local rows = {}
    for _, row in ipairs(RT.status(p, env)) do
      local inst = {}
      for _, i in ipairs(row.instances) do
        inst[#inst + 1] = { n = i.n, name = i.name, state = i.state, running = i.running,
          session_id = i.record and i.record.sessionId or nil, cwd = i.record and i.record.cwd or nil }
      end
      rows[#rows + 1] = { role = row.agent.role, title = row.agent.title, max = row.agent.max,
        running = row.running, autostart = row.agent.autostart, instances = inst }
    end
    res = { repo_id = p.repo_id, roles = arr(rows), problems = arr(p.problems) }
  elseif action == "sessions" then
    res = { repo_id = p.repo_id, sessions = arr(p.records) }
  else
    err = "unknown action " .. action
  end
  out = res and { ok = true, result = res } or { ok = false, error = err }
end
print(rex.json.encode(out))
return nil
