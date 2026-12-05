--!nonstrict
-- One D-Bus subscriber per plugin; panel instances share plugin-local state.
local running = false
local nextAttempt = 0
local failures = 0
local pending = nil
local bytes = 0
local function start()
  if running or os.time() < nextAttempt then
    return
  end
  running = true
  local script = noctalia.pluginDir() .. "/dbus-client.py"
  local quoted = "'" .. script:gsub("'", "'\\''") .. "'"
  local command = "python3 -u -B " .. quoted .. "; printf '\n{\"disconnected\":true}\n'"
  local accepted = noctalia.runStream(command, function(line)
    local ok, snapshot = pcall(noctalia.json.decode, line)
    if not ok or type(snapshot) ~= "table" then
      return
    end
    if snapshot.event == "begin" then
      pending = { ready = snapshot.ready == true, revision = snapshot.revision, entries = {} }
      bytes = #line
    elseif snapshot.event == "entries" and pending ~= nil and type(snapshot.entries) == "table" then
      bytes = bytes + #line
      if bytes > 16 * 1024 * 1024 or #pending.entries + #snapshot.entries > 20000 then
        pending = nil
        return
      end
      for _, entry in ipairs(snapshot.entries) do
        pending.entries[#pending.entries + 1] = entry
      end
    elseif snapshot.event == "end" and pending ~= nil then
      if pending.ready then
        failures = 0
      end
      noctalia.state.set("desktop-entries.state", pending)
      pending = nil
    elseif snapshot.disconnected then
      pending = nil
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
