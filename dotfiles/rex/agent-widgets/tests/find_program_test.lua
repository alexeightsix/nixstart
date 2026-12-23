-- Tests for scripts/lib/find_program.lua: finding programs by absolute path
-- for plugins, whose PATH (a Rex systemd service's) can be bare.
--   rex do -s SESSION tests/find_program_test.lua root="$PWD"
package.path = rex.args.root .. "/?.lua;" .. package.path
local t = require("tests.lib.t")
local F = require("scripts.lib.find_program")

print("find_program")

local SERVICE_PATH = "/nix/store/a-coreutils/bin:/nix/store/b-grep/bin:/nix/store/c-systemd/bin"

t.test("fallback dirs: system profile, per-user, home profiles, then the usual bins, then ~/.local/bin", function()
  t.eq(F.fallback_dirs("/home/u", "u"), {
    "/run/current-system/sw/bin", "/etc/profiles/per-user/u/bin", "/home/u/.nix-profile/bin",
    "/home/u/.local/state/nix/profile/bin", "/nix/var/nix/profiles/default/bin", "/opt/homebrew/bin",
    "/usr/local/bin", "/usr/bin", "/bin", "/home/u/.local/bin",
  })
  -- Without HOME or USER, the dirs that need them are left out.
  t.eq(F.fallback_dirs(nil, ""), { "/run/current-system/sw/bin", "/nix/var/nix/profiles/default/bin",
    "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin" })
end)

t.test("find_program: absolute PATH entries first, relative ones skipped, then the fallback dirs in order", function()
  local have = { ["/run/current-system/sw/bin/curl"] = true, ["/opt/x/curl"] = true, ["/usr/bin/curl"] = true,
    ["relative/bin/curl"] = true, ["/home/u/.local/bin/claude"] = true, ["/usr/bin/claude"] = true }
  local function is_exec(f) return have[f] == true end
  local extra = F.fallback_dirs("/home/u", "u")
  -- The systemd service PATH has no curl: the NixOS system profile wins over /usr/bin.
  t.eq(F.find_program("curl", SERVICE_PATH, extra, is_exec), "/run/current-system/sw/bin/curl")
  -- A relative PATH entry never counts, even when it has the program.
  t.eq(F.find_program("curl", "relative/bin:/opt/x:/usr/bin", extra, is_exec), "/opt/x/curl")
  t.eq(F.find_program("curl", "relative/bin", {}, is_exec), nil)
  t.eq(F.find_program("curl", nil, extra, is_exec), "/run/current-system/sw/bin/curl")
  t.eq(F.find_program("curl", "/a:/b", {}, is_exec), nil)
  -- /usr/bin comes before ~/.local/bin.
  t.eq(F.find_program("claude", SERVICE_PATH, extra, is_exec), "/usr/bin/claude")
  have["/usr/bin/claude"] = nil
  t.eq(F.find_program("claude", SERVICE_PATH, extra, is_exec), "/home/u/.local/bin/claude")
end)

-- Real files: one executable, one readable without the x bit, one folder.
local dir = (rex.exec{ "mktemp", "-d" }).stdout:gsub("%s+$", "")
local function mkfile(rel, mode)
  local f = assert(io.open(dir .. "/" .. rel, "w"))
  f:write("#!/bin/sh\necho " .. rel .. "\n")
  f:close()
  assert(rex.exec{ "chmod", mode, dir .. "/" .. rel }.code == 0)
end
rex.exec{ "mkdir", "-p", dir .. "/a", dir .. "/b", dir .. "/c/tool" }
mkfile("a/tool", "644")   -- readable, not executable
mkfile("b/tool", "755")

t.test("executable: a readable file without the x bit and a folder are not programs", function()
  t.eq(F.executable(dir .. "/a/tool"), false)
  t.eq(F.executable(dir .. "/b/tool"), true)
  t.eq(F.executable(dir .. "/c/tool"), false)
  t.eq(F.executable(dir .. "/nope"), false)
end)

t.test("a `test` candidate counts only if it runs: a folder or a non-x file named test is passed over", function()
  rex.exec{ "mkdir", "-p", dir .. "/t1/test", dir .. "/t2" }
  local f = assert(io.open(dir .. "/t2/test", "w")); f:write("#!/bin/sh\nexit 0\n"); f:close()
  rex.exec{ "chmod", "644", dir .. "/t2/test" }
  t.eq(F._works_as_test(dir .. "/t1/test"), false, "a folder")
  t.eq(F._works_as_test(dir .. "/t2/test"), false, "not executable")
  t.eq(F._works_as_test(dir .. "/nope/test"), false, "missing")
  local real = F.find("test")
  t.ok(real and F._works_as_test(real), "the real test works: " .. tostring(real))
  t.eq(F.find_program("test", dir .. "/t1:" .. dir .. "/t2", { real:match("^(.*)/test$") }, F._works_as_test), real,
    "the stray ones early on the path are skipped")
end)

t.test("a finder skips the non-executable file and the folder and finds the program", function()
  local f = F.new{ path = dir .. "/a:" .. dir .. "/c:" .. dir .. "/b", extra = {} }
  t.eq(f:find("tool"), dir .. "/b/tool")
  t.eq(f:resolve({ "tool", "-x" }), { dir .. "/b/tool", "-x" })
  local r = f:exec({ "tool" })
  t.eq(r.stdout, "b/tool\n")
  local _, err = F.new{ path = dir .. "/a", extra = {} }:resolve({ "tool" })
  t.contains(err, "tool isn't on the Rex server's PATH or in the usual places")
end)

t.test("a finder caches hits, not misses, and forget drops a hit", function()
  local have, checks = { ["/x/bin/git"] = true }, 0
  local f = F.new{ path = "/w/bin:/x/bin", extra = { "/y" }, executable = function(p) checks = checks + 1; return have[p] == true end }
  t.eq(f:find("git"), "/x/bin/git")
  local n = checks
  t.eq(f:find("git"), "/x/bin/git")
  t.eq(checks, n, "a hit is cached")
  t.eq(f:find("jq"), nil)
  have["/y/jq"] = true
  t.eq(f:find("jq"), "/y/jq", "a miss is looked up again")
  have["/x/bin/git"], have["/w/bin/git"] = nil, true
  t.eq(f:find("git"), "/x/bin/git", "still cached")
  f:forget("git")
  t.eq(f:find("git"), "/w/bin/git")
  t.eq(f:missing({ "git", "jq", "gh" }), { "gh" })
  -- An absolute or relative path is used as given.
  t.eq(f:find("/opt/bin/thing"), "/opt/bin/thing")
end)

t.test("when a resolved program fails to start, the finder re-resolves and tries once more", function()
  local have = { ["/old/curl"] = true }
  local f = F.new{ path = "/old:/new", extra = {}, executable = function(p) return have[p] == true end }
  t.eq(f:find("curl"), "/old/curl")
  -- curl moves (a profile switch): the cached path no longer starts.
  have["/old/curl"], have["/new/curl"] = nil, true
  local tried = {}
  local function fake_exec(argv)
    tried[#tried + 1] = argv[1]
    if have[argv[1]] then return { ok = true, code = 0, stdout = "hi" } end
    return nil, argv[1] .. ": no such file or directory"
  end
  local r = f:run(fake_exec, { "curl", "-s" })
  t.eq(tried, { "/old/curl", "/new/curl" })
  t.eq(r.stdout, "hi")
  t.eq(f:find("curl"), "/new/curl")
  -- Gone altogether: a clear message, not a raw exec error.
  have["/new/curl"] = nil
  tried = {}
  local r2, err = f:run(fake_exec, { "curl" })
  t.eq(r2, nil)
  t.eq(tried, { "/new/curl" })
  t.contains(err, "curl isn't on the Rex server's PATH")
end)

t.test("child_path: absolute PATH entries, then the fallback dirs, without repeats", function()
  local f = F.new{ path = "rel:/a:/usr/bin:/a", extra = { "/usr/bin", "/z" } }
  t.eq(f:child_path(), "/a:/usr/bin:/z")
  t.eq(f:child_env({ K = "v" }), { K = "v", PATH = "/a:/usr/bin:/z" })
end)

t.test("the default finder finds sh and test by absolute path", function()
  t.eq(F.find("sh"):sub(1, 1), "/")
  t.eq(F.find("test"):sub(1, 1), "/")
  t.eq(F.missing({ "sh", "aw-no-such-program" }), { "aw-no-such-program" })
  t.eq(F.exec({ "sh", "-c", "echo ok" }).stdout, "ok\n")
  local r, err = F.exec({ "aw-no-such-program" })
  t.eq(r, nil)
  t.contains(err, "aw-no-such-program isn't on the Rex server's PATH")
end)

-- Tabs that run an agent (orchestrator, planner) go through the user's login
-- shell, which must set up a full PATH even when the server's is bare
-- (AGENTWIDGETS_BARE_PATH=1).
t.test("a terminal running $SHELL -lc gets a PATH with sh and git", function()
  local shell = os.getenv("SHELL") or "/bin/sh"
  local w = assert(rex.session.new_window{ focus = false, layout = rex.layout.block{
    flavor = "com.superlogical.terminal.shell",
    options = { command = { shell, "-lc", 'if command -v sh >/dev/null && command -v git >/dev/null; then echo LOGIN-PATH-OK; else echo LOGIN-PATH-BAD; fi; exec sleep 60' } } } })
  local b = assert(rex.block(w.block_ids[1]))
  b:resize{ columns = 60, rows = 6 }
  local deadline, content = os.time() + 10, ""
  repeat
    content = b:format{}.content
    if content:find("LOGIN-PATH-", 1, true) then break end
    rex.sleep(0.1)
  until os.time() > deadline
  rex.session.close_window{ window_id = w.window_id }
  t.contains(content, "LOGIN-PATH-OK")
end)

t.test("a run is repeated only when a cached path fails and re-resolving finds a different one", function()
  local have = { ["/a/tool"] = true }
  local f = F.new{ path = "/a:/b", extra = {}, executable = function(p) return have[p] == true end }
  local tried = {}
  local function failing(argv) tried[#tried + 1] = argv[1]; return nil, argv[1] .. ": exec format error" end
  -- Not from the cache: a failure is final, with fn's own error.
  local r, err = f:run(failing, { "tool" })
  t.eq({ r, tried }, { nil, { "/a/tool" } })
  t.contains(err, "exec format error")
  -- From the cache, and the same path again: not run twice.
  tried = {}
  r, err = f:run(failing, { "tool" })
  t.eq(tried, { "/a/tool" })
  t.contains(err, "exec format error")
  -- An absolute name is never cached, so never retried.
  tried = {}
  f:run(failing, { "/a/tool" })
  t.eq(tried, { "/a/tool" })
end)

t.test("child_env puts a given PATH in front of the computed one", function()
  local f = F.new{ path = "/a", extra = { "/z" } }
  t.eq(f:child_env({ PATH = "/mine/bin", K = "v" }), { K = "v", PATH = "/mine/bin:/a:/z" })
  t.eq(f:child_env({ PATH = "" }), { PATH = "/a:/z" })
  t.eq(f:child_env(), { PATH = "/a:/z" })
end)

-- Words with spaces, both quotes, ;, $, a backtick and a newline.
local NASTY = { "a b", "it's", 'say "hi"', "x; echo INJECTED", "$HOME", "`id`", "two\nlines", "" }

t.test("shell_line single-quotes every word", function()
  t.eq(F.quote_word("plain"), "'plain'")
  t.eq(F.quote_word("it's"), [['it'\''s']])
  t.eq(F.shell_line({ "claude", "--resume", "x; y" }), [['claude' '--resume' 'x; y']])
end)

t.test("login_command: $SHELL -lc when SHELL is absolute, else the finder's sh with the child PATH", function()
  local f = F.new{ path = "/a", extra = { "/z" }, executable = function(p) return p == "/z/sh" end }
  t.eq(f:login_command({ "claude", "a b" }, { shell = "/bin/zsh" }), { "/bin/zsh", "-lc", "'claude' 'a b'" })
  local want = { "/z/sh", "-c", "PATH='/a:/z'; export PATH; 'claude' 'a b'" }
  t.eq(f:login_command({ "claude", "a b" }, { shell = false }), want)
  t.eq(f:login_command({ "claude", "a b" }, { shell = "zsh" }), want, "a relative SHELL isn't used")
end)

t.test("login_command runs exactly the argv: spaces, quotes and ; stay inside their words", function()
  local sh = F.find("sh")
  local argv = { "printf", "[%s]\\n" }
  for _, w in ipairs(NASTY) do argv[#argv + 1] = w end
  local want = ""
  for _, w in ipairs(NASTY) do want = want .. "[" .. w .. "]\n" end
  -- Through sh -c (the fallback) and through a login shell.
  local r = rex.exec(F.login_command(argv, { shell = false }))
  t.eq(r.stdout, want)
  local shell = os.getenv("SHELL")
  if shell and shell:sub(1, 1) == "/" then
    r = rex.exec(F.login_command(argv))
    t.eq(r.stdout, want)
  end
  r = rex.exec({ sh, "-c", F.shell_line(argv) })
  t.eq(r.stdout, want)
  t.not_contains(r.stdout, "\nINJECTED")
end)

t.test("a terminal given login_command runs the program found on the login shell's PATH", function()
  local w = assert(rex.session.new_window{ focus = false, layout = rex.layout.block{
    flavor = "com.superlogical.terminal.shell",
    options = { command = F.login_command({ "sh", "-c", 'echo "LOGIN-RUN [$1]"; exec sleep 60', "sh", "x; y 'z'" }) } } })
  local b = assert(rex.block(w.block_ids[1]))
  b:resize{ columns = 60, rows = 6 }
  local deadline, content = os.time() + 10, ""
  repeat
    content = b:format{}.content
    if content:find("LOGIN-RUN", 1, true) then break end
    rex.sleep(0.1)
  until os.time() > deadline
  rex.session.close_window{ window_id = w.window_id }
  t.contains(content, "LOGIN-RUN [x; y 'z']")
end)

rex.exec{ "rm", "-rf", dir }
return t.finish()
