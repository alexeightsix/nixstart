-- The orbs as a Rex block, which orbs.lua declares. People see what each orb uses. Agents
-- call its methods, which are the orbs API one to one:
--
--   b=$(rex block new dev.orbs.orbs -b "$REX_BLOCK" --focus=false)
--   rex block inspect "$b" --json
--   rex block call -b "$b" create '{"name":"xyz"}'
local orbs = "@orbs@"

local function exec(argv, timeout)
  local r, err = rex.exec(argv, { timeout = timeout })
  if not r then error(err, 0) end
  return r
end

-- What the API answers, or its error. Empty lists have to be marked, or they turn into {}.
local function api(method, path, body)
  -- env gives the API log a name for this plugin, in place of "orbs api".
  local r = exec({ "env", "ORBS_CLIENT=rex-orbs", orbs, "api", method, "/v1/" .. path, body and rex.json.encode(body) }, 60)
  if r.timed_out then error("No answer within 60 seconds. It may still be going on.", 0) end
  if not r.ok then error((r.stderr:gsub("^orbs: ", ""):gsub("%s+$", "")), 0) end
  return rex.json.decode(r.stdout)
end

local function escape(text)
  return (text:gsub("[^%w-]", function(c) return ("%%%02X"):format(c:byte()) end))
end

local function orb(name, rest) return "orbs/" .. escape(name) .. (rest or "") end

local function setting(s)
  if s.type == "list" then s.value, s.default = rex.json.array(s.value or {}), rex.json.array(s.default or {}) end
  return s
end

local methods = {}
local function method(name, args, description, run)
  methods[name] = { description = description, args = args, run = function(_, a) return run(a) end }
end

method("list", {}, "All orbs. An orb has id, name, state (running, stopped, creating, updating, login, failed, stopping, restarting or destroying), url (to open when the state is login), error, priority (low, normal or high) and gc_left (seconds until it is destroyed, 0 if it isn't marked).",
  function() return rex.json.array(api("GET", "orbs")) end)
method("get", { name = "string", log = "integer?" }, "One orb, with the progress log of what is being done to it now, from line `log`.",
  function(a)
    local o = api("GET", orb(a.name, "?log=" .. (a.log or 0)))
    o.log = rex.json.array(o.log or {})
    return o
  end)
-- ---- Projects (projects.lua). The orbs API has no project; this plugin keeps them. A project is said
-- by writing a claim file; the watcher is the only one that changes the registry (rex-projects.json).
local here = debug.getinfo(1, "S").source:match("^@?(.-)[^/]*$")
local has_projects, P = pcall(require, "projects")
if not has_projects then has_projects, P = pcall(dofile, here .. "projects.lua") end
if not has_projects then P = nil end
local state_dir = (os.getenv("HOME") or "") .. "/.local/state/orbs"
local registry_path = state_dir .. "/rex-projects.json"
local claims_dir = state_dir .. "/rex-project-claims"

local function read_registry()
  local f = io.open(registry_path)
  if not f then return nil end
  local ok, data = pcall(rex.json.decode, f:read("*a"))
  f:close()
  return ok and P.normalize(data, os.time()) or nil
end

-- The project's name as the registry has it, or an error: before anything is made. Without a registry
-- yet (the watcher has not run with projects) only the default exists.
local function check_project(name, create)
  if not P then error("projects.lua is missing: no projects", 0) end
  local clean = P.valid(name)
  if not clean then error("not a name that a project can have: " .. tostring(name), 0) end
  local reg = read_registry() or P.new(os.time())
  local have = P.find(reg, clean)
  if not have and not create then error("no project " .. clean .. ": pass create_project=true to make it", 0) end
  return have or clean
end

local function write_claim(orb_name, project, create)
  exec{ "mkdir", "-p", claims_dir }
  local file = claims_dir .. "/" .. orb_name .. ".json"
  local out = io.open(file .. ".tmp", "w")
  if not out then error("can't write the claim for " .. orb_name, 0) end
  out:write(rex.json.encode({ project = project, create = create == true }))
  out:close()
  os.rename(file .. ".tmp", file)
end

method("create", { name = "string?", pattern = "string?", priority = "string?", ["for"] = "string?", agent = "string?", prompt = "string?", project = "string?", create_project = "boolean?" },
  "Make an orb, a disposable NixOS machine. xyz makes orb-xyz. Without a name it gets one, from pattern if there is one, such as bug-{noun}: use the name in the answer. priority is low, normal or high, and for is how long that lasts, such as 30m. agent (claude or codex) starts in the new orb with prompt as its first task. project is the project whose tab group the orb is in (create_project makes it if it is not there); without it the orb goes to the default project a little after it exists. The name is checked before the orb is made. Answers at once with the state creating: call get until it is running.",
  function(a)
    local project = a.project and check_project(a.project, a.create_project)
    local made = api("POST", "orbs", { name = a.name, pattern = a.pattern, priority = a.priority, ["for"] = a["for"], agent = a.agent, prompt = a.prompt })
    if project and type(made) == "table" and made.name then
      write_claim(made.name, project, a.create_project)
      made.project = project
    end
    return made
  end)
method("assign", { name = "string", project = "string", create_project = "boolean?" },
  "Put an orb in a project: its tab moves there at the next look (the watcher moves it, and nothing else about it changes). create_project makes the project if it is not there. To take an orb out of its project, drag its tab back to the session Orbs.",
  function(a)
    local project = check_project(a.project, a.create_project)
    api("GET", orb(a.name)) -- an error if there is no such orb
    write_claim(a.name, project, a.create_project)
    return { name = a.name, project = project }
  end)
method("projects", {}, "The projects and which orb is in which, as the watcher has them: default, projects (the names), assigned (orb name to project). Without the watcher's registry: only the default, and active=false.",
  function()
    if not P then return { default = "Default", projects = rex.json.array({ "Default" }), assigned = {}, active = false } end
    local reg = read_registry()
    if not reg then return { default = P.DEFAULT, projects = rex.json.array({ P.DEFAULT }), assigned = {}, active = false } end
    local name_of = {}
    for _, o in ipairs(api("GET", "orbs")) do name_of[o.id] = o.name end
    local pub = P.public(reg, name_of)
    pub.projects, pub.active = rex.json.array(pub.projects), true
    return pub
  end)

-- ---- Loops (orb-loops): a fresh orb on a schedule, ended and cleaned up by rules. The loops are files
-- that orb-loops keeps; these methods only call it. It never removes an orb: it marks it for GC.
local loops_bin = os.getenv("ORB_LOOPS_BIN") or "orb-loops"
local function loops_call(argv, timeout)
  local full = { loops_bin }
  for _, a in ipairs(argv) do full[#full + 1] = a end
  local r = exec(full, timeout or 20)
  if not r.ok then error((r.stderr:gsub("^orb%-loops: ", ""):gsub("%s+$", "")), 0) end
  return (r.stdout:gsub("%s+$", ""))
end
local function loop_list()
  local ok, out = pcall(loops_call, { "ls", "--json" })
  local list = ok and rex.json.decode(out) or nil
  return type(list) == "table" and list or {}
end
local LOOP_OPTS = { name = "string", agent = "string?", prompt = "string", schedule = "string", lifetime = "string?", fail_lifetime = "string?",
  stop_on = "string?", max_runs = "integer?", ["until"] = "string?", max_failures = "integer?", timeout = "string?", overlap = "string?",
  retry_backoff = "boolean?", notify = "boolean?", priority = "string?" }
method("loops", {}, "The loops: id, name, agent, prompt, schedule, state (active, paused or ended), next (epoch), runs, failures, last_exit, last_orb, running (null or {pid, since, orb}), end_reason.",
  function() return rex.json.array(loop_list()) end)
method("loop_add", LOOP_OPTS, "Make a loop: a fresh orb on a schedule (every 6h, daily 03:00, weekly mon,thu 03:00, once DATE, after 10m), running the agent with the prompt. lifetime and fail_lifetime say when each orb is marked for GC (or keep); stop_on is never, success, failure or code:N; max_runs, until and max_failures end the loop. Answers the loop's id.",
  function(a)
    local argv = { "add" }
    for k, v in pairs(a) do
      local flag = "--" .. k:gsub("_", "-")
      if v == true then argv[#argv + 1] = flag elseif v ~= false then argv[#argv + 1] = flag; argv[#argv + 1] = tostring(v) end
    end
    return { id = loops_call(argv) }
  end)
method("loop_pause", { id = "string" }, "Pause a loop: it starts no run until it is resumed.", function(a) return { result = loops_call({ "pause", a.id }) } end)
method("loop_resume", { id = "string" }, "Resume a paused or ended loop: its next run is the next time of its schedule.", function(a) return { result = loops_call({ "resume", a.id }) } end)
method("loop_run", { id = "string" }, "Start a run of a loop now, besides its schedule.", function(a) return { result = loops_call({ "run", a.id }) } end)
method("loop_rm", { id = "string" }, "Delete a loop (not while a run is going). The orbs that it made keep their own GC mark.", function(a) return { result = loops_call({ "rm", a.id }) } end)
method("loop_runs", { id = "string", n = "integer?" }, "The last runs of a loop: run, start, end, exit, orb.",
  function(a)
    local out, runs = loops_call({ "runs", a.id, tostring(a.n or 10) }), {}
    for line in out:gmatch("[^\n]+") do runs[#runs + 1] = rex.json.decode(line) end
    return rex.json.array(runs)
  end)
-- What create takes, and clone and move too: one list, so that a new option is added once.
local new_orb = { name = "string?", pattern = "string?", priority = "string?", ["for"] = "string?" }
local session = { from = "string?", session = "string?", folder = "string?", agent = "string?", to = "string?", into = "string?" }

local function arguments(extra)
  local args = {}
  for _, list in ipairs{ new_orb, session, extra or {} } do
    for name, kind in pairs(list) do args[name] = kind end
  end
  return args
end

-- The body of clone and move: what the method got, without what the API doesn't know.
local function session_body(a)
  local body = {}
  for name in pairs(arguments{ count = true }) do body[name] = a[name] end
  return body
end

method("sessions", { name = "string?", folder = "string?", agent = "string?" },
  "The coding sessions (Claude Code, Codex) that move and clone can take, newest first for each agent: agent, id, folder. Of the orb `name`, or of the host computer without one.",
  function(a)
    local query = {}
    for _, k in ipairs{ "folder", "agent" } do
      if a[k] then query[#query + 1] = k .. "=" .. escape(a[k]) end
    end
    if a.name then query[#query + 1] = "orb=" .. escape(a.name) end
    return rex.json.array(api("GET", "sessions" .. (#query > 0 and "?" .. table.concat(query, "&") or "")))
  end)
method("clone", arguments{ count = "integer?" },
  "Make new orbs in which a coding session goes on, from the same point: its conversation, and its project folder with git history, branch and changes that are not committed (not what git ignores). The original keeps working. `from` is the orb to take it from, without one the host computer. Takes what create takes. `into` is an orb that exists, here or on `to`, in place of a new one: it is started, nothing in it is overwritten, and the call answers when the session goes on there. Answers a list of orbs at once with the state creating: call get for each until it is running.",
  function(a) return rex.json.array(api("POST", "sessions/clone", session_body(a))) end)
method("move", arguments(),
  "Like clone, but one orb, and the agent where it was ends and its orb stops (it is not deleted), after everything has arrived. If something fails, the original goes on as before.",
  function(a) return rex.json.array(api("POST", "sessions/move", session_body(a))) end)
method("name", { pattern = "string?" }, "A free name, as an orb made without one gets. It isn't kept for you.",
  function(a) return api("GET", "name" .. (a.pattern and "?pattern=" .. escape(a.pattern) or "")) end)
method("start", { name = "string" }, "Start a stopped orb.", function(a) return api("POST", orb(a.name, "/start")) end)
method("stop", { name = "string" }, "Stop an orb. Its files stay.", function(a) return api("POST", orb(a.name, "/stop")) end)
method("rename", { name = "string", new = "string" }, "Rename an orb.",
  function(a) return api("PATCH", orb(a.name), { name = a.new }) end)
-- Titles live in a file that watch.lua reads: it puts them on the tabs.
local titles_path = os.getenv("HOME") .. "/.local/state/orbs/rex-titles.json"
method("set_title", { name = "string", title = "string", details = "string?" },
  "Name the tab of an orb for what its agent is doing now: a few words (at most 40 characters), such as `fix login redirect`. Call it when the work starts, and again whenever the scope changes. `details` is one or two sentences shown when the mouse is over the tab. An empty title puts the orb's name back. A title that someone typed on the tab stays: then nothing changes and `kept` is manual. The orb keeps its name.",
  function(a)
    local title = (a.title:gsub("%c", " "):gsub("^%s+", ""):gsub("%s+$", ""))
    if #title > 40 then title = title:sub(1, 39) .. "…" end
    local all = {}
    local f = io.open(titles_path)
    if f then
      all = rex.json.decode(f:read("*a")) or {}
      f:close()
    end
    local id = api("GET", orb(a.name)).id -- stable, unlike the name
    if not id or id == "" then error("No ID for " .. a.name, 0) end
    local old = all[id]
    if old and old.manual then return { name = a.name, title = old.title, kept = "manual" } end
    all[id] = { title = title, details = (a.details or ""):gsub("%c", " "):sub(1, 300) }
    exec{ "mkdir", "-p", (titles_path:gsub("/[^/]*$", "")) }
    local tmp = titles_path .. ".tmp"
    local out, err = io.open(tmp, "w")
    if not out then error(tostring(err), 0) end
    out:write(rex.json.encode(all))
    out:close()
    local ok, why = os.rename(tmp, titles_path)
    if not ok then error(tostring(why), 0) end
    return { name = a.name, title = title }
  end)
method("update", { name = "string" }, "Apply the newest NixOS config. Answers at once with the state updating: call get until it is running.",
  function(a) return api("POST", orb(a.name, "/update")) end)
method("restart", { name = "string" }, "Stop an orb and start it again. It keeps its name, priority and mark.",
  function(a) return api("POST", orb(a.name, "/restart")) end)
method("destroy", { name = "string", force = "boolean?" }, "Delete an orb and everything in it, for good. One that runs is refused unless force is true.",
  function(a) return api("DELETE", orb(a.name, a.force and "?force=true" or "")) end)
method("priority", { name = "string", priority = "string", ["for"] = "string?" },
  "Set how much of the pool an orb gets beside others: low, normal or high. for is how long low or high lasts, such as 30m; without it, until it is changed.",
  function(a) return api("POST", orb(a.name, "/priority"), { priority = a.priority, ["for"] = a["for"] }) end)
method("gc", { name = "string", ["in"] = "string?" }, "Mark an orb to be destroyed after a while, 1h if `in` is left out. Not while its shell is open. Marking it again replaces the time.",
  function(a) return api("POST", orb(a.name, "/gc"), { ["in"] = a["in"] }) end)
method("keep", { name = "string" }, "Take that mark away.", function(a) return api("DELETE", orb(a.name, "/gc")) end)
method("share", { name = "string", ["for"] = "string?" },
  "Show an orb's terminal in a browser to anyone with the address, read-only: they see everything it prints, secrets too. Answers url, left (seconds), watching and visits. It ends after `for` (30m if left out, 3h at most) and when the orb stops. Again with `for`: the same url, more time from now. Needs an open shell in the orb. Say what is shared to the user before you give out the url.",
  function(a) return api("POST", orb(a.name, "/share"), { ["for"] = a["for"] }) end)
method("unshare", { name = "string" }, "End an orb's web link now.", function(a) return api("DELETE", orb(a.name, "/share")) end)
method("shares", {}, "All web links: orb, url, left (seconds), visits and watching (who watches now, with address and browser).",
  function() return rex.json.array(api("GET", "shares")) end)
method("exec", { name = "string", command = "array", root = "boolean?", timeout = "integer?" },
  'Run a command in an orb, such as ["uname","-a"], without a shell. Answers stdout, stderr, code and timed_out. timeout is in seconds, 30 by default and at most 120. Give rex a longer --timeout too: its own is 10s.',
  function(a)
    -- The daemon runs it: it has the rights to the driver, and a Rex plugin may not.
    local r = api("POST", orb(a.name, "/run"), { command = a.command, root = a.root, timeout = a.timeout })
    return { stdout = r.stdout, stderr = r.stderr, code = r.code, timed_out = r.timed_out or false }
  end)
method("logs", { name = "string" }, "The log of how an orb was made or updated, also after it failed, as text in log.",
  function(a)
    local r = exec({ "env", "ORBS_CLIENT=rex-orbs", orbs, "api", "GET", "/v1/" .. orb(a.name, "/logs") }, 60)
    if not r.ok then error((r.stderr:gsub("^orbs: ", ""):gsub("%s+$", "")), 0) end
    return { log = r.stdout }
  end)
method("pool", {}, "The cores and MiB of memory that the orbs share, and what each one uses and may use.",
  function() return api("GET", "pool") end)
method("stats", { since = "string?", orb = "string?" }, "What the orbs did and used, kept on this host: for each orb (made, deleted, how it ended, seconds busy, idle and stopped, cores and memory), each day, the pool, and how making orbs went. since is a time or how long ago, such as 12h or 7d (default 7d). orb is names or IDs with commas between them: then with cores and memory over time.",
  function(a)
    local q = {}
    if a.since then q[#q + 1] = "since=" .. escape(a.since) end
    if a.orb then q[#q + 1] = "orb=" .. a.orb:gsub("[^%w,-]", "") end
    return api("GET", "stats" .. (#q > 0 and "?" .. table.concat(q, "&") or ""))
  end)
method("config_get", {}, "All settings: key, type, value, default, set (false is the default), description, and any choices, min and max.",
  function()
    local all = api("GET", "config")
    for _, s in ipairs(all) do setting(s) end
    return rex.json.array(all)
  end)
method("config_set", { key = "string", value = "any?" }, "Change a setting. Without a value, it goes back to the default.",
  function(a) return setting(api("PATCH", "config", { key = a.key, value = a.value == nil and rex.json.null or a.value })) end)

local function prompt(provider) return "prompt" .. (provider and "/" .. escape(provider) or "") end

method("prompt_get", { provider = "string?" }, "The base prompt that agents in the orbs get: text, and default (true if it was not changed). With a provider, such as claude, the part only that one gets. Without, also lists the providers.",
  function(a) return api("GET", prompt(a.provider)) end)
method("prompt_set", { text = "string", provider = "string?" }, "Change the base prompt, or a provider's part of it.",
  function(a) return api("PUT", prompt(a.provider), { text = a.text }) end)
method("prompt_reset", { provider = "string?" }, "Put the base prompt, or a provider's part of it, back to the default.",
  function(a) return api("DELETE", prompt(a.provider)) end)
method("schema", {}, "The whole orbs API as OpenAPI 3.1.", function() return api("GET", "schema") end)
method("permissions_get", { name = "string?" },
  "What an orb may do: orbs (none, see, message or control: what it may do to other orbs), host (none, orbs or shell), logins (all, or a list of targets of the setting copy: which are copied into orbs made from now on), network (all, internet or none), priority_max, priority_for_max, and warnings. Without a name: what a new orb gets, and what each value allows.",
  function(a)
    local got = api("GET", a.name and orb(a.name, "/permissions") or "permissions")
    if got.permissions then got.permissions.logins = rex.json.array(got.permissions.logins or {}) end
    if got.warnings then got.warnings = rex.json.array(got.warnings) end
    return got
  end)
method("permissions_set", { name = "string", orbs = "string?", host = "string?", logins = "array?", network = "string?", priority_max = "string?", priority_for_max = "string?" },
  "Change what an orb may do: only what is given. Only the user may, never an orb. logins is ['all'] or targets of the setting copy, [] for none, and applies to orbs made from now on. network is a firewall in the orb: root in the orb can undo it.",
  function(a)
    local body = {}
    for _, k in ipairs{ "orbs", "host", "network", "priority_max", "priority_for_max" } do body[k] = a[k] end
    if a.logins then body.logins = rex.json.array(a.logins) end
    return api("PUT", orb(a.name, "/permissions"), body)
  end)
method("message", { name = "string", text = "string", agent = "string?" },
  "Give the agent in an orb a task, as `claude -p text` (agent claude, or codex) does, detached: answers at once with the file in the orb that has what the agent prints.",
  function(a) return api("POST", orb(a.name, "/message"), { text = a.text, agent = a.agent }) end)


-- The picture: what all orbs here use at the top, then a card for each. Colors are the
-- theme's own, by name.
local style = rex.tui.style
local bold, dim, line = style{ bold = true }, style{ dim = true }, style{ fg = "bright_black" }
local color = { cpu = style{ fg = "blue" }, memory = style{ fg = "magenta" }, load = style{ fg = "yellow" } }
local hot, good, off = style{ fg = "red", bold = true }, style{ fg = "green" }, style{ fg = "bright_black" }

local EVERY = 5 -- seconds: the daemon looks as often
local KEEP = 180 -- looks in a graph, at most: 15 minutes
local CARD = 9 -- rows, with the empty one below

local function clip(text, width)
  local out, n = {}, 0
  for c in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    n = n + 1
    if n > width then
      out[#out] = "…"
      break
    end
    out[n] = c
  end
  return table.concat(out), math.min(n, width)
end

-- A thin line, full for what is in use; up to the limit it could still grow.
local function gauge(value, limit, total, width, paint)
  if total <= 0 then return line(("─"):rep(width)) end
  local a = math.min(width, math.floor(value / total * width + 0.5))
  if value > 0 and a == 0 then a = 1 end
  local b = math.min(width, math.max(a, math.floor(limit / total * width + 0.5)))
  if value >= limit * 0.9 then paint = hot end
  return paint(("━"):rep(a)), line(("━"):rep(b - a) .. ("╌"):rep(width - b))
end

local steps = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }

-- A graph of the last looks, `rows` high, the newest one at the right.
local function graph(frame, x, y, width, rows, values, top, paint)
  for row = 1, rows do
    local out = {}
    for i = 1, width do
      local v = values[#values - width + i]
      local level = v and math.max(1, math.floor(math.min(v / top, 1) * rows * 8 + 0.5)) or 0
      local here = level - (rows - row) * 8
      out[i] = here <= 0 and " " or steps[math.min(8, here)]
    end
    frame:print(x, y + row - 1, paint(table.concat(out)))
  end
end

local function age(seconds)
  if not seconds or seconds <= 0 then return "" end
  if seconds < 3600 then return ("%dm"):format(math.max(1, math.floor(seconds / 60))) end
  if seconds < 172800 then return ("%dh"):format(math.floor(seconds / 3600)) end
  return ("%dd"):format(math.floor(seconds / 86400))
end

local function gb(mib) return mib / 1024 end

local function peak(values, least)
  for _, v in ipairs(values) do least = math.max(least, v) end
  return least
end

-- The top: three gauges, and what they add up to.
local function draw_total(frame, s, y0)
  y0 = y0 or 0
  local pool, width = s.pool, frame.width - 4
  local cores, memory, load = 0, 0, 0
  for _, m in pairs(pool.machines or {}) do
    cores, memory, load = cores + m.cores, memory + m.memory, load + (m.load or 0)
  end
  local count = #s.orbs == 1 and "1 orb" or #s.orbs .. " orbs"
  local busy = (pool.busy or "") ~= "" and "  fewer cores while " .. pool.busy .. " is open" or ""
  frame:print(3, y0 + 2, color.cpu("◆ "), bold("Orbs"), dim("  " .. count .. " on " .. (s.host or "this machine") .. busy))
  local bar = width - 9 - 24
  if bar < 6 then bar = 0 end
  local function one(y, name, value, limit, text, paint)
    frame:print(3, y, dim(("%-9s"):format(name)))
    if bar > 0 then frame:print(12, y, gauge(value, limit, limit, bar, paint)) end
    local share = limit > 0 and value / limit * 100 or 0
    frame:print(12 + bar + (bar > 0 and 2 or 0), y, bold(text), dim(("  %d%%"):format(share + 0.5)))
  end
  one(y0 + 4, "CPU", cores, pool.cores, ("%.1f / %g cores"):format(cores, pool.cores), color.cpu)
  one(y0 + 5, "Memory", memory, pool.memory, ("%.1f / %.1f GB"):format(gb(memory), gb(pool.memory)), color.memory)
  one(y0 + 6, "Load", load, pool.cores, ("%.1f"):format(load), color.load)
  local disk = pool.disk
  if disk and disk.limit > 0 then
    local paint = disk.warning ~= "" and hot or color.memory
    one(y0 + 7, "Disk", disk.used, disk.limit, ("%.0f / %.0f GB"):format(gb(disk.used), gb(disk.limit)), paint)
    if disk.warning ~= "" then frame:print(3, y0 + 8, hot("● "), disk.warning) end
  end
end

local function draw_card(frame, x, y, width, o, m, past, pool)
  local inner = width - 4
  local name, n = clip((o.name:gsub("^orb%-", "")), width - 16)
  local running = m and o.state == "running"
  local up = running and age(o.uptime) or ""
  local fill = width - 7 - n - (#up > 0 and #up + 2 or 0)
  frame:print(x, y, line("╭─ "), (running and good or off)("● "), bold(name), " ", line(("─"):rep(math.max(0, fill))),
    #up > 0 and dim(" " .. up .. " ") or "", line("╮"))
  for i = 1, CARD - 3 do
    frame:print(x, y + i, line("│"))
    frame:print(x + width - 1, y + i, line("│"))
  end
  frame:print(x, y + CARD - 2, line("╰" .. ("─"):rep(width - 2) .. "╯"))
  x = x + 2
  if not running then
    local text = clip(o.error and o.error ~= "" and o.state .. ": " .. o.error or o.state, inner)
    frame:print(x, y + 3, (o.state == "failed" and hot or dim)(text))
    return
  end
  past = past or { cpu = {}, load = {} }
  local side = 17 -- the numbers, at the right
  local wide = inner - side
  if wide < 6 then
    frame:print(x, y + 2, color.cpu("CPU    "), ("%.1f / %g"):format(m.cores, m.max_cores))
    frame:print(x, y + 3, color.memory("Memory "), ("%.1f / %.1f"):format(gb(m.memory), gb(m.max_memory)))
    frame:print(x, y + 4, color.load("Load   "), ("%.1f"):format(m.load or 0))
    return
  end
  local at = x + wide + 2
  graph(frame, x, y + 1, wide, 2, past.cpu, peak(past.cpu, 1), color.cpu)
  frame:print(at, y + 1, color.cpu("CPU"))
  frame:print(at, y + 2, bold(("%.1f"):format(m.cores)), dim((" / %g cores"):format(m.max_cores)))
  frame:print(x, y + 4, gauge(m.memory, m.max_memory, pool.memory, wide, color.memory))
  frame:print(at, y + 3, color.memory("Memory"))
  frame:print(at, y + 4, bold(("%.1f"):format(gb(m.memory))), dim((" / %.1f GB"):format(gb(m.max_memory))))
  local load = m.load or 0
  graph(frame, x, y + 5, wide, 2, past.load, peak(past.load, 1), color.load)
  frame:print(at, y + 5, color.load("Load"))
  frame:print(at, y + 6, (load > m.max_cores and hot or bold)(("%.1f"):format(load)))
end

-- Where the cards go: how many beside each other, and how wide.
local function columns(width, count)
  local n = math.max(1, math.min(4, math.floor((width - 2) / 44), math.max(count, 1)))
  return n, math.min(76, math.floor((width - 4 - (n - 1) * 2) / n))
end

-- Not in a pcall: Rex can't wait inside one.
local function ask(path)
  local r, err = rex.exec({ "env", "ORBS_CLIENT=rex-orbs", orbs, "api", "GET", "/v1/" .. path }, { timeout = 60 })
  if not r then return nil, tostring(err) end
  if not r.ok then return nil, (r.stderr:gsub("^orbs: ", ""):gsub("%s+$", "")) end
  return rex.json.decode(r.stdout)
end

local function add(list, value)
  list[#list + 1] = value
  while #list > KEEP do table.remove(list, 1) end
  return list
end

-- The last 7 days in one line: a bar for each day by the cores it used.
local BARS = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }
local function week_line(w)
  if type(w) ~= "table" or type(w.days) ~= "table" or #w.days == 0 then return nil end
  local most, busy, idle, made, failed, hours = 0, 0, 0, 0, 0, 0
  for _, d in ipairs(w.days) do
    most, busy, idle = math.max(most, d.core_hours), busy + d.busy_seconds, idle + d.idle_seconds
    made, failed, hours = made + d.made, failed + d.failed, hours + d.core_hours
  end
  local bars = {}
  for i, d in ipairs(w.days) do
    bars[i] = BARS[most > 0 and math.max(1, math.ceil(d.core_hours / most * #BARS)) or 1]
  end
  local worked = busy + idle > 0 and ("  busy %d%%"):format(busy / (busy + idle) * 100 + 0.5) or ""
  return table.concat(bars), ("%.0f core-hours%s  %d made%s"):format(hours, worked, made, failed > 0 and (", " .. failed .. " failed") or "")
end

-- ---- The dashboard: what the machine itself does (not only its orbs), what each Claude agent in the
-- session is doing, and which orbs are due for garbage collection. All of it is read-only: it reads
-- /proc, the orbs list, and each terminal's program_status. It never calls gc, keep or destroy.

local SOON = 2 * 3600 -- seconds: a marked orb is "soon" when its GC is that close
local LINKS = {
  { key = "a", label = "Agentsview", env = "ORBS_AGENTSVIEW_URL", url = "http://server.tailc159c9.ts.net:8090" },
  { key = "u", label = "Usage", env = "ORBS_USAGE_URL", url = "http://server.tailc159c9.ts.net:8888" },
}
local CLAUDE = { ["claude-code"] = true, claude = true }
local STATE_ORDER = { blocked = 1, error = 2, working = 3, idle = 4, done = 5 }

-- What /proc says, from `cat /proc/stat /proc/meminfo /proc/loadavg`: cpu ticks (busy and all
-- of them), how many cores, memory in MiB, and the load averages. Numbers only.
local function parse_host(text)
  local h = { cores = 0 }
  for l in (text or ""):gmatch("[^\n]+") do
    local user, nice, sys, idle, wait, irq, soft, steal = l:match("^cpu%s+(%d+)%s+(%d+)%s+(%d+)%s+(%d+)%s+(%d+)%s+(%d+)%s+(%d+)%s*(%d*)")
    if user then
      local idle_all = tonumber(idle) + tonumber(wait)
      local total = user + nice + sys + idle + wait + irq + soft + (tonumber(steal) or 0)
      h.ticks = { total = total, busy = total - idle_all }
    elseif l:match("^cpu%d+ ") then
      h.cores = h.cores + 1
    end
    local total_kb = l:match("^MemTotal:%s+(%d+)")
    if total_kb then h.mem_total = tonumber(total_kb) / 1024 end
    local avail_kb = l:match("^MemAvailable:%s+(%d+)")
    if avail_kb then h.mem_avail = tonumber(avail_kb) / 1024 end
    local a, b, c = l:match("^(%d+%.%d+) (%d+%.%d+) (%d+%.%d+) %d+/%d+ %d+")
    if a then h.load = { tonumber(a), tonumber(b), tonumber(c) } end
  end
  if not (h.ticks and h.mem_total and h.mem_avail and h.load) then return nil end
  h.mem_used = h.mem_total - h.mem_avail
  return h
end

-- Percent of all cores busy between two looks. nil at the first look, or if the counters reset.
local function cpu_percent(prev, cur)
  if not (prev and cur) then return nil end
  local total = cur.total - prev.total
  if total <= 0 then return nil end
  return math.max(0, math.min(100, (cur.busy - prev.busy) / total * 100))
end

-- "due" (GC is now), "soon" (within SOON seconds), "marked" (later), or nil (not marked).
-- gc_left is 0 when not marked, and 1 when due.
local function gc_status(o)
  local left = tonumber(o.gc_left) or 0
  if left <= 0 or o.state == "destroying" then return nil end
  if left <= 1 then return "due" end
  if left <= SOON then return "soon" end
  return "marked"
end

local function gc_summary(orbs)
  local due, soon, marked = {}, {}, 0
  for _, o in ipairs(orbs or {}) do
    local st = gc_status(o)
    if st == "due" then due[#due + 1] = o
    elseif st == "soon" then soon[#soon + 1] = o end
    if st then marked = marked + 1 end
  end
  table.sort(soon, function(a, b) return a.gc_left < b.gc_left end)
  return { due = due, soon = soon, marked = marked }
end

-- The Claude agent in a terminal, from its program_status records. A record with an id is a line
-- that the orbs plugin wrote itself (orb, task): the task one has the title that the agent gave.
-- Not the msg of the agent: it can have a command or a path in it. Returns nil for a terminal
-- without a Claude agent, or whose process is not the record's owner (a record outlives its program).
local function claude_agent(records, foreground)
  local agent, task
  for _, r in ipairs(records or {}) do
    if r.id == "task" then task = r
    elseif not r.id and CLAUDE[r.effective_app or r.app or ""] then
      local alive = not foreground or (r.owner and r.owner.pid == foreground.pid and r.owner.name == foreground.name)
      if alive then agent = r end
    end
  end
  if not agent then return nil end
  local title = task and task.title or ""
  return { state = agent.state or "idle", title = (title:gsub("%c", " ")) }
end

local function sort_agents(list)
  table.sort(list, function(a, b)
    local x, y = STATE_ORDER[a.state] or 9, STATE_ORDER[b.state] or 9
    if x ~= y then return x < y end
    return a.name < b.name
  end)
  return list
end

local function agent_counts(list)
  local c = { working = 0, blocked = 0, idle = 0, total = #list }
  for _, a in ipairs(list) do
    if a.state == "working" then c.working = c.working + 1
    elseif a.state == "blocked" then c.blocked = c.blocked + 1
    else c.idle = c.idle + 1 end
  end
  return c
end

-- The headline of the dashboard, which changes with what is going on.
local function headline(h, counts, gc)
  local parts = {}
  if h then
    parts[#parts + 1] = ("CPU %d%%"):format((h.cpu or 0) + 0.5)
    parts[#parts + 1] = ("Mem %d%%"):format(h.mem_used / h.mem_total * 100 + 0.5)
    parts[#parts + 1] = ("Load %.1f"):format(h.load[1])
  end
  if counts then
    local a = ("%d agent%s"):format(counts.total, counts.total == 1 and "" or "s")
    if counts.working > 0 then a = a .. (", %d working"):format(counts.working) end
    if counts.blocked > 0 then a = a .. (", %d blocked"):format(counts.blocked) end
    parts[#parts + 1] = a
  end
  if gc and #gc.due > 0 then parts[#parts + 1] = ("%d ready for GC"):format(#gc.due) end
  return table.concat(parts, " · ")
end

local function link_url(l)
  local url = os.getenv(l.env)
  if url and url:match("^https?://[%w%.%-:/_]+$") then return url end
  return l.url
end

-- ---- The second view of the pane, on the key p: what each orb may reach and do. What it shows and
-- sets goes through the API, as `orbs permissions` does.

local PERMS = {
  { key = "orbs", about = "what it may do to other orbs", values = { "none", "see", "message", "control" } },
  { key = "host", about = "what it may do on this host", values = { "none", "orbs", "shell" } },
  { key = "network", about = "where it may connect to (a firewall in the orb: root can undo it)", values = { "all", "internet", "none" } },
  { key = "priority_max", about = "the highest priority it may give", values = { "low", "normal", "high" } },
  { key = "priority_for_max", about = "the longest it may keep a high one", values = { "", "15m", "1h", "4h", "12h" }, names = { [""] = "no limit" } },
  { key = "logins", about = "which logins are copied into orbs made from now on" },
}
local selected = style{ reverse = true }

local function send(method, path, body)
  local r, err = rex.exec({ "env", "ORBS_CLIENT=rex-orbs", orbs, "api", method, "/v1/" .. path, rex.json.encode(body) }, { timeout = 60 })
  if not r then return nil, tostring(err) end
  if not r.ok then return nil, (r.stderr:gsub("^orbs: ", ""):gsub("%s+$", "")) end
  return rex.json.decode(r.stdout)
end

local function load_permissions(self)
  local s = self.state
  if not s.pick then return end
  local got, err = ask("orbs/" .. escape(s.pick) .. "/permissions")
  local info = ask("permissions")
  s.perm, s.perm_error = got, err
  if type(info) == "table" then s.perm_info = info end
end

local function set_permissions(self, body)
  local s = self.state
  if not s.pick then return end
  local got, err = send("PUT", "orbs/" .. escape(s.pick) .. "/permissions", body)
  if got then s.perm, s.perm_error = got, nil else s.perm_error = err end
end

-- The values of a setting, and the one it has: a limit that isn't a preset is one more.
local function choices(field, perm)
  local list, have = {}, perm and perm[field.key]
  local found = false
  for _, v in ipairs(field.values) do
    list[#list + 1] = v
    found = found or v == have
  end
  if have and not found then list[#list + 1] = have end
  return list, have
end

local function logins_of(self)
  local perm = self.state.perm
  return perm and perm.permissions.logins or {}, (self.state.perm_info or {}).targets or {}
end

local function has(list, v)
  for _, x in ipairs(list) do if x == v then return true end end
  return false
end

local function toggle_login(self, target)
  local have, targets = logins_of(self)
  local all, new = has(have, "all"), {}
  if target == "all" then
    new = all and {} or { "all" }
  else
    for _, t in ipairs(targets) do
      if t == target then
        if not (all or has(have, t)) then new[#new + 1] = t end
      elseif all or has(have, t) then
        new[#new + 1] = t
      end
    end
  end
  set_permissions(self, { logins = rex.json.array(new) })
end

local function pick_orb(self, by)
  local s = self.state
  local at = 1
  for i, o in ipairs(s.orbs or {}) do if o.name == s.pick then at = i end end
  local o = (s.orbs or {})[math.max(1, math.min(#(s.orbs or {}), at + by))]
  if o and o.name ~= s.pick then
    s.pick, s.perm, s.perm_error = o.name, nil, nil
    load_permissions(self)
  end
end

local function choose(self, field, value)
  set_permissions(self, { [field.key] = value })
end

local function next_value(self, by)
  local s = self.state
  local field = PERMS[s.field or 1]
  if field.key == "logins" then
    local n = #((s.perm_info or {}).targets or {}) + 1
    s.login_at = math.max(1, math.min(n, (s.login_at or 1) + by))
    return
  end
  local list, have = choices(field, s.perm and s.perm.permissions)
  local at = 1
  for i, v in ipairs(list) do if v == have then at = i end end
  local v = list[math.max(1, math.min(#list, at + by))]
  if v ~= nil and v ~= have then choose(self, field, v) end
end

local function change_field(self, by)
  local s = self.state
  s.field = ((s.field or 1) - 1 + by) % #PERMS + 1
end

local function activate(self)
  local s = self.state
  if PERMS[s.field or 1].key ~= "logins" then return next_value(self, 1) end
  local at = s.login_at or 1
  toggle_login(self, at == 1 and "all" or ((s.perm_info or {}).targets or {})[at - 1])
end

local function toggle_view(self)
  local s = self.state
  if s.view == "permissions" then
    s.view = nil
    return
  end
  s.view = "permissions"
  if not s.pick or not has((function() local n = {} for _, o in ipairs(s.orbs or {}) do n[#n + 1] = o.name end return n end)(), s.pick) then
    s.pick = s.orbs and s.orbs[1] and s.orbs[1].name or nil
  end
  load_permissions(self)
end

local function wrap(text, width)
  local lines, line = {}, ""
  for word in text:gmatch("%S+") do
    if #line + #word + 1 > width and #line > 0 then
      lines[#lines + 1], line = line, word
    else
      line = #line > 0 and line .. " " .. word or word
    end
  end
  if #line > 0 then lines[#lines + 1] = line end
  return lines
end

local function draw_permissions(self, frame)
  local s = self.state
  local hits = {}
  self.cache.hits = hits
  frame:print(3, 2, color.cpu("◆ "), bold("Permissions"), dim("  what each orb may reach and do"))
  if #s.orbs == 0 then
    frame:print(3, 4, dim("No orbs yet."))
    return
  end
  -- The orbs, at the left.
  local listw = math.max(12, math.min(26, math.floor(frame.width / 4)))
  local rows = math.max(1, frame.height - 6)
  local at = 1
  for i, o in ipairs(s.orbs) do if o.name == s.pick then at = i end end
  local first = math.max(1, math.min(at - rows + 1 + math.floor(rows / 2), #s.orbs - rows + 1))
  for i = first, math.min(#s.orbs, first + rows - 1) do
    local o = s.orbs[i]
    local y = 4 + i - first
    local name = clip((o.name:gsub("^orb%-", "")), listw - 4)
    local on = o.name == s.pick
    frame:print(3, y, (o.state == "running" and good or off)("● "), on and selected(" " .. name .. " ") or " " .. name)
    hits[#hits + 1] = { x = 3, w = listw, y = y, orb = i }
  end
  -- Its settings, at the right.
  local x0 = 3 + listw + 2
  local perm = s.perm and s.perm.permissions
  if not perm then
    frame:print(x0, 4, s.perm_error and hot(clip(s.perm_error, frame.width - x0)) or dim("…"))
    return
  end
  if s.perm.made_by then frame:print(x0, 3, dim("made by " .. s.perm.made_by)) end
  for i, field in ipairs(PERMS) do
    local y = 4 + (i - 1) * 2
    local focus = (s.field or 1) == i
    frame:print(x0, y, focus and bold("▸ ") or "  ", (focus and bold or dim)(("%-17s"):format(field.key)))
    local x = x0 + 20
    if field.key == "logins" then
      local have, targets = logins_of(self)
      local all = has(have, "all")
      local list = { "all" }
      for _, t in ipairs(targets) do list[#list + 1] = t end
      for j, name in ipairs(list) do
        local on = j == 1 and all or (j > 1 and (all or has(have, name)))
        local text = (on and "✓ " or "· ") .. name .. " "
        local paint = on and (j == 1 and good or bold) or dim
        if focus and (s.login_at or 1) == j then paint = selected end
        if x + #text < frame.width then
          frame:print(x, y, paint(text))
          hits[#hits + 1] = { x = x, w = #text, y = y, field = i, login = j == 1 and "all" or name }
        end
        x = x + #text + 1
      end
      if #targets == 0 then frame:print(x, y, dim("(the setting copy has no targets)")) end
    else
      local list, have = choices(field, perm)
      for _, v in ipairs(list) do
        local text = " " .. ((field.names or {})[v] or v) .. " "
        local paint = v == have and (focus and selected or good) or dim
        frame:print(x, y, paint(text))
        hits[#hits + 1] = { x = x, w = #text, y = y, field = i, value = v }
        x = x + #text + 1
      end
    end
    frame:print(x0 + 2, y + 1, dim(clip(field.about, frame.width - x0 - 2)))
  end
  local y = 4 + #PERMS * 2 + 1
  if s.perm_error then
    frame:print(x0, y, hot("● "), clip(s.perm_error, frame.width - x0 - 2))
    y = y + 2
  end
  for _, warning in ipairs(s.perm.warnings or {}) do
    for k, text in ipairs(wrap(warning, math.max(20, frame.width - x0 - 2))) do
      frame:print(x0, y, k == 1 and hot("! ") or "  ", text)
      y = y + 1
    end
  end
  frame:row(frame.height):hints{
    { key = "↑↓", label = "orb" }, { key = "tab", label = "setting" }, { key = "←→", label = "value" },
    { key = "space", label = "toggle" }, { key = "p", label = "resources" } }
end

local function mouse_permissions(self, e)
  local s = self.state
  if e.kind == "wheel" then return pick_orb(self, e.dy > 0 and 1 or -1) end
  if e.kind ~= "press" or e.button ~= "left" then return end
  for _, h in ipairs(self.cache.hits or {}) do
    if e.y == h.y and e.x >= h.x and e.x < h.x + h.w then
      if h.orb then
        s.pick, s.perm, s.perm_error = s.orbs[h.orb].name, nil, nil
        load_permissions(self)
      elseif h.login then
        s.field = h.field
        toggle_login(self, h.login)
      else
        s.field = h.field
        choose(self, PERMS[h.field], h.value)
      end
      return
    end
  end
end

local read_dashboard -- below, with the rest of the dashboard

local function look(self)
  -- Each minute: it is a read of files, and changes slowly.
  self.state.looks = (self.state.looks or 0) + 1
  if self.state.looks % 12 == 1 then
    local week = ask("stats?since=7d")
    self.state.week = type(week) == "table" and week or nil
  end
  local all, err = ask("orbs")
  local pool = ask("pool")
  if type(pool) ~= "table" then pool = nil end
  local past = {}
  for name, m in pairs(pool and pool.machines or {}) do
    local p = (self.state.past or {})[name] or { cpu = {}, load = {} }
    past[name] = { cpu = add(p.cpu or {}, m.cores), load = add(p.load or {}, m.load or 0) }
  end
  self.state.error, self.state.orbs, self.state.pool, self.state.past = err, all or {}, pool, past
  if self.state.view == "permissions" then load_permissions(self) else read_dashboard(self, all) end
end

-- The tab of the orb whose card is at (x, y).
local function open_card(self, e)
  local c = self.cache.cards
  if not c or e.y < c.top then return end
  local column = math.floor((e.x - 3) / (c.width + 2))
  if e.x < 3 or column >= c.columns then return end
  local o = self.state.orbs[(math.floor((e.y - c.top) / CARD) + (self.state.scroll or 0)) * c.columns + column + 1]
  if not o then return end
  for _, b in ipairs((rex.call("session.list_blocks", { session_id = self.session_id }) or {}).blocks or {}) do
    if b.label == o.name and b.window_id then
      rex.call("session.focus_block", { session_id = self.session_id, block_id = b.block_id })
      return
    end
  end
end

local function scroll(self, by)
  local c = self.cache.cards
  if c then self.state.scroll = math.max(0, math.min(c.most, (self.state.scroll or 0) + by)) end
end

local AGENT_ROWS = 6
local STATE_PAINT = { working = good, blocked = hot, error = hot }

-- The machine itself: real CPU, memory and load from /proc, at each look. Returns the next row.
local function draw_server(frame, s, y)
  local h, width = s.hostnow, frame.width - 4
  local head = headline(h, s.counts, s.gc)
  frame:print(3, y, color.cpu("◆ "), bold(s.host or "This machine"), dim("  " .. clip(head, width - #(s.host or "This machine") - 4)))
  if not h then
    frame:print(3, y + 1, dim(s.host_error or "Reading /proc…"))
    return y + 3
  end
  local bar = width - 9 - 24
  if bar < 6 then bar = 0 end
  local function one(row, name, value, limit, text, paint)
    frame:print(3, row, dim(("%-9s"):format(name)))
    if bar > 0 then frame:print(12, row, gauge(value, limit, limit, bar, paint)) end
    local share = limit > 0 and value / limit * 100 or 0
    frame:print(12 + bar + (bar > 0 and 2 or 0), row, bold(text), dim(("  %d%%"):format(share + 0.5)))
  end
  local cpu = h.cpu or 0
  one(y + 1, "CPU", cpu, 100, ("%.0f%% of %d cores"):format(cpu, h.cores), color.cpu)
  one(y + 2, "Memory", h.mem_used, h.mem_total, ("%.1f / %.1f GB"):format(gb(h.mem_used), gb(h.mem_total)), color.memory)
  one(y + 3, "Load", h.load[1], h.cores, ("%.2f"):format(h.load[1]), color.load)
  frame:print(12, y + 4, dim(("load 1m %.2f · 5m %.2f · 15m %.2f"):format(h.load[1], h.load[2], h.load[3])))
  local past = (s.hostpast or {}).cpu or {}
  if bar > 0 and #past > 1 then
    frame:print(3, y + 5, dim(("%-9s"):format("History")))
    graph(frame, 12, y + 5, bar, 1, past, 100, color.cpu)
    return y + 7
  end
  return y + 6
end

-- Each Claude agent in the session: its state, and the title that it gave its task.
local function draw_agents(frame, s, y)
  local width = frame.width - 4
  local c = s.counts
  local summary = c and ("%d · %d working%s"):format(c.total, c.working, c.blocked > 0 and (", " .. c.blocked .. " blocked") or "") or "no data"
  frame:print(3, y, color.cpu("◆ "), bold("Agents"), dim("  " .. summary))
  local list = s.agents or {}
  if #list == 0 then
    frame:print(3, y + 1, dim(s.agents and "No Claude agent is connected here." or "Waiting for the agents…"))
    return y + 3
  end
  for i = 1, math.min(AGENT_ROWS, #list) do
    local a = list[i]
    local name = clip((a.name:gsub("^orb%-", "")), 22)
    frame:print(3, y + i, (STATE_PAINT[a.state] or off)("● "), bold(("%-22s"):format(name)), " ",
      (STATE_PAINT[a.state] or dim)(("%-8s"):format(a.state)), " ", dim((clip((a.project and (a.project .. " · ") or "") .. (a.title ~= "" and a.title or "–"), math.max(4, width - 36)))))
  end
  local shown = math.min(AGENT_ROWS, #list)
  if #list > shown then frame:print(3, y + shown + 1, dim(("+ %d more"):format(#list - shown))) shown = shown + 1 end
  return y + shown + 2
end

-- Which orbs are due for garbage collection. Only a view: nothing here deletes or keeps an orb.
local function draw_gc(frame, s, y)
  local gc, width = s.gc, frame.width - 4
  if not gc then return y end
  local ready = #gc.due > 0
  frame:print(3, y, (ready and hot or color.load)("◆ "), bold("Garbage collection"),
    dim(("  %d ready now · %d within %dh · %d marked  (view only)"):format(#gc.due, #gc.soon, SOON / 3600, gc.marked)))
  local row = y + 1
  if ready then
    local names = {}
    for _, o in ipairs(gc.due) do names[#names + 1] = (o.name:gsub("^orb%-", "")) end
    frame:print(3, row, hot("ready now  "), clip(table.concat(names, ", "), width - 12))
    row = row + 1
  end
  if #gc.soon > 0 then
    local names = {}
    for _, o in ipairs(gc.soon) do names[#names + 1] = ("%s (%s)"):format(o.name:gsub("^orb%-", ""), age(o.gc_left)) end
    frame:print(3, row, dim("soon       "), clip(table.concat(names, ", "), width - 12))
    row = row + 1
  end
  if not ready and #gc.soon == 0 then
    frame:print(3, row, dim("No orb is ready to be collected."))
    row = row + 1
  end
  return row + 1
end

-- ---- The title of the tab: `Resources`, then what is going on. Only the label of the window is
-- changed (watch.lua finds the tab by its block type, not by this label), only while it still
-- begins with "Resources" (someone who renamed the tab keeps their name), and not at all when
-- ~/.config/rex/orbs-static-title exists. At most 40 characters, like the titles of the orb tabs.
local TITLE = "Dashboard"
local LEGACY_TITLE = "Resources" -- the tab was called that: it is renamed, unless someone typed another name

local function tab_title(h, counts, gc, loops)
  local parts = {}
  if h then parts[#parts + 1] = ("%d%%"):format((h.cpu or 0) + 0.5) end
  if counts and counts.blocked > 0 then parts[#parts + 1] = counts.blocked .. " blocked"
  elseif counts and counts.working > 0 then parts[#parts + 1] = counts.working .. " working" end
  if gc and #gc.due > 0 then parts[#parts + 1] = #gc.due .. " gc" end
  local failing, running = 0, 0
  for _, l in ipairs(loops or {}) do
    if l.running then running = running + 1 end
    if l.state == "active" and (l.streak or 0) > 0 then failing = failing + 1 end
  end
  if failing > 0 then parts[#parts + 1] = failing .. " loop failing" elseif running > 0 then parts[#parts + 1] = running .. " loop running" end
  if #parts == 0 then return TITLE end
  local text = TITLE .. " · " .. table.concat(parts, " · ")
  if #text > 40 then text = text:sub(1, 39) .. "…" end
  return text
end

local static_flag = (os.getenv("XDG_CONFIG_HOME") or os.getenv("HOME") .. "/.config") .. "/rex/orbs-static-title"

-- The session of this block. self.session_id is nil for a plugin block in Rex 1.1.0-preview.4
-- (seen in a private server), so it looks the block up by its ID once, in each session, and keeps
-- the answer in the cache (not saved: a restored block looks again). Waits: not in a pcall.
local function session_of(self)
  if self.session_id then return self.session_id end
  if self.cache.session then return self.cache.session end
  for _, one in ipairs((rex.call("session.list") or {}).sessions or {}) do
    for _, b in ipairs((rex.call("session.list_blocks", { session_id = one.session_id }) or {}).blocks or {}) do
      if b.block_id == self.id then
        self.cache.session = one.session_id
        return one.session_id
      end
    end
  end
end

-- Waits (rex.call): not in a pcall.
local function retitle(self, window, sid)
  local s = self.state
  if not (window and sid) then return end
  local f = io.open(static_flag)
  if f then
    f:close()
    return
  end
  local want = tab_title(s.hostnow, s.counts, s.gc, s.loops)
  if want == s.tab_title then return end -- said at the last look, and nobody changed it since
  local view = rex.call("session.view", { session_id = sid })
  for _, w in ipairs(view and (view.view or view).windows or {}) do
    if w.window_id == window then
      local own = w.label == s.tab_title or w.label == TITLE or w.label == LEGACY_TITLE or (w.label or ""):match("^" .. TITLE .. " · ") or (w.label or ""):match("^" .. LEGACY_TITLE .. " · ")
      if not own then return end
      if w.label ~= want then
        rex.call("session.set_window_label", { session_id = sid, window_id = window, label = want })
      end
      s.tab_title = want
      return
    end
  end
end

-- The loops: what each is, when it runs next, how the last run ended. In the dashboard a short list; the
-- view `o` has all of them with the keys that manage them.
local LOOP_ROWS = 4
local visible_loops, filter_text -- defined with the filters, below
local function loop_line(l, width)
  local state = l.running and "running" or l.state
  local paint = (l.running and color.cpu) or (l.state == "ended" and off) or ((l.streak or 0) > 0 and hot) or (l.state == "paused" and dim) or color.load
  local nextt = (l.state == "active" and not l.running and (l.next or 0) > 0) and os.date("%a %H:%M", l.next) or "-"
  local last = l.last_exit == nil and "-" or (l.last_exit == 0 and "ok" or ("exit " .. l.last_exit))
  return paint, ("%-8s"):format(state), ("%-22s"):format(clip(l.name or l.id, 22)),
    dim(("%-12s %-11s %3d runs  last %s"):format(clip(l.schedule or "", 12), nextt, l.runs or 0, last)), l
end
local function draw_loops(frame, s, y)
  local list, width = visible_loops(s), frame.width - 4
  local active = 0
  for _, l in ipairs(list) do if l.state == "active" then active = active + 1 end end
  frame:print(3, y, color.cpu("◆ "), bold("Loops"), dim(("  %d · %d active   (o: manage · %s)"):format(#list, active, filter_text(s))))
  if #list == 0 then
    frame:print(3, y + 1, dim("None. A new tab, then an agent, then \"on a schedule\" makes one."))
    return y + 3
  end
  local shown = math.min(LOOP_ROWS, #list)
  for i = 1, shown do
    local paint, st, name, rest = loop_line(list[i], width)
    frame:print(3, y + i, paint("● "), paint(st), " ", bold(name), " ", rest)
  end
  if #list > shown then frame:print(3, y + shown + 1, dim(("+ %d more"):format(#list - shown))) shown = shown + 1 end
  return y + shown + 2
end

-- The loops that the filters let through: a tag (t cycles through the tags) and a state (s cycles).
local STATE_FILTERS = { "all", "active", "paused", "ended", "failing", "running" }
local function loop_visible(s, l)
  if s.loop_tag and not has(l.tags or {}, s.loop_tag) then return false end
  local f = s.loop_state or "all"
  if f == "all" then return true end
  if f == "running" then return l.running ~= nil end
  if f == "failing" then return l.state == "active" and (l.streak or 0) > 0 end
  return l.state == f
end
visible_loops = function(s)
  local out = {}
  for _, l in ipairs(s.loops or {}) do if loop_visible(s, l) then out[#out + 1] = l end end
  return out
end
local function all_tags(s)
  local seen, list = {}, {}
  for _, l in ipairs(s.loops or {}) do for _, t in ipairs(l.tags or {}) do if not seen[t] then seen[t] = true; list[#list + 1] = t end end end
  table.sort(list)
  return list
end
filter_text = function(s)
  return ("filter: tag %s · state %s"):format(s.loop_tag or "any", s.loop_state or "all")
end
local function cycle_tag(self)
  local s = self.state
  local tags, next_tag = all_tags(s), nil
  if not s.loop_tag then next_tag = tags[1]
  else for i, t in ipairs(tags) do if t == s.loop_tag then next_tag = tags[i + 1] end end end
  s.loop_tag, s.loop_at = next_tag, 1
end
local function cycle_state(self)
  local s = self.state
  local at = 1
  for i, f in ipairs(STATE_FILTERS) do if f == (s.loop_state or "all") then at = i end end
  s.loop_state, s.loop_at = STATE_FILTERS[at % #STATE_FILTERS + 1], 1
end

-- Runs and stats come from orb-loops (log, stats). The panes (sub-views) of the loops view: loops, runs, stats.
local GROUPS = { "tag", "loop", "agent", "schedule" }
local function load_pane(self)
  local s = self.state
  local tagarg = s.loop_tag and { "--tag", s.loop_tag } or {}
  if s.loop_pane == "runs" then
    local argv = { "log", "--json", "-n", "40" }
    for _, a in ipairs(tagarg) do argv[#argv + 1] = a end
    local ok, out = pcall(loops_call, argv)
    local runs = {}
    if ok then for line in out:gmatch("[^\n]+") do runs[#runs + 1] = rex.json.decode(line) end end
    s.runs = runs
  elseif s.loop_pane == "stats" then
    local argv = { "stats", "--json", "--by", s.loop_group or "tag" }
    for _, a in ipairs(tagarg) do argv[#argv + 1] = a end
    local ok, out = pcall(loops_call, argv)
    s.stats = ok and rex.json.decode(out) or {}
  end
end
local function cycle_pane(self)
  local s = self.state
  local order = { loops = "runs", runs = "stats", stats = "loops" }
  s.loop_pane = order[s.loop_pane or "loops"]
  load_pane(self)
end
local function cycle_group(self)
  local s = self.state
  local at = 1
  for i, g in ipairs(GROUPS) do if g == (s.loop_group or "tag") then at = i end end
  s.loop_group = GROUPS[at % #GROUPS + 1]
  load_pane(self)
end
local function dur(sec)
  if sec == nil then return "-" end
  if sec >= 3600 then return ("%dh%02dm"):format(sec / 3600, sec % 3600 / 60) end
  if sec >= 60 then return ("%dm%02ds"):format(sec / 60, sec % 60) end
  return sec .. "s"
end

-- The dialogs are real terminals: a floating pane over the tab (rex-float), started apart from the dashboard.
-- n makes a loop (the same screens as a new tab), g changes the tags of the loop that is chosen.
local function float(self, argv)
  local cmd = {}
  for _, a in ipairs(argv) do cmd[#cmd + 1] = "'" .. a:gsub("'", "'\\''") .. "'" end
  local ok = rex.exec({ "sh", "-c", "setsid -f rex-float " .. table.concat(cmd, " ") .. " >/dev/null 2>&1 </dev/null" }, { timeout = 5 })
  self.state.loop_msg = ok and ok.ok and "dialog opened over this tab" or "could not open a dialog (rex-float)"
end
local picker_bin = os.getenv("ORB_PICKER_BIN") or "agent-picker"

local function loops_selected(self)
  local list = visible_loops(self.state)
  local at = math.max(1, math.min(self.state.loop_at or 1, #list))
  return list[at], at, list
end
local function loops_message(self, text) self.state.loop_msg = text end
local function loops_act(self, what)
  local l = loops_selected(self)
  if not l then return end
  local ok, out = pcall(loops_call, { what, l.id })
  loops_message(self, ok and (what .. ": " .. (out ~= "" and out or l.id)) or ("failed: " .. tostring(out)))
  self.state.loops = loop_list()
end
local function loops_move(self, by)
  local _, at, list = loops_selected(self)
  if #list == 0 then return end
  self.state.loop_at = (at - 1 + by) % #list + 1
  self.state.confirm_rm = nil
end
local function loops_key(self, key)
  local s = self.state
  if key == "space" then
    local l = loops_selected(self)
    if l then loops_act(self, l.state == "active" and "pause" or "resume") end
  elseif key == "r" then loops_act(self, "run")
  elseif key == "t" then cycle_tag(self); load_pane(self)
  elseif key == "s" then cycle_state(self)
  elseif key == "v" then cycle_pane(self)
  elseif key == "b" then cycle_group(self)
  elseif key == "n" then float(self, { picker_bin, "--new-loop" })
  elseif key == "g" then
    local l = loops_selected(self)
    if l then float(self, { loops_bin, "tag-prompt", l.id }) end
  elseif key == "x" then
    local l = loops_selected(self)
    if not l then return end
    if s.confirm_rm == l.id then s.confirm_rm = nil; loops_act(self, "rm")
    else s.confirm_rm = l.id; loops_message(self, "press x again to delete " .. l.id) end
  end
end
local function draw_loops_view(self, frame)
  local s = self.state
  frame:fill()
  local pane = s.loop_pane or "loops"
  frame:print(3, 1, color.cpu("◆ "), bold("Loops"), dim("  " .. (pane == "loops" and "[loops]" or "loops") .. " " .. (pane == "runs" and "[runs]" or "runs") .. " " ..
    (pane == "stats" and "[stats by " .. (s.loop_group or "tag") .. "]" or "stats") .. "   " .. filter_text(s)))
  frame:print(3, 2, dim("v pane · t tag filter · s state filter · b group stats · n new loop · g tags · j/k · space pause · r run now · x delete ×2 · o back"))
  local row = 4
  if pane == "runs" then
    frame:print(3, row, dim(("%-13s %-20s %4s %-8s %4s %7s %7s %7s %8s"):format("STARTED", "LOOP", "RUN", "TRIGGER", "EXIT", "TOTAL", "CREATE", "AGENT", "ORB UP")))
    row = row + 1
    local runs = s.runs or {}
    if #runs == 0 then frame:print(3, row, dim("No runs yet.")) end
    for i = #runs, 1, -1 do
      local r = runs[i]
      if row >= frame.height - 2 then break end
      local paint = r.ok and color.load or hot
      frame:print(3, row, paint(r.ok and "● " or "✕ "), dim(("%-13s"):format(os.date("%d %b %H:%M", r.start or 0))), " ", ("%-20s"):format(clip(tostring(r.name or r.loop or "?"), 20)),
        dim((" %4d %-8s %4d %7s %7s %7s %8s %s"):format(r.run or 0, r.trigger or "", r.exit or 0, dur(r.total_s), dur(r.create_s), dur(r.agent_s), dur(r.orb_up_s),
          #(r.tags or {}) > 0 and ("[" .. table.concat(r.tags, ",") .. "]") or "")))
      row = row + 1
    end
  elseif pane == "stats" then
    frame:print(3, row, dim(("%-22s %5s %5s %7s %7s %7s %7s %7s %7s %7s"):format(string.upper(s.loop_group or "tag"), "RUNS", "OK%", "AVG", "P50", "P90", "MAX", "AGENT", "CREATE", "ORB-H")))
    row = row + 1
    local st = s.stats or {}
    if #st == 0 then frame:print(3, row, dim("No runs to compare yet.")) end
    for _, g in ipairs(st) do
      if row >= frame.height - 2 then break end
      local paint = g.ok_pct >= 90 and color.load or (g.ok_pct >= 50 and color.memory or hot)
      frame:print(3, row, paint("● "), bold(("%-22s"):format(clip(g.group or "?", 22))),
        dim((" %5d %4d%% %7s %7s %7s %7s %7s %7s %7.1f"):format(g.runs, g.ok_pct, dur(g.total_avg), dur(g.total_p50), dur(g.total_p90), dur(g.total_max), dur(g.agent_avg), dur(g.create_avg), g.orb_hours or 0)))
      row = row + 1
    end
  else
    local sel, at, list = loops_selected(self)
    if #list == 0 then frame:print(3, row, dim(#(s.loops or {}) == 0 and "No loops. Press n, or make one from a new tab: an agent, then \"on a schedule\"." or "No loop matches the filter (t, s).")) end
    for i, l in ipairs(list) do
      local paint, st, name, rest = loop_line(l, frame.width - 4)
      frame:print(3, row, paint(i == at and "▶ " or "● "), paint(st), " ", i == at and bold(name) or name, " ", rest)
      row = row + 1
    end
    if sel then
      row = row + 1
      local function line(k, v) frame:print(5, row, dim(("%-14s"):format(k)), clip(tostring(v), frame.width - 22)); row = row + 1 end
      line("id", sel.id); line("agent", sel.agent); line("task", sel.prompt)
      line("tags", #(sel.tags or {}) > 0 and table.concat(sel.tags, ", ") or "none (g adds)")
      line("orb lives", (sel.lifetime or "?") .. " after a good run, " .. (sel.fail_lifetime or "?") .. " after a failed one")
      line("ends", ("stop on %s%s%s"):format(sel.stop_on or "never", (sel.max_runs or 0) > 0 and (", " .. sel.max_runs .. " runs") or "",
        (sel.max_failures or 0) > 0 and (", " .. sel.max_failures .. " failures in a row") or ""))
      line("last orb", sel.last_orb or "-")
      if sel.end_reason then line("ended because", sel.end_reason) end
    end
  end
  if s.loop_msg then frame:print(3, frame.height - 2, s.loop_msg) end
end
local function toggle_loops(self)
  local s = self.state
  s.view = s.view == "loops" and nil or "loops"
  s.loop_msg, s.confirm_rm = nil, nil
  if s.view == "loops" then s.loops = loop_list(); load_pane(self) end
end

-- The two places for more detail, which open in the browser of the client: on a click, or the key.
local function draw_links(self, frame, y)
  local x, hits = 3, {}
  local s = self.state
  frame:print(x, y, dim("Open  "))
  x = x + 6
  for _, l in ipairs(LINKS) do
    local label = ("[%s] %s"):format(l.key, l.label)
    frame:print(x, y, color.cpu(label))
    hits[#hits + 1] = { y = y, x = x, w = #label, url = link_url(l) }
    x = x + #label + 3
  end
  if s.notice then frame:print(x, y, hot(clip(s.notice, math.max(4, frame.width - x - 1)))) end
  self.cache.links = hits
  return y + 2
end

local function open_link(self, url)
  local r, err = rex.exec({ "rex", "open", url }, { timeout = 10 })
  if r and r.ok then
    self.state.notice = nil
  else
    self.state.notice = "could not open " .. url
  end
end

local function open_key(self, key)
  if self.state.view == "permissions" then return end
  for _, l in ipairs(LINKS) do
    if l.key == key then return open_link(self, link_url(l)) end
  end
end

-- The Claude agents of the session, and what the machine does now. Waits (rex.call, rex.exec),
-- so not in a pcall.
function read_dashboard(self, all)
  local r = rex.exec({ "cat", "/proc/stat", "/proc/meminfo", "/proc/loadavg" }, { timeout = 5 })
  local h = r and r.ok and parse_host(r.stdout) or nil
  local s = self.state
  if h then
    h.cpu = cpu_percent((s.hostnow or {}).ticks, h.ticks)
    if h.cpu == nil then h.cpu = (s.hostnow or {}).cpu or 0 end
    local past = s.hostpast or { cpu = {} }
    s.hostpast = { cpu = add(past.cpu or {}, h.cpu) }
    s.hostnow, s.host_error = h, nil
  else
    s.host_error = "Can't read /proc here."
  end

  s.gc = gc_summary(all)
  s.loops = loop_list()

  local agents, own_window = {}, nil
  local sid = session_of(self)
  local listed = sid and rex.call("session.list_blocks", { session_id = sid })
  if listed then
    -- This session, and the sessions of the projects (the registry says which; none without one).
    local scan = { { sid = sid, blocks = listed.blocks or {} } }
    local reg = P and read_registry()
    if reg then
      for project, p in pairs(reg.projects) do
        local more = p.session and p.session ~= sid and rex.call("session.list_blocks", { session_id = p.session })
        if more then scan[#scan + 1] = { sid = p.session, blocks = more.blocks or {}, project = project } end
      end
    end
    local seen = 0
    for _, part in ipairs(scan) do
      for _, b in ipairs(part.blocks) do
        if b.block_id == self.id then own_window = b.window_id end
        if b.flavor == "com.superlogical.terminal.shell" and seen < 40 then
          seen = seen + 1
          local call = { session_id = part.sid, block_id = b.block_id }
          call.method, call.args = "program_status", {}
          local st = rex.call("block.method", call)
          if st and st.records and #st.records > 0 then
            call.method = "process"
            local p = rex.call("block.method", call)
            local a = claude_agent(st.records, p and p.foreground)
            if a then
              a.name, a.project = b.label or b.block_id, part.project
              agents[#agents + 1] = a
            end
          end
        end
      end
    end
    s.agents = sort_agents(agents)
    s.counts = agent_counts(s.agents)
    retitle(self, own_window, sid)
  end
end

rex.block_type{
  name = "dev.orbs.orbs",
  title = "Orbs",
  description = "Disposable NixOS machines (orbs) for agents to work in. Shows what each one uses, live. Its methods make, run commands in, and destroy them.",
  methods = methods,
  create = function(self)
    local r = rex.exec({ "hostname" }, { timeout = 5 })
    self.state.host = r and r.ok and r.stdout:match("^[^.%s]+") or "This machine"
    self:after(0, look)
    self:every(EVERY, look)
  end,
  keys = {
    j = function(self) if self.state.view == "loops" then loops_move(self, 1) elseif self.state.view == "permissions" then pick_orb(self, 1) else scroll(self, 1) end end,
    down = function(self) if self.state.view == "loops" then loops_move(self, 1) elseif self.state.view == "permissions" then pick_orb(self, 1) else scroll(self, 1) end end,
    k = function(self) if self.state.view == "loops" then loops_move(self, -1) elseif self.state.view == "permissions" then pick_orb(self, -1) else scroll(self, -1) end end,
    up = function(self) if self.state.view == "loops" then loops_move(self, -1) elseif self.state.view == "permissions" then pick_orb(self, -1) else scroll(self, -1) end end,
    p = function(self) if self.state.view == "loops" then self.state.view = nil end toggle_view(self) end,
    o = toggle_loops,
    r = function(self) if self.state.view == "loops" then loops_key(self, "r") end end,
    t = function(self) if self.state.view == "loops" then loops_key(self, "t") end end,
    s = function(self) if self.state.view == "loops" then loops_key(self, "s") end end,
    v = function(self) if self.state.view == "loops" then loops_key(self, "v") end end,
    b = function(self) if self.state.view == "loops" then loops_key(self, "b") end end,
    n = function(self) if self.state.view == "loops" then loops_key(self, "n") end end,
    g = function(self) if self.state.view == "loops" then loops_key(self, "g") end end,
    x = function(self) if self.state.view == "loops" then loops_key(self, "x") end end,
    a = function(self) open_key(self, "a") end,
    u = function(self) open_key(self, "u") end,
    escape = function(self) if self.state.view == "permissions" or self.state.view == "loops" then self.state.view = nil end end,
    tab = function(self) if self.state.view == "permissions" then change_field(self, 1) end end,
    ["shift+tab"] = function(self) if self.state.view == "permissions" then change_field(self, -1) end end,
    left = function(self) if self.state.view == "permissions" then next_value(self, -1) end end,
    h = function(self) if self.state.view == "permissions" then next_value(self, -1) end end,
    right = function(self) if self.state.view == "permissions" then next_value(self, 1) end end,
    l = function(self) if self.state.view == "permissions" then next_value(self, 1) end end,
    space = function(self) if self.state.view == "loops" then loops_key(self, "space") elseif self.state.view == "permissions" then activate(self) end end,
    enter = function(self) if self.state.view == "permissions" then activate(self) end end,
  },
  on = {
    mouse = function(self, e)
      if self.state.view == "permissions" then return mouse_permissions(self, e) end
      if e.kind == "press" and e.button == "left" then
        for _, h in ipairs(self.cache.links or {}) do
          if e.y == h.y and e.x >= h.x and e.x < h.x + h.w then return open_link(self, h.url) end
        end
        open_card(self, e)
      end
      if e.kind == "wheel" then scroll(self, e.dy) end
    end,
  },
  draw = function(self, frame)
    local s = self.state
    frame:fill()
    self.cache.cards = nil
    if s.error then
      frame:print(3, 2, hot("● "), s.error)
      return
    end
    if not s.orbs then return end
    if s.view == "permissions" then return draw_permissions(self, frame) end
    if s.view == "loops" then return draw_loops_view(self, frame) end
    self.cache.links = nil
    local top = 2
    local y = draw_server(frame, s, 2)
    y = draw_agents(frame, s, y)
    y = draw_gc(frame, s, y)
    y = draw_loops(frame, s, y)
    y = draw_links(self, frame, y)
    if s.pool then
      local base = y - 2
      draw_total(frame, s, base)
      local disk = s.pool.disk
      top = base + 8 + (disk and disk.limit > 0 and 1 or 0) + (disk and disk.warning ~= "" and 1 or 0)
    else
      top = y
    end
    local bars, text = week_line(s.week)
    if bars and s.pool then
      frame:print(3, top - 1, dim(("%-9s"):format("7 days")), color.cpu(bars), dim("  " .. text))
      top = top + 1
    end
    if #s.orbs == 0 then
      frame:print(3, top, dim("No orbs yet. A new tab in this session makes one."))
      return
    end
    local n, width = columns(frame.width, #s.orbs)
    local rows = math.max(1, math.floor((frame.height - top + 2) / CARD))
    local most = math.max(0, math.ceil(#s.orbs / n) - rows)
    local skip = math.min(s.scroll or 0, most)
    self.cache.cards = { top = top, columns = n, width = width, most = most }
    for i = 1, math.min(rows * n, #s.orbs - skip * n) do
      local o = s.orbs[skip * n + i]
      local x, y = 3 + ((i - 1) % n) * (width + 2), top + math.floor((i - 1) / n) * CARD
      draw_card(frame, x, y, width, o, s.pool and (s.pool.machines or {})[o.name], (s.past or {})[o.name], s.pool)
    end
    if most > 0 then frame:print_right(2, dim(("%d of %d  "):format(math.min((skip + rows) * n, #s.orbs), #s.orbs))) end
  end,
}

-- For rex/block_test.lua only: the test sets this global before it loads the file.
if rawget(_G, "ORBS_BLOCK_TEST") then
  ORBS_BLOCK_TEST.helpers = {
    parse_host = parse_host, cpu_percent = cpu_percent, gc_status = gc_status, gc_summary = gc_summary,
    claude_agent = claude_agent, sort_agents = sort_agents, agent_counts = agent_counts,
    headline = headline, tab_title = tab_title, retitle = retitle, link_url = link_url, LINKS = LINKS, read_dashboard = read_dashboard,
  }
end
