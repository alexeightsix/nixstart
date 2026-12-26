-- Unit tests for the planner model. No server state is touched.
--   rex do widgets/planner/tests/model_test.lua root="$PWD"
package.path = rex.args.root .. "/?.lua;" .. package.path
local t = require("tests.lib.t")
local m = require("widgets.planner.model")

print("planner model")

local PLAN = table.concat({
  "# Ship the planner",
  "",
  "Prose stays exactly as it is.",
  "",
  "## Build",
  "- [x] Parse PROJECT.md",
  "- [~] Write it back",
  "  - [ ] Keep formatting",
  "- [!] Review: waiting on the PM",
  "",
  "```md",
  "- [ ] not a task (in a code block)",
  "```",
  "",
  "## Ship",
  "* [X] Screenshots",
  "1. [ ] Tag a release",
  "- [ ]",
  "- not a task",
  "",
}, "\n")

local function doc() return m.parse(PLAN) end

t.test("parse finds the title, sections and items with statuses", function()
  local d = doc()
  t.eq(d.title, "Ship the planner")
  t.eq(#d.sections, 2)
  t.eq({ d.sections[1].title, d.sections[2].title }, { "Build", "Ship" })
  local got = {}
  for i, it in ipairs(d.items) do got[i] = it.status .. ":" .. it.section .. ":" .. it.text end
  t.eq(got, {
    "done:Build:Parse PROJECT.md", "doing:Build:Write it back", "todo:Build:Keep formatting",
    "blocked:Build:Review: waiting on the PM", "done:Ship:Screenshots", "todo:Ship:Tag a release",
  })
end)

t.test("parse skips code blocks, empty tasks and plain bullets; nested items get depth", function()
  local d = doc()
  t.eq(#d.items, 6)
  t.eq(d.items[3].depth, 1)
  t.eq(d.items[2].depth, 0)
  t.eq(d.items[3].line, 8)
end)

t.test("parse handles an empty file and a file with no headings", function()
  t.eq(#m.parse("").items, 0)
  local d = m.parse("- [ ] one\n- [x] two")
  t.eq(d.title, nil)
  t.eq({ d.items[1].section, d.items[2].status }, { "", "done" })
  t.eq(d.trailing_newline, false)
end)

t.test("serialize round-trips untouched text byte for byte", function()
  t.eq(m.serialize(doc()), PLAN)
  local crlf = "# T\r\n- [ ] a\r\n"
  t.eq(m.serialize(m.parse(crlf)), crlf)
end)

t.test("edit_status changes only the mark character", function()
  local d = doc()
  t.ok(m.edit_status(d, d.items[1], "blocked"))
  t.ok(m.edit_status(d, d.items[3], "doing"))
  t.ok(m.edit_status(d, d.items[6], "done"))
  local out = m.serialize(d)
  t.contains(out, "- [!] Parse PROJECT.md")
  t.contains(out, "  - [~] Keep formatting")
  t.contains(out, "1. [x] Tag a release")
  local before, after = {}, {}
  for l in PLAN:gmatch("[^\n]*") do before[#before + 1] = l end
  for l in out:gmatch("[^\n]*") do after[#after + 1] = l end
  local diffs = 0
  for i = 1, #before do if before[i] ~= after[i] then diffs = diffs + 1 end end
  t.eq(diffs, 3, "exactly three lines changed")
end)

t.test("edit_status keeps an X when the item stays done, and rejects unknown statuses", function()
  local d = doc()
  m.edit_status(d, d.items[5], "done")
  t.contains(m.serialize(d), "* [X] Screenshots")
  local ok, err = m.edit_status(d, d.items[5], "later")
  t.eq(ok, nil)
  t.contains(err, "use one of: todo, doing, blocked, done")
end)

t.test("edit_text replaces the text and keeps the marker, indent and CR", function()
  local d = doc()
  m.edit_text(d, d.items[3], "Keep  all  formatting")
  t.contains(m.serialize(d), "  - [ ] Keep  all  formatting\n")
  local c = m.parse("- [ ] a\r\n")
  m.edit_text(c, c.items[1], "b")
  t.eq(m.serialize(c), "- [ ] b\r\n")
  local ok, err = m.edit_text(d, d.items[1], "  ")
  t.eq({ ok, err }, { nil, "edit needs new_text" })
end)

t.test("remove_line deletes the item's line only", function()
  local d = doc()
  m.remove_line(d, d.items[4])
  local out = m.serialize(d)
  t.not_contains(out, "Review: waiting")
  t.contains(out, "  - [ ] Keep formatting\n\n```md")
end)

t.test("insert_item into an existing section goes after its last item, with its bullet", function()
  local d = doc()
  local line = m.insert_item(d, { text = "Release notes", section = "Ship" })
  local out = m.serialize(d)
  t.eq(d.lines[line], "* [ ] Release notes")
  t.contains(out, "- not a task\n* [ ] Release notes\n", "after the list, including its plain bullets")
end)

t.test("insert_item after a nested last item skips past its children", function()
  local d = m.parse("## A\n- [ ] one\n  - [ ] child\n\n## B\n- [ ] two\n")
  m.insert_item(d, { text = "new", section = "A", status = "doing" })
  t.eq(m.serialize(d), "## A\n- [ ] one\n  - [ ] child\n- [~] new\n\n## B\n- [ ] two\n")
end)

t.test("insert_item with no section uses the last item's section", function()
  local d = m.parse("## A\n- [ ] one\n\n## B\n- [ ] two\n\nNotes.\n")
  m.insert_item(d, { text = "three" })
  t.eq(m.serialize(d), "## A\n- [ ] one\n\n## B\n- [ ] two\n- [ ] three\n\nNotes.\n")
end)

t.test("insert_item creates a missing section at the end", function()
  local d = m.parse("# T\n\n## A\n- [ ] one\n")
  m.insert_item(d, { text = "later", section = "Backlog" })
  t.eq(m.serialize(d), "# T\n\n## A\n- [ ] one\n\n## Backlog\n\n- [ ] later\n")
end)

t.test("insert_item into a section with subsections stays in the section's own items", function()
  local d = m.parse("## Build\n- [ ] a\n### Backend\n- [ ] b\n")
  m.insert_item(d, { text = "new", section = "Build" })
  t.eq(m.serialize(d), "## Build\n- [ ] a\n- [ ] new\n### Backend\n- [ ] b\n")
  local e = m.parse("## Build\n### Backend\n- [ ] b\n")
  m.insert_item(e, { text = "new", section = "Build" })
  t.eq(m.serialize(e), "## Build\n\n- [ ] new\n### Backend\n- [ ] b\n")
  t.eq(m.parse(m.serialize(e)).items[1].section, "Build")
end)

t.test("insert_item into an empty section goes below its heading", function()
  local d = m.parse("## A\n\n## B\n- [ ] two\n")
  m.insert_item(d, { text = "first", section = "A" })
  t.eq(m.serialize(d), "## A\n\n- [ ] first\n\n## B\n- [ ] two\n")
end)

t.test("insert_item into an empty file, and after a given item", function()
  local d = m.parse("")
  m.insert_item(d, { text = "only" })
  t.eq(m.serialize(d), "- [ ] only\n")
  local e = m.parse("- [ ] a\n  - [ ] a1\n- [ ] b\n")
  m.insert_item(e, { text = "after a", after = e.items[1] })
  t.eq(m.serialize(e), "- [ ] a\n  - [ ] a1\n- [ ] after a\n- [ ] b\n")
end)

t.test("insert_item rejects empty text and bad statuses", function()
  local d = m.parse("## Build\n## Bugs\n")
  t.eq({ m.insert_item(d, { text = " " }) }, { nil, "an item needs non-empty text" })
  local _, err = m.insert_item(d, { text = "x", status = "maybe" })
  t.contains(err, "unknown status")
end)

t.test("sections match by exact name only; any other name creates that section", function()
  local d = m.parse("## Build tooling\n- [ ] a\n\n## Bugs\n- [ ] b\n")
  m.insert_item(d, { text = "x", section = "Build" })
  d = m.parse(m.serialize(d))
  m.insert_item(d, { text = "y", section = "bugs" })
  d = m.parse(m.serialize(d))
  m.insert_item(d, { text = "z", section = "  Bugs " })
  t.eq(m.serialize(d), "## Build tooling\n- [ ] a\n\n## Bugs\n- [ ] b\n- [ ] z\n\n## Build\n\n- [ ] x\n\n## bugs\n\n- [ ] y\n")
  t.eq(m.find_section(d, "Build tooling"), 1)
  t.eq({ m.find_section(d, "Build tool") }, { nil, 'no section "Build tool"' })
end)

t.test("numbered lists stay numbered: the next number, with the same delimiter", function()
  local d = m.parse("## Steps\n1. [x] one\n2. [ ] two\n   - [ ] detail\n\n## Other\n1) [ ] a\n")
  m.insert_item(d, { text = "three", section = "Steps" })
  d = m.parse(m.serialize(d))  -- line numbers moved; the planner re-parses between inserts too
  m.insert_item(d, { text = "b", section = "Other" })
  t.eq(m.serialize(d), "## Steps\n1. [x] one\n2. [ ] two\n   - [ ] detail\n3. [ ] three\n\n## Other\n1) [ ] a\n2) [ ] b\n")
  local e = m.parse("1. [ ] a\n2. [ ] b\n")
  m.insert_item(e, { text = "a2", after = e.items[1] })
  t.eq(m.serialize(e), "1. [ ] a\n2. [ ] a2\n2. [ ] b\n", "after an item: its number plus one (renderers renumber)")
end)

t.test("apply keeps ids across edits, renames and moves", function()
  local st = {}
  m.apply(st, m.parse("- [ ] a\n- [ ] b\n- [ ] c\n"))
  t.eq({ st.items[1].id, st.items[2].id, st.items[3].id, st.next_id }, { 1, 2, 3, 4 })
  -- b moved to the top, c renamed in place, d added.
  m.apply(st, m.parse("- [x] b\n- [ ] a\n- [ ] c!\n- [ ] d\n"))
  t.eq({ st.items[1].text, st.items[1].id, st.items[1].done }, { "b", 2, true })
  t.eq(st.items[2].id, 1)
  t.eq({ st.items[3].text, st.items[3].id }, { "c!", 3 }, "renamed in place: matched by line")
  t.eq(st.items[4].id, 4)
  t.eq(st.title, "PROJECT.md")
end)

t.test("the checklist model's find, counts and filter work on planner state", function()
  local st = m.apply({}, doc())
  local i, it = m.find(st, { text = "write" })
  t.eq({ i, it.text }, { 2, "Write it back" })
  t.eq({ m.counts(st) }, { 2, 6 })
  t.eq(m.status_counts(st), { todo = 2, doing = 1, blocked = 1, done = 2 })
  m.set_filter(st, { status = "done" })
  t.eq(#m.visible(st), 2)
  t.eq(m.snapshot(st).filter, "done")
  t.eq(m.snapshot(st).sections, { "Build", "Ship" })
end)

t.test("parse_log reads JSON lines newest first, skips bad lines and caps the count", function()
  local text = '{"ts":1,"agent":"claude","session_id":"a","event":"started"}\n'
    .. 'not json\n{"ts":2,"agent":"codex","session_id":"b","event":"resumed","parent":"pm"}\n'
    .. '{"no":"id"}\n{"ts":3,"session_id":"c"}\n'
  local log = m.parse_log(text, rex.json.decode)
  t.eq(#log, 3)
  t.eq({ log[1].session_id, log[1].agent, log[1].event, log[1].parent }, { "c", "claude", "started", "user" })
  t.eq({ log[2].agent, log[2].parent }, { "codex", "pm" })
  t.eq(#m.parse_log(text, rex.json.decode, 2), 2)
  t.eq(#m.parse_log("", rex.json.decode), 0)
end)

t.test("log helpers: path, ago, short id", function()
  t.eq(m.log_path("/r/sub/PROJECT.md"), "/r/sub/.project-log.jsonl")
  t.eq({ m.ago(100, 130), m.ago(0, 300), m.ago(0, 7200), m.ago(0, 200000), m.ago(nil, 1) }, { "30s", "5m", "2h", "2d", "?" })
  t.eq(m.short_id("4f1a3114-1715-4296"), "4f1a3114")
end)

t.test("resume_command per agent, and unsafe ids are refused", function()
  t.eq(m.resume_command({ agent = "claude", session_id = "abc-1", cwd = "/r" }), { command = "claude --resume abc-1", cwd = "/r" })
  t.eq(m.resume_command({ agent = "codex", session_id = "abc", cwd = "" }).command, "codex resume abc")
  t.eq(m.resume_command({ agent = "gemini", session_id = "abc", cwd = "/r" }).command, "gemini --resume abc")
  t.eq({ m.resume_command({ agent = "claude", session_id = "x; rm -rf /" }) }, { nil, "bad session id" })
  t.eq({ m.resume_command({ agent = "claude", session_id = "--dangerously-skip-permissions" }) }, { nil, "bad session id" })
  t.eq({ m.resume_command({ agent = "codex", session_id = "-x" }) }, { nil, "bad session id" })
  t.eq({ m.resume_command({ agent = "claude", session_id = "" }) }, { nil, "bad session id" })
  local _, err = m.resume_command({ agent = "other", session_id = "x" })
  t.contains(err, "can't resume")
end)

t.test("session_locator names the transcript and a search per agent", function()
  local direct, find = m.session_locator({ agent = "claude", session_id = "id1", transcript = "/t/id1.jsonl" }, "/h")
  t.eq(direct, "/t/id1.jsonl")
  t.eq((m.session_locator({ agent = "claude", session_id = "id1", transcript = "/etc/passwd" }, "/h")), nil)
  t.eq(select("#", m.session_locator({ agent = "gemini", session_id = "-e" }, "/h")), 2)
  t.eq((select(2, m.session_locator({ agent = "gemini", session_id = "-e" }, "/h"))), nil)
  t.eq(find[2], "/h/.claude/projects")
  t.eq(find[6], "id1.jsonl")
  _, find = m.session_locator({ agent = "codex", session_id = "id2" }, "/h")
  t.eq({ find[2], find[4] }, { "/h/.codex/sessions", "*id2*.jsonl" })
  _, find = m.session_locator({ agent = "gemini", session_id = "id3" }, "/h")
  t.eq(find[#find], "/h/.gemini/tmp")
end)

return t.finish()
