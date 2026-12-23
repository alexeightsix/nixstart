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

return t.finish()
