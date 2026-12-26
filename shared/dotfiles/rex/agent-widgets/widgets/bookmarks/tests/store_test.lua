-- Tests for the bookmarks store's lock and writes, on files in a scratch
-- folder. Touches no server state.
--   rex do widgets/bookmarks/tests/store_test.lua root="$PWD"
package.path = rex.args.root .. "/?.lua;" .. package.path
local t = require("tests.lib.t")
local S = require("widgets.bookmarks.store")

local dir = assert(rex.exec{ "mktemp", "-d" }).stdout:gsub("%s+$", "")
local path = dir .. "/bookmarks.jsonl"
local lockdir = path .. ".lock"

local function exists(p)
  local r = rex.exec{ "test", "-e", p }
  return r.code == 0
end

local function take_lock(at)
  assert(rex.exec{ "mkdir", lockdir }.code == 0)
  local f = assert(io.open(lockdir .. "/at", "w"))
  f:write(tostring(at))
  f:close()
end

local function leftovers()
  local r = rex.exec{ "sh", "-c", 'ls -a "$1" | grep -c "\\.stale\\." || true', "sh", dir }
  return tonumber(r.stdout:match("%d+")) or 0
end

print("bookmarks store")

S.append({ id = "a1", created_at = 1, text = "one", tags = {} }, path)
S.append({ id = "b2", created_at = 2, text = "two", tags = {} }, path)

t.test("update changes the file and releases the lock", function()
  local r, err = S.update(function(list) list[1].note = "hi" return list[1] end, path)
  t.eq({ r.note, err }, { "hi", nil })
  t.eq(S.load(path)[1].note, "hi")
  t.ok(not exists(lockdir), "no lock left")
end)

t.test("a failed write releases the lock and leaves the file as it was", function()
  local before = S.load(path)
  local sig = S.signature(path)
  -- A value JSON can't hold makes the write fail halfway.
  local r, err = S.update(function(list) list[2].bad = function() end return list[2] end, path)
  t.eq(r, nil)
  t.contains(err, "can't write")
  t.ok(not exists(lockdir), "the lock was released")
  t.eq(S.load(path), before, "the file is unchanged")
  t.eq(S.signature(path), sig, "the generation didn't move")
  t.eq(leftovers(), 0)
  local tmp = rex.exec{ "sh", "-c", 'ls "$1" | grep -c "\\.tmp" || true', "sh", dir }
  t.eq(tonumber(tmp.stdout:match("%d+")), 0, "no temporary file left")
  -- The next write works.
  t.ok(S.update(function(list) return list[2] end, path), "a later update gets the lock")
end)

t.test("_break_stale removes a stale lock and leaves nothing behind", function()
  take_lock(os.time() - 60)
  t.eq(S._break_stale(lockdir), true)
  t.ok(not exists(lockdir), "the stale lock is gone")
  t.eq(leftovers(), 0, "the moved lock was removed")
end)

t.test("_break_stale puts back a lock that turns out to be fresh", function()
  -- Another writer saw the old lock stale too, broke it and took a new one
  -- before this writer moved it.
  take_lock(os.time())
  t.eq(S._break_stale(lockdir), false)
  local f = assert(io.open(lockdir .. "/at", "r"), "the fresh lock is back in place")
  t.eq(tonumber(f:read("*l")), os.time(), "with its time")
  f:close()
  t.eq(leftovers(), 0)
  rex.exec{ "rm", "-rf", lockdir }
end)

t.test("_break_stale of a lock that is already gone does nothing", function()
  t.eq(S._break_stale(lockdir), false)
  t.eq(leftovers(), 0)
end)

t.test("a writer breaks a stale lock and writes", function()
  take_lock(os.time() - 60)
  local r = S.update(function(list) list[1].note = "after stale" return list[1] end, path)
  t.eq(r and r.note, "after stale")
  t.ok(not exists(lockdir))
  t.eq(leftovers(), 0)
end)

t.test("a lock with no time goes stale by the folder's age", function()
  assert(rex.exec{ "mkdir", lockdir }.code == 0)
  assert(rex.exec{ "touch", "-d", "@" .. tostring(os.time() - 60), lockdir }.code == 0)
  local r = S.update(function(list) return list[1] end, path)
  t.ok(r, "the update got the lock")
  t.ok(not exists(lockdir))
end)

rex.exec{ "rm", "-rf", dir }
return t.finish()
