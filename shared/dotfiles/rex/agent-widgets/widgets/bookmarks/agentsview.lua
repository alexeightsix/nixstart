-- Open a bookmark in agentsview (github.com/kenn-io/agentsview), a local web
-- UI for reading and searching coding agent sessions. Bookmarks stays the
-- terminal-native capture-and-jump tool; agentsview is where you read a
-- whole session or search across them.
--
--   A.base_url(raw?)                  -> base URL, or nil, err (loopback only)
--   A.session_id(bm)                  -> agentsview session id, or nil, err
--   A.find_ordinal(doc, uuid)         -> ordinal of the message whose source_uuid is uuid
--   A.ordinal(base, sid, uuid, fetch) -> ordinal, or nil (and err when fetching failed)
--   A.session_url(base, sid, ordinal) -> <base>/sessions/<sid>[?msg=<ordinal>]
--   A.link(bm, { base?, fetch? })     -> { url, session_id, ordinal? }, or nil, err
--   A.alive(base)                     -> true when agentsview answers /api/ping
--   A.open(url)                       -> true, or nil, err (xdg-open, detached)
--   A.open_argv(url)                  -> the argv A.open runs, or nil, err
--   A.programs()                      -> { curl, setsid, xdg-open }: absolute paths, or nil
--
-- Settings, from the environment of the Rex server:
--   AGENTWIDGETS_AGENTSVIEW_URL    base URL, default http://127.0.0.1:8090. Must be
--                                  127.0.0.1, localhost or [::1]; anything else is refused.
--   AGENTWIDGETS_AGENTSVIEW_TOKEN  optional bearer token. curl reads it from its
--                                  environment (--variable), so it never appears in argv.
--
-- Every command runs as an argv list through A.run, which finds the program by
-- absolute path (scripts/lib/find_program.lua: the Rex service's PATH can be
-- bare) and runs it with rex.exec; A.find looks a program up. Tests replace
-- A.run and A.find or pass their own fetch. Calls that wait can't run inside pcall, so
-- nothing here waits inside one.

local here = (... or ""):match("^(.*)%.agentsview$") or (debug.getinfo(1, "S").source:match("^@?(.-)/[^/]+%.lua$") or "widgets/bookmarks"):gsub("/", ".")
local F = require(here:gsub("widgets%.bookmarks$", "") .. "scripts.lib.find_program")

local A = {}

A.DEFAULT_URL = "http://127.0.0.1:8090"
A.TOKEN_ENV = "AGENTWIDGETS_AGENTSVIEW_TOKEN"
A.PAGE = 1000     -- agentsview's largest page of messages
A.MAX_PAGES = 20

local LOOPBACK = { ["127.0.0.1"] = true, ["localhost"] = true, ["[::1]"] = true }

local function env(k)
  local v = os.getenv(k)
  if v and v ~= "" then return v end
end

function A.run(argv, opts) return F.exec(argv, opts) end
function A.find(name) return F.find(name) end

-- The agentsview base URL, checked: http or https, a loopback host, an
-- optional port and an optional plain path. No user, query or fragment.
function A.base_url(raw)
  raw = raw or env("AGENTWIDGETS_AGENTSVIEW_URL") or A.DEFAULT_URL
  raw = raw:match("^%s*(.-)%s*$")
  local scheme, authority, path = raw:match("^(%a[%w+.-]*)://([^/?#]*)(.*)$")
  if not scheme then return nil, "the agentsview URL \"" .. raw .. "\" is not a URL" end
  scheme = scheme:lower()
  if scheme ~= "http" and scheme ~= "https" then
    return nil, "the agentsview URL \"" .. raw .. "\" must start with http:// or https://"
  end
  local host, port = authority:match("^(%[[^%]]*%])(.*)$")
  if not host then host, port = authority:match("^([^:]*)(.*)$") end
  host = host:lower()
  if not LOOPBACK[host] then
    return nil, "agentsview must run on this machine (127.0.0.1, localhost or [::1]), not \"" .. authority .. "\""
  end
  if port ~= "" and not port:match("^:%d%d?%d?%d?%d?$") then
    return nil, "the agentsview URL \"" .. raw .. "\" has a bad port"
  end
  if path ~= "" and not path:match("^/[%w%-._~/]*$") then
    return nil, "the agentsview URL \"" .. raw .. "\" may only have a plain path, without a query"
  end
  return scheme .. "://" .. host .. port .. path:gsub("/+$", "")
end

-- A session id that is safe in a URL path: starts with a letter or digit, and
-- holds only letters, digits and . _ : -. Never a "/".
function A.valid_id(id)
  return type(id) == "string" and #id <= 200 and id:match("^[%w][%w._:%-]*$") ~= nil
end

-- agentsview's id for the bookmark's session. Claude Code sessions keep their
-- own id there.
function A.session_id(bm)
  if bm.agent ~= "claude" then
    return nil, "agentsview links are made for Claude Code bookmarks only"
  end
  local sid = bm.agent_session
  if not sid or sid == "" then return nil, "this bookmark has no agent session to open" end
  if not A.valid_id(sid) then return nil, "refusing the session id \"" .. tostring(sid) .. "\": it isn't a plain id" end
  return sid
end

function A.session_url(base, sid, ordinal)
  local url = base .. "/sessions/" .. sid
  if ordinal then url = url .. "?msg=" .. string.format("%d", ordinal) end
  return url
end

function A.messages_url(base, sid, from, limit)
  return base .. "/api/v1/sessions/" .. sid .. "/messages?direction=asc&from=" .. (from or 0) .. "&limit=" .. (limit or A.PAGE)
end

-- Find the message whose source_uuid (Claude Code's uuid) is `uuid` in a
-- decoded messages response. Returns its ordinal, or nil.
function A.find_ordinal(doc, uuid)
  if type(doc) ~= "table" or type(doc.messages) ~= "table" or not uuid then return nil end
  for _, m in ipairs(doc.messages) do
    if type(m) == "table" and m.source_uuid == uuid and tonumber(m.ordinal) then return tonumber(m.ordinal) end
  end
end

local function decode(body)
  local ok, doc = pcall(rex.json.decode, body)
  if ok and type(doc) == "table" then return doc end
end

-- GET a URL with curl: -s, -m 5, -f (an HTTP error is a failure). The token,
-- when set, goes in from curl's environment, not its argv.
function A.curl(url, timeout)
  local argv = { "curl", "-s", "-f", "-m", tostring(timeout or 5) }
  if env(A.TOKEN_ENV) then
    argv[#argv + 1] = "--variable"
    argv[#argv + 1] = "%" .. A.TOKEN_ENV
    argv[#argv + 1] = "--expand-header"
    argv[#argv + 1] = "Authorization: Bearer {{" .. A.TOKEN_ENV .. "}}"
  end
  argv[#argv + 1] = url
  return argv
end

function A.fetch(url)
  local r, err = A.run(A.curl(url, 5))
  if type(r) ~= "table" then return nil, "curl could not run: " .. tostring(err) end
  if not r.ok then return nil, "agentsview did not answer " .. url .. " (curl exit " .. tostring(r.code) .. ")" end
  return r.stdout or ""
end

-- The ordinal of the message with source_uuid `uuid`, paging through the
-- session. fetch(url) returns the body, or nil and an error.
function A.ordinal(base, sid, uuid, fetch)
  fetch = fetch or A.fetch
  local from = 0
  for _ = 1, A.MAX_PAGES do
    local body, err = fetch(A.messages_url(base, sid, from, A.PAGE))
    if not body then return nil, err end
    local doc = decode(body)
    if not doc then return nil, "agentsview sent something that isn't JSON" end
    local ord = A.find_ordinal(doc, uuid)
    if ord then return ord end
    local msgs = type(doc.messages) == "table" and doc.messages or {}
    local last = msgs[#msgs] and tonumber(msgs[#msgs].ordinal)
    if #msgs < A.PAGE or not last then return nil end
    from = last + 1
  end
  return nil
end

-- The agentsview URL for a bookmark: its session, at its message when
-- agentsview knows it.
function A.link(bm, o)
  o = o or {}
  local base, err = o.base, nil
  if not base then
    base, err = A.base_url()
    if not base then return nil, err end
  end
  local sid, serr = A.session_id(bm)
  if not sid then return nil, serr end
  local ordinal, ferr
  if bm.message_id then ordinal, ferr = A.ordinal(base, sid, bm.message_id, o.fetch) end
  return { url = A.session_url(base, sid, ordinal), session_id = sid, ordinal = ordinal, warning = ferr }
end

-- Whether agentsview answers at base: /api/ping gives 2xx, or 401/403 when
-- it wants a token (it's still running). Another server on the port answers
-- 404 there, which doesn't count. One second at most.
function A.alive(base)
  local r = A.run{ "curl", "-s", "-o", "/dev/null", "-w", "%{http_code}", "-m", "1", base .. "/api/ping" }
  local code = type(r) == "table" and tonumber((r.stdout or ""):match("^%d%d%d$")) or 0
  return (code >= 200 and code < 300) or code == 401 or code == 403
end

-- The argv that opens url in the browser: xdg-open by absolute path, under
-- `setsid -f` when there is one (setsid detaches it, because a command
-- rex.exec starts is ended when the callback that started it returns).
-- Returns argv, or nil, err when xdg-open can't be found.
function A.open_argv(url)
  local xdg = A.find("xdg-open")
  if not xdg then return nil, F.message("xdg-open") .. ", so no browser can be opened" end
  local setsid = A.find("setsid")
  if setsid then return { setsid, "-f", xdg, url } end
  return { xdg, url }
end

-- Open a URL in the user's browser. xdg-open is a shell script that runs
-- more programs, so it gets a full PATH (F.child_env), not the server's.
function A.open(url)
  if type(url) ~= "string" or not url:match("^https?://") then return nil, "not a web URL: " .. tostring(url) end
  local argv, aerr = A.open_argv(url)
  if not argv then return nil, aerr end
  local opts = { env = F.child_env() }
  local r, err = A.run(argv, opts)
  if type(r) ~= "table" and #argv == 4 then r, err = A.run({ argv[3], url }, opts) end
  if type(r) ~= "table" then return nil, "xdg-open could not run: " .. tostring(err) end
  if not r.ok then return nil, "xdg-open failed: " .. ((r.stderr or ""):match("[^\n]+") or ("exit " .. tostring(r.code))) end
  return true
end

-- Where each program the agentsview link needs was found (nil: not found).
function A.programs()
  return { curl = A.find("curl"), setsid = A.find("setsid"), ["xdg-open"] = A.find("xdg-open") }
end

return A
