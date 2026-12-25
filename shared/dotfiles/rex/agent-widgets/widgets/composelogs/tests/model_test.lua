-- Unit tests for the Compose logs model. No Docker, no server state.
--   rex do widgets/composelogs/tests/model_test.lua root="$PWD"
package.path = rex.args.root .. "/?.lua;" .. package.path
local t = require("tests.lib.t")
local m = require("widgets.composelogs.model")
local decode = rex.json.decode

print("composelogs model")

local function fs(files)
  local set = {}
  for _, f in ipairs(files) do set[f] = true end
  return { exists = function(p) return set[p] == true end }
end

-- target -------------------------------------------------------------------

t.test("target finds compose files next to widgets.json, in Compose's order", function()
  local tg = m.target({ dir = "/p" }, fs({ "/p/docker-compose.yml", "/p/compose.yaml" }))
  t.eq(tg, { mode = "compose", file = "/p/compose.yaml", dir = "/p", explicit = false })
  tg = m.target({ dir = "/p/" }, fs({ "/p/docker-compose.yaml" }))
  t.eq(tg.file, "/p/docker-compose.yaml")
end)

t.test("target resolves an explicit compose path against dir", function()
  local tg = m.target({ dir = "/p", compose = "deploy/stack.yml" }, fs({ "/p/deploy/stack.yml" }))
  t.eq(tg, { mode = "compose", file = "/p/deploy/stack.yml", dir = "/p/deploy", explicit = true })
  t.eq(m.target({ compose = "/abs/c.yml" }, fs({ "/abs/c.yml" })).file, "/abs/c.yml")
end)

t.test("target prefers containers, then project, over compose files", function()
  local f = fs({ "/p/compose.yaml" })
  t.eq(m.target({ dir = "/p", containers = { "/web", " db " } }, f), { mode = "containers", containers = { "web", "db" } })
  t.eq(m.target({ dir = "/p", project = "My App" }, f), { mode = "project", project = "myapp", dir = "/p" })
end)

t.test("target explains what it looked for when nothing is found", function()
  local tg, p = m.target({ dir = "/p" }, fs({}))
  t.eq(tg, nil)
  t.eq(p.looked_in, "/p")
  t.eq(p.looked_for, m.COMPOSE_NAMES)
  t.contains(p.reason, "no compose file in /p")
  local _, p2 = m.target({}, fs({}))
  t.contains(p2.reason, "no dir, compose, project or containers")
  local _, p3 = m.target({ dir = "/p", compose = "x.yml" }, fs({}))
  t.contains(p3.reason, "/p/x.yml doesn't exist")
  local _, p4 = m.target({ compose = "x.yml" }, fs({}))
  t.contains(p4.reason, "relative")
  t.eq(select(1, m.target({ containers = { "" } }, fs({}))), nil, "empty container names don't count")
end)

t.test("help lines show where it looked and an example widgets.json entry", function()
  local text = table.concat(m.help_lines({ reason = "no compose file in /p", looked_in = "/p", looked_for = m.COMPOSE_NAMES, detail = "yaml: line 3" }), "\n")
  t.contains(text, "Nothing to follow: no compose file in /p.")
  t.contains(text, "Looked for compose.yaml, compose.yml, docker-compose.yml, docker-compose.yaml\nin /p")
  t.contains(text, '"flavor": "com.agentwidgets.composelogs.composelogs"')
  t.contains(text, '"file": "docker-compose.yml"')
  t.contains(text, '"project"')
  t.contains(text, '"containers"')
  t.contains(text, "yaml: line 3")
  t.contains(text, "never starts or stops")
end)

-- files ---------------------------------------------------------------------

t.test("parse_env reads KEY=VALUE, export, quotes and comments", function()
  local env = m.parse_env('# c\nexport A=1\nB = "two words" \nC=\'x#y\'\nD=plain # trailing\nnot a line\nE=\n')
  t.eq(env, { A = "1", B = "two words", C = "x#y", D = "plain", E = "" })
end)

t.test("parse_compose reads name, services and container_name", function()
  local c = assert(m.parse_compose([[
# comment
name: "shop"
x-common: &c
  restart: always
services:
  web:
    image: nginx
    container_name: ${PREFIX}-web
    environment:
      services: not-a-service
  "db":
    image: postgres # trailing comment
volumes:
  data: {}
]], { PREFIX = "acme" }))
  t.eq(c.name, "shop")
  t.eq(c.services, { { name = "web", container_name = "acme-web" }, { name = "db" } })
end)

t.test("parse_compose explains files it can't read", function()
  t.eq(select(2, m.parse_compose("")), "the file is empty")
  t.eq(select(2, m.parse_compose("services:\n")), "it has no services")
  t.contains(select(2, m.parse_compose("- a\n- b\n")), "isn't a \"key: value\" line")
  t.contains(select(2, m.parse_compose("services:\n\tweb:\n")), "tab")
end)

t.test("merge_compose lets overrides add services and replace the name", function()
  local merged = m.merge_compose({
    { name = "a", services = { { name = "web" }, { name = "db" } } },
    { services = { { name = "web", container_name = "w" }, { name = "debug" } } },
    { name = "b", services = {} },
  })
  t.eq(merged.name, "b")
  t.eq(merged.services, { { name = "web", container_name = "w" }, { name = "db" }, { name = "debug" } })
end)

t.test("override_candidates follow the base file's name", function()
  t.eq(m.override_candidates("/p/compose.yaml"), { "/p/compose.override.yaml", "/p/compose.override.yml" })
  t.eq(m.override_candidates("/p/docker-compose.yml")[1], "/p/docker-compose.override.yaml")
  t.eq(m.override_candidates("/p/stack.json"), {})
end)

t.test("project_name follows Compose: env, then name:, then the folder", function()
  t.eq(m.project_name({ COMPOSE_PROJECT_NAME = "From_Env" }, "shop", "/x/dir"), "from_env")
  t.eq(m.project_name({}, "Shop App", "/x/dir"), "shopapp")
  t.eq(m.project_name({}, nil, "/x/My.Project/"), "myproject")
  t.eq(m.normalize_project("--Weird--Name!"), "weird--name")
end)

t.test("from_config reads docker compose config JSON", function()
  local c = m.from_config(decode('{"name":"demo","services":{"web":{"container_name":"w"},"api":{}}}'))
  t.eq(c, { name = "demo", services = { { name = "api" }, { name = "web", container_name = "w" } } })
  t.eq(select(1, m.from_config({})), nil)
end)

-- lines ---------------------------------------------------------------------

t.test("split_lines keeps partial lines for the next chunk", function()
  local lines, rest = m.split_lines("", "a\nb\r\nc")
  t.eq(lines, { "a", "b" })
  t.eq(rest, "c")
  lines, rest = m.split_lines(rest, "d\n")
  t.eq(lines, { "cd" })
  t.eq(rest, "")
end)

t.test("parse_docker_line splits off the timestamp", function()
  t.eq({ m.parse_docker_line("2026-12-23T10:00:00.5Z hello world") }, { "2026-12-23T10:00:00.5Z", "hello world" })
  t.eq({ m.parse_docker_line("2026-12-23T10:00:00Z ") }, { "2026-12-23T10:00:00Z", "" })
  t.eq({ m.parse_docker_line("Error response from daemon: x") }, { nil, "Error response from daemon: x" })
end)

t.test("ts_key sorts trimmed nanoseconds correctly; short_time shows ms", function()
  t.eq(m.ts_key("2026-12-23T10:00:00.5Z"), "2026-12-23T10:00:00.500000000")
  t.ok(m.ts_key("2026-12-23T10:00:00.5Z") > m.ts_key("2026-12-23T10:00:00.123456789Z"))
  t.eq(m.ts_key("2026-12-23T10:00:01Z"), "2026-12-23T10:00:01.000000000")
  t.eq(m.short_time("2026-12-23T10:00:00.5Z"), "10:00:00.500")
  t.eq(m.short_time(nil), "")
end)

t.test("strip_ansi removes color codes", function()
  t.eq(m.strip_ansi("\27[31mred\27[0m \27[1;32mok\27[m"), "red ok")
end)

t.test("find_level spots words, level= pairs and [brackets]", function()
  t.eq({ m.find_level("ERROR job failed") }, { "ERROR", 1, 5 })
  t.eq(select(1, m.find_level("2026 [warn] disk")), "WARN")
  t.eq(select(1, m.find_level("ts=1 level=debug msg=x")), "DEBUG")
  t.eq(select(1, m.find_level("WARNING: low")), "WARN")
  t.eq(select(1, m.find_level("an error happened")), nil, "lower-case words in prose aren't levels")
  t.eq(select(1, m.find_level("TERRORS")), nil)
end)

t.test("normalize_level maps names and pino numbers", function()
  t.eq(m.normalize_level("Warning"), "WARN")
  t.eq(m.normalize_level("CRITICAL"), "FATAL")
  t.eq(m.normalize_level(50), "ERROR")
  t.eq(m.normalize_level(30), "INFO")
  t.eq(m.normalize_level("nope"), nil)
end)

t.test("render puts JSON logs on one line: LEVEL message key=value", function()
  local r = m.render('{"level":"error","msg":"payment failed","order":7,"err":{"code":"x"},"time":"2026"}', decode)
  t.eq(r.level, "ERROR")
  t.eq(r.json, true)
  t.eq(m.plain(r.segs), "ERROR payment failed err.code=x order=7")
  t.eq(r.segs[1], { "level", "ERROR" })
  t.eq(m.plain(m.render('{"severity":"INFO","message":"ok","note":"two words"}', decode).segs), 'INFO ok note="two words"')
  t.eq(m.render('{"level":30,"msg":"n"}', decode).level, "INFO")
  t.eq(m.plain(m.render('{"a":1}', decode).segs), "a=1")
end)

t.test("render leaves plain and broken-JSON lines alone, marking the level word", function()
  local r = m.render("WARN  job 5 retried", decode)
  t.eq(r.level, "WARN")
  t.eq(r.segs, { { "level", "WARN", "WARN" }, { "text", "  job 5 retried" } })
  local b = m.render("{not json}", decode)
  t.eq(b.json, false)
  t.eq(m.plain(b.segs), "{not json}")
end)

t.test("color_index is stable and in range", function()
  t.eq(m.color_index("api"), m.color_index("api"))
  for _, n in ipairs({ "api", "worker", "cache", "db", "x" }) do
    local i = m.color_index(n)
    t.ok(i >= 1 and i <= #m.PALETTE)
  end
end)

-- buffer --------------------------------------------------------------------

local function buf_with(lines, opts)
  local b = m.new_buffer(opts)
  local v = m.init_view({}, {})
  for _, l in ipairs(lines) do m.push(b, l, decode, v) end
  return b, v
end

t.test("push merges lines by timestamp and keeps arrival order for ties", function()
  local b = buf_with({
    { service = "a", ts = "2026-12-23T10:00:02Z", text = "a2" },
    { service = "b", ts = "2026-12-23T10:00:01Z", text = "b1" },
    { service = "b", ts = "2026-12-23T10:00:03Z", text = "b3" },
    { service = "a", ts = "2026-12-23T10:00:03Z", text = "a3" },
  })
  local order = {}
  for i, e in ipairs(b.lines) do order[i] = e.plain end
  t.eq(order, { "b1", "a2", "b3", "a3" })
  t.eq(b.services, { "a", "b" })
end)

t.test("the buffer is bounded", function()
  local lines = {}
  for i = 1, 61 do lines[i] = { service = "a", ts = string.format("2026-12-23T10:00:%02dZ", i % 60), text = "l" .. i } end
  local b = buf_with(lines, { max_lines = 50 })
  t.eq(#b.lines, 50)
  t.eq(b.dropped, 11)
  t.eq(m.new_buffer({ max_lines = 3 }).max, 50, "at least 50")
end)

t.test("filters hide services and search text or patterns", function()
  local b, v = buf_with({
    { service = "api", text = "GET /orders 200" },
    { service = "worker", text = "ERROR job failed" },
    { service = "api", text = "POST /pay 500" },
  })
  t.eq(#m.visible(b, v), 3)
  t.eq(select(2, m.toggle_service(b, v, 1)), false)
  t.eq(#m.visible(b, v), 1)
  m.toggle_service(b, v, "api")
  v.search = "job"
  t.eq(#m.visible(b, v), 1)
  v.search = "/ 5%d%d$/"
  t.eq(m.visible(b, v)[1].plain, "POST /pay 500")
  t.eq(select(1, m.toggle_service(b, v, 9)), nil)
end)

t.test("set_filter checks names and patterns", function()
  local b, v = buf_with({ { service = "api", text = "x" }, { service = "db", text = "y" } })
  local r = assert(m.set_filter(b, v, { services = { "db" } }))
  t.eq(r, { services = { "db" }, hidden = { "api" }, search = "" })
  r = assert(m.set_filter(b, v, { services = {}, search = "y" }))
  t.eq(r.hidden, {})
  t.eq(r.search, "y")
  t.contains(select(2, m.set_filter(b, v, { services = { "nope" } })), 'no service "nope" (services: api, db)')
  t.contains(select(2, m.set_filter(b, v, { search = "/[/" })), "bad pattern")
  t.contains(select(2, m.set_filter(b, v, { hide = "api" })), "list")
end)

t.test("compile_search catches patterns broken after their first item, and never raises", function()
  t.contains(select(2, m.compile_search("/err%/")), "bad pattern")
  t.contains(select(2, m.compile_search("/x(/")), "bad pattern")
  -- Whatever slips through the check counts as no match instead of raising.
  local f = assert(m.compile_search("/zq%/"))
  t.eq(f("api | zq error"), false)
  t.eq(assert(m.compile_search("/er+/"))("api | error"), true)
end)

t.test("pausing holds the view while lines arrive; follow jumps to the end", function()
  local b, v = buf_with({ { service = "a", text = "1" }, { service = "a", text = "2" } })
  m.pause(b, v)
  m.push(b, { service = "a", text = "3" }, decode, v)
  m.push(b, { service = "a", text = "4" }, decode, v)
  t.eq(b.unseen, 2)
  local rows = m.window(b, v, 2)
  t.eq({ rows[1].plain, rows[2].plain }, { "1", "2" })
  m.follow(b, v)
  rows = m.window(b, v, 2)
  t.eq({ rows[1].plain, rows[2].plain }, { "3", "4" })
  t.eq(v.paused, false)
  m.scroll(b, v, 1)
  t.eq(v.paused, true, "scrolling up pauses")
  m.scroll(b, v, 100)
  rows = m.window(b, v, 2)
  t.eq(rows[1].plain, "1", "scroll is clamped to the top")
end)

t.test("clear_lines empties the buffer", function()
  local b = buf_with({ { service = "a", text = "1" } })
  t.eq(m.clear_lines(b), 1)
  t.eq(#b.lines, 0)
end)

t.test("tail returns plain text, filtered by service and grep", function()
  local b = buf_with({
    { service = "api", ts = "2026-12-23T10:00:01Z", text = '{"level":"info","msg":"hi"}' },
    { service = "worker", ts = "2026-12-23T10:00:02Z", text = "ERROR boom" },
    { service = "api", ts = "2026-12-23T10:00:03Z", text = "bye" },
  })
  t.eq(m.tail(b, {}).text, "api | 10:00:01.000 INFO hi\nworker | 10:00:02.000 ERROR boom\napi | 10:00:03.000 bye")
  t.eq(m.tail(b, { service = "api", lines = 1, timestamps = false }), { text = "api | bye", count = 1 })
  t.eq(m.tail(b, { grep = "boom", timestamps = false }).text, "worker | ERROR boom")
  t.eq(m.tail(b, { grep = "/^api | b/", timestamps = false }).text, "api | bye")
  t.contains(select(2, m.tail(b, { service = "x" })), 'no service "x"')
end)

-- status --------------------------------------------------------------------

local function row(id, service, state, status)
  return m.parse_ps_row({
    ID = id, Names = "demo-" .. service .. "-1", State = state, Status = status or "",
    Labels = "com.docker.compose.project=demo,com.docker.compose.service=" .. service,
  })
end

t.test("parse_ps_row reads labels, state and exit code", function()
  local r = row("abc", "api", "exited", "Exited (137) 3 seconds ago")
  t.eq(r, { id = "abc", name = "demo-api-1", state = "exited", exit_code = 137, service = "api", project = "demo" })
end)

t.test("apply_status learns quietly first, then reports exits, restarts and recreations", function()
  local b = m.new_buffer()
  m.set_services(b, { "api", "worker", "db" })
  t.eq(m.apply_status(b, { row("a1", "api", "running"), row("w1", "worker", "running") }), {})
  t.eq(b.svc.api.status, "running")
  t.eq(b.svc.db.status, "not created")
  t.eq(m.status_counts(b), { running = 2, exited = 0, restarting = 0, other = 1 })

  local ch = m.apply_status(b, { row("a1", "api", "exited", "Exited (1) now"), row("w1", "worker", "running") })
  t.eq(ch, { { kind = "exited", service = "api", container = "demo-api-1", exit_code = 1 } })
  t.eq(m.status_counts(b).exited, 1)

  ch = m.apply_status(b, { row("a1", "api", "running"), row("w1", "worker", "running") })
  t.eq(ch, { { kind = "restarted", service = "api", container = "demo-api-1" } })

  local function at(r, started, count) r.started_at, r.restart_count = started, count return r end
  m.apply_status(b, { row("a1", "api", "running"), at(row("w1", "worker", "running"), "T1", 0) })
  ch = m.apply_status(b, { row("a1", "api", "running"), at(row("w1", "worker", "running"), "T1", 0) })
  t.eq(ch, {}, "same StartedAt: no restart (docker logs exiting is not a restart)")
  ch = m.apply_status(b, { row("a1", "api", "running"), at(row("w1", "worker", "running"), "T2", 0) })
  t.eq(ch, { { kind = "restarted", service = "worker", container = "demo-worker-1" } }, "a new StartedAt is a quick restart")
  ch = m.apply_status(b, { row("a1", "api", "running"), at(row("w1", "worker", "running"), "T2", 1) })
  t.eq(ch, { { kind = "restarted", service = "worker", container = "demo-worker-1" } }, "so is a higher RestartCount")
  ch = m.apply_status(b, { row("a1", "api", "running"), row("w1", "worker", "running") })
  t.eq(ch, {}, "no inspect data: only state changes count")

  ch = m.apply_status(b, { row("a2", "api", "running"), row("w1", "worker", "running") })
  t.eq(ch, { { kind = "recreated", service = "api", container = "demo-api-1" } })

  ch = m.apply_status(b, { row("a2", "api", "running"), row("w1", "worker", "running"), row("d1", "db", "running") })
  t.eq(ch, { { kind = "started", service = "db", container = "demo-db-1" } })

  ch = m.apply_status(b, { row("a2", "api", "running"), row("d1", "db", "running") })
  t.eq(ch, { { kind = "exited", service = "worker", container = "demo-worker-1", removed = true } })
  t.eq(b.svc.worker.status, "not created")
  t.eq(m.any_running(b), true)
  m.apply_status(b, {})
  t.eq(m.any_running(b), false)
end)

t.test("error_due throttles per service and counts what it folded", function()
  local b = m.new_buffer()
  t.eq(m.error_due(b, "api", 100, 10), 1)
  t.eq(m.error_due(b, "api", 101, 10), nil)
  t.eq(m.error_due(b, "api", 102, 10), nil)
  t.eq(m.error_due(b, "worker", 102, 10), 1, "per service")
  t.eq(m.error_due(b, "api", 111, 10), 3)
end)

t.test("snapshot lists services, counts and view", function()
  local b, v = buf_with({ { service = "api", text = "x" } })
  m.apply_status(b, { row("a1", "api", "running") })
  local s = m.snapshot(b, v, { mode = "compose", project = "demo", path = "/p/compose.yaml" })
  t.eq(s.project, "demo")
  t.eq(s.services[1].name, "api")
  t.eq(s.services[1].status, "running")
  t.eq(s.services[1].containers, { { name = "demo-api-1", state = "running" } })
  t.eq(s.counts.running, 1)
  t.eq(s.lines, 1)
  t.eq(s.paused, false)
end)

t.test("parse_inspect and add_inspect carry StartedAt and RestartCount onto rows", function()
  local info = m.parse_inspect("abc 2026-12-23T10:00:00.1Z 0\ndef 2026-12-23T11:00:00Z 3\n\nnot a line\n")
  t.eq(info, { abc = { started_at = "2026-12-23T10:00:00.1Z", restart_count = 0 },
               def = { started_at = "2026-12-23T11:00:00Z", restart_count = 3 } })
  local rows = m.add_inspect({ row("abc", "api", "running"), row("zzz", "db", "running") }, info)
  t.eq(rows[1].restart_count, 0)
  t.eq(rows[2].started_at, nil)
end)

t.test("a follower that keeps exiting at once backs off; a long run resets it", function()
  local bo = {}
  t.eq(m.may_follow(bo, "c1", 100), true)
  t.eq(m.follower_ended(bo, "c1", 100, 101), 2)
  t.eq(m.may_follow(bo, "c1", 101), false)
  t.eq(m.may_follow(bo, "c1", 103), true)
  t.eq(m.follower_ended(bo, "c1", 103, 103), 4)
  t.eq(m.follower_ended(bo, "c1", 107, 107), 8)
  for _ = 1, 10 do m.follower_ended(bo, "c1", 200, 200) end
  t.eq(bo.c1.delay, m.BACKOFF_MAX, "capped")
  t.eq(m.follower_ended(bo, "c1", 300, 400), 0, "ran 100s: no wait")
  t.eq(m.may_follow(bo, "c1", 400), true)
end)

t.test("split_lines passes on a runaway line in pieces, marking continuations", function()
  local st = {}
  local big = string.rep("x", m.MAX_PIECE + 10)
  local lines, rest, conts = m.split_lines("", "2026-12-23T10:00:00Z " .. big, st)
  t.eq(#lines, 1)
  t.eq(conts[1], nil, "the first piece is a line of its own")
  t.eq(rest, "")
  lines, rest, conts = m.split_lines(rest, "yyy\n2026-12-23T10:00:01Z next\n", st)
  t.eq(lines, { "yyy", "2026-12-23T10:00:01Z next" })
  t.eq(conts[1], true, "the rest of the long line continues it")
  t.eq(conts[2], nil, "the next line doesn't")
  t.eq(st.cont, false)
end)

t.test("extend appends a continuation to an entry, up to MAX_LINE", function()
  local b, v = buf_with({ { service = "a", ts = "2026-12-23T10:00:00Z", text = "start " } })
  local e = b.lines[1]
  m.extend(e, "\27[31mmore\27[0m")
  t.eq(e.plain, "start more")
  t.eq(#m.visible(b, v), 1, "still one entry")
  m.extend(e, string.rep("z", m.MAX_LINE))
  t.eq(#e.plain, m.MAX_LINE + #"…")
  m.extend(e, "ignored")
  t.not_contains(e.plain, "ignored")
end)

t.test("compose_env lets the process environment win over .env", function()
  local fake = { COMPOSE_PROJECT_NAME = "fromshell", TAG = "" }
  local getenv = function(k) return fake[k] end
  t.eq(m.compose_env({ TAG = "v1", OTHER = "x" }, getenv), { TAG = "v1", OTHER = "x", COMPOSE_PROJECT_NAME = "fromshell" })
  t.eq(m.project_name(m.compose_env({ COMPOSE_PROJECT_NAME = "dotenv" }, getenv), "n", "/d"), "fromshell")
  t.eq(m.project_name(m.compose_env({ COMPOSE_PROJECT_NAME = "dotenv" }, function() return nil end), "n", "/d"), "dotenv")
end)

return t.finish()
