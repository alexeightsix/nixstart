-- Integration tests: real Compose logs blocks on a Rex server.
--   rex do -s SESSION widgets/composelogs/tests/block_test.lua root="$PWD"
-- scripts/test.sh runs this against a throwaway server.
--
-- Without Docker, only the parts that don't need it run. With Docker, it
-- starts one tiny labelled container of its own (named aw-composelogs-test-*,
-- from an image that is already present) and removes only that container.
package.path = rex.args.root .. "/?.lua;" .. package.path
local t = require("tests.lib.t")

local FLAVOR = "com.agentwidgets.composelogs.composelogs"
local CREATOR = "com.agentwidgets.composelogs"

local windows = {}
local function new_block(options, cols, rows)
  local w, err = rex.session.new_window{ focus = false, layout = rex.layout.block{ flavor = FLAVOR, options = options } }
  assert(w, err)
  windows[#windows + 1] = w.window_id
  local b = assert(rex.block(w.block_ids[1]))
  b:resize{ columns = cols or 90, rows = rows or 16 }
  return b
end

local function screen_with(b, text, timeout)
  local deadline = os.time() + (timeout or 5)
  local content
  repeat
    content = b:format{}.content
    if content:find(text, 1, true) then return content end
    rex.sleep(0.1)
  until os.time() > deadline
  error("screen never showed " .. string.format("%q", text) .. ":\n" .. content, 2)
end

local function call(b, method, args)
  local r, err = b:call(method, args or {})
  if r == nil and err then error(err, 2) end
  return r
end

local function key(b, ...)
  local parts = {}
  for i, k in ipairs({ ... }) do parts[i] = { key = k } end
  b:input{ parts = parts }
end

-- Poll fn until it returns a true value.
local function eventually(fn, timeout, what)
  local deadline = os.time() + (timeout or 10)
  repeat
    local v = fn()
    if v then return v end
    rex.sleep(0.2)
  until os.time() > deadline
  error("timed out waiting for " .. (what or "a condition"), 2)
end

local tmp = os.getenv("TMPDIR") or "/tmp"
local scratch = tmp .. "/aw-composelogs-test-" .. tostring(os.time()) .. "-" .. tostring(math.random(1e6))
rex.exec{ "mkdir", "-p", scratch .. "/empty", scratch .. "/broken", scratch .. "/proj" }
local function write(path, text)
  local f = assert(io.open(path, "w"))
  f:write(text)
  f:close()
end

print("composelogs block")

t.test("block type is registered with its methods and events", function()
  local types = assert(rex.call("block_creator.list", { session_id = rex.session_id }))
  local found
  for _, c in ipairs(types.creators or {}) do
    if c.name == CREATOR then found = c end
  end
  t.ok(found, "creator " .. CREATOR .. " is listed")
  local text = rex.json.encode(found)
  for _, m in ipairs({ "get", "tail", "set_filter", "pause", "resume", "clear_logs", "toggle_service", "set_timestamps", "rescan" }) do
    t.contains(text, '"' .. m .. '"', "method " .. m)
  end
  for _, e in ipairs({ "service_exited", "service_restarted", "error_logged", "status_changed" }) do
    t.contains(text, e, "event " .. e)
  end
  t.contains(text, "never starts or stops containers", "description says it is read-only")
end)

t.test("with no compose file it explains where it looked and waits for settings", function()
  local b = new_block({ dir = scratch .. "/empty" }, 100, 18)
  local s = screen_with(b, "needs settings")
  t.contains(s, "Nothing to follow: no compose file in " .. scratch .. "/empty")
  t.contains(s, "compose.yaml, compose.yml, docker-compose.yml, docker-compose.yaml")
  t.contains(s, '"flavor": "com.agentwidgets.composelogs.composelogs"')
  t.contains(s, '"containers"')
  local g = call(b, "get")
  t.contains(g.problem, "\nin " .. scratch .. "/empty")
  t.eq(g.lines, 0)
end)

t.test("with no options at all it asks for dir, compose, project or containers", function()
  local b = new_block({}, 100, 18)
  local s = screen_with(b, "needs settings")
  t.contains(s, "no dir, compose, project or containers option was given")
end)

t.test("a compose file it can't read is reported, not guessed at", function()
  write(scratch .. "/broken/compose.yaml", "- just\n- a list\n")
  local b = new_block({ dir = scratch .. "/broken" }, 100, 18)
  local s = screen_with(b, "needs settings", 15)
  t.contains(s, "compose.yaml can't be read")
end)

t.test("rescan picks up a compose file created later", function()
  local dir = scratch .. "/proj"
  local b = new_block({ dir = dir }, 100, 18)
  screen_with(b, "needs settings")
  write(dir .. "/compose.yaml", "name: awclnothing\nservices:\n  web:\n    image: nginx\n  db:\n    image: postgres\n")
  call(b, "rescan")
  local s = screen_with(b, "awclnothing", 15)
  t.not_contains(s, "needs settings")
  local g = eventually(function()
    local g = call(b, "get")
    return g.status ~= "resolving" and g.status ~= "starting" and g or nil
  end, 15, "the first poll")
  t.eq(g.project, "awclnothing")
  t.eq(g.compose_file, dir .. "/compose.yaml")
  t.eq(g.path, nil, "path is only a compose file it was given")
  local names = {}
  for i, s2 in ipairs(g.services) do names[i] = s2.name end
  table.sort(names)
  t.eq(names, { "db", "web" })
  if g.status == "docker" then
    print("        (docker unavailable: " .. tostring(g.docker_error) .. ")")
  else
    t.eq(g.status, "not running")
    screen_with(b, "isn't running")
  end
end)

t.test("keys and view methods work before any lines arrive", function()
  local b = new_block({ project = "awclnothing" })
  screen_with(b, "awclnothing", 10)
  key(b, "t")
  eventually(function() return call(b, "get").timestamps == true end, 3, "t toggles timestamps")
  key(b, "space")
  screen_with(b, "paused")
  call(b, "resume")
  t.eq(call(b, "get").paused, false)
  t.eq(call(b, "pause"), { paused = true })
  t.eq(call(b, "set_timestamps", { on = false }), { timestamps = false })
  t.eq(call(b, "clear_logs"), { removed = 0 })
  local _, err = b:call("tail", { service = "nope" })
  t.contains(tostring(err), 'no service "nope"')
end)

-- Docker-backed tests -------------------------------------------------------

local function docker_ok()
  local r = rex.exec({ "docker", "info", "--format", "{{.ServerVersion}}" })
  return r and r.ok
end

local function pick_image()
  for _, img in ipairs({ "busybox:latest", "alpine:latest", "valkey/valkey:9.1.3", "axllent/mailpit:v1.35.1", "postgres:16" }) do
    local r = rex.exec({ "docker", "image", "inspect", "--format", "{{.Id}}", img })
    if r and r.ok then return img end
  end
end

-- AGENTWIDGETS_BARE_PATH=1 gives the server the bare PATH of a Rex systemd
-- service, without docker: the plugin must find it by absolute path anyway.
local have_docker = docker_ok()
t.test("docker is found by absolute path, or the pane says it can't be found", function()
  local b = new_block({ project = "awclnothing" })
  local g = eventually(function()
    local g = call(b, "get")
    return g.status ~= "resolving" and g.status ~= "starting" and g or nil
  end, 15, "the first poll")
  if have_docker then
    t.eq(type(g.docker), "string", "docker found")
    t.eq(g.docker:sub(1, 1), "/", "by absolute path")
    t.eq(g.docker:match("[^/]+$"), "docker")
    t.eq(g.status, "not running", "docker ps ran")
    t.not_contains(tostring(g.docker_error), "isn't on the Rex server's PATH")
  else
    t.eq(g.docker, nil)
    t.eq(g.status, "docker")
    t.contains(g.docker_error, "docker isn't on the Rex server's PATH or in the usual places")
    screen_with(b, "docker unavailable")
  end
end)

local image = have_docker and pick_image()
if not image then
  print("  skip  docker tests (no docker, or no small image present)")
else
  local suffix = tostring(os.time()) .. tostring(math.random(1000, 9999))
  local project = "awcltest" .. suffix
  local name = "aw-composelogs-test-" .. suffix
  local script = [[
trap 'exit 0' TERM
echo "plain hello from the test container"
printf "LONG-START"; head -c 40000 /dev/zero | tr '\0' x; echo " LONG-END"
i=0
while true; do
  i=$((i+1))
  echo "{\"level\":\"info\",\"msg\":\"tick\",\"n\":$i}"
  if [ $((i % 3)) -eq 0 ]; then echo "ERROR tick $i went wrong" >&2; fi
  sleep 0.4
done
]]
  local function docker(...)
    local r, err = rex.exec({ "docker", ... })
    assert(r, err)
    return r
  end
  local run = docker("run", "-d", "--name", name, "--label", "com.docker.compose.project=" .. project,
    "--label", "com.docker.compose.service=ticker", "--entrypoint", "sh", image, "-c", script)
  t.ok(run.ok, "started the test container: " .. tostring(run.stderr))

  local b = new_block({ project = project, tail = 50 }, 100, 14)

  t.test("the first poll doesn't announce status_changed", function()
    local ev = rex.wait("block_event", function(e)
      return e.block_id == b.id and e.name == "status_changed"
    end, 5)
    t.eq(ev, nil)
    screen_with(b, "1 running", 10)
  end)

  t.test("a line over 16 KB stays one entry, not a docker error", function()
    local r = eventually(function()
      local x = call(b, "tail", { grep = "LONG-END", lines = 5, timestamps = false })
      return x.count > 0 and x or nil
    end, 15, "the long line")
    t.eq(r.count, 1)
    t.contains(r.text, "ticker | LONG-START")
    t.ok(#r.text > 40000, "the whole line is there: " .. #r.text)
    t.eq(call(b, "get").docker_error, nil)
  end)

  t.test("follows a project's containers: status, colors and JSON on one line", function()
    screen_with(b, "INFO tick n=", 20)
    local s = screen_with(b, "went wrong", 10)
    t.contains(s, "1 running")
    t.contains(s, "ticker | ")
    t.contains(call(b, "tail", { grep = "plain hello", lines = 1 }).text, "plain hello from the test container")
    local html = b:format{ format = "html" }.content
    t.contains(html, "ERROR", "error lines are shown")
    local g = call(b, "get")
    t.eq(g.mode, "project")
    t.eq(g.services[1].name, "ticker")
    t.eq(g.services[1].status, "running")
  end)

  t.test("tail returns plain text, filtered", function()
    local r = call(b, "tail", { lines = 5, timestamps = false })
    t.ok(r.count >= 1)
    t.contains(r.text, "ticker | ")
    local e = call(b, "tail", { grep = "went wrong", lines = 2 })
    t.contains(e.text, "ERROR tick")
    t.eq(call(b, "tail", { grep = "/^nomatch$/" }).count, 0)
  end)

  t.test("filters change the screen", function()
    call(b, "set_filter", { search = "went wrong" })
    local s = screen_with(b, "search went wrong")
    t.not_contains(s, "INFO tick")
    call(b, "set_filter", { search = "" })
    call(b, "toggle_service", { index = 1 })
    screen_with(b, "No lines match the filter")
    key(b, "0")
    screen_with(b, "INFO tick")
  end)

  t.test("error lines raise a throttled error_logged event", function()
    local ev = rex.wait("block_event", function(e)
      return e.block_id == b.id and e.creator_name == CREATOR and e.name == "error_logged"
    end, 15)
    t.ok(ev, "error_logged arrived")
    t.eq(ev.payload.service, "ticker")
    t.contains(ev.payload.text, "went wrong")
  end)

  t.test("a stopped container shows as exited and fires service_exited", function()
    docker("stop", "-t", "2", name)
    local ev = rex.wait("block_event", function(e)
      return e.block_id == b.id and e.name == "service_exited"
    end, 20)
    t.ok(ev, "service_exited arrived")
    t.eq(ev.payload.service, "ticker")
    screen_with(b, "1 exited", 10)
  end)

  t.test("a restarted container is followed again without repeating lines", function()
    local before = call(b, "tail", { lines = 2000, timestamps = true }).text
    local _, hellos_before = before:gsub("plain hello", "")
    docker("start", name)
    local ev = rex.wait("block_event", function(e)
      return e.block_id == b.id and e.name == "service_restarted"
    end, 20)
    t.ok(ev, "service_restarted arrived")
    t.eq(ev.payload.recreated, false)
    eventually(function()
      local txt = call(b, "tail", { lines = 2000 }).text
      local _, n = txt:gsub("plain hello", "")
      return n == hellos_before + 1
    end, 15, "exactly one new hello after the restart")
    screen_with(b, "1 running", 10)
  end)

  t.test("draw stays fast with a full buffer", function()
    local b2 = new_block({ project = project, tail = 2000, max_lines = 2000 }, 120, 40)
    screen_with(b2, "ticker | ", 20)
    local t0 = os.clock()
    for _ = 1, 5 do b2:format{} end
    t.ok(os.clock() - t0 < 2, "format is quick")
    t.ok(call(b2, "get").lines > 0)
  end)

  t.test("docker logs failing while the container runs is not a restart, and backs off", function()
    local quiet = name .. "-nolog"
    local qproject = project .. "nolog"
    local qr = docker("run", "-d", "--name", quiet, "--log-driver", "none", "--label", "com.docker.compose.project=" .. qproject,
      "--label", "com.docker.compose.service=quiet", "--entrypoint", "sh", image, "-c", "trap 'exit 0' TERM; while true; do sleep 1; done")
    t.ok(qr.ok, "started the no-log container: " .. tostring(qr.stderr))
    local bq = new_block({ project = qproject, poll = 1 })
    screen_with(bq, "1 running", 15)
    local ev = rex.wait("block_event", function(e)
      return e.block_id == bq.id and e.name == "service_restarted"
    end, 8)
    docker("rm", "-f", quiet)
    t.eq(ev, nil, "no service_restarted while it just runs")
  end)

  docker("rm", "-f", name)

  t.test("when the container is removed the project shows as not running", function()
    local s = screen_with(b, "not running", 20)
    t.contains(s, "ticker |", "the scrollback is kept")
    local b3 = new_block({ project = project })
    screen_with(b3, "isn't running. Waiting for it to start", 15)
  end)
end

for _, w in ipairs(windows) do rex.session.close_window{ window_id = w } end
rex.exec{ "rm", "-rf", scratch }

return t.finish()
