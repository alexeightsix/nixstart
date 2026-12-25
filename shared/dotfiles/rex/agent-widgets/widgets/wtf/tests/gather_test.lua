-- Tests for bin/wtf-gather, with fake claude and gh commands
-- (tests/fake-claude.sh, tests/fake-gh.sh), so nothing leaves the machine.
--   rex do widgets/wtf/tests/gather_test.lua root="$PWD"
package.path = rex.args.root .. "/?.lua;" .. package.path
local t = require("tests.lib.t")

local W = rex.args.root .. "/widgets/wtf"
local GATHER = W .. "/bin/wtf-gather"

local function sh(cmd)
  local r = rex.exec({ "sh", "-c", cmd })
  return r.code, (r.stdout or ""):gsub("%s+$", ""), r.stderr or ""
end

local _, TMP = sh("mktemp -d")
local runs = 0

-- Run the gatherer in a fresh fake world. env: extra VAR=value strings.
local function gather(args, env, config)
  runs = runs + 1
  local dir = TMP .. "/" .. runs
  sh("mkdir -p '" .. dir .. "/fake' '" .. dir .. "/cache'")
  if config then
    local f = assert(io.open(dir .. "/cache/config.json", "w"))
    f:write(rex.json.encode(config))
    f:close()
  end
  local argv = { "env", "FAKE_DIR=" .. dir .. "/fake", "WTF_CLAUDE=" .. W .. "/tests/fake-claude.sh", "WTF_GH=" .. W .. "/tests/fake-gh.sh" }
  for _, e in ipairs(env or {}) do argv[#argv + 1] = e end
  argv[#argv + 1] = GATHER
  for _, a in ipairs(args) do argv[#argv + 1] = (a:gsub("^CACHE$", dir .. "/cache")) end
  local r = rex.exec(argv)
  return dir, r
end

local function json(path)
  local f = io.open(path)
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return rex.json.decode(s)
end

local function read(path)
  local f = io.open(path)
  if not f then return "" end
  local s = f:read("*a")
  f:close()
  return s
end

-- Each claude run's argv, as a list of lists.
local function claude_runs(dir)
  local out, cur = {}, {}
  for line in read(dir .. "/fake/claude.argv"):gmatch("[^\n]*\n") do
    line = line:sub(1, -2)
    if line == "--" then out[#out + 1] = cur cur = {} else cur[#cur + 1] = line end
  end
  return out
end

local function has(list, v)
  for _, x in ipairs(list) do if x == v then return true end end
  return false
end

-- Arguments after flag, up to the next --flag.
local function after(list, flag)
  local out, on = {}, false
  for _, x in ipairs(list) do
    if x == flag then on = true
    elseif on and x:sub(1, 2) == "--" then on = false
    elseif on then out[#out + 1] = x end
  end
  return out
end

print("wtf gatherer")

t.test("list merges the pages, drops duplicates and trashed tickets, and keeps me", function()
  local dir, r = gather({ "list", "CACHE" })
  t.eq(r.code, 0, r.stderr)
  local l = json(dir .. "/cache/tickets.json")
  local ids = {}
  for i, x in ipairs(l.tickets) do ids[i] = x.identifier end
  t.eq(ids, { "ACME-3", "ACME-2", "ACME-1" }, "newest first, no duplicates, no trashed")
  t.eq(l.me, { id = "u-1", name = "Sam Rivera" })
  local st = json(dir .. "/cache/status/list.json")
  t.eq({ st.state, st.message }, { "done", "3 tickets" })
  t.ok(st.finished, "finished is set")
  t.eq(read(dir .. "/cache/.gitignore"), "*\n")
  t.eq(json(dir .. "/cache/connectors.json").Linear.status, "connected")
end)

t.test("every headless run is read-only", function()
  local dir = gather({ "ticket", "CACHE", "ACME-7" }, nil, { github = { repos = { "acme/shop" } } })
  local list = gather({ "list", "CACHE" })
  local all = {}
  for _, d in ipairs({ dir, list }) do
    for _, run in ipairs(claude_runs(d)) do all[#all + 1] = run end
  end
  t.ok(#all >= 4, "list, Linear, Fathom and brief runs: " .. #all)
  for _, run in ipairs(all) do
    t.ok(has(run, "--permission-mode") and after(run, "--permission-mode")[1] == "dontAsk", "dontAsk")
    t.eq(after(run, "--tools"), { "" }, "no built-in tools")
    for _, tool in ipairs(after(run, "--allowedTools")) do
      local name = tool:match("__([^_].*)$") or tool
      t.ok(not name:lower():match("create") and not name:lower():match("update") and not name:lower():match("delete")
        and not name:lower():match("post") and not name:lower():match("merge") and not name:lower():match("comment")
        and not name:lower():match("submit") and not name:lower():match("rerun") and not name:lower():match("retry"),
        "allowed tool is read-only: " .. tool)
    end
    t.ok(has(run, "--no-session-persistence"), "no saved session")
  end
  -- gh is only asked to read.
  for line in read(dir .. "/fake/gh.argv"):gmatch("[^\n]+") do
    local ok = line == "auth status" or line:match("^pr view ") or line:match("^pr list ") or line:match("^search ") or line:match("^api repos/")
    t.ok(ok and not line:match("%-X") and not line:match("%-%-method"), "gh call is a read: " .. line)
  end
end)

t.test("ticket writes ticket, github, meetings and the brief", function()
  local dir, r = gather({ "ticket", "CACHE", "acme-7" }, nil, { github = { repos = { "acme/shop" } }, models = { brief = "opus" } })
  t.eq(r.code, 0, r.stderr)
  local c = dir .. "/cache/ACME-7/"
  local tk = json(c .. "ticket.json")
  t.eq(tk.issue.identifier, "ACME-7")
  t.eq(tk.activity.timeline[1].description, "created")
  local gh = json(c .. "github.json")
  t.eq(#gh.prs, 1, "the PR found three ways is listed once")
  t.eq({ gh.prs[1].number, gh.prs[1].repo, gh.prs[1].commits[1].oid }, { 12, "acme/shop", "abcdef1" })
  t.eq(gh.prs[1].checks[1], { name = "build", status = "SUCCESS", url = "u" })
  t.eq(gh.prs[1].review_comments[1].body, "why?")
  t.eq(gh.commits[1].message, "ACME-7: fix")
  t.eq(gh.branch, "sam/acme-7")
  local m = json(c .. "meetings.json")
  t.eq(m.meetings[1].title, "Standup")
  t.ok(m.fetched_at, "meetings are timestamped")
  t.contains(read(c .. "brief.md"), "## What it is")
  t.eq(json(c .. "brief.json").model, "opus")
  local st = json(dir .. "/cache/status/ticket-ACME-7.json")
  t.eq(st.state, "done")
  local states = {}
  for _, s in ipairs(st.steps) do states[#states + 1] = s.name .. "=" .. s.state end
  t.eq(states, { "linear=done", "github=done", "fathom=done", "brief=done" })
  -- The fetch runs use the fetch model and the brief the brief model.
  local models = {}
  for _, run in ipairs(claude_runs(dir)) do models[#models + 1] = after(run, "--model")[1] end
  t.eq(models, { "haiku", "haiku", "opus" })
end)

t.test("fathom = false skips the meeting search", function()
  local dir = gather({ "ticket", "CACHE", "ACME-7" }, nil, { fathom = false })
  t.eq(json(dir .. "/cache/ACME-7/meetings.json").off, true)
  t.eq(#claude_runs(dir), 2, "Linear and the brief only")
end)

t.test("a disconnected Linear says which connector and how to connect it", function()
  local dir, r = gather({ "list", "CACHE" }, { "FAKE_LINEAR=needs-auth" })
  t.ok(r.code ~= 0, "list fails")
  local st = json(dir .. "/cache/status/list.json")
  t.eq(st.state, "error")
  t.contains(st.message, "claude.ai Linear isn't connected (needs-auth)")
  t.contains(st.message, "Settings > Connectors")
  t.eq(json(dir .. "/cache/connectors.json").Linear.status, "needs-auth")
  t.eq(#claude_runs(dir), 1, "needs-auth is not retried")
end)

t.test("a disconnected Fathom leaves the other sources working", function()
  local dir, r = gather({ "ticket", "CACHE", "ACME-7" }, { "FAKE_FATHOM=failed" })
  t.eq(r.code, 0, r.stderr)
  local m = json(dir .. "/cache/ACME-7/meetings.json")
  t.contains(m.error, "claude.ai Fathom isn't connected (failed)")
  t.ok(json(dir .. "/cache/ACME-7/ticket.json"), "the ticket is there")
  t.contains(read(dir .. "/cache/ACME-7/brief.md"), "What it is")
  t.eq(json(dir .. "/cache/status/ticket-ACME-7.json").state, "done")
end)

t.test("a run that calls no tools is tried again", function()
  local dir, r = gather({ "list", "CACHE" }, { "FAKE_NOTOOLS=2" })
  t.eq(r.code, 0, r.stderr)
  t.eq(#json(dir .. "/cache/tickets.json").tickets, 3)
  t.eq(#claude_runs(dir), 3)
  t.contains(read(dir .. "/cache/logs/list.log"), "made no tool calls")
end)

t.test("pending connectors are retried, then reported", function()
  local dir = gather({ "list", "CACHE" }, { "FAKE_LINEAR=pending" })
  t.eq(#claude_runs(dir), 4, "four tries")
  t.contains(json(dir .. "/cache/status/list.json").message, "isn't connected (pending)")
end)

t.test("bad arguments are refused", function()
  local _, r = gather({ "ticket", "CACHE", "not a ticket" })
  t.eq(r.code, 2)
  t.contains(r.stderr, "isn't a ticket ID")
  _, r = gather({ "frobnicate", "CACHE" })
  t.eq(r.code, 2)
end)

t.test("overview collects recent commits and PRs from the known repos", function()
  local dir, r = gather({ "overview", "CACHE" }, nil, { github = { repos = { "acme/shop" } } })
  t.eq(r.code, 0, r.stderr)
  local ov = json(dir .. "/cache/overview.json")
  t.eq(ov.repos, { "acme/shop" })
  t.eq(ov.commits[1].message, "Recent work")
  t.eq(ov.prs[1].author, "samr")
  t.eq(json(dir .. "/cache/status/overview.json").state, "done")
end)

t.test("retries share one source's budget instead of each getting all of it", function()
  -- Every run costs $0.80 and makes no tool calls, so it would retry 4 times.
  local dir = gather({ "list", "CACHE" }, { "FAKE_NOTOOLS=9", "FAKE_COST=0.8" }, { max_budget_usd = 2 })
  local budgets = {}
  for _, run in ipairs(claude_runs(dir)) do budgets[#budgets + 1] = after(run, "--max-budget-usd")[1] end
  t.eq(budgets, { "2", "1.2000", "0.4000" }, "each try gets what is left; none once it is spent")
  t.contains(read(dir .. "/cache/logs/list.log"), "budget of $2 for this source is spent")
end)

t.test("Linear runs also deny every write tool by name and by verb", function()
  local dir = gather({ "ticket", "CACHE", "ACME-7" })
  local runs = claude_runs(dir)
  local linear, fathom = runs[1], runs[2]
  local denied = after(linear, "--disallowedTools")
  for _, name in ipairs({ "CreateIssue", "UpdateIssue", "DeleteComment", "PostComment", "MergePullRequest", "BulkUpdateIssue", "SetReminder", "SubmitPullRequestReview" }) do
    t.ok(has(denied, "mcp__claude_ai_Linear__" .. name), name .. " is denied")
  end
  t.ok(has(denied, "mcp__claude_ai_Linear__Create*") and has(denied, "mcp__claude_ai_Linear__Update*"), "verb patterns are passed unglobbed")
  t.ok(has(denied, "mcp__claude_ai_Fathom"), "the Linear run can't use Fathom")
  for _, a in ipairs(after(linear, "--allowedTools")) do t.ok(not has(denied, a), "allowed and denied overlap: " .. a) end
  t.ok(has(after(fathom, "--disallowedTools"), "mcp__claude_ai_Linear"), "the Fathom run can't use Linear")
end)

t.test("write keeps the old file when the new content is empty or invalid", function()
  local d = TMP .. "/write"
  sh("mkdir -p '" .. d .. "' && echo '{\"a\":1}' >'" .. d .. "/x.json' && echo 'old' >'" .. d .. "/x.md'")
  local lib = W .. "/bin/wtf-lib.sh"
  local function w(input, file)
    local code = sh("cd '" .. d .. "' && log=log; . '" .. lib .. "'; " .. input .. " | write " .. file)
    return code
  end
  t.ok(w("jq -n 'error(\"boom\")' 2>/dev/null", "x.json") ~= 0, "a failed jq is refused")
  t.eq(read(d .. "/x.json"), "{\"a\":1}\n", "the old JSON is kept")
  t.ok(w("printf '{\"cut'", "x.json") ~= 0, "half a JSON is refused")
  t.eq(read(d .. "/x.json"), "{\"a\":1}\n")
  t.ok(w("printf ''", "x.md") ~= 0, "empty markdown is refused")
  t.eq(read(d .. "/x.md"), "old\n")
  t.eq(w("echo '{\"b\":2}'", "x.json"), 0, "good JSON is written")
  t.eq(read(d .. "/x.json"), "{\"b\":2}\n")
  t.contains(read(d .. "/log"), "kept the old file")
  local _, left = sh("cd '" .. d .. "' && ls")
  t.ok(not left:find("tmp", 1, true), "no temp files are left: " .. left)
end)

t.test("gh that isn't signed in says so on the GitHub tab and the overview", function()
  local dir = gather({ "ticket", "CACHE", "ACME-7" }, { "FAKE_GH_AUTH=fail" }, { github = { repos = { "acme/shop" } } })
  local gh = json(dir .. "/cache/ACME-7/github.json")
  t.contains(gh.error, "isn't signed in")
  t.contains(gh.error, "gh auth login")
  local calls = read(dir .. "/fake/gh.argv")
  t.eq(calls, "auth status\n", "nothing else is asked of gh")
  local odir = gather({ "overview", "CACHE" }, { "FAKE_GH_AUTH=fail" }, { github = { repos = { "acme/shop" } } })
  t.contains(json(odir .. "/cache/overview.json").github_error, "isn't signed in")
end)

t.test("ticket IDs with newlines or extra parts are refused", function()
  for _, bad in ipairs({ "ACME-1\nX", "ACME-1\n", "ACME-1-2", "1ACME-2", "-12", "ACME-", "AC ME-1" }) do
    local _, r = gather({ "ticket", "CACHE", bad })
    t.eq(r.code, 2, string.format("%q is refused", bad))
  end
  local _, r = gather({ "ticket", "CACHE", "a1-22" })
  t.eq(r.code, 0, "a1-22 is fine: " .. tostring(r.stderr))
end)

t.test("connector status updates from parallel gathers both land", function()
  local d = TMP .. "/locks"
  sh("mkdir -p '" .. d .. "/cache'")
  sh("cd '" .. d .. "' && cat >run.sh <<'X'\n. '" .. W .. "/bin/wtf-lib.sh'\ncache=cache\n" ..
     "save_connector() { f=\"$cache/connectors.json\"; ( command -v flock >/dev/null 2>&1 && flock -w 10 9; [ -s \"$f\" ] || echo '{}' >\"$f\"; v=$(cat \"$f\"); sleep 0.2; echo \"$v\" | jq --arg n \"$1\" '.[$n] = 1' | write \"$f\" ) 9>\"$cache/.connectors.lock\"; }\nX")
  -- The same function as the gatherer's, with a sleep inside the lock to force overlap.
  local src = read(GATHER)
  t.ok(src:find("flock -w 10 9", 1, true) and src:find('9>"$cache/.connectors.lock"', 1, true), "the gatherer locks connectors.json")
  sh("cd '" .. d .. "' && (sh -c '. ./run.sh; save_connector Linear' & sh -c '. ./run.sh; save_connector Fathom' & wait)")
  local c = json(d .. "/cache/connectors.json")
  t.ok(c.Linear and c.Fathom, "both updates are there: " .. read(d .. "/cache/connectors.json"))
end)

sh("rm -rf '" .. TMP .. "'")
return t.finish()
