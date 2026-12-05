--!nonstrict
-- Keep the D-Bus owner alive without tight restart loops on missing Python/Gio.
local running = false
local nextAttempt = 0
local failures = 0
local function start()
  if running or os.time() < nextAttempt then
    return
  end
  running = true
  local script = noctalia.pluginDir() .. "/dbus-service.py"
  local quoted = "'" .. script:gsub("'", "'\\''") .. "'"
  local command = "python3 -u -B " .. quoted .. "; printf '\n{\"disconnected\":true}\n'"
  local accepted = noctalia.runStream(command, function(line)
    if line == '{"disconnected":true}' then
      running = false
      failures = math.min(failures + 1, 6)
      nextAttempt = os.time() + math.min(60, 2 ^ failures)
    end
  end)
  if not accepted then
    running = false
    failures = math.min(failures + 1, 6)
    nextAttempt = os.time() + math.min(60, 2 ^ failures)
  end
end
function update()
  start()
end
noctalia.setUpdateInterval(1000)
start()
