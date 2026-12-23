-- Screenshot scenes for the bookmarks pane. Run by scripts/screenshots.sh:
--   rex do -s SESSION widgets/bookmarks/screenshots.lua root="$PWD" out=widgets/bookmarks/screenshots
-- The bookmarks are written straight to the scratch file that
-- scripts/lib.sh points AGENTWIDGETS_BOOKMARKS at.
package.path = rex.args.root .. "/?.lua;" .. package.path
local svg = require("scripts.lib.term_svg")
local S = require("widgets.bookmarks.store")

assert(os.getenv("AGENTWIDGETS_BOOKMARKS"), "run through scripts/screenshots.sh")

local FLAVOR = "com.agentwidgets.bookmarks.bookmarks"
local COLS = 76
local F = rex.args.root .. "/widgets/bookmarks/tests/fixtures"
local CLAUDE_ID = "0b7c1d2e-1111-4a2b-9c3d-5e6f7a8b9c0d"
local now = os.time()

local function wait_for(b, text)
  for _ = 1, 100 do
    if b:format{}.content:find(text, 1, true) then return end
    rex.sleep(0.05)
  end
  error("screen never showed " .. text .. ":\n" .. b:format{}.content)
end

local function scene(name, options, steps, expect, rows)
  local w = assert(rex.session.new_window{ focus = false, layout = rex.layout.block{ flavor = FLAVOR, options = options } })
  local b = assert(rex.block(w.block_ids[1]))
  b:resize{ columns = COLS, rows = rows }
  if steps then steps(b) end
  wait_for(b, expect)
  rex.sleep(0.3)
  local html = b:format{ format = "html" }.content
  local path = rex.args.out .. "/" .. name .. ".svg"
  local f = assert(io.open(path, "w"))
  f:write(svg.render(html, { columns = COLS, rows = rows, title = "Bookmarks" }))
  f:close()
  rex.session.close_window{ window_id = w.window_id }
  print("wrote " .. path)
end

local function keys(b, ...)
  local parts = {}
  for i, k in ipairs({ ... }) do parts[i] = { key = k } end
  b:input{ parts = parts }
end

-- Bookmarks from a few days of work with three agents. The panes are gone,
-- so nothing here depends on live sessions.
local function bm(t)
  t.block_id = t.block_id or ("block:01a2a0fe-0000-7000-8000-" .. string.format("%012d", math.random(1, 1e9)))
  t.tags = t.tags or {}
  return t
end
local BOOKMARKS = {
  bm{ id = "2bd1a0001", created_at = now - 3 * 86400, agent = "gemini", repo = "/work/cache-service", session_label = "cache",
    text = "The cache TTL defaults to 300 seconds; set CACHE_TTL to change it.", tags = { "config" } },
  bm{ id = "2bd1a0002", created_at = now - 26 * 3600, agent = "codex", repo = "/work/auth", session_label = "auth",
    text = "Run scripts/rotate-keys.sh with the new key id, then restart the token\nservice. Old tokens stay valid for one hour.",
    tags = { "ops", "keys" }, note = "do this monthly" },
  bm{ id = "2bd1a0003", created_at = now - 5 * 3600, cwd = "/work/web", repo = "/work/web", session_label = "web",
    text = "FAIL test/e2e/checkout.spec.ts > applies the discount code\n  Expected: 90.00\n  Received: 100.00",
    tags = { "flaky" }, context = { before = { "$ npm run test:e2e", "PASS test/e2e/login.spec.ts" }, after = { "Tests: 1 failed, 41 passed" } } },
  bm{ id = "2bd1a0004", created_at = now - 40 * 60, agent = "claude", repo = "/work/app", session_label = "app",
    agent_session = CLAUDE_ID, transcript = F .. "/claude/projects/-work-app/" .. CLAUDE_ID .. ".jsonl", message_id = "a-3",
    text = "Found it. The session cookie is checked before it is refreshed, so an\nexpired cookie sends you to /login, which sees the old cookie and sends\nyou back.",
    tags = { "auth", "bug" }, note = "root cause of the redirect loop" },
  bm{ id = "2bd1a0005", created_at = now - 8 * 60, agent = "claude", repo = "/work/app", session_label = "app",
    text = "The migration is safe to run twice: it checks for the column first.", tags = { "db" } },
}

os.remove(S.path())
for _, x in ipairs(BOOKMARKS) do S.append(x) end

-- 1. The list, with the newest selected and its preview.
scene("list", {}, nil, "safe to run twice", 18)

-- 2. Filtered to one agent with the / key.
scene("filtered", {}, function(b)
  keys(b, "/")
  wait_for(b, "Filter")
  b:input{ parts = { { text = "agent:claude" }, { key = "enter" } } }
end, "2 of 5", 14)

-- 3. A Claude bookmark opened with space: its message in the transcript.
scene("transcript", {}, function(b)
  keys(b, "j", "space")
end, "from the transcript", 24)

-- 4. A bookmark without an agent: the saved text and its context.
scene("saved-text", {}, function(b)
  keys(b, "j", "j", "space")
end, "saved text", 13)

-- 5. Adding a note with the e key.
scene("note", {}, function(b)
  keys(b, "j", "j", "j", "j", "e")
  wait_for(b, "Note")
  b:input{ parts = { { text = "staging uses 60 seconds" } } }
end, "staging uses 60", 14)

-- 6. Nothing bookmarked yet.
os.remove(S.path())
scene("empty", {}, nil, "No bookmarks yet", 7)
