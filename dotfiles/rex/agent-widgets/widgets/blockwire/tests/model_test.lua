-- Unit tests for widgets/blockwire/model.lua (M1 spike).
package.path = rex.args.root .. "/?.lua;" .. package.path
local t = require("tests.lib.t")
local M = require("widgets.blockwire.model")

local P = {
  blocks = {
    { id = "r", kind = "route", name = "GetTodo", config = { method = "GET", path = "/todos/{id}" } },
    { id = "db", kind = "database", name = "DB" },
    { id = "q", kind = "query", name = "LoadTodo", inputs = { { name = "id" }, { name = "db" } }, outputs = { { name = "todo" } } },
    { id = "l", kind = "logic", name = "Shape", inputs = { { name = "todo" } }, outputs = { { name = "out" } } },
    { id = "o", kind = "output", name = "Output", parent = "r", inputs = { { name = "response" } }, outputs = { { name = "code" } } },
    { id = "s", kind = "schedule", name = "Cleanup", config = { every = "1h" } },
  },
  wires = {
    { from = { block = "db", port = "db" }, to = { block = "q", port = "db" } },
    { from = { block = "q", port = "todo" }, to = { block = "l", port = "todo" } },
    { from = { block = "l", port = "out" }, to = { block = "o", port = "response" } },
    { from = { block = "o", port = "code" }, to = { block = "r", port = "_send" } },
  },
}

t.test("routes lists routes and schedules", function()
  local rows = M.routes(M.index(P))
  t.eq(#rows, 2)
  t.eq(rows[1].method .. " " .. rows[1].path, "GET /todos/{id}")
  t.eq(rows[2].method .. " " .. rows[2].path, "CRON 1h")
end)

t.test("pipeline is in data-flow order without shared resources", function()
  local steps = M.pipeline(M.index(P), "r")
  local names = {}
  for i, s in ipairs(steps) do names[i] = s.name end
  t.eq(table.concat(names, ","), "GetTodo,LoadTodo,Shape,Output")
  t.eq(steps[2].ins[1], "id")
end)

t.test("pipeline of an unknown route is empty", function()
  t.eq(#M.pipeline(M.index(P), "nope"), 0)
end)

t.test("tree expands the selected route and lists Shared", function()
  local rows = M.tree(M.index(P), "r")
  local labels = {}
  for i, r in ipairs(rows) do labels[i] = r.label end
  local s = table.concat(labels, "|")
  t.contains(s, "GET /todos/{id}|LoadTodo|Shape|Output")
  t.contains(s, "Shared|DB")
end)

t.test("editor_url accepts only loopback http URLs", function()
  t.eq(M.editor_url("http://127.0.0.1:7070"), "http://127.0.0.1:7070")
  t.eq(M.editor_url("http://localhost:7070/"), "http://localhost:7070")
  t.eq(M.editor_url("http://[::1]:7070"), "http://[::1]:7070")
  for _, bad in ipairs({ "file:///etc/passwd", "http://example.com:7070", "https://127.0.0.1:7070",
      "-o/tmp/x", "http://127.0.0.1:7070/api", "http://user@127.0.0.1:7070", "http://127.0.0.1.evil.com", 7070 }) do
    local u, err = M.editor_url(bad)
    t.eq(u, nil, tostring(bad))
    t.contains(err, "editor must be")
  end
end)

t.test("editor_url keeps the port of every loopback form", function()
  for _, base in ipairs({ "http://127.0.0.1:7070", "http://localhost:7070", "http://[::1]:7070" }) do
    t.eq(M.editor_url(base), base)
    t.eq(M.editor_url(base .. "/"), base, base .. "/")
    t.eq(M.editor_url(base .. "//"), base, base .. "//")
    t.eq(M.addr(M.editor_url(base .. "/")), base:sub(8))
    -- A path is still refused (the URL has scheme, host and port only).
    for _, path in ipairs({ "/api", "/api/", "/api/project" }) do
      local u, err = M.editor_url(base .. path)
      t.eq(u, nil, base .. path)
      t.contains(err, "editor must be")
    end
  end
  t.eq(M.editor_url("http://127.0.0.1:1"), "http://127.0.0.1:1")
  t.eq(M.editor_url("http://localhost:65535/"), "http://localhost:65535")
end)

t.test("editor_url still refuses other hosts, userinfo, flags and file://", function()
  for _, bad in ipairs({ "http://example.com:7070/", "http://127.0.0.2:7070", "http://[::2]:7070",
      "http://localhost.evil.com:7070", "http://127.0.0.1:7070@evil.com", "http://user:pw@localhost:7070/",
      "http://[::1]@evil.com:7070", "-Ohttp://127.0.0.1:7070", " http://127.0.0.1:7070", "file://127.0.0.1:7070",
      "file:///tmp/x", "HTTP://127.0.0.1:7070", "http://127.0.0.1:7070?x", "http://127.0.0.1:7070#x",
      "http://127.0.0.1:port", "http://127.0.0.1:", "" }) do
    local u, err = M.editor_url(bad)
    t.eq(u, nil, bad)
    t.contains(err, "editor must be")
  end
end)

t.test("curl_argv hands curl the editor URL with its port, last", function()
  for _, base in ipairs({ "http://127.0.0.1:7070", "http://localhost:7070", "http://[::1]:7070" }) do
    local e = assert(M.editor_url(base .. "/"))
    t.eq(table.concat(M.curl_argv("/bin/curl", e, "get"), " "), "/bin/curl -s -m 15 " .. base .. "/api/project")
    t.eq(table.concat(M.curl_argv("/bin/curl", e, "head"), " "), "/bin/curl -s -m 5 -I " .. base .. "/api/project")
    t.eq(table.concat(M.curl_argv("/bin/curl", e, "events"), " "),
      "/bin/curl -s -N --no-buffer " .. base .. "/api/cc/events")
  end
end)

t.test("find_program looks on PATH, then in the fallback dirs", function()
  local have = { ["/run/current-system/sw/bin/curl"] = true, ["/opt/x/curl"] = true }
  local function exists(f) return have[f] == true end
  local extra = M.fallback_dirs("/home/u", "u")
  -- The systemd service PATH has no curl: the NixOS system profile is used.
  t.eq(M.find_program("curl", "/nix/store/a-coreutils/bin:/nix/store/b-grep/bin", extra, exists),
    "/run/current-system/sw/bin/curl")
  t.eq(M.find_program("curl", "relative/bin:/opt/x:/usr/bin", extra, exists), "/opt/x/curl")
  t.eq(M.find_program("curl", nil, extra, exists), "/run/current-system/sw/bin/curl")
  t.eq(M.find_program("curl", "/a:/b", {}, exists), nil)
  t.contains(table.concat(extra, ":"), "/etc/profiles/per-user/u/bin:/home/u/.nix-profile/bin")
end)


t.test("addr gives host:port from an editor URL", function()
  t.eq(M.addr("http://127.0.0.1:7070"), "127.0.0.1:7070")
  t.eq(M.addr("http://localhost"), "localhost:80")
  t.eq(M.addr("http://[::1]:7070"), "[::1]:7070")
end)

t.test("serve_argv substitutes {project} and {addr} per element", function()
  local argv = assert(M.serve_argv(nil, { project = "/p/project.json", addr = "127.0.0.1:7070" }))
  t.eq(table.concat(argv, "|"), "blockwire|serve|-project|/p/project.json|-addr|127.0.0.1:7070")
  argv = assert(M.serve_argv({ "nix", "develop", "-c", "blockwire", "serve", "--project={project}" }, { project = "/x", addr = "a" }))
  t.eq(argv[6], "--project=/x")
end)

t.test("serve_argv keeps a hostile project path as one argument", function()
  local evil = "/tmp/my dir; rm -rf ~ $(id) `x` {addr}/project.json"
  local argv = assert(M.serve_argv(nil, { project = evil, addr = "127.0.0.1:1" }))
  t.eq(#argv, 6)
  t.eq(argv[4], evil) -- {addr} inside a value isn't substituted again
  t.eq(argv[1], "blockwire")
  argv = assert(M.serve_argv({ "x", "{project}", "{other}" }, { project = "/a%20b%1/p.json", addr = "" }))
  t.eq(argv[2], "/a%20b%1/p.json")
  t.eq(argv[3], "{other}")
end)

t.test("serve_argv refuses anything but a list of strings", function()
  for _, bad in ipairs({ "blockwire serve", {}, { cmd = "x" }, { "a", 2 }, { "" }, 42 }) do
    local argv, err = M.serve_argv(bad, { project = "p", addr = "a" })
    t.eq(argv, nil)
    t.contains(err, "serve")
  end
end)

t.test("quote_argv shows each argument the way a shell reads it back", function()
  t.eq(M.quote_argv({ "blockwire", "serve", "-project", "/a b/p.json" }), "blockwire serve -project '/a b/p.json'")
  t.eq(M.quote_argv({ "x", "it's", "" }), "x 'it'\\''s' ''")
end)

t.test("sse_parser joins chunks and splits events", function()
  local p = M.sse_parser()
  local evs = p:feed("event: rese")
  t.eq(#evs, 0)
  evs = p:feed("t\ndata: {}\n\n: ping\n\nevent: project-changed\r\ndata: \"abc\"\r\n\r\nevent: ready\n")
  t.eq(#evs, 2)
  t.eq(evs[1].event, "reset")
  t.eq(evs[2].event, "project-changed")
  t.eq(evs[2].data, "\"abc\"")
  evs = p:feed("data: {}\n\n")
  t.eq(evs[1].event, "ready")
end)

t.test("sse_parser joins multi-line data and cuts huge events", function()
  local p = M.sse_parser()
  local evs = p:feed("data: a\ndata: b\n\n")
  t.eq(evs[1].event, "message")
  t.eq(evs[1].data, "a\nb")
  local big = string.rep("x", M.SSE_MAX + 10)
  evs = p:feed("event: msg\ndata: " .. big .. "\n\nevent: ready\ndata: {}\n\n")
  t.eq(evs[1].event, "msg")
  t.eq(evs[1].truncated, true)
  t.eq(evs[2].event, "ready")
end)

t.test("route_of finds a block's route", function()
  local ix = M.index(P)
  t.eq(M.route_of(ix, "r"), "r")
  t.eq(M.route_of(ix, "o"), "r")
  t.eq(M.route_of(ix, "l"), "r")
  t.eq(M.route_of(ix, "db"), nil)
  t.eq(M.route_of(ix, "nope"), nil)
end)

return t.finish()
