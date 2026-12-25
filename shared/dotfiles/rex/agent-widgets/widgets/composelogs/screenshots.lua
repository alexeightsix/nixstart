-- Screenshot scenes for Compose logs. Run by scripts/screenshots.sh:
--   rex do -s SESSION widgets/composelogs/screenshots.lua root="$PWD" out=widgets/composelogs/screenshots
--
-- The live scenes start three small containers of their own, labelled as
-- compose project "shopdemo" (services api, worker, cache), from an image
-- that is already present, and remove them at the end. Without Docker only
-- the "needs settings" scene is written.
package.path = rex.args.root .. "/?.lua;" .. package.path
local svg = require("scripts.lib.term_svg")

local FLAVOR = "com.agentwidgets.composelogs.composelogs"
local COLS, ROWS = 96, 18

local function wait_for(b, text, secs)
  local deadline = os.time() + (secs or 15)
  repeat
    if b:format{}.content:find(text, 1, true) then return end
    rex.sleep(0.1)
  until os.time() > deadline
  error("screen never showed " .. text .. ":\n" .. b:format{}.content)
end

local function open(options, rows)
  local w = assert(rex.session.new_window{ focus = false, layout = rex.layout.block{ flavor = FLAVOR, options = options } })
  local b = assert(rex.block(w.block_ids[1]))
  b:resize{ columns = COLS, rows = rows or ROWS }
  return b, w.window_id
end

local function shoot(name, b, rows)
  rex.sleep(0.4)
  local html = b:format{ format = "html" }.content
  local path = rex.args.out .. "/" .. name .. ".svg"
  local f = assert(io.open(path, "w"))
  f:write(svg.render(html, { columns = COLS, rows = rows or ROWS, title = "Compose logs" }))
  f:close()
  print("wrote " .. path)
end

-- 1. Nothing to follow: the help, with an example widgets.json entry.
do
  local b, w = open({ dir = "/home/me/src/shop" }, 16)
  wait_for(b, "needs settings")
  shoot("needs-settings", b, 16)
  rex.session.close_window{ window_id = w }
end

local function docker(...)
  local r, err = rex.exec({ "docker", ... })
  return r and r.ok, r and (r.stdout .. r.stderr) or err
end

local image
if docker("info", "--format", "{{.ServerVersion}}") then
  for _, img in ipairs({ "busybox:latest", "alpine:latest", "valkey/valkey:9.1.3" }) do
    if docker("image", "inspect", "--format", "{{.Id}}", img) then image = img break end
  end
end
if not image then
  print("skipping the live scenes: no docker, or no small image present")
  return
end

local PROJECT = "shopdemo"
local scripts = {
  api = [[
trap 'exit 0' TERM
echo "api listening on :8080"
i=0
while true; do
  i=$((i+1))
  case $((i % 7)) in
    0) echo "{\"level\":\"error\",\"msg\":\"payment failed\",\"order\":$i,\"err\":{\"code\":\"card_declined\"}}" ;;
    1|4) echo "{\"level\":\"info\",\"msg\":\"GET /orders/$i\",\"status\":200,\"ms\":$((i % 40 + 3))}" ;;
    2) echo "{\"level\":\"debug\",\"msg\":\"cache hit\",\"key\":\"order:$i\"}" ;;
    3) echo "{\"level\":\"warn\",\"msg\":\"slow query\",\"ms\":$((i * 13 % 900 + 300)),\"table\":\"orders\"}" ;;
    5) echo "{\"level\":30,\"msg\":\"user signed in\",\"user\":\"u$i\"}" ;;
    6) echo "{\"severity\":\"INFO\",\"message\":\"health ok\",\"uptime_s\":$i}" ;;
  esac
  sleep 0.35
done
]],
  worker = [[
trap 'exit 0' TERM
n=0
while true; do
  n=$((n+1))
  echo "INFO  picked up job $n from queue default"
  sleep 0.3
  if [ $((n % 4)) -eq 0 ]; then echo "WARN  job $n retried (attempt 2)"; fi
  if [ $((n % 7)) -eq 0 ]; then echo "ERROR job $n failed: connection reset by peer" >&2; fi
  echo "DEBUG job $n done in $((n % 17 + 2))ms"
  sleep 0.4
done
]],
  cache = [[
trap 'exit 0' TERM
echo "1:M * Server initialized"
echo "1:M * Ready to accept connections tcp"
while true; do sleep 1.5; echo "1:M - Accepted 172.18.0.4:51234"; done
]],
}
local names = {}
for _, svc in ipairs({ "api", "worker", "cache" }) do
  local name = "aw-composelogs-shot-" .. svc
  docker("rm", "-f", name)
  assert(docker("run", "-d", "--name", name, "--label", "com.docker.compose.project=" .. PROJECT,
    "--label", "com.docker.compose.service=" .. svc, "--entrypoint", "sh", image, "-c", scripts[svc]))
  names[svc] = name
end
rex.sleep(9)

-- 2. A running project, followed live.
local b, w = open({ project = PROJECT, tail = 200 })
wait_for(b, "3 running")
wait_for(b, "payment failed")
shoot("following", b)

-- 3. With times, filtered to errors and warnings of two services.
b:call("set_timestamps", { on = true })
b:call("set_filter", { services = { "api", "worker" }, search = "/[EW][RA][RN]/" })
wait_for(b, "search /[EW][RA][RN]/")
shoot("filtered", b)
assert(b:call("set_filter", { services = { "api", "worker", "cache" }, search = "" }))
b:call("set_timestamps", { on = false })

-- 4. A service exited, the view paused.
docker("stop", "-t", "1", names.cache)
wait_for(b, "1 exited", 15)
b:call("pause")
rex.sleep(2)
wait_for(b, "new")
shoot("exited-paused", b)
rex.session.close_window{ window_id = w }

-- 5. The stack is down.
for _, n in pairs(names) do docker("rm", "-f", n) end
local b2, w2 = open({ project = PROJECT }, 10)
wait_for(b2, "isn't running", 15)
shoot("not-running", b2, 10)
rex.session.close_window{ window_id = w2 }
