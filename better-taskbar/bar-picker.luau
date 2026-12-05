--!nonstrict
-- Dynamic bar choices live in a panel; manifest select options are static.
-- Only Apply writes the two selected widget leaves through config-set's merge.
local context = require("./bar-context.luau")
local STATE_KEY = "better-taskbar.bar-candidates"
local candidates = {}
local outputName = nil
local selected = 1
local pending = false
local message = nil
local opened = false
local generation = 0
local render = nil

local function tomlString(value)
  return '"' .. string.gsub(value, '[%z\1-\31\127\\"]', function(char)
    if char == '"' then return '\\"' end
    if char == '\\' then return '\\\\' end
    return string.format("\\u%04X", string.byte(char))
  end) .. '"'
end

local function validCandidate(candidate)
  if type(candidate) ~= "table" or type(candidate.barName) ~= "string" or candidate.barName == ""
    or type(candidate.widgetName) ~= "string" or candidate.widgetName == "" then return false end
  local current = context.resolve({ outputName = outputName, barName = candidate.barName, ignoreSignatures = true })
  for _, actual in ipairs(current.candidates or {}) do
    if actual.barName == candidate.barName and actual.widgetName == candidate.widgetName then return true end
  end
  return false
end

function onSelect(index)
  if pending then return end
  index = tonumber(index)
  if index == nil or index ~= math.floor(index) or candidates[index + 1] == nil then return end
  selected = index + 1
  message = nil
  render()
end

function onApply()
  if pending then return end
  local candidate = candidates[selected]
  if not validCandidate(candidate) then message = "bar_picker.stale"; render(); return end
  local value = "{ " .. tomlString(candidate.widgetName) .. " = { bar_binding = \"manual\", bar_name = "
    .. tomlString(candidate.barName) .. " } }"
  pending = true
  message = nil
  local requestGeneration = generation
  render()
  local function done(result)
    pending = false
    local success = type(result) == "table" and result.exitCode == 0
      and type(result.stdout) == "string" and string.match(result.stdout, "^ok%s*$") ~= nil
    if requestGeneration ~= generation then
      if opened then render() end
      return
    end
    if not opened then return end
    if success then
      panel.close()
    else
      message = "bar_picker.failed"
      render()
    end
  end
  if not noctalia.runAsync({ "noctalia", "msg", "config-set", "widget", value }, done) then done(nil) end
end

function onCancel()
  if not pending then panel.close() end
end

render = function()
  if not opened then return end
  local options = {}
  for _, candidate in ipairs(candidates) do
    table.insert(options, candidate.barName .. " / " .. candidate.widgetName)
  end
  local children = {
    ui.label({ text = noctalia.tr("bar_picker.title"), fontSize = 16, fontWeight = "bold" }),
    ui.label({ text = noctalia.tr("bar_picker.description"), maxLines = 3 }),
    ui.select({ options = options, selectedIndex = selected - 1, enabled = not pending and #options > 0, onChange = "onSelect" }),
    ui.label({ text = noctalia.tr("bar_picker.shared_alias"), fontSize = 11, maxLines = 3, color = "on_surface_variant" }),
  }
  if #options == 0 then table.insert(children, ui.label({ text = noctalia.tr("bar_picker.empty"), maxLines = 2 })) end
  if message ~= nil then table.insert(children, ui.label({ text = noctalia.tr(message), maxLines = 3, color = "error" })) end
  table.insert(children, ui.row({ gap = 8, justify = "end" }, {
    ui.button({ text = noctalia.tr("bar_picker.cancel"), enabled = not pending, onClick = "onCancel" }),
    ui.button({ text = noctalia.tr(pending and "bar_picker.saving" or "bar_picker.apply"),
      enabled = not pending and #options > 0, onClick = "onApply" }),
  }))
  panel.render(ui.column({ gap = 12, align = "stretch" }, children))
end

function onOpen()
  generation = generation + 1
  opened = true
  candidates = {}
  selected = 1
  message = nil
  local value = noctalia.state.get(STATE_KEY)
  outputName = type(value) == "table" and value.outputName or nil
  if type(value) == "table" and type(value.candidates) == "table" then
    local seen = {}
    for _, candidate in ipairs(value.candidates) do
      if type(candidate) == "table" and type(candidate.barName) == "string" and candidate.barName ~= ""
        and type(candidate.widgetName) == "string" and candidate.widgetName ~= "" then
        local key = candidate.barName .. "\0" .. candidate.widgetName
        if not seen[key] then
          seen[key] = true
          table.insert(candidates, { barName = candidate.barName, widgetName = candidate.widgetName })
        end
      end
    end
  end
  render()
end

function onClose()
  opened = false
end
