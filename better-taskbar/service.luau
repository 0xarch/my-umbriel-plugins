--!nonstrict
-- Better Taskbar service - one Umbriel event stream, one pin list, one action queue.
--
-- A native compositor subscription keeps the newest windows/workspaces snapshot
-- for every bar widget, without a CLI child or a plugin reconnect timer.
-- The host owns reconnect/backoff and releases subscriptions on entry teardown.
-- Pins are persisted under the plugin data directory.

local STATE_KEY = "better-taskbar.state"
local REQUEST_KEY = "better-taskbar.request"
local subscriptionId = nil
local available = false
local windows = {}
local workspaces = {}
local errorText = nil
local pins = {}

local function pinsPath()
  local dir = noctalia.pluginDataDir()
  if dir == nil then
    return nil
  end
  return dir .. "/pins.json"
end

local function copyStringList(value)
  local out = {}
  if type(value) == "table" then
    for _, item in ipairs(value) do
      if type(item) == "string" and item ~= "" then
        table.insert(out, item)
      end
    end
  end
  return out
end

local function savePins()
  local path = pinsPath()
  if path == nil then
    return
  end
  local encoded = noctalia.json.encode(pins)
  if encoded ~= nil then
    noctalia.writeFile(path, encoded)
  end
end

-- Desktop identities and icon paths are resolved by the shared D-Bus owner.
local catalogStreaming = false
local MAX_PENDING_ACTIONS = 64
local catalogRevision = nil
local catalogReady = false
local appInfo, appMissing = {}, {}
local pendingActions = {}
local publish = nil
local drainingActions = false
local catalogGeneration = 0
local resolving = false
local requested = {}

local function stripDesktopId(value)
  local id = string.lower(value)
  return string.sub(id, -8) == ".desktop" and string.sub(id, 1, -9) or id
end

local function resolve(key)
  local lowered = string.lower(key)
  if appInfo[lowered] ~= nil then return appInfo[lowered] end
  if catalogReady and not appMissing[lowered] then requested[key] = true; noctalia.setUpdateInterval(16) end
  return nil
end

local function withDesktopInfo(key, onDone)
  if type(key) ~= "string" or key == "" then return end
  if catalogReady and (resolve(key) ~= nil or appMissing[string.lower(key)]) then
    onDone(resolve(key))
  elseif #pendingActions < MAX_PENDING_ACTIONS then
    table.insert(pendingActions, { key = key, callback = onDone })
  else
    onDone(nil)
  end
end

local function drainPendingActions()
  if not catalogReady then return end
  drainingActions = true
  for _ = 1, math.min(8, #pendingActions) do
    local action = table.remove(pendingActions, 1)
    local info = resolve(action.key)
    if info ~= nil or appMissing[string.lower(action.key)] then action.callback(info)
    else table.insert(pendingActions, action) end
  end
  drainingActions = false
  noctalia.setUpdateInterval((#pendingActions > 0 or next(requested) ~= nil) and 16 or 3000)
end

local function acceptCatalog(value)
  if type(value) ~= "table" then return end
  if value.revision == catalogRevision and (value.ready == true) == catalogReady then return end
  catalogGeneration = catalogGeneration + 1
  catalogRevision = value.revision
  catalogReady = value.ready == true
  appInfo, appMissing, requested = {}, {}, {}
  noctalia.setUpdateInterval(catalogReady and 16 or 3000)
  if publish ~= nil then publish() end
end

local function requestIdentities()
  if resolving or not catalogReady then return end
  local keys = {}
  for key in pairs(requested) do
    keys[#keys + 1] = key
    requested[key] = nil
    if #keys >= 256 then break end
  end
  if #keys == 0 then noctalia.setUpdateInterval(#pendingActions > 0 and 16 or 3000); return end
  resolving = true
  noctalia.setUpdateInterval(3000)
  local generation = catalogGeneration
  local accepted = noctalia.runAsync({ "python3", "-B", noctalia.pluginDir() .. "/dbus-client.py",
    "--resolve", noctalia.json.encode(keys) }, function(result)
    resolving = false
    if generation ~= catalogGeneration then
      noctalia.setUpdateInterval(catalogReady and 16 or 3000)
      return
    end
    result = result or {}
    local ok, data = pcall(noctalia.json.decode, result.stdout or "")
    if result.exitCode == 0 and ok and type(data) == "table" then
      for _, key in ipairs(keys) do
        local info = data[string.lower(key)]
        if type(info) == "table" then appInfo[string.lower(key)] = info
        else appMissing[string.lower(key)] = true end
      end
      if publish ~= nil then publish() end
      noctalia.setUpdateInterval((next(requested) ~= nil or #pendingActions > 0) and 16 or 3000)
    else
      for _, key in ipairs(keys) do requested[key] = true end
    end
  end)
  if not accepted then
    resolving = false
    for _, key in ipairs(keys) do requested[key] = true end
  end
end

local function appDisplayName(appId)
  local info = appInfo[string.lower(appId)]
  if type(info) == "table" and type(info.name) == "string" and info.name ~= "" then
    return info.name
  end
  return appId
end

local function loadPins()
  local path = pinsPath()
  if path ~= nil and noctalia.fileExists(path) then
    local raw = noctalia.readFile(path)
    if raw ~= nil and raw ~= "" then
      local decoded = noctalia.json.decode(raw)
      if type(decoded) == "table" then
        pins = copyStringList(decoded)
        return
      end
    end
  end
  -- No saved list yet: follow the plugin setting until the first pin action
  -- writes one. Saving here would freeze the setting at its first value.
  pins = copyStringList(noctalia.getConfig("pinned"))
end

-- Resolve identities before publishing so consumers receive one coherent snapshot.
publish = function()
  if drainingActions then return end
  if catalogReady then
    for _, window in ipairs(windows) do
      if type(window.app_id) == "string" and window.app_id ~= "" then resolve(window.app_id) end
    end
    for _, pin in ipairs(pins) do resolve(pin) end
  end
  noctalia.state.set(STATE_KEY, {
    available = available,
    windows = windows,
    workspaces = workspaces,
    pins = pins,
    apps = appInfo,
    error = errorText,
  })
end

local function resetSnapshot()
  available = false
  windows = {}
  workspaces = {}
end

local function onEvent(event, data)
  if event == "reset" then
    resetSnapshot()
    if errorText == nil then
      errorText = noctalia.tr("error.stream_closed")
    end
    publish()
    return
  end
  if event == "error" then
    errorText = type(data) == "string" and data ~= "" and data or noctalia.tr("error.stream_closed")
    publish()
    return
  end
  if event == "windows" and type(data) == "table" then
    windows = data
  elseif event == "workspaces" and type(data) == "table" then
    workspaces = data
  else
    return
  end
  available = true
  errorText = nil
  publish()
end

local function syncSubscription()
  if noctalia.compositor.name() ~= "umbriel" then
    if subscriptionId ~= nil then
      noctalia.compositor.unsubscribe(subscriptionId)
      subscriptionId = nil
    end
    resetSnapshot()
    errorText = nil
    return
  end
  if subscriptionId ~= nil then
    return
  end
  subscriptionId = noctalia.compositor.subscribe({ events = { "windows", "workspaces" } }, onEvent)
  if subscriptionId == nil then
    errorText = noctalia.tr("error.stream_failed")
  end
end

local function runAction(request)
  local accepted = noctalia.umbriel.action(request, function(ok, err)
    if not ok then
      noctalia.notifyError(noctalia.tr("notify.action_failed", { action = request.action }), err)
    end
  end)
  if not accepted then
    noctalia.notifyError(noctalia.tr("notify.action_failed", { action = request.action }))
  end
end

local function setPins(nextPins)
  pins = copyStringList(nextPins)
  savePins()
  publish()
end

-- Index of the pin matching this app id or its resolved desktop id, 0 if none.
local function pinIndexFor(appId, info)
  local targets = { stripDesktopId(appId) }
  if type(info) == "table" and type(info.id) == "string" then
    table.insert(targets, stripDesktopId(info.id))
  end
  for index, pin in ipairs(pins) do
    local pinned = stripDesktopId(pin)
    for _, target in ipairs(targets) do
      if pinned == target then
        return index
      end
    end
  end
  return 0
end

local function removePinAt(index)
  local nextPins = {}
  for i, pin in ipairs(pins) do
    if i ~= index then
      table.insert(nextPins, pin)
    end
  end
  setPins(nextPins)
end

local function launchApp(appId)
  if type(appId) ~= "string" or appId == "" then
    return
  end
  withDesktopInfo(appId, function(info)
    if info == nil then
      noctalia.notifyError(noctalia.tr("notify.launch_failed", { app = appDisplayName(appId) }))
      return
    end
    -- Like Launchpad, launch desktop applications without a callback. The
    -- callback overload captures stdout/stderr and enforces a command timeout;
    -- a launcher that stays running can then be killed with its process group.
    -- Desktop launchers preserve Terminal, Path and D-Bus activation semantics.
    if type(info.id) == "string" and info.id ~= "" and noctalia.commandExists("gtk-launch") then
      if noctalia.runAsync({ "gtk-launch", info.id }) then return end
    end
    if type(info.path) == "string" and info.path ~= "" and noctalia.commandExists("gio") then
      if noctalia.runAsync({ "gio", "launch", info.path }) then return end
    end
    noctalia.notifyError(noctalia.tr("notify.launch_failed", { app = appDisplayName(appId) }))
  end)
end

-- Pin/unpin. Pinning stores the resolved desktop id, so a pin always names an
-- entry that exists and can be launched; window class names that resolve to
-- nothing are refused instead of writing a dead entry.
local function togglePin(appId)
  if type(appId) ~= "string" or appId == "" then
    return
  end
  local removed = pinIndexFor(appId, appInfo[string.lower(appId)])
  if removed > 0 then
    removePinAt(removed)
    return
  end
  withDesktopInfo(appId, function(info)
    if info == nil then
      noctalia.notifyError(noctalia.tr("notify.pin_failed", { app = appDisplayName(appId) }))
      return
    end
    local existing = pinIndexFor(appId, info)
    if existing > 0 then
      removePinAt(existing)
      return
    end
    local nextPins = {}
    for _, pin in ipairs(pins) do
      table.insert(nextPins, pin)
    end
    table.insert(nextPins, info.id)
    setPins(nextPins)
  end)
end

local function movePin(appId, direction)
  if type(appId) ~= "string" or appId == "" then
    return
  end
  if direction ~= "left" and direction ~= "right" then
    return
  end
  local idx = pinIndexFor(appId, appInfo[string.lower(appId)])
  if idx == 0 then
    return
  end
  local targetIdx = direction == "left" and idx - 1 or idx + 1
  if targetIdx < 1 or targetIdx > #pins then
    return
  end
  local nextPins = {}
  for i = 1, #pins do
    if i == idx then
      table.insert(nextPins, pins[targetIdx])
    elseif i == targetIdx then
      table.insert(nextPins, pins[idx])
    else
      table.insert(nextPins, pins[i])
    end
  end
  setPins(nextPins)
end

noctalia.state.watch(REQUEST_KEY, function(value)
  if type(value) ~= "table" then
    return
  end
  if value.kind == "pins" and type(value.pins) == "table" then
    setPins(value.pins)
    return
  end
  if value.kind == "toggle-pin" then
    togglePin(value.app_id)
    return
  end
  if value.kind == "pin-move" then
    movePin(value.app_id, value.direction)
    return
  end
  if value.kind == "launch" then
    launchApp(value.app_id)
    return
  end
  if type(value.request) == "table" and type(value.request.action) == "string" then
    runAction(value.request)
  end
end)

function onConfigChanged()
  -- A fresh install with no pins file follows the setting. Once the user pins
  -- something from the menu, the saved list is authoritative.
  loadPins()
  syncSubscription()
  publish()
end

local catalogAssembly = nil
local function catalogLine(line)
  local ok, value = pcall(noctalia.json.decode, line)
  if not ok or type(value) ~= "table" then catalogAssembly = nil; return end
  if value.event == "desktop-catalog-client-ended" then
    catalogStreaming = false
    catalogAssembly = nil
    acceptCatalog({ ready = false })
    return
  end
  if value.event == "begin" then
    catalogAssembly = { revision = value.revision, ready = value.ready == true, entries = {}, bytes = #line }
  elseif catalogAssembly ~= nil then
    catalogAssembly.bytes = catalogAssembly.bytes + #line
    if catalogAssembly.bytes > 16 * 1024 * 1024 then catalogAssembly = nil; return end
    if value.event == "entries" then
      if type(value.entries) ~= "table" or #catalogAssembly.entries + #value.entries > 20000 then
        catalogAssembly = nil
        return
      end
      for _, entry in ipairs(value.entries) do
        if type(entry) ~= "table" or type(entry.id) ~= "string"
          or (entry.name ~= nil and type(entry.name) ~= "string")
          or (entry.path ~= nil and type(entry.path) ~= "string") then
          catalogAssembly = nil
          return
        end
        table.insert(catalogAssembly.entries, entry)
      end
    elseif value.event == "end" then
      local complete = catalogAssembly
      catalogAssembly = nil
      acceptCatalog(complete)
    else
      catalogAssembly = nil
    end
  end
end

local function startCatalogClient()
  if catalogStreaming then return end
  local script = noctalia.pluginDir() .. "/dbus-client.py"
  local quoted = "'" .. string.gsub(script, "'", "'\"'\"'") .. "'"
  local command = "python3 -u -B " .. quoted .. " --compact"
    .. [[; printf '\n{"event":"desktop-catalog-client-ended"}\n']]
  catalogStreaming = noctalia.runStream(command, catalogLine)
end

function update()
  -- Only restart a terminated helper. D-Bus owner changes stay inside Gio's
  -- persistent watcher; ordinary catalog updates never create a process.
  startCatalogClient()
  if catalogReady then
    for _, action in ipairs(pendingActions) do resolve(action.key) end
  end
  requestIdentities()
  if catalogReady and #pendingActions > 0 then
    drainPendingActions()
    publish()
  end
end

noctalia.setUpdateInterval(3000)
loadPins()
syncSubscription()
publish()
startCatalogClient()
