--!nonstrict
-- One service owns generation; helpers never publish or reload the live theme.
local NAME = "0xarch"
local running = false
local completed = nil
local observed = nil
local due = 0
local nextPoll = 0
local failures = 0
local retryAt = 0
local applyRequested = false
local sequence = 0

local function report(message)
  noctalia.log("dynamic-colors: " .. message)
end

local function configDirectory()
  local base = noctalia.getenv("NOCTALIA_CONFIG_HOME")
  if not base or base == "" then base = noctalia.getenv("XDG_CONFIG_HOME") end
  if not base or base == "" then base = noctalia.expandPath("~/.config") end
  return base .. "/noctalia"
end

local function stamp(path)
  local info = noctalia.fileInfo(path)
  if not info or info.isDir then return "missing" end
  return tostring(info.mtime) .. ":" .. tostring(info.size)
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
  if scheme == "" then scheme = noctalia.pluginDir() .. "/schemes/0xarch.json" end
  scheme = noctalia.expandPath(scheme)
  local key = noctalia.json.encode({ connector, image, stamp(image), scheme, stamp(scheme) })
  return { key = key, image = image, scheme = scheme }
end

local function selected()
  return noctalia.getSetting("theme.source") == "custom"
    and noctalia.getSetting("theme.custom_palette") == NAME
end

local function failed(message)
  running = false
  failures = failures + 1
  retryAt = noctalia.nowMs() + 10000 * failures
  report(message .. " (attempt " .. tostring(failures) .. "/3)")
end

local function launch(job)
  running = true
  local directory = configDirectory() .. "/palettes"
  local ok, err = noctalia.mkdirAll(directory)
  if not ok then failed("cannot create palette directory: " .. tostring(err)); return end
  sequence = sequence + 1
  local candidate = directory .. "/.0xarch-dynamic-colors-"
    .. tostring(noctalia.nowMs()) .. "-" .. tostring(sequence) .. ".tmp"
  local destination = directory .. "/" .. NAME .. ".json"
  local existed = noctalia.fileExists(destination)
  local accepted = noctalia.runAsync({
    "python3", "-B", noctalia.pluginDir() .. "/generate.py",
    "--image", job.image, "--scheme", job.scheme, "--output", candidate,
  }, function(result)
    -- Poll again at completion: a wallpaper can change between regular checks.
    local current = snapshot()
    if not current or current.key ~= job.key then
      noctalia.removeFile(candidate)
      running = false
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
      if not existed then noctalia.notify("Dynamic Colors", "0xarch palette generated. Select it in custom palettes.") end
      return
    end
    local command = { "noctalia", "msg", "config-reload" }
    if forceApply and not selected() then
      command = { "noctalia", "msg", "color-scheme-set", "custom", NAME }
    end
    local reloading = noctalia.runAsync(command, function(reload)
      if reload.exitCode ~= 0 or reload.timedOut or not (reload.stdout or ""):match("^ok") then
        failed("cannot apply palette: " .. tostring(reload.stderr) .. " " .. tostring(reload.stdout))
        return
      end
      completed = job.key
      applyRequested = false
      failures = 0
      running = false
      report("applied " .. NAME)
    end, 10000)
    if not reloading then failed("cannot start theme reload") end
  end, 60000)
  if not accepted then failed("cannot start generator") end
end

function update()
  local now = noctalia.nowMs()
  if now >= nextPoll then
    nextPoll = now + math.max(1, tonumber(noctalia.getConfig("poll_seconds")) or 5) * 1000
    local job = snapshot()
    local key = job and job.key or nil
    if key ~= observed then
      observed = key
      failures = 0
      retryAt = 0
      due = now + 300
    end
  end
  if running or not observed or now < due or now < retryAt or failures >= 3 then return end
  if completed == observed and not applyRequested then return end
  local job = snapshot()
  if job and job.key == observed then launch(job) end
end

function onIpc(event)
  if event == "apply" then
    applyRequested = true
    completed = nil
  elseif event == "regenerate" then
    completed = nil
  elseif event ~= "wallpaper-changed" then
    return
  end
  -- Hook bursts are folded into a single generation by the normal tick.
  nextPoll = 0
  failures = 0
  retryAt = 0
  due = noctalia.nowMs() + 300
end

function onConfigChanged()
  nextPoll = 0
end

noctalia.setUpdateInterval(250)
