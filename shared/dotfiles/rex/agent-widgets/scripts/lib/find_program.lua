-- Find programs by absolute path, for code that runs in a Rex plugin.
--
-- A plugin's PATH is the Rex server's, and a Rex server run as a systemd user
-- service gets coreutils, findutils, grep, sed and systemd only: no sh, curl,
-- git, docker, claude, setsid. `rex.exec{ "curl", ... }` then fails in real
-- use while every test passes (the test server inherits your shell's PATH).
-- So never exec a bare name from a plugin: resolve it here.
--
--   local F = require(root .. "scripts.lib.find_program")
--   F.find("curl")                 -> "/run/current-system/sw/bin/curl", or nil
--   F.exec({ "git", "-C", d, "status" }, opts)  -- rex.exec with argv[1] resolved;
--                                    nil, F.message("git") when it can't be found
--   F.start(argv, opts)            -- the same for rex.exec.start
--   F.resolve(argv)                -> a copy with argv[1] absolute, or nil, message
--   F.missing({ "claude", "jq" })  -> the names that can't be found ({} when none)
--   F.message(name)                -> "NAME isn't on the Rex server's PATH or in …"
--   F.child_path()                 -> a PATH for children: the server's PATH, then
--                                     the fallback dirs (for shell scripts)
--   F.child_env(extra?)            -> { ...extra, PATH = F.child_path() } for opts.env; an
--                                     extra.PATH goes in front of the computed PATH
--   F.login_command(argv)          -> a terminal `command` that runs argv through the
--                                     user's login shell ($SHELL -lc '…'), so the user's
--                                     PATH order wins; without an absolute $SHELL, the
--                                     finder's sh with PATH = F.child_path()
--   F.shell_line(argv)             -> argv as one shell line, each word single-quoted
--   F.forget(name?)                -- drop a cached path (every path when nil)
--
-- Rules: the absolute entries of PATH first (relative ones are skipped), then
-- F.fallback_dirs in order. A file counts only when it is a regular file the
-- server user may execute (`test -f F -a -x F`, run through rex.exec with an
-- absolute `test`); a readable file without the x bit is skipped. Found paths
-- are cached; a miss isn't, so installing a program later needs no restart.
-- When a cached path fails to start, its cache entry is dropped and it is
-- looked up again; it is run a second time only when that finds a different
-- path.
--
-- F.find, F.exec and F.start call rex.exec, which can't wait inside pcall: call
-- them outside any pcall. F.find_program and F.fallback_dirs are pure.

local F = {}

-- Where to look for a program the server's PATH lacks, in order.
function F.fallback_dirs(home, user)
  local dirs = { "/run/current-system/sw/bin" }
  if user and user ~= "" then dirs[#dirs + 1] = "/etc/profiles/per-user/" .. user .. "/bin" end
  if home and home ~= "" then
    dirs[#dirs + 1] = home .. "/.nix-profile/bin"
    dirs[#dirs + 1] = home .. "/.local/state/nix/profile/bin"
  end
  for _, d in ipairs({ "/nix/var/nix/profiles/default/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin" }) do
    dirs[#dirs + 1] = d
  end
  -- Claude Code's own installer puts claude here.
  if home and home ~= "" then dirs[#dirs + 1] = home .. "/.local/bin" end
  return dirs
end

-- The absolute path of program `name`: the first absolute dir of `path` (a
-- ":"-separated PATH), then of `extra`, where is_exec(file) is true; or nil.
function F.find_program(name, path, extra, is_exec)
  for dir in (path or ""):gmatch("[^:]+") do
    if dir:sub(1, 1) == "/" and is_exec(dir .. "/" .. name) then return dir .. "/" .. name end
  end
  for _, dir in ipairs(extra or {}) do
    if is_exec(dir .. "/" .. name) then return dir .. "/" .. name end
  end
  return nil
end

function F.message(name)
  return tostring(name) .. " isn't on the Rex server's PATH or in the usual places"
    .. " (/run/current-system/sw/bin, ~/.nix-profile/bin, /usr/local/bin, /usr/bin, ~/.local/bin)"
end

local function readable(file)
  local f = io.open(file, "rb")
  if not f then return false end
  f:close()
  return true
end

-- The `test` program, by absolute path. A candidate counts only when running
-- it works (`T -x T` exits 0), so a folder or a non-executable file named
-- `test` early on PATH is passed over instead of making every later lookup
-- fail. Only a working one is cached; a miss is looked up again next time.
local test_bin
function F._works_as_test(file)
  if not readable(file) then return false end
  local r = rex.exec({ file, "-x", file })
  return type(r) == "table" and r.code == 0
end
local function find_test()
  if not test_bin then
    test_bin = F.find_program("test", os.getenv("PATH"),
      F.fallback_dirs(os.getenv("HOME"), os.getenv("USER")), F._works_as_test)
  end
  return test_bin
end

-- Whether file is a regular file the server user may execute. Without
-- rex.exec (plain Lua) or a `test` program, readable is the best it can do.
function F.executable(file)
  if not readable(file) then return false end
  local t = rex and rex.exec and find_test()
  if not t then return true end
  local r = rex.exec({ t, "-f", file, "-a", "-x", file })
  return type(r) == "table" and r.code == 0
end

local Finder = {}
Finder.__index = Finder

-- A finder over a given PATH and fallback dirs. opts (all optional):
--   path        the PATH to search (default: os.getenv("PATH"))
--   extra       the fallback dirs (default: F.fallback_dirs(HOME, USER))
--   executable  fn(file) -> bool (default: F.executable)
function F.new(opts)
  opts = opts or {}
  return setmetatable({
    path = opts.path or os.getenv("PATH") or "",
    extra = opts.extra or F.fallback_dirs(os.getenv("HOME"), os.getenv("USER")),
    executable = opts.executable or F.executable,
    cache = {},
  }, Finder)
end

function Finder:find(name)
  if type(name) ~= "string" or name == "" then return nil end
  if name:find("/", 1, true) then return name end
  local hit = self.cache[name]
  if hit then return hit end
  hit = F.find_program(name, self.path, self.extra, self.executable)
  self.cache[name] = hit
  return hit
end

function Finder:forget(name)
  if name then self.cache[name] = nil else self.cache = {} end
end

function Finder:resolve(argv)
  local bin = self:find(argv[1])
  if not bin then return nil, F.message(argv[1]) end
  local out = { bin }
  for i = 2, #argv do out[i] = argv[i] end
  return out
end

-- Run fn(resolved_argv, opts) (rex.exec or rex.exec.start). When a path that
-- came from the cache can't start, forget it and look again; run once more
-- only when that finds a different path (a profile switch moved it).
function Finder:run(fn, argv, opts)
  local name = argv[1]
  local cached = type(name) == "string" and self.cache[name] ~= nil
  local a, err = self:resolve(argv)
  if not a then return nil, err end
  local r, rerr = fn(a, opts)
  if r == nil and cached then
    self:forget(name)
    local b = self:resolve(argv)
    if not b then return nil, F.message(name) end
    if b[1] ~= a[1] then r, rerr = fn(b, opts) end
  end
  return r, rerr
end

function Finder:exec(argv, opts) return self:run(rex.exec, argv, opts) end
function Finder:start(argv, opts) return self:run(rex.exec.start, argv, opts) end

function Finder:missing(names)
  local out = {}
  for _, n in ipairs(names) do
    if not self:find(n) then out[#out + 1] = n end
  end
  return out
end

-- PATH for a child: this finder's absolute PATH entries, then the fallback
-- dirs, without repeats (the same order find uses).
function Finder:child_path()
  local seen, out = {}, {}
  local function add(d)
    if d:sub(1, 1) == "/" and not seen[d] then seen[d] = true; out[#out + 1] = d end
  end
  for d in self.path:gmatch("[^:]+") do add(d) end
  for _, d in ipairs(self.extra) do add(d) end
  return table.concat(out, ":")
end

-- extra.PATH, when given, goes in front of the computed PATH.
function Finder:child_env(extra)
  local env = {}
  for k, v in pairs(extra or {}) do env[k] = v end
  local path = self:child_path()
  if type(env.PATH) == "string" and env.PATH ~= "" and path ~= "" then
    env.PATH = env.PATH .. ":" .. path
  elseif type(env.PATH) ~= "string" or env.PATH == "" then
    env.PATH = path
  end
  return env
end

-- One word for a POSIX shell: always single-quoted, a ' inside as '\''.
function F.quote_word(s)
  return "'" .. (tostring(s):gsub("'", "'\\''")) .. "'"
end

-- argv as one shell line that runs exactly that argv.
function F.shell_line(argv)
  local out = {}
  for i, s in ipairs(argv) do out[i] = F.quote_word(s) end
  return table.concat(out, " ")
end

-- A terminal `command` that runs argv through the user's login shell:
-- { $SHELL, "-lc", "'argv1' 'argv2' …" }, so the user's own PATH order wins
-- (~/.local/bin/claude over a stale /usr/local/bin/claude) and a
-- `#!/usr/bin/env node` program finds node. When $SHELL is unset or not
-- absolute: the finder's sh, with PATH = child_path() set in the line.
-- opts (tests only): shell (false: as if unset), sh.
function Finder:login_command(argv, opts)
  opts = opts or {}
  local shell = opts.shell
  if shell == nil then shell = os.getenv("SHELL") end
  local line = F.shell_line(argv)
  if type(shell) == "string" and shell:sub(1, 1) == "/" then return { shell, "-lc", line } end
  local sh = opts.sh or self:find("sh") or "sh"
  return { sh, "-c", "PATH=" .. F.quote_word(self:child_path()) .. "; export PATH; " .. line }
end

-- The plugin-wide finder, made on first use.
local default
function F.default()
  if not default then default = F.new() end
  return default
end

for _, m in ipairs({ "find", "forget", "resolve", "exec", "start", "missing", "child_path", "child_env", "login_command" }) do
  F[m] = function(...) local d = F.default(); return d[m](d, ...) end
end

return F
