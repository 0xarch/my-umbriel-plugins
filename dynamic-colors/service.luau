--!nonstrict
-- One service owns generation; helpers never publish or reload the live theme.
local NAME = "generated"
local running = false
local completed = nil
local observed = nil
local due = 0
local nextPoll = 0
local failures = 0
local retryAt = 0
local applyRequested = false
local sequence = 0
local hookCount = 0
local lastHookAt = nil
local checkSource = "startup"
local detectedBy = "none"
local lastGenerationMs = nil
local lastReloadMs = nil
local phase = "idle"
local stamps = {}
local schemeCache = nil

local function report(message)
  noctalia.log("dynamic-colors: " .. message)
end

local function status()
  local age = lastHookAt and tostring(math.floor(noctalia.nowMs() - lastHookAt)) .. "ms" or "never"
  local message = "version=0.2.0 phase=" .. phase .. " hooks=" .. tostring(hookCount)
    .. " last_hook_age=" .. age .. " detected_by=" .. detectedBy
    .. " generation_ms=" .. tostring(lastGenerationMs or "unknown")
    .. " reload_ms=" .. tostring(lastReloadMs or "unknown")
  report(message)
  noctalia.notify("Dynamic Colors diagnostics", message)
end

local function configDirectory()
  local base = noctalia.getenv("NOCTALIA_CONFIG_HOME")
  if not base or base == "" then base = noctalia.getenv("XDG_CONFIG_HOME") end
  if not base or base == "" then base = noctalia.expandPath("~/.config") end
  return base .. "/noctalia"
end

local function stamp(path, slot)
  local info = noctalia.fileInfo(path)
  local exists = info ~= nil and not info.isDir
  local previous = stamps[slot]
  -- fileInfo converts between clocks using two now() samples. An unchanged
  -- file can acquire tiny mtime differences; stringifying those causes false
  -- invalidations. Keep the accepted baseline and tolerate sub-ms noise rather
  -- than rounding into buckets (which can jitter across a bucket boundary).
  if previous and previous.path == path and previous.exists == exists then
    if not exists or (previous.size == info.size and math.abs(previous.mtime - info.mtime) <= 0.001) then
      return tostring(previous.revision)
    end
  end
  local revision = previous and previous.revision + 1 or 1
  stamps[slot] = {
    path = path, exists = exists, revision = revision,
    size = exists and info.size or nil,
    mtime = exists and info.mtime or nil,
  }
  return tostring(revision)
end

local function snapshot()
  local connector = noctalia.getConfig("output") or ""
  if connector == "" then
    local names = {}
    for _, output in ipairs(noctalia.outputs()) do table.insert(names, output.name) end
    table.sort(names)
    connector = names[1]
  end
  if not connector then return nil end
  local image = noctalia.wallpaperPath(connector)
  if not image or image == "" then return nil end
  local scheme = noctalia.getConfig("scheme_file") or ""
  if scheme == "" then scheme = noctalia.pluginDir() .. "/schemes/generated.json" end
  scheme = noctalia.expandPath(scheme)
  local schemeStamp = stamp(scheme, "scheme")
  if not schemeCache or schemeCache.path ~= scheme or schemeCache.stamp ~= schemeStamp then
    local contents = noctalia.readFile(scheme)
    local ok, decoded = pcall(noctalia.json.decode, contents or "")
    local algorithm = nil
    if ok and type(decoded) == "table" and decoded.version == 2 and type(decoded.algorithm) == "string" then
      algorithm = decoded.algorithm
      if algorithm:sub(1, 1) ~= "/" and algorithm:sub(1, 1) ~= "~" then
        algorithm = (scheme:match("^(.*)/") or ".") .. "/" .. algorithm
      end
      algorithm = noctalia.expandPath(algorithm)
    end
    schemeCache = { path = scheme, stamp = schemeStamp, algorithm = algorithm }
  end
  local algorithm = schemeCache.algorithm or ""
  local algorithmStamp = algorithm ~= "" and stamp(algorithm, "algorithm") or "none"
  local key = noctalia.json.encode({ connector, image, stamp(image, "image"), scheme, schemeStamp, algorithm, algorithmStamp })
  return { key = key, image = image, scheme = scheme }
end

local function selected()
  return noctalia.getSetting("theme.source") == "custom"
    and noctalia.getSetting("theme.custom_palette") == NAME
end

local function failed(message)
  running = false
  phase = "failed"
  failures = failures + 1
  retryAt = noctalia.nowMs() + 10000 * failures
  report(message .. " (attempt " .. tostring(failures) .. "/3)")
end

local function launch(job)
  running = true
  phase = "generating"
  local started = noctalia.nowMs()
  report("generation started; detected_by=" .. detectedBy .. " job=" .. tostring(sequence + 1))
  local directory = configDirectory() .. "/palettes"
  local ok, err = noctalia.mkdirAll(directory)
  if not ok then failed("cannot create palette directory: " .. tostring(err)); return end
  sequence = sequence + 1
  local candidate = directory .. "/.generated-dynamic-colors-"
    .. tostring(noctalia.nowMs()) .. "-" .. tostring(sequence) .. ".tmp"
  local destination = directory .. "/" .. NAME .. ".json"
  local existed = noctalia.fileExists(destination)
  local accepted = noctalia.runAsync({
    "python3", "-B", noctalia.pluginDir() .. "/generate.py",
    "--image", job.image, "--scheme", job.scheme, "--output", candidate,
  }, function(result)
    lastGenerationMs = math.floor(noctalia.nowMs() - started)
    report("generation finished; elapsed_ms=" .. tostring(lastGenerationMs)
      .. " exit=" .. tostring(result.exitCode) .. " timings=" .. tostring(result.stdout))
    -- Poll again at completion: a wallpaper can change between regular checks.
    local current = snapshot()
    if not current or current.key ~= job.key then
      noctalia.removeFile(candidate)
      running = false
      phase = "idle"
      report("discarded stale generation")
      nextPoll = 0
      return
    end
    if result.exitCode ~= 0 or result.timedOut then
      noctalia.removeFile(candidate)
      failed("generation failed: " .. tostring(result.stderr))
      return
    end
    local published, publishError = noctalia.renameFile(candidate, destination)
    if not published then
      noctalia.removeFile(candidate)
      failed("cannot publish palette: " .. tostring(publishError))
      return
    end
    local forceApply = applyRequested
    if not forceApply and not selected() then
      completed = job.key
      failures = 0
      running = false
      report("generated " .. NAME .. "; select it in custom palettes or send the apply event")
      phase = "idle"
      if not existed then noctalia.notify("Dynamic Colors", "generated palette generated. Select it in custom palettes.") end
      return
    end
    local command = { "noctalia", "msg", "config-reload" }
    if forceApply and not selected() then
      command = { "noctalia", "msg", "color-scheme-set", "custom", NAME }
    end
    phase = "reloading"
    local reloadStarted = noctalia.nowMs()
    report("reload requested")
    local reloading = noctalia.runAsync(command, function(reload)
      lastReloadMs = math.floor(noctalia.nowMs() - reloadStarted)
      report("reload returned; elapsed_ms=" .. tostring(lastReloadMs))
      if reload.exitCode ~= 0 or reload.timedOut or not (reload.stdout or ""):match("^ok") then
        failed("cannot apply palette: " .. tostring(reload.stderr) .. " " .. tostring(reload.stdout))
        return
      end
      completed = job.key
      applyRequested = false
      failures = 0
      running = false
      report("applied " .. NAME)
      phase = "idle"
    end, 10000)
    if not reloading then failed("cannot start theme reload") end
  end, 60000)
  if not accepted then failed("cannot start generator") end
end

function update()
  local now = noctalia.nowMs()
  if now >= nextPoll then
    if noctalia.getConfig("polling_enabled") ~= false then
      nextPoll = now + math.max(1, tonumber(noctalia.getConfig("poll_seconds")) or 5) * 1000
    else
      nextPoll = math.huge
    end
    local job = snapshot()
    local key = job and job.key or nil
    if key ~= observed then
      detectedBy = checkSource
      report("input changed; detected_by=" .. detectedBy .. " hooks=" .. tostring(hookCount))
      observed = key
      failures = 0
      retryAt = 0
      due = now + 300
    end
    if checkSource == "hook" and key == completed then
      report("hook check found unchanged selected wallpaper and scheme")
    end
    checkSource = "poll"
  end
  if running or not observed or now < due or now < retryAt or failures >= 3 then return end
  if completed == observed and not applyRequested then return end
  local job = snapshot()
  if job and job.key == observed then launch(job) end
end

function onIpc(event)
  if event == "status" then
    status()
    return
  elseif event == "apply" then
    applyRequested = true
    completed = nil
  elseif event == "regenerate" then
    completed = nil
  elseif event ~= "wallpaper-changed" then
    return
  end
  if event == "wallpaper-changed" then
    hookCount = hookCount + 1
    lastHookAt = noctalia.nowMs()
    checkSource = "hook"
    report("hook received; count=" .. tostring(hookCount))
  else
    checkSource = event
  end
  -- Hook bursts are folded into a single generation by the normal tick.
  nextPoll = 0
  failures = 0
  retryAt = 0
  due = noctalia.nowMs() + 300
end

function onConfigChanged()
  nextPoll = 0
  checkSource = "settings"
end

noctalia.setUpdateInterval(250)
report("service started; version=0.2.0; waiting for wallpaper hooks")
