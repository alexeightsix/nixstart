-- Unit tests for the WTF model. No server state is touched.
--   rex do widgets/wtf/tests/model_test.lua root="$PWD"
package.path = rex.args.root .. "/?.lua;" .. package.path
local t = require("tests.lib.t")
local m = require("widgets.wtf.model")

local FX = rex.args.root .. "/widgets/wtf/fixtures/cache"
local function fixture(path)
  local f = assert(io.open(FX .. "/" .. path))
  local s = f:read("*a")
  f:close()
  if path:match("%.json$") then return rex.json.decode(s) end
  return s
end

-- All the text of rendered lines, joined, for contains checks.
local function text(lines)
  local out = {}
  for _, line in ipairs(lines) do
    local s = ""
    for _, seg in ipairs(line) do s = s .. seg[1] end
    out[#out + 1] = s
  end
  return table.concat(out, "\n")
end

local function widest(lines)
  local w = 0
  for _, line in ipairs(lines) do
    local n = 0
    for _, seg in ipairs(line) do n = n + m.len(seg[1]) end
    if n > w then w = n end
  end
  return w
end

local NOW = m.epoch("2026-12-23T14:00:00Z")
local tickets = fixture("tickets.json").tickets
local d142 = {
  ticket = fixture("ACME-142/ticket.json"), github = fixture("ACME-142/github.json"),
  meetings = fixture("ACME-142/meetings.json"), brief = fixture("ACME-142/brief.md"),
  brief_meta = fixture("ACME-142/brief.json"),
}

print("wtf model")

t.test("len, sub and fit count code points", function()
  t.eq(m.len("abc"), 3)
  t.eq(m.len("a—b…"), 4)
  t.eq(m.sub("a—bc", 2), "a—")
  t.eq(m.fit("hello world", 6), "hello…")
  t.eq(m.fit("short", 10), "short")
  t.eq(m.fit("abc", 1), "a")
end)

t.test("wrap breaks on words, keeps paragraphs and splits long words", function()
  t.eq(m.wrap("the quick brown fox", 9), { "the quick", "brown fox" })
  t.eq(m.wrap("a\n\nb", 10), { "a", "", "b" })
  t.eq(m.wrap("abcdefghij", 4), { "abcd", "efgh", "ij" })
  t.eq(m.wrap("", 10), {})
  t.eq(m.wrap("  indented text here", 10), { "  indented", "  text", "  here" })
end)

t.test("epoch parses UTC times, dates and offsets", function()
  t.eq(m.epoch("1970-01-01T00:00:00Z"), 0)
  t.eq(m.epoch("2000-03-01"), 951868800)
  t.eq(m.epoch("2026-12-23T14:00:00.123Z"), 1798034400)
  t.eq(m.epoch("2026-12-23T16:00:00+02:00"), 1798034400)
  t.eq(m.epoch(nil), nil)
  t.eq(m.epoch("yesterday"), nil)
end)

t.test("ago describes elapsed time", function()
  t.eq(m.ago(NOW - 10, NOW), "just now")
  t.eq(m.ago(NOW - 300, NOW), "5m ago")
  t.eq(m.ago("2026-12-23T11:00:00Z", NOW), "3h ago")
  t.eq(m.ago(NOW - 86400 * 3, NOW), "3d ago")
  t.eq(m.ago(NOW - 86400 * 30, NOW), "4w ago")
  t.eq(m.ago(nil, NOW), "")
end)

t.test("ticket_id normalizes and rejects", function()
  t.eq(m.ticket_id(" acme-142 "), "ACME-142")
  t.eq(m.ticket_id("DEV-1"), "DEV-1")
  t.eq(m.ticket_id("142"), nil)
  t.eq(m.ticket_id("ACME 142"), nil)
end)

t.test("visible: open hides done and canceled tickets", function()
  local v = m.visible(tickets, "open", "", nil)
  t.eq(#v, 9)
  for _, x in ipairs(v) do t.ok(not m.is_closed(x), x.identifier .. " is open") end
  t.eq(#m.visible(tickets, "all", "", nil), 12)
end)

t.test("visible: mine needs the current user", function()
  t.eq(#m.visible(tickets, "mine", "", nil), 0)
  local mine = m.visible(tickets, "mine", "", "Sam Rivera")
  t.eq(#mine, 2, "ACME-131 is Sam's but canceled")
  t.eq(mine[1].identifier, "ACME-142")
  t.eq(#m.visible(tickets, "mine", "", "u-Sam Rivera"), 2, "matches the user id too")
end)

t.test("search matches every word across fields", function()
  t.eq(#m.visible(tickets, "all", "checkout", nil), 5, "titles and the Checkout v2 project")
  t.eq(#m.visible(tickets, "all", "bug sam", nil), 2)
  t.eq(m.visible(tickets, "all", "acme-151", nil)[1].identifier, "ACME-151")
  t.eq(#m.visible(tickets, "all", "reliability", nil), 2, "project names match")
  t.eq(#m.visible(tickets, "all", "nothing-like-this", nil), 0)
end)

t.test("initials, glyphs, styles and next_in", function()
  t.eq(m.initials("Sam Rivera"), "SR")
  t.eq(m.initials("heather@acme.dev"), "H")
  t.eq(m.initials(""), "")
  t.eq(m.status_glyph({ statusType = "started" }), "●")
  t.eq(m.status_style({ statusType = "completed" }), "ok")
  t.eq(m.next_in(m.TABS, "overview", 1), "brief")
  t.eq(m.next_in(m.TABS, "brief", -1), "overview")
  t.eq(m.clamp(9, 1, 5), 5)
  t.eq(m.clamp(3, 1, 0), 1)
end)

t.test("items unwraps Linear's windowed lists", function()
  t.eq(m.items({ page = {}, items = { 1, 2 } }), { 1, 2 })
  t.eq(m.items({ 3 }), { 3 })
  t.eq(m.items(nil), {})
end)

t.test("inline strips bold and keeps link targets", function()
  t.eq(m.inline("**In Review** and __done__"), "In Review and done")
  t.eq(m.inline("see [PR #3](https://x.y/3) now"), "see PR #3 <https://x.y/3> now")
  t.eq(m.inline("[https://a.b](https://a.b)"), "https://a.b")
  t.eq(m.inline("`code` stays"), "`code` stays")
end)

t.test("brief renders markdown headings and bullets", function()
  local s = text(m.render_brief(d142, 60, NOW))
  t.contains(s, "What it is")
  t.contains(s, "• Keep the 30s gateway timeout")
  t.contains(s, "Written by sonnet")
  t.contains(text(m.render_brief(nil, 60, NOW)), "Press r")
  t.contains(text(m.render_brief({ running = true }, 60, NOW)), "Gathering")
end)

t.test("ticket tab shows fields, relations, links, history and comments", function()
  local s = text(m.render_ticket(d142, 70, NOW))
  t.contains(s, "ACME-142 Checkout times out")
  t.contains(s, "Status: In Review (started)")
  t.contains(s, "Assignee: Sam Rivera")
  t.contains(s, "Blocks: ")
  t.contains(s, "ACME-145")
  t.contains(s, "PR #88 Batch price lookups")
  t.contains(s, "Grafana: checkout p99")
  t.contains(s, "Status history")
  t.contains(s, "Comments (2)")
  t.contains(s, "Jordan Lee")
  t.contains(s, "moved from Todo to In Progress")
  t.contains(text(m.render_ticket(nil, 70, NOW)), "Not gathered")
end)

t.test("github tab shows the PR, checks, reviews, commits and files", function()
  local s = text(m.render_github(d142, 70, NOW))
  t.contains(s, "#88 OPEN")
  t.contains(s, "Review: CHANGES_REQUESTED")
  t.contains(s, "2 passed")
  t.contains(s, "1 failed")
  t.contains(s, "FAILURE   e2e-checkout")
  t.contains(s, "on src/checkout/pricing.ts:48")
  t.contains(s, "4f1c2ad Chunk batches at 100 items")
  t.contains(s, "src/checkout/pricing.test.ts")
  local none = text(m.render_github({ github = { prs = {}, repos = {} } }, 70, NOW))
  t.contains(none, "Add github.repos")
  t.contains(text(m.render_github({ github = { error = "gh not installed" } }, 70, NOW)), "gh not installed")
end)

t.test("meetings tab shows excerpts with timestamps, and errors", function()
  local s = text(m.render_meetings(d142, 70, NOW))
  t.contains(s, "Checkout v2 standup")
  t.contains(s, "04:12 Jordan Lee")
  t.contains(s, "https://fathom.video/calls/1001?timestamp=252")
  t.contains(text(m.render_meetings({ meetings = { off = true } }, 70, NOW)), "Fathom is off")
  t.contains(text(m.render_meetings({ meetings = { error = "claude.ai Fathom isn't connected" } }, 70, NOW)), "isn't connected")
  t.contains(text(m.render_meetings({ meetings = { meetings = {} } }, 70, NOW)), "No meetings")
end)

t.test("overview lists recent tickets, PRs and commits, and problems", function()
  local s = text(m.render_overview(fixture("overview.json"), tickets, 70, NOW, { problems = { "Linear is off" } }))
  t.contains(s, "! Linear is off")
  t.contains(s, "ACME-142")
  t.contains(s, "Rate limiter middleware")
  t.contains(s, "77ab210 Bump pg driver")
  t.contains(text(m.render_overview(nil, {}, 70, NOW)), "No tickets yet")
  t.contains(text(m.render_overview({ github_error = "gh isn't signed in to GitHub" }, {}, 70, NOW)), "gh isn't signed in")
end)

t.test("rendered lines never exceed the width", function()
  for _, w in ipairs({ 30, 50, 80 }) do
    t.ok(widest(m.render_ticket(d142, w, NOW)) <= w, "ticket at " .. w)
    t.ok(widest(m.render_github(d142, w, NOW)) <= w, "github at " .. w)
    t.ok(widest(m.render_meetings(d142, w, NOW)) <= w, "meetings at " .. w)
    t.ok(widest(m.render_brief(d142, w, NOW)) <= w, "brief at " .. w)
    t.ok(widest(m.render_overview(fixture("overview.json"), tickets, w, NOW)) <= w, "overview at " .. w)
  end
end)

t.test("source_states fills in every source in order", function()
  local s = m.source_states({ steps = { { name = "github", state = "done", note = "1 PRs" } } })
  t.eq(#s, 4)
  t.eq(s[1], { name = "linear", state = "waiting", note = "" })
  t.eq(s[2].state, "done")
  t.eq(#m.source_states(nil), 4)
end)

t.test("dependency_problems names what is missing and whether gathering can work", function()
  local none = m.dependency_problems({}, false)
  t.eq({ #none.problems, none.blocked }, { 0, false })
  local gh = m.dependency_problems({ gh = true }, false)
  t.eq(gh.blocked, false, "gh alone doesn't block")
  t.contains(gh.problems[1], "gh isn't installed")
  t.contains(gh.problems[1], "gh auth login")
  local all = m.dependency_problems({ claude = true, jq = true, gh = true, setsid = true }, false)
  t.eq({ #all.problems, all.blocked }, { 4, true })
  t.contains(all.problems[1], "claude isn't installed")
  local custom = m.dependency_problems({ claude = true, jq = true, gh = true }, true)
  t.eq({ #custom.problems, custom.blocked }, { 0, false }, "a custom gatherer only needs setsid")
  t.eq(m.dependency_problems({ setsid = true }, true).blocked, true)
  local nosh = m.dependency_problems({ sh = true }, true)
  t.eq(nosh.blocked, true, "a custom gatherer still needs sh")
  t.contains(nosh.problems[1], "sh isn't installed (not on the Rex server's PATH or in the usual places)")
  t.eq(m.need_names(), { "claude", "jq", "setsid", "sh", "gh" })
end)

t.test("cached_at and context come from the files", function()
  t.eq(m.cached_at(d142), m.epoch("2026-12-23T13:53:00Z"))
  t.eq(m.cached_at(nil), nil)
  local c = m.context("ACME-142", d142, "/x/ACME-142")
  t.eq(c.cached, true)
  t.eq(c.title, "Checkout times out when the cart has more than 50 items")
  t.eq(c.links.linear, "https://linear.app/acme/issue/ACME-142")
  t.eq(c.links.prs[1].number, 88)
  t.eq(#c.links.meetings, 2)
  t.eq(c.files[4], "/x/ACME-142/brief.md")
  t.eq(c.cached_at, "2026-12-23T13:53:00Z")
  t.contains(c.brief, "## What it is")
  local empty = m.context("ACME-1", nil, "/x/ACME-1")
  t.eq(empty.cached, false)
  t.eq(empty.brief, nil)
end)

return t.finish()
