-- Unit tests for the agentsview helper: URL checks, link building and the
-- ordinal lookup, with a stubbed fetch and a stubbed A.run. Opens nothing and
-- touches no server state.
--   rex do widgets/bookmarks/tests/agentsview_test.lua root="$PWD"
package.path = rex.args.root .. "/?.lua;" .. package.path
local t = require("tests.lib.t")
local A = require("widgets.bookmarks.agentsview")

local F = rex.args.root .. "/widgets/bookmarks/tests/fixtures/agentsview"
local SID = "0b7c1d2e-1111-4a2b-9c3d-5e6f7a8b9c0d"
local UUID = "5a1e0000-0000-4000-8000-000000000004"
local BASE = "http://127.0.0.1:8090"

local function read(path)
  local f = assert(io.open(path, "r"))
  local s = f:read("*a")
  f:close()
  return s
end
local FIXTURE = read(F .. "/messages.json")

-- A fetch that serves the fixture and records the URLs it was asked for.
local function fixture_fetch(body)
  local seen = {}
  return function(url) seen[#seen + 1] = url return body or FIXTURE end, seen
end

local function bm(over)
  local b = { id = "c1aude000", agent = "claude", agent_session = SID, message_id = UUID, text = "x" }
  for k, v in pairs(over or {}) do b[k] = v end
  return b
end

print("bookmarks agentsview")

t.test("base_url accepts loopback hosts and tidies the URL", function()
  t.eq(A.base_url("http://127.0.0.1:8090"), "http://127.0.0.1:8090")
  t.eq(A.base_url("http://localhost:8090/"), "http://localhost:8090")
  t.eq(A.base_url("HTTP://LocalHost:9000"), "http://localhost:9000")
  t.eq(A.base_url("http://[::1]:8090"), "http://[::1]:8090")
  t.eq(A.base_url("https://127.0.0.1"), "https://127.0.0.1")
  t.eq(A.base_url("  http://127.0.0.1:8090/av/  "), "http://127.0.0.1:8090/av")
end)

t.test("base_url refuses anything off this machine", function()
  local function refused(url, want)
    local got, err = A.base_url(url)
    t.eq(got, nil, url)
    t.contains(err, want, url)
  end
  refused("http://example.com:8090", "must run on this machine")
  refused("http://192.168.1.10:8090", "must run on this machine")
  refused("http://127.0.0.2:8090", "must run on this machine")
  refused("http://127.0.0.1@evil.com", "must run on this machine")
  refused("http://localhost:80@evil.com", "bad port")
  refused("http://localhost.evil.com", "must run on this machine")
  refused("http://[::2]:8090", "must run on this machine")
  refused("http://127.0.0.1:8090?x=1", "plain path")
  refused("http://127.0.0.1:8090/a b", "plain path")
  refused("http://127.0.0.1:", "bad port")
  refused("ftp://127.0.0.1", "http:// or https://")
  refused("file:///etc/passwd", "http:// or https://")
  refused("127.0.0.1:8090", "is not a URL")
end)

t.test("base_url defaults to http://127.0.0.1:8090 or reads the environment", function()
  local env = os.getenv("AGENTWIDGETS_AGENTSVIEW_URL")
  if env and env ~= "" then
    t.eq(A.base_url(), A.base_url(env))
  else
    t.eq(A.base_url(), A.DEFAULT_URL)
  end
end)

t.test("session ids must be plain: a letter or digit first, and no /", function()
  t.ok(A.valid_id(SID))
  t.ok(A.valid_id("codex:019a2f7e"))
  t.ok(not A.valid_id("../etc"))
  t.ok(not A.valid_id("a/b"))
  t.ok(not A.valid_id("-rf"))
  t.ok(not A.valid_id("a?msg=1"))
  t.ok(not A.valid_id("a b"))
  t.ok(not A.valid_id("a%2Fb"))
  t.ok(not A.valid_id(""))
  t.ok(not A.valid_id(nil))
  t.ok(not A.valid_id(string.rep("a", 201)))
end)

t.test("session_id takes Claude Code bookmarks and refuses bad ids", function()
  t.eq(A.session_id(bm()), SID)
  local sid, err = A.session_id(bm{ agent_session = "../../api/v1/config" })
  t.eq(sid, nil)
  t.contains(err, "refusing the session id")
  sid, err = A.session_id(bm{ agent_session = "x/y" })
  t.eq(sid, nil)
  t.contains(err, "refusing")
  _, err = A.session_id(bm{ agent_session = false })
  t.contains(err, "no agent session")
  _, err = A.session_id(bm{ agent = "codex" })
  t.contains(err, "Claude Code bookmarks only")
  _, err = A.session_id{ agent_session = SID }
  t.contains(err, "Claude Code bookmarks only")
end)

t.test("session_url and messages_url", function()
  t.eq(A.session_url(BASE, SID, 3), BASE .. "/sessions/" .. SID .. "?msg=3")
  t.eq(A.session_url(BASE, SID, 0), BASE .. "/sessions/" .. SID .. "?msg=0")
  t.eq(A.session_url(BASE, SID, nil), BASE .. "/sessions/" .. SID)
  t.eq(A.messages_url(BASE, SID, 0, 1000), BASE .. "/api/v1/sessions/" .. SID .. "/messages?direction=asc&from=0&limit=1000")
end)

t.test("find_ordinal matches source_uuid in the fixture", function()
  local doc = rex.json.decode(FIXTURE)
  t.eq(A.find_ordinal(doc, UUID), 3)
  t.eq(A.find_ordinal(doc, "5a1e0000-0000-4000-8000-000000000001"), 0)
  t.eq(A.find_ordinal(doc, "no-such-uuid"), nil)
  t.eq(A.find_ordinal(doc, nil), nil)
  t.eq(A.find_ordinal({}, UUID), nil)
  t.eq(A.find_ordinal("nope", UUID), nil)
end)

t.test("link builds the URL at the bookmarked message", function()
  local fetch, seen = fixture_fetch()
  local link = A.link(bm(), { base = BASE, fetch = fetch })
  t.eq(link.url, BASE .. "/sessions/" .. SID .. "?msg=3")
  t.eq(link.ordinal, 3)
  t.eq(seen, { A.messages_url(BASE, SID, 0, A.PAGE) })
end)

t.test("link falls back to the session when the message isn't found", function()
  local link = A.link(bm{ message_id = "not-there" }, { base = BASE, fetch = fixture_fetch() })
  t.eq(link.url, BASE .. "/sessions/" .. SID)
  t.eq(link.ordinal, nil)
  local fetched = false
  link = A.link(bm{ message_id = false }, { base = BASE, fetch = function() fetched = true end })
  t.eq(link.url, BASE .. "/sessions/" .. SID)
  t.ok(not fetched, "no message id, no fetch")
  link = A.link(bm(), { base = BASE, fetch = function() return nil, "curl exit 7" end })
  t.eq(link.url, BASE .. "/sessions/" .. SID)
  t.eq(link.warning, "curl exit 7")
  link = A.link(bm(), { base = BASE, fetch = function() return "<html>" end })
  t.eq(link.url, BASE .. "/sessions/" .. SID)
end)

t.test("link refuses a bad session id before fetching anything", function()
  local fetched = false
  local link, err = A.link(bm{ agent_session = "../x" }, { base = BASE, fetch = function() fetched = true end })
  t.eq(link, nil)
  t.contains(err, "refusing")
  t.ok(not fetched)
end)

t.test("ordinal pages through a long session", function()
  local old = A.PAGE
  A.PAGE = 2
  local pages = {
    ['0'] = '{"messages":[{"ordinal":0,"source_uuid":"a"},{"ordinal":1,"source_uuid":"b"}]}',
    ['2'] = '{"messages":[{"ordinal":2,"source_uuid":"c"},{"ordinal":3,"source_uuid":"d"}]}',
    ['4'] = '{"messages":[{"ordinal":4,"source_uuid":"e"}]}',
  }
  local seen = {}
  local fetch = function(url)
    local from = url:match("from=(%d+)")
    seen[#seen + 1] = from
    return pages[from]
  end
  t.eq(A.ordinal(BASE, SID, "e", fetch), 4)
  t.eq(seen, { "0", "2", "4" })
  seen = {}
  t.eq(A.ordinal(BASE, SID, "zz", fetch), nil)
  t.eq(seen, { "0", "2", "4" }, "stops at a short page")
  A.PAGE = old
end)

-- Commands, through a stubbed A.run.
local real_run = A.run
local function stub_run(result)
  local calls = {}
  A.run = function(argv) calls[#calls + 1] = argv return result end
  return calls
end

t.test("fetch runs curl as argv with -s -m 5", function()
  local calls = stub_run{ ok = true, code = 0, stdout = FIXTURE }
  t.eq(A.fetch("http://127.0.0.1:8090/x"), FIXTURE)
  local argv = calls[1]
  t.eq(argv[1], "curl")
  t.eq(argv[#argv], "http://127.0.0.1:8090/x")
  local s = table.concat(argv, " ")
  t.contains(s, "-s")
  t.contains(s, "-m 5")
  if not os.getenv(A.TOKEN_ENV) then t.not_contains(s, "Authorization") end
  stub_run{ ok = false, code = 7, stdout = "" }
  local body, err = A.fetch("http://127.0.0.1:8090/x")
  t.eq(body, nil)
  t.contains(err, "curl exit 7")
  A.run = real_run
end)

t.test("the token reaches curl from its environment, never in argv", function()
  local real_getenv = os.getenv
  os.getenv = function(k) if k == A.TOKEN_ENV then return "s3cret" end return real_getenv(k) end
  local argv = A.curl("http://127.0.0.1:8090/x", 5)
  os.getenv = real_getenv
  local s = table.concat(argv, " ")
  t.not_contains(s, "s3cret")
  t.contains(s, "--variable %" .. A.TOKEN_ENV)
  t.contains(s, "Authorization: Bearer {{" .. A.TOKEN_ENV .. "}}")
end)

t.test("alive wants 2xx (or 401/403) from /api/ping", function()
  local calls = stub_run{ ok = true, code = 0, stdout = "200" }
  t.ok(A.alive(BASE))
  t.eq(calls[1][#calls[1]], BASE .. "/api/ping")
  stub_run{ ok = true, code = 0, stdout = "401" }
  t.ok(A.alive(BASE), "a 401 still means it's running")
  stub_run{ ok = true, code = 0, stdout = "404" }
  t.ok(not A.alive(BASE), "another server on the port isn't agentsview")
  stub_run{ ok = true, code = 0, stdout = "502" }
  t.ok(not A.alive(BASE))
  stub_run{ ok = false, code = 7, stdout = "000" }
  t.ok(not A.alive(BASE))
  stub_run(nil)
  t.ok(not A.alive(BASE))
  A.run = real_run
end)

local real_find = A.find
local function stub_find(have)
  A.find = function(name) return have[name] and ("/sw/bin/" .. name) or nil end
end

t.test("open runs xdg-open detached, as argv, both by absolute path", function()
  stub_find{ setsid = true, ["xdg-open"] = true }
  local calls = {}
  A.run = function(argv, opts) calls[#calls + 1] = { argv = argv, opts = opts } return { ok = true, code = 0 } end
  t.ok(A.open(BASE .. "/sessions/" .. SID .. "?msg=3"))
  t.eq(calls[1].argv, { "/sw/bin/setsid", "-f", "/sw/bin/xdg-open", BASE .. "/sessions/" .. SID .. "?msg=3" })
  -- xdg-open runs more programs: it gets a full PATH, not the server's.
  t.contains(calls[1].opts.env.PATH, "/run/current-system/sw/bin")
  local ok, err = A.open("-a evil")
  t.eq(ok, nil)
  t.contains(err, "not a web URL")
  t.eq(#calls, 1, "a non-URL never runs")
  stub_run{ ok = false, code = 3, stderr = "no browser\n" }
  ok, err = A.open(BASE)
  t.eq(ok, nil)
  t.contains(err, "no browser")
  A.run, A.find = real_run, real_find
end)

t.test("open without setsid runs xdg-open alone; without xdg-open it says so and runs nothing", function()
  stub_find{ ["xdg-open"] = true }
  t.eq(A.open_argv(BASE), { "/sw/bin/xdg-open", BASE })
  stub_find{ setsid = true }
  local calls = stub_run{ ok = true, code = 0 }
  local ok, err = A.open(BASE)
  t.eq(ok, nil)
  t.contains(err, "xdg-open isn't on the Rex server's PATH or in the usual places")
  t.eq(#calls, 0)
  A.run, A.find = real_run, real_find
end)

t.test("programs finds curl and setsid by absolute path", function()
  local p = A.programs()
  t.eq(p.curl:sub(1, 1), "/")
  t.eq(p.curl:match("[^/]+$"), "curl")
  t.eq(p.setsid:sub(1, 1), "/")
end)

t.test("against a closed port, agentsview isn't alive and fetch fails", function()
  t.ok(not A.alive("http://127.0.0.1:9"))
  local body, err = A.fetch("http://127.0.0.1:9/api/ping")
  t.eq(body, nil)
  t.contains(err, "did not answer")
end)

return t.finish()
