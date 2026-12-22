-- Minimal test helpers for `rex do` scripts (Lua 5.1).
--
--   local t = require("tests.lib.t")
--   t.test("adds an item", function() t.eq(1 + 1, 2) end)
--   return t.finish()          -- prints a summary, exits 1 on failure

local T = { passed = 0, failed = 0, failures = {} }

local function show(v)
  if type(v) == "table" and rex and rex.json then
    return rex.json.encode(v) or tostring(v)
  end
  return type(v) == "string" and string.format("%q", v) or tostring(v)
end

local function deep_eq(a, b)
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return a == b end
  for k, v in pairs(a) do if not deep_eq(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

function T.eq(got, want, msg)
  if not deep_eq(got, want) then
    error((msg and msg .. ": " or "") .. "got " .. show(got) .. ", want " .. show(want), 2)
  end
end

function T.ok(v, msg)
  if not v then error(msg or "expected a true value", 2) end
  return v
end

function T.contains(haystack, needle, msg)
  if type(haystack) ~= "string" or not haystack:find(needle, 1, true) then
    error((msg and msg .. ": " or "") .. "expected " .. show(needle) .. " in:\n" .. tostring(haystack), 2)
  end
end

function T.not_contains(haystack, needle, msg)
  if type(haystack) == "string" and haystack:find(needle, 1, true) then
    error((msg and msg .. ": " or "") .. "did not expect " .. show(needle) .. " in:\n" .. haystack, 2)
  end
end

-- Expect fn to raise an error whose message contains `want`.
function T.raises(fn, want)
  local ok, err = pcall(fn)
  if ok then error("expected an error containing " .. show(want), 2) end
  if want and not tostring(err):find(want, 1, true) then
    error("expected an error containing " .. show(want) .. ", got " .. show(tostring(err)), 2)
  end
end

function T.test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    T.passed = T.passed + 1
    print("  ok    " .. name)
  else
    T.failed = T.failed + 1
    T.failures[#T.failures + 1] = name
    print("  FAIL  " .. name .. "\n        " .. tostring(err):gsub("\n", "\n        "))
  end
end

function T.finish()
  print(string.format("%d passed, %d failed", T.passed, T.failed))
  if T.failed > 0 and rex and rex.stop then rex.stop(1) end
  return { passed = T.passed, failed = T.failed }
end

return T
